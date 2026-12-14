extends SceneTree

const GameSettings = preload("res://scripts/game_settings.gd")

func _initialize() -> void:
	_run()

func _run() -> void:
	var shots_abs: String = ProjectSettings.globalize_path("res://debug_shots")
	DirAccess.make_dir_recursive_absolute(shots_abs)

	# 1. Capture MainMenu live 3D preview (Day & Night)
	GameSettings.has_user_selection = true
	GameSettings.time_of_day = 1 # Day
	var menu_packed: PackedScene = load("res://scenes/main_menu.tscn") as PackedScene
	var menu_inst: Node = menu_packed.instantiate()
	root.add_child(menu_inst)
	for _i: int in range(25):
		await physics_frame
	for _i: int in range(10):
		await process_frame
	await RenderingServer.frame_post_draw
	_save_png(shots_abs.path_join("audit_01_main_menu_day.png"))
	menu_inst.queue_free()
	await process_frame
	await process_frame

	# 2. Load main.tscn for Dawn, Ramp seams, Ground tire sinkage, Castle, Jetty
	GameSettings.traffic_density = GameSettings.TrafficDensity.LIGHT
	GameSettings.time_of_day = 3 # Dawn
	var main_packed: PackedScene = load("res://scenes/main.tscn") as PackedScene
	var main_inst: Node = main_packed.instantiate()
	root.add_child(main_inst)
	for _i: int in range(30):
		await physics_frame
	var tod: Node = main_inst.get_node("TimeOfDay")
	var car: VehicleBody3D = main_inst.get_node("PlayerCar") as VehicleBody3D

	var cam: Camera3D = Camera3D.new()
	cam.fov = 55.0
	cam.far = 2600.0
	main_inst.add_child(cam)
	cam.current = true

	# Shot 2: Dawn panorama over Autobahn + Tanndorf + Lake
	tod.call("set_time_preset", 3)
	cam.global_position = Vector3(65.0, 22.0, -140.0)
	cam.look_at(Vector3(140.0, -12.0, 40.0), Vector3.UP)
	await _settle_and_save(shots_abs.path_join("audit_02_dawn_overview.png"))

	# Shot 3: Day close-up of Ausfahrt gore nose & gantry post at Z=-35
	tod.call("set_time_preset", 1)
	cam.global_position = Vector3(11.0, 4.5, -56.0)
	cam.look_at(Vector3(10.0, 1.5, -34.0), Vector3.UP)
	await _settle_and_save(shots_abs.path_join("audit_03_ausfahrt_gore_gantry.png"))

	# Shot 4: Day close-up of Auffahrt top merge at Z=+320 (protruding wall at X=7.55)
	cam.global_position = Vector3(4.0, 2.8, 300.0)
	cam.look_at(Vector3(9.0, 0.8, 322.0), Vector3.UP)
	await _settle_and_save(shots_abs.path_join("audit_04_auffahrt_merge_wall.png"))

	# Shot 5: F40 settled on Autobahn A5 ground road to check tire-to-asphalt contact (8cm sinkage!)
	var a5_xf: Transform3D = Transform3D(Basis.IDENTITY, Vector3(120.0, -17.4, -100.0))
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, a5_xf)
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
	car.global_transform = a5_xf
	car.linear_velocity = Vector3.ZERO
	for _i: int in range(45):
		await physics_frame
	cam.global_position = car.global_position + Vector3(3.1, 0.42, 0.0)
	cam.look_at(car.global_position + Vector3(0.0, 0.32, 0.0), Vector3.UP)
	await _settle_and_save(shots_abs.path_join("audit_05_ground_tire_sinkage.png"))

	# Shot 6: Burg Hohenfels Castle & Titisee Boathouse/Jetty
	cam.global_position = Vector3(-560.0, 48.0, -130.0)
	cam.look_at(Vector3(-750.0, 35.0, -270.0), Vector3.UP)
	await _settle_and_save(shots_abs.path_join("audit_06_burg_hohenfels.png"))

	cam.global_position = Vector3(250.0, -9.0, -52.0)
	cam.look_at(Vector3(282.0, -16.5, -20.0), Vector3.UP)
	await _settle_and_save(shots_abs.path_join("audit_07_titisee_jetty.png"))

	quit(0)

func _settle_and_save(path: String) -> void:
	for _i: int in range(8):
		await process_frame
	await RenderingServer.frame_post_draw
	_save_png(path)

func _save_png(abs_path: String) -> void:
	var img: Image = root.get_texture().get_image()
	if img != null:
		img.save_png(abs_path)
		print("Saved: %s" % abs_path)
