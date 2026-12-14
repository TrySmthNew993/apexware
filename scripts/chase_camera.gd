extends Camera3D
class_name ChaseCamera

## Low-angle Shutoku street-racing chase camera with velocity-scaled FOV (65 -> 82),
## longitudinal spring lag under turbo acceleration/braking, drift swing,
## and speed-proportional vertical asphalt micro-shake + 20m bridge seam thumps.

@export var target_car_path: NodePath = NodePath("..")
@export_group("Framing")
@export var base_distance: float = 4.35
@export var base_height: float = 1.16
@export var look_ahead_distance: float = 4.6
@export var look_target_height: float = 0.80

@export_group("Spring Lag & FOV")
@export var position_stiffness: float = 14.0
@export var heading_stiffness: float = 7.5
@export var min_fov: float = 65.0
@export var max_fov: float = 82.0
@export var max_fov_speed_kmh: float = 240.0
@export var max_accel_pullback_m: float = 0.42
@export var max_brake_dive_m: float = 0.28

@export_group("Road Seam & Speed Micro-Shake")
@export var micro_shake_amplitude: float = 0.018
@export var seam_interval_meters: float = 20.0
@export var seam_kick_amplitude: float = 0.028

@export_group("Movable Orbit & Zoom")
@export var orbit_sensitivity: float = 0.0055
@export var zoom_step: float = 0.45
@export var min_zoom_offset: float = -1.8
@export var max_zoom_offset: float = 5.5
@export var min_orbit_pitch_deg: float = -10.0
@export var max_orbit_pitch_deg: float = 52.0
@export var orbit_recenter_delay: float = 2.2
@export var orbit_recenter_rate: float = 1.8

const CarControllerScript = preload("res://scripts/car_controller.gd")
const GameSettings = preload("res://scripts/game_settings.gd")

signal camera_mode_changed(mode_index: int, mode_name: String)

@export_enum("Chase Close", "Chase Far", "Hood", "Bumper", "First Person")
var camera_mode: int = GameSettings.CameraMode.CHASE_CLOSE

var _car: CarControllerScript = null
var _smoothed_dir: Vector3 = Vector3(0.0, 0.0, 1.0)
var _surge_offset: float = 0.0
var _shake_phase: float = 0.0
var _distance_traveled: float = 0.0
var _last_seam_index: int = 0
var _seam_impulse: float = 0.0

var _is_dragging: bool = false
var _target_orbit_yaw: float = 0.0
var _target_orbit_pitch: float = 0.0
var _target_zoom_offset: float = 0.0
var _orbit_yaw: float = 0.0
var _orbit_pitch: float = 0.0
var _zoom_offset: float = 0.0
var _orbit_idle_timer: float = 0.0
var _looking_back: bool = false
var _hidden_glass: Array[MeshInstance3D] = []


func _ready() -> void:
	if Engine.is_editor_hint():
		return

	_ensure_camera_input()
	if GameSettings.has_user_selection:
		camera_mode = clampi(GameSettings.camera_mode, 0, 4)

	_car = get_node_or_null(target_car_path) as CarControllerScript
	if _car == null and get_parent() is CarControllerScript:
		_car = get_parent() as CarControllerScript

	top_level = true
	fov = min_fov
	if near > 0.04:
		near = 0.04

	if _car != null:
		if _car.has_signal("car_changed"):
			_car.car_changed.connect(_on_car_changed)
		var init_fwd: Vector3 = _car.global_transform.basis.z
		init_fwd.y = 0.0
		if init_fwd.length_squared() > 0.001:
			_smoothed_dir = init_fwd.normalized()
		_snap_to_current_mode()


func _on_car_changed(_car_index: int) -> void:
	_set_first_person_windows(false)
	_snap_to_current_mode()


