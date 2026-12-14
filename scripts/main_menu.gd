extends Control

## Shuto Expressway Main Menu with live 3D Ferrari F40 background preview
## and pre-start settings (Time of Day: Night/Day/Sunset, Transmission, Camera).

const GameSettings = preload("res://scripts/game_settings.gd")
const CarCatalog = preload("res://scripts/car_catalog.gd")
const MAIN_GAME_SCENE: String = "res://scenes/main.tscn"

@onready var _preview_cam: Camera3D = $"../MenuPreviewCamera"
@onready var _car: Node3D = $"../PlayerCar"
@onready var _tod: Node = $"../TimeOfDay"

var _orbit_angle: float = 0.52
var _menu_panel: PanelContainer
var _settings_panel: PanelContainer
var _controls_panel: PanelContainer
var _online_panel: PanelContainer
var _summary_label: Label
var _car_name_lbl: Label
var _car_spec_lbl: Label
var _car_stats_lbl: Label
var _paint_swatch: ColorRect
var _paint_cycle_btn: Button
var _online_car_lbl: Label

var _time_buttons: Array[Button] = []
var _gear_buttons: Array[Button] = []
var _cam_buttons: Array[Button] = []
var _traffic_buttons: Array[Button] = []
var _gfx_buttons: Array[Button] = []

var _net: Node = null
var _online_connect_box: VBoxContainer
var _online_room_box: VBoxContainer
var _name_input: LineEdit
var _code_input: LineEdit
var _paint_buttons: Array[Button] = []
var _online_status_lbl: Label
var _lan_code_lbl: Label
var _online_code_lbl: Label
var _upnp_lbl: Label
var _players_header_lbl: Label
var _players_list_box: VBoxContainer
var _room_tod_buttons: Array[Button] = []
var _room_traffic_buttons: Array[Button] = []
var _room_host_settings_box: VBoxContainer
var _start_online_btn: Button
var _client_wait_lbl: Label


func _ready() -> void:
	GameSettings.load_from_disk()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	# Freeze PlayerCar physics & disable its gameplay camera/audio in the menu preview.
	if _car != null:
		if _car is RigidBody3D:
			(_car as RigidBody3D).freeze = true
		_car.set_process_unhandled_input(false)
		var chase_cam: Camera3D = _car.get_node_or_null("ChaseCamera") as Camera3D
		if chase_cam != null:
			chase_cam.current = false
			chase_cam.set_physics_process(false)
			chase_cam.set_process_unhandled_input(false)
		var engine_audio: Node = _car.get_node_or_null("EngineAudio")
		if engine_audio != null:
			engine_audio.set_process(false)
			engine_audio.set_physics_process(false)
			for child: Node in engine_audio.get_children():
				if child is AudioStreamPlayer:
					(child as AudioStreamPlayer).stop()

	if _preview_cam != null:
		_preview_cam.current = true

	# Add subtle warm overhead highway showcase spotlight above the parked F40 so bodywork gleams cleanly even at Night.
	if _car != null and get_parent() != null and get_parent().get_node_or_null("MenuShowcaseLight") == null:
		var key_light: SpotLight3D = SpotLight3D.new()
		key_light.name = "MenuShowcaseLight"
		key_light.light_color = Color(1.0, 0.90, 0.72, 1.0)
		key_light.light_energy = 24.0
		key_light.spot_range = 22.0
		key_light.spot_angle = 58.0
		key_light.spot_attenuation = 1.15
		key_light.shadow_enabled = false
		var key_pos: Vector3 = _car.global_position + Vector3(3.4, 5.2, 3.2)
		key_light.global_transform = Transform3D(Basis.looking_at((_car.global_position + Vector3(0.0, 0.4, 0.0) - key_pos).normalized(), Vector3.UP), key_pos)
		get_parent().add_child.call_deferred(key_light)

	# Disable live [T] key cycling in TimeOfDay while in menu (buttons control it).
	if _tod != null:
		_tod.set_process_unhandled_input(false)
		_tod.set("time_of_day", GameSettings.time_of_day)

	_build_ui()
	_refresh_setting_buttons()
	_connect_network()


func _exit_tree() -> void:
	if _net == null or not is_instance_valid(_net):
		return
	if _net.lobby_created.is_connected(_on_lobby_created):
		_net.lobby_created.disconnect(_on_lobby_created)
	if _net.lobby_joined.is_connected(_on_lobby_joined):
		_net.lobby_joined.disconnect(_on_lobby_joined)
	if _net.lobby_left.is_connected(_on_lobby_left):
		_net.lobby_left.disconnect(_on_lobby_left)
	if _net.lobby_error.is_connected(_on_lobby_error):
		_net.lobby_error.disconnect(_on_lobby_error)
	if _net.upnp_status_changed.is_connected(_on_upnp_status_changed):
		_net.upnp_status_changed.disconnect(_on_upnp_status_changed)
	if _net.players_updated.is_connected(_on_players_updated):
		_net.players_updated.disconnect(_on_players_updated)
	if _net.lobby_settings_updated.is_connected(_on_lobby_settings_updated):
		_net.lobby_settings_updated.disconnect(_on_lobby_settings_updated)
	if _net.race_starting.is_connected(_on_race_starting):
		_net.race_starting.disconnect(_on_race_starting)


