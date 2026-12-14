@tool
extends Node
class_name TimeOfDayController

## Night / Day / Sunset / Dawn lighting and atmosphere controller for Shuto Expressway.
## Toggle live in-game with [T] or adjust `time_of_day` in the Main scene Inspector.

const GameSettings = preload("res://scripts/game_settings.gd")

enum TimePreset {
	NIGHT_02AM = 0,
	DAY_14PM = 1,
	SUNSET_18PM = 2,
	DAWN_0530AM = 3,
}

const PRESET_COUNT: int = 4

@export_enum("Night (02:00 AM)", "Day (14:00 PM)", "Sunset (18:00 PM)", "Dawn (05:30 AM)")
var time_of_day: int = TimePreset.NIGHT_02AM:
	set(value):
		time_of_day = clampi(value, 0, PRESET_COUNT - 1)
		if is_inside_tree():
			apply_time_of_day()
		if _initialized and not Engine.is_editor_hint():
			GameSettings.has_user_selection = true
			GameSettings.time_of_day = time_of_day

@export var world_env_path: NodePath = NodePath("../WorldEnvironment")
@export var track_path: NodePath = NodePath("../TrackShutoku")
@export var tokyo_env_path: NodePath = NodePath("../TokyoEnvironment")
@export var open_world_path: NodePath = NodePath("../TokyoOpenWorld")
@export var car_path: NodePath = NodePath("../PlayerCar")

var _initialized: bool = false


func _ready() -> void:
	if not Engine.is_editor_hint():
		_ensure_toggle_input()
		if GameSettings.has_user_selection:
			time_of_day = clampi(GameSettings.time_of_day, 0, PRESET_COUNT - 1)
	call_deferred("_complete_initialization")


func _complete_initialization() -> void:
	apply_time_of_day()
	_initialized = true


func _unhandled_input(event: InputEvent) -> void:
	if Engine.is_editor_hint():
		return
	if event.is_action_pressed("toggle_time_of_day"):
		var net: Node = get_node_or_null("/root/NetworkManager")
		if net != null and net.has_method("is_client") and net.call("is_client"):
			return
		time_of_day = (time_of_day + 1) % PRESET_COUNT
		GameSettings.has_user_selection = true
		GameSettings.time_of_day = time_of_day
		if net != null and net.has_method("is_host") and net.call("is_host"):
			net.call("host_update_lobby_settings", time_of_day, GameSettings.traffic_density)


func set_time_preset(preset: int) -> void:
	time_of_day = preset


