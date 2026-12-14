extends AudioStreamPlayer
class_name EngineAudio

## Procedural twin-turbo flat-plane V8 audio synthesizer (Ferrari F40 inspired).
## Synthesizes multi-harmonic engine firing orders, boost-proportional turbo whine,
## blow-off valve flutter/psshh on throttle lift, high-RPM upshift exhaust backfire
## crackles, and speed-dependent wind + wide-tire roar above 120 km/h using
## AudioStreamGenerator with zero external audio assets.

const CarControllerScript = preload("res://scripts/car_controller.gd")
const GameSettings = preload("res://scripts/game_settings.gd")
const MAX_BACKFIRE_SLOTS: int = 6
const MAX_CHUNK_FRAMES: int = 1024

@export var target_car_path: NodePath = NodePath("..")

@export_group("Generator Settings")
@export var mix_rate_hz: float = 22050.0
@export var buffer_length_sec: float = 0.12

@export_group("Mix Gains")
@export var master_gain: float = 0.72
@export var engine_gain: float = 0.58
@export var turbo_gain: float = 0.16
@export var bov_gain: float = 0.34
@export var backfire_gain: float = 0.55
@export var wind_tire_gain: float = 0.28
@export var tire_screech_gain: float = 0.22

var _car: CarControllerScript = null
var _track: Node = null
var _in_tunnel_blend: float = 0.0
var _tunnel_check_timer: float = 0.0
var _screech_phase: float = 0.0
var _screech_lp: float = 0.0
var _impact_env: float = 0.0
var _impact_phase: float = 0.0
var _impact_cooldown: float = 0.0
var _nos_s: float = 0.0
var _playback: AudioStreamGeneratorPlayback = null
var _frame_buf: PackedVector2Array = PackedVector2Array()

# Smoothed telemetry (current and previous frame for per-sample interpolation).
var _rpm_s: float = 950.0
var _load_s: float = 0.0
var _boost_s: float = 0.0
var _speed_s: float = 0.0
var _slip_s: float = 0.0

var _prev_rpm_s: float = 950.0
var _prev_load_s: float = 0.0
var _prev_boost_s: float = 0.0
var _prev_speed_s: float = 0.0

# Event detection states.
var _prev_throttle: float = 0.0
var _boost_peak_hold: float = 0.0
var _bov_cooldown: float = 0.0
var _overrun_cooldown: float = 0.0

# Oscillator phases.
var _crank_phase: float = 0.0
var _turbo_phase_l: float = 0.0
var _turbo_phase_r: float = 0.0
var _bov_flutter_phase: float = 0.0
var _ev_phase: float = 0.0
var _gbox_phase: float = 0.0
var _audio_profile: String = "V8_FLAT_TT"
var _idle_rpm: float = 950.0
var _redline_rpm: float = 7750.0
var _has_turbo: bool = true
var _is_hybrid: bool = false

# Filter & noise states.
var _rng_state: int = 0x5A17C0DE
var _cam_jitter_lp: float = 0.0
var _exhaust_lp_l: float = 0.0
var _exhaust_lp_r: float = 0.0
var _turbo_hiss_lp: float = 0.0
var _turbo_hiss_hp_prev: float = 0.0
var _bov_lp: float = 0.0
var _bov_hp_prev: float = 0.0
var _wind_lp_l: float = 0.0
var _wind_lp_r: float = 0.0
var _wind_hp_l: float = 0.0
var _wind_hp_r: float = 0.0
var _tire_lp: float = 0.0
var _pop_noise_lp: float = 0.0
var _pop_noise_hp_prev: float = 0.0

# Blow-off valve envelope state.
var _bov_env: float = 0.0
var _bov_age: float = 0.0
var _bov_duration: float = 0.45
var _bov_intensity: float = 0.0