func _process(delta: float) -> void:
	if _preview_cam == null or _car == null:
		return
	_orbit_angle += delta * 0.14
	var car_pos: Vector3 = _car.global_position
	var radius: float = 4.65
	var cam_offset: Vector3 = Vector3(sin(_orbit_angle) * radius, 1.18, cos(_orbit_angle) * radius)
	_preview_cam.global_position = car_pos + cam_offset
	_preview_cam.look_at(car_pos + Vector3(0.0, 0.52, 0.35), Vector3.UP)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_ev: InputEventKey = event as InputEventKey
		if key_ev.pressed and not key_ev.echo and key_ev.physical_keycode == KEY_ESCAPE:
			if _settings_panel.visible or _controls_panel.visible or (_online_panel != null and _online_panel.visible and (_net == null or not _net.call("is_online"))):
				_show_panel("main")


func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)

	var card_style: StyleBoxFlat = StyleBoxFlat.new()
	card_style.bg_color = Color(0.035, 0.038, 0.048, 0.86)
	card_style.border_color = Color(1.0, 0.80, 0.42, 0.55)
	card_style.set_border_width_all(2)
	card_style.set_corner_radius_all(6)
	card_style.set_content_margin_all(28)

	# --- MAIN PANEL ---
	_menu_panel = PanelContainer.new()
	_menu_panel.add_theme_stylebox_override("panel", card_style)
	_menu_panel.position = Vector2(56, 68)
	_menu_panel.custom_minimum_size = Vector2(430, 0)
	add_child(_menu_panel)

	var main_vbox: VBoxContainer = VBoxContainer.new()
	main_vbox.add_theme_constant_override("separation", 14)
	_menu_panel.add_child(main_vbox)

	var title_lbl: Label = Label.new()
	title_lbl.text = "ACAI RACING"
	title_lbl.add_theme_font_size_override("font_size", 38)
	title_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.62, 1.0))
	main_vbox.add_child(title_lbl)

	var sub_lbl: Label = Label.new()
	sub_lbl.text = "SCHWARZWALD AUTOBAHN  //  FOREST & VILLAGES"
	sub_lbl.add_theme_font_size_override("font_size", 14)
	sub_lbl.add_theme_color_override("font_color", Color(0.70, 0.72, 0.78, 0.90))
	main_vbox.add_child(sub_lbl)

	if not GameSettings.last_disconnect_reason.is_empty():
		var dc_lbl: Label = Label.new()
		dc_lbl.text = "Notice: %s" % GameSettings.last_disconnect_reason
		dc_lbl.add_theme_font_size_override("font_size", 13)
		dc_lbl.add_theme_color_override("font_color", Color(1.0, 0.48, 0.36, 0.95))
		main_vbox.add_child(dc_lbl)
		GameSettings.last_disconnect_reason = ""

	var sep1: HSeparator = HSeparator.new()
	main_vbox.add_child(sep1)

	main_vbox.add_child(_make_section_label("GARAGE VEHICLE"))
	var car_row: HBoxContainer = HBoxContainer.new()
	car_row.add_theme_constant_override("separation", 8)
	main_vbox.add_child(car_row)

	var prev_car_btn: Button = _make_menu_button("<", false)
	prev_car_btn.custom_minimum_size = Vector2(44, 42)
	prev_car_btn.pressed.connect(func() -> void: _cycle_car(-1))
	car_row.add_child(prev_car_btn)

	var car_info_box: VBoxContainer = VBoxContainer.new()
	car_info_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	car_info_box.add_theme_constant_override("separation", 2)
	car_row.add_child(car_info_box)

	_car_name_lbl = Label.new()
	_car_name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_car_name_lbl.add_theme_font_size_override("font_size", 16)
	_car_name_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.64, 1.0))
	car_info_box.add_child(_car_name_lbl)

	_car_spec_lbl = Label.new()
	_car_spec_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_car_spec_lbl.add_theme_font_size_override("font_size", 11)
	_car_spec_lbl.add_theme_color_override("font_color", Color(0.76, 0.80, 0.86, 0.90))
	car_info_box.add_child(_car_spec_lbl)

	var next_car_btn: Button = _make_menu_button(">", false)
	next_car_btn.custom_minimum_size = Vector2(44, 42)
	next_car_btn.pressed.connect(func() -> void: _cycle_car(1))
	car_row.add_child(next_car_btn)

	_car_stats_lbl = Label.new()
	_car_stats_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_car_stats_lbl.add_theme_font_size_override("font_size", 12)
	_car_stats_lbl.add_theme_color_override("font_color", Color(0.46, 0.88, 1.0, 0.92))
	main_vbox.add_child(_car_stats_lbl)

	var paint_row: HBoxContainer = HBoxContainer.new()
	paint_row.add_theme_constant_override("separation", 8)
	main_vbox.add_child(paint_row)

	var prev_paint_btn: Button = _make_menu_button("<", false)
	prev_paint_btn.custom_minimum_size = Vector2(44, 38)
	prev_paint_btn.pressed.connect(func() -> void: _cycle_paint(-1))
	paint_row.add_child(prev_paint_btn)

	_paint_swatch = ColorRect.new()
	_paint_swatch.custom_minimum_size = Vector2(28, 38)
	_paint_swatch.color = Color(0.165, 0.058, 0.290, 1.0)
	paint_row.add_child(_paint_swatch)

	_paint_cycle_btn = _make_menu_button("PAINT: Midnight Purple", false)
	_paint_cycle_btn.custom_minimum_size = Vector2(0, 38)
	_paint_cycle_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_paint_cycle_btn.pressed.connect(func() -> void: _cycle_paint(1))
	paint_row.add_child(_paint_cycle_btn)

	var next_paint_btn: Button = _make_menu_button(">", false)
	next_paint_btn.custom_minimum_size = Vector2(44, 38)
	next_paint_btn.pressed.connect(func() -> void: _cycle_paint(1))
	paint_row.add_child(next_paint_btn)

	_summary_label = Label.new()
	_summary_label.add_theme_font_size_override("font_size", 14)
	_summary_label.add_theme_color_override("font_color", Color(0.86, 0.88, 0.92, 0.92))
	main_vbox.add_child(_summary_label)

	var start_btn: Button = _make_menu_button("START DRIVE", true)
	start_btn.pressed.connect(_on_start_pressed)
	main_vbox.add_child(start_btn)

	var online_btn: Button = _make_menu_button("ONLINE (LOBBY CODE)", false)
	online_btn.pressed.connect(func() -> void: _show_panel("online"))
	main_vbox.add_child(online_btn)

	var settings_btn: Button = _make_menu_button("SETTINGS (DAY / NIGHT & CAM)", false)
	settings_btn.pressed.connect(func() -> void: _show_panel("settings"))
	main_vbox.add_child(settings_btn)

	var controls_btn: Button = _make_menu_button("CONTROLS", false)
	controls_btn.pressed.connect(func() -> void: _show_panel("controls"))
	main_vbox.add_child(controls_btn)

	if OS.has_feature("web"):
		var fs_btn: Button = _make_menu_button("TOGGLE FULLSCREEN", false)
		fs_btn.pressed.connect(func() -> void:
			var is_fs: bool = DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if is_fs else DisplayServer.WINDOW_MODE_FULLSCREEN)
		)
		main_vbox.add_child(fs_btn)
	else:
		var quit_btn: Button = _make_menu_button("QUIT", false)
		quit_btn.pressed.connect(func() -> void: get_tree().quit())
		main_vbox.add_child(quit_btn)

	# --- SETTINGS PANEL ---
	_settings_panel = PanelContainer.new()
	_settings_panel.add_theme_stylebox_override("panel", card_style)
	_settings_panel.position = Vector2(56, 68)
	_settings_panel.custom_minimum_size = Vector2(490, 0)
	_settings_panel.visible = false
	add_child(_settings_panel)

	var set_vbox: VBoxContainer = VBoxContainer.new()
	set_vbox.add_theme_constant_override("separation", 14)
	_settings_panel.add_child(set_vbox)

	var set_title: Label = Label.new()
	set_title.text = "PRE-START SETTINGS"
	set_title.add_theme_font_size_override("font_size", 26)
	set_title.add_theme_color_override("font_color", Color(1.0, 0.88, 0.62, 1.0))
	set_vbox.add_child(set_title)

	set_vbox.add_child(_make_section_label("TIME OF DAY"))
	var time_row: HBoxContainer = HBoxContainer.new()
	time_row.add_theme_constant_override("separation", 8)
	set_vbox.add_child(time_row)
	var time_names: Array[String] = ["Night (02:00)", "Day (14:00)", "Sunset (18:00)", "Dawn (05:30)"]
	for i: int in range(time_names.size()):
		var btn: Button = _make_option_button(time_names[i])
		var idx: int = i
		btn.pressed.connect(func() -> void: _select_time_of_day(idx))
		time_row.add_child(btn)
		_time_buttons.append(btn)

	set_vbox.add_child(_make_section_label("TRANSMISSION"))
	var gear_row: HBoxContainer = HBoxContainer.new()
	gear_row.add_theme_constant_override("separation", 8)
	set_vbox.add_child(gear_row)
	var gear_names: Array[String] = ["Automatic", "Manual (E / Q)"]
	for i: int in range(gear_names.size()):
		var btn: Button = _make_option_button(gear_names[i])
		var is_auto: bool = (i == 0)
		btn.pressed.connect(func() -> void: _select_transmission(is_auto))
		gear_row.add_child(btn)
		_gear_buttons.append(btn)

	set_vbox.add_child(_make_section_label("STARTING CAMERA (PRESS C IN-GAME TO CHANGE)"))
	var cam_row: GridContainer = GridContainer.new()
	cam_row.columns = 2
	cam_row.add_theme_constant_override("h_separation", 8)
	cam_row.add_theme_constant_override("v_separation", 8)
	set_vbox.add_child(cam_row)
	var cam_names: Array[String] = ["Chase Close", "Chase Far", "Hood", "Bumper", "First Person"]
	for i: int in range(cam_names.size()):
		var btn: Button = _make_option_button(cam_names[i])
		var idx: int = i
		btn.pressed.connect(func() -> void: _select_camera(idx))
		cam_row.add_child(btn)
		_cam_buttons.append(btn)

	set_vbox.add_child(_make_section_label("TRAFFIC DENSITY"))
	var traffic_row: HBoxContainer = HBoxContainer.new()
	traffic_row.add_theme_constant_override("separation", 8)
	set_vbox.add_child(traffic_row)
	var traffic_names: Array[String] = ["Off", "Light", "Medium", "Heavy"]
	for i: int in range(traffic_names.size()):
		var btn: Button = _make_option_button(traffic_names[i])
		btn.custom_minimum_size = Vector2(96, 38)
		var idx: int = i
		btn.pressed.connect(func() -> void: _select_traffic_density(idx))
		traffic_row.add_child(btn)
		_traffic_buttons.append(btn)

	set_vbox.add_child(_make_section_label("GRAPHICS QUALITY"))
	var gfx_row: HBoxContainer = HBoxContainer.new()
	gfx_row.add_theme_constant_override("separation", 8)
	set_vbox.add_child(gfx_row)
	var gfx_names: Array[String] = ["Low", "Medium", "High"]
	for i: int in range(gfx_names.size()):
		var btn: Button = _make_option_button(gfx_names[i])
		btn.custom_minimum_size = Vector2(110, 38)
		var idx: int = i
		btn.pressed.connect(func() -> void: _select_graphics_quality(idx))
		gfx_row.add_child(btn)
		_gfx_buttons.append(btn)

	_add_setting_slider(set_vbox, "MASTER VOLUME", 0.0, 1.5, 0.05, GameSettings.master_volume, func(v: float) -> void:
		GameSettings.master_volume = v
		GameSettings.save_to_disk()
	)
	_add_setting_slider(set_vbox, "STEERING SENSITIVITY", 0.5, 1.6, 0.05, GameSettings.steering_sensitivity, func(v: float) -> void:
		GameSettings.steering_sensitivity = v
		GameSettings.save_to_disk()
	)
	_add_setting_slider(set_vbox, "DRIFT ASSIST", 0.0, 1.5, 0.05, GameSettings.drift_assist_strength, func(v: float) -> void:
		GameSettings.drift_assist_strength = v
		GameSettings.save_to_disk()
	)

	var set_actions: HBoxContainer = HBoxContainer.new()
	set_actions.add_theme_constant_override("separation", 10)
	set_vbox.add_child(set_actions)

	var back_btn: Button = _make_menu_button("BACK", false)
	back_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	back_btn.pressed.connect(func() -> void: _show_panel("main"))
	set_actions.add_child(back_btn)

	var set_start_btn: Button = _make_menu_button("START DRIVE", true)
	set_start_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	set_start_btn.pressed.connect(_on_start_pressed)
	set_actions.add_child(set_start_btn)

	# --- CONTROLS PANEL ---
	_controls_panel = PanelContainer.new()
	_controls_panel.add_theme_stylebox_override("panel", card_style)
	_controls_panel.position = Vector2(56, 68)
	_controls_panel.custom_minimum_size = Vector2(460, 0)
	_controls_panel.visible = false
	add_child(_controls_panel)

	var ctrl_vbox: VBoxContainer = VBoxContainer.new()
	ctrl_vbox.add_theme_constant_override("separation", 12)
	_controls_panel.add_child(ctrl_vbox)

	var ctrl_title: Label = Label.new()
	ctrl_title.text = "CONTROLS"
	ctrl_title.add_theme_font_size_override("font_size", 26)
	ctrl_title.add_theme_color_override("font_color", Color(1.0, 0.88, 0.62, 1.0))
	ctrl_vbox.add_child(ctrl_title)

	var ctrl_text: Label = Label.new()
	ctrl_text.text = (
		"W / Up       Throttle\n"
		+ "S / Down     Brake / Reverse\n"
		+ "A / D        Steer\n"
		+ "Space        Handbrake (Drift)\n"
		+ "C            Change Camera (Chase / Hood / Bumper / First Person)\n"
		+ "Mouse Drag   Orbit Camera (Wheel: Zoom, V: Reset)\n"
		+ "T            Toggle Day / Sunset / Night\n"
		+ "L            Toggle Headlights\n"
		+ "E / Q        Manual Upshift / Downshift\n"
		+ "M / Tab      Toggle Auto / Manual\n"
		+ "R            Reset Car\n"
		+ "Esc          Pause / Main Menu"
	)
	ctrl_text.add_theme_font_size_override("font_size", 14)
	ctrl_text.add_theme_color_override("font_color", Color(0.88, 0.90, 0.94, 0.95))
	ctrl_vbox.add_child(ctrl_text)

	var ctrl_back: Button = _make_menu_button("BACK", false)
	ctrl_back.pressed.connect(func() -> void: _show_panel("main"))
	ctrl_vbox.add_child(ctrl_back)

	# --- ONLINE LOBBY PANEL ---
	_build_online_panel(card_style)


