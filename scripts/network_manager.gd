extends Node

## Built-in ENet multiplayer manager with 6-char LAN auto-discovery,
## 11-char direct IPv4+port lobby codes, automatic background UPnP port mapping,
## and host-authoritative AI traffic + player state replication.

const GameSettings = preload("res://scripts/game_settings.gd")
const LobbyCode = preload("res://scripts/lobby_code.gd")
const WebMqttRelayScript = preload("res://scripts/web_mqtt_relay.gd")

const DEFAULT_PORT: int = 7777
const WEB_TOPIC_PREFIX: String = "acai_racing/v1/"
const WEB_PEER_TIMEOUT_S: float = 12.0
const WEB_HEARTBEAT_INTERVAL_S: float = 2.5
const MAX_PORT_SCAN: int = 10
const DISCOVERY_PORT_START: int = 47777
const DISCOVERY_PORT_COUNT: int = 5
const MAX_PLAYERS: int = 8
const LAN_SEARCH_TIMEOUT_S: float = 3.0
const LAN_PROBE_INTERVAL_S: float = 0.35

enum NetMode {
	OFFLINE = 0,
	HOST = 1,
	CLIENT = 2,
}

signal lobby_created(room_code: String, online_code: String)
signal lobby_joined(host_id: int)
signal lobby_left(reason: String)
signal lobby_error(message: String)
signal upnp_status_changed(status_text: String, updated_online_code: String)
signal players_updated(players_dict: Dictionary)
signal lobby_settings_updated(time_of_day: int, traffic_density: int)
signal race_starting()
signal player_state_received(peer_id: int, state: Dictionary)
signal traffic_snapshot_received(snapshot: Array)
signal traffic_hit_reported(pool_index: int, impulse_vel: Vector3, hit_world_pos: Vector3)

var mode: int = NetMode.OFFLINE
var in_game: bool = false
var room_code: String = ""
var online_code: String = ""
var host_port: int = DEFAULT_PORT
var lan_ip: String = "127.0.0.1"
var public_ip: String = ""
var upnp_status: String = ""

var players: Dictionary = {}
var latest_player_states: Dictionary = {}
var latest_traffic_snapshot: Array = []

var _peer: ENetMultiplayerPeer = null
var _signals_bound_mp: MultiplayerAPI = null

var _lan_responder: PacketPeerUDP = null
var _lan_responder_port: int = 0

var _lan_searching: bool = false
var _lan_search_udp: PacketPeerUDP = null
var _lan_search_code: String = ""
var _lan_search_timer: float = 0.0
var _lan_probe_timer: float = 0.0

var _upnp_thread: Thread = null
var _upnp_mapped_port: int = 0
var _upnp_device: UPNP = null

var _use_web_relay: bool = false
var _web_relay: WebMqttRelayScript = null
var _web_local_id: int = 1
var _web_room_topic: String = ""
var _web_joined_confirmed: bool = false
var _web_join_timer: float = 0.0
var _web_hb_timer: float = 0.0
var _web_host_last_seen: float = 0.0
var _web_peer_last_seen: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_bind_multiplayer_signals()


func _exit_tree() -> void:
	leave_lobby("")


func _bind_multiplayer_signals() -> void:
	var mp: MultiplayerAPI = self.multiplayer
	if mp == null or _signals_bound_mp == mp:
		return
	if _signals_bound_mp != null:
		if _signals_bound_mp.peer_connected.is_connected(_on_peer_connected):
			_signals_bound_mp.peer_connected.disconnect(_on_peer_connected)
		if _signals_bound_mp.peer_disconnected.is_connected(_on_peer_disconnected):
			_signals_bound_mp.peer_disconnected.disconnect(_on_peer_disconnected)
		if _signals_bound_mp.connected_to_server.is_connected(_on_connected_to_server):
			_signals_bound_mp.connected_to_server.disconnect(_on_connected_to_server)
		if _signals_bound_mp.connection_failed.is_connected(_on_connection_failed):
			_signals_bound_mp.connection_failed.disconnect(_on_connection_failed)
		if _signals_bound_mp.server_disconnected.is_connected(_on_server_disconnected):
			_signals_bound_mp.server_disconnected.disconnect(_on_server_disconnected)
	_signals_bound_mp = mp
	mp.peer_connected.connect(_on_peer_connected)
	mp.peer_disconnected.connect(_on_peer_disconnected)
	mp.connected_to_server.connect(_on_connected_to_server)
	mp.connection_failed.connect(_on_connection_failed)
	mp.server_disconnected.connect(_on_server_disconnected)


func is_web_platform() -> bool:
	return OS.has_feature("web")


func is_using_web_relay() -> bool:
	return _use_web_relay


