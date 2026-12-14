extends Node3D
class_name TrafficManager

## Dynamic pooled ring manager for Shutoku C1 Japanese highway AI traffic.
## Maintains up to 32 pooled TrafficCar RigidBody3D nodes around the player,
## handles density scaling, ahead recycling, spatial lane/yield queries, and near-miss detection.

const GameSettings = preload("res://scripts/game_settings.gd")
const TrafficCarScript = preload("res://scripts/traffic_car.gd")

const MAX_POOL_SIZE: int = 32
const SAFETY_BUBBLE_REAR_M: float = 30.0
const SAFETY_BUBBLE_AHEAD_M: float = 75.0
const INITIAL_REAR_SPAN_M: float = 150.0
const HIGHBEAM_FLASH_WINDOW_S: float = 1.5
const NEAR_MISS_MIN_SPEED_KMH: float = 110.0
const NEAR_MISS_MAX_CLEARANCE_M: float = 1.45
const NEAR_MISS_COOLDOWN_S: float = 3.5

const ARCHETYPE_CYCLE: Array[int] = [
	TrafficCarScript.Archetype.SEDAN,
	TrafficCarScript.Archetype.KEI_VAN,
	TrafficCarScript.Archetype.COUPE,
	TrafficCarScript.Archetype.SUV_90S,
	TrafficCarScript.Archetype.BOX_TRUCK,
	TrafficCarScript.Archetype.SEDAN,
	TrafficCarScript.Archetype.COUPE,
	TrafficCarScript.Archetype.SUV_90S,
]

const JDM_PAINT_PALETTE: Array[Color] = [
	Color(0.90, 0.90, 0.88, 1.0), # Championship White
	Color(0.68, 0.71, 0.75, 1.0), # Sonic Silver
	Color(0.08, 0.09, 0.11, 1.0), # Obsidian Black
	Color(0.11, 0.24, 0.56, 1.0), # Bayside Blue
	Color(0.48, 0.08, 0.11, 1.0), # Wine Red
	Color(0.24, 0.26, 0.29, 1.0), # Gunmetal Grey
	Color(0.10, 0.26, 0.18, 1.0), # British / JDM Forest Green
	Color(0.76, 0.72, 0.62, 1.0), # Pearl Champagne
]

@export var track_path: NodePath = NodePath("../TrackShutoku")
@export var player_path: NodePath = NodePath("../PlayerCar")
@export var spawn_radius_m: float = 450.0
@export var despawn_radius_m: float = 180.0

signal near_miss_triggered(speed_kmh: float, clearance_m: float)

var _track: TrackShutoku = null
var _player: Node3D = null
var _pool: Array[TrafficCarScript] = []
var _density: int = GameSettings.TrafficDensity.MEDIUM
var _loop_length: float = 0.0

var _player_dist: float = 0.0
var _player_lane: int = 0
var _player_lateral: float = -2.6
var _player_speed_ms: float = 0.0

var _elapsed_time: float = 0.0
var _prev_headlights_on: bool = true
var _headlight_edge_times: Array[float] = []
var _near_miss_cooldowns: Dictionary = {}
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var is_network_replica: bool = false
var _remote_players: Array[Dictionary] = []
var _recycle_anchor_toggle: int = 0


func _ready() -> void:
	_rng.seed = 0x544F4B59
	_track = get_node_or_null(track_path) as TrackShutoku
	_player = get_node_or_null(player_path) as Node3D

	if _track != null:
		_loop_length = _track.get_loop_length()

	if _player != null and "headlights_on" in _player:
		_prev_headlights_on = bool(_player.get("headlights_on"))

	_build_pool()
	_update_player_state(0.0)
	set_traffic_density(GameSettings.traffic_density)


func _build_pool() -> void:
	if not _pool.is_empty():
		return
	for i: int in range(MAX_POOL_SIZE):
		var car: TrafficCarScript = TrafficCarScript.new()
		car.name = "TrafficCar_%02d" % i
		var arch: int = ARCHETYPE_CYCLE[i % ARCHETYPE_CYCLE.size()]
		var paint_idx: int = (i * 3 + (i / 5)) % JDM_PAINT_PALETTE.size()
		var paint: Color = JDM_PAINT_PALETTE[paint_idx]
		if arch == TrafficCarScript.Archetype.BOX_TRUCK:
			paint = Color(0.86, 0.87, 0.89, 1.0) if (i % 2 == 0) else Color(0.16, 0.25, 0.42, 1.0)
		car.archetype = arch
		car.pool_index = i
		car.set_meta("paint_idx", paint_idx)
		add_child(car)
		car.setup_refs(_track, self)
		car.configure_archetype(arch, paint)
		car.deactivate()
		_pool.append(car)