func _unhandled_input(event: InputEvent) -> void:
	if Engine.is_editor_hint():
		return

	if event.is_action_pressed("cycle_camera"):
		cycle_camera_mode()
		return

	var is_chase_mode: bool = camera_mode == GameSettings.CameraMode.CHASE_CLOSE or camera_mode == GameSettings.CameraMode.CHASE_FAR

	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if not is_chase_mode:
			_is_dragging = false
			return
		if mb.button_index == MOUSE_BUTTON_RIGHT or mb.button_index == MOUSE_BUTTON_LEFT:
			_is_dragging = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_MIDDLE and mb.pressed:
			reset_orbit()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_target_zoom_offset = clampf(_target_zoom_offset - zoom_step, min_zoom_offset, max_zoom_offset)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_target_zoom_offset = clampf(_target_zoom_offset + zoom_step, min_zoom_offset, max_zoom_offset)
	elif event is InputEventMouseMotion and _is_dragging and is_chase_mode:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		_target_orbit_yaw = wrapf(_target_orbit_yaw - mm.relative.x * orbit_sensitivity, -PI, PI)
		_target_orbit_pitch = clampf(
			_target_orbit_pitch + mm.relative.y * orbit_sensitivity,
			deg_to_rad(min_orbit_pitch_deg),
			deg_to_rad(max_orbit_pitch_deg)
		)
	elif event is InputEventKey:
		var key_ev: InputEventKey = event as InputEventKey
		if key_ev.pressed and not key_ev.echo and key_ev.physical_keycode == KEY_V:
			reset_orbit()
		elif key_ev.physical_keycode == KEY_B:
			_looking_back = key_ev.pressed


func cycle_camera_mode() -> void:
	set_camera_mode((camera_mode + 1) % 5)


func set_camera_mode(mode: int) -> void:
	var prev_mode: int = camera_mode
	camera_mode = clampi(mode, 0, 4)
	GameSettings.camera_mode = camera_mode
	_is_dragging = false
	if camera_mode != GameSettings.CameraMode.CHASE_CLOSE and camera_mode != GameSettings.CameraMode.CHASE_FAR:
		reset_orbit()
	# Snap when crossing between exterior chase and car-mounted hood/bumper views to avoid clipping through the body.
	if (prev_mode >= 2) != (camera_mode >= 2) or camera_mode >= 2:
		_snap_to_current_mode()
	camera_mode_changed.emit(camera_mode, GameSettings.get_camera_mode_name(camera_mode))


func _ensure_camera_input() -> void:
	if not InputMap.has_action("cycle_camera"):
		InputMap.add_action("cycle_camera")
	var ev: InputEventKey = InputEventKey.new()
	ev.physical_keycode = KEY_C
	if not InputMap.action_has_event("cycle_camera", ev):
		InputMap.action_add_event("cycle_camera", ev)


func _get_mount_offsets() -> Dictionary:
	if _car != null and _car.imported_car_aabb.size.z > 1.0:
		var aabb: AABB = _car.imported_car_aabb
		var top_y: float = clampf(aabb.end.y, 1.0, 1.5)
		return {
			"hood": Vector3(0.0, top_y * 0.88, aabb.end.z * 0.20),
			"bumper": Vector3(0.0, clampf(top_y * 0.44, 0.44, 0.62), aabb.end.z + 0.08),
			"fp": Vector3(0.33, top_y * 0.80, -0.04),
		}
	return {
		"hood": Vector3(0.0, 1.04, 0.35),
		"bumper": Vector3(0.0, 0.52, 2.30),
		"fp": Vector3(0.33, 0.95, -0.04),
	}


func _snap_to_current_mode() -> void:
	if _car == null:
		return
	var offs: Dictionary = _get_mount_offsets()
	if camera_mode == GameSettings.CameraMode.HOOD:
		var h_off: Vector3 = offs["hood"] as Vector3
		global_position = _car.to_global(h_off)
		look_at(_car.to_global(Vector3(0.0, h_off.y - 0.14, 24.0)), _car.global_transform.basis.y)
	elif camera_mode == GameSettings.CameraMode.BUMPER:
		var b_off: Vector3 = offs["bumper"] as Vector3
		global_position = _car.to_global(b_off)
		look_at(_car.to_global(Vector3(0.0, b_off.y + 0.02, 24.0)), _car.global_transform.basis.y)
	elif camera_mode == GameSettings.CameraMode.FIRST_PERSON:
		var fp_off: Vector3 = offs["fp"] as Vector3
		global_position = _car.to_global(fp_off)
		look_at(_car.to_global(Vector3(fp_off.x, fp_off.y - 0.05, 24.0)), _car.global_transform.basis.y)
	else:
		var dist: float = 6.20 if camera_mode == GameSettings.CameraMode.CHASE_FAR else base_distance
		var h: float = 1.62 if camera_mode == GameSettings.CameraMode.CHASE_FAR else base_height
		var look_d: float = 6.0 if camera_mode == GameSettings.CameraMode.CHASE_FAR else look_ahead_distance
		var look_h: float = 0.88 if camera_mode == GameSettings.CameraMode.CHASE_FAR else look_target_height
		global_position = _car.global_position - _smoothed_dir * dist + Vector3.UP * h
		look_at(_car.global_position + _smoothed_dir * look_d + Vector3.UP * look_h, Vector3.UP)


