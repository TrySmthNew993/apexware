extends VehicleBody3D
class_name CarController

## High-fidelity simcade mid-engine RWD controller (LB-Works Ferrari F40) for Godot 4.7 + Jolt.
##
## Physics model summary
## - 1250 kg chassis, ~42/58 F/R static weight distribution, low rear-biased centre of mass.
## - Procedural front/rear anti-roll bars (Godot VehicleWheel3D has no ARB coupling).
## - Per-wheel dynamic load model (longitudinal + lateral weight transfer) modulating
##   wheel_friction_slip, tyre load sensitivity, and peak->slide grip falloff.
## - Twin-turbo V8 torque curve with spool delay, boost build, blow-off valve, engine braking,
##   rev-matched downshifts and a 2-way style LSD split across the rear axle.
## - Speed-sensitive progressive steering with velocity-vector counter-steer assist.
## - 64/36 brake bias with ABS modulation only under full emergency braking.
##
## Axes: physical forward is +Z, rear is -Z, left is +X, right is -X. Positive `steering` = left.

const KMH_PER_MS: float = 3.6
const GRAVITY: float = 9.81
const IDLE_RPM: float = 950.0
const REDLINE_RPM: float = 7750.0
const WHEEL_RADIUS: float = 0.32
const GameSettings = preload("res://scripts/game_settings.gd")
const CarCatalog = preload("res://scripts/car_catalog.gd")

signal upshift_triggered(rpm: float, boost_bar: float)
signal blow_off_valve_triggered(boost_bar: float)
signal car_changed(car_index: int)

# --------------------------------------------------------------------------------------
# CHASSIS
# --------------------------------------------------------------------------------------
@export_group("Chassis")
@export var chassis_mass_kg: float = 1250.0
## Centre of mass height relative to body origin (negative = lower).
@export var com_height_offset_m: float = -0.32
## Centre of mass longitudinal offset in +Z-forward coordinates (front axle ~+1.28m, rear ~-1.24m).
## Negative Z shifts weight rearward (-0.18m = 42% front / 58% rear mid-engine balance).
@export var com_z_offset_m: float = -0.18
## Static front weight fraction targeted after the imported model's wheel hubs are bound.
## The GLB wheelbase can differ from the placeholder chassis, so the COM is re-anchored to keep
## the documented 42/58 distribution instead of silently drifting to ~47/53.
@export_range(0.30, 0.70) var static_front_weight_fraction: float = 0.42
## Height of the CG above the ground used by the weight transfer model.
@export var cg_height_m: float = 0.46
@export var track_width_m: float = 1.52
## Replaces the project default 0.1/s linear damping, which would otherwise act as ~5 kN of fake drag at 160 km/h.
@export var linear_damping: float = 0.0
@export var angular_damping: float = 0.35
@export var air_density: float = 1.225
@export var drag_cd: float = 0.34
@export var frontal_area_m2: float = 1.95
## Downforce coefficient (Cl) of the LB-Works F40 splitter + diffuser + rear wing package.
@export var downforce_cl: float = 1.65
@export_range(0.0, 1.0) var front_downforce_share: float = 0.40
## Extra ground-effect & high-speed wing efficiency multiplier ramping in between start/full km/h.
@export_range(0.0, 1.5) var high_speed_downforce_boost: float = 0.65
@export var high_speed_aero_start_kmh: float = 160.0
@export var high_speed_aero_full_kmh: float = 300.0
## Lateral tire grip gain from aerodynamic downforce ratio (pins the car in 220-320 km/h sweepers).
@export_range(0.0, 1.2) var aero_grip_bonus: float = 0.48
## Subtle aero yaw-stabilization torque above 140 km/h to prevent snap-spin during high-speed lane changes.
@export_range(0.0, 1.5) var high_speed_yaw_damp: float = 0.42

# --------------------------------------------------------------------------------------
# SUSPENSION & ANTI-ROLL
# --------------------------------------------------------------------------------------
@export_group("Suspension & Anti-Roll Bars")
@export var suspension_travel_m: float = 0.14
@export var front_suspension_stiffness: float = 62.0
@export var rear_suspension_stiffness: float = 64.0
@export var damping_compression_value: float = 4.6
@export var damping_relaxation_value: float = 5.8
@export var suspension_max_force_n: float = 22000.0
@export var wheel_roll_influence_value: float = 0.12
## Anti-roll stiffness in N per metre of left/right compression difference.
@export var front_anti_roll: float = 18000.0
@export var rear_anti_roll: float = 15500.0

# --------------------------------------------------------------------------------------
# TIRES
# --------------------------------------------------------------------------------------
@export_group("Tires & Grip")
@export var front_grip_base: float = 3.30
@export var rear_grip_base: float = 3.45
@export var handbrake_rear_grip: float = 1.52
## Higher = grip per unit load drops faster when a tyre is heavily loaded (load sensitivity).
@export_range(0.0, 0.5) var tire_load_sensitivity: float = 0.14
## Extra front bite per g of braking (trail-braking turn-in).
@export var brake_front_grip_gain: float = 0.10
## Rear grip lost per g of braking (light, rotating tail).
@export var brake_rear_grip_loss: float = 0.18
## Rear grip gained per g of acceleration (squat traction).
@export var throttle_rear_grip_gain: float = 0.06
## Fraction of peak grip lost at full slide (peak -> sliding friction falloff).
@export_range(0.0, 0.4) var tire_slide_falloff: float = 0.14
## Converts Godot friction_slip to an effective friction coefficient for the power-oversteer test.
@export var tire_mu_scale: float = 0.30
@export var power_oversteer_gain: float = 0.18
@export_range(0.0, 0.6) var power_oversteer_max_loss: float = 0.32
@export var lateral_g_limit: float = 1.25
@export var grip_response_rate: float = 12.0

# --------------------------------------------------------------------------------------
# ENGINE / TURBO / DRIVETRAIN
# --------------------------------------------------------------------------------------
@export_group("Engine, Turbo & Drivetrain")
@export var gear_ratios: Array[float] = [3.15, 2.18, 1.62, 1.26, 1.02, 0.84]
@export var reverse_ratio: float = -3.20
@export var final_drive: float = 3.42
@export var drivetrain_efficiency: float = 0.88
## Naturally aspirated (off-boost) peak torque of the 2.9L twin-turbo V8.
@export var base_na_torque_nm: float = 300.0
@export var max_boost_bar: float = 1.10
@export var turbo_boost_torque_gain: float = 0.85
@export var turbo_spool_rpm_start: float = 3400.0
@export var turbo_spool_rpm_full: float = 4500.0
## Seconds for the twin turbos to reach full boost with throttle pinned (lag).
@export var turbo_spool_time_s: float = 0.65
@export var turbo_decay_time_s: float = 0.35
@export_range(0.1, 1.0) var bov_min_boost_fraction: float = 0.4
@export var engine_brake_torque_nm: float = 95.0
## 0 = open diff, 1 = fully locked rear axle.
@export_range(0.0, 1.0) var lsd_lock: float = 0.35
@export var lsd_rpm_reference: float = 250.0
@export var auto_shift: bool = true
@export var auto_upshift_rpm: float = 7250.0
@export var auto_downshift_rpm: float = 3100.0
@export var throttle_rise_rate: float = 7.0
@export var throttle_fall_rate: float = 12.0

# --------------------------------------------------------------------------------------
# STEERING
# --------------------------------------------------------------------------------------
@export_group("Steering")
@export var low_speed_steer_rad: float = 0.54
@export var high_speed_steer_rad: float = 0.12
@export var steer_speed_kmh_ref: float = 260.0
## Keyboard input ramp (units/s) at standstill and at reference speed.
@export var steer_input_rise_low: float = 4.2
@export var steer_input_rise_high: float = 1.5
## Non-linear input curve exponent at reference speed (1.0 = linear). Gives fine micro control.
@export var steer_curve_exponent_high: float = 1.9
@export var steering_slew_low: float = 6.0
@export var steering_slew_high: float = 3.0
@export var counter_steer_gain: float = 0.85
@export var counter_steer_max_rad: float = 0.30
@export var counter_steer_start_deg: float = 4.0
@export var counter_steer_full_deg: float = 14.0

# --------------------------------------------------------------------------------------
# BRAKES
# --------------------------------------------------------------------------------------
@export_group("Brakes")
@export var foot_brake_force: float = 66.0
@export_range(0.3, 0.8) var front_brake_bias: float = 0.64
@export var handbrake_force: float = 115.0
@export var brake_rise_rate: float = 6.5
@export var abs_enabled: bool = true
@export var abs_skid_threshold: float = 0.60
@export var abs_frequency_hz: float = 14.0
@export_range(0.1, 1.0) var abs_min_modulation: float = 0.40

# --------------------------------------------------------------------------------------
# ARCADE & NITROUS (NOS)
# --------------------------------------------------------------------------------------
@export_group("Arcade & Nitrous")
@export var arcade_handling_enabled: bool = true
@export var nos_max_force_n: float = 5200.0
@export var nos_drain_rate: float = 0.24
@export var nos_passive_regen: float = 0.035
@export var arcade_drift_yaw_assist: float = 0.55

# --------------------------------------------------------------------------------------
# HEADLIGHTS & VISUALS
# --------------------------------------------------------------------------------------
@export_group("Headlights & Visuals")
@export var headlights_on: bool = true
@export var headlight_spot_energy: float = 4.8
@export var headlight_lens_emission: float = 5.5
@export var taillight_running_emission: float = 1.4
@export var taillight_brake_emission: float = 6.8
@export var auto_load_project_car_model: bool = true
@export_file("*.glb") var car_model_path: String = "res://models/lb-works_ferrari_f40.glb"
@export var target_car_length_m: float = 4.44

# Telemetry exposed for ChaseCamera, EngineAudio, CarVFX and future systems.
var current_speed_kmh: float = 0.0
var current_rpm: float = IDLE_RPM
var current_gear: int = 1 # -1 = Reverse, 1..6 = Forward gears
var current_boost_bar: float = 0.0
var current_throttle: float = 0.0
var current_brake: float = 0.0
var is_handbraking: bool = false
var longitudinal_g: float = 0.0
var lateral_g: float = 0.0 # + = accelerating toward the car's left (turning left)
var slip_angle_rad: float = 0.0
var is_shifting: bool = false
var is_abs_active: bool = false
var front_weight_fraction: float = 0.42
var current_downforce_n: float = 0.0
var nos_charge: float = 1.0
var is_nos_active: bool = false
var is_drifting: bool = false
var drift_angle_deg: float = 0.0