func is_online() -> bool:
	if _use_web_relay:
		return mode != NetMode.OFFLINE and _web_relay != null
	return mode != NetMode.OFFLINE and self.multiplayer != null and self.multiplayer.multiplayer_peer != null


func is_host() -> bool:
	return mode == NetMode.HOST and is_online()


func is_client() -> bool:
	return mode == NetMode.CLIENT and is_online()


func get_local_peer_id() -> int:
	if not is_online():
		return 1
	if _use_web_relay:
		return _web_local_id
	return self.multiplayer.get_unique_id()


func get_player_count() -> int:
	return players.size()


func get_local_spawn_slot() -> int:
	var my_id: int = get_local_peer_id()
	if players.has(my_id):
		return int((players[my_id] as Dictionary).get("spawn_slot", 0))
	return 0


func _process(delta: float) -> void:
	if _lan_responder != null:
		_poll_lan_responder()
	if _lan_searching:
		_poll_lan_search(delta)
	if _use_web_relay and _web_relay != null:
		_poll_web_relay(delta)


func _detect_best_lan_ipv4() -> String:
	var fallback: String = "127.0.0.1"
	var addrs: PackedStringArray = IP.get_local_addresses()
	for addr: String in addrs:
		if addr.contains(":") or addr.begins_with("127.") or addr.begins_with("169.254."):
			continue
		if addr.begins_with("192.168.") or addr.begins_with("10."):
			return addr
		if addr.begins_with("172."):
			var parts: PackedStringArray = addr.split(".")
			if parts.size() == 4 and parts[1].is_valid_int():
				var second: int = parts[1].to_int()
				if second >= 16 and second <= 31:
					return addr
		if fallback == "127.0.0.1" and addr.split(".").size() == 4:
			fallback = addr
	return fallback


func _sanitize_name(raw_name: String) -> String:
	var cleaned: String = raw_name.strip_edges()
	if cleaned.is_empty():
		cleaned = GameSettings.player_name.strip_edges()
	if cleaned.is_empty():
		cleaned = "Driver"
	if cleaned.length() > 16:
		cleaned = cleaned.substr(0, 16)
	cleaned = cleaned.replace("|", "")
	return cleaned


func host_lobby(
	p_name: String = "",
	paint_index: int = -1,
	enable_upnp: bool = true,
	start_port: int = DEFAULT_PORT,
	car_index: int = -1
) -> Error:
	leave_lobby("")
	_bind_multiplayer_signals()

	var resolved_name: String = _sanitize_name(p_name)
	GameSettings.player_name = resolved_name
	if paint_index >= 0:
		GameSettings.player_paint_index = clampi(paint_index, 0, GameSettings.CAR_PAINTS.size() - 1)
	if car_index >= 0:
		GameSettings.selected_car_index = clampi(car_index, 0, 4)

	if is_web_platform():
		return _host_web_relay(resolved_name)

	var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
	var bound_port: int = 0
	var err: Error = ERR_CANT_CREATE
	for offset: int in range(MAX_PORT_SCAN):
		var try_port: int = start_port + offset
		err = peer.create_server(try_port, MAX_PLAYERS - 1)
		if err == OK:
			bound_port = try_port
			break

	if err != OK or bound_port == 0:
		lobby_error.emit("Failed to host ENet server (ports %d-%d busy)." % [start_port, start_port + MAX_PORT_SCAN - 1])
		return err

	_peer = peer
	self.multiplayer.multiplayer_peer = peer
	mode = NetMode.HOST
	in_game = false
	host_port = bound_port
	lan_ip = _detect_best_lan_ipv4()
	public_ip = ""
	room_code = LobbyCode.generate_room_code()
	online_code = LobbyCode.encode_ipv4_port(lan_ip, host_port)
	if online_code.is_empty():
		online_code = "%s:%d" % [lan_ip, host_port]

	players.clear()
	latest_player_states.clear()
	latest_traffic_snapshot.clear()
	players[1] = {
		"id": 1,
		"name": resolved_name,
		"paint_index": GameSettings.player_paint_index,
		"car_index": GameSettings.selected_car_index,
		"spawn_slot": 0,
		"is_host": true,
	}

	_start_lan_responder()

	var is_headless: bool = DisplayServer.get_name().to_lower() == "headless"
	if enable_upnp and not is_headless:
		upnp_status = "UPnP: Mapping UDP port %d..." % host_port
		_start_upnp_thread(host_port)
	else:
		upnp_status = "LAN / Direct Port %d Ready" % host_port

	lobby_created.emit(room_code, online_code)
	players_updated.emit(players)
	upnp_status_changed.emit(upnp_status, online_code)
	return OK


