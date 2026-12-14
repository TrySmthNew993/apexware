extends Node3D
class_name CarVFX

## Speed-reactive visual polish controller for PlayerCar:
## 1) Full-screen radial speed-blur / vignette CanvasLayer (>160 km/h + boost pulse)
## 2) Rear-tire GPUParticles3D drift smoke + exhaust backfire flame burst & OmniLight3D flash
## 3) Dynamic thermal brake disc glow under high-speed braking

const CarControllerScript = preload("res://scripts/car_controller.gd")
const GameSettings = preload("res://scripts/game_settings.gd")

@export var target_car_path: NodePath = NodePath("..")

@export_group("Speed Blur Overlay")
@export var speed_blur_start_kmh: float = 160.0
@export var speed_blur_full_kmh: float = 265.0
@export var max_blur_radius: float = 0.015
@export var vignette_strength: float = 0.34

@export_group("Drift Smoke & Exhaust")
@export var smoke_min_speed_kmh: float = 14.0
@export var smoke_min_slip_deg: float = 13.0
@export var backfire_min_rpm: float = 4600.0

@export_group("Brake Rotor Glow")
@export var rotor_max_emission_energy: float = 6.5

var _car: CarControllerScript = null
var _wheel_rl: VehicleWheel3D = null
var _wheel_rr: VehicleWheel3D = null

var _overlay_layer: CanvasLayer = null
var _overlay_rect: ColorRect = null
var _overlay_mat: ShaderMaterial = null
var _smoothed_speed_fx: float = 0.0
var _smoothed_boost_fx: float = 0.0
var _boost_surge: float = 0.0
var _prev_boost_norm: float = 0.0
var _pulse_time: float = 0.0

var _smoke_rl: GPUParticles3D = null
var _smoke_rr: GPUParticles3D = null
var _exhaust_root: Node3D = null
var _exhaust_particles: GPUParticles3D = null
var _exhaust_light: OmniLight3D = null
var _backfire_timer: float = 0.0
var _backfire_duration: float = 0.14
var _backfire_peak_energy: float = 7.5

var _front_disc_temp: float = 0.0
var _rear_disc_temp: float = 0.0
var _impact_sparks: GPUParticles3D = null
var _spark_cooldown: float = 0.0
var _cone_l: MeshInstance3D = null
var _cone_r: MeshInstance3D = null
var _cone_mat: ShaderMaterial = null
var _refl_probe: ReflectionProbe = null


func _ready() -> void:
	if Engine.is_editor_hint():
		return

	_car = get_node_or_null(target_car_path) as CarControllerScript
	if _car == null and get_parent() is CarControllerScript:
		_car = get_parent() as CarControllerScript

	var soft_disc_tex: GradientTexture2D = _create_soft_radial_texture()
	_build_speed_overlay()
	_build_tire_smoke_emitters(soft_disc_tex)
	_build_exhaust_backfire(soft_disc_tex)
	_build_impact_sparks(soft_disc_tex)
	_build_headlight_cones()
	_build_reflection_probe()

	if _car != null:
		if _car.has_signal("upshift_triggered"):
			_car.upshift_triggered.connect(_on_upshift_triggered)
		if _car.has_signal("car_changed"):
			_car.car_changed.connect(_on_car_changed)
		if _car.has_signal("body_entered"):
			_car.contact_monitor = true
			_car.max_contacts_reported = maxi(_car.max_contacts_reported, 4)
			_car.body_entered.connect(_on_car_body_entered)
		call_deferred("_sync_car_anchors")


func _on_car_changed(_car_index: int) -> void:
	call_deferred("_sync_car_anchors")


func _sync_car_anchors() -> void:
	if _car == null:
		return
	_wheel_rl = _car.get_node_or_null("WheelRL") as VehicleWheel3D
	_wheel_rr = _car.get_node_or_null("WheelRR") as VehicleWheel3D

	if _exhaust_root != null:
		var rear_z: float = -2.26
		if _car.imported_car_aabb.size.z > 1.0:
			rear_z = _car.imported_car_aabb.position.z - 0.04
		_exhaust_root.position = Vector3(0.0, 0.27, rear_z)


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or _car == null or delta <= 0.0:
		return

	_update_speed_overlay(delta)
	_update_tire_smoke()
	_update_exhaust_backfire(delta)
	_update_brake_disc_glow(delta)
	_update_headlight_cones()


