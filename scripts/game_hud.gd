extends CanvasLayer

## Remade JDM Street-Racing HUD (layer = 20):
## - Custom-drawn JdmTachometer (RPM arc, needle, KM/H, Gear, Turbo Boost, NOS)
## - Custom-drawn TokyoMinimap (C1 loop, Open-World streets, Tokyo Bay, traffic & remote players)
## - District name pill, Lap/Best timer, Near-Miss & Drift combo scoring, Online Standings & Countdown
## - [Esc] Pause Menu (Camera, Time, Quality, Traffic, Quick-Warp, Lobby Code)

const GameSettings = preload("res://scripts/game_settings.gd")
const CarCatalog = preload("res://scripts/car_catalog.gd")
const MAIN_MENU_SCENE: String = "res://scenes/main_menu.tscn"


class JdmTachometer extends Control:
	var speed_kmh: float = 0.0
	var rpm: float = 950.0
	var gear: int = 1
	var auto_shift: bool = true
	var boost_bar: float = 0.0
	var max_boost_bar: float = 1.10
	var max_rpm: float = 8500.0
	var redline_rpm: float = 7200.0
	var is_hybrid: bool = false
	var car_name: String = "Ferrari F40"
	var drivetrain_label: String = "RWD"
	var nos_charge: float = 1.0
	var nos_active: bool = false

	func _draw() -> void:
		var c: Vector2 = Vector2(size.x * 0.52, size.y * 0.50)
		var r: float = minf(size.x, size.y) * 0.42

		# Smoked-glass dial backing & subtle amber rim
		draw_circle(c, r + 8.0, Color(0.025, 0.03, 0.04, 0.84))
		draw_arc(c, r + 8.0, 0.0, TAU, 48, Color(1.0, 0.78, 0.40, 0.42), 2.0, true)

		var start_a: float = deg_to_rad(135.0)
		var span_a: float = deg_to_rad(250.0)
		var dial_max: float = maxf(max_rpm, 7000.0)
		var dial_red: float = clampf(redline_rpm, 5000.0, dial_max)

		# Base RPM track & dynamic redline zone
		draw_arc(c, r - 6.0, start_a, start_a + span_a, 44, Color(0.18, 0.20, 0.24, 0.65), 7.0, true)
		var red_start: float = start_a + span_a * (dial_red / dial_max)
		draw_arc(c, r - 6.0, red_start, start_a + span_a, 14, Color(0.95, 0.16, 0.14, 0.85), 7.0, true)

		# Active RPM sweep
		var rpm_t: float = clampf(rpm / dial_max, 0.0, 1.0)
		var active_col: Color = Color(1.0, 0.22, 0.16, 0.95) if rpm >= dial_red else Color(1.0, 0.76, 0.30, 0.95)
		draw_arc(c, r - 6.0, start_a, start_a + span_a * rpm_t, 40, active_col, 7.0, true)

		# Major tick marks every 1000 RPM
		var font: Font = ThemeDB.fallback_font
		var max_k: int = int(floorf(dial_max / 1000.0))
		for k: int in range(0, max_k + 1):
			var kt: float = float(k * 1000) / dial_max
			var a: float = start_a + span_a * kt
			var dir: Vector2 = Vector2(cos(a), sin(a))
			var tick_col: Color = Color(1.0, 0.32, 0.24, 0.95) if float(k * 1000) >= dial_red - 300.0 else Color(0.88, 0.88, 0.90, 0.85)
			draw_line(c + dir * (r - 15.0), c + dir * (r - 2.0), tick_col, 2.0, true)
			if font != null:
				var lbl_pos: Vector2 = c + dir * (r - 26.0) + Vector2(-4.0, 4.0)
				draw_string(font, lbl_pos, str(k), HORIZONTAL_ALIGNMENT_CENTER, -1, 11, tick_col)

		# Twin-Turbo Boost / Hybrid E-PWR outer mini-arc (bottom-left) & NOS cyan arc (right)
		if max_boost_bar > 0.01:
			var boost_t: float = clampf(boost_bar / maxf(max_boost_bar, 0.25), 0.0, 1.0)
			draw_arc(c, r + 2.0, deg_to_rad(138.0), deg_to_rad(195.0), 16, Color(0.22, 0.22, 0.26, 0.5), 3.0, true)
			if boost_t > 0.01:
				var b_col: Color = Color(0.30, 0.92, 0.65, 0.95) if is_hybrid else Color(1.0, 0.52, 0.12, 0.95)
				draw_arc(c, r + 2.0, deg_to_rad(138.0), deg_to_rad(138.0 + 57.0 * boost_t), 16, b_col, 3.5, true)

		var nos_a0: float = deg_to_rad(30.0)
		var nos_a1: float = deg_to_rad(95.0)
		draw_arc(c, r + 2.0, nos_a0, nos_a1, 16, Color(0.14, 0.24, 0.30, 0.55), 3.5, true)
		var nos_col: Color = Color(0.35, 0.92, 1.0, 1.0) if nos_active else Color(0.14, 0.72, 0.95, 0.92)
		if nos_charge > 0.01:
			draw_arc(c, r + 2.0, nos_a1 - 65.0 * deg_to_rad(1.0) * nos_charge, nos_a1, 16, nos_col, 4.0, true)

		# Animated Needle
		var needle_a: float = start_a + span_a * rpm_t
		var ndir: Vector2 = Vector2(cos(needle_a), sin(needle_a))
		draw_line(c - ndir * 12.0, c + ndir * (r - 12.0), Color(1.0, 0.24, 0.16, 1.0), 2.8, true)
		draw_circle(c, 7.0, Color(0.14, 0.15, 0.18, 1.0))

		# Digital Speed, Gear, Powertrain tag, & Car Name
		if font != null:
			var spd_str: String = "%03d" % int(roundf(speed_kmh))
			draw_string(font, c + Vector2(-38.0, 32.0), spd_str, HORIZONTAL_ALIGNMENT_CENTER, 76, 30, Color(0.98, 0.96, 0.92, 1.0))
			draw_string(font, c + Vector2(-22.0, 46.0), "KM/H", HORIZONTAL_ALIGNMENT_CENTER, 44, 10, Color(0.75, 0.78, 0.84, 0.85))
			var g_str: String = "R" if gear < 0 else str(gear)
			var mode_str: String = "A" if auto_shift else "M"
			draw_string(font, c + Vector2(22.0, 4.0), "%s%s" % [g_str, mode_str], HORIZONTAL_ALIGNMENT_CENTER, 34, 18, Color(1.0, 0.80, 0.38, 1.0))
			var pwr_tag: String = "E-PWR" if is_hybrid else ("BOOST" if max_boost_bar > 0.01 else "N/A V12")
			var pwr_col: Color = Color(0.32, 0.92, 0.65, 0.92) if is_hybrid else (Color(1.0, 0.62, 0.22, 0.92) if max_boost_bar > 0.01 else Color(1.0, 0.82, 0.40, 0.92))
			draw_string(font, c + Vector2(-r + 4.0, r - 6.0), pwr_tag, HORIZONTAL_ALIGNMENT_LEFT, 68, 9, pwr_col)
			draw_string(font, c + Vector2(18.0, r - 6.0), "NOS", HORIZONTAL_ALIGNMENT_LEFT, 40, 10, nos_col)
			var caption: String = "%s [%s]" % [car_name.to_upper(), drivetrain_label]
			draw_string(font, Vector2(0.0, size.y - 4.0), caption, HORIZONTAL_ALIGNMENT_CENTER, int(size.x), 10, Color(0.94, 0.86, 0.66, 0.90))