func join_lobby_by_code(code_input: String, p_name: String = "", paint_index: int = -1, car_index: int = -1) -> void:
	var trimmed_raw: String = code_input.strip_edges()
	var force_web: bool = false
	if trimmed_raw.to_upper().begins_with("WEB:"):
		force_web = true
		trimmed_raw = trimmed_raw.substr(4).strip_edges()
	elif trimmed_raw.to_upper().begins_with("W:"):
		force_web = true
		trimmed_raw = trimmed_raw.substr(2).strip_edges()

	var parsed: Dictionary = LobbyCode.parse_join_input(trimmed_raw, DEFAULT_PORT)
	var kind: String = String(parsed.get("type", "invalid"))
	if kind == "invalid":
		lobby_error.emit(String(parsed.get("error", "Invalid lobby code.")))
		return

	leave_lobby("")
	_bind_multiplayer_signals()

	var resolved_name: String = _sanitize_name(p_name)
	GameSettings.player_name = resolved_name
	if paint_index >= 0:
		GameSettings.player_paint_index = clampi(paint_index, 0, GameSettings.CAR_PAINTS.size() - 1)
	if car_index >= 0:
		GameSettings.selected_car_index = clampi(car_index, 0, 4)

	if is_web_platform() or force_web:
		var web_code: String = String(parsed.get("code", "")).strip_edges()
		if web_code.is_empty():
			lobby_error.emit("Web Online uses a 6-character Lobby Code (e.g. K7P-4XM).")
			return
		_join_web_relay(web_code, resolved_name)
		return

	if kind == "direct":
		_connect_enet(String(parsed["ip"]), int(parsed["port"]))
	elif kind == "lan_code":
		room_code = String(parsed["code"])
		_start_lan_search(room_code)


func _connect_enet(ip: String, port: int) -> void:
	_stop_lan_search()
	_bind_multiplayer_signals()

	var peer: ENetMultiplayerPeer = ENetMultiplayerPeer.new()
	var err: Error = peer.create_client(ip, port)
	if err != OK:
		mode = NetMode.OFFLINE
		lobby_error.emit("Could not connect to %s:%d (err %d)." % [ip, port, err])
		return

	_peer = peer
	self.multiplayer.multiplayer_peer = peer
	mode = NetMode.CLIENT
	in_game = false
	host_port = port
	if online_code.is_empty():
		var encoded: String = LobbyCode.encode_ipv4_port(ip, port)
		online_code = encoded if not encoded.is_empty() else ("%s:%d" % [ip, port])


func _start_lan_responder() -> void:
	_stop_lan_responder()
	var udp: PacketPeerUDP = PacketPeerUDP.new()
	for offset: int in range(DISCOVERY_PORT_COUNT):
		var try_p: int = DISCOVERY_PORT_START + offset
		if udp.bind(try_p, "*") == OK:
			_lan_responder = udp
			_lan_responder_port = try_p
			return
	udp.close()


func _stop_lan_responder() -> void:
	if _lan_responder != null:
		_lan_responder.close()
		_lan_responder = null
	_lan_responder_port = 0


func _poll_lan_responder() -> void:
	if _lan_responder == null or not is_host():
		return
	var norm_room: String = LobbyCode.normalize_room_code(room_code)
	while _lan_responder.get_available_packet_count() > 0:
		var pkt: PackedByteArray = _lan_responder.get_packet()
		var sender_ip: String = _lan_responder.get_packet_ip()
		var sender_port: int = _lan_responder.get_packet_port()
		var msg: String = pkt.get_string_from_utf8().strip_edges()
		if msg == "ACAI_FIND:" + norm_room:
			var host_name: String = _sanitize_name(GameSettings.player_name)
			var reply: String = "ACAI_HERE|%s|%d|%s|%d|%d" % [norm_room, host_port, host_name, players.size(), MAX_PLAYERS]
			_lan_responder.set_dest_address(sender_ip, sender_port)
			_lan_responder.put_packet(reply.to_utf8_buffer())


func _start_lan_search(norm_code: String) -> void:
	_stop_lan_search()
	var udp: PacketPeerUDP = PacketPeerUDP.new()
	if udp.bind(0, "*") != OK:
		udp.close()
		lobby_error.emit("Failed to open LAN discovery UDP socket.")
		return
	udp.set_broadcast_enabled(true)
	_lan_search_udp = udp
	_lan_search_code = norm_code
	_lan_search_timer = LAN_SEARCH_TIMEOUT_S
	_lan_probe_timer = 0.0
	_lan_searching = true
	_send_lan_probe()


func _stop_lan_search() -> void:
	_lan_searching = false
	_lan_search_code = ""
	_lan_search_timer = 0.0
	_lan_probe_timer = 0.0
	if _lan_search_udp != null:
		_lan_search_udp.close()
		_lan_search_udp = null