func _build_speed_overlay() -> void:
	var speed_shader: Shader = load("res://shaders/speed_effects.gdshader") as Shader
	if speed_shader == null:
		return

	_overlay_layer = CanvasLayer.new()
	_overlay_layer.name = "SpeedEffectsLayer"
	_overlay_layer.layer = 5
	add_child(_overlay_layer)

	_overlay_mat = ShaderMaterial.new()
	_overlay_mat.shader = speed_shader
	_overlay_mat.set_shader_parameter("speed_intensity", 0.0)
	_overlay_mat.set_shader_parameter("boost_pulse", 0.0)
	_overlay_mat.set_shader_parameter("max_blur_radius", max_blur_radius)
	_overlay_mat.set_shader_parameter("vignette_strength", vignette_strength)

	_overlay_rect = ColorRect.new()
	_overlay_rect.name = "SpeedBlurOverlay"
	_overlay_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_rect.color = Color(1.0, 1.0, 1.0, 1.0)
	_overlay_rect.material = _overlay_mat
	_overlay_rect.visible = false
	_overlay_layer.add_child(_overlay_rect)


func _build_tire_smoke_emitters(soft_disc_tex: GradientTexture2D) -> void:
	var smoke_mat: StandardMaterial3D = StandardMaterial3D.new()
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	smoke_mat.billboard_keep_scale = true
	smoke_mat.vertex_color_use_as_albedo = true
	smoke_mat.albedo_texture = soft_disc_tex
	smoke_mat.roughness = 0.96
	smoke_mat.metallic = 0.0

	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(0.58, 0.58)
	quad.material = smoke_mat

	var scale_curve: Curve = Curve.new()
	scale_curve.add_point(Vector2(0.0, 0.45))
	scale_curve.add_point(Vector2(0.35, 1.15))
	scale_curve.add_point(Vector2(1.0, 2.25))
	var scale_tex: CurveTexture = CurveTexture.new()
	scale_tex.curve = scale_curve

	var color_grad: Gradient = Gradient.new()
	color_grad.set_color(0, Color(0.84, 0.86, 0.90, 0.0))
	color_grad.add_point(0.14, Color(0.86, 0.88, 0.92, 0.42))
	color_grad.add_point(0.60, Color(0.80, 0.82, 0.86, 0.22))
	color_grad.set_color(color_grad.get_point_count() - 1, Color(0.75, 0.78, 0.82, 0.0))
	var color_ramp: GradientTexture1D = GradientTexture1D.new()
	color_ramp.gradient = color_grad

	var proc: ParticleProcessMaterial = ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = 0.14
	proc.direction = Vector3(0.0, 0.35, -1.0)
	proc.spread = 32.0
	proc.initial_velocity_min = 0.6
	proc.initial_velocity_max = 1.9
	proc.gravity = Vector3(0.0, 0.95, 0.0)
	proc.damping_min = 1.6
	proc.damping_max = 2.6
	proc.scale_min = 0.6
	proc.scale_max = 1.15
	proc.scale_curve = scale_tex
	proc.color_ramp = color_ramp

	_smoke_rl = GPUParticles3D.new()
	_smoke_rl.name = "TireSmokeRL"
	_smoke_rl.amount = 48
	_smoke_rl.lifetime = 1.15
	_smoke_rl.local_coords = false
	_smoke_rl.emitting = false
	_smoke_rl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_smoke_rl.process_material = proc
	_smoke_rl.draw_pass_1 = quad
	add_child(_smoke_rl)

	_smoke_rr = GPUParticles3D.new()
	_smoke_rr.name = "TireSmokeRR"
	_smoke_rr.amount = 48
	_smoke_rr.lifetime = 1.15
	_smoke_rr.local_coords = false
	_smoke_rr.emitting = false
	_smoke_rr.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_smoke_rr.process_material = proc
	_smoke_rr.draw_pass_1 = quad
	add_child(_smoke_rr)