func set_traffic_density(density: int) -> void:
	_density = clampi(density, GameSettings.TrafficDensity.OFF, GameSettings.TrafficDensity.HEAVY)
	GameSettings.traffic_density = _density
	if is_network_replica:
		if _density == GameSettings.TrafficDensity.OFF:
			for car: TrafficCarScript in _pool:
				car.deactivate()
		return
	_update_player_state(0.0)
	_populate_initial_ring()


func set_network_replica_mode(enabled: bool) -> void:
	is_network_replica = enabled
	for car: TrafficCarScript in _pool:
		if is_instance_valid(car):
			car.set_network_replica_mode(enabled)
			if enabled:
				car.deactivate()


func set_remote_players_state(remote_list: Array[Dictionary]) -> void:
	_remote_players = remote_list


func build_network_snapshot() -> Array:
	var snap: Array = []
	for car: TrafficCarScript in _pool:
		if not is_instance_valid(car) or not car.is_active:
			continue
		var flags: int = 0
		if car.is_braking:
			flags |= 1
		if car.blinker_state < 0:
			flags |= 2
		elif car.blinker_state > 0:
			flags |= 4
		if car.is_deflected():
			flags |= 8
		var paint_idx: int = int(car.get_meta("paint_idx", 0))
		snap.append([
			car.pool_index,
			car.archetype,
			paint_idx,
			car.global_position,
			car.global_transform.basis.get_rotation_quaternion(),
			car.linear_velocity,
			flags,
		])
	return snap


func apply_network_snapshot(snapshot: Array) -> void:
	if not is_network_replica:
		return
	var seen: Dictionary = {}
	for entry_v: Variant in snapshot:
		if not (entry_v is Array):
			continue
		var entry: Array = entry_v as Array
		if entry.size() < 7:
			continue
		var p_idx: int = int(entry[0])
		if p_idx < 0 or p_idx >= _pool.size():
			continue
		seen[p_idx] = true
		var arch: int = int(entry[1])
		var paint_idx: int = clampi(int(entry[2]), 0, JDM_PAINT_PALETTE.size() - 1)
		var paint_col: Color = JDM_PAINT_PALETTE[paint_idx]
		if arch == TrafficCarScript.Archetype.BOX_TRUCK:
			paint_col = Color(0.86, 0.87, 0.89, 1.0) if (p_idx % 2 == 0) else Color(0.16, 0.25, 0.42, 1.0)
		var pos: Vector3 = entry[3] as Vector3
		var rot: Quaternion = entry[4] as Quaternion
		var vel: Vector3 = entry[5] as Vector3
		var flags: int = int(entry[6])
		var braking: bool = (flags & 1) != 0
		var blinker: int = -1 if (flags & 2) != 0 else (1 if (flags & 4) != 0 else 0)
		var deflected: bool = (flags & 8) != 0
		_pool[p_idx].apply_network_snapshot(arch, paint_col, pos, rot, vel, braking, blinker, deflected)

	for car: TrafficCarScript in _pool:
		if car.is_active and not seen.has(car.pool_index):
			car.deactivate()


func report_replica_collision(pool_idx: int, impulse_vel: Vector3, hit_pos: Vector3) -> void:
	var net: Node = get_node_or_null("/root/NetworkManager")
	if net != null and net.has_method("report_client_traffic_hit"):
		net.call("report_client_traffic_hit", pool_idx, impulse_vel, hit_pos)


func apply_remote_traffic_hit(pool_idx: int, impulse_vel: Vector3, hit_pos: Vector3) -> void:
	if is_network_replica or pool_idx < 0 or pool_idx >= _pool.size():
		return
	var car: TrafficCarScript = _pool[pool_idx]
	if is_instance_valid(car) and car.is_active:
		car.apply_remote_collision(impulse_vel, hit_pos)


func get_active_vehicles() -> Array[TrafficCarScript]:
	var active: Array[TrafficCarScript] = []
	for car: TrafficCarScript in _pool:
		if is_instance_valid(car) and car.is_active:
			active.append(car)
	return active