# Fixed-slot backfire crackle pool (zero per-sample allocations).
var _pop_active: PackedByteArray = PackedByteArray()
var _pop_delay: PackedFloat32Array = PackedFloat32Array()
var _pop_age: PackedFloat32Array = PackedFloat32Array()
var _pop_dur: PackedFloat32Array = PackedFloat32Array()
var _pop_amp: PackedFloat32Array = PackedFloat32Array()
var _pop_pan: PackedFloat32Array = PackedFloat32Array()
var _pop_phase: PackedFloat32Array = PackedFloat32Array()


func _ready() -> void:
	if Engine.is_editor_hint():
		return

	_init_pop_pool()

	_car = get_node_or_null(target_car_path) as CarControllerScript
	if _car == null and get_parent() is CarControllerScript:
		_car = get_parent() as CarControllerScript

	if _car != null:
		_rpm_s = _car.current_rpm
		_prev_rpm_s = _rpm_s
		if _car.has_signal("upshift_triggered"):
			_car.upshift_triggered.connect(_on_upshift_triggered)
		if _car.has_signal("body_entered"):
			_car.body_entered.connect(_on_car_impact)

	var gen: AudioStreamGenerator = AudioStreamGenerator.new()
	gen.mix_rate = mix_rate_hz
	gen.buffer_length = maxf(buffer_length_sec, 0.14) if OS.has_feature("web") else buffer_length_sec
	stream = gen

	# In headless/Dummy audio mode, skip starting AudioServer playback so
	# AudioDriverDummy does not hold an AudioStreamGeneratorPlayback past exit.
	if AudioServer.get_driver_name() != "Dummy":
		play()
		_playback = get_stream_playback() as AudioStreamGeneratorPlayback


func _exit_tree() -> void:
	if _car != null and is_instance_valid(_car):
		if _car.has_signal("upshift_triggered") and _car.upshift_triggered.is_connected(_on_upshift_triggered):
			_car.upshift_triggered.disconnect(_on_upshift_triggered)
		if _car.has_signal("body_entered") and _car.body_entered.is_connected(_on_car_impact):
			_car.body_entered.disconnect(_on_car_impact)
	stop()
	_playback = null
	stream = null
	_car = null


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or delta <= 0.0:
		return

	if _playback == null and playing:
		_playback = get_stream_playback() as AudioStreamGeneratorPlayback

	_update_telemetry_and_events(delta)
	_fill_audio_buffer()


func _update_telemetry_and_events(delta: float) -> void:
	_prev_rpm_s = _rpm_s
	_prev_load_s = _load_s
	_prev_boost_s = _boost_s
	_prev_speed_s = _speed_s

	if _car == null:
		return

	var target_rpm: float = clampf(_car.current_rpm, 650.0, 8600.0)
	var target_load: float = clampf(_car.current_throttle, 0.0, 1.0)
	if _car.is_shifting:
		target_load = 0.05
	_audio_profile = _car.audio_profile
	_idle_rpm = _car.idle_rpm
	_redline_rpm = _car.redline_rpm
	_has_turbo = _car.max_boost_bar > 0.01
	_is_hybrid = _car.electric_torque_nm > 0.0
	var max_b: float = maxf(_car.max_boost_bar, 0.25)
	var target_boost: float = clampf(_car.current_boost_bar / max_b, 0.0, 1.25) if _has_turbo else 0.0
	var target_speed: float = maxf(_car.current_speed_kmh, 0.0)
	var target_slip: float = absf(_car.slip_angle_rad)

	var fast_alpha: float = 1.0 - exp(-28.0 * delta)
	var med_alpha: float = 1.0 - exp(-16.0 * delta)
	_rpm_s = lerpf(_rpm_s, target_rpm, fast_alpha)
	_load_s = lerpf(_load_s, target_load, fast_alpha)
	_boost_s = lerpf(_boost_s, target_boost, med_alpha)
	_speed_s = lerpf(_speed_s, target_speed, med_alpha)
	_slip_s = lerpf(_slip_s, target_slip, med_alpha)
	_nos_s = lerpf(_nos_s, 1.0 if _car.is_nos_active else 0.0, fast_alpha)
	_impact_cooldown = maxf(0.0, _impact_cooldown - delta)

	_tunnel_check_timer -= delta
	if _tunnel_check_timer <= 0.0:
		_tunnel_check_timer = 0.12
		if _track == null and _car.get_parent() != null:
			_track = _car.get_parent().get_node_or_null("TrackShutoku")
		var in_tun: bool = false
		if _track != null and _track.has_method("project_world_position_to_track"):
			var proj: Dictionary = _track.call("project_world_position_to_track", _car.global_position)
			if not proj.is_empty():
				in_tun = bool(proj["in_tunnel"])
		_in_tunnel_blend = move_toward(_in_tunnel_blend, 1.0 if in_tun else 0.0, 0.35)

	# Track peak boost across short release windows so BOV & backfire detect pre-lift boost.
	if target_boost > _boost_peak_hold:
		_boost_peak_hold = target_boost
	else:
		_boost_peak_hold = maxf(target_boost, _boost_peak_hold - 2.6 * delta)

	_bov_cooldown = maxf(0.0, _bov_cooldown - delta)
	_overrun_cooldown = maxf(0.0, _overrun_cooldown - delta)

	var raw_throttle: float = _car.current_throttle
	var lifted_off: bool = _prev_throttle > 0.32 and raw_throttle < 0.16
	if _has_turbo and lifted_off and _boost_peak_hold > 0.28 and _bov_cooldown <= 0.0:
		_trigger_bov(clampf(_boost_peak_hold, 0.30, 1.15))
	var overrun_thresh: float = _redline_rpm * 0.67
	if lifted_off and target_rpm > overrun_thresh and _overrun_cooldown <= 0.0:
		var overrun_intensity: float = clampf((target_rpm - overrun_thresh * 0.92) / 3000.0, 0.25, 0.85)
		_spawn_pop_cluster(2, overrun_intensity)
		_overrun_cooldown = 0.45

	_prev_throttle = raw_throttle