func _send_lan_probe() -> void:
	if _lan_search_udp == null:
		return
	var payload: PackedByteArray = ("ACAI_FIND:" + _lan_search_code).to_utf8_buffer()
	var targets: Array[String] = ["127.0.0.1", "255.255.255.255"]
	for offset: int in range(DISCOVERY_PORT_COUNT):
		var port: int = DISCOVERY_PORT_START + offset
		for target_ip: String in targets:
			_lan_search_udp.set_dest_address(target_ip, port)
			_lan_search_udp.put_packet(payload)


func _poll_lan_search(delta: float) -> void:
	if _lan_search_udp == null:
		_stop_lan_search()
		return

	while _lan_search_udp.get_available_packet_count() > 0:
		var pkt: PackedByteArray = _lan_search_udp.get_packet()
		var sender_ip: String = _lan_search_udp.get_packet_ip()
		var msg: String = pkt.get_string_from_utf8().strip_edges()
		if msg.begins_with("ACAI_HERE|"):
			var parts: PackedStringArray = msg.split("|", false)
			if parts.size() >= 3 and parts[1] == _lan_search_code and parts[2].is_valid_int():
				var port: int = parts[2].to_int()
				var connect_ip: String = sender_ip if not sender_ip.is_empty() else "127.0.0.1"
				_stop_lan_search()
				_connect_enet(connect_ip, port)
				return

	_lan_search_timer -= delta
	if _lan_search_timer <= 0.0:
		var failed_code: String = _lan_search_code
		_stop_lan_search()
		lobby_error.emit("No LAN lobby found for code %s. Use the 11-char Online Code for internet play." % failed_code)
		return

	_lan_probe_timer += delta
	if _lan_probe_timer >= LAN_PROBE_INTERVAL_S:
		_lan_probe_timer = 0.0
		_send_lan_probe()


func _start_upnp_thread(port: int) -> void:
	_join_upnp_thread()
	_upnp_thread = Thread.new()
	_upnp_thread.start(_upnp_worker.bind(port))


func _upnp_worker(port: int) -> void:
	var upnp: UPNP = UPNP.new()
	var discover_res: int = upnp.discover(2000, 2, "InternetGatewayDevice")
	if discover_res != UPNP.UPNP_RESULT_SUCCESS or upnp.get_device_count() == 0:
		call_deferred("_on_upnp_finished", false, "", "UPnP unavailable (LAN / Manual port %d)" % port, null, 0)
		return

	var map_res: int = upnp.add_port_mapping(port, port, "ACAI Racing", "UDP")
	if map_res != UPNP.UPNP_RESULT_SUCCESS:
		call_deferred("_on_upnp_finished", false, "", "UPnP port map blocked (use LAN or forward UDP %d)" % port, null, 0)
		return

	var ext_ip: String = upnp.query_external_address()
	if LobbyCode.parse_join_input(ext_ip).get("type", "") != "direct":
		call_deferred("_on_upnp_finished", false, "", "UPnP mapped port %d (public IP unavailable)" % port, upnp, port)
		return

	call_deferred("_on_upnp_finished", true, ext_ip, "UPnP Open (UDP %d forwarded)" % port, upnp, port)


func _on_upnp_finished(ok: bool, ext_ip: String, status_text: String, upnp_obj: UPNP, mapped_port: int) -> void:
	_upnp_device = upnp_obj
	_upnp_mapped_port = mapped_port
	upnp_status = status_text
	if not is_host():
		return
	if ok and not ext_ip.is_empty():
		public_ip = ext_ip
		var encoded: String = LobbyCode.encode_ipv4_port(ext_ip, host_port)
		if not encoded.is_empty():
			online_code = encoded
	upnp_status_changed.emit(upnp_status, online_code)


func _join_upnp_thread() -> void:
	if _upnp_thread != null:
		if _upnp_thread.is_started():
			_upnp_thread.wait_to_finish()
		_upnp_thread = null
	if _upnp_device != null and _upnp_mapped_port > 0:
		_upnp_device.delete_port_mapping(_upnp_mapped_port, "UDP")
	_upnp_device = null
	_upnp_mapped_port = 0


