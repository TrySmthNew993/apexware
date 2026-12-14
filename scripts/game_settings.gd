extends RefCounted

## Shared pre-start settings between Main Menu and Main gameplay scene.
## Accessed via preload("res://scripts/game_settings.gd") static properties.

enum CameraMode {
	CHASE_CLOSE = 0,
	CHASE_FAR = 1,
	HOOD = 2,
	BUMPER = 3,
	FIRST_PERSON = 4,
}

enum TrafficDensity {
	OFF = 0,
	LIGHT = 1,
	MEDIUM = 2,
	HEAVY = 3,
}

enum GraphicsQuality {
	LOW = 0,
	MEDIUM = 1,
	HIGH = 2,
}

const SETTINGS_PATH: String = "user://settings.cfg"

static var has_user_selection: bool = false
static var time_of_day: int = 0 # 0 = Night (02:00 AM), 1 = Day (14:00 PM), 2 = Sunset (18:00 PM), 3 = Dawn (05:30 AM)
static var auto_shift: bool = true
static var camera_mode: int = CameraMode.CHASE_CLOSE
static var traffic_density: int = TrafficDensity.MEDIUM
static var graphics_quality: int = GraphicsQuality.HIGH
static var master_volume: float = 1.0
static var steering_sensitivity: float = 1.0
static var steering_deadzone: float = 0.05
static var drift_assist_strength: float = 1.0
static var last_disconnect_reason: String = ""
static var player_name: String = "Driver"
static var player_paint_index: int = 0
static var selected_car_index: int = 0
static var _loaded_once: bool = false

const CAR_PAINTS: Array[Dictionary] = [
	{"name": "Midnight Purple", "base": Color(0.165, 0.058, 0.290, 1.0), "pearl": Color(0.420, 0.095, 0.360, 1.0)},
	{"name": "Rosso Corsa", "base": Color(0.580, 0.032, 0.045, 1.0), "pearl": Color(0.820, 0.140, 0.080, 1.0)},
	{"name": "Giallo Modena", "base": Color(0.760, 0.560, 0.045, 1.0), "pearl": Color(0.960, 0.780, 0.200, 1.0)},
	{"name": "Championship White", "base": Color(0.760, 0.755, 0.735, 1.0), "pearl": Color(0.920, 0.915, 0.890, 1.0)},
	{"name": "Nero Daytona", "base": Color(0.035, 0.038, 0.045, 1.0), "pearl": Color(0.140, 0.145, 0.165, 1.0)},
	{"name": "Bayside Blue", "base": Color(0.045, 0.180, 0.540, 1.0), "pearl": Color(0.140, 0.420, 0.820, 1.0)},
	{"name": "Emerald Jade", "base": Color(0.035, 0.240, 0.160, 1.0), "pearl": Color(0.110, 0.480, 0.320, 1.0)},
	{"name": "Gunmetal Satin", "base": Color(0.175, 0.190, 0.215, 1.0), "pearl": Color(0.340, 0.365, 0.410, 1.0)},
]


static func get_paint_preset(idx: int) -> Dictionary:
	var clamped: int = clampi(idx, 0, CAR_PAINTS.size() - 1)
	return CAR_PAINTS[clamped]


static func get_camera_mode_name(mode: int) -> String:
	match mode:
		CameraMode.CHASE_CLOSE:
			return "Chase Close"
		CameraMode.CHASE_FAR:
			return "Chase Far"
		CameraMode.HOOD:
			return "Hood"
		CameraMode.BUMPER:
			return "Bumper"
		CameraMode.FIRST_PERSON:
			return "First Person"
		_:
			return "Chase Close"


static func get_time_of_day_name(preset: int) -> String:
	match preset:
		0:
			return "Night (02:00 AM)"
		1:
			return "Day (14:00 PM)"
		2:
			return "Sunset (18:00 PM)"
		3:
			return "Dawn (05:30 AM)"
		_:
			return "Night (02:00 AM)"


static func get_traffic_density_name(density: int) -> String:
	match density:
		TrafficDensity.OFF:
			return "Off"
		TrafficDensity.LIGHT:
			return "Light"
		TrafficDensity.MEDIUM:
			return "Medium"
		TrafficDensity.HEAVY:
			return "Heavy"
		_:
			return "Medium"


static func get_graphics_quality_name(q: int) -> String:
	match q:
		GraphicsQuality.LOW:
			return "Low"
		GraphicsQuality.MEDIUM:
			return "Medium"
		_:
			return "High"


static func load_from_disk() -> void:
	if _loaded_once or DisplayServer.get_name() == "headless":
		return
	_loaded_once = true
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	var cfg: ConfigFile = ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	has_user_selection = true
	time_of_day = clampi(int(cfg.get_value("drive", "time_of_day", time_of_day)), 0, 3)
	auto_shift = bool(cfg.get_value("drive", "auto_shift", auto_shift))
	camera_mode = clampi(int(cfg.get_value("drive", "camera_mode", camera_mode)), 0, 4)
	traffic_density = clampi(int(cfg.get_value("drive", "traffic_density", traffic_density)), 0, 3)
	graphics_quality = clampi(int(cfg.get_value("graphics", "quality", graphics_quality)), 0, 2)
	master_volume = clampf(float(cfg.get_value("audio", "master_volume", master_volume)), 0.0, 1.5)
	steering_sensitivity = clampf(float(cfg.get_value("input", "steering_sensitivity", steering_sensitivity)), 0.5, 1.6)
	steering_deadzone = clampf(float(cfg.get_value("input", "steering_deadzone", steering_deadzone)), 0.0, 0.25)
	drift_assist_strength = clampf(float(cfg.get_value("input", "drift_assist_strength", drift_assist_strength)), 0.0, 1.5)
	player_name = String(cfg.get_value("online", "player_name", player_name))
	player_paint_index = clampi(int(cfg.get_value("online", "paint_index", player_paint_index)), 0, CAR_PAINTS.size() - 1)
	selected_car_index = clampi(int(cfg.get_value("drive", "selected_car_index", selected_car_index)), 0, 4)


static func save_to_disk() -> void:
	var cfg: ConfigFile = ConfigFile.new()
	cfg.set_value("drive", "time_of_day", time_of_day)
	cfg.set_value("drive", "auto_shift", auto_shift)
	cfg.set_value("drive", "camera_mode", camera_mode)
	cfg.set_value("drive", "traffic_density", traffic_density)
	cfg.set_value("graphics", "quality", graphics_quality)
	cfg.set_value("audio", "master_volume", master_volume)
	cfg.set_value("input", "steering_sensitivity", steering_sensitivity)
	cfg.set_value("input", "steering_deadzone", steering_deadzone)
	cfg.set_value("input", "drift_assist_strength", drift_assist_strength)
	cfg.set_value("online", "player_name", player_name)
	cfg.set_value("online", "paint_index", player_paint_index)
	cfg.set_value("drive", "selected_car_index", selected_car_index)
	cfg.save(SETTINGS_PATH)


static func get_traffic_target_count(density: int) -> int:
	match density:
		TrafficDensity.OFF:
			return 0
		TrafficDensity.LIGHT:
			return 12
		TrafficDensity.MEDIUM:
			return 24
		TrafficDensity.HEAVY:
			return 32
		_:
			return 24