func _build_exhaust_backfire(soft_disc_tex: GradientTexture2D) -> void:
	_exhaust_root = Node3D.new()
	_exhaust_root.name = "ExhaustVFXRoot"
	_exhaust_root.position = Vector3(0.0, 0.27, -2.26)
	add_child(_exhaust_root)

	_exhaust_light = OmniLight3D.new()
	_exhaust_light.name = "ExhaustBackfireLight"
	_exhaust_light.light_color = Color(1.0, 0.48, 0.14, 1.0)
	_exhaust_light.light_energy = 0.0
	_exhaust_light.omni_range = 7.5
	_exhaust_light.omni_attenuation = 1.4
	_exhaust_light.light_volumetric_fog_energy = 1.8
	_exhaust_light.shadow_enabled = false
	_exhaust_light.distance_fade_enabled = true
	_exhaust_light.distance_fade_begin = 80.0
	_exhaust_light.distance_fade_length = 25.0
	_exhaust_light.visible = false
	_exhaust_root.add_child(_exhaust_light)

	var flame_mat: StandardMaterial3D = StandardMaterial3D.new()
	flame_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flame_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	flame_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flame_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	flame_mat.billboard_keep_scale = true
	flame_mat.vertex_color_use_as_albedo = true
	flame_mat.albedo_texture = soft_disc_tex

	var flame_quad: QuadMesh = QuadMesh.new()
	flame_quad.size = Vector2(0.32, 0.32)
	flame_quad.material = flame_mat

	var flame_grad: Gradient = Gradient.new()
	flame_grad.set_color(0, Color(0.85, 0.92, 1.0, 0.95))
	flame_grad.add_point(0.28, Color(1.0, 0.56, 0.12, 0.90))
	flame_grad.add_point(0.68, Color(1.0, 0.18, 0.03, 0.55))
	flame_grad.set_color(flame_grad.get_point_count() - 1, Color(0.8, 0.05, 0.01, 0.0))
	var flame_ramp: GradientTexture1D = GradientTexture1D.new()
	flame_ramp.gradient = flame_grad

	var flame_proc: ParticleProcessMaterial = ParticleProcessMaterial.new()
	flame_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	flame_proc.emission_box_extents = Vector3(0.08, 0.02, 0.02)
	flame_proc.direction = Vector3(0.0, 0.04, -1.0)
	flame_proc.spread = 13.0
	flame_proc.initial_velocity_min = 4.2
	flame_proc.initial_velocity_max = 7.8
	flame_proc.gravity = Vector3.ZERO
	flame_proc.scale_min = 0.40
	flame_proc.scale_max = 0.95
	flame_proc.color = Color(2.4, 1.5, 0.9, 1.0)
	flame_proc.color_ramp = flame_ramp

	_exhaust_particles = GPUParticles3D.new()
	_exhaust_particles.name = "ExhaustFlameParticles"
	_exhaust_particles.amount = 14
	_exhaust_particles.lifetime = 0.11
	_exhaust_particles.one_shot = true
	_exhaust_particles.explosiveness = 0.92
	_exhaust_particles.local_coords = true
	_exhaust_particles.emitting = false
	_exhaust_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_exhaust_particles.process_material = flame_proc
	_exhaust_particles.draw_pass_1 = flame_quad
	_exhaust_root.add_child(_exhaust_particles)


func _create_soft_radial_texture() -> GradientTexture2D:
	var grad: Gradient = Gradient.new()
	grad.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	grad.add_point(0.45, Color(1.0, 1.0, 1.0, 0.55))
	grad.set_color(grad.get_point_count() - 1, Color(1.0, 1.0, 1.0, 0.0))

	var tex: GradientTexture2D = GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 64
	tex.height = 64
	return tex