class TokyoMinimap extends Control:
	var player_pos: Vector3 = Vector3.ZERO
	var player_fwd: Vector3 = Vector3(0.0, 0.0, 1.0)
	var street_segments: Array[Dictionary] = []
	var traffic_positions: Array[Vector3] = []
	var remote_positions: Array[Vector3] = []
	var map_scale: float = 0.24 # pixels per meter

	func _world_to_map(wx: float, wz: float, center: Vector2) -> Vector2:
		var dx: float = wx - player_pos.x
		var dz: float = wz - player_pos.z
		return center + Vector2(dx * map_scale, dz * map_scale)

	func _draw() -> void:
		var rect: Rect2 = Rect2(Vector2.ZERO, size)
		draw_rect(rect, Color(0.025, 0.032, 0.045, 0.82), true)
		draw_rect(rect, Color(1.0, 0.78, 0.40, 0.50), false, 1.5)

		var c: Vector2 = size * 0.5
		# Schwarzwald West Forest region (X < -522)
		var forest_x: float = clampf(c.x + (-522.0 - player_pos.x) * map_scale, 0.0, size.x)
		if forest_x > 0.0:
			draw_rect(Rect2(0.0, 0.0, forest_x, size.y), Color(0.04, 0.12, 0.06, 0.65), true)
		# Titisee Alpine Lake region (X > 266)
		var bay_x: float = clampf(c.x + (266.0 - player_pos.x) * map_scale, 0.0, size.x)
		if bay_x < size.x:
			draw_rect(Rect2(bay_x, 0.0, size.x - bay_x, size.y), Color(0.04, 0.14, 0.24, 0.82), true)

		# Open-World Autobahns, forest roads, streets & ramps
		for seg: Dictionary in street_segments:
			var a2: Vector2 = seg["from"] as Vector2
			var b2: Vector2 = seg["to"] as Vector2
			var p0: Vector2 = _world_to_map(a2.x, a2.y, c)
			var p1: Vector2 = _world_to_map(b2.x, b2.y, c)
			var kind: String = String(seg.get("kind", "street"))
			var col: Color = Color(0.18, 0.56, 0.96, 0.88) if kind == "autobahn" else (
				Color(0.24, 0.64, 0.36, 0.85) if kind == "forest_road" else (
				Color(0.20, 0.58, 0.92, 0.72) if kind == "plaza" else (
				Color(1.0, 0.65, 0.22, 0.88) if kind == "ramp" else Color(0.52, 0.56, 0.62, 0.78))))
			var lw: float = clampf(float(seg.get("width", 18.0)) * map_scale * 0.45, 2.0, 14.0)
			draw_line(p0, p1, col, lw, true)

		# Shutoku C1 elevated oval outline (X=0 & X=-360, Z=-450..+450, R=180)
		var c1_col: Color = Color(1.0, 0.78, 0.34, 0.92)
		draw_line(_world_to_map(0.0, -450.0, c), _world_to_map(0.0, 450.0, c), c1_col, 2.6, true)
		draw_line(_world_to_map(-360.0, -450.0, c), _world_to_map(-360.0, 450.0, c), c1_col, 2.6, true)
		draw_arc(_world_to_map(-180.0, 450.0, c), 180.0 * map_scale, 0.0, PI, 20, c1_col, 2.6, true)
		draw_arc(_world_to_map(-180.0, -450.0, c), 180.0 * map_scale, PI, TAU, 20, c1_col, 2.6, true)

		# Traffic & Remote player blips
		for tp: Vector3 in traffic_positions:
			var mp: Vector2 = _world_to_map(tp.x, tp.z, c)
			if rect.has_point(mp):
				draw_circle(mp, 2.5, Color(1.0, 0.45, 0.28, 0.85))
		for rp: Vector3 in remote_positions:
			var mp: Vector2 = _world_to_map(rp.x, rp.z, c)
			if rect.has_point(mp):
				draw_circle(mp, 3.8, Color(0.25, 0.88, 1.0, 0.98))

		# Player triangle at center
		var f2: Vector2 = Vector2(player_fwd.x, player_fwd.z).normalized()
		if f2.length_squared() < 0.01:
			f2 = Vector2(0.0, 1.0)
		var r2: Vector2 = Vector2(-f2.y, f2.x)
		var pts: PackedVector2Array = PackedVector2Array([c + f2 * 7.5, c - f2 * 5.0 + r2 * 4.5, c - f2 * 5.0 - r2 * 4.5])
		draw_colored_polygon(pts, Color(1.0, 0.92, 0.55, 1.0))