func _make_section_label(text: String) -> Label:
	var lbl: Label = Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.add_theme_color_override("font_color", Color(1.0, 0.80, 0.42, 0.90))
	return lbl


func _make_menu_button(text: String, primary: bool) -> Button:
	var btn: Button = Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(0, 44)
	btn.add_theme_font_size_override("font_size", 16)
	var normal: StyleBoxFlat = StyleBoxFlat.new()
	normal.bg_color = Color(0.88, 0.62, 0.22, 0.92) if primary else Color(0.11, 0.12, 0.16, 0.92)
	normal.set_corner_radius_all(4)
	normal.border_color = Color(1.0, 0.85, 0.50, 0.9) if primary else Color(0.32, 0.34, 0.40, 0.7)
	normal.set_border_width_all(1)
	var hover: StyleBoxFlat = normal.duplicate()
	hover.bg_color = Color(1.0, 0.72, 0.28, 1.0) if primary else Color(0.18, 0.20, 0.26, 0.98)
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", hover)
	btn.add_theme_color_override("font_color", Color(0.05, 0.05, 0.06, 1.0) if primary else Color(0.92, 0.94, 0.96, 1.0))
	btn.add_theme_color_override("font_hover_color", Color(0.05, 0.05, 0.06, 1.0) if primary else Color(1.0, 0.92, 0.74, 1.0))
	return btn