var front_brake_disc_mat: StandardMaterial3D = null
var rear_brake_disc_mat: StandardMaterial3D = null
var imported_car_aabb: AABB = AABB()

var current_car_index: int = 0
var car_display_name: String = "LB-Works Ferrari F40"
var drivetrain_label: String = "RWD"
var audio_profile: String = "V8_FLAT_TT"
var preserve_livery: bool = false
var idle_rpm: float = IDLE_RPM
var redline_rpm: float = REDLINE_RPM
var front_drive_share: float = 0.0
var electric_torque_nm: float = 0.0
var shift_cut_duration_s: float = 0.10

var _shift_timer: float = 0.0
var _auto_shift_cooldown: float = 0.0
var _prev_world_vel: Vector3 = Vector3.ZERO
var _headlight_blend: float = 1.0
var _brake_light_blend: float = 0.0
var _spawn_transform: Transform3D

var _forward_speed_ms: float = 0.0
var _thr_s: float = 0.0
var _brake_s: float = 0.0
var _steer_in_s: float = 0.0
var _turbo_spool: float = 0.0
var _prev_throttle_for_bov: float = 0.0
var _bov_latched: bool = false
var _blip_timer: float = 0.0
var _rear_traction_loss: float = 0.0
var _abs_phase: float = 0.0
var _tuning_timer: float = 0.0
var _dt: float = 0.016
var _wheel_load_n: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _wheel_load_ratio: Array[float] = [1.0, 1.0, 1.0, 1.0]

@onready var _wheel_fl: VehicleWheel3D = $WheelFL
@onready var _wheel_fr: VehicleWheel3D = $WheelFR
@onready var _wheel_rl: VehicleWheel3D = $WheelRL
@onready var _wheel_rr: VehicleWheel3D = $WheelRR
@onready var _spot_left: SpotLight3D = $HeadlightLeft
@onready var _spot_right: SpotLight3D = $HeadlightRight

var _wheels: Array[VehicleWheel3D] = []
var _headlight_materials: Array[ShaderMaterial] = []
var _taillight_materials: Array[ShaderMaterial] = []
var _paint_mat: ShaderMaterial = null
var _driving_input_blocked: bool = false
var _caliper_followers: Array[Dictionary] = []
var _wheel_followers: Array[Dictionary] = []
var _livery_materials: Array[StandardMaterial3D] = []


func _ready() -> void:
	_setup_input_actions()
	if GameSettings.has_user_selection:
		auto_shift = GameSettings.auto_shift

	_wheels.assign([_wheel_fl, _wheel_fr, _wheel_rl, _wheel_rr])
	apply_car_spec(GameSettings.selected_car_index, false)
	_apply_chassis_tuning()
	_apply_suspension_tuning()
	_configure_headlight_spots()

	continuous_cd = true
	_spawn_transform = global_transform
	_prev_world_vel = linear_velocity
	_headlight_blend = 1.0 if headlights_on else 0.0

	var loaded_external: bool = false
	if auto_load_project_car_model:
		loaded_external = _try_setup_external_car_model()
	if not loaded_external:
		_cache_light_shader_materials()
	apply_paint_preset(GameSettings.player_paint_index)
	_apply_headlight_visuals()


func apply_car_spec(car_index: int, reload_model: bool = false) -> void:
	var idx: int = clampi(car_index, 0, CarCatalog.get_car_count() - 1)
	var spec: Dictionary = CarCatalog.get_car(idx)
	current_car_index = idx
	car_display_name = String(spec.get("name", "LB-Works Ferrari F40"))
	drivetrain_label = String(spec.get("drivetrain", "RWD"))
	audio_profile = String(spec.get("audio_profile", "V8_FLAT_TT"))
	preserve_livery = bool(spec.get("preserve_livery", false))
	car_model_path = String(spec.get("model_path", "res://models/lb-works_ferrari_f40.glb"))
	target_car_length_m = float(spec.get("length_m", 4.44))
	front_drive_share = float(spec.get("front_drive_share", 0.0))

	chassis_mass_kg = float(spec.get("mass_kg", 1250.0))
	static_front_weight_fraction = float(spec.get("static_front_weight_fraction", 0.42))
	com_height_offset_m = float(spec.get("com_height_offset_m", -0.32))
	drag_cd = float(spec.get("drag_cd", 0.34))
	frontal_area_m2 = float(spec.get("frontal_area_m2", 1.95))
	downforce_cl = float(spec.get("downforce_cl", 1.65))
	front_downforce_share = float(spec.get("front_downforce_share", 0.40))
	high_speed_downforce_boost = float(spec.get("high_speed_downforce_boost", 0.65))

	front_suspension_stiffness = float(spec.get("front_suspension_stiffness", 62.0))
	rear_suspension_stiffness = float(spec.get("rear_suspension_stiffness", 64.0))
	front_anti_roll = float(spec.get("front_anti_roll", 18000.0))
	rear_anti_roll = float(spec.get("rear_anti_roll", 15500.0))
	front_grip_base = float(spec.get("front_grip_base", 3.30))
	rear_grip_base = float(spec.get("rear_grip_base", 3.45))

	var raw_ratios: Array = spec.get("gear_ratios", [3.15, 2.18, 1.62, 1.26, 1.02, 0.84]) as Array
	gear_ratios.clear()
	for r_v: Variant in raw_ratios:
		gear_ratios.append(float(r_v))
	final_drive = float(spec.get("final_drive", 3.42))
	shift_cut_duration_s = float(spec.get("shift_cut_s", 0.10))
	idle_rpm = float(spec.get("idle_rpm", IDLE_RPM))
	redline_rpm = float(spec.get("redline_rpm", REDLINE_RPM))
	auto_upshift_rpm = float(spec.get("auto_upshift_rpm", 7250.0))
	auto_downshift_rpm = float(spec.get("auto_downshift_rpm", 3100.0))

	base_na_torque_nm = float(spec.get("base_na_torque_nm", 300.0))
	max_boost_bar = float(spec.get("max_boost_bar", 1.10))
	turbo_boost_torque_gain = float(spec.get("turbo_boost_torque_gain", 0.85))
	turbo_spool_rpm_start = float(spec.get("turbo_spool_rpm_start", 3400.0))
	turbo_spool_rpm_full = float(spec.get("turbo_spool_rpm_full", 4500.0))
	turbo_spool_time_s = float(spec.get("turbo_spool_time_s", 0.65))
	electric_torque_nm = float(spec.get("electric_torque_nm", 0.0))

	foot_brake_force = float(spec.get("foot_brake_force", 66.0))
	front_brake_bias = float(spec.get("front_brake_bias", 0.64))

	current_gear = clampi(current_gear, 1, maxi(gear_ratios.size(), 1))
	current_rpm = clampf(current_rpm, idle_rpm, redline_rpm)
	current_boost_bar = 0.0
	_turbo_spool = 0.0

	var is_awd: bool = front_drive_share > 0.01
	if _wheel_fl != null:
		_wheel_fl.use_as_traction = is_awd
	if _wheel_fr != null:
		_wheel_fr.use_as_traction = is_awd

	_apply_chassis_tuning()
	_apply_suspension_tuning()

	if reload_model:
		_wheel_followers.clear()
		_caliper_followers.clear()
		_livery_materials.clear()
		_paint_mat = null
		var loaded_ext: bool = false
		if auto_load_project_car_model:
			loaded_ext = _try_setup_external_car_model()
		if not loaded_ext:
			_cache_light_shader_materials()
		apply_paint_preset(GameSettings.player_paint_index)
		_apply_headlight_visuals()
		car_changed.emit(current_car_index)


func set_driving_input_blocked(blocked: bool) -> void:
	_driving_input_blocked = blocked


func apply_paint_preset(paint_index: int) -> void:
	var preset: Dictionary = GameSettings.get_paint_preset(paint_index)
	var base_col: Color = preset["base"] as Color
	var pearl_col: Color = preset["pearl"] as Color
	if _paint_mat != null:
		_paint_mat.set_shader_parameter("base_albedo", base_col)
		_paint_mat.set_shader_parameter("pearl_shift_color", pearl_col)
	var body_visuals: Node = get_node_or_null("BodyVisuals")
	if body_visuals != null:
		for child: Node in body_visuals.get_children():
			if child is MeshInstance3D:
				var mi: MeshInstance3D = child as MeshInstance3D
				var mat: Material = mi.get_active_material(0)
				if mat is ShaderMaterial and not mi.name.to_lower().contains("light"):
					var sm: ShaderMaterial = mat as ShaderMaterial
					sm.set_shader_parameter("base_albedo", base_col)
					sm.set_shader_parameter("pearl_shift_color", pearl_col)


func _unhandled_input(event: InputEvent) -> void:
	if _driving_input_blocked:
		return
	if event.is_action_pressed("toggle_headlights"):
		headlights_on = not headlights_on
	elif event.is_action_pressed("toggle_auto_shift"):
		toggle_auto_shift()
	elif event.is_action_pressed("shift_up"):
		auto_shift = false
		_sync_auto_shift_setting()
		_request_shift_up()
	elif event.is_action_pressed("shift_down"):
		auto_shift = false
		_sync_auto_shift_setting()
		_request_shift_down()
	elif event.is_action_pressed("reset_car"):
		_reset_to_upright()


func toggle_auto_shift() -> void:
	auto_shift = not auto_shift
	_sync_auto_shift_setting()


func _sync_auto_shift_setting() -> void:
	# Keep the shared menu setting in sync with in-game M / paddle changes.
	GameSettings.has_user_selection = true
	GameSettings.auto_shift = auto_shift