var _chase_cam: Node = null
var _tod: Node = null
var _traffic_manager: Node = null
var _player_car: Node = null
var _track_node: Node = null
var _open_world: Node = null
var _online_session: Node = null
var _net: Node = null

var _toast_label: Label
var _online_badge: Label
var _toast_timer: float = 0.0

var _tacho: JdmTachometer
var _minimap: TokyoMinimap
var _district_label: Label
var _lap_label: Label
var _combo_label: Label
var _drift_label: Label
var _standings_label: Label
var _wrong_way_label: Label
var _countdown_label: Label

var _lap_time: float = 0.0
var _best_lap_time: float = -1.0
var _lap_count: int = 1
var _last_track_dist: float = -1.0
var _peak_speed_kmh: float = 0.0
var _combo_count: int = 0
var _combo_score: int = 0
var _combo_timer: float = 0.0
var _active_drift_pts: float = 0.0
var _badge_refresh_timer: float = 0.0

var _online_pause_open: bool = false
var _pause_backdrop: ColorRect
var _pause_cam_btn: Button
var _pause_car_btn: Button
var _pause_tod_btn: Button
var _pause_gfx_btn: Button
var _pause_traffic_btn: Button
var _pause_warp_btn: Button
var _pause_copy_code_btn: Button
var _pause_menu_btn: Button


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 20

	var root_node: Node = get_parent()
	if root_node != null:
		_chase_cam = root_node.find_child("ChaseCamera", true, false)
		_tod = root_node.get_node_or_null("TimeOfDay")
		_traffic_manager = root_node.get_node_or_null("TrafficManager")
		_player_car = root_node.get_node_or_null("PlayerCar")
		_track_node = root_node.get_node_or_null("TrackShutoku")
		_open_world = root_node.get_node_or_null("TokyoOpenWorld")
		_online_session = root_node.get_node_or_null("OnlineSession")

	_net = get_node_or_null("/root/NetworkManager")
	if _net != null and _net.players_updated != null:
		_net.players_updated.connect(_on_net_players_updated)

	if _chase_cam != null and _chase_cam.has_signal("camera_mode_changed"):
		_chase_cam.connect("camera_mode_changed", _on_camera_mode_changed)
	if _traffic_manager != null and _traffic_manager.has_signal("near_miss_triggered"):
		_traffic_manager.connect("near_miss_triggered", _on_near_miss_triggered)
	if _online_session != null and _online_session.has_signal("countdown_changed"):
		_online_session.connect("countdown_changed", _on_countdown_changed)

	_build_overlay()
	_refresh_pause_labels()
	_refresh_online_badge()


func _exit_tree() -> void:
	if _net != null and is_instance_valid(_net) and _net.players_updated.is_connected(_on_net_players_updated):
		_net.players_updated.disconnect(_on_net_players_updated)