func _make_option_button(text: String) -> Button:
	var btn: Button = Button.new()
	btn.text = text
	btn.toggle_mode = true
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.custom_minimum_size = Vector2(120, 38)
	btn.add_theme_font_size_override("font_size", 14)
	return btn


func _show_panel(panel_name: String) -> void:
	_menu_panel.visible = (panel_name == "main")
	_settings_panel.visible = (panel_name == "settings")
	_controls_panel.visible = (panel_name == "controls")
	if _online_panel != null:
		_online_panel.visible = (panel_name == "online")
		if panel_name == "online":
			_refresh_online_panel()


func _select_time_of_day(preset: int) -> void:
	GameSettings.has_user_selection = true
	GameSettings.time_of_day = preset
	if _tod != null:
		_tod.set("time_of_day", preset)
	_refresh_setting_buttons()


func _select_transmission(is_auto: bool) -> void:
	GameSettings.has_user_selection = true
	GameSettings.auto_shift = is_auto
	_refresh_setting_buttons()


func _select_camera(cam_idx: int) -> void:
	GameSettings.has_user_selection = true
	GameSettings.camera_mode = cam_idx
	_refresh_setting_buttons()


func _select_traffic_density(density: int) -> void:
	GameSettings.has_user_selection = true
	GameSettings.traffic_density = clampi(density, GameSettings.TrafficDensity.OFF, GameSettings.TrafficDensity.HEAVY)
	GameSettings.save_to_disk()
	_refresh_setting_buttons()


