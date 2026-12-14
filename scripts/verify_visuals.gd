extends SceneTree

## Diagnostic verification runner for ACAI Racing.
## Spawns main.tscn on the real D3D12 Forward+ renderer, settles Jolt Physics,
## logs wheel-to-fender / ground / headlight alignment metrics, and captures
## rear-chase, front-3/4, and side-wheel PNG screenshots to res://debug_shots/.


func _initialize() -> void:
	_run_diagnostics()


func _run_diagnostics() -> void:
	var shots_abs: String = ProjectSettings.globalize_path("res://debug_shots")
	DirAccess.make_dir_recursive_absolute(shots_abs)

	var main_packed: PackedScene = load("res://scenes/main.tscn") as PackedScene
	if main_packed == null:
		push_error("Failed to load res://scenes/main.tscn")
		quit(1)
		return

	var main_inst: Node = main_packed.instantiate()
	root.add_child(main_inst)

	var car: Node3D = main_inst.find_child("PlayerCar", true, false) as Node3D
	if car == null:
		push_error("PlayerCar not found in main.tscn")
		quit(1)
		return

	# Let Jolt Physics settle the car onto the road, SubViewport C1 signs render, and TAA/fog stabilize.
	for f_idx: int in range(120):
		await physics_frame
		if f_idx in [0, 1, 5, 20, 64, 119]:
			var wfl: VehicleWheel3D = car.get_node_or_null("WheelFL") as VehicleWheel3D
			var w_gy: float = wfl.global_position.y if wfl != null else 0.0
			var w_ly: float = wfl.position.y if wfl != null else 0.0
			var c_y: float = wfl.get_contact_point().y if (wfl != null and wfl.is_in_contact()) else -999.0
			print("FRAME %d: car.y=%.4f wfl.local_y=%.4f wfl.global_y=%.4f contact_y=%.4f radius=%.3f" % [f_idx, car.global_position.y, w_ly, w_gy, c_y, wfl.wheel_radius if wfl != null else 0.0])
	await process_frame

	_print_diagnostics(car)

	# 1. Rear chase camera view (native gameplay framing).
	await RenderingServer.frame_post_draw
	_save_viewport_png(shots_abs.path_join("01_rear_chase.png"))

	# 2. Front 3/4 view to inspect headlights, splitter clearance, and front fender fitment.
	var diag_cam: Camera3D = Camera3D.new()
	diag_cam.name = "DiagnosticCamera"
	diag_cam.fov = 48.0
	diag_cam.far = 900.0
	main_inst.add_child(diag_cam)
	diag_cam.current = true

	diag_cam.global_position = car.to_global(Vector3(3.15, 1.12, 3.85))
	diag_cam.look_at(car.to_global(Vector3(0.0, 0.50, 0.30)), Vector3.UP)
	for _i: int in range(8):
		await process_frame
	await RenderingServer.frame_post_draw
	_save_viewport_png(shots_abs.path_join("02_front_34.png"))

	# 3. Low side-wheel profile to inspect tire-to-asphalt & wheel-to-fender arch clearance.
	diag_cam.global_position = car.to_global(Vector3(3.25, 0.46, 0.0))
	diag_cam.look_at(car.to_global(Vector3(0.0, 0.44, 0.0)), Vector3.UP)
	for _i: int in range(8):
		await process_frame
	await RenderingServer.frame_post_draw
	_save_viewport_png(shots_abs.path_join("03_side_wheel.png"))

	# 4. Overhead steel truss gantry & dynamic retro-reflective Tokyo C1 sign.
	diag_cam.global_position = Vector3(0.0, 2.6, -328.0)
	diag_cam.look_at(Vector3(0.0, 6.2, -295.0), Vector3.UP)
	for _i: int in range(8):
		await process_frame
	await RenderingServer.frame_post_draw
	_save_viewport_png(shots_abs.path_join("04_c1_gantry_sign.png"))

	# 5. Inside 2400K warm sodium-vapor concrete tunnel (Z in [120..280]).
	var tunnel_xform: Transform3D = Transform3D(Basis.IDENTITY, Vector3(2.6, 0.02, 195.0))
	if car is RigidBody3D:
		var rb: RigidBody3D = car as RigidBody3D
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
		PhysicsServer3D.body_set_state(rb.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, tunnel_xform)
	car.global_transform = tunnel_xform
	diag_cam.global_position = Vector3(5.3, 1.25, 190.8)
	diag_cam.look_at(Vector3(2.5, 0.50, 195.5), Vector3.UP)
	for _i: int in range(6):
		await physics_frame
	for _i: int in range(4):
		await process_frame
	await RenderingServer.frame_post_draw
	_save_viewport_png(shots_abs.path_join("05_sodium_tunnel.png"))

	print("=== DIAGNOSTICS COMPLETE ===")
	quit(0)