func _process(delta: float) -> void:
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0:
			_toast_label.visible = false
		elif _toast_timer < 0.4:
			_toast_label.modulate.a = clampf(_toast_timer / 0.4, 0.0, 1.0)
		else:
			_toast_label.modulate.a = 1.0

	if not get_tree().paused and not _online_pause_open:
		_update_live_hud(delta)
	_badge_refresh_timer += delta
	if _badge_refresh_timer >= 0.4:
		_badge_refresh_timer = 0.0
		if _net != null and bool(_net.call("is_online")):
			_refresh_online_badge()
			_refresh_standings()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_ev: InputEventKey = event as InputEventKey
		if key_ev.pressed and not key_ev.echo and key_ev.physical_keycode == KEY_ESCAPE:
			_toggle_pause()
			get_viewport().set_input_as_handled()


func _build_overlay() -> void:
	_toast_label = Label.new()
	_toast_label.visible = false
	_toast_label.anchor_left = 1.0
	_toast_label.anchor_right = 1.0
	_toast_label.offset_left = -420.0
	_toast_label.offset_top = 24.0
	_toast_label.offset_right = -24.0
	_toast_label.offset_bottom = 58.0
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_toast_label.add_theme_font_size_override("font_size", 18)
	_toast_label.add_theme_color_override("font_color", Color(1.0, 0.88, 0.62, 1.0))
	add_child(_toast_label)

	_online_badge = Label.new()
	_online_badge.visible = false
	_online_badge.position = Vector2(24.0, 20.0)
	_online_badge.add_theme_font_size_override("font_size", 15)
	_online_badge.add_theme_color_override("font_color", Color(1.0, 0.88, 0.62, 0.95))
	add_child(_online_badge)

	_build_telemetry_hud()

	_pause_backdrop = ColorRect.new()
	_pause_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_backdrop.color = Color(0.02, 0.02, 0.03, 0.68)
	_pause_backdrop.visible = false
	add_child(_pause_backdrop)

	var center: CenterContainer = CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_backdrop.add_child(center)

	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.045, 0.055, 0.94)
	style.border_color = Color(1.0, 0.80, 0.42, 0.60)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(26)

	var panel: PanelContainer = PanelContainer.new()
	panel.add_theme_stylebox_override("panel", style)
	panel.custom_minimum_size = Vector2(360, 0)
	center.add_child(panel)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	panel.add_child(vbox)

	var title: Label = Label.new()
	title.text = "PAUSED"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 26)
	title.add_theme_color_override("font_color", Color(1.0, 0.88, 0.62, 1.0))
	vbox.add_child(title)

	var resume_btn: Button = Button.new()
	resume_btn.text = "RESUME"
	resume_btn.custom_minimum_size = Vector2(0, 38)
	resume_btn.pressed.connect(_toggle_pause)
	vbox.add_child(resume_btn)

	_pause_cam_btn = Button.new()
	_pause_cam_btn.custom_minimum_size = Vector2(0, 38)
	_pause_cam_btn.pressed.connect(_on_pause_cycle_cam)
	vbox.add_child(_pause_cam_btn)

	_pause_car_btn = Button.new()
	_pause_car_btn.custom_minimum_size = Vector2(0, 38)
	_pause_car_btn.pressed.connect(_on_pause_cycle_car)
	vbox.add_child(_pause_car_btn)

	_pause_tod_btn = Button.new()
	_pause_tod_btn.custom_minimum_size = Vector2(0, 38)
	_pause_tod_btn.pressed.connect(_on_pause_cycle_tod)
	vbox.add_child(_pause_tod_btn)

	_pause_gfx_btn = Button.new()
	_pause_gfx_btn.custom_minimum_size = Vector2(0, 38)
	_pause_gfx_btn.pressed.connect(_on_pause_cycle_gfx)
	vbox.add_child(_pause_gfx_btn)

	_pause_traffic_btn = Button.new()
	_pause_traffic_btn.custom_minimum_size = Vector2(0, 38)
	_pause_traffic_btn.pressed.connect(_on_pause_cycle_traffic)
	vbox.add_child(_pause_traffic_btn)

	_pause_warp_btn = Button.new()
	_pause_warp_btn.text = "WARP: AUTOBAHN RASTSTATTE"
	_pause_warp_btn.custom_minimum_size = Vector2(0, 38)
	_pause_warp_btn.pressed.connect(_on_pause_warp)
	vbox.add_child(_pause_warp_btn)

	_pause_copy_code_btn = Button.new()
	_pause_copy_code_btn.text = "COPY LOBBY CODE"
	_pause_copy_code_btn.custom_minimum_size = Vector2(0, 38)
	_pause_copy_code_btn.visible = false
	_pause_copy_code_btn.pressed.connect(_on_copy_lobby_code)
	vbox.add_child(_pause_copy_code_btn)

	_pause_menu_btn = Button.new()
	_pause_menu_btn.text = "MAIN MENU"
	_pause_menu_btn.custom_minimum_size = Vector2(0, 38)
	_pause_menu_btn.pressed.connect(_on_return_to_menu)
	vbox.add_child(_pause_menu_btn)