func _select_graphics_quality(q: int) -> void:
	GameSettings.has_user_selection = true
	GameSettings.graphics_quality = clampi(q, 0, 2)
	if _tod != null and _tod.has_method("apply_time_of_day"):
		_tod.call("apply_time_of_day")
	GameSettings.save_to_disk()
	_refresh_setting_buttons()


func _cycle_car(delta_idx: int) -> void:
	var count: int = CarCatalog.get_car_count()
	GameSettings.has_user_selection = true
	GameSettings.selected_car_index = posmod(GameSettings.selected_car_index + delta_idx, count)
	GameSettings.save_to_disk()
	if _car != null and _car.has_method("apply_car_spec"):
		_car.call("apply_car_spec", GameSettings.selected_car_index, true)
	_refresh_setting_buttons()
	_refresh_online_panel()


func _cycle_paint(delta_idx: int) -> void:
	var count: int = GameSettings.CAR_PAINTS.size()
	if count <= 0:
		return
	var next_idx: int = posmod(GameSettings.player_paint_index + delta_idx, count)
	_select_paint(next_idx)


func _refresh_setting_buttons() -> void:
	for i: int in range(_time_buttons.size()):
		_time_buttons[i].button_pressed = (GameSettings.time_of_day == i)
	if _gear_buttons.size() == 2:
		_gear_buttons[0].button_pressed = GameSettings.auto_shift
		_gear_buttons[1].button_pressed = not GameSettings.auto_shift
	for i: int in range(_cam_buttons.size()):
		_cam_buttons[i].button_pressed = (GameSettings.camera_mode == i)
	for i: int in range(_traffic_buttons.size()):
		_traffic_buttons[i].button_pressed = (GameSettings.traffic_density == i)
	for i: int in range(_gfx_buttons.size()):
		_gfx_buttons[i].button_pressed = (GameSettings.graphics_quality == i)

	var car_spec: Dictionary = CarCatalog.get_car(GameSettings.selected_car_index)
	if _car_name_lbl != null:
		_car_name_lbl.text = String(car_spec.get("name", "LB-Works Ferrari F40"))
	if _car_spec_lbl != null:
		_car_spec_lbl.text = String(car_spec.get("subtitle", ""))
	if _car_stats_lbl != null:
		var st: Dictionary = car_spec.get("stats", {}) as Dictionary
		_car_stats_lbl.text = "SPD %d   |   ACC %d   |   HDL %d   |   DRF %d" % [
			int(st.get("speed", 88)),
			int(st.get("accel", 82)),
			int(st.get("handling", 84)),
			int(st.get("drift", 86))
		]
	if _online_car_lbl != null:
		_online_car_lbl.text = String(car_spec.get("name", "LB-Works Ferrari F40"))

	var paint_preset: Dictionary = GameSettings.get_paint_preset(GameSettings.player_paint_index)
	if _paint_swatch != null:
		_paint_swatch.color = paint_preset.get("base", Color(0.165, 0.058, 0.290, 1.0)) as Color
	if _paint_cycle_btn != null:
		var paint_name: String = String(paint_preset.get("name", "Midnight Purple"))
		if bool(car_spec.get("preserve_livery", false)):
			_paint_cycle_btn.text = "LIVERY: Factory Race (Locked)"
		else:
			_paint_cycle_btn.text = "COLOR: %s" % paint_name

	if _summary_label != null:
		var tod_str: String = GameSettings.get_time_of_day_name(GameSettings.time_of_day)
		var gear_str: String = "Auto" if GameSettings.auto_shift else "Manual"
		var cam_str: String = GameSettings.get_camera_mode_name(GameSettings.camera_mode)
		var traffic_str: String = GameSettings.get_traffic_density_name(GameSettings.traffic_density)
		var gfx_str: String = GameSettings.get_graphics_quality_name(GameSettings.graphics_quality)
		var car_short: String = String(car_spec.get("short_name", "Ferrari F40"))
		_summary_label.text = "Car: %s  |  Time: %s  |  Quality: %s\nGearbox: %s  |  Camera: %s  |  Traffic: %s" % [car_short, tod_str, gfx_str, gear_str, cam_str, traffic_str]


