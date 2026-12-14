extends Node3D
class_name OnlineSessionController

## Coordinates online multiplayer inside main.tscn:
## - Staggered starting grid placement & Remote_Players collision bit
## - 20 Hz local car state replication & RemotePlayerCar spawning/interpolation
## - 15 Hz host-synced AI traffic snapshot broadcast & client replica mode

const GameSettings = preload("res://scripts/game_settings.gd")
const RemotePlayerCarScript = preload("res://scripts/remote_player_car.gd")
const TrackShutokuScript = preload("res://scripts/track_shutoku.gd")
const TrafficManagerScript = preload("res://scripts/traffic_manager.gd")

const STATE_SEND_INTERVAL: float = 0.05 # 20 Hz
const TRAFFIC_SEND_INTERVAL: float = 0.0667 # 15 Hz
const MAIN_MENU_SCENE: String = "res://scenes/main_menu.tscn"

signal countdown_changed(text: String)

var _net: Node = null
var _player_car: VehicleBody3D = null
var _track: TrackShutokuScript = null
var _traffic_manager: TrafficManagerScript = null
var _tod: Node = null

var _remote_cars: Dictionary = {} # peer_id -> RemotePlayerCar
var _remote_hl_prev: Dictionary = {}
var _remote_hl_edges: Dictionary = {}

var _state_timer: float = 0.0
var _traffic_timer: float = 0.0
var _elapsed_time: float = 0.0
var _countdown_timer: float = 0.0
var _last_countdown_txt: String = ""


func _ready() -> void:
	_net = get_node_or_null("/root/NetworkManager")
	if _net == null or not _net.call("is_online"):
		set_physics_process(false)
		return

	var root: Node = get_parent()
	if root != null:
		_player_car = root.get_node_or_null("PlayerCar") as VehicleBody3D
		_track = root.get_node_or_null("TrackShutoku") as TrackShutokuScript
		_traffic_manager = root.get_node_or_null("TrafficManager") as TrafficManagerScript
		_tod = root.get_node_or_null("TimeOfDay")

	_setup_local_player_grid()
	_setup_traffic_sync()
	_connect_network_signals()
	_sync_remote_cars(_net.get("players") as Dictionary)
	_countdown_timer = 3.2
	if _player_car != null and _player_car.has_method("set_driving_input_blocked"):
		_player_car.call("set_driving_input_blocked", true)

	var buffered: Dictionary = _net.get("latest_player_states") as Dictionary
	for pid_v: Variant in buffered.keys():
		var pid: int = int(pid_v)
		if _remote_cars.has(pid):
			(_remote_cars[pid] as RemotePlayerCarScript).apply_network_state(buffered[pid_v] as Dictionary)


func _exit_tree() -> void:
	if _net == null or not is_instance_valid(_net):
		return
	if _net.players_updated.is_connected(_on_players_updated):
		_net.players_updated.disconnect(_on_players_updated)
	if _net.player_state_received.is_connected(_on_player_state_received):
		_net.player_state_received.disconnect(_on_player_state_received)
	if _net.lobby_settings_updated.is_connected(_on_lobby_settings_updated):
		_net.lobby_settings_updated.disconnect(_on_lobby_settings_updated)
	if _net.lobby_left.is_connected(_on_lobby_left):
		_net.lobby_left.disconnect(_on_lobby_left)
	if _net.traffic_snapshot_received.is_connected(_on_traffic_snapshot_received):
		_net.traffic_snapshot_received.disconnect(_on_traffic_snapshot_received)
	if _net.traffic_hit_reported.is_connected(_on_traffic_hit_reported):
		_net.traffic_hit_reported.disconnect(_on_traffic_hit_reported)


func _setup_local_player_grid() -> void:
	if _player_car == null:
		return
	_player_car.collision_mask = _player_car.collision_mask | 8 # Add Remote_Players layer
	if _player_car.has_method("apply_paint_preset"):
		_player_car.call("apply_paint_preset", GameSettings.player_paint_index)

	if _track != null:
		var slot: int = int(_net.call("get_local_spawn_slot"))
		var start_proj: Dictionary = _track.project_world_position_to_track(_player_car.global_position)
		var base_dist: float = float(start_proj.get("dist", 0.0))
		var lane_idx: int = slot % 2
		var row: int = slot / 2
		var spawn_dist: float = _track.wrap_track_distance(base_dist - float(row) * 9.0)
		var grid_xform: Transform3D = _track.get_lane_transform(spawn_dist, lane_idx, 0.0, 0.45)
		_player_car.global_transform = grid_xform
		_player_car.linear_velocity = Vector3.ZERO
		_player_car.angular_velocity = Vector3.ZERO