func _build_telemetry_hud() -> void:
	_lap_label = Label.new()
	_lap_label.anchor_left = 1.0
	_lap_label.anchor_right = 1.0
	_lap_label.offset_left = -350.0
	_lap_label.offset_top = 62.0
	_lap_label.offset_right = -24.0
	_lap_label.offset_bottom = 115.0
	_lap_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_lap_label.add_theme_font_size_override("font_size", 14)
	_lap_label.add_theme_color_override("font_color", Color(0.92, 0.90, 0.86, 0.92))
	add_child(_lap_label)

	_combo_label = Label.new()
	_combo_label.position = Vector2(24.0, 48.0)
	_combo_label.add_theme_font_size_override("font_size", 16)
	_combo_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.36, 0.95))
	_combo_label.visible = false
	add_child(_combo_label)

	_drift_label = Label.new()
	_drift_label.anchor_left = 0.5
	_drift_label.anchor_right = 0.5
	_drift_label.offset_left = -140.0
	_drift_label.offset_right = 140.0
	_drift_label.offset_top = 48.0
	_drift_label.offset_bottom = 82.0
	_drift_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_drift_label.add_theme_font_size_override("font_size", 22)
	_drift_label.add_theme_color_override("font_color", Color(0.38, 0.92, 1.0, 1.0))
	_drift_label.visible = false
	add_child(_drift_label)

	_standings_label = Label.new()
	_standings_label.position = Vector2(24.0, 76.0)
	_standings_label.add_theme_font_size_override("font_size", 13)
	_standings_label.add_theme_color_override("font_color", Color(0.84, 0.90, 0.98, 0.92))
	_standings_label.visible = false
	add_child(_standings_label)

	_wrong_way_label = Label.new()
	_wrong_way_label.anchor_left = 0.5
	_wrong_way_label.anchor_right = 0.5
	_wrong_way_label.offset_left = -150.0
	_wrong_way_label.offset_right = 150.0
	_wrong_way_label.offset_top = 92.0
	_wrong_way_label.offset_bottom = 128.0
	_wrong_way_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_wrong_way_label.text = "WRONG WAY (R TO RESET)"
	_wrong_way_label.add_theme_font_size_override("font_size", 20)
	_wrong_way_label.add_theme_color_override("font_color", Color(1.0, 0.25, 0.20, 1.0))
	_wrong_way_label.visible = false
	add_child(_wrong_way_label)

	_countdown_label = Label.new()
	_countdown_label.anchor_left = 0.5
	_countdown_label.anchor_right = 0.5
	_countdown_label.anchor_top = 0.35
	_countdown_label.anchor_bottom = 0.48
	_countdown_label.offset_left = -160.0
	_countdown_label.offset_right = 160.0
	_countdown_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_countdown_label.add_theme_font_size_override("font_size", 58)
	_countdown_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.38, 1.0))
	_countdown_label.visible = false
	add_child(_countdown_label)

	# Bottom-left Tokyo Minimap + District pill
	_minimap = TokyoMinimap.new()
	_minimap.name = "TokyoMinimap"
	_minimap.clip_contents = true
	_minimap.anchor_top = 1.0
	_minimap.anchor_bottom = 1.0
	_minimap.offset_left = 24.0
	_minimap.offset_top = -220.0
	_minimap.offset_right = 220.0
	_minimap.offset_bottom = -24.0
	if _open_world != null and _open_world.has_method("get_minimap_roads"):
		_minimap.street_segments = _open_world.call("get_minimap_roads")
	add_child(_minimap)

	_district_label = Label.new()
	_district_label.anchor_top = 1.0
	_district_label.anchor_bottom = 1.0
	_district_label.offset_left = 24.0
	_district_label.offset_top = -246.0
	_district_label.offset_right = 280.0
	_district_label.offset_bottom = -222.0
	_district_label.text = "AUTOBAHN A81 SCHWARZWALD"
	_district_label.add_theme_font_size_override("font_size", 13)
	_district_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.48, 0.96))
	add_child(_district_label)

	# Bottom-right Custom JDM Tachometer
	_tacho = JdmTachometer.new()
	_tacho.name = "JdmTachometer"
	_tacho.anchor_left = 1.0
	_tacho.anchor_right = 1.0
	_tacho.anchor_top = 1.0
	_tacho.anchor_bottom = 1.0
	_tacho.offset_left = -278.0
	_tacho.offset_top = -256.0
	_tacho.offset_right = -22.0
	_tacho.offset_bottom = -20.0
	add_child(_tacho)


func _on_camera_mode_changed(_mode_index: int, mode_name: String) -> void:
	if _toast_label == null:
		return
	_toast_label.text = "CAMERA: %s" % mode_name.to_upper()
	_toast_label.add_theme_color_override("font_color", Color(1.0, 0.88, 0.62, 1.0))
	_toast_label.modulate.a = 1.0
	_toast_label.visible = true
	_toast_timer = 1.8
	_refresh_pause_labels()