func _on_start_pressed() -> void:
	GameSettings.has_user_selection = true
	get_tree().change_scene_to_file(MAIN_GAME_SCENE)


func _add_setting_slider(parent: VBoxContainer, title_txt: String, min_v: float, max_v: float, step_v: float, init_v: float, on_changed: Callable) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	parent.add_child(row)
	var lbl: Label = Label.new()
	lbl.text = "%s: %d%%" % [title_txt, int(roundf(init_v * 100.0))]
	lbl.custom_minimum_size = Vector2(210, 0)
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.add_theme_color_override("font_color", Color(0.84, 0.86, 0.90, 0.92))
	row.add_child(lbl)
	var slider: HSlider = HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step_v
	slider.value = init_v
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value_changed.connect(func(val: float) -> void:
		lbl.text = "%s: %d%%" % [title_txt, int(roundf(val * 100.0))]
		on_changed.call(val)
	)
	row.add_child(slider)


func _build_online_panel(card_style: StyleBoxFlat) -> void:
	_online_panel = PanelContainer.new()
	_online_panel.name = "OnlinePanel"
	_online_panel.add_theme_stylebox_override("panel", card_style)
	_online_panel.position = Vector2(56, 48)
	_online_panel.custom_minimum_size = Vector2(510, 0)
	_online_panel.visible = false
	add_child(_online_panel)

	var root_vbox: VBoxContainer = VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 12)
	_online_panel.add_child(root_vbox)

	var title_lbl: Label = Label.new()
	title_lbl.text = "ONLINE LOBBY"
	title_lbl.add_theme_font_size_override("font_size", 26)
	title_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.62, 1.0))
	root_vbox.add_child(title_lbl)

	# --- CONNECT VIEW ---
	_online_connect_box = VBoxContainer.new()
	_online_connect_box.add_theme_constant_override("separation", 10)
	root_vbox.add_child(_online_connect_box)

	_online_connect_box.add_child(_make_section_label("DRIVER NAME"))
	_name_input = LineEdit.new()
	_name_input.text = GameSettings.player_name
	_name_input.max_length = 16
	_name_input.placeholder_text = "Driver"
	_online_connect_box.add_child(_name_input)

	_online_connect_box.add_child(_make_section_label("VEHICLE"))
	var o_car_row: HBoxContainer = HBoxContainer.new()
	o_car_row.add_theme_constant_override("separation", 8)
	_online_connect_box.add_child(o_car_row)
	var o_prev_car: Button = _make_menu_button("<", false)
	o_prev_car.custom_minimum_size = Vector2(40, 34)
	o_prev_car.pressed.connect(func() -> void: _cycle_car(-1))
	o_car_row.add_child(o_prev_car)
	_online_car_lbl = Label.new()
	_online_car_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_online_car_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_online_car_lbl.add_theme_font_size_override("font_size", 14)
	_online_car_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.64, 1.0))
	_online_car_lbl.text = CarCatalog.get_car_name(GameSettings.selected_car_index)
	o_car_row.add_child(_online_car_lbl)
	var o_next_car: Button = _make_menu_button(">", false)
	o_next_car.custom_minimum_size = Vector2(40, 34)
	o_next_car.pressed.connect(func() -> void: _cycle_car(1))
	o_car_row.add_child(o_next_car)

	_online_connect_box.add_child(_make_section_label("CAR PAINT COLOR"))
	var paint_grid: GridContainer = GridContainer.new()
	paint_grid.columns = 4
	paint_grid.add_theme_constant_override("h_separation", 6)
	paint_grid.add_theme_constant_override("v_separation", 6)
	_online_connect_box.add_child(paint_grid)
	for i: int in range(GameSettings.CAR_PAINTS.size()):
		var preset: Dictionary = GameSettings.CAR_PAINTS[i]
		var p_btn: Button = _make_option_button(String(preset["name"]))
		p_btn.custom_minimum_size = Vector2(105, 32)
		p_btn.add_theme_font_size_override("font_size", 11)
		var idx: int = i
		p_btn.pressed.connect(func() -> void: _select_paint(idx))
		paint_grid.add_child(p_btn)
		_paint_buttons.append(p_btn)

	var host_btn: Button = _make_menu_button("HOST LOBBY", true)
	host_btn.pressed.connect(_on_host_lobby_pressed)
	_online_connect_box.add_child(host_btn)

	_online_connect_box.add_child(_make_section_label("JOIN BY LOBBY CODE (LAN XXX-XXX OR ONLINE XXXX-XXXX-XXX)"))
	var join_row: HBoxContainer = HBoxContainer.new()
	join_row.add_theme_constant_override("separation", 8)
	_online_connect_box.add_child(join_row)

	_code_input = LineEdit.new()
	_code_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_input.placeholder_text = "6-char Lobby Code (e.g. K7M-9P2)" if OS.has_feature("web") else "e.g. K7M-9P2 or XXXX-XXXX-XXX"
	join_row.add_child(_code_input)

	var join_btn: Button = _make_menu_button("JOIN BY CODE", false)
	join_btn.custom_minimum_size = Vector2(150, 40)
	join_btn.pressed.connect(_on_join_by_code_pressed)
	join_row.add_child(join_btn)

	_online_status_lbl = Label.new()
	_online_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_online_status_lbl.add_theme_font_size_override("font_size", 13)
	_online_status_lbl.add_theme_color_override("font_color", Color(1.0, 0.72, 0.42, 0.95))
	_online_connect_box.add_child(_online_status_lbl)

	var conn_back_btn: Button = _make_menu_button("BACK", false)
	conn_back_btn.pressed.connect(func() -> void: _show_panel("main"))
	_online_connect_box.add_child(conn_back_btn)

	# --- LOBBY ROOM VIEW ---
	_online_room_box = VBoxContainer.new()
	_online_room_box.add_theme_constant_override("separation", 10)
	_online_room_box.visible = false
	root_vbox.add_child(_online_room_box)

	var lan_row: HBoxContainer = HBoxContainer.new()
	lan_row.add_theme_constant_override("separation", 8)
	_online_room_box.add_child(lan_row)
	_lan_code_lbl = Label.new()
	_lan_code_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lan_code_lbl.add_theme_font_size_override("font_size", 16)
	_lan_code_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.62, 1.0))
	lan_row.add_child(_lan_code_lbl)
	var copy_lan_btn: Button = _make_menu_button("COPY", false)
	copy_lan_btn.custom_minimum_size = Vector2(84, 34)
	copy_lan_btn.pressed.connect(func() -> void:
		if _net != null:
			DisplayServer.clipboard_set(String(_net.get("room_code")))
	)
	lan_row.add_child(copy_lan_btn)

	var onl_row: HBoxContainer = HBoxContainer.new()
	onl_row.add_theme_constant_override("separation", 8)
	_online_room_box.add_child(onl_row)
	_online_code_lbl = Label.new()
	_online_code_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_online_code_lbl.add_theme_font_size_override("font_size", 15)
	_online_code_lbl.add_theme_color_override("font_color", Color(0.86, 0.90, 0.96, 1.0))
	onl_row.add_child(_online_code_lbl)
	var copy_onl_btn: Button = _make_menu_button("COPY", false)
	copy_onl_btn.custom_minimum_size = Vector2(84, 34)
	copy_onl_btn.pressed.connect(func() -> void:
		if _net != null:
			DisplayServer.clipboard_set(String(_net.get("online_code")))
	)
	onl_row.add_child(copy_onl_btn)

	_upnp_lbl = Label.new()
	_upnp_lbl.add_theme_font_size_override("font_size", 12)
	_upnp_lbl.add_theme_color_override("font_color", Color(0.72, 0.78, 0.84, 0.9))
	_online_room_box.add_child(_upnp_lbl)

	_players_header_lbl = _make_section_label("PLAYERS (1 / 8)")
	_online_room_box.add_child(_players_header_lbl)
	_players_list_box = VBoxContainer.new()
	_players_list_box.add_theme_constant_override("separation", 4)
	_online_room_box.add_child(_players_list_box)

	_room_host_settings_box = VBoxContainer.new()
	_room_host_settings_box.add_theme_constant_override("separation", 6)
	_online_room_box.add_child(_room_host_settings_box)
	_room_host_settings_box.add_child(_make_section_label("HOST SESSION SETTINGS"))

	var r_tod_row: HBoxContainer = HBoxContainer.new()
	r_tod_row.add_theme_constant_override("separation", 6)
	_room_host_settings_box.add_child(r_tod_row)
	var r_tod_names: Array[String] = ["Night", "Day", "Sunset", "Dawn"]
	for i: int in range(r_tod_names.size()):
		var btn: Button = _make_option_button(r_tod_names[i])
		btn.custom_minimum_size = Vector2(72, 32)
		var idx: int = i
		btn.pressed.connect(func() -> void:
			_select_time_of_day(idx)
			if _net != null and _net.call("is_host"):
				_net.call("host_update_lobby_settings", GameSettings.time_of_day, GameSettings.traffic_density)
		)
		r_tod_row.add_child(btn)
		_room_tod_buttons.append(btn)

	var r_tr_row: HBoxContainer = HBoxContainer.new()
	r_tr_row.add_theme_constant_override("separation", 6)
	_room_host_settings_box.add_child(r_tr_row)
	var r_tr_names: Array[String] = ["Off", "Light", "Medium", "Heavy"]
	for i: int in range(r_tr_names.size()):
		var btn: Button = _make_option_button(r_tr_names[i])
		btn.custom_minimum_size = Vector2(80, 32)
		var idx: int = i
		btn.pressed.connect(func() -> void:
			_select_traffic_density(idx)
			if _net != null and _net.call("is_host"):
				_net.call("host_update_lobby_settings", GameSettings.time_of_day, GameSettings.traffic_density)
		)
		r_tr_row.add_child(btn)
		_room_traffic_buttons.append(btn)

	_start_online_btn = _make_menu_button("START ONLINE DRIVE", true)
	_start_online_btn.pressed.connect(func() -> void:
		if _net != null and _net.call("is_host"):
			_net.call("start_online_race")
	)
	_online_room_box.add_child(_start_online_btn)

	_client_wait_lbl = Label.new()
	_client_wait_lbl.text = "Waiting for host to start..."
	_client_wait_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_client_wait_lbl.add_theme_font_size_override("font_size", 15)
	_client_wait_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.62, 0.95))
	_online_room_box.add_child(_client_wait_lbl)

	var leave_btn: Button = _make_menu_button("LEAVE LOBBY", false)
	leave_btn.pressed.connect(func() -> void:
		if _net != null:
			_net.call("leave_lobby", "")
		_refresh_online_panel()
	)
	_online_room_box.add_child(leave_btn)


