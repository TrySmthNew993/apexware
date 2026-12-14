extends SceneTree

const GameSettings = preload("res://scripts/game_settings.gd")
const CarCatalog = preload("res://scripts/car_catalog.gd")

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
	GameSettings.selected_car_index = 0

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

	for _i: int in range(30):
		await physics_frame

	var expected_gears: Array[int] = [6, 5, 8, 8, 6]

	for idx: int in range(CarCatalog.get_car_count()):
		var spec: Dictionary = CarCatalog.get_car(idx)
		var c_name: String = String(spec["name"])
		car.apply_car_spec(idx, true)

		# Reset car cleanly onto front straight
		var reset_xform: Transform3D = Transform3D(Basis.IDENTITY, Vector3(2.6, 0.35, -360.0))
		PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, reset_xform)
		PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
		car.global_transform = reset_xform
		car.linear_velocity = Vector3.ZERO
		car.angular_velocity = Vector3.ZERO

		for _s: int in range(30):
			await physics_frame

		var aabb: AABB = car.imported_car_aabb
		_check(
			absf(aabb.size.z - car.target_car_length_m) <= 0.25,
			"[%s] AABB length %.2fm within +-0.25m of %.2fm" % [c_name, aabb.size.z, car.target_car_length_m]
		)
		_check(
			absf(aabb.position.y) < 0.05,
			"[%s] AABB bottom grounded (y=%.4f)" % [c_name, aabb.position.y]
		)
		_check(
			car._wheel_followers.size() == 4,
			"[%s] 4 wheel followers bound (got %d)" % [c_name, car._wheel_followers.size()]
		)
		_check(
			car.global_position.y > -0.15 and car.global_position.y < 0.45,
			"[%s] settled on road (y=%.3f)" % [c_name, car.global_position.y]
		)
		_check(
			car.gear_ratios.size() == expected_gears[idx],
			"[%s] gearbox has %d gears" % [c_name, expected_gears[idx]]
		)

		if idx == 3:
			_check(car._wheel_fl.use_as_traction, "[%s] AWD front wheel traction enabled" % c_name)
		else:
			_check(not car._wheel_fl.use_as_traction, "[%s] RWD front wheel traction disabled" % c_name)

		var max_spd: float = 0.0
		var max_boost: float = 0.0
		Input.action_press("throttle", 1.0)
		for _f: int in range(240):
			await physics_frame
			max_spd = maxf(max_spd, car.current_speed_kmh)
			max_boost = maxf(max_boost, car.current_boost_bar)
		Input.action_release("throttle")

		_check(
			max_spd > 80.0,
			"[%s] 4s accel reached %.1f km/h (> 80 km/h)" % [c_name, max_spd]
		)
		if idx == 1:
			_check(max_boost <= 0.001, "[%s] NA V12 boost == 0.0 (max=%.4f)" % [c_name, max_boost])

	if _failures.is_empty():
		print("=== ALL CHECKS PASSED (%d cars verified) ===" % CarCatalog.get_car_count())
		quit(0)
	else:
		push_error("=== %d CHECKS FAILED ===" % _failures.size())
		quit(1)
