extends AnimatableBody3D
class_name RemotePlayerCar

## Replicated remote player F40 vehicle with dead-reckoned interpolation,
## wheel spin/steering, custom clearcoat paint, fluted lights, and billboard nametag.

const GameSettings = preload("res://scripts/game_settings.gd")
const CarCatalog = preload("res://scripts/car_catalog.gd")

const TARGET_LENGTH_M: float = 4.44
const WHEEL_RADIUS_M: float = 0.32

var peer_id: int = 0
var driver_name: String = "Driver"
var paint_index: int = 0
var car_index: int = 0
var _preserve_livery: bool = false

var _target_pos: Vector3 = Vector3.ZERO
var _target_rot: Quaternion = Quaternion.IDENTITY
var _target_vel: Vector3 = Vector3.ZERO
var _target_steer: float = 0.0
var _target_speed_kmh: float = 0.0
var _target_brake: bool = false
var _target_headlights: bool = true
var _has_snapshot: bool = false
var _snapshot_age: float = 0.0

var _visual_root: Node3D = null
var _nametag: Label3D = null
var _headlight_omni: OmniLight3D = null
var _paint_mat: ShaderMaterial = null
var _headlight_mat: ShaderMaterial = null
var _taillight_mat: ShaderMaterial = null
var _wheel_slots: Array[Dictionary] = []
var _brake_blend: float = 0.0
var _headlight_blend: float = 1.0


func _ready() -> void:
	collision_layer = 8 # Remote_Players
	collision_mask = 0
	sync_to_physics = false

	_build_collider()
	_build_visuals()
	_build_lights_and_nametag()
	set_paint_index(paint_index)
	set_driver_name(driver_name)


func configure_player(p_id: int, p_name: String, p_paint: int, p_car: int = 0) -> void:
	peer_id = p_id
	driver_name = p_name
	paint_index = clampi(p_paint, 0, GameSettings.CAR_PAINTS.size() - 1)
	var clamped_car: int = clampi(p_car, 0, CarCatalog.get_car_count() - 1)
	var car_changed_flag: bool = (clamped_car != car_index)
	car_index = clamped_car
	if is_inside_tree():
		if car_changed_flag and _visual_root != null:
			if _visual_root.get_parent() == self:
				remove_child(_visual_root)
			_visual_root.queue_free()
			_visual_root = null
			_wheel_slots.clear()
			_build_visuals()
		set_paint_index(paint_index)
		set_driver_name(driver_name)


func set_driver_name(p_name: String) -> void:
	driver_name = p_name
	if _nametag != null:
		_nametag.text = "%s\n%.0f KM/H" % [driver_name, _target_speed_kmh]


func set_paint_index(p_paint: int) -> void:
	paint_index = clampi(p_paint, 0, GameSettings.CAR_PAINTS.size() - 1)
	if _paint_mat != null:
		var preset: Dictionary = GameSettings.get_paint_preset(paint_index)
		_paint_mat.set_shader_parameter("base_albedo", preset["base"] as Color)
		_paint_mat.set_shader_parameter("pearl_shift_color", preset["pearl"] as Color)


func apply_network_state(state: Dictionary) -> void:
	var p: Variant = state.get("pos", global_position)
	var r: Variant = state.get("rot", global_transform.basis.get_rotation_quaternion())
	var v: Variant = state.get("vel", Vector3.ZERO)
	_target_pos = p as Vector3 if p is Vector3 else global_position
	_target_rot = (r as Quaternion).normalized() if r is Quaternion else Quaternion.IDENTITY
	_target_vel = v as Vector3 if v is Vector3 else Vector3.ZERO
	_target_steer = float(state.get("steer", 0.0))
	_target_speed_kmh = float(state.get("speed_kmh", 0.0))
	_target_brake = bool(state.get("brake", false))
	_target_headlights = bool(state.get("headlights_on", true))
	_snapshot_age = 0.0

	if not _has_snapshot:
		_has_snapshot = true
		global_transform = Transform3D(Basis(_target_rot), _target_pos)