func _save_viewport_png(abs_path: String) -> void:
	var img: Image = root.get_texture().get_image()
	if img == null:
		push_error("Null viewport image for: " + abs_path)
		return
	var err: Error = img.save_png(abs_path)
	print("Saved screenshot (%dx%d, err=%d): %s" % [img.get_width(), img.get_height(), err, abs_path])


func _print_diagnostics(car: Node3D) -> void:
	print("=== PLAYER CAR DIAGNOSTICS ===")
	print("PlayerCar global_pos=%s rot_deg=%s" % [str(car.global_position), str(car.global_rotation_degrees)])

	var visual_mesh: Node3D = car.get_node_or_null("VisualMesh") as Node3D
	if visual_mesh != null:
		var body_aabb: AABB = _compute_visible_world_aabb(visual_mesh, true)
		print("Body world AABB min=%s max=%s size=%s" % [str(body_aabb.position), str(body_aabb.end), str(body_aabb.size)])

	for w_name: String in ["WheelFL", "WheelFR", "WheelRL", "WheelRR"]:
		var wheel: VehicleWheel3D = car.get_node_or_null(w_name) as VehicleWheel3D
		if wheel == null:
			continue
		var w_world_y: float = wheel.global_position.y
		var tire_bottom_y: float = w_world_y - wheel.wheel_radius
		var contact_pt: Vector3 = wheel.get_contact_point() if wheel.is_in_contact() else Vector3.ZERO
		var quad_key: String = w_name.substr(5, 2)
		# Prefer the bound GLB slot under VisualMesh; the wheel-local slot is only a
		# placeholder and may be empty, which produced misleading zero AABBs.
		var slot: Node3D = null
		if visual_mesh != null:
			slot = visual_mesh.get_node_or_null("WheelGLBSlot_" + quad_key) as Node3D
		if slot == null:
			slot = wheel.get_node_or_null("WheelGLBSlot") as Node3D
		var tire_mesh_aabb: AABB = _compute_visible_world_aabb(slot, false) if slot != null else AABB()
		print(
			"%s local_pos=%s radius=%.3f rest=%.3f in_contact=%s contact=%s wheel_bottom_y=%.4f mesh_aabb_min_y=%.4f mesh_aabb_max_y=%.4f"
			% [
				w_name,
				str(wheel.position),
				wheel.wheel_radius,
				wheel.wheel_rest_length,
				str(wheel.is_in_contact()),
				str(contact_pt),
				tire_bottom_y,
				tire_mesh_aabb.position.y,
				tire_mesh_aabb.end.y
			]
		)

	for l_name: String in ["HeadlightLeft", "HeadlightRight"]:
		var spot: SpotLight3D = car.get_node_or_null(l_name) as SpotLight3D
		if spot == null:
			continue
		var beam_dir: Vector3 = -spot.global_transform.basis.z
		print(
			"%s local_pos=%s world_pos=%s beam_dir=%s energy=%.2f visible=%s"
			% [l_name, str(spot.position), str(spot.global_position), str(beam_dir), spot.light_energy, str(spot.visible)]
		)


func _compute_visible_world_aabb(root_node: Node, exclude_calipers: bool) -> AABB:
	var has_b: bool = false
	var combined: AABB = AABB()
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c: Node in n.get_children():
			if exclude_calipers and c.name.begins_with("CaliperMount_"):
				continue
			stack.append(c)
		if n is MeshInstance3D:
			var mi: MeshInstance3D = n as MeshInstance3D
			if not mi.visible or mi.mesh == null:
				continue
			var wa: AABB = mi.global_transform * mi.mesh.get_aabb()
			combined = wa if not has_b else combined.merge(wa)
			has_b = true
	return combined