func _update_speed_overlay(delta: float) -> void:
	if _overlay_mat == null or _overlay_rect == null:
		return

	_pulse_time += delta
	_spark_cooldown = maxf(0.0, _spark_cooldown - delta)
	var speed_kmh: float = _car.current_speed_kmh
	var speed_norm: float = clampf(
		(speed_kmh - speed_blur_start_kmh) / maxf(speed_blur_full_kmh - speed_blur_start_kmh, 1.0),
		0.0,
		1.0
	)

	var max_b: float = maxf(_car.max_boost_bar, 0.25)
	var boost_norm: float = clampf(_car.current_boost_bar / max_b, 0.0, 1.0)
	var boost_delta: float = maxf(0.0, boost_norm - _prev_boost_norm)
	_prev_boost_norm = boost_norm

	# Surge spike when turbo spools up hard + gentle rhythmic pulse at peak boost.
	_boost_surge = maxf(_boost_surge - 2.6 * delta, boost_delta * 3.8)
	var active_boost: float = 0.0
	if boost_norm > 0.35 and _car.current_throttle > 0.35:
		var pulse_wave: float = 0.72 + 0.28 * sin(_pulse_time * 11.5)
		active_boost = clampf(((boost_norm - 0.35) / 0.65) * pulse_wave + _boost_surge * 0.45, 0.0, 1.0)
	else:
		active_boost = clampf(_boost_surge * 0.4, 0.0, 1.0)
	if _car.is_nos_active:
		active_boost = maxf(active_boost, 0.92 + 0.08 * sin(_pulse_time * 24.0))

	_smoothed_speed_fx = lerpf(_smoothed_speed_fx, speed_norm, 1.0 - exp(-5.0 * delta))
	_smoothed_boost_fx = lerpf(_smoothed_boost_fx, active_boost, 1.0 - exp(-9.0 * delta))

	var is_active: bool = _smoothed_speed_fx > 0.003 or _smoothed_boost_fx > 0.003
	_overlay_rect.visible = is_active
	if is_active:
		_overlay_mat.set_shader_parameter("speed_intensity", _smoothed_speed_fx)
		_overlay_mat.set_shader_parameter("boost_pulse", _smoothed_boost_fx)


func _update_tire_smoke() -> void:
	if _smoke_rl == null or _smoke_rr == null:
		return

	if _wheel_rl != null:
		_smoke_rl.position = _wheel_rl.position + Vector3(0.0, -_wheel_rl.wheel_radius + 0.10, -0.10)
	if _wheel_rr != null:
		_smoke_rr.position = _wheel_rr.position + Vector3(0.0, -_wheel_rr.wheel_radius + 0.10, -0.10)

	var speed_kmh: float = _car.current_speed_kmh
	var slip_deg: float = rad_to_deg(absf(_car.slip_angle_rad))
	var drifting: bool = speed_kmh > smoke_min_speed_kmh and (_car.is_handbraking or slip_deg > smoke_min_slip_deg)

	if drifting:
		var slip_factor: float = clampf((slip_deg - 6.0) / 30.0, 0.35, 1.0)
		if _car.is_handbraking:
			slip_factor = maxf(slip_factor, 0.85)
		_smoke_rl.emitting = true
		_smoke_rr.emitting = true
		_smoke_rl.amount_ratio = slip_factor
		_smoke_rr.amount_ratio = slip_factor
	else:
		_smoke_rl.emitting = false
		_smoke_rr.emitting = false


func _on_upshift_triggered(pre_shift_rpm: float, pre_shift_boost: float) -> void:
	var min_rpm: float = maxf(_car.redline_rpm * 0.62, 4200.0) if _car != null else backfire_min_rpm
	if pre_shift_rpm < min_rpm:
		return
	var rpm_ratio: float = clampf((pre_shift_rpm - min_rpm) / maxf(_car.redline_rpm - min_rpm, 1000.0), 0.25, 1.0)
	var boost_ratio: float = clampf(pre_shift_boost / maxf(_car.max_boost_bar, 0.25), 0.0, 1.0)
	_backfire_peak_energy = lerpf(4.8, 9.5, clampf(rpm_ratio * 0.65 + boost_ratio * 0.35, 0.0, 1.0))
	_backfire_duration = 0.14
	_backfire_timer = _backfire_duration

	if _exhaust_particles != null:
		_exhaust_particles.restart()
		_exhaust_particles.emitting = true