func _connect_network() -> void:
	_net = get_node_or_null("/root/NetworkManager")
	if _net == null:
		return
	_net.lobby_created.connect(_on_lobby_created)
	_net.lobby_joined.connect(_on_lobby_joined)
	_net.lobby_left.connect(_on_lobby_left)
	_net.lobby_error.connect(_on_lobby_error)
	_net.upnp_status_changed.connect(_on_upnp_status_changed)
	_net.players_updated.connect(_on_players_updated)
	_net.lobby_settings_updated.connect(_on_lobby_settings_updated)
	_net.race_starting.connect(_on_race_starting)


func _select_paint(idx: int) -> void:
	GameSettings.has_user_selection = true
	GameSettings.player_paint_index = clampi(idx, 0, GameSettings.CAR_PAINTS.size() - 1)
	GameSettings.save_to_disk()
	if _car != null and _car.has_method("apply_paint_preset"):
		_car.call("apply_paint_preset", GameSettings.player_paint_index)
	_refresh_setting_buttons()
	_refresh_online_panel()


func _on_host_lobby_pressed() -> void:
	if _net == null:
		return
	_online_status_lbl.text = "Starting ENet lobby..."
	var p_name: String = _name_input.text.strip_edges() if _name_input != null else GameSettings.player_name
	_net.call("host_lobby", p_name, GameSettings.player_paint_index, true, 7777, GameSettings.selected_car_index)