func _setup_traffic_sync() -> void:
	if _traffic_manager == null:
		return
	var is_client_role: bool = bool(_net.call("is_client"))
	_traffic_manager.set_network_replica_mode(is_client_role)
	if not is_client_role:
		_traffic_manager.set_traffic_density(GameSettings.traffic_density)
	else:
		var snap: Array = _net.get("latest_traffic_snapshot") as Array
		if not snap.is_empty():
			_traffic_manager.apply_network_snapshot(snap)


func _connect_network_signals() -> void:
	if not _net.players_updated.is_connected(_on_players_updated):
		_net.players_updated.connect(_on_players_updated)
	if not _net.player_state_received.is_connected(_on_player_state_received):
		_net.player_state_received.connect(_on_player_state_received)
	if not _net.lobby_settings_updated.is_connected(_on_lobby_settings_updated):
		_net.lobby_settings_updated.connect(_on_lobby_settings_updated)
	if not _net.lobby_left.is_connected(_on_lobby_left):
		_net.lobby_left.connect(_on_lobby_left)
	if _net.call("is_client") and not _net.traffic_snapshot_received.is_connected(_on_traffic_snapshot_received):
		_net.traffic_snapshot_received.connect(_on_traffic_snapshot_received)
	if _net.call("is_host") and not _net.traffic_hit_reported.is_connected(_on_traffic_hit_reported):
		_net.traffic_hit_reported.connect(_on_traffic_hit_reported)


func _physics_process(delta: float) -> void:
	if _net == null or not _net.call("is_online") or delta <= 0.0:
		return
	_elapsed_time += delta
	if _countdown_timer > 0.0:
		_countdown_timer = maxf(0.0, _countdown_timer - delta)
		var txt: String = ""
		if _countdown_timer > 2.4:
			txt = "3"
		elif _countdown_timer > 1.6:
			txt = "2"
		elif _countdown_timer > 0.8:
			txt = "1"
		elif _countdown_timer > 0.0:
			txt = "GO!"
			if _player_car != null and _player_car.has_method("set_driving_input_blocked"):
				_player_car.call("set_driving_input_blocked", false)
		else:
			txt = ""
			if _player_car != null and _player_car.has_method("set_driving_input_blocked"):
				_player_car.call("set_driving_input_blocked", false)
		if txt != _last_countdown_txt:
			_last_countdown_txt = txt
			countdown_changed.emit(txt)

	_state_timer += delta
	if _state_timer >= STATE_SEND_INTERVAL:
		_state_timer = 0.0
		_send_local_state()

	if _net.call("is_host") and _traffic_manager != null:
		_feed_remote_players_to_traffic()
		_traffic_timer += delta
		if _traffic_timer >= TRAFFIC_SEND_INTERVAL:
			_traffic_timer = 0.0
			_net.call("broadcast_traffic_snapshot", _traffic_manager.build_network_snapshot())


func _send_local_state() -> void:
	if _player_car == null:
		return
	var steer_val: float = float(_player_car.get("steering"))
	var speed_kmh: float = float(_player_car.get("current_speed_kmh"))
	var brake_val: float = float(_player_car.get("current_brake"))
	var hl_on: bool = bool(_player_car.get("headlights_on"))
	var state: Dictionary = {
		"pos": _player_car.global_position,
		"rot": _player_car.global_transform.basis.get_rotation_quaternion(),
		"vel": _player_car.linear_velocity,
		"steer": steer_val,
		"speed_kmh": speed_kmh,
		"brake": brake_val > 0.08,
		"headlights_on": hl_on,
	}
	_net.call("send_local_car_state", state)


func _feed_remote_players_to_traffic() -> void:
	if _track == null or _traffic_manager == null:
		return
	var remote_list: Array[Dictionary] = []
	for pid_v: Variant in _remote_cars.keys():
		var pid: int = int(pid_v)
		var rcar: RemotePlayerCarScript = _remote_cars[pid] as RemotePlayerCarScript
		if not is_instance_valid(rcar):
			continue
		var proj: Dictionary = _track.project_world_position_to_track(rcar.global_position)
		if proj.is_empty():
			continue
		var hl: bool = rcar._target_headlights
		if not _remote_hl_prev.has(pid):
			_remote_hl_prev[pid] = hl
			_remote_hl_edges[pid] = []
		elif bool(_remote_hl_prev[pid]) != hl:
			_remote_hl_prev[pid] = hl
			(_remote_hl_edges[pid] as Array).append(_elapsed_time)
		var edges: Array = _remote_hl_edges[pid] as Array
		while not edges.is_empty() and (_elapsed_time - float(edges[0])) > 1.5:
			edges.pop_front()
		var fwd: Vector3 = proj["forward"] as Vector3
		var spd_ms: float = maxf(0.0, rcar._target_vel.dot(fwd))
		remote_list.append({
			"dist": float(proj["dist"]),
			"lane": int(proj["lane_index"]),
			"lateral": float(proj["lateral_offset"]),
			"speed_ms": spd_ms,
			"flashing_highbeams": edges.size() >= 2,
		})
	_traffic_manager.set_remote_players_state(remote_list)