func _on_near_miss_triggered(speed_kmh: float, clearance_m: float) -> void:
	_combo_count += 1
	_combo_timer = 4.5
	var pts: int = int(roundf(speed_kmh * (1.0 + clampf(1.5 - clearance_m, 0.2, 1.4)))) * _combo_count
	_combo_score += pts
	if _player_car != null and _player_car.has_method("add_nos_charge"):
		_player_car.call("add_nos_charge", 0.16)
	if _toast_label == null:
		return
	_toast_label.text = "NEAR MISS! x%d (%.0f KM/H, +%d)" % [_combo_count, speed_kmh, pts]
	_toast_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.36, 1.0))
	_toast_label.modulate.a = 1.0
	_toast_label.visible = true
	_toast_timer = 1.8


func _on_countdown_changed(text: String) -> void:
	if _countdown_label == null:
		return
	_countdown_label.visible = not text.is_empty()
	_countdown_label.text = text


func _toggle_pause() -> void:
	var is_online_mode: bool = _net != null and bool(_net.call("is_online"))
	if is_online_mode:
		_online_pause_open = not _online_pause_open
		_pause_backdrop.visible = _online_pause_open
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		if _player_car != null and _player_car.has_method("set_driving_input_blocked"):
			_player_car.call("set_driving_input_blocked", _online_pause_open)
		if _online_pause_open:
			_refresh_pause_labels()
		return

	var next_paused: bool = not get_tree().paused
	get_tree().paused = next_paused
	_pause_backdrop.visible = next_paused
	if next_paused:
		_refresh_pause_labels()


func _refresh_pause_labels() -> void:
	var is_online_mode: bool = _net != null and bool(_net.call("is_online"))
	var is_client_role: bool = _net != null and bool(_net.call("is_client"))
	if _pause_cam_btn != null:
		var cam_idx: int = GameSettings.camera_mode
		if _chase_cam != null and "camera_mode" in _chase_cam:
			cam_idx = int(_chase_cam.get("camera_mode"))
		_pause_cam_btn.text = "CAMERA: %s (C)" % GameSettings.get_camera_mode_name(cam_idx)
	if _pause_car_btn != null:
		_pause_car_btn.visible = not is_online_mode
		var spec: Dictionary = CarCatalog.get_car(GameSettings.selected_car_index)
		_pause_car_btn.text = "CAR: %s" % String(spec.get("short_name", "Ferrari F40")).to_upper()
	if _pause_tod_btn != null:
		var tod_idx: int = GameSettings.time_of_day
		if _tod != null and "time_of_day" in _tod:
			tod_idx = int(_tod.get("time_of_day"))
		_pause_tod_btn.text = "TIME: %s (T)" % GameSettings.get_time_of_day_name(tod_idx)
		_pause_tod_btn.disabled = is_client_role
	if _pause_gfx_btn != null:
		_pause_gfx_btn.text = "QUALITY: %s" % GameSettings.get_graphics_quality_name(GameSettings.graphics_quality).to_upper()
	if _pause_traffic_btn != null:
		var density_idx: int = GameSettings.traffic_density
		_pause_traffic_btn.text = "TRAFFIC: %s" % GameSettings.get_traffic_density_name(density_idx).to_upper()
		_pause_traffic_btn.disabled = is_client_role
	if _pause_warp_btn != null and _player_car != null:
		var on_c1: bool = (_player_car as Node3D).global_position.y > -8.0
		_pause_warp_btn.text = "WARP: AUTOBAHN RASTSTATTE" if on_c1 else "WARP: AUTOBAHN A81"
	if _pause_copy_code_btn != null:
		_pause_copy_code_btn.visible = is_online_mode
		if is_online_mode:
			_pause_copy_code_btn.text = "COPY CODE (%s)" % String(_net.get("online_code"))
	if _pause_menu_btn != null:
		_pause_menu_btn.text = "LEAVE LOBBY & MENU" if is_online_mode else "MAIN MENU"


func _refresh_online_badge() -> void:
	if _online_badge == null:
		return
	var is_online_mode: bool = _net != null and bool(_net.call("is_online"))
	_online_badge.visible = is_online_mode
	if is_online_mode:
		var r_code: String = String(_net.get("room_code"))
		var o_code: String = String(_net.get("online_code"))
		var shown_code: String = r_code if not r_code.is_empty() else o_code
		var p_count: int = int(_net.call("get_player_count"))
		var ping_str: String = ""
		if _net.has_method("get_ping_ms"):
			var ping_ms: int = int(_net.call("get_ping_ms"))
			if ping_ms >= 0:
				ping_str = "  |  %d MS" % ping_ms
		_online_badge.text = "ONLINE  |  CODE: %s  |  PLAYERS: %d/8%s" % [shown_code, p_count, ping_str]