func _on_upshift_triggered(pre_shift_rpm: float, pre_shift_boost: float) -> void:
	var max_b: float = maxf(_car.max_boost_bar, 0.25) if _car != null else 1.25
	var boost_norm: float = clampf(maxf(pre_shift_boost / max_b, _boost_peak_hold), 0.0, 1.2)

	if boost_norm > 0.32 and _bov_cooldown <= 0.0:
		_trigger_bov(clampf(boost_norm * 0.95, 0.35, 1.15))

	if pre_shift_rpm >= 5200.0:
		var rpm_intensity: float = clampf((pre_shift_rpm - 4900.0) / 2850.0, 0.35, 1.0)
		var intensity: float = clampf(rpm_intensity * (0.65 + 0.45 * boost_norm), 0.35, 1.2)
		var pop_count: int = 3 if pre_shift_rpm > 6400.0 else 2
		_spawn_pop_cluster(pop_count, intensity)


func _trigger_bov(intensity: float) -> void:
	_bov_intensity = clampf(intensity, 0.25, 1.2)
	_bov_env = 1.0
	_bov_age = 0.0
	_bov_duration = lerpf(0.36, 0.56, clampf(intensity, 0.0, 1.0))
	_bov_flutter_phase = 0.0
	_bov_cooldown = 0.18


func _spawn_pop_cluster(count: int, intensity: float) -> void:
	var delay_accum: float = 0.0
	for i: int in range(count):
		var slot: int = _find_free_pop_slot()
		if slot < 0:
			return
		var falloff: float = pow(0.76, float(i))
		_pop_active[slot] = 1
		_pop_delay[slot] = delay_accum
		_pop_age[slot] = 0.0
		_pop_dur[slot] = lerpf(0.024, 0.044, _rand_unit() * 0.5 + 0.5)
		_pop_amp[slot] = intensity * falloff * lerpf(0.75, 1.15, _rand_unit() * 0.5 + 0.5)
		_pop_pan[slot] = clampf(_rand_unit() * 0.45, -0.5, 0.5)
		_pop_phase[slot] = 0.0
		delay_accum += lerpf(0.032, 0.068, _rand_unit() * 0.5 + 0.5)


