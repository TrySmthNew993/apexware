extends SceneTree

## Headless physics & hygiene verification suite for ACAI Racing (Phase 1 P1-B1).
## Verifies R1 model loading & transmission GameSettings sync, R2 headlight distance fade,
## and R3 simcade F40 chassis/ARB/downforce/tire/turbo/6-speed/LSD/steering/braking physics.

const GameSettings = preload("res://scripts/game_settings.gd")

var _failures: Array[String] = []


func _initialize() -> void:
	_run()


func _check(cond: bool, label: String) -> void:
	if cond:
		print("PASS: %s" % label)
	else:
		push_error("FAIL: %s" % label)
		_failures.append(label)


func _run() -> void:
	GameSettings.has_user_selection = false
	GameSettings.auto_shift = true
	GameSettings.traffic_density = GameSettings.TrafficDensity.OFF

	var packed: PackedScene = load("res://scenes/main.tscn") as PackedScene
	if packed == null:
		push_error("FAIL: Could not load res://scenes/main.tscn")
		quit(1)
		return

	var main_inst: Node = packed.instantiate()
	root.add_child(main_inst)

	var car: CarController = main_inst.find_child("PlayerCar", true, false) as CarController
	if car == null:
		push_error("FAIL: PlayerCar missing")
		quit(1)
		return

	# --- R1 / R2 Static & Hygiene Checks ---
	_check(
		car.car_model_path == "res://models/lb-works_ferrari_f40.glb",
		"car_model_path == res://models/lb-works_ferrari_f40.glb"
	)
	_check(
		not car.has_method("_scan_res_for_extensions"),
		"no recursive _scan_res_for_extensions method on CarController"
	)
	var car_script: Script = car.get_script() as Script
	if car_script != null:
		_check(
			not car_script.source_code.contains("ZIPReader"),
			"no ZIPReader archive scanning in car_controller.gd"
		)
	# Let _ready() and Jolt Physics settle for 90 frames before checking runtime-configured properties.
	for _i: int in range(90):
		await physics_frame

	_check(
		not GameSettings.has_user_selection,
		"_ready() does not prematurely set GameSettings.has_user_selection"
	)

	var spot_l: SpotLight3D = car.get_node_or_null("HeadlightLeft") as SpotLight3D
	var spot_r: SpotLight3D = car.get_node_or_null("HeadlightRight") as SpotLight3D
	print("HEADLIGHTS L=(enabled=%s begin=%.1f len=%.1f) R=(enabled=%s begin=%.1f len=%.1f)" % [
		str(spot_l.distance_fade_enabled) if spot_l != null else "null",
		spot_l.distance_fade_begin if spot_l != null else -1.0,
		spot_l.distance_fade_length if spot_l != null else -1.0,
		str(spot_r.distance_fade_enabled) if spot_r != null else "null",
		spot_r.distance_fade_begin if spot_r != null else -1.0,
		spot_r.distance_fade_length if spot_r != null else -1.0
	])
	_check(
		spot_l != null and spot_l.distance_fade_enabled
			and is_equal_approx(spot_l.distance_fade_begin, 140.0)
			and is_equal_approx(spot_l.distance_fade_length, 40.0),
		"HeadlightLeft distance_fade_enabled=true begin=140 length=40"
	)
	_check(
		spot_r != null and spot_r.distance_fade_enabled
			and is_equal_approx(spot_r.distance_fade_begin, 140.0)
			and is_equal_approx(spot_r.distance_fade_length, 40.0),
		"HeadlightRight distance_fade_enabled=true begin=140 length=40"
	)
	_check(car.gear_ratios.size() == 6, "6-speed gearbox configured")

	# --- Stage 1: Settle on track ---
	print("SETTLED y=%.3f front_weight=%.3f mass=%.0f com=%s" % [
		car.global_position.y, car.front_weight_fraction, car.mass, str(car.center_of_mass)
	])
	_check(is_equal_approx(car.mass, 1250.0), "chassis mass == 1250 kg")
	_check(
		absf(car.front_weight_fraction - 0.42) < 0.015,
		"front_weight_fraction ~ 0.42 (got %.3f)" % car.front_weight_fraction
	)
	_check(is_equal_approx(car.com_height_offset_m, -0.32), "com_height_offset_m == -0.32m")
	_check(
		car.global_position.y > -0.15 and car.global_position.y < 0.35,
		"car settled cleanly on road surface (y=%.3f)" % car.global_position.y
	)

	# --- Stage 2: Full-Throttle Acceleration & Turbo Boost Curve (960 frames = 16.0s) ---
	var max_boost_below_3400: float = 0.0
	var max_boost_high_rpm: float = 0.0
	var max_gear_reached: int = 1
	var max_speed_kmh: float = 0.0
	var wr: VehicleWheel3D = car.get_node("WheelRL") as VehicleWheel3D
	var wf: VehicleWheel3D = car.get_node("WheelFL") as VehicleWheel3D
	var fric_r_min: float = 99.0
	var fric_r_max: float = 0.0

	Input.action_press("throttle", 1.0)
	for f: int in range(960):
		await physics_frame
		if car.current_rpm < 3400.0:
			max_boost_below_3400 = maxf(max_boost_below_3400, car.current_boost_bar)
		elif car.current_rpm >= 4500.0:
			max_boost_high_rpm = maxf(max_boost_high_rpm, car.current_boost_bar)
		max_gear_reached = maxi(max_gear_reached, car.current_gear)
		max_speed_kmh = maxf(max_speed_kmh, car.current_speed_kmh)
		fric_r_min = minf(fric_r_min, wr.wheel_friction_slip)
		fric_r_max = maxf(fric_r_max, wr.wheel_friction_slip)

		if f % 90 == 0:
			print("ACCEL t=%.1fs v=%.0f km/h gear=%d rpm=%.0f boost=%.2f long_g=%.2f z=%.0f" % [
				f / 60.0, car.current_speed_kmh, car.current_gear, car.current_rpm,
				car.current_boost_bar, car.longitudinal_g, car.global_position.z
			])
			print("   DBG eng_force=%.0f rl_rpm=%.0f fl_rpm=%.0f skid_r=%.2f skid_f=%.2f fric_r=%.2f fric_f=%.2f steer=%.3f lat_g=%.2f slip=%.1f" % [
				wr.engine_force, wr.get_rpm(), wf.get_rpm(), wr.get_skidinfo(), wf.get_skidinfo(),
				wr.wheel_friction_slip, wf.wheel_friction_slip, car.steering, car.lateral_g, rad_to_deg(car.slip_angle_rad)
			])

	_check(
		max_boost_below_3400 <= 0.001,
		"turbo lag: boost == 0.0 bar below 3400 RPM (max=%.4f)" % max_boost_below_3400
	)
	_check(
		max_boost_high_rpm >= 1.05 and max_boost_high_rpm <= 1.11,
		"turbo boost reaches ~1.10 bar in 3500-7750 RPM window (max=%.3f)" % max_boost_high_rpm
	)
	_check(
		max_gear_reached >= 5 and max_speed_kmh >= 245.0,
		"6-speed accel reached %d+ gear and %.1f km/h" % [max_gear_reached, max_speed_kmh]
	)
	_check(
		(fric_r_max - fric_r_min) > 0.05,
		"dynamic wheel_friction_slip modulates with load/grip (range %.2f..%.2f)" % [fric_r_min, fric_r_max]
	)

	# --- Stage 3: Controlled High-Speed Cornering & Counter-Steer Stability ---
	# Reposition back to the start of the 900m front straight (keeping forward speed)
	# so cornering & emergency braking have full straight runway instead of hitting Z=+450 curve.
	var cruise_speed_ms: float = car.current_speed_kmh / 3.6
	var reset_xform: Transform3D = Transform3D(Basis.IDENTITY, Vector3(2.6, car.global_position.y, -400.0))
	var reset_vel: Vector3 = Vector3(0.0, 0.0, cruise_speed_ms)
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, reset_xform)
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, reset_vel)
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	car.global_transform = reset_xform
	car.linear_velocity = reset_vel
	car.angular_velocity = Vector3.ZERO
	for _i: int in range(10):
		await physics_frame

	# Steer right (-X) gently at 260+ km/h (0.28 input -> ~0.011 rad) to sweep lanes cleanly without touching guardrails.
	var peak_abs_lat_g: float = 0.0
	var max_abs_slip_deg: float = 0.0
	var max_abs_x: float = absf(car.global_position.x)
	var arb_contact_diff_nonzero: bool = false

	Input.action_press("steer_right", 0.28)
	for f: int in range(20):
		await physics_frame
		peak_abs_lat_g = maxf(peak_abs_lat_g, absf(car.lateral_g))
		max_abs_slip_deg = maxf(max_abs_slip_deg, absf(rad_to_deg(car.slip_angle_rad)))
		max_abs_x = maxf(max_abs_x, absf(car.global_position.x))
		if f % 5 == 0:
			print("  CORNER_R f=%d x=%.2f z=%.1f v=%.0f lat_g=%.2f slip=%.2f steer=%.4f" % [
				f, car.global_position.x, car.global_position.z, car.current_speed_kmh, car.lateral_g, rad_to_deg(car.slip_angle_rad), car.steering
			])
		if wf.is_in_contact() and (car.get_node("WheelFR") as VehicleWheel3D).is_in_contact():
			var fl_y: float = car.to_local(wf.get_contact_point()).y
			var fr_y: float = car.to_local((car.get_node("WheelFR") as VehicleWheel3D).get_contact_point()).y
			if absf(fr_y - fl_y) > 0.001:
				arb_contact_diff_nonzero = true
	Input.action_release("steer_right")

	Input.action_press("steer_left", 0.28)
	for f: int in range(18):
		await physics_frame
		peak_abs_lat_g = maxf(peak_abs_lat_g, absf(car.lateral_g))
		max_abs_slip_deg = maxf(max_abs_slip_deg, absf(rad_to_deg(car.slip_angle_rad)))
		max_abs_x = maxf(max_abs_x, absf(car.global_position.x))
		if f % 5 == 0:
			print("  CORNER_L f=%d x=%.2f z=%.1f v=%.0f lat_g=%.2f slip=%.2f steer=%.4f" % [
				f, car.global_position.x, car.global_position.z, car.current_speed_kmh, car.lateral_g, rad_to_deg(car.slip_angle_rad), car.steering
			])
	Input.action_release("steer_left")

	for _f: int in range(18):
		await physics_frame

	var corner_end_v: float = car.current_speed_kmh
	print("CORNER v=%.0f peak_lat_g=%.2f max_slip=%.1f deg max_x=%.2f steer=%.3f" % [
		corner_end_v, peak_abs_lat_g, max_abs_slip_deg, max_abs_x, car.steering
	])
	_check(
		peak_abs_lat_g >= 0.40 and peak_abs_lat_g < 2.90,
		"cornering achieved realistic lateral G without barrier impact (peak=%.2f g)" % peak_abs_lat_g
	)
	_check(
		max_abs_slip_deg < 20.0 and max_abs_x < 6.0,
		"cornering stayed well inside road guardrails (max_slip=%.1f deg, max_x=%.2f m)" % [max_abs_slip_deg, max_abs_x]
	)
	_check(arb_contact_diff_nonzero, "ARB local contact-point compression differential active in turn")

	# --- Stage 4: Straight Emergency Braking ---
	Input.action_release("throttle")
	Input.action_press("brake", 1.0)
	var min_long_g: float = 0.0
	var saw_downshift: bool = false
	var gear_before_brake: int = car.current_gear
	for f: int in range(360):
		await physics_frame
		min_long_g = minf(min_long_g, car.longitudinal_g)
		if car.current_gear < gear_before_brake and car.current_gear > 0:
			saw_downshift = true
		if f % 60 == 0:
			print("BRAKE t=%.1f v=%.0f gear=%d rpm=%.0f long_g=%.2f abs=%s" % [
				f / 60.0, car.current_speed_kmh, car.current_gear, car.current_rpm,
				car.longitudinal_g, str(car.is_abs_active)
			])
	Input.action_release("brake")

	_check(
		min_long_g < -0.5,
		"straight braking deceleration longitudinal_g < -0.5 (min=%.2f g)" % min_long_g
	)
	_check(
		car.current_speed_kmh < corner_end_v * 0.45,
		"braking reduced speed cleanly (%.0f -> %.0f km/h)" % [corner_end_v, car.current_speed_kmh]
	)
	_check(saw_downshift, "auto-downshift engaged during braking deceleration")

	# --- Stage 5: Transmission Toggle & GameSettings Sync + Manual Shift Check ---
	var toggle_ev: InputEventAction = InputEventAction.new()
	toggle_ev.action = "toggle_auto_shift"
	toggle_ev.pressed = true
	root.push_input(toggle_ev)
	await process_frame
	_check(
		GameSettings.has_user_selection and GameSettings.auto_shift == false and car.auto_shift == false,
		"M/Tab toggle_auto_shift updates car.auto_shift and GameSettings"
	)

	var toggle_ev2: InputEventAction = InputEventAction.new()
	toggle_ev2.action = "toggle_auto_shift"
	toggle_ev2.pressed = true
	root.push_input(toggle_ev2)
	await process_frame
	_check(
		GameSettings.auto_shift == true and car.auto_shift == true,
		"second toggle_auto_shift restores automatic mode in GameSettings"
	)

	# Verify _ready() respects GameSettings.auto_shift when has_user_selection == true.
	GameSettings.has_user_selection = true
	GameSettings.auto_shift = false
	var check_car: CarController = load("res://scenes/player_car.tscn").instantiate() as CarController
	root.add_child(check_car)
	await process_frame
	_check(
		check_car.auto_shift == false,
		"_ready() reads GameSettings.auto_shift when GameSettings.has_user_selection is true"
	)
	check_car.queue_free()
	await process_frame

	# Clean up GameSettings static state before Stage 6 checks.
	GameSettings.has_user_selection = false
	GameSettings.auto_shift = true

	# --- Stage 6: SPEC.md §5.1 Scene, Shader, Environment & TimeOfDay Assertions ---
	var speed_layer: CanvasLayer = main_inst.find_child("SpeedEffectsLayer", true, false) as CanvasLayer
	_check(
		speed_layer != null and speed_layer.layer == 5,
		"CarVFX/SpeedEffectsLayer.layer == 5"
	)
	var game_hud: CanvasLayer = main_inst.get_node_or_null("GameHUD") as CanvasLayer
	_check(
		game_hud != null and game_hud.layer == 20,
		"GameHUD.layer == 20"
	)

	var found_lightmap: bool = false
	var stack: Array[Node] = [main_inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is LightmapGI:
			found_lightmap = true
			break
		for c: Node in n.get_children():
			stack.append(c)
	_check(not found_lightmap, "Zero LightmapGI nodes in TrackShutoku and main.tscn")

	var we: WorldEnvironment = main_inst.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var env: Environment = we.environment if we != null else null
	_check(
		env != null
			and (env.tonemap_mode == Environment.TONE_MAPPER_AGX or env.tonemap_mode == Environment.TONE_MAPPER_ACES)
			and env.adjustment_enabled and is_equal_approx(env.adjustment_contrast, 1.22)
			and env.ssao_enabled and env.ssil_enabled,
		"WorldEnvironment uses AgX/ACES, contrast==1.22, SSAO, and SSIL"
	)

	var asphalt_shader: Shader = load("res://shaders/asphalt_pbr.gdshader") as Shader
	var road_mi: MeshInstance3D = main_inst.find_child("ShutokuRoadSurface", true, false) as MeshInstance3D
	var road_sm: ShaderMaterial = road_mi.material_override as ShaderMaterial if road_mi != null else null
	var base_r_param: Variant = road_sm.get_shader_parameter("base_roughness") if road_sm != null else null
	var base_r_ok: bool = false
	if base_r_param != null:
		base_r_ok = float(base_r_param) >= 0.80 and float(base_r_param) <= 0.92
	elif asphalt_shader != null:
		base_r_ok = asphalt_shader.code.contains("base_roughness : hint_range(0.75, 0.96) = 0.87;")
	_check(
		asphalt_shader != null and base_r_ok and asphalt_shader.code.contains("CLEARCOAT = 0.0;"),
		"asphalt_pbr.gdshader base_roughness in [0.80, 0.92] and CLEARCOAT = 0.0"
	)

	var tod_node: Node = main_inst.get_node_or_null("TimeOfDay")
	GameSettings.has_user_selection = false
	GameSettings.time_of_day = 0
	var tod_ev: InputEventAction = InputEventAction.new()
	tod_ev.action = "toggle_time_of_day"
	tod_ev.pressed = true
	root.push_input(tod_ev)
	await process_frame
	_check(
		tod_node != null and GameSettings.has_user_selection == true and GameSettings.time_of_day == 1,
		"Pressing [T] toggle_time_of_day updates GameSettings.time_of_day and has_user_selection"
	)
	if tod_node != null and tod_node.has_method("set_time_preset"):
		tod_node.call("set_time_preset", 0)
		await process_frame

	# --- Stage 7: Manual Downshift Rev-Match Blip & 2-Way LSD Deceleration ---
	var test_xform: Transform3D = Transform3D(Basis.IDENTITY, Vector3(2.6, 0.40, -400.0))
	var test_vel: Vector3 = Vector3(0.0, 0.0, 38.0) # ~137 km/h
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, test_xform)
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, test_vel)
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	car.global_transform = test_xform
	car.linear_velocity = test_vel
	car.angular_velocity = Vector3.ZERO
	car.auto_shift = false
	car.current_gear = 4
	for _i: int in range(15):
		await physics_frame

	var rpm_before_downshift: float = car.current_rpm
	var shift_down_ev: InputEventAction = InputEventAction.new()
	shift_down_ev.action = "shift_down"
	shift_down_ev.pressed = true
	root.push_input(shift_down_ev)
	await physics_frame
	await physics_frame
	_check(
		car.current_gear == 3 and car.current_rpm > rpm_before_downshift + 800.0 and car._blip_timer > 0.0,
		"Manual downshift rev-match blip raises RPM in lower gear (%d->%d, %.0f->%.0f rpm)" % [4, car.current_gear, rpm_before_downshift, car.current_rpm]
	)

	# 2-way LSD deceleration: coast off-throttle in a turn so rear wheel RPMs differ under engine braking
	Input.action_press("steer_left", 0.45)
	var wr_l: VehicleWheel3D = car.get_node("WheelRL") as VehicleWheel3D
	var wr_r: VehicleWheel3D = car.get_node("WheelRR") as VehicleWheel3D
	var lsd_decel_observed: bool = false
	for _i: int in range(45):
		await physics_frame
		if wr_l.engine_force < -10.0 and wr_r.engine_force < -10.0:
			var rpm_l: float = absf(wr_l.get_rpm())
			var rpm_r: float = absf(wr_r.get_rpm())
			if absf(rpm_l - rpm_r) > 2.0:
				var faster_mag: float = absf(wr_l.engine_force) if rpm_l > rpm_r else absf(wr_r.engine_force)
				var slower_mag: float = absf(wr_r.engine_force) if rpm_l > rpm_r else absf(wr_l.engine_force)
				if faster_mag > slower_mag:
					lsd_decel_observed = true
					break
	Input.action_release("steer_left")
	_check(lsd_decel_observed, "2-way LSD applies stronger engine-braking torque to faster rear wheel under deceleration")

	# Clean up GameSettings static state before exit.
	GameSettings.has_user_selection = false
	GameSettings.time_of_day = 0
	GameSettings.auto_shift = true
	GameSettings.traffic_density = GameSettings.TrafficDensity.MEDIUM

	if _failures.is_empty():
		print("=== PHYSICS SIM COMPLETE (ALL CHECKS PASSED) ===")
		quit(0)
	else:
		push_error("=== PHYSICS SIM FAILED (%d checks) ===" % _failures.size())
		quit(1)
