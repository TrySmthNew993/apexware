extends SceneTree

## Headless black-box acceptance & regression verification suite for ACAI Racing (Phase 2).
## Covers SPEC.md §5.2 (R4-R5):
## - Physics layer configuration (World_Track / Player_Vehicle / Traffic_Vehicles)
## - Full 2.93 km 2-lane loop continuity, 5.5 deg sweeper banking, tunnel alignment & wraparound
## - All 5 procedural JDM archetypes (masses 1400-3500 kg, lights, blinkers, colliders, windows)
## - Traffic density scaling (Off=0, Light=12, Medium=24, Heavy=32), safety bubble & spacing
## - Pool recycling past 180m behind into [95..450m] ahead
## - IDM car-following & brake light activation
## - Safe lane changing with 1.2s amber blinker lead-in + abort safety
## - Fast-lane yielding on high closing speed AND rapid [L] high-beam flash from behind
## - Collision momentum transfer, GPUParticles3D sparks, no orbit launch & post-deflection recovery
## - MainMenu + [Esc] Pause Menu traffic density sync & near_miss_triggered HUD toast

const GameSettings = preload("res://scripts/game_settings.gd")
const TrafficCarScript = preload("res://scripts/traffic_car.gd")
const TrafficManagerScript = preload("res://scripts/traffic_manager.gd")

var _failures: Array[String] = []


func _initialize() -> void:
	_run()


func _check(cond: bool, label: String) -> void:
	if cond:
		print("PASS: %s" % label)
	else:
		push_error("FAIL: %s" % label)
		_failures.append(label)


func _find_button_by_text(root_node: Node, exact_or_prefix: String, prefix_match: bool = false) -> Button:
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Button:
			var b: Button = n as Button
			if prefix_match:
				if b.text.begins_with(exact_or_prefix):
					return b
			else:
				if b.text == exact_or_prefix:
					return b
		for c: Node in n.get_children():
			stack.append(c)
	return null


func _find_label_with_prefix(root_node: Node, prefix: String) -> Label:
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Label:
			var l: Label = n as Label
			if l.text.contains(prefix):
				return l
		for c: Node in n.get_children():
			stack.append(c)
	return null


func _place_player_at(car: RigidBody3D, xform: Transform3D, vel: Vector3) -> void:
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xform)
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, vel)
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	car.global_transform = xform
	car.linear_velocity = vel
	car.angular_velocity = Vector3.ZERO