func _physics_process(delta: float) -> void:
	if delta <= 0.0 or _track == null:
		return
	_elapsed_time += delta
	_update_player_state(delta)
	if not is_network_replica:
		step_recycle_check()
	_update_near_misses(delta)


func _update_player_state(_delta: float) -> void:
	if _track == null:
		return
	if _loop_length <= 0.0:
		_loop_length = _track.get_loop_length()
	if _player == null or not is_instance_valid(_player):
		return

	var proj: Dictionary = _track.project_world_position_to_track(_player.global_position)
	if not proj.is_empty():
		_player_dist = float(proj["dist"])
		_player_lane = int(proj["lane_index"])
		_player_lateral = float(proj["lateral_offset"])
		var fwd: Vector3 = proj["forward"] as Vector3
		if _player is RigidBody3D:
			_player_speed_ms = maxf(0.0, (_player as RigidBody3D).linear_velocity.dot(fwd))
		elif "current_speed_kmh" in _player:
			_player_speed_ms = float(_player.get("current_speed_kmh")) / 3.6

	if "headlights_on" in _player:
		var hl: bool = bool(_player.get("headlights_on"))
		if hl != _prev_headlights_on:
			_prev_headlights_on = hl
			_headlight_edge_times.append(_elapsed_time)

	while not _headlight_edge_times.is_empty() and (_elapsed_time - _headlight_edge_times[0]) > HIGHBEAM_FLASH_WINDOW_S:
		_headlight_edge_times.pop_front()


func _is_player_flashing_highbeams() -> bool:
	return _headlight_edge_times.size() >= 2


func wrap_signed(delta_d: float) -> float:
	if _loop_length <= 0.0:
		return delta_d
	var half: float = _loop_length * 0.5
	return fposmod(delta_d + half, _loop_length) - half


func _populate_initial_ring() -> void:
	for car: TrafficCarScript in _pool:
		car.deactivate()
	_near_miss_cooldowns.clear()

	if _track == null:
		return
	if _loop_length <= 0.0:
		_loop_length = _track.get_loop_length()

	var target_count: int = mini(GameSettings.get_traffic_target_count(_density), _pool.size())
	if target_count <= 0:
		return

	# Partition vehicles across left (slow) and right (fast) lanes respecting preferred lanes.
	var lane_cars: Array = [[], []]
	var balance_toggle: int = 0
	for i: int in range(target_count):
		var car: TrafficCarScript = _pool[i]
		var lane: int = car.preferred_lane
		if lane < 0:
			lane = balance_toggle % 2
			balance_toggle += 1
		# Keep lanes balanced when target_count == 32 (max 16 per lane).
		if (lane_cars[lane] as Array).size() >= ceili(float(target_count) * 0.5):
			lane = 1 - lane
		(lane_cars[lane] as Array).append(car)

	# Build stratified distance slots in [-150..-30] and [+75..+spawn_radius_m] per lane.
	var rear_span: float = maxf(0.0, INITIAL_REAR_SPAN_M - SAFETY_BUBBLE_REAR_M)
	var front_span: float = maxf(10.0, spawn_radius_m - SAFETY_BUBBLE_AHEAD_M)
	var total_usable: float = rear_span + front_span

	for lane_idx: int in range(TrackShutoku.LANE_COUNT):
		var cars_in_lane: Array = lane_cars[lane_idx] as Array
		var count: int = cars_in_lane.size()
		if count == 0:
			continue

		var step: float = total_usable / float(count)
		var placed_offsets: Array[float] = []
		for j: int in range(count):
			var car: TrafficCarScript = cars_in_lane[j] as TrafficCarScript
			var base_u: float = (float(j) + 0.5) * step
			var jitter: float = _rng.randf_range(-minf(2.0, step * 0.15), minf(2.0, step * 0.15))
			var u: float = clampf(base_u + jitter, 1.0, total_usable - 1.0)

			var rel_offset: float
			if u < rear_span:
				rel_offset = -INITIAL_REAR_SPAN_M + u
				rel_offset = clampf(rel_offset, -INITIAL_REAR_SPAN_M, -SAFETY_BUBBLE_REAR_M - 3.0)
			else:
				rel_offset = SAFETY_BUBBLE_AHEAD_M + (u - rear_span)
				rel_offset = clampf(rel_offset, SAFETY_BUBBLE_AHEAD_M + 3.0, spawn_radius_m - 3.0)

			# Enforce >= 26m longitudinal spacing inside the lane.
			for existing_off: float in placed_offsets:
				if absf(rel_offset - existing_off) < 26.0:
					if rel_offset >= existing_off:
						rel_offset = existing_off + 26.0
					else:
						rel_offset = existing_off - 26.0
			if rel_offset > -SAFETY_BUBBLE_REAR_M and rel_offset < SAFETY_BUBBLE_AHEAD_M:
				rel_offset = SAFETY_BUBBLE_AHEAD_M + 4.0
			placed_offsets.append(rel_offset)

			var spawn_dist: float = _track.wrap_track_distance(_player_dist + rel_offset)
			var spec: Dictionary = TrafficCarScript.ARCHETYPE_SPECS[car.archetype]
			var min_s: float = float(spec["min_kmh"]) / 3.6
			var max_s: float = float(spec["max_kmh"]) / 3.6
			var lane_bias: float = 0.25 if lane_idx == TrackShutoku.LANE_LEFT_SLOW else 0.78
			var spd: float = lerpf(min_s, max_s, clampf(lane_bias + _rng.randf_range(-0.18, 0.18), 0.0, 1.0))
			car.activate_at(spawn_dist, lane_idx, spd)