func _physics_process(delta: float) -> void:
	if delta <= 0.0:
		return
	_dt = delta

	# Re-apply inspector-tweakable chassis / suspension values a few times per second (live tuning).
	_tuning_timer -= delta
	if _tuning_timer <= 0.0:
		_tuning_timer = 0.25
		_apply_chassis_tuning()
		_apply_suspension_tuning()

	var throttle_raw: float = 0.0 if _driving_input_blocked else Input.get_action_strength("throttle")
	var brake_raw: float = 0.35 if _driving_input_blocked else Input.get_action_strength("brake")
	var steer_raw: float = 0.0 if _driving_input_blocked else Input.get_axis("steer_right", "steer_left")
	if absf(steer_raw) < GameSettings.steering_deadzone:
		steer_raw = 0.0
	else:
		steer_raw = clampf(steer_raw * GameSettings.steering_sensitivity, -1.0, 1.0)
	var handbrake_held: bool = false if _driving_input_blocked else Input.is_action_pressed("handbrake")
	var nos_held: bool = false if _driving_input_blocked else Input.is_action_pressed("nitrous_boost")
	is_handbraking = handbrake_held

	# Pedal dynamics: quick-but-not-instant throttle, brake builds up so trail-braking is controllable.
	var thr_rate: float = throttle_rise_rate if throttle_raw > _thr_s else throttle_fall_rate
	_thr_s = move_toward(_thr_s, throttle_raw, thr_rate * delta)
	var brk_rate: float = brake_rise_rate if brake_raw > _brake_s else 14.0
	_brake_s = move_toward(_brake_s, brake_raw, brk_rate * delta)
	var throttle_in: float = _thr_s
	var brake_in: float = _brake_s
	current_throttle = throttle_in
	current_brake = brake_raw

	var local_vel: Vector3 = global_transform.basis.inverse() * linear_velocity
	var forward_speed_ms: float = local_vel.z
	_forward_speed_ms = forward_speed_ms
	var abs_speed_ms: float = linear_velocity.length()
	current_speed_kmh = abs_speed_ms * KMH_PER_MS

	# True chassis accelerations from the world velocity delta (valid in steady-state cornering).
	var accel_world: Vector3 = (linear_velocity - _prev_world_vel) / delta
	_prev_world_vel = linear_velocity
	var raw_long_g: float = accel_world.dot(global_transform.basis.z) / GRAVITY
	var raw_lat_g: float = accel_world.dot(global_transform.basis.x) / GRAVITY
	var g_alpha: float = 1.0 - exp(-10.0 * delta)
	longitudinal_g = lerpf(longitudinal_g, clampf(raw_long_g, -2.5, 2.5), g_alpha)
	lateral_g = lerpf(lateral_g, clampf(raw_lat_g, -3.0, 3.0), g_alpha)

	# Slip angle between chassis heading (+Z) and horizontal velocity vector.
	var horiz_vel: Vector2 = Vector2(local_vel.x, local_vel.z)
	if horiz_vel.length() > 3.0:
		slip_angle_rad = atan2(local_vel.x, absf(local_vel.z))
	else:
		slip_angle_rad = 0.0

	_update_tire_loads(abs_speed_ms)
	_update_steering(steer_raw, forward_speed_ms, delta)
	_update_gearbox_and_rpm(throttle_in, brake_in, forward_speed_ms, delta)
	_update_turbo_boost(throttle_in, delta)
	_apply_drivetrain_and_brakes(throttle_in, brake_in, forward_speed_ms, handbrake_held, delta)
	_update_tire_grip(handbrake_held, delta)
	_apply_anti_roll_bars()
	_apply_aerodynamics(abs_speed_ms)
	_update_arcade_and_nos(throttle_in, steer_raw, nos_held, forward_speed_ms, delta)
	_update_lights(brake_in, forward_speed_ms, delta)
	_update_caliper_followers(delta)


# --------------------------------------------------------------------------------------
# CHASSIS / SUSPENSION SETUP
# --------------------------------------------------------------------------------------
func _apply_chassis_tuning() -> void:
	mass = chassis_mass_kg
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0.0, com_height_offset_m, com_z_offset_m)
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = linear_damping
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = angular_damping


func _apply_suspension_tuning() -> void:
	for i: int in range(_wheels.size()):
		var w: VehicleWheel3D = _wheels[i]
		if w == null:
			continue
		w.suspension_travel = suspension_travel_m
		w.suspension_stiffness = front_suspension_stiffness if i < 2 else rear_suspension_stiffness
		w.damping_compression = damping_compression_value
		w.damping_relaxation = damping_relaxation_value
		w.suspension_max_force = suspension_max_force_n
		w.wheel_roll_influence = wheel_roll_influence_value


func _axle_z(front: bool) -> float:
	if front:
		return (_wheel_fl.position.z + _wheel_fr.position.z) * 0.5
	return (_wheel_rl.position.z + _wheel_rr.position.z) * 0.5


## Re-anchor the COM after the imported wheel hubs replace the placeholder axle coordinates,
## preserving the designed static weight distribution.
func _anchor_com_to_wheelbase() -> void:
	var wheelbase: float = maxf(_axle_z(true) - _axle_z(false), 1.0)
	com_z_offset_m = _axle_z(false) + static_front_weight_fraction * wheelbase
	_apply_chassis_tuning()


## Per-wheel vertical load from static distribution + aero downforce + longitudinal / lateral weight transfer.
func _update_tire_loads(speed_ms: float = 0.0) -> void:
	var wheelbase: float = maxf(_axle_z(true) - _axle_z(false), 1.0)
	front_weight_fraction = clampf((center_of_mass.z - _axle_z(false)) / wheelbase, 0.3, 0.7)

	var total_w: float = mass * GRAVITY
	var static_front: float = total_w * front_weight_fraction * 0.5
	var static_rear: float = total_w * (1.0 - front_weight_fraction) * 0.5

	var downforce_total: float = _compute_downforce_n(speed_ms)
	current_downforce_n = downforce_total
	var front_aero: float = downforce_total * front_downforce_share * 0.5
	var rear_aero: float = downforce_total * (1.0 - front_downforce_share) * 0.5

	# Longitudinal: acceleration (+) unloads the front axle, braking (-) loads it.
	var d_long: float = mass * longitudinal_g * GRAVITY * cg_height_m / wheelbase
	# Lateral: turning left (+) moves load onto the right (outside) wheels.
	var d_lat: float = mass * lateral_g * GRAVITY * cg_height_m / maxf(track_width_m, 0.5)
	var arb_total: float = maxf(front_anti_roll + rear_anti_roll, 1.0)
	var front_share: float = front_anti_roll / arb_total
	var rear_share: float = 1.0 - front_share

	var fl: float = static_front + front_aero - d_long * 0.5 - d_lat * front_share
	var fr: float = static_front + front_aero - d_long * 0.5 + d_lat * front_share
	var rl: float = static_rear + rear_aero + d_long * 0.5 - d_lat * rear_share
	var rr: float = static_rear + rear_aero + d_long * 0.5 + d_lat * rear_share

	var statics: Array[float] = [static_front, static_front, static_rear, static_rear]
	var loads: Array[float] = [fl, fr, rl, rr]
	for i: int in range(4):
		var n: float = maxf(loads[i], statics[i] * 0.15)
		_wheel_load_n[i] = n
		_wheel_load_ratio[i] = clampf(n / maxf(statics[i], 1.0), 0.15, 2.4)


# --------------------------------------------------------------------------------------
# STEERING
# --------------------------------------------------------------------------------------
func _update_steering(steer_in: float, forward_speed_ms: float, delta: float) -> void:
	var speed_ratio: float = clampf(current_speed_kmh / steer_speed_kmh_ref, 0.0, 1.0)

	# Ramp raw (often binary keyboard) input; faster when returning to centre.
	var rise_rate: float = lerpf(steer_input_rise_low, steer_input_rise_high, pow(speed_ratio, 0.7))
	var returning: bool = absf(steer_in) < 0.01 or signf(steer_in) != signf(_steer_in_s)
	var in_rate: float = rise_rate * (2.4 if returning else 1.0)
	_steer_in_s = move_toward(_steer_in_s, steer_in, in_rate * delta)

	# Non-linear curve: fine micro-adjustments around centre at high speed, linear at low speed.
	var expo: float = lerpf(1.0, steer_curve_exponent_high, pow(speed_ratio, 0.8))
	var shaped: float = signf(_steer_in_s) * pow(absf(_steer_in_s), expo)

	var max_steer: float = lerpf(low_speed_steer_rad, high_speed_steer_rad, pow(speed_ratio, 0.72))

	# Counter-steer assist: bias the front wheels toward the velocity vector when sliding.
	# Velocity toward +X (left) of the nose gives positive slip -> positive (left) steering.
	var counter_steer: float = 0.0
	if forward_speed_ms > 8.0:
		var slip_abs: float = absf(slip_angle_rad)
		var assist_blend: float = smoothstep(
			deg_to_rad(counter_steer_start_deg), deg_to_rad(counter_steer_full_deg), slip_abs
		)
		counter_steer = clampf(
			slip_angle_rad * counter_steer_gain * GameSettings.drift_assist_strength * assist_blend,
			-counter_steer_max_rad, counter_steer_max_rad
		)
		# Driver keeps authority: assist fades as the driver steers harder.
		counter_steer *= 1.0 - 0.5 * clampf(absf(shaped), 0.0, 1.0)

	var target_steer: float = clampf(
		shaped * max_steer + counter_steer, -low_speed_steer_rad, low_speed_steer_rad
	)
	var slew_rate: float = lerpf(steering_slew_low, steering_slew_high, speed_ratio)
	steering = move_toward(steering, target_steer, slew_rate * delta)


# --------------------------------------------------------------------------------------
# GEARBOX & RPM
# --------------------------------------------------------------------------------------
func _rpm_in_gear(gear: int, speed_ms: float) -> float:
	var idx: int = clampi(gear - 1, 0, gear_ratios.size() - 1)
	var wheel_rpm: float = absf(speed_ms) / (TAU * WHEEL_RADIUS) * 60.0
	return wheel_rpm * gear_ratios[idx] * final_drive