func apply_time_of_day() -> void:
	var world_env: WorldEnvironment = get_node_or_null(world_env_path) as WorldEnvironment
	var track_node: Node = get_node_or_null(track_path)
	var tokyo_env: Node = get_node_or_null(tokyo_env_path)
	var open_world: Node = get_node_or_null(open_world_path)
	var car_node: Node = get_node_or_null(car_path)
	var sun_moon: DirectionalLight3D = null
	if track_node != null:
		sun_moon = track_node.get_node_or_null("MoonDirectionalLight") as DirectionalLight3D

	var env: Environment = world_env.environment if world_env != null else null
	var sky_mat: ProceduralSkyMaterial = null
	if env != null and env.sky != null:
		sky_mat = env.sky.sky_material as ProceduralSkyMaterial

	if env != null:
		env.tonemap_mode = Environment.TONE_MAPPER_AGX
		env.tonemap_white = 6.0
		env.ssr_enabled = false
		env.ssao_enabled = true
		env.ssao_radius = 1.10
		env.ssao_intensity = 1.95
		env.ssao_power = 1.40
		env.ssao_detail = 0.85
		env.ssao_light_affect = 0.14
		env.ssil_enabled = true
		env.ssil_radius = 3.5
		env.ssil_intensity = 0.85
		env.volumetric_fog_enabled = true
		env.volumetric_fog_length = 185.0
		env.adjustment_enabled = true
		env.adjustment_brightness = 1.0
		env.adjustment_contrast = 1.22
		env.adjustment_saturation = 1.02

	if sun_moon != null:
		sun_moon.shadow_enabled = true
		sun_moon.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		sun_moon.directional_shadow_max_distance = 180.0
		sun_moon.shadow_blur = 1.25

	match time_of_day:
		TimePreset.DAY_14PM:
			if sky_mat != null:
				sky_mat.sky_top_color = Color(0.18, 0.48, 0.86, 1.0)
				sky_mat.sky_horizon_color = Color(0.72, 0.84, 0.96, 1.0)
				sky_mat.sky_curve = 0.16
				sky_mat.sky_energy_multiplier = 1.20
				sky_mat.ground_bottom_color = Color(0.18, 0.24, 0.16, 1.0)
				sky_mat.ground_horizon_color = Color(0.54, 0.62, 0.66, 1.0)
			if env != null:
				# Neutral-warm daylight ambient prevents royal-blue cast on shadowed village walls & inside tunnels!
				env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
				env.ambient_light_color = Color(0.54, 0.55, 0.58, 1.0)
				env.ambient_light_sky_contribution = 0.34
				env.ambient_light_energy = 0.70
				env.tonemap_exposure = 1.00
				env.adjustment_contrast = 1.15
				env.adjustment_saturation = 1.08
				env.volumetric_fog_density = 0.0008
				env.volumetric_fog_albedo = Color(0.80, 0.86, 0.94, 1.0)
				env.volumetric_fog_anisotropy = 0.45
				env.glow_intensity = 0.22
				env.glow_bloom = 0.04
				env.glow_hdr_threshold = 1.40
			if sun_moon != null:
				sun_moon.rotation_degrees = Vector3(-52.0, -38.0, 0.0)
				sun_moon.light_color = Color(1.0, 0.96, 0.89, 1.0)
				sun_moon.light_energy = 2.25
			if car_node != null and "headlights_on" in car_node and not Engine.is_editor_hint():
				car_node.set("headlights_on", false)

		TimePreset.SUNSET_18PM:
			if sky_mat != null:
				sky_mat.sky_top_color = Color(0.14, 0.22, 0.46, 1.0)
				sky_mat.sky_horizon_color = Color(0.96, 0.54, 0.28, 1.0)
				sky_mat.sky_curve = 0.14
				sky_mat.sky_energy_multiplier = 1.15
				sky_mat.ground_bottom_color = Color(0.10, 0.09, 0.09, 1.0)
				sky_mat.ground_horizon_color = Color(0.46, 0.30, 0.22, 1.0)
			if env != null:
				env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
				env.ambient_light_color = Color(0.38, 0.30, 0.28, 1.0)
				env.ambient_light_sky_contribution = 0.45
				env.ambient_light_energy = 0.66
				env.tonemap_exposure = 1.06
				env.adjustment_contrast = 1.16
				env.adjustment_saturation = 1.08
				env.volumetric_fog_density = 0.0014
				env.volumetric_fog_albedo = Color(0.78, 0.56, 0.40, 1.0)
				env.volumetric_fog_anisotropy = 0.55
				env.glow_intensity = 0.40
				env.glow_bloom = 0.06
				env.glow_hdr_threshold = 1.25
			if sun_moon != null:
				sun_moon.rotation_degrees = Vector3(-14.0, -58.0, 0.0)
				sun_moon.light_color = Color(1.0, 0.72, 0.42, 1.0)
				sun_moon.light_energy = 1.80
			if car_node != null and "headlights_on" in car_node and not Engine.is_editor_hint():
				car_node.set("headlights_on", true)

		TimePreset.DAWN_0530AM:
			if sky_mat != null:
				sky_mat.sky_top_color = Color(0.14, 0.28, 0.54, 1.0)
				sky_mat.sky_horizon_color = Color(0.92, 0.68, 0.54, 1.0)
				sky_mat.sky_curve = 0.14
				sky_mat.sky_energy_multiplier = 1.04
				sky_mat.ground_bottom_color = Color(0.08, 0.10, 0.12, 1.0)
				sky_mat.ground_horizon_color = Color(0.36, 0.34, 0.38, 1.0)
			if env != null:
				env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
				env.ambient_light_color = Color(0.32, 0.36, 0.44, 1.0)
				env.ambient_light_sky_contribution = 0.48
				env.ambient_light_energy = 0.68
				env.tonemap_exposure = 1.08
				env.adjustment_contrast = 1.14
				env.adjustment_saturation = 1.04
				env.volumetric_fog_density = 0.0016
				env.volumetric_fog_albedo = Color(0.64, 0.64, 0.72, 1.0)
				env.volumetric_fog_anisotropy = 0.52
				env.glow_intensity = 0.32
				env.glow_bloom = 0.05
				env.glow_hdr_threshold = 1.30
			if sun_moon != null:
				sun_moon.rotation_degrees = Vector3(-14.5, 52.0, 0.0)
				sun_moon.light_color = Color(1.0, 0.84, 0.66, 1.0)
				sun_moon.light_energy = 1.40
			if car_node != null and "headlights_on" in car_node and not Engine.is_editor_hint():
				car_node.set("headlights_on", true)

		_: # TimePreset.NIGHT_02AM
			if sky_mat != null:
				sky_mat.sky_top_color = Color(0.022, 0.036, 0.072, 1.0)
				sky_mat.sky_horizon_color = Color(0.078, 0.084, 0.108, 1.0)
				sky_mat.sky_curve = 0.10
				sky_mat.sky_energy_multiplier = 0.44
				sky_mat.ground_bottom_color = Color(0.016, 0.020, 0.028, 1.0)
				sky_mat.ground_horizon_color = Color(0.048, 0.052, 0.062, 1.0)
			if env != null:
				env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
				env.ambient_light_color = Color(0.060, 0.072, 0.102, 1.0)
				env.ambient_light_sky_contribution = 0.28
				env.ambient_light_energy = 0.50
				env.tonemap_exposure = 1.24
				env.adjustment_contrast = 1.22
				env.adjustment_saturation = 1.02
				env.volumetric_fog_density = 0.0020
				env.volumetric_fog_albedo = Color(0.22, 0.24, 0.30, 1.0)
				env.volumetric_fog_anisotropy = 0.52
				env.glow_intensity = 0.44
				env.glow_bloom = 0.08
				env.glow_hdr_threshold = 1.24
			if sun_moon != null:
				sun_moon.rotation_degrees = Vector3(-34.0, -35.0, 0.0)
				sun_moon.light_color = Color(0.74, 0.84, 1.0, 1.0)
				sun_moon.light_energy = 0.62
			if car_node != null and "headlights_on" in car_node and not Engine.is_editor_hint():
				car_node.set("headlights_on", true)

	if track_node != null:
		if track_node.has_method("set_time_of_day_preset"):
			track_node.call("set_time_of_day_preset", time_of_day)
		elif track_node.has_method("set_daytime_mode"):
			track_node.call("set_daytime_mode", time_of_day == TimePreset.DAY_14PM)
	if tokyo_env != null and tokyo_env.has_method("set_time_of_day_preset"):
		tokyo_env.call("set_time_of_day_preset", time_of_day)
	if open_world != null and open_world.has_method("set_time_of_day_preset"):
		open_world.call("set_time_of_day_preset", time_of_day)
	if car_node != null:
		var probe: ReflectionProbe = car_node.find_child("PlayerReflectionProbe", true, false) as ReflectionProbe
		if probe != null:
			probe.update_mode = ReflectionProbe.UPDATE_ONCE

	# Apply graphics quality preset on top of the active Time of Day lighting.
	var gq: int = GameSettings.graphics_quality
	var is_web: bool = OS.has_feature("web")
	if env != null:
		env.ssao_enabled = (not is_web) and (gq >= GameSettings.GraphicsQuality.MEDIUM)
		env.ssil_enabled = (not is_web) and (gq >= GameSettings.GraphicsQuality.HIGH)
		env.volumetric_fog_enabled = (not is_web) and (gq >= GameSettings.GraphicsQuality.MEDIUM)
	if sun_moon != null:
		sun_moon.shadow_enabled = (gq >= GameSettings.GraphicsQuality.MEDIUM)


func _ensure_toggle_input() -> void:
	if not InputMap.has_action("toggle_time_of_day"):
		InputMap.add_action("toggle_time_of_day")
	var ev: InputEventKey = InputEventKey.new()
	ev.physical_keycode = KEY_T
	if not InputMap.action_has_event("toggle_time_of_day", ev):
		InputMap.action_add_event("toggle_time_of_day", ev)