func step_recycle_check() -> void:
	if _track == null or is_network_replica:
		return
	var recycle_list: Array[TrafficCarScript] = []
	for car: TrafficCarScript in _pool:
		if not car.is_active:
			continue
		var keep_car: bool = false
		var d_rel: float = wrap_signed(car.track_dist - _player_dist)
		if d_rel >= -despawn_radius_m and d_rel <= (spawn_radius_m + 40.0):
			keep_car = true
		if not keep_car:
			for rp: Dictionary in _remote_players:
				var rp_d: float = wrap_signed(car.track_dist - float(rp.get("dist", 0.0)))
				if rp_d >= -despawn_radius_m and rp_d <= (spawn_radius_m + 40.0):
					keep_car = true
					break
		if not keep_car:
			recycle_list.append(car)

	for car: TrafficCarScript in recycle_list:
		_recycle_car_ahead(car)


func request_recycle(car: TrafficCarScript) -> void:
	if car == null or not car.is_active:
		return
	_recycle_car_ahead(car)


func _recycle_car_ahead(car: TrafficCarScript) -> void:
	if _track == null:
		return
	var anchor_dist: float = _player_dist
	if not _remote_players.is_empty():
		var idx: int = _recycle_anchor_toggle % (_remote_players.size() + 1)
		_recycle_anchor_toggle += 1
		if idx > 0:
			anchor_dist = float(_remote_players[idx - 1].get("dist", _player_dist))
	var pref: int = car.preferred_lane if car.preferred_lane >= 0 else _rng.randi_range(0, 1)
	var lanes_to_try: Array[int] = [pref, 1 - pref]
	var min_ahead: float = 95.0
	var max_ahead: float = maxf(min_ahead + 40.0, spawn_radius_m)

	var placed: bool = false
	for min_clearance: float in [22.0, 16.0]:
		for lane_idx: int in lanes_to_try:
			for attempt: int in range(12):
				var t: float = float(attempt) / 11.0
				# Bias placements toward the far edge of the spawn window, scanning inward.
				var rel_d: float = lerpf(max_ahead - 8.0, min_ahead + 4.0, t) + _rng.randf_range(-8.0, 8.0)
				rel_d = clampf(rel_d, min_ahead, max_ahead)
				var cand_dist: float = _track.wrap_track_distance(anchor_dist + rel_d)
				if _is_spawn_slot_clear(cand_dist, lane_idx, min_clearance, car):
					var spec: Dictionary = TrafficCarScript.ARCHETYPE_SPECS[car.archetype]
					var min_s: float = float(spec["min_kmh"]) / 3.6
					var max_s: float = float(spec["max_kmh"]) / 3.6
					var spd: float = _rng.randf_range(min_s, max_s)
					car.activate_at(cand_dist, lane_idx, spd)
					placed = true
					break
			if placed:
				break
		if placed:
			break

	if not placed:
		var fallback_dist: float = _track.wrap_track_distance(anchor_dist + max_ahead - 12.0)
		var spec_fb: Dictionary = TrafficCarScript.ARCHETYPE_SPECS[car.archetype]
		var spd_fb: float = float(spec_fb["min_kmh"]) / 3.6
		car.activate_at(fallback_dist, pref, spd_fb)