func _update_exhaust_backfire(delta: float) -> void:
	if _exhaust_light == null:
		return
	if _car != null and _car.is_nos_active:
		_exhaust_light.light_color = Color(0.24, 0.76, 1.0, 1.0)
		_exhaust_light.visible = true
		_exhaust_light.light_energy = 5.5 + 1.8 * sin(_pulse_time * 95.0)
		if _exhaust_particles != null and not _exhaust_particles.emitting:
			_exhaust_particles.restart()
			_exhaust_particles.emitting = true
		return
	_exhaust_light.light_color = Color(1.0, 0.48, 0.14, 1.0)
	if _backfire_timer <= 0.0:
		_exhaust_light.visible = false
		_exhaust_light.light_energy = 0.0
		return

	_backfire_timer = maxf(0.0, _backfire_timer - delta)
	var u: float = _backfire_timer / maxf(_backfire_duration, 0.001)
	var flicker: float = 0.72 + 0.28 * sin(_pulse_time * 145.0)
	_exhaust_light.visible = true
	_exhaust_light.light_energy = _backfire_peak_energy * u * u * flicker


func _update_brake_disc_glow(delta: float) -> void:
	var speed_norm: float = clampf(_car.current_speed_kmh / 220.0, 0.0, 1.0)
	var braking: float = _car.current_brake if _car.current_gear > 0 else 0.0
	var moving_factor: float = clampf(_car.current_speed_kmh / 18.0, 0.0, 1.0)

	var front_heat: float = braking * (0.35 + 1.35 * speed_norm) * moving_factor * 1.35
	var rear_brake_input: float = maxf(braking * 0.68, 1.0 if _car.is_handbraking else 0.0)
	var rear_heat: float = rear_brake_input * (0.30 + 1.15 * speed_norm) * moving_factor

	var cooling: float = 0.14 + 0.24 * speed_norm
	_front_disc_temp = clampf(_front_disc_temp + (front_heat - cooling) * delta, 0.0, 1.0)
	_rear_disc_temp = clampf(_rear_disc_temp + (rear_heat - cooling) * delta, 0.0, 1.0)

	_apply_rotor_thermal_color(_car.front_brake_disc_mat, _front_disc_temp)
	_apply_rotor_thermal_color(_car.rear_brake_disc_mat, _rear_disc_temp)


func _apply_rotor_thermal_color(mat: StandardMaterial3D, temp: float) -> void:
	if mat == null:
		return
	if temp <= 0.16:
		mat.emission_energy_multiplier = 0.0
		return

	var glow_t: float = clampf((temp - 0.16) / 0.84, 0.0, 1.0)
	var col_cherry: Color = Color(0.85, 0.08, 0.01, 1.0)
	var col_orange: Color = Color(1.0, 0.30, 0.02, 1.0)
	var col_hot: Color = Color(1.0, 0.56, 0.10, 1.0)
	var glow_col: Color = col_cherry.lerp(col_orange, clampf(glow_t * 1.4, 0.0, 1.0))
	if glow_t > 0.65:
		glow_col = glow_col.lerp(col_hot, (glow_t - 0.65) / 0.35)

	mat.emission = glow_col
	mat.emission_energy_multiplier = pow(glow_t, 1.35) * rotor_max_emission_energy