func _update_gearbox_and_rpm(throttle_in: float, brake_in: float, forward_speed_ms: float, delta: float) -> void:
	if _shift_timer > 0.0:
		_shift_timer = maxf(0.0, _shift_timer - delta)
		is_shifting = _shift_timer > 0.0
	else:
		is_shifting = false

	if _auto_shift_cooldown > 0.0:
		_auto_shift_cooldown = maxf(0.0, _auto_shift_cooldown - delta)
	if _blip_timer > 0.0:
		_blip_timer = maxf(0.0, _blip_timer - delta)

	# Handle smooth standstill transitions between Reverse and 1st gear.
	if current_gear == -1:
		if throttle_in > 0.15 and forward_speed_ms > -1.5:
			current_gear = 1
			_trigger_shift_cut(0.08)
	elif current_gear == 1:
		if brake_in > 0.35 and throttle_in < 0.05 and absf(forward_speed_ms) < 1.2 and current_speed_kmh < 6.0:
			current_gear = -1
			_trigger_shift_cut(0.08)

	var ratio: float = _get_active_gear_ratio()
	var rear_wheel_rpm: float = (absf(_wheel_rl.get_rpm()) + absf(_wheel_rr.get_rpm())) * 0.5
	var ground_wheel_rpm: float = (absf(forward_speed_ms) / (TAU * WHEEL_RADIUS)) * 60.0
	var effective_wheel_rpm: float = lerpf(ground_wheel_rpm, rear_wheel_rpm, 0.35)

	var drivetrain_rpm: float = effective_wheel_rpm * absf(ratio) * final_drive
	var target_rpm: float = maxf(idle_rpm + throttle_in * 1400.0, drivetrain_rpm)
	if _blip_timer > 0.0:
		target_rpm += 700.0
	target_rpm = clampf(target_rpm, idle_rpm, redline_rpm + 150.0)
	current_rpm = lerpf(current_rpm, target_rpm, 1.0 - exp(-14.0 * delta))

	if auto_shift and current_gear > 0 and _auto_shift_cooldown <= 0.0 and not is_shifting:
		var top_gear: int = gear_ratios.size()
		if current_rpm >= auto_upshift_rpm and current_gear < top_gear and throttle_in > 0.1:
			_request_shift_up()
			_auto_shift_cooldown = 0.35
		elif throttle_in < 0.35 and brake_in < 0.1 and current_rpm > 5200.0 and current_gear < top_gear:
			# Light-throttle cruising: short-shift to stay economical.
			_request_shift_up()
			_auto_shift_cooldown = 0.6
		elif current_rpm <= auto_downshift_rpm and current_gear > 1:
			_request_shift_down()
			_auto_shift_cooldown = 0.35
		elif throttle_in > 0.92 and current_rpm < 3800.0 and current_gear > 1 \
				and _rpm_in_gear(current_gear - 1, forward_speed_ms) < 6900.0:
			# Kick-down into the turbo window.
			_request_shift_down()
			_auto_shift_cooldown = 0.5


func _update_turbo_boost(throttle_in: float, delta: float) -> void:
	if max_boost_bar <= 0.01:
		_turbo_spool = 0.0
		current_boost_bar = 0.0
		_prev_throttle_for_bov = throttle_in
		return
	var below_spool: bool = current_rpm < turbo_spool_rpm_start
	var rpm_factor: float = 0.0 if below_spool else smoothstep(turbo_spool_rpm_start, turbo_spool_rpm_full, current_rpm)
	var target: float = 0.0 if (is_shifting or below_spool) else throttle_in * rpm_factor

	# Blow-off valve: abrupt lift while boosted dumps pressure.
	if _prev_throttle_for_bov > 0.55 and throttle_in < 0.20 and not _bov_latched \
			and current_boost_bar > max_boost_bar * bov_min_boost_fraction:
		blow_off_valve_triggered.emit(current_boost_bar)
		_bov_latched = true
		_turbo_spool *= 0.35
	if throttle_in > 0.4:
		_bov_latched = false
	_prev_throttle_for_bov = throttle_in

	if target > _turbo_spool:
		# Exhaust energy grows with rpm, so spool is slower at low rpm (the lag).
		var up_rate: float = (0.6 + 0.8 * rpm_factor) / maxf(turbo_spool_time_s, 0.05)
		_turbo_spool = move_toward(_turbo_spool, target, up_rate * delta)
	else:
		var down_rate: float = 1.0 / maxf(turbo_decay_time_s, 0.05)
		if is_shifting:
			down_rate *= 2.2
		elif below_spool:
			down_rate *= 2.5
		_turbo_spool = move_toward(_turbo_spool, target, down_rate * delta)

	current_boost_bar = 0.0 if below_spool else max_boost_bar * pow(_turbo_spool, 1.25)


# --------------------------------------------------------------------------------------
# DRIVETRAIN, LSD & BRAKES
# --------------------------------------------------------------------------------------
func _apply_drivetrain_and_brakes(
	throttle_in: float,
	brake_in: float,
	forward_speed_ms: float,
	handbrake_held: bool,
	delta: float
) -> void:
	# Keep VehicleBody3D base forces zeroed so per-axle traction & brake bias stay exact.
	engine_force = 0.0
	brake = 0.0

	var total_drive_force: float = 0.0
	var active_throttle: float = 0.0 if (is_shifting or handbrake_held) else throttle_in

	if current_gear == -1:
		if brake_in > 0.05 and forward_speed_ms <= 1.5:
			var rev_torque: float = _evaluate_torque_curve(current_rpm) * 0.65
			var rev_wheel_force: float = (
				rev_torque * absf(reverse_ratio) * final_drive * drivetrain_efficiency
			) / WHEEL_RADIUS
			total_drive_force = -(rev_wheel_force * brake_in)
		elif throttle_in > 0.05 and forward_speed_ms < -1.0:
			# Braking while rolling backward.
			_apply_foot_brakes(throttle_in, handbrake_held)
			_wheel_fl.engine_force = 0.0
			_wheel_fr.engine_force = 0.0
			_wheel_rl.engine_force = 0.0
			_wheel_rr.engine_force = 0.0
			_rear_traction_loss = move_toward(_rear_traction_loss, 0.0, 6.0 * delta)
			return
		elif brake_in > 0.05 and forward_speed_ms > 1.5:
			# Braking while rolling forward in reverse gear.
			_apply_foot_brakes(brake_in, handbrake_held)
			_wheel_fl.engine_force = 0.0
			_wheel_fr.engine_force = 0.0
			_wheel_rl.engine_force = 0.0
			_wheel_rr.engine_force = 0.0
			_rear_traction_loss = move_toward(_rear_traction_loss, 0.0, 6.0 * delta)
			return
	else:
		var gear_ratio: float = _get_active_gear_ratio()
		if active_throttle > 0.01 and current_rpm < redline_rpm:
			var na_torque: float = _evaluate_torque_curve(current_rpm)
			var boosted_torque: float = na_torque * (1.0 + current_boost_bar * turbo_boost_torque_gain)
			if electric_torque_nm > 0.0:
				var rpm_span: float = maxf(redline_rpm - idle_rpm, 1000.0)
				var e_torque: float = electric_torque_nm * lerpf(1.0, 0.35, clampf((current_rpm - idle_rpm) / rpm_span, 0.0, 1.0))
				boosted_torque += e_torque
			var wheel_force: float = (
				boosted_torque * gear_ratio * final_drive * drivetrain_efficiency
			) / WHEEL_RADIUS
			# Rev limiter soft-cut near redline.
			var limiter_cut: float = clampf((redline_rpm - current_rpm) / 250.0, 0.0, 1.0)
			total_drive_force = wheel_force * active_throttle * limiter_cut
		elif active_throttle <= 0.01 and not is_shifting and not handbrake_held:
			# Engine braking grows with rpm, fades out at walking speed.
			var rpm_norm: float = clampf((current_rpm - idle_rpm) / maxf(redline_rpm - idle_rpm, 1000.0), 0.15, 1.0)
			var eb_force: float = (
				engine_brake_torque_nm * rpm_norm * gear_ratio * final_drive * drivetrain_efficiency
			) / WHEEL_RADIUS
			var fade: float = clampf(absf(forward_speed_ms) / 4.0, 0.0, 1.0)
			total_drive_force = -signf(forward_speed_ms) * eb_force * fade

	_distribute_drivetrain_torque(total_drive_force)
	var rear_drive_force: float = total_drive_force * (1.0 - front_drive_share)
	_update_power_traction_loss(rear_drive_force, active_throttle, delta)

	if handbrake_held:
		_wheel_fl.brake = 0.0
		_wheel_fr.brake = 0.0
		_wheel_rl.brake = handbrake_force
		_wheel_rr.brake = handbrake_force
		is_abs_active = false
	elif current_gear > 0 and brake_in > 0.01:
		_apply_foot_brakes(brake_in, false)
	else:
		_wheel_fl.brake = 0.0
		_wheel_fr.brake = 0.0
		_wheel_rl.brake = 0.0
		_wheel_rr.brake = 0.0
		is_abs_active = false


## Mechanical 2-way LSD on rear axle + optional AWD front-axle split.
func _distribute_drivetrain_torque(total_force: float) -> void:
	var front_force: float = 0.0
	var rear_force: float = total_force
	if front_drive_share > 0.01:
		front_force = total_force * front_drive_share
		rear_force = total_force * (1.0 - front_drive_share)
		_wheel_fl.engine_force = front_force * 0.5
		_wheel_fr.engine_force = front_force * 0.5
	else:
		_wheel_fl.engine_force = 0.0
		_wheel_fr.engine_force = 0.0

	var share_l: float = 0.5
	var share_r: float = 0.5
	var l_contact: bool = _wheel_rl.is_in_contact()
	var r_contact: bool = _wheel_rr.is_in_contact()
	if l_contact and r_contact:
		var rpm_diff: float = absf(_wheel_rl.get_rpm()) - absf(_wheel_rr.get_rpm())
		var bias: float = clampf(rpm_diff / maxf(lsd_rpm_reference, 1.0), -1.0, 1.0) * lsd_lock * 0.5
		if rear_force < 0.0 and current_gear > 0:
			bias = -bias
		share_l = 0.5 - bias
		share_r = 0.5 + bias
	elif l_contact:
		share_l = 1.0
		share_r = 0.0
	elif r_contact:
		share_l = 0.0
		share_r = 1.0
	_wheel_rl.engine_force = rear_force * share_l
	_wheel_rr.engine_force = rear_force * share_r


## Progressive power-oversteer: when rear drive force exceeds the rear tyre capacity
## (reduced by cornering load) the rear axle loses grip smoothly.
func _update_power_traction_loss(total_drive_force: float, active_throttle: float, delta: float) -> void:
	var target_loss: float = 0.0
	if total_drive_force > 0.0 and active_throttle > 0.05 and current_gear > 0:
		var rear_load: float = _wheel_load_n[2] + _wheel_load_n[3]
		var capacity: float = tire_mu_scale * rear_grip_base * rear_load
		var lat_use: float = clampf(absf(lateral_g) / maxf(lateral_g_limit, 0.1), 0.0, 1.0)
		capacity *= sqrt(maxf(0.05, 1.0 - lat_use * lat_use * 0.8))
		var overload: float = total_drive_force / maxf(capacity, 1.0)
		target_loss = clampf((overload - 1.0) * power_oversteer_gain, 0.0, power_oversteer_max_loss)
	var rate: float = 14.0 if target_loss > _rear_traction_loss else 6.0
	_rear_traction_loss = move_toward(_rear_traction_loss, target_loss, rate * delta)