func leave_lobby(reason: String = "") -> void:
	var was_online: bool = is_online() or _lan_searching or mode != NetMode.OFFLINE
	if _use_web_relay and _web_relay != null:
		if _web_relay.is_broker_connected():
			if mode == NetMode.HOST:
				_web_publish("host_leave", {"from": 1})
			elif mode == NetMode.CLIENT:
				_web_publish("client_leave", {"from": _web_local_id})
		_web_relay.disconnect_relay("")
		_web_relay = null
	_use_web_relay = false
	_web_local_id = 1
	_web_room_topic = ""
	_web_joined_confirmed = false
	_web_join_timer = 0.0
	_web_hb_timer = 0.0
	_web_host_last_seen = 0.0
	_web_peer_last_seen.clear()

	_stop_lan_responder()
	_stop_lan_search()
	_join_upnp_thread()

	if _peer != null:
		_peer.close()
		_peer = null
	if self.multiplayer != null and self.multiplayer.multiplayer_peer != null:
		self.multiplayer.multiplayer_peer = null

	mode = NetMode.OFFLINE
	in_game = false
	room_code = ""
	online_code = ""
	public_ip = ""
	upnp_status = ""
	players.clear()
	latest_player_states.clear()
	latest_traffic_snapshot.clear()

	if was_online:
		lobby_left.emit(reason)


func _on_peer_connected(_peer_id: int) -> void:
	pass


func _on_peer_disconnected(peer_id: int) -> void:
	if is_host():
		players.erase(peer_id)
		latest_player_states.erase(peer_id)
		_rpc_sync_lobby_state.rpc(players, GameSettings.time_of_day, GameSettings.traffic_density, in_game)


func _on_connected_to_server() -> void:
	_rpc_register_player.rpc_id(1, _sanitize_name(GameSettings.player_name), GameSettings.player_paint_index, GameSettings.selected_car_index)
	lobby_joined.emit(1)


func _on_connection_failed() -> void:
	leave_lobby("")
	lobby_error.emit("Connection to host failed or timed out.")


func _on_server_disconnected() -> void:
	leave_lobby("Host disconnected.")


func _find_free_spawn_slot() -> int:
	var used: Dictionary = {}
	for pid: Variant in players.keys():
		var info: Dictionary = players[pid] as Dictionary
		used[int(info.get("spawn_slot", 0))] = true
	for slot: int in range(MAX_PLAYERS):
		if not used.has(slot):
			return slot
	return MAX_PLAYERS - 1


func host_update_lobby_settings(tod: int, density: int) -> void:
	if not is_host():
		return
	GameSettings.has_user_selection = true
	GameSettings.time_of_day = clampi(tod, 0, 3)
	GameSettings.traffic_density = clampi(density, GameSettings.TrafficDensity.OFF, GameSettings.TrafficDensity.HEAVY)
	if _use_web_relay:
		_web_publish("settings", {"from": 1, "tod": GameSettings.time_of_day, "density": GameSettings.traffic_density})
		lobby_settings_updated.emit(GameSettings.time_of_day, GameSettings.traffic_density)
		return
	_rpc_sync_settings.rpc(GameSettings.time_of_day, GameSettings.traffic_density)


func start_online_race() -> void:
	if not is_host():
		return
	in_game = true
	if _use_web_relay:
		_web_publish("start", {"from": 1, "tod": GameSettings.time_of_day, "density": GameSettings.traffic_density})
		race_starting.emit()
		return
	_rpc_start_game.rpc(GameSettings.time_of_day, GameSettings.traffic_density)


func send_local_car_state(state: Dictionary) -> void:
	if not is_online():
		return
	if _use_web_relay:
		var my_id: int = get_local_peer_id()
		latest_player_states[my_id] = state
		_web_publish("state", {"from": my_id, "state": state})
		return
	if is_host():
		latest_player_states[1] = state
		for pid: Variant in players.keys():
			var id: int = int(pid)
			if id != 1:
				_rpc_receive_car_state.rpc_id(id, 1, state)
	else:
		_rpc_submit_car_state.rpc_id(1, state)


func broadcast_traffic_snapshot(snapshot: Array) -> void:
	if not is_host():
		return
	latest_traffic_snapshot = snapshot
	if _use_web_relay:
		_web_publish("traffic", {"from": 1, "snap": snapshot})
		return
	for pid: Variant in players.keys():
		var id: int = int(pid)
		if id != 1:
			_rpc_receive_traffic_snapshot.rpc_id(id, snapshot)


func report_client_traffic_hit(pool_index: int, impulse_vel: Vector3, hit_world_pos: Vector3) -> void:
	if not is_client():
		return
	if _use_web_relay:
		_web_publish("hit", {"from": _web_local_id, "idx": pool_index, "vel": impulse_vel, "pos": hit_world_pos})
		return
	_rpc_report_traffic_hit.rpc_id(1, pool_index, impulse_vel, hit_world_pos)