func _run() -> void:
	# --- 1. Physics Layers ---
	_check(
		String(ProjectSettings.get_setting("layer_names/3d_physics/layer_1")) == "World_Track",
		"3d_physics layer_1 == World_Track"
	)
	_check(
		String(ProjectSettings.get_setting("layer_names/3d_physics/layer_2")) == "Player_Vehicle",
		"3d_physics layer_2 == Player_Vehicle"
	)
	_check(
		String(ProjectSettings.get_setting("layer_names/3d_physics/layer_3")) == "Traffic_Vehicles",
		"3d_physics layer_3 == Traffic_Vehicles"
	)

	# --- 2. MainMenu Traffic Density UI Sync ---
	GameSettings.has_user_selection = false
	GameSettings.traffic_density = GameSettings.TrafficDensity.MEDIUM
	var menu_packed: PackedScene = load("res://scenes/main_menu.tscn") as PackedScene
	_check(menu_packed != null, "Load res://scenes/main_menu.tscn")
	if menu_packed == null:
		quit(1)
		return

	var menu_inst: Node = menu_packed.instantiate()
	root.add_child(menu_inst)
	for _i: int in range(4):
		await process_frame

	var settings_btn: Button = _find_button_by_text(menu_inst, "SETTINGS (DAY / NIGHT & CAM)")
	var heavy_btn: Button = _find_button_by_text(menu_inst, "Heavy")
	var light_btn: Button = _find_button_by_text(menu_inst, "Light")
	_check(settings_btn != null and heavy_btn != null and light_btn != null, "MainMenu has Traffic Density buttons (Light/Heavy)")
	if settings_btn != null and heavy_btn != null and light_btn != null:
		settings_btn.emit_signal("pressed")
		heavy_btn.emit_signal("pressed")
		await process_frame
		var summary_heavy: Label = _find_label_with_prefix(menu_inst, "Traffic: Heavy")
		_check(
			GameSettings.traffic_density == GameSettings.TrafficDensity.HEAVY
				and GameSettings.has_user_selection
				and summary_heavy != null,
			"MainMenu Heavy button updates GameSettings.traffic_density=HEAVY & summary label"
		)

		light_btn.emit_signal("pressed")
		await process_frame
		var summary_light: Label = _find_label_with_prefix(menu_inst, "Traffic: Light")
		_check(
			GameSettings.traffic_density == GameSettings.TrafficDensity.LIGHT and summary_light != null,
			"MainMenu Light button updates GameSettings.traffic_density=LIGHT & summary label"
		)

	menu_inst.queue_free()
	await process_frame

	# --- 3. Load Main Scene & Verify Track Lane API ---
	GameSettings.has_user_selection = false
	GameSettings.traffic_density = GameSettings.TrafficDensity.MEDIUM

	var main_packed: PackedScene = load("res://scenes/main.tscn") as PackedScene
	_check(main_packed != null, "Load res://scenes/main.tscn")
	if main_packed == null:
		quit(1)
		return

	var main_inst: Node = main_packed.instantiate()
	root.add_child(main_inst)
	for _i: int in range(6):
		await physics_frame

	var track: TrackShutoku = main_inst.get_node_or_null("TrackShutoku") as TrackShutoku
	var player: CarController = main_inst.find_child("PlayerCar", true, false) as CarController
	var traffic_mgr: TrafficManagerScript = main_inst.get_node_or_null("TrafficManager") as TrafficManagerScript
	var hud: CanvasLayer = main_inst.get_node_or_null("GameHUD") as CanvasLayer

	_check(track != null and player != null and traffic_mgr != null and hud != null, "Main has TrackShutoku, PlayerCar, TrafficManager, GameHUD")
	if track == null or player == null or traffic_mgr == null or hud == null:
		quit(1)
		return

	_check(player.collision_layer == 2 and player.collision_mask == 5, "PlayerCar collision_layer=2, collision_mask=5")

	var loop_len: float = track.get_loop_length()
	_check(loop_len > 2920.0 and loop_len < 2945.0, "Track loop length ~2.93 km (got %.3f m)" % loop_len)

	# Full-loop continuity, 5.5 deg banking, tunnel alignment & wraparound seam
	var continuous_ok: bool = true
	var max_bank_deg_seen: float = 0.0
	var tunnel_frames_checked: int = 0
	var prev_xform_l: Transform3D = track.get_lane_transform(0.0, TrackShutoku.LANE_LEFT_SLOW)
	var d_step: float = 10.0
	var d_cur: float = d_step
	while d_cur < loop_len:
		var xl: Transform3D = track.get_lane_transform(d_cur, TrackShutoku.LANE_LEFT_SLOW)
		var xr: Transform3D = track.get_lane_transform(d_cur, TrackShutoku.LANE_RIGHT_FAST)
		var f: Dictionary = track.sample_track_frame(d_cur)
		if f.is_empty():
			continuous_ok = false
			break
		var step_dist: float = xl.origin.distance_to(prev_xform_l.origin)
		var fwd_dot: float = xl.basis.z.dot(prev_xform_l.basis.z)
		var lane_sep: float = xl.origin.distance_to(xr.origin)
		if step_dist > 11.2 or fwd_dot < 0.985 or absf(lane_sep - 5.2) > 0.05:
			continuous_ok = false
			break
		if absf(xl.basis.determinant() - 1.0) > 0.01:
			continuous_ok = false
			break
		var up_dot: float = clampf((f["up"] as Vector3).dot(Vector3.UP), -1.0, 1.0)
		var bank_deg: float = rad_to_deg(acos(up_dot))
		max_bank_deg_seen = maxf(max_bank_deg_seen, bank_deg)
		if bool(f["in_tunnel"]):
			tunnel_frames_checked += 1
			var proj_r: Dictionary = track.project_world_position_to_track(xr.origin)
			if absf(float(proj_r["lateral_offset"]) - 2.6) > 0.2:
				continuous_ok = false
				break
		prev_xform_l = xl
		d_cur += d_step

	var seam_start: Transform3D = track.get_lane_transform(0.0, TrackShutoku.LANE_RIGHT_FAST)
	var seam_end: Transform3D = track.get_lane_transform(loop_len - 0.05, TrackShutoku.LANE_RIGHT_FAST)
	var seam_gap: float = seam_start.origin.distance_to(seam_end.origin)
	var seam_dot: float = seam_start.basis.z.dot(seam_end.basis.z)
	_check(continuous_ok, "Full 2.93 km 2-lane transform continuity & tunnel alignment")
	_check(max_bank_deg_seen >= 5.2 and max_bank_deg_seen <= 5.8, "Banked sweepers reach ~5.5 deg (max=%.2f deg)" % max_bank_deg_seen)
	_check(tunnel_frames_checked >= 80, "Front & back tunnel segments covered (%d samples)" % tunnel_frames_checked)
	_check(seam_gap < 0.25 and seam_dot > 0.999, "Closed-loop wraparound seam continuous (gap=%.3fm, dot=%.5f)" % [seam_gap, seam_dot])

	# --- 4. All 5 Procedural JDM Archetypes ---
	var arch_ok: bool = true
	var dims_set: Array[Vector3] = []
	var test_car: TrafficCarScript = TrafficCarScript.new()
	root.add_child(test_car)
	test_car.setup_refs(track, traffic_mgr)
	for arch_id: int in [
		TrafficCarScript.Archetype.SEDAN,
		TrafficCarScript.Archetype.KEI_VAN,
		TrafficCarScript.Archetype.COUPE,
		TrafficCarScript.Archetype.SUV_90S,
		TrafficCarScript.Archetype.BOX_TRUCK,
	]:
		test_car.configure_archetype(arch_id, Color(0.2, 0.3, 0.7, 1.0))
		await process_frame
		if test_car.mass < 1400.0 or test_car.mass > 3500.0:
			arch_ok = false
		if dims_set.has(test_car.dimensions):
			arch_ok = false
		dims_set.append(test_car.dimensions)

		var col_node: CollisionShape3D = test_car.get_node_or_null("BoxCollider") as CollisionShape3D
		var hl_omni: OmniLight3D = test_car.get_node_or_null("HeadlightOmni") as OmniLight3D
		var vis_root: Node3D = test_car.get_node_or_null("ProceduralVisuals") as Node3D
		if col_node == null or not (col_node.shape is BoxShape3D):
			arch_ok = false
		else:
			var box_sz: Vector3 = (col_node.shape as BoxShape3D).size
			if absf(box_sz.x - test_car.dimensions.x) > 0.01 or absf(box_sz.z - test_car.dimensions.z) > 0.01:
				arch_ok = false
		if hl_omni == null or hl_omni.shadow_enabled or not hl_omni.distance_fade_enabled:
			arch_ok = false
		if vis_root == null or vis_root.get_child_count() < 12:
			arch_ok = false
		else:
			var has_glass: bool = false
			var has_tail: bool = false
			var has_blinker: bool = false
			var has_head: bool = false
			for vc: Node in vis_root.get_children():
				if vc is MeshInstance3D:
					var sm: StandardMaterial3D = (vc as MeshInstance3D).material_override as StandardMaterial3D
					if sm == null:
						continue
					if sm.albedo_color.is_equal_approx(Color(0.03, 0.035, 0.05, 1.0)) and sm.roughness < 0.1:
						has_glass = true
					elif sm.emission_enabled and sm.emission.is_equal_approx(Color(1.0, 0.08, 0.04, 1.0)):
						has_tail = true
					elif sm.emission_enabled and sm.emission.is_equal_approx(Color(1.0, 0.55, 0.05, 1.0)):
						has_blinker = true
					elif sm.emission_enabled and sm.emission.is_equal_approx(Color(1.0, 0.94, 0.78, 1.0)):
						has_head = true
			if not (has_glass and has_tail and has_blinker and has_head):
				arch_ok = false
	test_car.queue_free()
	await process_frame
	_check(arch_ok and dims_set.size() == 5, "All 5 JDM archetypes valid (1400-3500 kg, BoxCollider, non-shadow OmniLight, glass/lights/blinkers)")

	# --- 5. Density Scaling, Safety Bubble & Non-Overlapping Spawns ---
	var density_targets: Dictionary = {
		GameSettings.TrafficDensity.OFF: 0,
		GameSettings.TrafficDensity.LIGHT: 12,
		GameSettings.TrafficDensity.MEDIUM: 24,
		GameSettings.TrafficDensity.HEAVY: 32,
	}
	for d_key: int in density_targets.keys():
		traffic_mgr.set_traffic_density(d_key)
		await physics_frame
		var active: Array[TrafficCarScript] = traffic_mgr.get_active_vehicles()
		var expected_n: int = int(density_targets[d_key])
		_check(
			active.size() == expected_n and GameSettings.traffic_density == d_key,
			"Density %s spawns %d active vehicles (got %d)" % [GameSettings.get_traffic_density_name(d_key), expected_n, active.size()]
		)
		if expected_n > 0:
			var p_proj: Dictionary = track.project_world_position_to_track(player.global_position)
			var p_dist: float = float(p_proj["dist"])
			var bubble_violated: bool = false
			var overlap_found: bool = false
			var seen_archs: Dictionary = {}
			var seen_paints: Dictionary = {}
			for i: int in range(active.size()):
				var ci: TrafficCarScript = active[i]
				seen_archs[ci.archetype] = true
				var vis_c: Node3D = ci.get_node_or_null("ProceduralVisuals") as Node3D
				if vis_c != null:
					for vc: Node in vis_c.get_children():
						if vc is MeshInstance3D and (vc as MeshInstance3D).material_override is StandardMaterial3D:
							var sm: StandardMaterial3D = (vc as MeshInstance3D).material_override as StandardMaterial3D
							if sm.clearcoat_enabled and sm.clearcoat > 0.3:
								seen_paints[sm.albedo_color.to_html()] = true
				var d_rel_p: float = traffic_mgr.wrap_signed(ci.track_dist - p_dist)
				if d_rel_p > -30.0 and d_rel_p < 75.0:
					bubble_violated = true
				for j: int in range(i + 1, active.size()):
					var cj: TrafficCarScript = active[j]
					if ci.current_lane == cj.current_lane:
						if absf(traffic_mgr.wrap_signed(ci.track_dist - cj.track_dist)) < 16.0:
							overlap_found = true
			_check(not bubble_violated, "Density %s respects [-30m..+75m] player safety bubble" % GameSettings.get_traffic_density_name(d_key))
			_check(not overlap_found, "Density %s has zero same-lane spawn overlaps" % GameSettings.get_traffic_density_name(d_key))
			if d_key == GameSettings.TrafficDensity.HEAVY:
				_check(seen_archs.size() == 5 and seen_paints.size() >= 4, "Heavy pool spawns all 5 archetypes (%d) and varied paints (%d)" % [seen_archs.size(), seen_paints.size()])

	# --- 6. Pool Recycling Past 180m Behind -> [95..450m] Ahead ---
	traffic_mgr.set_traffic_density(GameSettings.TrafficDensity.MEDIUM)
	await physics_frame
	var jump_xform: Transform3D = track.get_lane_transform(360.0, TrackShutoku.LANE_RIGHT_FAST, 0.0, 0.35)
	_place_player_at(player, jump_xform, jump_xform.basis.z * 35.0)
	for _i: int in range(4):
		await physics_frame
	var behind_violations: int = 0
	var ahead_recycled_count: int = 0
	for c: TrafficCarScript in traffic_mgr.get_active_vehicles():
		var d_rel: float = traffic_mgr.wrap_signed(c.track_dist - 360.0)
		if d_rel < -traffic_mgr.despawn_radius_m - 5.0:
			behind_violations += 1
		if d_rel >= 90.0 and d_rel <= traffic_mgr.spawn_radius_m + 40.0:
			ahead_recycled_count += 1
	_check(
		behind_violations == 0 and ahead_recycled_count > 0,
		"Pool recycling clears vehicles < -180m behind and populates ahead window (ahead=%d, behind_bad=%d)" % [ahead_recycled_count, behind_violations]
	)

	# --- 7. IDM Car-Following & Brake Light Activation ---
	traffic_mgr.set_traffic_density(GameSettings.TrafficDensity.OFF)
	var safe_p_xform: Transform3D = track.get_lane_transform(20.0, TrackShutoku.LANE_LEFT_SLOW, 0.0, 0.35)
	_place_player_at(player, safe_p_xform, Vector3.ZERO)
	player.freeze = true
	await physics_frame

	var pool_cars: Array = []
	for child: Node in traffic_mgr.get_children():
		if child is TrafficCarScript:
			pool_cars.append(child)

	var lead_car: TrafficCarScript = pool_cars[0] as TrafficCarScript
	var follow_car: TrafficCarScript = pool_cars[1] as TrafficCarScript
	lead_car.configure_archetype(TrafficCarScript.Archetype.BOX_TRUCK, Color(0.85, 0.85, 0.85))
	follow_car.configure_archetype(TrafficCarScript.Archetype.COUPE, Color(0.1, 0.25, 0.6))
	lead_car.activate_at(240.0, TrackShutoku.LANE_LEFT_SLOW, 20.8) # ~75 km/h
	follow_car.activate_at(214.0, TrackShutoku.LANE_LEFT_SLOW, 31.5) # ~113 km/h closing fast
	# Block adjacent lane so follow_car cannot overtake and must brake via IDM
	var block_car: TrafficCarScript = pool_cars[2] as TrafficCarScript
	block_car.configure_archetype(TrafficCarScript.Archetype.SUV_90S, Color(0.2, 0.2, 0.2))
	block_car.activate_at(214.0, TrackShutoku.LANE_RIGHT_FAST, 28.0)

	var saw_braking: bool = false
	var saw_tail_bright: bool = false
	var init_follow_speed: float = follow_car.current_speed_ms
	for _i: int in range(120):
		await physics_frame
		if follow_car.is_braking:
			saw_braking = true
		var vis_f: Node3D = follow_car.get_node_or_null("ProceduralVisuals") as Node3D
		if vis_f != null:
			for vc: Node in vis_f.get_children():
				if vc is MeshInstance3D and (vc as MeshInstance3D).material_override is StandardMaterial3D:
					var sm: StandardMaterial3D = (vc as MeshInstance3D).material_override as StandardMaterial3D
					if sm.emission_enabled and sm.emission.is_equal_approx(Color(1.0, 0.08, 0.04, 1.0)) and sm.emission_energy_multiplier > 2.5:
						saw_tail_bright = true

	var min_idm_gap: float = traffic_mgr.wrap_signed(lead_car.track_dist - follow_car.track_dist)
	_check(
		follow_car.current_speed_ms < init_follow_speed - 5.0 and min_idm_gap > 5.0,
		"IDM decelerates follower smoothly without rear-ending lead vehicle (spd %.1f->%.1f m/s, gap=%.1fm)" % [init_follow_speed, follow_car.current_speed_ms, min_idm_gap]
	)
	_check(saw_braking and saw_tail_bright, "IDM deceleration sets is_braking=true and brightens taillight emission")

	# --- 8. Safe Lane Changing (1.2s Blinker Lead-In + Abort Safety) ---
	block_car.deactivate()
	lead_car.activate_at(320.0, TrackShutoku.LANE_LEFT_SLOW, 21.0)
	follow_car.activate_at(286.0, TrackShutoku.LANE_LEFT_SLOW, 31.5)
	await physics_frame

	var entered_signal: bool = false
	var held_lane_during_blinker: bool = true
	var saw_amber_blinker_emit: bool = false
	var blinker_elapsed: float = 0.0
	var started_lateral_move: bool = false
	for _i: int in range(240): # up to 4.0s (covers 1.5s activate cooldown + 1.2s blinker lead-in)
		await physics_frame
		if follow_car.blinker_state == 1 and follow_car.target_lane == TrackShutoku.LANE_RIGHT_FAST and follow_car.blinker_timer > 0.0:
			entered_signal = true
			blinker_elapsed += 1.0 / 60.0
			var vis_b: Node3D = follow_car.get_node_or_null("ProceduralVisuals") as Node3D
			if vis_b != null:
				for vc: Node in vis_b.get_children():
					if vc is MeshInstance3D and (vc as MeshInstance3D).material_override is StandardMaterial3D:
						var sm: StandardMaterial3D = (vc as MeshInstance3D).material_override as StandardMaterial3D
						if sm.emission_enabled and sm.emission.is_equal_approx(Color(1.0, 0.55, 0.05, 1.0)) and sm.emission_energy_multiplier > 2.0:
							saw_amber_blinker_emit = true
			if absf(follow_car.get_current_lateral_offset() - (-2.6)) > 0.05:
				held_lane_during_blinker = false
		elif entered_signal and follow_car.blinker_timer <= 0.0 and absf(follow_car.get_current_lateral_offset() - (-2.6)) > 0.25:
			started_lateral_move = true
			break

	# Finish lateral lane transition
	for _i: int in range(150):
		await physics_frame
		if follow_car.current_lane == TrackShutoku.LANE_RIGHT_FAST and follow_car.blinker_state == 0:
			break

	_check(
		entered_signal and saw_amber_blinker_emit and held_lane_during_blinker and blinker_elapsed >= 1.05 and started_lateral_move,
		"Lane change holds >=1.05s flashing amber blinker lead-in before lateral interpolation (elapsed=%.2fs)" % blinker_elapsed
	)
	_check(
		follow_car.current_lane == TrackShutoku.LANE_RIGHT_FAST and absf(follow_car.get_current_lateral_offset() - 2.6) < 0.2,
		"Lane change smoothly completes into LANE_RIGHT_FAST (lat=%.2fm)" % follow_car.get_current_lateral_offset()
	)

	# Abort safety: trigger blinker then block adjacent lane mid-signal
	lead_car.activate_at(450.0, TrackShutoku.LANE_LEFT_SLOW, 21.0)
	follow_car.activate_at(418.0, TrackShutoku.LANE_LEFT_SLOW, 31.5)
	var signal_started_for_abort: bool = false
	for _i: int in range(160): # covers 1.5s cooldown + signal start
		await physics_frame
		if follow_car.blinker_state == 1:
			signal_started_for_abort = true
			block_car.activate_at(follow_car.track_dist + 4.0, TrackShutoku.LANE_RIGHT_FAST, 28.0)
			break
	for _i: int in range(10):
		await physics_frame
	_check(
		signal_started_for_abort and follow_car.blinker_state == 0 and follow_car.current_lane == TrackShutoku.LANE_LEFT_SLOW,
		"Signaling car aborts lane change safely if adjacent lane gap closes during blinker lead-in"
	)
	lead_car.deactivate()
	follow_car.deactivate()
	block_car.deactivate()

	# --- 9. Fast-Lane Yielding (High Closing Speed + Rapid [L] High-Beam Flash) ---
	# Subtest A: High closing speed (>14 m/s from behind)
	var yield_car: TrafficCarScript = pool_cars[0] as TrafficCarScript
	yield_car.configure_archetype(TrafficCarScript.Archetype.SEDAN, Color(0.8, 0.8, 0.8))
	yield_car.activate_at(620.0, TrackShutoku.LANE_RIGHT_FAST, 24.0)
	player.freeze = false
	var p_behind_fast: Transform3D = track.get_lane_transform(555.0, TrackShutoku.LANE_RIGHT_FAST, 0.0, 0.35)
	_place_player_at(player, p_behind_fast, p_behind_fast.basis.z * 48.0) # 48 vs 24 = +24 m/s closing
	var saw_speed_yield: bool = false
	for _i: int in range(30):
		await physics_frame
		if yield_car.is_yielding and yield_car.blinker_state == -1 and yield_car.target_lane == TrackShutoku.LANE_LEFT_SLOW:
			saw_speed_yield = true
			break
	_check(saw_speed_yield, "Fast-lane vehicle yields left on high closing speed (>14 m/s from behind)")

	# Subtest B: Rapid [L] high-beam flash at matched speed (0 m/s closing)
	yield_car.activate_at(720.0, TrackShutoku.LANE_RIGHT_FAST, 26.0)
	var p_behind_same: Transform3D = track.get_lane_transform(660.0, TrackShutoku.LANE_RIGHT_FAST, 0.0, 0.35)
	_place_player_at(player, p_behind_same, p_behind_same.basis.z * 26.0)
	for _i: int in range(4):
		await physics_frame
	# Send two [L] key presses (toggle_headlights) within 0.2s
	for _k: int in range(2):
		var ev_l: InputEventKey = InputEventKey.new()
		ev_l.physical_keycode = KEY_L
		ev_l.pressed = true
		root.push_input(ev_l)
		for _f: int in range(4):
			await physics_frame
	var saw_flash_yield: bool = false
	for _i: int in range(20):
		await physics_frame
		if yield_car.is_yielding and yield_car.blinker_state == -1 and yield_car.target_lane == TrackShutoku.LANE_LEFT_SLOW:
			saw_flash_yield = true
			break
	_check(saw_flash_yield, "Fast-lane vehicle yields left on rapid [L] high-beam flash from behind")

	# Subtest C: Player ahead must NOT trigger yield
	yield_car.activate_at(760.0, TrackShutoku.LANE_RIGHT_FAST, 26.0)
	var p_ahead: Transform3D = track.get_lane_transform(800.0, TrackShutoku.LANE_RIGHT_FAST, 0.0, 0.35)
	_place_player_at(player, p_ahead, p_ahead.basis.z * 45.0)
	for _i: int in range(4):
		await physics_frame
	_check(not traffic_mgr.should_yield_to_player(yield_car), "Fast-lane vehicle does NOT yield when PlayerCar is ahead")
	yield_car.deactivate()

	# --- 10. Collision Physics, Sparks, No Orbit Launch & Post-Deflection Recovery ---
	var hit_car: TrafficCarScript = pool_cars[0] as TrafficCarScript
	hit_car.configure_archetype(TrafficCarScript.Archetype.SEDAN, Color(0.5, 0.1, 0.1))
	hit_car.activate_at(200.0, TrackShutoku.LANE_RIGHT_FAST, 19.0) # Z = -250, X = +2.6
	var p_ram: Transform3D = track.get_lane_transform(185.0, TrackShutoku.LANE_RIGHT_FAST, -0.35, 0.20)
	_place_player_at(player, p_ram, p_ram.basis.z * 56.0) # ~201 km/h rear-quarter impact

	var sparks_node: GPUParticles3D = hit_car.get_node_or_null("ImpactSparks") as GPUParticles3D
	var saw_deflected: bool = false
	var saw_sparks: bool = false
	var saw_world_mask: bool = false
	var max_y_vel: float = -99.0
	var max_y_pos: float = -99.0
	var player_slowed: bool = false
	var start_player_speed: float = player.linear_velocity.length()

	for _i: int in range(90):
		await physics_frame
		max_y_vel = maxf(max_y_vel, hit_car.linear_velocity.y)
		max_y_pos = maxf(max_y_pos, hit_car.global_position.y)
		if hit_car.collision_mask == 7:
			saw_deflected = true
			saw_world_mask = true
		if sparks_node != null and sparks_node.emitting:
			saw_sparks = true
		if player.linear_velocity.length() < start_player_speed - 3.0:
			player_slowed = true

	_check(
		saw_deflected and saw_world_mask and player_slowed,
		"Collision transfers momentum and enters DEFLECTED state with World_Track containment (mask=7)"
	)
	_check(saw_sparks, "Collision triggers ImpactSparks GPUParticles3D")
	_check(
		max_y_vel <= 2.65 and max_y_pos < 2.5,
		"Collision vertical velocity & height clamped without orbit launch (max_vy=%.2f, max_y=%.2f)" % [max_y_vel, max_y_pos]
	)

	# Let deflection timer (1.1s) + recovery (0.8s) complete
	for _i: int in range(135):
		await physics_frame
	_check(
		hit_car.collision_mask == 6 and is_equal_approx(hit_car.gravity_scale, 0.0) and absf(hit_car.get_current_lateral_offset()) <= 3.0,
		"Post-deflection recovery restores AI cruise mask=6 and lane tracking (lat=%.2fm)" % hit_car.get_current_lateral_offset()
	)
	hit_car.deactivate()

	# --- 10b. Moderate Collinear Rear-End Collision Regression (~140 km/h into ~90 km/h, zero false near-miss) ---
	var mod_nm_fired: Array[bool] = [false]
	var mod_nm_cb: Callable = func(_spd: float, _clr: float) -> void: mod_nm_fired[0] = true
	traffic_mgr.near_miss_triggered.connect(mod_nm_cb)
	var mod_car: TrafficCarScript = pool_cars[0] as TrafficCarScript
	mod_car.configure_archetype(TrafficCarScript.Archetype.SEDAN, Color(0.2, 0.4, 0.7))
	mod_car.activate_at(200.0, TrackShutoku.LANE_RIGHT_FAST, 25.0) # 90 km/h
	var p_mod_ram: Transform3D = track.get_lane_transform(190.0, TrackShutoku.LANE_RIGHT_FAST, 0.0, 0.20)
	_place_player_at(player, p_mod_ram, p_mod_ram.basis.z * 38.9) # ~140 km/h collinear rear-end
	var mod_sparks_node: GPUParticles3D = mod_car.get_node_or_null("ImpactSparks") as GPUParticles3D
	var mod_saw_deflected: bool = false
	var mod_saw_sparks: bool = false
	for _i: int in range(60):
		await physics_frame
		if mod_car.is_deflected():
			mod_saw_deflected = true
		if mod_sparks_node != null and mod_sparks_node.emitting:
			mod_saw_sparks = true
	traffic_mgr.near_miss_triggered.disconnect(mod_nm_cb)
	_check(
		mod_saw_deflected and mod_saw_sparks,
		"Moderate collinear rear-end (~140 vs ~90 km/h) sets is_deflected()==true and triggers ImpactSparks"
	)
	_check(
		not mod_nm_fired[0],
		"Moderate collinear rear-end collision emits zero false near_miss_triggered signals"
	)
	mod_car.deactivate()

	# --- 11. Near-Miss Signal + GameHUD Toast + [Esc] Pause Menu Traffic Sync ---
	var nm_received: Array[bool] = [false]
	traffic_mgr.near_miss_triggered.connect(func(_spd: float, _clr: float) -> void: nm_received[0] = true)
	var nm_car: TrafficCarScript = pool_cars[0] as TrafficCarScript
	nm_car.configure_archetype(TrafficCarScript.Archetype.SEDAN, Color(0.9, 0.9, 0.9))
	nm_car.activate_at(1050.0, TrackShutoku.LANE_LEFT_SLOW, 23.0)
	# Place PlayerCar 2.2m laterally offset at 155 km/h alongside nm_car (clearance ~0.44m)
	var p_nm: Transform3D = track.get_lane_transform(1050.0, TrackShutoku.LANE_LEFT_SLOW, 2.2, 0.30)
	_place_player_at(player, p_nm, p_nm.basis.z * 43.0)
	for _i: int in range(4):
		await physics_frame
	var nm_toast: Label = _find_label_with_prefix(hud, "NEAR MISS!")
	_check(
		nm_received[0] and nm_toast != null and nm_toast.visible,
		"near_miss_triggered emits and displays visible NEAR MISS! HUD toast"
	)

	# Pause menu [Esc] traffic density cycling
	var ev_esc: InputEventKey = InputEventKey.new()
	ev_esc.physical_keycode = KEY_ESCAPE
	ev_esc.pressed = true
	root.push_input(ev_esc)
	await process_frame

	var pause_traffic_btn: Button = _find_button_by_text(hud, "TRAFFIC:", true)
	_check(pause_traffic_btn != null and paused, "Pressing [Esc] pauses tree and shows TRAFFIC density button")
	if pause_traffic_btn != null:
		GameSettings.traffic_density = GameSettings.TrafficDensity.LIGHT
		traffic_mgr.set_traffic_density(GameSettings.TrafficDensity.LIGHT)
		pause_traffic_btn.emit_signal("pressed") # LIGHT -> MEDIUM
		await process_frame
		_check(
			GameSettings.traffic_density == GameSettings.TrafficDensity.MEDIUM
				and traffic_mgr.get_active_vehicles().size() == 24
				and pause_traffic_btn.text == "TRAFFIC: MEDIUM",
			"Pause menu Traffic button cycles LIGHT->MEDIUM and updates TrafficManager live (24 cars)"
		)
	# Unpause cleanly
	paused = false
	await process_frame

	main_inst.queue_free()
	await process_frame

	# Clean static settings before exit
	GameSettings.has_user_selection = false
	GameSettings.traffic_density = GameSettings.TrafficDensity.MEDIUM

	if _failures.is_empty():
		print("=== TRAFFIC VERIFICATION COMPLETE (ALL CHECKS PASSED) ===")
		quit(0)
	else:
		push_error("=== TRAFFIC VERIFICATION FAILED (%d checks) ===" % _failures.size())
		quit(1)