func _apply_foot_brakes(amount: float, handbrake_held: bool) -> void:
	var front_b: float = foot_brake_force * amount * 2.0 * front_brake_bias
	var rear_b: float = foot_brake_force * amount * 2.0 * (1.0 - front_brake_bias)

	# ABS: only under full emergency braking when a front tyre is locking.
	var modulation: float = 1.0
	is_abs_active = false
	if abs_enabled and amount >= 0.97 and absf(_forward_speed_ms) > 6.0 and not handbrake_held:
		var front_skid: float = 1.0
		if _wheel_fl.is_in_contact():
			front_skid = minf(front_skid, _wheel_fl.get_skidinfo())
		if _wheel_fr.is_in_contact():
			front_skid = minf(front_skid, _wheel_fr.get_skidinfo())
		if front_skid < abs_skid_threshold:
			is_abs_active = true
			_abs_phase = fposmod(_abs_phase + _dt * abs_frequency_hz, 1.0)
			modulation = abs_min_modulation if _abs_phase < 0.5 else 1.0

	_wheel_fl.brake = front_b * modulation
	_wheel_fr.brake = front_b * modulation
	_wheel_rl.brake = rear_b * modulation
	_wheel_rr.brake = rear_b * modulation


# --------------------------------------------------------------------------------------
# TIRE GRIP (LOAD SENSITIVE + WEIGHT TRANSFER BIAS + SLIDE FALLOFF)
# --------------------------------------------------------------------------------------
func _update_tire_grip(handbrake_held: bool, delta: float) -> void:
	var brake_g: float = clampf(-longitudinal_g, 0.0, 1.5)
	var accel_g: float = clampf(longitudinal_g, 0.0, 1.0)

	# Trail-braking: front bites harder, tail goes light. Throttle exit: rear squats and grips.
	var front_mult: float = 1.0 + brake_front_grip_gain * brake_g - 0.03 * accel_g
	var rear_mult: float = 1.0 - brake_rear_grip_loss * brake_g + throttle_rear_grip_gain * accel_g
	rear_mult *= 1.0 - _rear_traction_loss

	var rear_base: float = handbrake_rear_grip if handbrake_held else rear_grip_base
	var rate: float = 1.0 - exp(-grip_response_rate * delta)
	var static_total_w: float = maxf(mass * GRAVITY, 1.0)
	var aero_ratio: float = clampf(current_downforce_n / static_total_w, 0.0, 1.6)
	var front_aero_grip: float = 1.0 + aero_grip_bonus * aero_ratio * (front_downforce_share * 2.0)
	var rear_aero_grip: float = 1.0 + aero_grip_bonus * aero_ratio * ((1.0 - front_downforce_share) * 2.0)

	for i: int in range(_wheels.size()):
		var w: VehicleWheel3D = _wheels[i]
		var is_front: bool = i < 2
		var base: float = front_grip_base if is_front else rear_base
		var mult: float = (front_mult * front_aero_grip) if is_front else (rear_mult * rear_aero_grip)
		var load_factor: float = pow(_wheel_load_ratio[i], -tire_load_sensitivity)

		var skid: float = 1.0
		if w.is_in_contact():
			skid = clampf(w.get_skidinfo(), 0.0, 1.0)
		var slide: float = clampf((0.9 - skid) / 0.5, 0.0, 1.0)
		var slide_mult: float = 1.0 - tire_slide_falloff * slide

		var target: float = clampf(base * mult * load_factor * slide_mult, 1.0, 5.6)
		w.wheel_friction_slip = lerpf(w.wheel_friction_slip, target, rate)


# --------------------------------------------------------------------------------------
# ANTI-ROLL BARS & AERODYNAMICS
# --------------------------------------------------------------------------------------
func _apply_anti_roll_bars() -> void:
	_apply_axle_anti_roll(_wheel_fl, _wheel_fr, front_anti_roll)
	_apply_axle_anti_roll(_wheel_rl, _wheel_rr, rear_anti_roll)


func _apply_axle_anti_roll(left: VehicleWheel3D, right: VehicleWheel3D, stiffness: float) -> void:
	if not (left.is_in_contact() and right.is_in_contact()):
		return
	# Compute suspension compression directly from chassis-local contact heights (VehicleWheel3D.position.y
	# moves opposite to compression under Jolt, so use to_local(get_contact_point()).y).
	var fl_y: float = to_local(left.get_contact_point()).y
	var fr_y: float = to_local(right.get_contact_point()).y
	var travel_diff: float = clampf(fr_y - fl_y, -suspension_travel_m, suspension_travel_m)
	var force_mag: float = stiffness * travel_diff
	var up: Vector3 = global_transform.basis.y
	# Compressed side is pushed up, extended side pushed down (zero net vertical force).
	apply_force(up * force_mag, right.get_contact_point() - global_position)
	apply_force(-up * force_mag, left.get_contact_point() - global_position)


func _compute_downforce_n(speed_ms: float) -> float:
	if speed_ms < 0.5:
		return 0.0
	var q: float = 0.5 * air_density * speed_ms * speed_ms
	var speed_kmh: float = speed_ms * KMH_PER_MS
	var hs_ramp: float = smoothstep(high_speed_aero_start_kmh, high_speed_aero_full_kmh, speed_kmh)
	var effective_cl: float = downforce_cl * (1.0 + high_speed_downforce_boost * hs_ramp)
	return q * effective_cl * frontal_area_m2


func _apply_aerodynamics(speed_ms: float) -> void:
	if speed_ms < 0.5:
		return
	var q: float = 0.5 * air_density * speed_ms * speed_ms
	var drag_force: Vector3 = -linear_velocity.normalized() * (q * drag_cd * frontal_area_m2)
	apply_central_force(drag_force)

	var downforce_total: float = _compute_downforce_n(speed_ms)
	current_downforce_n = downforce_total
	var down_dir: Vector3 = -global_transform.basis.y
	var front_pos: Vector3 = global_transform.basis * Vector3(0.0, 0.08, _axle_z(true))
	var rear_pos: Vector3 = global_transform.basis * Vector3(0.0, 0.24, _axle_z(false))
	apply_force(down_dir * downforce_total * front_downforce_share, front_pos)
	apply_force(down_dir * downforce_total * (1.0 - front_downforce_share), rear_pos)

	# High-speed aerodynamic yaw stabilization (rear wing endplates + diffuser).
	var speed_kmh: float = speed_ms * KMH_PER_MS
	if speed_kmh > 130.0 and high_speed_yaw_damp > 0.0:
		var yaw_rate: float = angular_velocity.dot(global_transform.basis.y)
		var aero_stab: float = smoothstep(130.0, 280.0, speed_kmh)
		var yaw_torque: float = -yaw_rate * high_speed_yaw_damp * downforce_total * 0.12 * aero_stab
		apply_torque(global_transform.basis.y * yaw_torque)


# --------------------------------------------------------------------------------------
# TORQUE CURVE & GEARS
# --------------------------------------------------------------------------------------
func _evaluate_torque_curve(rpm: float) -> float:
	# Off-boost engine breathing scaled to each vehicle's idle -> redline band.
	var span: float = maxf(redline_rpm - idle_rpm, 1000.0)
	var t_norm: float = clampf((rpm - idle_rpm) / span, 0.0, 1.0)
	var factor: float
	if t_norm < 0.36:
		factor = lerpf(0.60, 0.82, t_norm / 0.36)
	elif t_norm < 0.62:
		factor = lerpf(0.82, 1.00, (t_norm - 0.36) / 0.26)
	elif t_norm < 0.82:
		factor = lerpf(1.00, 0.97, (t_norm - 0.62) / 0.20)
	else:
		factor = lerpf(0.97, 0.84, (t_norm - 0.82) / 0.18)
	return base_na_torque_nm * factor


func _get_active_gear_ratio() -> float:
	if current_gear == -1:
		return reverse_ratio
	var idx: int = clampi(current_gear - 1, 0, gear_ratios.size() - 1)
	return gear_ratios[idx]


func _request_shift_up() -> void:
	if current_gear == -1:
		current_gear = 1
		_trigger_shift_cut(shift_cut_duration_s)
	elif current_gear < gear_ratios.size():
		var pre_shift_rpm: float = current_rpm
		var pre_shift_boost: float = current_boost_bar
		current_gear += 1
		_trigger_shift_cut(shift_cut_duration_s)
		upshift_triggered.emit(pre_shift_rpm, pre_shift_boost)
		if pre_shift_boost > max_boost_bar * bov_min_boost_fraction and max_boost_bar > 0.01:
			blow_off_valve_triggered.emit(pre_shift_boost)


func _request_shift_down() -> void:
	if current_gear > 1:
		# Reject downshifts that would over-rev the engine.
		var matched_rpm: float = _rpm_in_gear(current_gear - 1, _forward_speed_ms)
		if matched_rpm > redline_rpm * 1.04:
			return
		current_gear -= 1
		# Rev-matched blip: snap the engine to the wheel-driven rpm of the new gear.
		current_rpm = clampf(matched_rpm, idle_rpm, redline_rpm)
		_blip_timer = 0.14
		_trigger_shift_cut(minf(shift_cut_duration_s, 0.08))
	elif current_gear == 1 and current_speed_kmh < 8.0:
		current_gear = -1
		_trigger_shift_cut(shift_cut_duration_s)


func _trigger_shift_cut(duration: float) -> void:
	_shift_timer = duration
	is_shifting = true


func _update_lights(brake_in: float, forward_speed_ms: float, delta: float) -> void:
	var target_hl: float = 1.0 if headlights_on else 0.0
	_headlight_blend = lerpf(_headlight_blend, target_hl, 1.0 - exp(-14.0 * delta))

	var is_braking: bool = (current_gear > 0 and brake_in > 0.05) or Input.is_action_pressed("handbrake") or (current_gear == -1 and forward_speed_ms < -0.5 and Input.get_action_strength("throttle") > 0.05)
	var target_brk: float = 1.0 if is_braking else 0.0
	_brake_light_blend = lerpf(_brake_light_blend, target_brk, 1.0 - exp(-18.0 * delta))

	_apply_headlight_visuals()