func _refresh_standings() -> void:
	if _standings_label == null:
		return
	if _online_session == null or not _online_session.has_method("get_standings"):
		_standings_label.visible = false
		return
	var rows: Array = _online_session.call("get_standings") as Array
	_standings_label.visible = rows.size() > 1
	if not _standings_label.visible:
		return
	var lines: Array[String] = []
	for r: Variant in rows:
		var d: Dictionary = r as Dictionary
		lines.append(String(d.get("label", "")))
	_standings_label.text = "\n".join(lines)


func _on_net_players_updated(_players_dict: Dictionary) -> void:
	_refresh_online_badge()


func _on_copy_lobby_code() -> void:
	if _net != null:
		DisplayServer.clipboard_set(String(_net.get("online_code")))


func _on_pause_cycle_cam() -> void:
	if _chase_cam != null and _chase_cam.has_method("cycle_camera_mode"):
		_chase_cam.call("cycle_camera_mode")
	_refresh_pause_labels()


func _on_pause_cycle_car() -> void:
	if _net != null and bool(_net.call("is_online")):
		return
	var next_car: int = (GameSettings.selected_car_index + 1) % CarCatalog.get_car_count()
	GameSettings.has_user_selection = true
	GameSettings.selected_car_index = next_car
	GameSettings.save_to_disk()
	if _player_car != null and _player_car.has_method("apply_car_spec"):
		_player_car.call("apply_car_spec", next_car, true)
	_refresh_pause_labels()


func _on_pause_cycle_tod() -> void:
	if _net != null and bool(_net.call("is_client")):
		return
	if _tod != null and "time_of_day" in _tod:
		var next_tod: int = (int(_tod.get("time_of_day")) + 1) % 4
		GameSettings.has_user_selection = true
		GameSettings.time_of_day = next_tod
		_tod.set("time_of_day", next_tod)
		if _net != null and bool(_net.call("is_host")):
			_net.call("host_update_lobby_settings", next_tod, GameSettings.traffic_density)
	_refresh_pause_labels()


func _on_pause_cycle_gfx() -> void:
	GameSettings.has_user_selection = true
	GameSettings.graphics_quality = (GameSettings.graphics_quality + 1) % 3
	if _tod != null and _tod.has_method("apply_time_of_day"):
		_tod.call("apply_time_of_day")
	GameSettings.save_to_disk()
	_refresh_pause_labels()


func _on_pause_cycle_traffic() -> void:
	if _net != null and bool(_net.call("is_client")):
		return
	var next_density: int = (GameSettings.traffic_density + 1) % 4
	GameSettings.has_user_selection = true
	GameSettings.traffic_density = next_density
	if _traffic_manager == null and get_parent() != null:
		_traffic_manager = get_parent().get_node_or_null("TrafficManager")
	if _traffic_manager != null and _traffic_manager.has_method("set_traffic_density"):
		_traffic_manager.call("set_traffic_density", next_density)
	if _net != null and bool(_net.call("is_host")):
		_net.call("host_update_lobby_settings", GameSettings.time_of_day, next_density)
	_refresh_pause_labels()


func _on_pause_warp() -> void:
	if _player_car == null:
		return
	var car_rb: RigidBody3D = _player_car as RigidBody3D
	var on_c1: bool = car_rb.global_position.y > -8.0
	car_rb.linear_velocity = Vector3.ZERO
	car_rb.angular_velocity = Vector3.ZERO
	if on_c1:
		car_rb.global_transform = Transform3D(Basis.IDENTITY, Vector3(-65.0, -17.35, 140.0))
	else:
		car_rb.global_transform = Transform3D(Basis.IDENTITY, Vector3(2.6, 0.45, -360.0))
	_toggle_pause()


func _on_return_to_menu() -> void:
	_online_pause_open = false
	get_tree().paused = false
	if _player_car != null and _player_car.has_method("set_driving_input_blocked"):
		_player_car.call("set_driving_input_blocked", false)
	if _net != null and bool(_net.call("is_online")):
		_net.call("leave_lobby", "")
	get_tree().change_scene_to_file(MAIN_MENU_SCENE)