func _is_spawn_slot_clear(cand_dist: float, lane_idx: int, min_clearance: float, ignore_car: TrafficCarScript) -> bool:
	var d_local: float = wrap_signed(cand_dist - _player_dist)
	if d_local > -SAFETY_BUBBLE_REAR_M and d_local < SAFETY_BUBBLE_AHEAD_M:
		return false
	for rp: Dictionary in _remote_players:
		var d_rp: float = wrap_signed(cand_dist - float(rp.get("dist", 0.0)))
		if d_rp > -SAFETY_BUBBLE_REAR_M and d_rp < SAFETY_BUBBLE_AHEAD_M:
			return false
	for other: TrafficCarScript in _pool:
		if not other.is_active or other == ignore_car:
			continue
		if other.current_lane != lane_idx and other.target_lane != lane_idx:
			continue
		if absf(wrap_signed(other.track_dist - cand_dist)) < min_clearance:
			return false
	return true


func get_lead_vehicle_info(car: TrafficCarScript, lane_idx: int) -> Dictionary:
	var best_gap: float = 999.0
	var best_speed: float = 0.0
	var best_is_player: bool = false
	var my_half_l: float = car.dimensions.z * 0.5

	for other: TrafficCarScript in _pool:
		if not other.is_active or other == car:
			continue
		if other.current_lane != lane_idx and not (other.target_lane == lane_idx and other.blinker_state != 0):
			continue
		var d_rel: float = wrap_signed(other.track_dist - car.track_dist)
		if d_rel > 0.0 and d_rel < 140.0:
			var bumper_gap: float = maxf(0.1, d_rel - (my_half_l + other.dimensions.z * 0.5))
			if bumper_gap < best_gap:
				best_gap = bumper_gap
				best_speed = other.current_speed_ms
				best_is_player = false

	if _player != null and is_instance_valid(_player):
		var lane_lat: float = TrackShutoku.LANE_LATERAL_OFFSETS[clampi(lane_idx, 0, TrackShutoku.LANE_COUNT - 1)]
		if _player_lane == lane_idx or absf(_player_lateral - lane_lat) < 2.1:
			var d_p: float = wrap_signed(_player_dist - car.track_dist)
			if d_p > 0.0 and d_p < 140.0:
				var p_gap: float = maxf(0.1, d_p - (my_half_l + 2.25))
				if p_gap < best_gap:
					best_gap = p_gap
					best_speed = _player_speed_ms
					best_is_player = true

	for rp: Dictionary in _remote_players:
		var lane_lat_r: float = TrackShutoku.LANE_LATERAL_OFFSETS[clampi(lane_idx, 0, TrackShutoku.LANE_COUNT - 1)]
		var rp_lane: int = int(rp.get("lane", 0))
		var rp_lat: float = float(rp.get("lateral", 0.0))
		if rp_lane == lane_idx or absf(rp_lat - lane_lat_r) < 2.1:
			var d_rp: float = wrap_signed(float(rp.get("dist", 0.0)) - car.track_dist)
			if d_rp > 0.0 and d_rp < 140.0:
				var rp_gap: float = maxf(0.1, d_rp - (my_half_l + 2.25))
				if rp_gap < best_gap:
					best_gap = rp_gap
					best_speed = float(rp.get("speed_ms", 0.0))
					best_is_player = true

	if best_gap >= 999.0:
		return {}
	return {
		"gap": best_gap,
		"speed": best_speed,
		"is_player": best_is_player,
	}