func _physics_process(delta: float) -> void:
	if not _has_snapshot or delta <= 0.0:
		return

	_snapshot_age += delta
	var dead_reckon_pos: Vector3 = _target_pos + _target_vel * minf(_snapshot_age, 0.12)
	var dist_err: float = global_position.distance_to(dead_reckon_pos)
	if dist_err > 18.0:
		global_transform = Transform3D(Basis(_target_rot), dead_reckon_pos)
	else:
		var pos_alpha: float = 1.0 - exp(-14.0 * delta)
		var rot_alpha: float = 1.0 - exp(-14.0 * delta)
		var new_pos: Vector3 = global_position.lerp(dead_reckon_pos, pos_alpha)
		var cur_q: Quaternion = global_transform.basis.get_rotation_quaternion().normalized()
		var tgt_q: Quaternion = _target_rot
		if cur_q.dot(tgt_q) < 0.0:
			tgt_q = -tgt_q
		var new_rot: Quaternion = cur_q.slerp(tgt_q, rot_alpha).normalized()
		global_transform = Transform3D(Basis(new_rot), new_pos)

	var speed_ms: float = _target_speed_kmh / 3.6
	for entry: Dictionary in _wheel_slots:
		var slot: Node3D = entry["node"] as Node3D
		if slot == null:
			continue
		var steers: bool = bool(entry["steers"])
		var roll_angle: float = float(entry["roll"]) + (speed_ms / WHEEL_RADIUS_M) * delta
		entry["roll"] = wrapf(roll_angle, -TAU, TAU)
		var yaw: float = _target_steer if steers else 0.0
		slot.basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, float(entry["roll"]))

	_brake_blend = lerpf(_brake_blend, 1.0 if _target_brake else 0.0, 1.0 - exp(-16.0 * delta))
	_headlight_blend = lerpf(_headlight_blend, 1.0 if _target_headlights else 0.0, 1.0 - exp(-12.0 * delta))

	if _headlight_mat != null:
		_headlight_mat.set_shader_parameter("emission_energy", lerpf(0.05, 5.2, _headlight_blend))
	if _taillight_mat != null:
		var tail_base: float = lerpf(0.08, 1.5, _headlight_blend)
		_taillight_mat.set_shader_parameter("emission_energy", maxf(tail_base, lerpf(tail_base, 7.5, _brake_blend)))
	if _headlight_omni != null:
		_headlight_omni.visible = _headlight_blend > 0.05
		_headlight_omni.light_energy = 1.65 * _headlight_blend
	if _nametag != null:
		_nametag.text = "%s\n%.0f KM/H" % [driver_name, _target_speed_kmh]


func _build_collider() -> void:
	var col: CollisionShape3D = CollisionShape3D.new()
	col.name = "RemoteCollider"
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(1.72, 0.68, 4.38)
	col.shape = box
	col.position = Vector3(0.0, 0.62, 0.0)
	add_child(col)


func _build_lights_and_nametag() -> void:
	_headlight_omni = OmniLight3D.new()
	_headlight_omni.name = "RemoteHeadlightOmni"
	_headlight_omni.light_color = Color(1.0, 0.92, 0.76, 1.0)
	_headlight_omni.light_energy = 1.65
	_headlight_omni.omni_range = 18.0
	_headlight_omni.omni_attenuation = 1.4
	_headlight_omni.shadow_enabled = false
	_headlight_omni.distance_fade_enabled = true
	_headlight_omni.distance_fade_begin = 95.0
	_headlight_omni.distance_fade_length = 30.0
	_headlight_omni.position = Vector3(0.0, 0.56, 2.55)
	add_child(_headlight_omni)

	_nametag = Label3D.new()
	_nametag.name = "DriverNametag"
	_nametag.position = Vector3(0.0, 1.95, 0.0)
	_nametag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_nametag.no_depth_test = false
	_nametag.fixed_size = false
	_nametag.pixel_size = 0.0055
	_nametag.font_size = 42
	_nametag.outline_size = 10
	_nametag.modulate = Color(1.0, 0.90, 0.65, 0.95)
	_nametag.outline_modulate = Color(0.04, 0.04, 0.06, 0.92)
	add_child(_nametag)