func _set_first_person_windows(active: bool) -> void:
	if active:
		if not _hidden_glass.is_empty() or _car == null:
			return
		var visual: Node = _car.get_node_or_null("VisualMesh")
		if visual == null:
			return
		var stack: Array[Node] = [visual]
		while not stack.is_empty():
			var node: Node = stack.pop_back()
			for child: Node in node.get_children():
				stack.append(child)
			if node is MeshInstance3D:
				var mi: MeshInstance3D = node as MeshInstance3D
				if mi.mesh == null:
					continue
				var hide_mesh: bool = false
				for s: int in range(mi.mesh.get_surface_count()):
					var mat: Material = mi.get_active_material(s)
					if mat != null:
						var mat_name: String = mat.resource_name.to_lower()
						if mat_name.contains("window") or mat_name.contains("glassback") or mat_name.contains("mat_glass") or mat_name.contains("glass_00"):
							hide_mesh = true
				if hide_mesh:
					mi.visible = false
					_hidden_glass.append(mi)
	else:
		for mi: MeshInstance3D in _hidden_glass:
			if is_instance_valid(mi):
				mi.visible = true
		_hidden_glass.clear()


func reset_orbit() -> void:
	_target_orbit_yaw = 0.0
	_target_orbit_pitch = 0.0
	_target_zoom_offset = 0.0