func _configure_headlight_spots() -> void:
	for spot: SpotLight3D in [_spot_left, _spot_right]:
		if spot == null:
			continue
		spot.distance_fade_enabled = true
		spot.distance_fade_begin = 140.0
		spot.distance_fade_length = 40.0


func _apply_headlight_visuals() -> void:
	var spot_e: float = headlight_spot_energy * _headlight_blend
	if _spot_left != null:
		_spot_left.light_energy = spot_e
		_spot_left.visible = _headlight_blend > 0.02
	if _spot_right != null:
		_spot_right.light_energy = spot_e
		_spot_right.visible = _headlight_blend > 0.02

	var hl_emit: float = headlight_lens_emission * _headlight_blend
	for mat: ShaderMaterial in _headlight_materials:
		mat.set_shader_parameter("emission_energy", hl_emit)

	var tail_base: float = taillight_running_emission * _headlight_blend
	var tail_emit: float = maxf(tail_base, lerpf(tail_base, taillight_brake_emission, _brake_light_blend))
	for mat: ShaderMaterial in _taillight_materials:
		mat.set_shader_parameter("emission_energy", tail_emit)


func _cache_light_shader_materials() -> void:
	_headlight_materials.clear()
	_taillight_materials.clear()
	var body_visuals: Node = get_node_or_null("BodyVisuals")
	if body_visuals == null:
		return

	var stack: Array[Node] = [body_visuals]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child: Node in node.get_children():
			stack.append(child)
		if node is MeshInstance3D:
			var mesh_inst: MeshInstance3D = node as MeshInstance3D
			var mat: Material = mesh_inst.get_active_material(0)
			if mat is ShaderMaterial:
				var shader_mat: ShaderMaterial = mat as ShaderMaterial
				var lower_name: String = mesh_inst.name.to_lower()
				if lower_name.contains("headlight"):
					_headlight_materials.append(shader_mat)
				elif lower_name.contains("taillight"):
					_taillight_materials.append(shader_mat)


func add_nos_charge(amount: float) -> void:
	nos_charge = clampf(nos_charge + amount, 0.0, 1.0)


func _update_arcade_and_nos(
	throttle_in: float,
	steer_in: float,
	nos_held: bool,
	forward_speed_ms: float,
	delta: float
) -> void:
	drift_angle_deg = rad_to_deg(absf(slip_angle_rad))
	is_drifting = current_speed_kmh > 42.0 and (drift_angle_deg >= 11.0 or (is_handbraking and drift_angle_deg >= 6.0))

	if nos_held and nos_charge > 0.02 and forward_speed_ms > -2.0:
		is_nos_active = true
		nos_charge = maxf(0.0, nos_charge - nos_drain_rate * delta)
		var nos_force: Vector3 = global_transform.basis.z * nos_max_force_n * (0.65 + 0.35 * throttle_in)
		apply_central_force(nos_force)
	else:
		is_nos_active = false
		var regen: float = nos_passive_regen + (0.10 if is_drifting else 0.0)
		nos_charge = minf(1.0, nos_charge + regen * delta)

	# Arcade drift yaw assist: only engages once slip angle exceeds 10 deg so high-speed racing stays razor-sharp.
	if arcade_handling_enabled and drift_angle_deg > 10.0 and forward_speed_ms > 10.0:
		var drift_strength: float = GameSettings.drift_assist_strength
		var desired_yaw: float = steer_in * 1.15 * drift_strength
		var yaw_rate: float = angular_velocity.dot(global_transform.basis.y)
		var yaw_err: float = clampf(desired_yaw - yaw_rate, -1.8, 1.8)
		apply_torque(global_transform.basis.y * yaw_err * mass * arcade_drift_yaw_assist)


func _reset_to_upright() -> void:
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	engine_force = 0.0
	brake = 0.0
	current_boost_bar = 0.0
	current_gear = 1
	if global_position.y < -8.0:
		var yaw: float = global_rotation.y
		global_position = Vector3(global_position.x, -17.35, global_position.z)
		global_rotation = Vector3(0.0, yaw, 0.0)
		return
	var track_node: Node = get_parent().get_node_or_null("TrackShutoku") if get_parent() != null else null
	if track_node != null and track_node.has_method("project_world_position_to_track") and track_node.has_method("get_lane_transform"):
		var proj: Dictionary = track_node.call("project_world_position_to_track", global_position)
		if not proj.is_empty():
			var lane_idx: int = int(proj["lane_index"])
			var d: float = float(proj["dist"])
			global_transform = track_node.call("get_lane_transform", d, lane_idx, 0.0, 0.35)
			return
	var yaw: float = global_rotation.y
	global_position += Vector3(0.0, 0.85, 0.0)
	global_rotation = Vector3(0.0, yaw, 0.0)


func _setup_input_actions() -> void:
	_ensure_key_action("throttle", [KEY_W, KEY_UP])
	_ensure_key_action("brake", [KEY_S, KEY_DOWN])
	_ensure_key_action("steer_left", [KEY_A, KEY_LEFT])
	_ensure_key_action("steer_right", [KEY_D, KEY_RIGHT])
	_ensure_key_action("handbrake", [KEY_SPACE])
	_ensure_key_action("shift_up", [KEY_E])
	_ensure_key_action("shift_down", [KEY_Q])
	_ensure_key_action("toggle_auto_shift", [KEY_M, KEY_TAB])
	_ensure_key_action("toggle_headlights", [KEY_L])
	_ensure_key_action("reset_car", [KEY_R])
	_ensure_key_action("nitrous_boost", [KEY_SHIFT, KEY_N])

	_ensure_joy_axis_action("throttle", JOY_AXIS_TRIGGER_RIGHT, 1.0)
	_ensure_joy_axis_action("brake", JOY_AXIS_TRIGGER_LEFT, 1.0)
	_ensure_joy_axis_action("steer_left", JOY_AXIS_LEFT_X, -1.0)
	_ensure_joy_axis_action("steer_right", JOY_AXIS_LEFT_X, 1.0)
	_ensure_joy_button_action("handbrake", JOY_BUTTON_A)
	_ensure_joy_button_action("shift_up", JOY_BUTTON_RIGHT_SHOULDER)
	_ensure_joy_button_action("shift_down", JOY_BUTTON_LEFT_SHOULDER)
	_ensure_joy_button_action("toggle_headlights", JOY_BUTTON_Y)


func _ensure_key_action(action_name: StringName, keys: Array[Key]) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	for key_code: Key in keys:
		var ev: InputEventKey = InputEventKey.new()
		ev.physical_keycode = key_code
		if not InputMap.action_has_event(action_name, ev):
			InputMap.action_add_event(action_name, ev)


func _ensure_joy_axis_action(action_name: StringName, axis: JoyAxis, axis_value: float) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	var ev: InputEventJoypadMotion = InputEventJoypadMotion.new()
	ev.axis = axis
	ev.axis_value = axis_value
	if not InputMap.action_has_event(action_name, ev):
		InputMap.action_add_event(action_name, ev)


func _ensure_joy_button_action(action_name: StringName, button_index: JoyButton) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	var ev: InputEventJoypadButton = InputEventJoypadButton.new()
	ev.button_index = button_index
	if not InputMap.action_has_event(action_name, ev):
		InputMap.action_add_event(action_name, ev)


func _update_caliper_followers(delta: float = 0.0) -> void:
	for entry: Dictionary in _caliper_followers:
		var mount: Node3D = entry["node"] as Node3D
		var wheel: VehicleWheel3D = entry["wheel"] as VehicleWheel3D
		if mount != null and wheel != null:
			mount.position = Vector3(float(entry.get("hub_x", wheel.position.x)), wheel.position.y + 0.040, float(entry.get("hub_z", wheel.position.z)))
			var yaw: float = steering if bool(entry["steers"]) else 0.0
			mount.rotation = Vector3(0.0, yaw, 0.0)

	for entry: Dictionary in _wheel_followers:
		var slot: Node3D = entry["node"] as Node3D
		var wheel: VehicleWheel3D = entry["wheel"] as VehicleWheel3D
		if slot != null and wheel != null:
			slot.position = Vector3(float(entry.get("hub_x", wheel.position.x)), wheel.position.y + 0.040, float(entry.get("hub_z", wheel.position.z)))
			var yaw: float = steering if bool(entry["steers"]) else 0.0
			var omega: float = wheel.get_rpm() * (TAU / 60.0)
			var roll_angle: float = wrapf(float(entry["roll"]) + omega * delta, 0.0, TAU)
			entry["roll"] = roll_angle
			slot.basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, roll_angle)


func _try_setup_external_car_model() -> bool:
	var model_instance: Node3D = _find_and_instantiate_car_model()
	if model_instance == null:
		return false

	# Detach any previous VisualMesh immediately before queue_free so its name
	# never collides with the newly spawned VisualMesh (which caused cars to stack).
	for child: Node in get_children():
		if child.name == "VisualMesh" or child.name.begins_with("VisualMesh"):
			remove_child(child)
			child.queue_free()

	var visual_mesh: Node3D = Node3D.new()
	visual_mesh.name = "VisualMesh"
	add_child(visual_mesh)

	var model_root: Node3D = Node3D.new()
	model_root.name = "ImportedModelRoot"
	visual_mesh.add_child(model_root)
	model_root.add_child(model_instance)

	var all_meshes: Array[MeshInstance3D] = _collect_car_meshes(model_instance)
	if all_meshes.is_empty():
		visual_mesh.queue_free()
		return false

	var body_visuals: Node3D = get_node_or_null("BodyVisuals") as Node3D
	if body_visuals != null:
		body_visuals.visible = false

	# 1. Auto-orient sideways (90 deg) or backwards (180 deg) so car nose faces +Z (VehicleBody3D forward).
	var aabb: AABB = _compute_relative_aabb(visual_mesh, all_meshes)
	if aabb.size.x > aabb.size.z * 1.15:
		model_root.rotate_y(PI * 0.5)
		aabb = _compute_relative_aabb(visual_mesh, all_meshes)

	if _is_model_facing_backward(visual_mesh, all_meshes):
		model_root.rotate_y(PI)
		aabb = _compute_relative_aabb(visual_mesh, all_meshes)

	# 2. Scale uniformly to real-world length (~4.44m) and align tires cleanly to Y = 0.0.
	var length_z: float = maxf(aabb.size.z, 0.01)
	var scale_factor: float = target_car_length_m / length_z
	model_root.scale *= scale_factor
	aabb = _compute_relative_aabb(visual_mesh, all_meshes)

	var center_pt: Vector3 = aabb.get_center()
	model_root.position += Vector3(-center_pt.x, -aabb.position.y, -center_pt.z)
	aabb = _compute_relative_aabb(visual_mesh, all_meshes)
	imported_car_aabb = aabb

	# 3. Bind/hide wheel meshes onto physical VehicleWheel3D nodes and apply custom shaders.
	_bind_model_wheels_to_physics(visual_mesh, model_instance, all_meshes)
	_apply_custom_shaders_to_model(visual_mesh, all_meshes, aabb)

	var col_shape: CollisionShape3D = get_node_or_null("CollisionShape3D") as CollisionShape3D
	if col_shape != null and col_shape.shape is BoxShape3D:
		var box: BoxShape3D = col_shape.shape as BoxShape3D
		box.size.z = clampf(imported_car_aabb.size.z * 0.96, 4.1, 5.1)

	return true