func _build_visuals() -> void:
	_visual_root = Node3D.new()
	_visual_root.name = "VisualMesh"
	add_child(_visual_root)

	_create_shared_shaders()

	var spec: Dictionary = CarCatalog.get_car(car_index)
	var model_path: String = String(spec.get("model_path", "res://models/lb-works_ferrari_f40.glb"))
	var target_len: float = float(spec.get("length_m", TARGET_LENGTH_M))
	_preserve_livery = bool(spec.get("preserve_livery", false))
	var model_inst: Node3D = _load_glb_model(model_path)
	if model_inst == null:
		_build_fallback_box_visuals()
		return

	var model_root: Node3D = Node3D.new()
	model_root.name = "ImportedModelRoot"
	_visual_root.add_child(model_root)
	model_root.add_child(model_inst)

	var all_meshes: Array[MeshInstance3D] = _collect_meshes(model_inst)
	if all_meshes.is_empty():
		model_root.queue_free()
		_build_fallback_box_visuals()
		return

	var aabb: AABB = _compute_relative_aabb(_visual_root, all_meshes)
	if aabb.size.x > aabb.size.z * 1.15:
		model_root.rotate_y(PI * 0.5)
		aabb = _compute_relative_aabb(_visual_root, all_meshes)

	if _is_model_facing_backward(_visual_root, all_meshes):
		model_root.rotate_y(PI)
		aabb = _compute_relative_aabb(_visual_root, all_meshes)

	var scale_factor: float = target_len / maxf(aabb.size.z, 0.01)
	model_root.scale *= scale_factor
	aabb = _compute_relative_aabb(_visual_root, all_meshes)
	var center_pt: Vector3 = aabb.get_center()
	model_root.position += Vector3(-center_pt.x, -aabb.position.y, -center_pt.z)

	_bind_wheel_slots(all_meshes)
	_apply_materials(all_meshes)


func _create_shared_shaders() -> void:
	var clearcoat_shader: Shader = load("res://shaders/car_clearcoat.gdshader") as Shader
	var refractor_shader: Shader = load("res://shaders/headlight_refractor.gdshader") as Shader
	var preset: Dictionary = GameSettings.get_paint_preset(paint_index)

	if clearcoat_shader != null:
		_paint_mat = ShaderMaterial.new()
		_paint_mat.shader = clearcoat_shader
		_paint_mat.set_shader_parameter("base_albedo", preset["base"] as Color)
		_paint_mat.set_shader_parameter("pearl_shift_color", preset["pearl"] as Color)
		_paint_mat.set_shader_parameter("metallic_value", 0.65)
		_paint_mat.set_shader_parameter("base_roughness", 0.18)
		_paint_mat.set_shader_parameter("specular_level", 0.65)
		_paint_mat.set_shader_parameter("clearcoat_level", 1.0)
		_paint_mat.set_shader_parameter("clearcoat_roughness_value", 0.04)

	if refractor_shader != null:
		_headlight_mat = ShaderMaterial.new()
		_headlight_mat.shader = refractor_shader
		_headlight_mat.set_shader_parameter("lens_tint", Color(0.86, 0.88, 0.90, 1.0))
		_headlight_mat.set_shader_parameter("housing_chrome_color", Color(0.06, 0.065, 0.078, 1.0))
		_headlight_mat.set_shader_parameter("bulb_emission_color", Color(1.0, 0.941, 0.761, 1.0))
		_headlight_mat.set_shader_parameter("flute_rib_count", 40.0)
		_headlight_mat.set_shader_parameter("flute_normal_strength", 0.94)
		_headlight_mat.set_shader_parameter("emission_energy", 5.2)

		_taillight_mat = ShaderMaterial.new()
		_taillight_mat.shader = refractor_shader
		_taillight_mat.set_shader_parameter("lens_tint", Color(0.45, 0.03, 0.04, 1.0))
		_taillight_mat.set_shader_parameter("housing_chrome_color", Color(0.08, 0.012, 0.012, 1.0))
		_taillight_mat.set_shader_parameter("bulb_emission_color", Color(1.0, 0.14, 0.05, 1.0))
		_taillight_mat.set_shader_parameter("flute_rib_count", 44.0)
		_taillight_mat.set_shader_parameter("horizontal_cell_count", 3.0)
		_taillight_mat.set_shader_parameter("flute_normal_strength", 0.90)
		_taillight_mat.set_shader_parameter("emission_energy", 1.5)


func _load_glb_model(res_path: String) -> Node3D:
	if ResourceLoader.exists(res_path):
		var packed: PackedScene = ResourceLoader.load(res_path) as PackedScene
		if packed != null:
			var inst: Node = packed.instantiate()
			if inst is Node3D:
				return inst as Node3D
			if inst != null:
				inst.queue_free()
	var abs_path: String = ProjectSettings.globalize_path(res_path)
	if FileAccess.file_exists(abs_path):
		var doc: GLTFDocument = GLTFDocument.new()
		var state: GLTFState = GLTFState.new()
		if doc.append_from_file(abs_path, state) == OK:
			var gen: Node = doc.generate_scene(state)
			if gen is Node3D:
				return gen as Node3D
			if gen != null:
				gen.queue_free()
	return null