func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint() or _car == null or delta <= 0.0:
		return

	_set_first_person_windows(camera_mode == GameSettings.CameraMode.FIRST_PERSON)

	var car_pos: Vector3 = _car.global_position
	var car_fwd: Vector3 = _car.global_transform.basis.z
	car_fwd.y = 0.0
	if car_fwd.length_squared() > 0.001:
		car_fwd = car_fwd.normalized()
	else:
		car_fwd = _smoothed_dir

	var speed_ms: float = _car.linear_velocity.length()
	var speed_kmh: float = speed_ms * 3.6
	var speed_norm: float = clampf(speed_kmh / max_fov_speed_kmh, 0.0, 1.0)

	# Blend chassis heading toward travel vector so drift slides keep the car framed cleanly.
	var horiz_vel: Vector3 = Vector3(_car.linear_velocity.x, 0.0, _car.linear_velocity.z)
	var desired_dir: Vector3 = car_fwd
	if speed_ms > 5.5 and horiz_vel.dot(car_fwd) > 0.0:
		desired_dir = car_fwd.lerp(horiz_vel.normalized(), 0.42).normalized()

	var dir_alpha: float = 1.0 - exp(-heading_stiffness * delta)
	var cur_dir: Vector3 = _smoothed_dir.normalized() if _smoothed_dir.length_squared() > 0.0001 else desired_dir
	var tgt_dir: Vector3 = desired_dir.normalized() if desired_dir.length_squared() > 0.0001 else cur_dir
	var dot_val: float = cur_dir.dot(tgt_dir)
	if absf(dot_val) >= 0.999:
		var blended: Vector3 = cur_dir.lerp(tgt_dir, dir_alpha)
		_smoothed_dir = blended.normalized() if blended.length_squared() > 0.0001 else tgt_dir
	else:
		_smoothed_dir = cur_dir.slerp(tgt_dir, dir_alpha).normalized()

	# Longitudinal camera spring lag under hard turbo pull or braking.
	var target_surge: float = 0.0
	if _car.longitudinal_g > 0.0:
		target_surge = clampf(_car.longitudinal_g * 0.48, 0.0, max_accel_pullback_m)
	else:
		target_surge = clampf(_car.longitudinal_g * 0.28, -max_brake_dive_m, 0.0)
	_surge_offset = lerpf(_surge_offset, target_surge, 1.0 - exp(-7.5 * delta))

	# High-frequency vertical asphalt micro-shake + 20m Shutoku bridge expansion-joint thump.
	_distance_traveled += speed_ms * delta
	var seam_idx: int = int(floorf(_distance_traveled / seam_interval_meters))
	if seam_idx > _last_seam_index:
		_last_seam_index = seam_idx
		_seam_impulse = seam_kick_amplitude * clampf(speed_norm + 0.25, 0.25, 1.0)
	_seam_impulse = lerpf(_seam_impulse, 0.0, 1.0 - exp(-22.0 * delta))

	_shake_phase += delta * (26.0 + speed_norm * 48.0)
	var vertical_micro: float = (
		sin(_shake_phase) * 0.65 + sin(_shake_phase * 2.37) * 0.35
	) * micro_shake_amplitude * pow(speed_norm, 1.35)
	var lateral_micro: float = cos(_shake_phase * 0.73) * micro_shake_amplitude * 0.32 * pow(speed_norm, 1.5)

	if camera_mode == GameSettings.CameraMode.HOOD:
		var h_off: Vector3 = _get_mount_offsets()["hood"] as Vector3
		var hood_pos: Vector3 = _car.to_global(Vector3(lateral_micro * 0.35, h_off.y + vertical_micro * 0.35 - _seam_impulse * 0.25, h_off.z))
		var hood_look: Vector3 = _car.to_global(Vector3(0.0, h_off.y - 0.14 + vertical_micro * 0.15, 24.0))
		global_position = hood_pos
		look_at(hood_look, _car.global_transform.basis.y)
		var hood_fov: float = lerpf(70.0, 86.0, pow(speed_norm, 0.88))
		fov = lerpf(fov, hood_fov, 1.0 - exp(-6.0 * delta))
		return
	elif camera_mode == GameSettings.CameraMode.BUMPER:
		var b_off: Vector3 = _get_mount_offsets()["bumper"] as Vector3
		var bumper_pos: Vector3 = _car.to_global(Vector3(lateral_micro * 0.25, b_off.y + vertical_micro * 0.30 - _seam_impulse * 0.30, b_off.z))
		var bumper_look: Vector3 = _car.to_global(Vector3(0.0, b_off.y + 0.02 + vertical_micro * 0.15, 24.0))
		global_position = bumper_pos
		look_at(bumper_look, _car.global_transform.basis.y)
		var bumper_fov: float = lerpf(72.0, 88.0, pow(speed_norm, 0.88))
		fov = lerpf(fov, bumper_fov, 1.0 - exp(-6.0 * delta))
		return
	elif camera_mode == GameSettings.CameraMode.FIRST_PERSON:
		var fp_off: Vector3 = _get_mount_offsets()["fp"] as Vector3
		var steer_look: float = clampf(_car.steering, -0.6, 0.6) * 4.5
		var fp_pos: Vector3 = _car.to_global(Vector3(
			fp_off.x + lateral_micro * 0.20,
			fp_off.y + vertical_micro * 0.55 - _seam_impulse * 0.55,
			fp_off.z
		))
		var fp_look: Vector3 = _car.to_global(Vector3(
			fp_off.x + steer_look,
			fp_off.y - 0.05 + vertical_micro * 0.2,
			24.0
		))
		global_position = fp_pos
		look_at(fp_look, _car.global_transform.basis.y)
		var fp_fov: float = lerpf(90.0, 100.0, pow(speed_norm, 0.88))
		fov = lerpf(fov, fp_fov, 1.0 - exp(-6.0 * delta))
		return

	var active_base_dist: float = 6.20 if camera_mode == GameSettings.CameraMode.CHASE_FAR else base_distance
	var active_base_height: float = 1.62 if camera_mode == GameSettings.CameraMode.CHASE_FAR else base_height
	var active_look_ahead: float = 6.0 if camera_mode == GameSettings.CameraMode.CHASE_FAR else look_ahead_distance
	var active_look_height: float = 0.88 if camera_mode == GameSettings.CameraMode.CHASE_FAR else look_target_height
	var active_min_fov: float = 67.0 if camera_mode == GameSettings.CameraMode.CHASE_FAR else min_fov
	var active_max_fov: float = 85.0 if camera_mode == GameSettings.CameraMode.CHASE_FAR else max_fov

	var orbit_alpha: float = 1.0 - exp(-14.0 * delta)
	if not _is_dragging and (absf(_target_orbit_yaw) > 0.002 or absf(_target_orbit_pitch) > 0.002):
		_orbit_idle_timer += delta
		if _orbit_idle_timer >= orbit_recenter_delay:
			_target_orbit_yaw = move_toward(_target_orbit_yaw, 0.0, orbit_recenter_rate * delta)
			_target_orbit_pitch = move_toward(_target_orbit_pitch, 0.0, orbit_recenter_rate * delta)
	else:
		_orbit_idle_timer = 0.0

	_orbit_yaw = lerp_angle(_orbit_yaw, _target_orbit_yaw, orbit_alpha)
	_orbit_pitch = lerpf(_orbit_pitch, _target_orbit_pitch, orbit_alpha)
	_zoom_offset = lerpf(_zoom_offset, _target_zoom_offset, orbit_alpha)

	var active_dir: Vector3 = -_smoothed_dir if _looking_back else _smoothed_dir
	var right_vec: Vector3 = active_dir.cross(Vector3.UP).normalized()
	var dynamic_dist: float = maxf(2.1, active_base_dist + _surge_offset + _zoom_offset)
	var dynamic_height: float = active_base_height - speed_norm * 0.08 + vertical_micro - _seam_impulse

	var desired_cam_pos: Vector3
	var look_target: Vector3
	if absf(_orbit_yaw) < 0.002 and absf(_orbit_pitch) < 0.002:
		desired_cam_pos = (
			car_pos
			- active_dir * dynamic_dist
			+ Vector3.UP * dynamic_height
			+ right_vec * lateral_micro
		)
		look_target = (
			car_pos
			+ active_dir * active_look_ahead
			+ Vector3.UP * (active_look_height + vertical_micro * 0.25)
		)
	else:
		var base_orbit_dir: Vector3 = -_smoothed_dir
		var yaw_basis: Basis = Basis(Vector3.UP, _orbit_yaw)
		var orbit_horiz: Vector3 = (yaw_basis * base_orbit_dir).normalized()
		var orbit_right: Vector3 = orbit_horiz.cross(Vector3.UP).normalized()
		var pitch_basis: Basis = Basis(orbit_right, -_orbit_pitch)
		var orbit_offset_dir: Vector3 = (pitch_basis * orbit_horiz).normalized()

		var pivot: Vector3 = car_pos + Vector3.UP * 0.65
		desired_cam_pos = pivot + orbit_offset_dir * dynamic_dist + Vector3.UP * (dynamic_height * 0.42 + vertical_micro)
		desired_cam_pos.y = maxf(desired_cam_pos.y, car_pos.y + 0.25)
		look_target = pivot + Vector3.UP * (0.12 + vertical_micro * 0.25)

	var pos_alpha: float = 1.0 - exp(-position_stiffness * delta)
	global_position = global_position.lerp(desired_cam_pos, pos_alpha)
	var banked_up: Vector3 = Vector3.UP.lerp(_car.global_transform.basis.y, 0.28).normalized()
	look_at(look_target, banked_up)

	# Dynamic FOV scaling 65 -> 82 deg (or 67 -> 85 in Chase Far) + NOS surge.
	var nos_fov: float = 7.5 if _car.is_nos_active else 0.0
	var target_fov: float = lerpf(active_min_fov, active_max_fov, pow(speed_norm, 0.88)) + nos_fov
	fov = lerpf(fov, target_fov, 1.0 - exp(-6.0 * delta))