@rpc("any_peer", "reliable")
func _rpc_register_player(p_name: String, paint_idx: int, car_idx: int = 0) -> void:
	if not is_host():
		return
	var sender_id: int = self.multiplayer.get_remote_sender_id()
	if sender_id <= 0:
		return
	var slot: int = _find_free_spawn_slot()
	players[sender_id] = {
		"id": sender_id,
		"name": _sanitize_name(p_name),
		"paint_index": clampi(paint_idx, 0, GameSettings.CAR_PAINTS.size() - 1),
		"car_index": clampi(car_idx, 0, 4),
		"spawn_slot": slot,
		"is_host": false,
	}
	_rpc_sync_lobby_state.rpc(players, GameSettings.time_of_day, GameSettings.traffic_density, in_game)


@rpc("authority", "call_local", "reliable")
func _rpc_sync_lobby_state(new_players: Dictionary, tod: int, density: int, race_started: bool) -> void:
	players = new_players.duplicate(true)
	GameSettings.has_user_selection = true
	GameSettings.time_of_day = clampi(tod, 0, 3)
	GameSettings.traffic_density = clampi(density, GameSettings.TrafficDensity.OFF, GameSettings.TrafficDensity.HEAVY)
	players_updated.emit(players)
	lobby_settings_updated.emit(GameSettings.time_of_day, GameSettings.traffic_density)
	if race_started and not in_game and is_client():
		in_game = true
		race_starting.emit()


@rpc("authority", "call_local", "reliable")
func _rpc_sync_settings(tod: int, density: int) -> void:
	GameSettings.has_user_selection = true
	GameSettings.time_of_day = clampi(tod, 0, 3)
	GameSettings.traffic_density = clampi(density, GameSettings.TrafficDensity.OFF, GameSettings.TrafficDensity.HEAVY)
	lobby_settings_updated.emit(GameSettings.time_of_day, GameSettings.traffic_density)


@rpc("authority", "call_local", "reliable")
func _rpc_start_game(tod: int, density: int) -> void:
	in_game = true
	GameSettings.has_user_selection = true
	GameSettings.time_of_day = clampi(tod, 0, 3)
	GameSettings.traffic_density = clampi(density, GameSettings.TrafficDensity.OFF, GameSettings.TrafficDensity.HEAVY)
	race_starting.emit()


@rpc("any_peer", "unreliable_ordered")
func _rpc_submit_car_state(state: Dictionary) -> void:
	if not is_host():
		return
	var sender_id: int = self.multiplayer.get_remote_sender_id()
	if sender_id <= 0:
		return
	latest_player_states[sender_id] = state
	player_state_received.emit(sender_id, state)
	for pid: Variant in players.keys():
		var id: int = int(pid)
		if id != 1 and id != sender_id:
			_rpc_receive_car_state.rpc_id(id, sender_id, state)


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_receive_car_state(peer_id: int, state: Dictionary) -> void:
	latest_player_states[peer_id] = state
	player_state_received.emit(peer_id, state)


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_receive_traffic_snapshot(snapshot: Array) -> void:
	latest_traffic_snapshot = snapshot
	traffic_snapshot_received.emit(snapshot)


@rpc("any_peer", "reliable")
func _rpc_report_traffic_hit(pool_index: int, impulse_vel: Vector3, hit_world_pos: Vector3) -> void:
	if not is_host():
		return
	traffic_hit_reported.emit(pool_index, impulse_vel, hit_world_pos)


func get_ping_ms() -> int:
	if not is_online():
		return -1
	if _use_web_relay:
		return _web_relay.get_ping_ms() if _web_relay != null else -1
	if _peer == null:
		return -1
	if is_host():
		return 0
	var peer: ENetPacketPeer = _peer.get_peer(1)
	if peer == null:
		return -1
	return int(roundf(peer.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME)))


# ==============================================================================
# WEB / CROSS-PLATFORM WEBSOCKET MQTT RELAY TRANSPORT (GITHUB PAGES ONLINE)
# ==============================================================================

func _host_web_relay(resolved_name: String) -> Error:
	_use_web_relay = true
	mode = NetMode.HOST
	in_game = false
	_web_local_id = 1
	_web_joined_confirmed = true
	room_code = LobbyCode.generate_room_code()
	online_code = room_code
	var clean_code: String = room_code.replace("-", "")
	_web_room_topic = WEB_TOPIC_PREFIX + clean_code
	_web_hb_timer = 0.0
	_web_peer_last_seen.clear()

	players.clear()
	latest_player_states.clear()
	latest_traffic_snapshot.clear()
	players[1] = {
		"id": 1,
		"name": resolved_name,
		"paint_index": GameSettings.player_paint_index,
		"car_index": GameSettings.selected_car_index,
		"spawn_slot": 0,
		"is_host": true,
	}

	upnp_status = "Web Relay: Connecting (WSS)..."
	_create_web_relay()
	_web_relay.connect_to_brokers()
	_web_relay.subscribe(_web_room_topic + "/#")

	lobby_created.emit(room_code, online_code)
	players_updated.emit(players)
	upnp_status_changed.emit(upnp_status, online_code)
	return OK