func _find_and_instantiate_car_model() -> Node3D:
	if car_model_path.is_empty():
		push_warning("CarController: car_model_path is empty; falling back to BodyVisuals.")
		return null

	var abs_path: String = ProjectSettings.globalize_path(car_model_path)
	var res_exists: bool = ResourceLoader.exists(car_model_path)
	var file_exists: bool = FileAccess.file_exists(abs_path)
	if not res_exists and not file_exists:
		push_warning("CarController: car_model_path not found (%s); falling back to BodyVisuals." % car_model_path)
		return null

	if res_exists:
		var packed: PackedScene = ResourceLoader.load(car_model_path) as PackedScene
		if packed != null:
			var inst: Node = packed.instantiate()
			if inst is Node3D:
				return inst as Node3D
			if inst != null:
				inst.queue_free()

	var lower_path: String = car_model_path.to_lower()
	if (lower_path.ends_with(".glb") or lower_path.ends_with(".gltf")) and file_exists:
		var gltf_doc: GLTFDocument = GLTFDocument.new()
		var gltf_state: GLTFState = GLTFState.new()
		if gltf_doc.append_from_file(abs_path, gltf_state) == OK:
			var gen: Node = gltf_doc.generate_scene(gltf_state)
			if gen is Node3D:
				return gen as Node3D
			if gen != null:
				gen.queue_free()

	push_warning("CarController: Failed to instantiate car model (%s); falling back to BodyVisuals." % car_model_path)
	return null


func _collect_car_meshes(root: Node) -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child: Node in node.get_children():
			stack.append(child)
		if node is MeshInstance3D:
			var mesh_inst: MeshInstance3D = node as MeshInstance3D
			if mesh_inst.mesh == null:
				continue
			var lower_name: String = mesh_inst.name.to_lower()
			if lower_name.contains("ground") or lower_name.contains("backdrop") or lower_name.contains("shadow_plane"):
				mesh_inst.visible = false
				continue
			result.append(mesh_inst)
	return result


func _get_rel_transform(node: Node3D, ancestor: Node3D) -> Transform3D:
	var xform: Transform3D = Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != ancestor:
		if cur is Node3D:
			xform = (cur as Node3D).transform * xform
		cur = cur.get_parent()
	return xform


func _compute_relative_aabb(space_node: Node3D, meshes: Array[MeshInstance3D]) -> AABB:
	var has_bounds: bool = false
	var combined: AABB = AABB()
	for mesh_inst: MeshInstance3D in meshes:
		if not mesh_inst.visible:
			continue
		var rel_xform: Transform3D = _get_rel_transform(mesh_inst, space_node)
		var local_aabb: AABB = mesh_inst.mesh.get_aabb()
		var world_aabb: AABB = rel_xform * local_aabb
		if not has_bounds:
			combined = world_aabb
			has_bounds = true
		else:
			combined = combined.merge(world_aabb)
	return combined


func _is_model_facing_backward(space_node: Node3D, meshes: Array[MeshInstance3D]) -> bool:
	var front_z_sum: float = 0.0
	var front_count: int = 0
	var rear_z_sum: float = 0.0
	var rear_count: int = 0

	for mesh_inst: MeshInstance3D in meshes:
		var sig: String = _get_mesh_signature(mesh_inst)
		var center_z: float = (_get_rel_transform(mesh_inst, space_node) * mesh_inst.mesh.get_aabb()).get_center().z
		if (
			sig.contains("headlight")
			or sig.contains("hl ")
			or sig.contains("ll shell")
			or sig.contains("glass.front")
			or sig.contains("3dwheel front")
			or sig.contains("front l")
			or sig.contains("front r")
			or sig.contains("brake_fl")
			or sig.contains("brake_fr")
			or sig.contains("light_glass")
			or sig.contains("glassclear")
		):
			front_z_sum += center_z
			front_count += 1
		elif (
			sig.contains("rearlight")
			or sig.contains("taillight")
			or sig.contains("redglass")
			or sig.contains("red_glass")
			or sig.contains("glassred")
			or sig.contains("glassback")
			or sig.contains("3dwheel rear")
			or sig.contains("rear l")
			or sig.contains("rear r")
			or sig.contains("brake_rl")
			or sig.contains("brake_rr")
			or sig.contains("rearkit")
		):
			rear_z_sum += center_z
			rear_count += 1

	if front_count > 0 and rear_count > 0:
		return (front_z_sum / float(front_count)) < (rear_z_sum / float(rear_count))
	return false


func _get_mesh_signature(mesh_inst: MeshInstance3D) -> String:
	var parts: PackedStringArray = []
	var cur: Node = mesh_inst
	while cur != null and cur.name != "ImportedModelRoot":
		parts.append(cur.name.to_lower())
		cur = cur.get_parent()
	if mesh_inst.mesh != null:
		for s: int in range(mesh_inst.mesh.get_surface_count()):
			var mat: Material = mesh_inst.get_active_material(s)
			if mat != null:
				parts.append(mat.resource_name.to_lower())
	return " ".join(parts)


func _bind_model_wheels_to_physics(
	visual_mesh: Node3D,
	model_root_inst: Node3D,
	all_meshes: Array[MeshInstance3D]
) -> void:
	_wheel_followers.clear()
	_caliper_followers.clear()
	front_brake_disc_mat = null
	rear_brake_disc_mat = null
	var wheel_keywords: Array[String] = ["wheel", "tire", "rim", "brake", "brembo", "caliper", "calliper", "rotor", "disc", "disk", "hub"]
	var wheel_exclude: Array[String] = ["steering", "interior", "cockpit", "dash", "seat", "flywheel", "engine", "grille"]
	var quad_meshes: Dictionary = {
		"FL": [] as Array[MeshInstance3D],
		"FR": [] as Array[MeshInstance3D],
		"RL": [] as Array[MeshInstance3D],
		"RR": [] as Array[MeshInstance3D]
	}

	for mesh_inst: MeshInstance3D in all_meshes:
		var sig: String = _get_mesh_signature(mesh_inst)
		var is_excluded: bool = false
		for ex: String in wheel_exclude:
			if sig.contains(ex):
				is_excluded = true
				break
		if is_excluded:
			continue
		var is_wheel_part: bool = false
		for kw: String in wheel_keywords:
			if sig.contains(kw):
				is_wheel_part = true
				break
		if not is_wheel_part:
			continue

		var rel_aabb: AABB = _get_rel_transform(mesh_inst, visual_mesh) * mesh_inst.mesh.get_aabb()
		var c: Vector3 = rel_aabb.get_center()
		if absf(c.x) < 0.35:
			continue
		var key: String = ("F" if c.z >= 0.0 else "R") + ("L" if c.x >= 0.0 else "R")
		(quad_meshes[key] as Array[MeshInstance3D]).append(mesh_inst)

	var wheel_nodes: Dictionary = {
		"FL": _wheel_fl,
		"FR": _wheel_fr,
		"RL": _wheel_rl,
		"RR": _wheel_rr
	}

	for quad_key: String in ["FL", "FR", "RL", "RR"]:
		var meshes_in_quad: Array[MeshInstance3D] = quad_meshes[quad_key] as Array[MeshInstance3D]
		var wheel_node: VehicleWheel3D = wheel_nodes[quad_key] as VehicleWheel3D
		if meshes_in_quad.is_empty() or wheel_node == null:
			continue

		# Compute tire/rim bounds to determine exact wheel hub center & physical tire radius.
		var tire_aabb: AABB = AABB()
		var has_tire_aabb: bool = false
		for m: MeshInstance3D in meshes_in_quad:
			var sig: String = _get_mesh_signature(m)
			if (sig.contains("tire") or sig.contains("wheel") or sig.contains("rim")) and not (sig.contains("hub") or sig.contains("disk") or sig.contains("disc") or sig.contains("brake")):
				var b: AABB = _get_rel_transform(m, visual_mesh) * m.mesh.get_aabb()
				tire_aabb = b if not has_tire_aabb else tire_aabb.merge(b)
				has_tire_aabb = true
		if not has_tire_aabb:
			tire_aabb = _compute_relative_aabb(visual_mesh, meshes_in_quad)

		var hub_center: Vector3 = tire_aabb.get_center()
		var tire_radius: float = clampf(tire_aabb.size.y * 0.5, 0.24, 0.42)

		for placeholder_name: String in ["TireMesh", "RimMesh"]:
			var ph: Node3D = wheel_node.get_node_or_null(placeholder_name) as Node3D
			if ph != null:
				ph.visible = false

		var wheel_slot: Node3D = visual_mesh.get_node_or_null("WheelGLBSlot_" + quad_key) as Node3D
		if wheel_slot == null:
			wheel_slot = Node3D.new()
			wheel_slot.name = "WheelGLBSlot_" + quad_key
			visual_mesh.add_child(wheel_slot)

		# Update VehicleWheel3D radius, travel, and ride-height Y in-place (preserving VehicleBody3D's
		# registered axle X/Z so Jolt suspension never detaches on runtime car swaps).
		wheel_node.wheel_radius = tire_radius
		wheel_node.wheel_rest_length = suspension_travel_m
		wheel_node.position.y = tire_radius - 0.055

		wheel_slot.position = Vector3(hub_center.x, wheel_node.position.y + 0.040, hub_center.z)
		_wheel_followers.append({
			"node": wheel_slot,
			"wheel": wheel_node,
			"steers": quad_key.begins_with("F"),
			"roll": 0.0,
			"hub_x": hub_center.x,
			"hub_z": hub_center.z
		})

		var caliper_mount: Node3D = Node3D.new()
		caliper_mount.name = "CaliperMount_" + quad_key
		caliper_mount.position = Vector3(hub_center.x, wheel_node.position.y + 0.040, hub_center.z)
		visual_mesh.add_child(caliper_mount)
		_caliper_followers.append({
			"node": caliper_mount,
			"wheel": wheel_node,
			"steers": quad_key.begins_with("F"),
			"hub_x": hub_center.x,
			"hub_z": hub_center.z
		})

		# Keep spinning tires/rims/discs strictly centered at (0,0,0) inside WheelGLBSlot
		# so they rotate purely around their own hub axis without eccentric wobble.
		for src_mesh: MeshInstance3D in meshes_in_quad:
			var sig: String = _get_mesh_signature(src_mesh)
			var is_caliper: bool = (sig.contains("brake") or sig.contains("brembo") or sig.contains("caliper") or sig.contains("calliper")) and not (sig.contains("disc") or sig.contains("disk") or sig.contains("rotor") or sig.contains("hub"))
			var rel_xform: Transform3D = _get_rel_transform(src_mesh, visual_mesh)
			var clone_mesh: MeshInstance3D = MeshInstance3D.new()
			clone_mesh.name = src_mesh.name + "_" + quad_key
			clone_mesh.mesh = src_mesh.mesh
			var is_front_quad: bool = quad_key.begins_with("F")
			for s: int in range(src_mesh.mesh.get_surface_count()):
				var orig_mat: Material = src_mesh.get_active_material(s)
				var mat_name: String = orig_mat.resource_name.to_lower() if orig_mat != null else ""
				var is_friction_rotor: bool = (mat_name == "brakedisc1") or ((mat_name.contains("brakedisc") or mat_name.contains("rotor") or mat_name.contains("tire_disk")) and not mat_name.contains("disc2"))
				if is_friction_rotor:
					var rotor_mat: StandardMaterial3D = front_brake_disc_mat if is_front_quad else rear_brake_disc_mat
					if rotor_mat == null:
						rotor_mat = _create_glowing_rotor_material(orig_mat)
						if is_front_quad:
							front_brake_disc_mat = rotor_mat
						else:
							rear_brake_disc_mat = rotor_mat
					clone_mesh.set_surface_override_material(s, rotor_mat)
				else:
					clone_mesh.set_surface_override_material(s, orig_mat)
			clone_mesh.transform = Transform3D(rel_xform.basis, rel_xform.origin - hub_center)

			if is_caliper:
				caliper_mount.add_child(clone_mesh)
			else:
				wheel_slot.add_child(clone_mesh)
			src_mesh.visible = false

	# Imported hubs can shift the wheelbase; restore the intended static weight split.
	_anchor_com_to_wheelbase()