func _build_impact_sparks(soft_tex: Texture2D) -> void:
	if _car == null:
		return
	var p: GPUParticles3D = GPUParticles3D.new()
	p.name = "PlayerImpactSparks"
	p.one_shot = true
	p.explosiveness = 0.92
	p.amount = 28
	p.lifetime = 0.38
	p.emitting = false
	var pm: ParticleProcessMaterial = ParticleProcessMaterial.new()
	pm.direction = Vector3(0.0, 0.35, -1.0)
	pm.spread = 48.0
	pm.initial_velocity_min = 6.0
	pm.initial_velocity_max = 16.0
	pm.gravity = Vector3(0.0, -14.0, 0.0)
	pm.scale_min = 0.06
	pm.scale_max = 0.14
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(0.14, 0.14)
	var sm: StandardMaterial3D = StandardMaterial3D.new()
	sm.albedo_texture = soft_tex
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	sm.albedo_color = Color(1.0, 0.72, 0.25, 1.0)
	sm.emission_enabled = true
	sm.emission = Color(1.0, 0.65, 0.18, 1.0)
	sm.emission_energy_multiplier = 4.5
	p.process_material = pm
	p.draw_pass_1 = quad
	p.material_override = sm
	add_child(p)
	_impact_sparks = p


func _on_car_body_entered(body: Node) -> void:
	if _impact_sparks == null or _car == null or _spark_cooldown > 0.0:
		return
	if _car.current_speed_kmh < 22.0 or body == null:
		return
	_spark_cooldown = 0.18
	_impact_sparks.position = Vector3(0.0, 0.42, 0.0)
	_impact_sparks.restart()
	_impact_sparks.emitting = true


func _build_headlight_cones() -> void:
	var sh: Shader = Shader.new()
	sh.code = """
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded;
uniform float beam_alpha : hint_range(0.0, 1.0) = 0.14;
uniform vec3 beam_color = vec3(1.0, 0.91, 0.72);
void fragment() {
	float along = clamp(1.0 - UV.y, 0.0, 1.0);
	float ndotv = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float edge = pow(ndotv, 1.8);
	float fade = pow(along, 1.75) * smoothstep(0.0, 0.12, UV.y);
	ALBEDO = beam_color;
	ALPHA = fade * edge * beam_alpha;
}
"""
	_cone_mat = ShaderMaterial.new()
	_cone_mat.shader = sh

	var cone_mesh: CylinderMesh = CylinderMesh.new()
	cone_mesh.top_radius = 0.16
	cone_mesh.bottom_radius = 2.45
	cone_mesh.height = 14.0
	cone_mesh.radial_segments = 16
	cone_mesh.rings = 1
	cone_mesh.cap_top = false
	cone_mesh.cap_bottom = false

	_cone_l = MeshInstance3D.new()
	_cone_l.name = "HeadlightConeL"
	_cone_l.mesh = cone_mesh
	_cone_l.material_override = _cone_mat
	_cone_l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_cone_l.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_cone_l.position = Vector3(0.66, 0.56, 9.10)
	_cone_l.rotation_degrees = Vector3(-92.5, 0.0, 0.0)
	add_child(_cone_l)

	_cone_r = MeshInstance3D.new()
	_cone_r.name = "HeadlightConeR"
	_cone_r.mesh = cone_mesh
	_cone_r.material_override = _cone_mat
	_cone_r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_cone_r.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_cone_r.position = Vector3(-0.66, 0.56, 9.10)
	_cone_r.rotation_degrees = Vector3(-92.5, 0.0, 0.0)
	add_child(_cone_r)


func _update_headlight_cones() -> void:
	if _cone_l == null or _cone_r == null or _cone_mat == null or _car == null:
		return
	var is_day: bool = (GameSettings.time_of_day == 1)
	var active: bool = _car.headlights_on and not is_day
	_cone_l.visible = active
	_cone_r.visible = active
	if active:
		var a: float = 0.14 if GameSettings.time_of_day == 0 else 0.07
		_cone_mat.set_shader_parameter("beam_alpha", a)


func _build_reflection_probe() -> void:
	_refl_probe = ReflectionProbe.new()
	_refl_probe.name = "PlayerReflectionProbe"
	_refl_probe.size = Vector3(44.0, 22.0, 44.0)
	_refl_probe.intensity = 0.72
	_refl_probe.box_projection = false
	_refl_probe.update_mode = ReflectionProbe.UPDATE_ONCE
	_refl_probe.position = Vector3(0.0, 3.0, 0.0)
	add_child(_refl_probe)