func _sync_remote_cars(players_dict: Dictionary) -> void:
	var local_id: int = int(_net.call("get_local_peer_id"))
	for existing_id_v: Variant in _remote_cars.keys():
		var eid: int = int(existing_id_v)
		if not players_dict.has(eid) or eid == local_id:
			var old_car: Node = _remote_cars[eid] as Node
			if is_instance_valid(old_car):
				old_car.queue_free()
			_remote_cars.erase(eid)
			_remote_hl_prev.erase(eid)
			_remote_hl_edges.erase(eid)

	for pid_v: Variant in players_dict.keys():
		var pid: int = int(pid_v)
		if pid == local_id:
			continue
		var info: Dictionary = players_dict[pid_v] as Dictionary
		var p_name: String = String(info.get("name", "Driver"))
		var p_paint: int = int(info.get("paint_index", 0))
		var p_car: int = int(info.get("car_index", 0))
		if _remote_cars.has(pid):
			var existing: RemotePlayerCarScript = _remote_cars[pid] as RemotePlayerCarScript
			existing.configure_player(pid, p_name, p_paint, p_car)
		else:
			var rcar: RemotePlayerCarScript = RemotePlayerCarScript.new()
			rcar.name = "RemotePlayer_%d" % pid
			rcar.configure_player(pid, p_name, p_paint, p_car)
			add_child(rcar)
			var slot: int = int(info.get("spawn_slot", 0))
			if _track != null and _player_car != null:
				var base_proj: Dictionary = _track.project_world_position_to_track(_player_car.global_position)
				var base_dist: float = float(base_proj.get("dist", 0.0))
				var s_dist: float = _track.wrap_track_distance(base_dist - float(slot / 2) * 9.0)
				rcar.global_transform = _track.get_lane_transform(s_dist, slot % 2, 0.0, 0.02)
			_remote_cars[pid] = rcar


func _on_players_updated(players_dict: Dictionary) -> void:
	_sync_remote_cars(players_dict)


func _on_player_state_received(peer_id: int, state: Dictionary) -> void:
	if _remote_cars.has(peer_id):
		(_remote_cars[peer_id] as RemotePlayerCarScript).apply_network_state(state)


func _on_lobby_settings_updated(tod: int, density: int) -> void:
	if _tod != null and "time_of_day" in _tod:
		_tod.set("time_of_day", tod)
	if _traffic_manager != null:
		_traffic_manager.set_traffic_density(density)


func _on_traffic_snapshot_received(snapshot: Array) -> void:
	if _traffic_manager != null:
		_traffic_manager.apply_network_snapshot(snapshot)


func _on_traffic_hit_reported(pool_idx: int, impulse_vel: Vector3, hit_world_pos: Vector3) -> void:
	if _traffic_manager != null:
		_traffic_manager.apply_remote_traffic_hit(pool_idx, impulse_vel, hit_world_pos)


func _on_lobby_left(reason: String) -> void:
	GameSettings.last_disconnect_reason = reason
	get_tree().paused = false
	get_tree().change_scene_to_file(MAIN_MENU_SCENE)


func get_standings() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if _net == null or _track == null or _player_car == null:
		return rows
	var loop_len: float = _track.get_loop_length()
	if loop_len <= 10.0:
		return rows
	var local_proj: Dictionary = _track.project_world_position_to_track(_player_car.global_position)
	var local_dist: float = float(local_proj.get("dist", 0.0))
	var local_id: int = int(_net.call("get_local_peer_id"))
	var players_dict: Dictionary = _net.get("players") as Dictionary

	for pid_v: Variant in players_dict.keys():
		var pid: int = int(pid_v)
		var info: Dictionary = players_dict[pid_v] as Dictionary
		var p_name: String = String(info.get("name", "Driver"))
		var gap_m: float = 0.0
		if pid != local_id and _remote_cars.has(pid):
			var rcar: Node3D = _remote_cars[pid] as Node3D
			if is_instance_valid(rcar):
				var rp: Dictionary = _track.project_world_position_to_track(rcar.global_position)
				var rd: float = float(rp.get("dist", local_dist))
				gap_m = fposmod(rd - local_dist + loop_len * 0.5, loop_len) - loop_len * 0.5
		var gap_str: String = "YOU" if pid == local_id else ("%+dm" % int(roundf(gap_m)))
		rows.append({"id": pid, "gap": gap_m, "label": "%s  [%s]" % [p_name, gap_str]})

	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["gap"]) > float(b["gap"]))
	return rows