func is_lane_clear_for_change(car: TrafficCarScript, target_lane: int) -> bool:
	var rear_margin: float = 28.0 + maxf(0.0, car.dimensions.z - 4.65) * 0.5
	var front_margin: float = 26.0 + maxf(0.0, car.dimensions.z - 4.65) * 0.5

	for other: TrafficCarScript in _pool:
		if not other.is_active or other == car:
			continue
		if other.current_lane != target_lane and not (other.target_lane == target_lane and other.blinker_state != 0):
			continue
		var d_rel: float = wrap_signed(other.track_dist - car.track_dist)
		if d_rel >= -rear_margin and d_rel <= front_margin:
			return false
		# Check closing speed if another AI car is approaching from behind in target lane.
		if d_rel < 0.0 and d_rel > -50.0 and (other.current_speed_ms - car.current_speed_ms) > 4.0:
			if absf(d_rel) < rear_margin + (other.current_speed_ms - car.current_speed_ms) * 1.4:
				return false

	if _player != null and is_instance_valid(_player):
		var target_lat: float = TrackShutoku.LANE_LATERAL_OFFSETS[clampi(target_lane, 0, TrackShutoku.LANE_COUNT - 1)]
		if _player_lane == target_lane or absf(_player_lateral - target_lat) < 2.3:
			var d_p: float = wrap_signed(_player_dist - car.track_dist)
			if d_p < 0.0:
				var closing_behind: float = maxf(0.0, _player_speed_ms - car.current_speed_ms)
				if absf(d_p) < rear_margin + closing_behind * 1.6:
					return false
			else:
				var closing_ahead: float = maxf(0.0, car.current_speed_ms - _player_speed_ms)
				if d_p < front_margin + closing_ahead * 1.2:
					return false

	for rp: Dictionary in _remote_players:
		var target_lat_r: float = TrackShutoku.LANE_LATERAL_OFFSETS[clampi(target_lane, 0, TrackShutoku.LANE_COUNT - 1)]
		var rp_lane: int = int(rp.get("lane", 0))
		var rp_lat: float = float(rp.get("lateral", 0.0))
		var rp_spd: float = float(rp.get("speed_ms", 0.0))
		if rp_lane == target_lane or absf(rp_lat - target_lat_r) < 2.3:
			var d_rp: float = wrap_signed(float(rp.get("dist", 0.0)) - car.track_dist)
			if d_rp < 0.0:
				var closing_b: float = maxf(0.0, rp_spd - car.current_speed_ms)
				if absf(d_rp) < rear_margin + closing_b * 1.6:
					return false
			else:
				var closing_a: float = maxf(0.0, car.current_speed_ms - rp_spd)
				if d_rp < front_margin + closing_a * 1.2:
					return false

	return true


func should_yield_to_player(car: TrafficCarScript) -> bool:
	if car.current_lane != TrackShutoku.LANE_RIGHT_FAST:
		return false

	if _player != null and is_instance_valid(_player):
		var d_rel: float = wrap_signed(_player_dist - car.track_dist)
		if d_rel < 0.0:
			var closing_speed: float = _player_speed_ms - car.current_speed_ms
			if d_rel >= -130.0 and closing_speed > 14.0:
				return true
			if d_rel >= -160.0 and _is_player_flashing_highbeams():
				return true

	for rp: Dictionary in _remote_players:
		var d_rp: float = wrap_signed(float(rp.get("dist", 0.0)) - car.track_dist)
		if d_rp < 0.0:
			var rp_closing: float = float(rp.get("speed_ms", 0.0)) - car.current_speed_ms
			if d_rp >= -130.0 and rp_closing > 14.0:
				return true
			if d_rp >= -160.0 and bool(rp.get("flashing_highbeams", false)):
				return true

	return false


func _update_near_misses(delta: float) -> void:
	for key: Variant in _near_miss_cooldowns.keys():
		var cd: float = float(_near_miss_cooldowns[key]) - delta
		if cd <= 0.0:
			_near_miss_cooldowns.erase(key)
		else:
			_near_miss_cooldowns[key] = cd

	if _player == null or not is_instance_valid(_player):
		return
	var player_kmh: float = _player_speed_ms * 3.6
	if player_kmh < NEAR_MISS_MIN_SPEED_KMH:
		return

	var player_half_w: float = 0.88
	var player_half_l: float = 2.22

	for car: TrafficCarScript in _pool:
		if not car.is_active or car.is_deflected():
			continue
		if _near_miss_cooldowns.has(car):
			continue
		var d_long: float = absf(wrap_signed(car.track_dist - _player_dist))
		var overlap_l: float = player_half_l + car.dimensions.z * 0.5
		if d_long > overlap_l:
			continue

		var d_lat: float = absf(car.get_current_lateral_offset() - _player_lateral)
		var clearance: float = d_lat - (player_half_w + car.dimensions.x * 0.5)
		if clearance > 0.05 and clearance <= NEAR_MISS_MAX_CLEARANCE_M:
			_near_miss_cooldowns[car] = NEAR_MISS_COOLDOWN_S
			near_miss_triggered.emit(player_kmh, clearance)