func _find_free_pop_slot() -> int:
	for i: int in range(MAX_BACKFIRE_SLOTS):
		if _pop_active[i] == 0:
			return i
	return 0


func _init_pop_pool() -> void:
	_pop_active.resize(MAX_BACKFIRE_SLOTS)
	_pop_delay.resize(MAX_BACKFIRE_SLOTS)
	_pop_age.resize(MAX_BACKFIRE_SLOTS)
	_pop_dur.resize(MAX_BACKFIRE_SLOTS)
	_pop_amp.resize(MAX_BACKFIRE_SLOTS)
	_pop_pan.resize(MAX_BACKFIRE_SLOTS)
	_pop_phase.resize(MAX_BACKFIRE_SLOTS)
	for i: int in range(MAX_BACKFIRE_SLOTS):
		_pop_active[i] = 0


func _fill_audio_buffer() -> void:
	if _playback == null:
		return

	var avail: int = _playback.get_frames_available()
	if avail <= 0:
		return

	var frames_to_fill: int = mini(avail, MAX_CHUNK_FRAMES)
	if _frame_buf.size() != frames_to_fill:
		_frame_buf.resize(frames_to_fill)

	var sr: float = mix_rate_hz
	var dt: float = 1.0 / sr
	var nyquist_guard: float = sr * 0.42
	var inv_n: float = 1.0 / float(maxi(frames_to_fill, 1))

	for i: int in range(frames_to_fill):
		var frac: float = float(i) * inv_n
		var rpm: float = lerpf(_prev_rpm_s, _rpm_s, frac)
		var load_val: float = lerpf(_prev_load_s, _load_s, frac)
		var boost_norm: float = lerpf(_prev_boost_s, _boost_s, frac)
		var speed_kmh: float = lerpf(_prev_speed_s, _speed_s, frac)

		var rpm_norm: float = clampf((rpm - _idle_rpm) / maxf(_redline_rpm - _idle_rpm, 1000.0), 0.0, 1.0)
		var crank_hz: float = rpm / 60.0
		_crank_phase = wrapf(_crank_phase + crank_hz * dt, 0.0, 1.0)

		var white: float = _rand_unit()

		# --- 1. Multi-Harmonic Engine Synthesis (V8 / V12 / I6 / GT3) ---
		_cam_jitter_lp += 0.015 * (white - _cam_jitter_lp)
		var idle_lope: float = lerpf(0.08, 0.022, rpm_norm)
		var amp_mod: float = 1.0 + _cam_jitter_lp * idle_lope

		var eng_raw_l: float = 0.0
		var eng_raw_r: float = 0.0
		if _audio_profile == "V12_NA":
			var f3: float = crank_hz * 3.0
			var v3: float = sin(TAU * wrapf(_crank_phase * 3.0, 0.0, 1.0))
			var v6: float = sin(TAU * wrapf(_crank_phase * 6.0, 0.0, 1.0))
			var v9_l: float = sin(TAU * wrapf(_crank_phase * 9.0, 0.0, 1.0)) * _aa_rolloff(f3 * 3.0, nyquist_guard)
			var v9_r: float = sin(TAU * wrapf(_crank_phase * 9.0 + 0.03, 0.0, 1.0)) * _aa_rolloff(f3 * 3.0, nyquist_guard)
			var v12_l: float = sin(TAU * wrapf(_crank_phase * 12.0, 0.0, 1.0)) * _aa_rolloff(f3 * 4.0, nyquist_guard)
			var v12_r: float = sin(TAU * wrapf(_crank_phase * 12.0 - 0.035, 0.0, 1.0)) * _aa_rolloff(f3 * 4.0, nyquist_guard)
			var v18: float = sin(TAU * wrapf(_crank_phase * 18.0, 0.0, 1.0)) * _aa_rolloff(f3 * 6.0, nyquist_guard)
			var sig_l: float = v3 * 0.34 + v6 * (0.58 + 0.22 * load_val) + v9_l * (0.28 + 0.26 * rpm_norm) + v12_l * (0.18 + 0.32 * rpm_norm) + v18 * (0.06 + 0.18 * rpm_norm) * load_val
			var sig_r: float = v3 * 0.34 + v6 * (0.58 + 0.22 * load_val) + v9_r * (0.28 + 0.26 * rpm_norm) + v12_r * (0.18 + 0.32 * rpm_norm) + v18 * (0.06 + 0.18 * rpm_norm) * load_val
			eng_raw_l = sig_l * 0.42 * amp_mod
			eng_raw_r = sig_r * 0.42 * amp_mod
		elif _audio_profile == "I6_TURBO" or _audio_profile == "I6_GT3_RACE":
			var f3: float = crank_hz * 3.0
			var i15: float = sin(TAU * wrapf(_crank_phase * 1.5, 0.0, 1.0))
			var i3: float = sin(TAU * wrapf(_crank_phase * 3.0, 0.0, 1.0))
			var i45: float = sin(TAU * wrapf(_crank_phase * 4.5, 0.0, 1.0))
			var i6_l: float = sin(TAU * wrapf(_crank_phase * 6.0, 0.0, 1.0))
			var i6_r: float = sin(TAU * wrapf(_crank_phase * 6.0 + 0.03, 0.0, 1.0))
			var i9_l: float = sin(TAU * wrapf(_crank_phase * 9.0, 0.0, 1.0)) * _aa_rolloff(f3 * 3.0, nyquist_guard)
			var i9_r: float = sin(TAU * wrapf(_crank_phase * 9.0 - 0.035, 0.0, 1.0)) * _aa_rolloff(f3 * 3.0, nyquist_guard)
			var i12: float = sin(TAU * wrapf(_crank_phase * 12.0, 0.0, 1.0)) * _aa_rolloff(f3 * 4.0, nyquist_guard)
			var grit: float = 1.15 if _audio_profile == "I6_GT3_RACE" else 1.0
			var sig_l: float = (i15 * 0.26 + i3 * (0.64 + 0.22 * load_val) + i45 * 0.20 + i6_l * (0.34 + 0.30 * rpm_norm) + i9_l * (0.14 + 0.24 * rpm_norm) + i12 * (0.06 + 0.16 * rpm_norm) * load_val) * grit
			var sig_r: float = (i15 * 0.26 + i3 * (0.64 + 0.22 * load_val) + i45 * 0.20 + i6_r * (0.34 + 0.30 * rpm_norm) + i9_r * (0.14 + 0.24 * rpm_norm) + i12 * (0.06 + 0.16 * rpm_norm) * load_val) * grit
			eng_raw_l = sig_l * 0.42 * amp_mod
			eng_raw_r = sig_r * 0.42 * amp_mod
		else:
			var f4: float = crank_hz * 4.0
			var h2: float = sin(TAU * wrapf(_crank_phase * 2.0, 0.0, 1.0))
			var h4: float = sin(TAU * wrapf(_crank_phase * 4.0, 0.0, 1.0))
			var h6: float = sin(TAU * wrapf(_crank_phase * 6.0, 0.0, 1.0))
			var h8_l: float = sin(TAU * wrapf(_crank_phase * 8.0, 0.0, 1.0))
			var h8_r: float = sin(TAU * wrapf(_crank_phase * 8.0 + 0.035, 0.0, 1.0))
			var h12_l: float = sin(TAU * wrapf(_crank_phase * 12.0, 0.0, 1.0)) * _aa_rolloff(f4 * 3.0, nyquist_guard)
			var h12_r: float = sin(TAU * wrapf(_crank_phase * 12.0 - 0.04, 0.0, 1.0)) * _aa_rolloff(f4 * 3.0, nyquist_guard)
			var h16: float = sin(TAU * wrapf(_crank_phase * 16.0, 0.0, 1.0)) * _aa_rolloff(f4 * 4.0, nyquist_guard)

			var w2: float = 0.28 + 0.14 * load_val
			var w4: float = 0.62 + 0.22 * load_val
			var w6: float = 0.14 + 0.26 * load_val
			var w8: float = 0.26 + 0.34 * rpm_norm + 0.18 * load_val
			var w12: float = (0.10 + 0.28 * rpm_norm) * (0.45 + 0.55 * load_val)
			var w16: float = (0.04 + 0.16 * rpm_norm) * load_val

			eng_raw_l = (h2 * w2 + h4 * w4 + h6 * w6 + h8_l * w8 + h12_l * w12 + h16 * w16) * 0.42 * amp_mod
			eng_raw_r = (h2 * w2 + h4 * w4 + h6 * w6 + h8_r * w8 + h12_r * w12 + h16 * w16) * 0.42 * amp_mod

		# Asymmetric exhaust saturation & load-swept low-pass resonance.
		var sat_drive: float = 1.25 + load_val * 1.45 + rpm_norm * 0.65
		var eng_sat_l: float = tanh(eng_raw_l * sat_drive + 0.07 * eng_raw_l * eng_raw_l)
		var eng_sat_r: float = tanh(eng_raw_r * sat_drive + 0.07 * eng_raw_r * eng_raw_r)

		var exh_cutoff: float = clampf(440.0 + rpm_norm * 1950.0 + load_val * 1350.0, 350.0, nyquist_guard)
		var exh_alpha: float = clampf(1.0 - exp(-TAU * exh_cutoff * dt), 0.01, 0.98)
		_exhaust_lp_l += exh_alpha * (eng_sat_l - _exhaust_lp_l)
		_exhaust_lp_r += exh_alpha * (eng_sat_r - _exhaust_lp_r)

		var eng_level: float = engine_gain * (0.36 + 0.34 * rpm_norm + 0.35 * load_val)
		var out_l: float = _exhaust_lp_l * eng_level
		var out_r: float = _exhaust_lp_r * eng_level

		# --- 1b. Hybrid Electric Inverter Whine (SF90) & GT3 Straight-Cut Gearbox Whine ---
		if _is_hybrid and speed_kmh > 4.0:
			var ev_hz: float = clampf(420.0 + speed_kmh * 7.8, 420.0, 2600.0)
			_ev_phase = wrapf(_ev_phase + ev_hz * dt, 0.0, 1.0)
			var ev_amp: float = 0.045 * (0.35 + 0.65 * load_val) * clampf(speed_kmh / 35.0, 0.0, 1.0)
			var ev_sig: float = sin(TAU * _ev_phase) * ev_amp
			out_l += ev_sig
			out_r += ev_sig
		if _audio_profile == "I6_GT3_RACE" and speed_kmh > 10.0:
			var gbox_hz: float = clampf(700.0 + speed_kmh * 7.5, 700.0, 2800.0)
			_gbox_phase = wrapf(_gbox_phase + gbox_hz * dt, 0.0, 1.0)
			var gbox_amp: float = 0.055 * (0.4 + 0.6 * load_val) * clampf(speed_kmh / 60.0, 0.0, 1.0)
			var gbox_sig: float = (sin(TAU * _gbox_phase) * 0.75 + sin(TAU * wrapf(_gbox_phase * 2.0, 0.0, 1.0)) * 0.25) * gbox_amp
			out_l += gbox_sig
			out_r += gbox_sig

		# --- 2. Twin-Turbocharger Spool Whine (Boost-Proportional) ---
		if boost_norm > 0.01:
			var turbo_hz: float = clampf(1650.0 + boost_norm * 4550.0 + rpm_norm * 750.0, 900.0, nyquist_guard)
			_turbo_phase_l = wrapf(_turbo_phase_l + turbo_hz * dt, 0.0, 1.0)
			_turbo_phase_r = wrapf(_turbo_phase_r + turbo_hz * 1.016 * dt, 0.0, 1.0)

			var whine_l: float = sin(TAU * _turbo_phase_l) * 0.72 + sin(TAU * wrapf(_turbo_phase_l * 2.0, 0.0, 1.0)) * 0.28 * _aa_rolloff(turbo_hz * 2.0, nyquist_guard)
			var whine_r: float = sin(TAU * _turbo_phase_r) * 0.72 + sin(TAU * wrapf(_turbo_phase_r * 2.0, 0.0, 1.0)) * 0.28 * _aa_rolloff(turbo_hz * 2.0, nyquist_guard)

			# Subtle pressurized intake rush behind the impeller whine.
			var hiss_hp: float = white - _turbo_hiss_hp_prev
			_turbo_hiss_hp_prev = white
			_turbo_hiss_lp += 0.35 * (hiss_hp - _turbo_hiss_lp)

			var turbo_amp: float = turbo_gain * pow(boost_norm, 1.25)
			out_l += (whine_l * 0.75 + _turbo_hiss_lp * 0.28) * turbo_amp
			out_r += (whine_r * 0.75 - _turbo_hiss_lp * 0.28) * turbo_amp

		# --- 3. Blow-Off Valve Flutter / "Psshh" ---
		if _bov_env > 0.001:
			_bov_age += dt
			var bov_t: float = clampf(_bov_age / _bov_duration, 0.0, 1.0)
			_bov_env = exp(-bov_t * 4.4)
			if bov_t >= 1.0:
				_bov_env = 0.0

			var flutter_hz: float = lerpf(21.0, 10.5, bov_t)
			_bov_flutter_phase = wrapf(_bov_flutter_phase + flutter_hz * dt, 0.0, 1.0)
			var flutter_gate: float = 0.36 + 0.64 * (0.5 + 0.5 * sin(TAU * _bov_flutter_phase))

			var bov_cutoff: float = clampf(lerpf(5400.0, 1750.0, bov_t), 800.0, nyquist_guard)
			var bov_alpha: float = clampf(1.0 - exp(-TAU * bov_cutoff * dt), 0.02, 0.98)
			var bov_hp: float = white - _bov_hp_prev * 0.85
			_bov_hp_prev = white
			_bov_lp += bov_alpha * (bov_hp - _bov_lp)

			var bov_sig: float = _bov_lp * _bov_env * flutter_gate * _bov_intensity * bov_gain
			out_l += bov_sig * 0.92
			out_r += bov_sig * 1.04

		# --- 4. Exhaust Backfire Crackle Pops ---
		var pop_hp: float = white - _pop_noise_hp_prev * 0.78
		_pop_noise_hp_prev = white
		_pop_noise_lp += 0.32 * (pop_hp - _pop_noise_lp)

		for p: int in range(MAX_BACKFIRE_SLOTS):
			if _pop_active[p] == 0:
				continue
			if _pop_delay[p] > 0.0:
				_pop_delay[p] -= dt
				continue

			var age: float = _pop_age[p]
			var dur: float = _pop_dur[p]
			if age >= dur:
				_pop_active[p] = 0
				continue

			var u: float = age / dur
			var pop_env: float = minf(u * 14.0, 1.0) * exp(-u * 5.2)
			var thump_hz: float = lerpf(155.0, 52.0, u)
			_pop_phase[p] = wrapf(_pop_phase[p] + thump_hz * dt, 0.0, 1.0)
			var thump: float = sin(TAU * _pop_phase[p])
			var crackle: float = tanh(_pop_noise_lp * 2.4)
			var pop_sig: float = (thump * 0.55 + crackle * 0.85) * pop_env * _pop_amp[p] * backfire_gain

			var pan: float = _pop_pan[p]
			out_l += pop_sig * (1.0 - maxf(pan, 0.0) * 0.45)
			out_r += pop_sig * (1.0 + minf(pan, 0.0) * 0.45)
			_pop_age[p] = age + dt

		# --- 5. Speed-Dependent Wind & Tire Roar Above 120 km/h ---
		if speed_kmh > 120.0:
			var aero_norm: float = clampf((speed_kmh - 120.0) / 140.0, 0.0, 1.0)
			var aero_env: float = pow(aero_norm, 1.35)

			var n_l: float = white
			var n_r: float = _rand_unit()

			# Wind rush band-pass (~420 Hz to ~1450 Hz).
			var wind_hp_l: float = n_l - _wind_hp_l * 0.92
			_wind_hp_l = n_l
			_wind_lp_l += 0.22 * (wind_hp_l - _wind_lp_l)

			var wind_hp_r: float = n_r - _wind_hp_r * 0.92
			_wind_hp_r = n_r
			_wind_lp_r += 0.22 * (wind_hp_r - _wind_lp_r)

			# Low-frequency wide-tire asphalt roar (~120-320 Hz), boosted in high-speed slip.
			var tire_alpha: float = clampf(1.0 - exp(-TAU * (190.0 + aero_norm * 140.0) * dt), 0.01, 0.5)
			_tire_lp += tire_alpha * ((n_l + n_r) * 0.5 - _tire_lp)
			var slip_boost: float = 1.0 + clampf(_slip_s * 1.4, 0.0, 0.65)

			var wind_scale: float = wind_tire_gain * aero_env
			out_l += (_wind_lp_l * 0.55 + _tire_lp * 0.85 * slip_boost) * wind_scale
			out_r += (_wind_lp_r * 0.55 + _tire_lp * 0.85 * slip_boost) * wind_scale

		# --- 6. Lateral-Slip Tire Screech ---
		if speed_kmh > 25.0 and _slip_s > 0.14:
			var screech_env: float = clampf((_slip_s - 0.14) / 0.35, 0.0, 1.0) * clampf(speed_kmh / 90.0, 0.25, 1.0)
			var screech_hz: float = 920.0 + _slip_s * 420.0 + white * 95.0
			_screech_phase = wrapf(_screech_phase + screech_hz * dt, 0.0, 1.0)
			var raw_screech: float = (sin(TAU * _screech_phase) * 0.6 + sin(TAU * _screech_phase * 1.47) * 0.4) * (0.7 + 0.3 * white)
			_screech_lp += 0.35 * (raw_screech - _screech_lp)
			var screech_sig: float = _screech_lp * screech_env * tire_screech_gain
			out_l += screech_sig
			out_r += screech_sig

		# --- 7. NOS Intake Jet & Collision Impact Thud ---
		if _nos_s > 0.02:
			var nos_sig: float = (_turbo_hiss_lp * 1.4 + white * 0.25) * _nos_s * 0.28
			out_l += nos_sig
			out_r += nos_sig
		if _impact_env > 0.002:
			_impact_env *= exp(-12.0 * dt)
			_impact_phase = wrapf(_impact_phase + 78.0 * dt, 0.0, 1.0)
			var imp_sig: float = (sin(TAU * _impact_phase) * 0.7 + white * 0.5) * _impact_env * 0.65
			out_l += imp_sig
			out_r += imp_sig

		# Tunnel acoustic reflection boost (warm low-mid & spaciousness).
		var tun_boost: float = 1.0 + _in_tunnel_blend * 0.28
		var vol_scale: float = master_gain * 1.15 * tun_boost * GameSettings.master_volume
		# Master soft limiter.
		_frame_buf[i] = Vector2(
			tanh(out_l * vol_scale),
			tanh(out_r * vol_scale)
		)

	_playback.push_buffer(_frame_buf)


func _aa_rolloff(freq_hz: float, nyquist_guard: float) -> float:
	if freq_hz >= nyquist_guard:
		return 0.0
	var fade_start: float = nyquist_guard * 0.78
	if freq_hz <= fade_start:
		return 1.0
	return 1.0 - (freq_hz - fade_start) / (nyquist_guard - fade_start)


func _rand_unit() -> float:
	_rng_state = (_rng_state * 1664525 + 1013904223) & 0x7FFFFFFF
	return (float(_rng_state) / 1073741823.5) - 1.0


func _on_car_impact(_body: Node) -> void:
	if _car == null or _impact_cooldown > 0.0:
		return
	if _car.current_speed_kmh < 18.0:
		return
	_impact_cooldown = 0.22
	_impact_env = clampf(_car.current_speed_kmh / 140.0, 0.35, 1.0)