func _update_live_hud(delta: float) -> void:
	if _player_car == null or not ("current_speed_kmh" in _player_car):
		return
	var spd: float = float(_player_car.get("current_speed_kmh"))
	var rpm: float = float(_player_car.get("current_rpm"))
	var gear: int = int(_player_car.get("current_gear"))
	var boost: float = float(_player_car.get("current_boost_bar"))
	var is_auto: bool = bool(_player_car.get("auto_shift"))
	var nos_c: float = float(_player_car.get("nos_charge")) if "nos_charge" in _player_car else 1.0
	var nos_act: bool = bool(_player_car.get("is_nos_active")) if "is_nos_active" in _player_car else false
	var drifting: bool = bool(_player_car.get("is_drifting")) if "is_drifting" in _player_car else false
	_peak_speed_kmh = maxf(_peak_speed_kmh, spd)

	if _tacho != null:
		_tacho.speed_kmh = spd
		_tacho.rpm = rpm
		_tacho.gear = gear
		_tacho.auto_shift = is_auto
		_tacho.boost_bar = boost
		_tacho.max_boost_bar = float(_player_car.get("max_boost_bar")) if "max_boost_bar" in _player_car else 1.10
		var r_line: float = float(_player_car.get("redline_rpm")) if "redline_rpm" in _player_car else 7750.0
		_tacho.redline_rpm = r_line - 350.0
		_tacho.max_rpm = ceilf((r_line + 500.0) / 1000.0) * 1000.0
		_tacho.is_hybrid = (float(_player_car.get("electric_torque_nm")) > 0.0) if "electric_torque_nm" in _player_car else false
		var c_idx: int = int(_player_car.get("current_car_index")) if "current_car_index" in _player_car else GameSettings.selected_car_index
		_tacho.car_name = String(CarCatalog.get_car(c_idx).get("short_name", "Ferrari F40"))
		_tacho.drivetrain_label = String(_player_car.get("drivetrain_label")) if "drivetrain_label" in _player_car else "RWD"
		_tacho.nos_charge = nos_c
		_tacho.nos_active = nos_act
		_tacho.queue_redraw()

	var car_pos: Vector3 = (_player_car as Node3D).global_position
	var on_elevated_c1: bool = car_pos.y > -6.0

	if _minimap != null:
		_minimap.player_pos = car_pos
		_minimap.player_fwd = (_player_car as Node3D).global_transform.basis.z
		if _open_world != null and _minimap.street_segments.is_empty() and _open_world.has_method("get_minimap_roads"):
			_minimap.street_segments = _open_world.call("get_minimap_roads")
		var t_pts: Array[Vector3] = []
		if _traffic_manager != null and "_pool" in _traffic_manager:
			for tc: Variant in _traffic_manager.get("_pool"):
				if tc is Node3D and bool(tc.get("is_active")):
					t_pts.append((tc as Node3D).global_position)
		_minimap.traffic_positions = t_pts
		var r_pts: Array[Vector3] = []
		if _online_session != null and "_remote_cars" in _online_session:
			var rdict: Dictionary = _online_session.get("_remote_cars") as Dictionary
			for rc_v: Variant in rdict.values():
				if rc_v is Node3D and is_instance_valid(rc_v):
					r_pts.append((rc_v as Node3D).global_position)
		_minimap.remote_positions = r_pts
		_minimap.queue_redraw()

	if _district_label != null and _open_world != null and _open_world.has_method("get_district_name"):
		_district_label.text = String(_open_world.call("get_district_name", car_pos))

	_lap_time += delta
	if on_elevated_c1 and _track_node != null and _track_node.has_method("project_world_position_to_track"):
		var proj: Dictionary = _track_node.call("project_world_position_to_track", car_pos)
		if not proj.is_empty():
			var d: float = float(proj["dist"])
			var loop_len: float = float(_track_node.call("get_loop_length"))
			if _last_track_dist >= 0.0 and loop_len > 100.0 and _last_track_dist > loop_len * 0.85 and d < loop_len * 0.15:
				if _lap_time > 15.0:
					_best_lap_time = _lap_time if _best_lap_time < 0.0 else minf(_best_lap_time, _lap_time)
					_lap_count += 1
				_lap_time = 0.0
			_last_track_dist = d
			if _wrong_way_label != null:
				var car_fwd: Vector3 = (_player_car as Node3D).global_transform.basis.z
				var trk_fwd: Vector3 = proj["forward"] as Vector3
				_wrong_way_label.visible = (spd > 14.0 and car_fwd.dot(trk_fwd) < -0.35)
	elif _wrong_way_label != null:
		_wrong_way_label.visible = false

	if _lap_label != null:
		var best_str: String = "--:--.--" if _best_lap_time < 0.0 else _fmt_time(_best_lap_time)
		_lap_label.text = "LAP %d  %s\nBEST %s  |  PEAK %d KM/H" % [_lap_count, _fmt_time(_lap_time), best_str, int(roundf(_peak_speed_kmh))]

	if drifting:
		_active_drift_pts += spd * 2.2 * delta
		if _drift_label != null:
			_drift_label.visible = true
			_drift_label.text = "DRIFT +%d" % int(roundf(_active_drift_pts))
	elif _active_drift_pts > 0.0:
		if _active_drift_pts >= 40.0:
			_combo_score += int(roundf(_active_drift_pts))
		_active_drift_pts = 0.0
		if _drift_label != null:
			_drift_label.visible = false

	if _combo_timer > 0.0:
		_combo_timer -= delta
		if _combo_timer <= 0.0:
			_combo_count = 0
	if _combo_label != null:
		_combo_label.visible = (_combo_score > 0)
		if _combo_label.visible:
			var mult_tag: String = ("  |  STREAK x%d" % _combo_count) if _combo_count > 0 else ""
			_combo_label.text = "SCORE: %d%s" % [_combo_score, mult_tag]


static func _fmt_time(sec: float) -> String:
	var mins: int = int(sec / 60.0)
	var rem: float = fmod(sec, 60.0)
	return "%02d:%05.2f" % [mins, rem]