func _join_web_relay(code: String, resolved_name: String) -> void:
	_use_web_relay = true
	mode = NetMode.CLIENT
	in_game = false
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	_web_local_id = rng.randi_range(10000, 999999999)
	_web_joined_confirmed = false
	_web_join_timer = 0.0
	_web_hb_timer = 0.0
	_web_host_last_seen = 0.0
	room_code = code
	online_code = code
	var clean_code: String = code.replace("-", "")
	_web_room_topic = WEB_TOPIC_PREFIX + clean_code
	GameSettings.player_name = resolved_name
	upnp_status = "Web Relay: Joining %s..." % code

	_create_web_relay()
	_web_relay.connect_to_brokers()
	_web_relay.subscribe(_web_room_topic + "/#")


func _create_web_relay() -> void:
	_web_relay = WebMqttRelayScript.new()
	_web_relay.connected_to_broker.connect(_on_web_relay_connected)
	_web_relay.disconnected_from_broker.connect(_on_web_relay_disconnected)
	_web_relay.connection_failed.connect(_on_web_relay_failed)
	_web_relay.message_received.connect(_on_web_relay_message)


func _on_web_relay_connected(broker_url: String) -> void:
	var host_label: String = broker_url.replace("wss://", "").split("/")[0]
	if mode == NetMode.HOST:
		upnp_status = "Web Relay Online (%s) — Share Code %s" % [host_label, room_code]
		upnp_status_changed.emit(upnp_status, online_code)
		_web_publish_lobby_state()
	elif mode == NetMode.CLIENT:
		upnp_status = "Web Relay Connected (%s) — Waiting for host..." % host_label
		_web_host_last_seen = Time.get_ticks_msec() * 0.001
		_web_publish("register", {
			"from": _web_local_id,
			"name": _sanitize_name(GameSettings.player_name),
			"paint_index": GameSettings.player_paint_index,
			"car_index": GameSettings.selected_car_index,
		})


func _on_web_relay_disconnected(reason: String) -> void:
	if _use_web_relay:
		leave_lobby(reason if not reason.is_empty() else "Web Relay disconnected.")


func _on_web_relay_failed(reason: String) -> void:
	if _use_web_relay:
		leave_lobby("")
		lobby_error.emit(reason)


func _web_publish(subtopic: String, data: Dictionary) -> void:
	if _web_relay == null or not _web_relay.is_broker_connected() or _web_room_topic.is_empty():
		return
	var payload: PackedByteArray = var_to_bytes(data)
	_web_relay.publish(_web_room_topic + "/" + subtopic, payload)


func _web_publish_lobby_state() -> void:
	_web_publish("lobby", {
		"from": 1,
		"players": players,
		"tod": GameSettings.time_of_day,
		"density": GameSettings.traffic_density,
		"in_game": in_game,
	})


func _poll_web_relay(delta: float) -> void:
	_web_relay.poll(delta)
	if not _web_relay.is_broker_connected():
		return

	var now_s: float = Time.get_ticks_msec() * 0.001
	_web_hb_timer += delta

	if mode == NetMode.HOST:
		if _web_hb_timer >= WEB_HEARTBEAT_INTERVAL_S:
			_web_hb_timer = 0.0
			_web_publish("hb", {"from": 1})
			var expired: Array[int] = []
			for pid_v: Variant in _web_peer_last_seen.keys():
				var pid: int = int(pid_v)
				if now_s - float(_web_peer_last_seen[pid_v]) > WEB_PEER_TIMEOUT_S:
					expired.append(pid)
			if not expired.is_empty():
				for pid: int in expired:
					_web_peer_last_seen.erase(pid)
					players.erase(pid)
					latest_player_states.erase(pid)
				_web_publish_lobby_state()
				players_updated.emit(players)
	elif mode == NetMode.CLIENT:
		if not _web_joined_confirmed:
			_web_join_timer += delta
			if _web_join_timer >= 7.0:
				leave_lobby("")
				lobby_error.emit("Lobby code '%s' not found or host offline." % room_code)
				return
			if _web_hb_timer >= 1.5:
				_web_hb_timer = 0.0
				_web_publish("register", {
					"from": _web_local_id,
					"name": _sanitize_name(GameSettings.player_name),
					"paint_index": GameSettings.player_paint_index,
					"car_index": GameSettings.selected_car_index,
				})
		else:
			if _web_hb_timer >= WEB_HEARTBEAT_INTERVAL_S:
				_web_hb_timer = 0.0
				_web_publish("hb", {"from": _web_local_id})
			if _web_host_last_seen > 0.0 and (now_s - _web_host_last_seen) > WEB_PEER_TIMEOUT_S:
				leave_lobby("Host disconnected.")