func _build_fallback_box_visuals() -> void:
	var body_mesh: MeshInstance3D = MeshInstance3D.new()
	var b: BoxMesh = BoxMesh.new()
	b.size = Vector3(1.78, 0.56, 4.44)
	body_mesh.mesh = b
	body_mesh.position = Vector3(0.0, 0.52, 0.0)
	if _paint_mat != null:
		body_mesh.material_override = _paint_mat
	_visual_root.add_child(body_mesh)


func _collect_meshes(root: Node) -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child: Node in node.get_children():
			stack.append(child)
		if node is MeshInstance3D:
			var mi: MeshInstance3D = node as MeshInstance3D
			if mi.mesh == null:
				continue
			var lower_name: String = mi.name.to_lower()
			if lower_name.contains("ground") or lower_name.contains("backdrop") or lower_name.contains("shadow_plane"):
				mi.visible = false
				continue
			result.append(mi)
	return result


func _get_rel_transform(node: Node3D, relative_to: Node3D) -> Transform3D:
	var xform: Transform3D = Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != relative_to:
		if cur is Node3D:
			xform = (cur as Node3D).transform * xform
		cur = cur.get_parent()
	return xform


func _compute_relative_aabb(relative_to: Node3D, meshes: Array[MeshInstance3D]) -> AABB:
	var combined: AABB = AABB()
	var has_any: bool = false
	for mi: MeshInstance3D in meshes:
		var b: AABB = _get_rel_transform(mi, relative_to) * mi.mesh.get_aabb()
		combined = b if not has_any else combined.merge(b)
		has_any = true
	return combined


func _get_mesh_signature(mi: MeshInstance3D) -> String:
	var sig: String = mi.name.to_lower()
	if mi.get_parent() != null:
		sig += " " + mi.get_parent().name.to_lower()
	if mi.mesh != null:
		for s: int in range(mi.mesh.get_surface_count()):
			var mat: Material = mi.get_active_material(s)
			if mat != null and not mat.resource_name.is_empty():
				sig += " " + mat.resource_name.to_lower()
	return sig


func _is_model_facing_backward(relative_to: Node3D, meshes: Array[MeshInstance3D]) -> bool:
	var hl_z: float = 0.0
	var hl_n: int = 0
	var tl_z: float = 0.0
	var tl_n: int = 0
	for mi: MeshInstance3D in meshes:
		var sig: String = _get_mesh_signature(mi)
		var b: AABB = _get_rel_transform(mi, relative_to) * mi.mesh.get_aabb()
		if (
			sig.contains("headlight")
			or sig.contains("frontlight")
			or sig.contains("3dwheel front")
			or sig.contains("front l")
			or sig.contains("front r")
			or sig.contains("brake_fl")
			or sig.contains("brake_fr")
			or sig.contains("light_glass")
			or sig.contains("glassclear")
		):
			hl_z += b.get_center().z
			hl_n += 1
		elif (
			sig.contains("taillight")
			or sig.contains("rearlight")
			or sig.contains("brakelight")
			or sig.contains("3dwheel rear")
			or sig.contains("rear l")
			or sig.contains("rear r")
			or sig.contains("brake_rl")
			or sig.contains("brake_rr")
			or sig.contains("rearkit")
			or sig.contains("red_glass")
			or sig.contains("glassred")
		):
			tl_z += b.get_center().z
			tl_n += 1
	if hl_n > 0 and tl_n > 0:
		return (hl_z / float(hl_n)) < (tl_z / float(tl_n))
	return false