func _on_join_by_code_pressed() -> void:
	if _net == null or _code_input == null:
		return
	var code_txt: String = _code_input.text.strip_edges()
	var p_name: String = _name_input.text.strip_edges() if _name_input != null else GameSettings.player_name
	_online_status_lbl.text = "Connecting..."
	_net.call("join_lobby_by_code", code_txt, p_name, GameSettings.player_paint_index, GameSettings.selected_car_index)


func _refresh_online_panel() -> void:
	if _online_panel == null:
		return
	for i: int in range(_paint_buttons.size()):
		_paint_buttons[i].button_pressed = (GameSettings.player_paint_index == i)

	var online_now: bool = _net != null and bool(_net.call("is_online"))
	_online_connect_box.visible = not online_now
	_online_room_box.visible = online_now
	if not online_now:
		return

	var is_host_role: bool = bool(_net.call("is_host"))
	var r_code: String = String(_net.get("room_code"))
	var o_code: String = String(_net.get("online_code"))
	var using_web_relay: bool = _net.has_method("is_using_web_relay") and bool(_net.call("is_using_web_relay"))
	if using_web_relay:
		_lan_code_lbl.text = "WEB LOBBY CODE: %s" % (r_code if not r_code.is_empty() else "---")
		_online_code_lbl.text = "CROSS-PLAY (PC): WEB:%s" % (r_code if not r_code.is_empty() else "---")
	else:
		_lan_code_lbl.text = "LAN CODE: %s" % (r_code if not r_code.is_empty() else "---")
		_online_code_lbl.text = "ONLINE CODE: %s" % o_code
	_upnp_lbl.text = String(_net.get("upnp_status"))
	_room_host_settings_box.visible = is_host_role
	_start_online_btn.visible = is_host_role
	_client_wait_lbl.visible = not is_host_role

	for i: int in range(_room_tod_buttons.size()):
		_room_tod_buttons[i].button_pressed = (GameSettings.time_of_day == i)
	for i: int in range(_room_traffic_buttons.size()):
		_room_traffic_buttons[i].button_pressed = (GameSettings.traffic_density == i)

	for child: Node in _players_list_box.get_children():
		child.queue_free()
	var p_dict: Dictionary = _net.get("players") as Dictionary
	_players_header_lbl.text = "PLAYERS (%d / 8)" % p_dict.size()
	for pid_v: Variant in p_dict.keys():
		var info: Dictionary = p_dict[pid_v] as Dictionary
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var swatch: ColorRect = ColorRect.new()
		swatch.custom_minimum_size = Vector2(14, 14)
		var preset: Dictionary = GameSettings.get_paint_preset(int(info.get("paint_index", 0)))
		swatch.color = preset["base"] as Color
		row.add_child(swatch)
		var lbl: Label = Label.new()
		var host_tag: String = " [HOST]" if bool(info.get("is_host", false)) else ""
		lbl.text = "%s%s" % [String(info.get("name", "Driver")), host_tag]
		lbl.add_theme_font_size_override("font_size", 14)
		row.add_child(lbl)
		_players_list_box.add_child(row)


func _on_lobby_created(_room_c: String, _online_c: String) -> void:
	_online_status_lbl.text = ""
	_show_panel("online")


func _on_lobby_joined(_host_id: int) -> void:
	_online_status_lbl.text = ""
	_show_panel("online")


func _on_lobby_left(reason: String) -> void:
	if _online_status_lbl != null and not reason.is_empty():
		_online_status_lbl.text = reason
	_refresh_online_panel()


func _on_lobby_error(msg: String) -> void:
	if _online_status_lbl != null:
		_online_status_lbl.text = msg
	_refresh_online_panel()


func _on_upnp_status_changed(_status_text: String, _updated_online_code: String) -> void:
	_refresh_online_panel()


func _on_players_updated(_players_dict: Dictionary) -> void:
	_refresh_online_panel()


func _on_lobby_settings_updated(tod: int, _density: int) -> void:
	if _tod != null:
		_tod.set("time_of_day", tod)
	_refresh_setting_buttons()
	_refresh_online_panel()


func _on_race_starting() -> void:
	GameSettings.has_user_selection = true
	get_tree().change_scene_to_file(MAIN_GAME_SCENE)