func _on_web_relay_message(topic: String, payload: PackedByteArray) -> void:
	if not topic.begins_with(_web_room_topic + "/"):
		return
	var decoded: Variant = bytes_to_var(payload)
	if not (decoded is Dictionary):
		return
	var msg: Dictionary = decoded as Dictionary
	var sender_id: int = int(msg.get("from", 0))
	if sender_id <= 0 or sender_id == _web_local_id:
		return

	var subtopic: String = topic.substr(_web_room_topic.length() + 1)
	var now_s: float = Time.get_ticks_msec() * 0.001

	if mode == NetMode.HOST:
		if sender_id != 1 and players.has(sender_id):
			_web_peer_last_seen[sender_id] = now_s
		match subtopic:
			"register":
				var slot: int = int((players[sender_id] as Dictionary).get("spawn_slot", _find_free_spawn_slot())) if players.has(sender_id) else _find_free_spawn_slot()
				players[sender_id] = {
					"id": sender_id,
					"name": _sanitize_name(String(msg.get("name", "Driver"))),
					"paint_index": clampi(int(msg.get("paint_index", 0)), 0, GameSettings.CAR_PAINTS.size() - 1),
					"car_index": clampi(int(msg.get("car_index", 0)), 0, 4),
					"spawn_slot": slot,
					"is_host": false,
				}
				_web_peer_last_seen[sender_id] = now_s
				_web_publish_lobby_state()
				players_updated.emit(players)
			"client_leave":
				if players.has(sender_id):
					players.erase(sender_id)
					_web_peer_last_seen.erase(sender_id)
					latest_player_states.erase(sender_id)
					_web_publish_lobby_state()
					players_updated.emit(players)
			"state":
				var st: Variant = msg.get("state", null)
				if st is Dictionary:
					latest_player_states[sender_id] = st
					player_state_received.emit(sender_id, st as Dictionary)
			"hit":
				var pool_idx: int = int(msg.get("idx", -1))
				var imp_vel: Variant = msg.get("vel", Vector3.ZERO)
				var hit_pos: Variant = msg.get("pos", Vector3.ZERO)
				if pool_idx >= 0 and imp_vel is Vector3 and hit_pos is Vector3:
					traffic_hit_reported.emit(pool_idx, imp_vel as Vector3, hit_pos as Vector3)
	elif mode == NetMode.CLIENT:
		if sender_id == 1:
			_web_host_last_seen = now_s
		match subtopic:
			"lobby":
				if sender_id != 1:
					return
				var new_players: Variant = msg.get("players", null)
				if new_players is Dictionary:
					players = (new_players as Dictionary).duplicate(true)
					GameSettings.has_user_selection = true
					GameSettings.time_of_day = clampi(int(msg.get("tod", 0)), 0, 3)
					GameSettings.traffic_density = clampi(int(msg.get("density", 0)), GameSettings.TrafficDensity.OFF, GameSettings.TrafficDensity.HEAVY)
					if not _web_joined_confirmed:
						_web_joined_confirmed = true
						lobby_joined.emit(1)
					players_updated.emit(players)
					lobby_settings_updated.emit(GameSettings.time_of_day, GameSettings.traffic_density)
					if bool(msg.get("in_game", false)) and not in_game:
						in_game = true
						race_starting.emit()
			"settings":
				if sender_id != 1:
					return
				GameSettings.has_user_selection = true
				GameSettings.time_of_day = clampi(int(msg.get("tod", 0)), 0, 3)
				GameSettings.traffic_density = clampi(int(msg.get("density", 0)), GameSettings.TrafficDensity.OFF, GameSettings.TrafficDensity.HEAVY)
				lobby_settings_updated.emit(GameSettings.time_of_day, GameSettings.traffic_density)
			"start":
				if sender_id != 1:
					return
				in_game = true
				GameSettings.has_user_selection = true
				GameSettings.time_of_day = clampi(int(msg.get("tod", 0)), 0, 3)
				GameSettings.traffic_density = clampi(int(msg.get("density", 0)), GameSettings.TrafficDensity.OFF, GameSettings.TrafficDensity.HEAVY)
				race_starting.emit()
			"host_leave":
				if sender_id == 1:
					leave_lobby("Host closed the lobby.")
			"state":
				var st: Variant = msg.get("state", null)
				if st is Dictionary:
					latest_player_states[sender_id] = st
					player_state_received.emit(sender_id, st as Dictionary)
			"traffic":
				if sender_id != 1:
					return
				var snap: Variant = msg.get("snap", null)
				if snap is Array:
					latest_traffic_snapshot = snap as Array
					traffic_snapshot_received.emit(latest_traffic_snapshot)