func _bind_wheel_slots(all_meshes: Array[MeshInstance3D]) -> void:
	_wheel_slots.clear()
	var wheel_tokens: Array[String] = ["wheel", "tire", "tyre", "rim", "brake", "brembo", "caliper", "calliper", "rotor", "disc", "disk", "hub"]
	var wheel_exclude: Array[String] = ["steering", "interior", "cockpit", "dash", "seat", "flywheel", "engine", "grille"]
	var quad_meshes: Dictionary = {"FL": [], "FR": [], "RL": [], "RR": []}
	for mi: MeshInstance3D in all_meshes:
		var sig: String = _get_mesh_signature(mi)
		var is_excluded: bool = false
		for ex: String in wheel_exclude:
			if sig.contains(ex):
				is_excluded = true
				break
		if is_excluded:
			continue
		var is_w: bool = false
		for tok: String in wheel_tokens:
			if sig.contains(tok):
				is_w = true
				break
		if not is_w:
			continue
		var rel_aabb: AABB = _get_rel_transform(mi, _visual_root) * mi.mesh.get_aabb()
		var c: Vector3 = rel_aabb.get_center()
		if absf(c.x) < 0.35:
			continue
		var key: String = ("F" if c.z >= 0.0 else "R") + ("L" if c.x >= 0.0 else "R")
		(quad_meshes[key] as Array).append(mi)

	for quad_key: String in ["FL", "FR", "RL", "RR"]:
		var list: Array = quad_meshes[quad_key] as Array
		if list.is_empty():
			continue
		var typed_list: Array[MeshInstance3D] = []
		for item: Variant in list:
			typed_list.append(item as MeshInstance3D)
		var tire_aabb: AABB = _compute_relative_aabb(_visual_root, typed_list)
		var hub_center: Vector3 = tire_aabb.get_center()

		var slot: Node3D = Node3D.new()
		slot.name = "WheelSlot_" + quad_key
		slot.position = hub_center
		_visual_root.add_child(slot)
		_wheel_slots.append({"node": slot, "steers": quad_key.begins_with("F"), "roll": 0.0})

		for src: MeshInstance3D in typed_list:
			var sig: String = _get_mesh_signature(src)
			var is_caliper: bool = (sig.contains("brake") or sig.contains("brembo") or sig.contains("caliper") or sig.contains("calliper")) and not (sig.contains("disc") or sig.contains("disk") or sig.contains("rotor") or sig.contains("hub"))
			var rel_xform: Transform3D = _get_rel_transform(src, _visual_root)
			var clone_m: MeshInstance3D = MeshInstance3D.new()
			clone_m.mesh = src.mesh
			for s: int in range(src.mesh.get_surface_count()):
				clone_m.set_surface_override_material(s, src.get_active_material(s))
			if is_caliper:
				clone_m.transform = rel_xform
				_visual_root.add_child(clone_m)
			else:
				clone_m.transform = Transform3D(rel_xform.basis, rel_xform.origin - hub_center)
				slot.add_child(clone_m)
			src.visible = false


func _apply_materials(all_meshes: Array[MeshInstance3D]) -> void:
	var excluded: Array[String] = [
		"black", "carbon", "glass", "window", "mirror", "grid", "logo",
		"trim", "rubber", "chrome", "plastic", "interior", "leather", "alcantara", "dial", "cockpit"
	]
	for mi: MeshInstance3D in all_meshes:
		if not mi.visible or mi.mesh == null:
			continue
		var node_sig: String = _get_mesh_signature(mi)
		var rel_box: AABB = _get_rel_transform(mi, _visual_root) * mi.mesh.get_aabb()
		var is_front: bool = rel_box.get_center().z >= 0.0
		for s: int in range(mi.mesh.get_surface_count()):
			var orig: Material = mi.get_active_material(s)
			var mat_name: String = orig.resource_name.to_lower() if orig != null else ""
			var is_generic_light: bool = (mat_name == "lights" or mat_name.contains("lighta") or mat_name.contains("mat_lights"))
			if (
				mat_name == "headlight"
				or mat_name == "ll shell"
				or mat_name == "hl inside"
				or (mat_name.contains("headlight") and not mat_name.contains("glass"))
				or mat_name == "light_glass"
				or (mat_name == "glassclear" and is_front)
				or (is_generic_light and is_front)
			) and _headlight_mat != null:
				mi.set_surface_override_material(s, _headlight_mat)
			elif (
				mat_name.contains("rearlight")
				or node_sig.contains("rearlight")
				or node_sig.contains("redglass")
				or mat_name == "red_glass"
				or mat_name == "glassred"
				or (is_generic_light and not is_front)
			) and _taillight_mat != null:
				mi.set_surface_override_material(s, _taillight_mat)
			elif (
				mat_name == "paint"
				or (mat_name.contains("carpaint") and not mat_name.contains("nero"))
				or mat_name.contains("paint_material")
				or mat_name.contains("body_paint")
				or mat_name.contains("car_paint")
			):
				if _preserve_livery and orig is StandardMaterial3D and (orig as StandardMaterial3D).albedo_texture != null:
					var liv: StandardMaterial3D = (orig as StandardMaterial3D).duplicate() as StandardMaterial3D
					liv.clearcoat_enabled = true
					liv.clearcoat = 1.0
					liv.clearcoat_roughness = 0.05
					mi.set_surface_override_material(s, liv)
				elif _paint_mat != null:
					mi.set_surface_override_material(s, _paint_mat)
			elif node_sig.contains("body") and _paint_mat != null:
				var is_trim: bool = false
				for tok: String in excluded:
					if mat_name.contains(tok):
						is_trim = true
						break
				if not is_trim and not mat_name.is_empty():
					mi.set_surface_override_material(s, _paint_mat)