func _create_glowing_rotor_material(orig_mat: Material) -> StandardMaterial3D:
	var mat: StandardMaterial3D
	if orig_mat is StandardMaterial3D:
		mat = (orig_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
	else:
		mat = StandardMaterial3D.new()
		mat.albedo_color = Color(0.46, 0.46, 0.46, 1.0)
		mat.metallic = 0.85
		mat.roughness = 0.35
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.22, 0.02, 1.0)
	mat.emission_energy_multiplier = 0.0
	return mat


func _apply_custom_shaders_to_model(
	visual_mesh: Node3D,
	all_meshes: Array[MeshInstance3D],
	car_aabb: AABB
) -> void:
	_headlight_materials.clear()
	_taillight_materials.clear()

	var clearcoat_shader: Shader = load("res://shaders/car_clearcoat.gdshader") as Shader
	var refractor_shader: Shader = load("res://shaders/headlight_refractor.gdshader") as Shader
	if clearcoat_shader == null or refractor_shader == null:
		return

	var preset: Dictionary = GameSettings.get_paint_preset(GameSettings.player_paint_index)
	var paint_mat: ShaderMaterial = ShaderMaterial.new()
	paint_mat.shader = clearcoat_shader
	paint_mat.set_shader_parameter("base_albedo", preset["base"] as Color)
	paint_mat.set_shader_parameter("pearl_shift_color", preset["pearl"] as Color)
	paint_mat.set_shader_parameter("metallic_value", 0.65)
	paint_mat.set_shader_parameter("base_roughness", 0.18)
	paint_mat.set_shader_parameter("specular_level", 0.65)
	paint_mat.set_shader_parameter("clearcoat_level", 1.0)
	paint_mat.set_shader_parameter("clearcoat_roughness_value", 0.04)
	_paint_mat = paint_mat

	var headlight_mat: ShaderMaterial = ShaderMaterial.new()
	headlight_mat.shader = refractor_shader
	headlight_mat.set_shader_parameter("lens_tint", Color(0.86, 0.88, 0.90, 1.0))
	headlight_mat.set_shader_parameter("housing_chrome_color", Color(0.06, 0.065, 0.078, 1.0))
	headlight_mat.set_shader_parameter("bulb_emission_color", Color(1.0, 0.941, 0.761, 1.0))
	headlight_mat.set_shader_parameter("flute_rib_count", 40.0)
	headlight_mat.set_shader_parameter("flute_normal_strength", 0.94)
	headlight_mat.set_shader_parameter("emission_energy", headlight_lens_emission)
	_headlight_materials.append(headlight_mat)

	var taillight_mat: ShaderMaterial = ShaderMaterial.new()
	taillight_mat.shader = refractor_shader
	taillight_mat.set_shader_parameter("lens_tint", Color(0.45, 0.03, 0.04, 1.0))
	taillight_mat.set_shader_parameter("housing_chrome_color", Color(0.08, 0.012, 0.012, 1.0))
	taillight_mat.set_shader_parameter("bulb_emission_color", Color(1.0, 0.14, 0.05, 1.0))
	taillight_mat.set_shader_parameter("flute_rib_count", 44.0)
	taillight_mat.set_shader_parameter("horizontal_cell_count", 3.0)
	taillight_mat.set_shader_parameter("flute_normal_strength", 0.90)
	taillight_mat.set_shader_parameter("emission_energy", taillight_running_emission)
	_taillight_materials.append(taillight_mat)

	var hl_y_sum: float = 0.0
	var hl_count: int = 0
	var excluded_body_tokens: Array[String] = [
		"black", "carbon", "glass", "window", "mirror", "grid", "logo",
		"trim", "rubber", "chrome", "plastic", "interior", "leather", "alcantara", "dial", "cockpit"
	]

	for mesh_inst: MeshInstance3D in all_meshes:
		if not mesh_inst.visible or mesh_inst.mesh == null:
			continue
		var node_sig: String = _get_mesh_signature(mesh_inst)
		var rel_box: AABB = _get_rel_transform(mesh_inst, visual_mesh) * mesh_inst.mesh.get_aabb()
		var is_front: bool = rel_box.get_center().z >= 0.0
		for s: int in range(mesh_inst.mesh.get_surface_count()):
			var orig_mat: Material = mesh_inst.get_active_material(s)
			var mat_name: String = orig_mat.resource_name.to_lower() if orig_mat != null else ""
			var is_generic_light: bool = (mat_name == "lights" or mat_name.contains("lighta") or mat_name.contains("mat_lights"))

			if (
				mat_name == "headlight"
				or mat_name == "ll shell"
				or mat_name == "hl inside"
				or (mat_name.contains("headlight") and not mat_name.contains("glass"))
				or mat_name == "light_glass"
				or (mat_name == "glassclear" and is_front)
				or (is_generic_light and is_front)
			):
				mesh_inst.set_surface_override_material(s, headlight_mat)
				hl_y_sum += rel_box.get_center().y
				hl_count += 1
			elif (
				mat_name.contains("rearlight")
				or node_sig.contains("rearlight")
				or node_sig.contains("redglass")
				or mat_name == "red_glass"
				or mat_name == "glassred"
				or (is_generic_light and not is_front)
			):
				mesh_inst.set_surface_override_material(s, taillight_mat)
			elif (
				mat_name == "paint"
				or (mat_name.contains("carpaint") and not mat_name.contains("nero"))
				or mat_name.contains("paint_material")
				or mat_name.contains("body_paint")
				or mat_name.contains("car_paint")
			):
				if preserve_livery and orig_mat is StandardMaterial3D and (orig_mat as StandardMaterial3D).albedo_texture != null:
					var liv: StandardMaterial3D = (orig_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
					liv.clearcoat_enabled = true
					liv.clearcoat = 1.0
					liv.clearcoat_roughness = 0.05
					_livery_materials.append(liv)
					mesh_inst.set_surface_override_material(s, liv)
				else:
					mesh_inst.set_surface_override_material(s, paint_mat)
			elif node_sig.contains("body"):
				var is_trim: bool = false
				for tok: String in excluded_body_tokens:
					if mat_name.contains(tok):
						is_trim = true
						break
				if not is_trim and mat_name != "":
					mesh_inst.set_surface_override_material(s, paint_mat)

	# Align front SpotLight3D beams cleanly ahead of the Ferrari F40 nose, pitched -5 deg down onto asphalt.
	var beam_y: float = (hl_y_sum / float(hl_count)) if hl_count > 0 else 0.44
	var beam_z: float = car_aabb.end.z + 0.05
	var beam_x: float = car_aabb.size.x * 0.29
	var down_fwd: Vector3 = Vector3(0.0, -0.09, 1.0).normalized()
	var beam_basis: Basis = Basis.looking_at(down_fwd, Vector3.UP)
	if _spot_left != null:
		_spot_left.position = Vector3(beam_x, beam_y, beam_z)
		_spot_left.basis = beam_basis
		_spot_left.spot_range = 105.0
		_spot_left.spot_angle = 40.0
	if _spot_right != null:
		_spot_right.position = Vector3(-beam_x, beam_y, beam_z)
		_spot_right.basis = beam_basis
		_spot_right.spot_range = 105.0
		_spot_right.spot_angle = 40.0
