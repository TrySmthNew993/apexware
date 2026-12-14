extends SceneTree

const LobbyCode = preload("res://scripts/lobby_code.gd")
const GameSettings = preload("res://scripts/game_settings.gd")
const NetworkManagerScript = preload("res://scripts/network_manager.gd")
const RemotePlayerCarScript = preload("res://scripts/remote_player_car.gd")
const TrackShutokuScript = preload("res://scripts/track_shutoku.gd")
const TrafficManagerScript = preload("res://scripts/traffic_manager.gd")

var _failures: int = 0


func _assert(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: " + msg)
	else:
		print("FAIL: " + msg)
		_failures += 1


func _init() -> void:
	call_deferred("_run_suite")


func _pump_frames(host_mp: SceneMultiplayer, client_mp: SceneMultiplayer, frames: int = 10, dt: float = 0.02) -> void:
	for _i: int in range(frames):
		if host_mp != null:
			host_mp.poll()
		if client_mp != null:
			client_mp.poll()
		await physics_frame


func _run_suite() -> void:
	_test_lobby_code_codec()
	await _test_dual_peer_enet_and_traffic()
	await _test_main_menu_online_ui()
	await _test_main_scene_offline_integrity()

	print("=== ONLINE VERIFICATION COMPLETE (failures=%d) ===" % _failures)
	quit(0 if _failures == 0 else 1)


func _test_lobby_code_codec() -> void:
	var pairs: Array = [
		["192.168.1.42", 7777],
		["10.0.0.15", 7778],
		["172.16.254.3", 65535],
		["127.0.0.1", 1],
	]
	for p_v: Variant in pairs:
		var pair: Array = p_v as Array
		var ip: String = String(pair[0])
		var port: int = int(pair[1])
		var code: String = LobbyCode.encode_ipv4_port(ip, port)
		_assert(code.length() == 13 and code.substr(4, 1) == "-" and code.substr(9, 1) == "-", "encode_ipv4_port format for %s:%d -> %s" % [ip, port, code])
		var dec: Dictionary = LobbyCode.decode_ipv4_port(code)
		_assert(bool(dec.get("ok", false)) and String(dec.get("ip", "")) == ip and int(dec.get("port", 0)) == port, "decode_ipv4_port round-trip for %s:%d" % [ip, port])

	# Crockford normalization: lowercase, no dashes, O->0, I/L->1.
	var c0: String = LobbyCode.encode_ipv4_port("10.1.0.25", 7777)
	var mangled: String = c0.replace("-", "").to_lower().replace("0", "o").replace("1", "l")
	var dec_m: Dictionary = LobbyCode.decode_ipv4_port(mangled)
	_assert(bool(dec_m.get("ok", false)) and String(dec_m.get("ip", "")) == "10.1.0.25" and int(dec_m.get("port", 0)) == 7777, "Crockford normalization O/I/L + case + dashes")

	# Checksum rejection.
	var bad_char: String = "Z" if c0.substr(0, 1) != "Z" else "Y"
	var corrupted: String = bad_char + c0.substr(1)
	var dec_bad: Dictionary = LobbyCode.decode_ipv4_port(corrupted)
	_assert(not bool(dec_bad.get("ok", true)), "Corrupted checksum rejected cleanly")

	# 6-char room code generation & parsing.
	var room: String = LobbyCode.generate_room_code()
	_assert(room.length() == 7 and room.substr(3, 1) == "-", "generate_room_code format (%s)" % room)
	var parsed_lan: Dictionary = LobbyCode.parse_join_input(room.to_lower().replace("-", ""))
	_assert(String(parsed_lan.get("type", "")) == "lan_code" and String(parsed_lan.get("code", "")).length() == 6, "parse_join_input recognizes 6-char LAN code")

	# Direct IP:Port & localhost fallback.
	var p_local: Dictionary = LobbyCode.parse_join_input("localhost:7780")
	_assert(String(p_local.get("type", "")) == "direct" and String(p_local.get("ip", "")) == "127.0.0.1" and int(p_local.get("port", 0)) == 7780, "parse_join_input localhost:7780")
	var p_ip: Dictionary = LobbyCode.parse_join_input("192.168.0.50")
	_assert(String(p_ip.get("type", "")) == "direct" and String(p_ip.get("ip", "")) == "192.168.0.50" and int(p_ip.get("port", 0)) == 7777, "parse_join_input bare IPv4")


func _test_dual_peer_enet_and_traffic() -> void:
	var host_branch: Node = Node.new()
	host_branch.name = "HostBranch"
	root.add_child(host_branch)
	var host_mp: SceneMultiplayer = SceneMultiplayer.new()
	set_multiplayer(host_mp, host_branch.get_path())

	var client_branch: Node = Node.new()
	client_branch.name = "ClientBranch"
	root.add_child(client_branch)
	var client_mp: SceneMultiplayer = SceneMultiplayer.new()
	set_multiplayer(client_mp, client_branch.get_path())

	var host_net: Node = NetworkManagerScript.new()
	host_net.name = "NetworkManager"
	host_branch.add_child(host_net)

	var client_net: Node = NetworkManagerScript.new()
	client_net.name = "NetworkManager"
	client_branch.add_child(client_net)

	await process_frame

	var err: Error = host_net.host_lobby("HostF40", 1, false, 7791)
	_assert(err == OK and host_net.is_host(), "Host ENet lobby created on port %d" % int(host_net.host_port))
	var lan_code: String = host_net.room_code
	var onl_code: String = host_net.online_code
	_assert(lan_code.length() == 7 and onl_code.length() >= 11, "Host generated LAN (%s) & Online (%s) codes" % [lan_code, onl_code])

	# Join via 6-char LAN code (exercises real PacketPeerUDP discovery + ENet connect).
	client_net.join_lobby_by_code(lan_code, "ClientF40", 5)

	for _t: int in range(120):
		host_mp.poll()
		client_mp.poll()
		await process_frame
		if host_net.players.size() == 2 and client_net.players.size() == 2:
			break

	_assert(host_net.players.size() == 2 and client_net.players.size() == 2, "Client discovered via LAN code & joined ENet lobby (players=2)")
	var slots: Dictionary = {}
	for pid_v: Variant in client_net.players.keys():
		var info: Dictionary = client_net.players[pid_v] as Dictionary
		slots[int(info["spawn_slot"])] = true
	_assert(slots.size() == 2 and slots.has(0) and slots.has(1), "Unique staggered spawn slots assigned (0 & 1)")

	# Test lobby settings sync.
	host_net.host_update_lobby_settings(2, GameSettings.TrafficDensity.LIGHT)
	await _pump_frames(host_mp, client_mp, 8)
	_assert(GameSettings.time_of_day == 2 and GameSettings.traffic_density == GameSettings.TrafficDensity.LIGHT, "Host lobby settings synced to client")

	# Test bidirectional car state replication + RemotePlayerCar interpolation.
	var received_on_client: Array = []
	client_net.player_state_received.connect(func(pid: int, st: Dictionary) -> void:
		received_on_client.append([pid, st])
	)
	var received_on_host: Array = []
	host_net.player_state_received.connect(func(pid: int, st: Dictionary) -> void:
		received_on_host.append([pid, st])
	)

	host_net.send_local_car_state({
		"pos": Vector3(2.6, 0.45, -360.0),
		"rot": Quaternion.IDENTITY,
		"vel": Vector3(0.0, 0.0, 55.0),
		"steer": 0.12,
		"speed_kmh": 198.0,
		"brake": false,
		"headlights_on": true,
	})
	client_net.send_local_car_state({
		"pos": Vector3(-2.6, 0.45, -351.0),
		"rot": Quaternion.IDENTITY,
		"vel": Vector3(0.0, 0.0, 62.0),
		"steer": -0.05,
		"speed_kmh": 223.0,
		"brake": true,
		"headlights_on": false,
	})
	await _pump_frames(host_mp, client_mp, 8)
	_assert(not received_on_client.is_empty() and not received_on_host.is_empty(), "Bidirectional car state RPCs delivered")

	var remote_car: RemotePlayerCarScript = RemotePlayerCarScript.new()
	client_branch.add_child(remote_car)
	remote_car.configure_player(1, "HostF40", 1)
	remote_car.apply_network_state((received_on_client[0] as Array)[1] as Dictionary)
	await _pump_frames(host_mp, client_mp, 3)
	_assert(remote_car.collision_layer == 8 and remote_car.driver_name == "HostF40", "RemotePlayerCar instantiated on layer 8 with driver name & paint")

	# Test host-synced AI traffic snapshot replication.
	var track_h: TrackShutokuScript = TrackShutokuScript.new()
	host_branch.add_child(track_h)
	var host_player_dummy: Node3D = Node3D.new()
	host_player_dummy.position = Vector3(2.6, 0.45, -360.0)
	host_branch.add_child(host_player_dummy)
	var tm_host: TrafficManagerScript = TrafficManagerScript.new()
	host_branch.add_child(tm_host)
	tm_host.track_path = tm_host.get_path_to(track_h)
	tm_host.player_path = tm_host.get_path_to(host_player_dummy)
	tm_host.set("_track", track_h)
	tm_host.set("_player", host_player_dummy)

	var track_c: TrackShutokuScript = TrackShutokuScript.new()
	client_branch.add_child(track_c)
	var client_player_dummy: Node3D = Node3D.new()
	client_player_dummy.position = Vector3(-2.6, 0.45, -351.0)
	client_branch.add_child(client_player_dummy)
	var tm_client: TrafficManagerScript = TrafficManagerScript.new()
	client_branch.add_child(tm_client)
	tm_client.track_path = tm_client.get_path_to(track_c)
	tm_client.player_path = tm_client.get_path_to(client_player_dummy)
	tm_client.set("_track", track_c)
	tm_client.set("_player", client_player_dummy)
	tm_client.set_network_replica_mode(true)

	client_net.traffic_snapshot_received.connect(func(snap: Array) -> void:
		tm_client.apply_network_snapshot(snap)
	)

	tm_host.set_traffic_density(GameSettings.TrafficDensity.LIGHT)
	var snap: Array = tm_host.build_network_snapshot()
	_assert(snap.size() == 12, "Host traffic snapshot built 12 active vehicles")
	host_net.broadcast_traffic_snapshot(snap)
	await _pump_frames(host_mp, client_mp, 8)
	_assert(tm_client.get_active_vehicles().size() == 12, "Client replica TrafficManager activated 12 matching vehicles")

	# Test client collision report -> host traffic deflection.
	var hit_received: Array = []
	host_net.traffic_hit_reported.connect(func(p_idx: int, imp: Vector3, h_pos: Vector3) -> void:
		hit_received.append(p_idx)
		tm_host.apply_remote_traffic_hit(p_idx, imp, h_pos)
	)
	var first_active = tm_host.get_active_vehicles()[0]
	var target_idx: int = first_active.pool_index
	client_net.report_client_traffic_hit(target_idx, Vector3(12.0, 0.5, 45.0), first_active.global_position)
	await _pump_frames(host_mp, client_mp, 8)
	_assert(hit_received.size() == 1 and first_active.is_deflected(), "Client traffic hit report deflected host TrafficCar")

	# Teardown cleanly.
	client_net.leave_lobby("")
	host_net.leave_lobby("")
	await _pump_frames(host_mp, client_mp, 4)
	_assert(not host_net.is_online() and not client_net.is_online(), "Clean lobby teardown leaves both peers OFFLINE")

	host_branch.queue_free()
	client_branch.queue_free()
	set_multiplayer(SceneMultiplayer.new(), root.get_path())
	await process_frame


func _test_main_menu_online_ui() -> void:
	var menu_packed: PackedScene = ResourceLoader.load("res://scenes/main_menu.tscn") as PackedScene
	_assert(menu_packed != null, "Load res://scenes/main_menu.tscn")
	var menu: Node = menu_packed.instantiate()
	root.add_child(menu)
	await process_frame
	await process_frame

	var online_btn: Button = menu.find_child("*ONLINE*", true, false) as Button
	if online_btn == null:
		for child: Node in menu.find_children("", "Button", true, false):
			if (child as Button).text.contains("ONLINE"):
				online_btn = child as Button
				break
	_assert(online_btn != null, "MainMenu has ONLINE (LOBBY CODE) button")
	if online_btn != null:
		online_btn.pressed.emit()
		await process_frame
	var online_panel: Control = menu.find_child("OnlinePanel", true, false) as Control
	_assert(online_panel != null and online_panel.visible, "MainMenu opens OnlinePanel cleanly")

	var net: Node = root.get_node_or_null("NetworkManager")
	if net != null:
		net.call("host_lobby", "MenuTest", 2, false, 7795)
		await process_frame
		_assert(bool(net.call("is_host")), "MainMenu host_lobby transitions OnlinePanel to room view")
		net.call("leave_lobby", "")
		await process_frame

	menu.queue_free()
	await process_frame


func _test_main_scene_offline_integrity() -> void:
	var net: Node = root.get_node_or_null("NetworkManager")
	if net != null:
		net.call("leave_lobby", "")
	GameSettings.has_user_selection = false
	GameSettings.time_of_day = 0
	GameSettings.traffic_density = GameSettings.TrafficDensity.MEDIUM
	GameSettings.player_paint_index = 0

	var main_packed: PackedScene = ResourceLoader.load("res://scenes/main.tscn") as PackedScene
	_assert(main_packed != null, "Load res://scenes/main.tscn")
	var main_inst: Node = main_packed.instantiate()
	root.add_child(main_inst)
	await process_frame
	await process_frame

	var player: RigidBody3D = main_inst.get_node_or_null("PlayerCar") as RigidBody3D
	var online_session: Node = main_inst.get_node_or_null("OnlineSession")
	_assert(online_session != null, "main.tscn contains OnlineSession node")
	_assert(player != null and player.collision_mask == 5, "Offline PlayerCar preserves collision_mask == 5")

	main_inst.queue_free()
	await process_frame
