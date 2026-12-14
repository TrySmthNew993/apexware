@tool
extends Node3D
class_name TokyoOpenWorld

## Schwarzwald Autobahn Open-World Network:
## - Ground-level 4-lane Autobahn A5, Titisee Lakeside Drive, Central Valley Road,
##   and West Forest Highway (Schwarzwaldhochstrasse), plus zero-overlap E-W Landstrassen
## - Flush, watertight 3D Autobahn Ausfahrt (Off-Ramp) & Auffahrt (On-Ramp) with merge gores
## - Autobahn Raststatte & Motorsport Drift Arena (-65, 140)
## - Handcrafted German Fachwerk Villages (Tanndorf + Dorfkirche Church, Waldkirch-Ost & West, Sudtal)
##   with individual overhanging terracotta/slate roofs, chimneys, warm village lanterns, and solid colliders
## - Strict spatial clearance from the elevated Autobahn A81 loop & tunnels (zero clipping or obstructions)

const GROUND_Y: float = -18.0
const ROAD_Y: float = GROUND_Y + 0.04
const PbrTextureFactoryScript = preload("res://scripts/pbr_texture_factory.gd")

@export var build_open_world: bool = true

var _container: Node3D = null
var _road_mats: Array[ShaderMaterial] = []
var _building_mat: ShaderMaterial = null
var _festival_mats: Array[StandardMaterial3D] = []
var _lantern_bulb_mat: StandardMaterial3D = null
var _church_glow_mat: StandardMaterial3D = null
var _street_spots: Array[OmniLight3D] = []
var _minimap_roads: Array[Dictionary] = []
var _building_footprints: Array[Rect2] = []
var _village_building_count: int = 0
var _is_built: bool = false


func _ready() -> void:
	if Engine.is_editor_hint():
		if build_open_world:
			_build()
		return
	ensure_built()


func _exit_tree() -> void:
	if not Engine.is_editor_hint():
		PbrTextureFactoryScript.clear_cache()


func ensure_built() -> void:
	if _is_built and _container != null and is_instance_valid(_container):
		return
	_build()


func _build() -> void:
	_clear()
	_is_built = true
	_road_mats.clear()
	_festival_mats.clear()
	_street_spots.clear()
	_minimap_roads.clear()
	_building_footprints.clear()
	_village_building_count = 0
	_lantern_bulb_mat = null
	_church_glow_mat = null

	_container = Node3D.new()
	_container.name = "_GeneratedOpenWorld"
	add_child(_container)

	_build_ground_collision_and_seawall()
	_build_autobahn_and_country_roads()
	_build_raststatte_hub()
	_build_motorway_ramps()
	_build_german_villages()
	_build_roadside_details()


func _clear() -> void:
	var existing: Node = get_node_or_null("_GeneratedOpenWorld")
	if existing != null:
		existing.queue_free()


func _make_asphalt_mat(width_m: float, lanes: float, markings: bool = true, two_way: bool = false) -> ShaderMaterial:
	var sm: ShaderMaterial = ShaderMaterial.new()
	sm.shader = load("res://shaders/asphalt_pbr.gdshader") as Shader
	sm.set_shader_parameter("road_width_meters", width_m)
	sm.set_shader_parameter("lane_count", lanes)
	sm.set_shader_parameter("show_lane_markings", markings)
	sm.set_shader_parameter("uk_road_style", true)
	sm.set_shader_parameter("two_way_road", two_way)
	sm.set_shader_parameter("shoulder_paint_color", Color(0.93, 0.93, 0.91, 1.0))
	sm.set_shader_parameter("use_detail_textures", true)
	sm.set_shader_parameter("aggregate_normal_tex", PbrTextureFactoryScript.get_asphalt_normal_map())
	sm.set_shader_parameter("aggregate_detail_tex", PbrTextureFactoryScript.get_asphalt_albedo_detail())
	_road_mats.append(sm)
	return sm


func _make_stone_mat(tint: Color) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = tint
	m.albedo_texture = PbrTextureFactoryScript.get_stone_masonry_albedo()
	m.normal_enabled = true
	m.normal_texture = PbrTextureFactoryScript.get_stone_masonry_normal()
	m.normal_scale = 0.85
	m.roughness = 0.86
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.22, 0.22, 0.22)
	return m


func _make_roof_mat(tint: Color) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = tint
	m.normal_enabled = true
	m.normal_texture = PbrTextureFactoryScript.get_roof_tile_normal_map()
	m.normal_scale = 0.72
	m.roughness = 0.74
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.38, 0.38, 0.38)
	return m


func _build_ground_collision_and_seawall() -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "OpenWorldGroundBody"
	body.collision_layer = 1
	body.collision_mask = 0
	var pm: PhysicsMaterial = PhysicsMaterial.new()
	pm.friction = 1.0
	pm.bounce = 0.0
	body.physics_material_override = pm

	var slab: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(1600.0, 2.0, 1600.0)
	slab.shape = box
	# Flush top surface at ROAD_Y so car tires never sink into ground roads & ramps meet ground seamlessly (0cm ledge!)
	slab.position = Vector3(-160.0, ROAD_Y - 1.0, 0.0)
	body.add_child(slab)

	# Perimeter Alpine stone lakeside promenade wall & valley containment walls
	var wall_specs: Array[Dictionary] = [
		{"pos": Vector3(262.0, GROUND_Y + 0.75, 0.0), "size": Vector3(1.5, 2.0, 1340.0)},  # Titisee stone lakeside seawall
		{"pos": Vector3(-590.0, GROUND_Y + 0.75, 0.0), "size": Vector3(1.5, 2.0, 1340.0)}, # West Schwarzwald boundary
		{"pos": Vector3(-164.0, GROUND_Y + 0.75, 660.0), "size": Vector3(860.0, 2.0, 1.5)}, # North valley boundary
		{"pos": Vector3(-164.0, GROUND_Y + 0.75, -660.0), "size": Vector3(860.0, 2.0, 1.5)},# South valley boundary
	]
	var wall_tforms: Array[Transform3D] = []
	for ws: Dictionary in wall_specs:
		var cs: CollisionShape3D = CollisionShape3D.new()
		var wb: BoxShape3D = BoxShape3D.new()
		var sz: Vector3 = ws["size"] as Vector3
		var p: Vector3 = ws["pos"] as Vector3
		wb.size = sz
		cs.shape = wb
		cs.position = p
		body.add_child(cs)
		wall_tforms.append(Transform3D(Basis.IDENTITY, p).scaled_local(sz))

	_container.add_child(body)
	var ubox: BoxMesh = BoxMesh.new()
	ubox.size = Vector3.ONE
	_add_multimesh("TitiseeSeawalls", ubox, wall_tforms, _make_stone_mat(Color(0.38, 0.36, 0.33, 1.0)), 1100.0)

	# Stone coping cap along the Titisee lakefront promenade for crisp architectural finish
	var cap_tforms: Array[Transform3D] = [
		Transform3D(Basis.IDENTITY, Vector3(262.0, GROUND_Y + 1.82, 0.0)).scaled_local(Vector3(1.85, 0.22, 1340.0)),
	]
	_add_multimesh("TitiseeSeawallCap", ubox, cap_tforms, _make_stone_mat(Color(0.48, 0.46, 0.42, 1.0)), 950.0)


func _build_autobahn_and_country_roads() -> void:
	# 4 continuous North-South corridors at ROAD_Y (zero overlap)
	var ns_streets: Array[Dictionary] = [
		{"name": "AutobahnA5", "a": Vector2(120.0, -630.0), "b": Vector2(120.0, 630.0), "w": 24.0, "lanes": 4.0, "kind": "autobahn"},
		{"name": "TitiseeUferstrasse", "a": Vector2(235.0, -630.0), "b": Vector2(235.0, 630.0), "w": 20.0, "lanes": 2.0, "kind": "street"},
		{"name": "Talstrasse", "a": Vector2(-180.0, -630.0), "b": Vector2(-180.0, 630.0), "w": 20.0, "lanes": 2.0, "kind": "street"},
		{"name": "Schwarzwaldhochstrasse", "a": Vector2(-510.0, -610.0), "b": Vector2(-510.0, 610.0), "w": 22.0, "lanes": 2.0, "kind": "forest_road"},
	]
	for s: Dictionary in ns_streets:
		var a: Vector2 = s["a"] as Vector2
		var b: Vector2 = s["b"] as Vector2
		var w: float = float(s["w"])
		_emit_street_strip(String(s["name"]), a, b, w, ROAD_Y, float(s["lanes"]))
		_minimap_roads.append({"from": a, "to": b, "width": w, "kind": String(s["kind"])})

	# East-West Landstrassen split strictly between N-S road edges so ZERO quads overlap (zero Z-fighting!)
	var ew_spans: Array[Vector2] = [
		Vector2(-499.0, -190.0),
		Vector2(-170.0, 108.0),
		Vector2(132.0, 225.0),
	]
	var ew_zs: Array[Dictionary] = [
		{"name": "SuedLandstrasse", "z": -480.0, "w": 20.0},
		{"name": "DorfstrasseMitte", "z": -180.0, "w": 22.0},
		{"name": "NordLandstrasse", "z": 480.0, "w": 20.0},
	]
	for rz: Dictionary in ew_zs:
		var z_val: float = float(rz["z"])
		var w_val: float = float(rz["w"])
		for si: int in range(ew_spans.size()):
			var sp: Vector2 = ew_spans[si]
			var a: Vector2 = Vector2(sp.x, z_val)
			var b: Vector2 = Vector2(sp.y, z_val)
			_emit_street_strip("%s_%d" % [String(rz["name"]), si], a, b, w_val, ROAD_Y, 2.0)
			_minimap_roads.append({"from": a, "to": b, "width": w_val, "kind": "street"})

	# Raststatten-Allee (Z = +140) split around Autobahn Raststatte Plaza (X in [-117..-13])
	var fest_segs: Array[Vector2] = [
		Vector2(-499.0, -190.0),
		Vector2(-170.0, -117.0),
		Vector2(-13.0, 108.0),
		Vector2(132.0, 225.0),
	]
	for fi: int in range(fest_segs.size()):
		var fsp: Vector2 = fest_segs[fi]
		var a: Vector2 = Vector2(fsp.x, 140.0)
		var b: Vector2 = Vector2(fsp.y, 140.0)
		_emit_street_strip("RaststatteAllee_%d" % fi, a, b, 20.0, ROAD_Y, 2.0)
		_minimap_roads.append({"from": a, "to": b, "width": 20.0, "kind": "street"})

	# Village Zebra Crosswalks raised 2.5cm cleanly above ROAD_Y on village streets only (NEVER on 4-lane Autobahn A5!)
	var stripe_mesh: BoxMesh = BoxMesh.new()
	stripe_mesh.size = Vector3.ONE
	var stripe_mat: StandardMaterial3D = StandardMaterial3D.new()
	stripe_mat.albedo_color = Color(0.93, 0.93, 0.90, 1.0)
	stripe_mat.roughness = 0.78
	var s_tforms: Array[Transform3D] = []
	for center: Vector2 in [Vector2(-180.0, -180.0), Vector2(235.0, -180.0)]:
		for k: int in range(-4, 5):
			s_tforms.append(Transform3D(Basis.IDENTITY, Vector3(center.x + float(k) * 1.8, ROAD_Y + 0.025, center.y - 13.0)).scaled_local(Vector3(0.75, 0.02, 3.4)))
			s_tforms.append(Transform3D(Basis.IDENTITY, Vector3(center.x + float(k) * 1.8, ROAD_Y + 0.025, center.y + 13.0)).scaled_local(Vector3(0.75, 0.02, 3.4)))
	_add_multimesh("VillageZebraCrossings", stripe_mesh, s_tforms, stripe_mat, 450.0, false)


func _emit_street_strip(node_name: String, a: Vector2, b: Vector2, width_m: float, y_pos: float, lanes: float) -> void:
	var dir2: Vector2 = (b - a).normalized()
	var right2: Vector2 = Vector2(-dir2.y, dir2.x)
	var length_m: float = a.distance_to(b)
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var p00: Vector3 = Vector3(a.x - right2.x * width_m * 0.5, y_pos, a.y - right2.y * width_m * 0.5)
	var p10: Vector3 = Vector3(a.x + right2.x * width_m * 0.5, y_pos, a.y + right2.y * width_m * 0.5)
	var p01: Vector3 = Vector3(b.x - right2.x * width_m * 0.5, y_pos, b.y - right2.y * width_m * 0.5)
	var p11: Vector3 = Vector3(b.x + right2.x * width_m * 0.5, y_pos, b.y + right2.y * width_m * 0.5)

	st.set_normal(Vector3.UP); st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(p00)
	st.set_normal(Vector3.UP); st.set_uv(Vector2(0.0, length_m)); st.add_vertex(p01)
	st.set_normal(Vector3.UP); st.set_uv(Vector2(1.0, length_m)); st.add_vertex(p11)
	st.set_normal(Vector3.UP); st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(p00)
	st.set_normal(Vector3.UP); st.set_uv(Vector2(1.0, length_m)); st.add_vertex(p11)
	st.set_normal(Vector3.UP); st.set_uv(Vector2(1.0, 0.0)); st.add_vertex(p10)

	st.generate_tangents()
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = st.commit()
	mi.material_override = _make_asphalt_mat(width_m, lanes, true, true)
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(mi)


func _build_raststatte_hub() -> void:
	# 104m x 104m open tarmac Autobahn Raststatte & Motorsport Drift Arena at (-65, 140), zero street overlap
	var center: Vector2 = Vector2(-65.0, 140.0)
	var hw: float = 52.0
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v00: Vector3 = Vector3(center.x - hw, ROAD_Y, center.y - hw)
	var v01: Vector3 = Vector3(center.x - hw, ROAD_Y, center.y + hw)
	var v11: Vector3 = Vector3(center.x + hw, ROAD_Y, center.y + hw)
	var v10: Vector3 = Vector3(center.x + hw, ROAD_Y, center.y - hw)
	# CW winding viewed from +Y (+X right, +Z down): v00 -> v10 -> v11 and v00 -> v11 -> v01
	st.set_normal(Vector3.UP); st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(v00)
	st.set_normal(Vector3.UP); st.set_uv(Vector2(1.0, 0.0)); st.add_vertex(v10)
	st.set_normal(Vector3.UP); st.set_uv(Vector2(1.0, 104.0)); st.add_vertex(v11)
	st.set_normal(Vector3.UP); st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(v00)
	st.set_normal(Vector3.UP); st.set_uv(Vector2(1.0, 104.0)); st.add_vertex(v11)
	st.set_normal(Vector3.UP); st.set_uv(Vector2(0.0, 104.0)); st.add_vertex(v01)
	st.generate_tangents()

	var pad: MeshInstance3D = MeshInstance3D.new()
	pad.name = "AutobahnRaststatteArena"
	pad.mesh = st.commit()
	pad.material_override = _make_asphalt_mat(104.0, 2.0, false)
	pad.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_container.add_child(pad)
	_minimap_roads.append({"from": center + Vector2(-44, 0), "to": center + Vector2(44, 0), "width": 92.0, "kind": "plaza"})

	# Modern German Autobahn Tankstelle / Raststatte Canopy & Motorsport Gantry Archway
	var ubox: BoxMesh = BoxMesh.new()
	ubox.size = Vector3.ONE
	var steel_mat: StandardMaterial3D = StandardMaterial3D.new()
	steel_mat.albedo_color = Color(0.18, 0.20, 0.23, 1.0)
	steel_mat.metallic = 0.78
	steel_mat.roughness = 0.34

	var canopy_mat: StandardMaterial3D = StandardMaterial3D.new()
	canopy_mat.albedo_color = Color(0.88, 0.89, 0.90, 1.0)
	canopy_mat.roughness = 0.42

	var blue_glow_mat: StandardMaterial3D = StandardMaterial3D.new()
	blue_glow_mat.albedo_color = Color(0.06, 0.48, 0.96, 1.0)
	blue_glow_mat.emission_enabled = true
	blue_glow_mat.emission = Color(0.10, 0.56, 1.0, 1.0)
	blue_glow_mat.emission_energy_multiplier = 3.0
	_festival_mats.append(blue_glow_mat)

	var amber_glow_mat: StandardMaterial3D = StandardMaterial3D.new()
	amber_glow_mat.albedo_color = Color(1.0, 0.72, 0.18, 1.0)
	amber_glow_mat.emission_enabled = true
	amber_glow_mat.emission = Color(1.0, 0.70, 0.16, 1.0)
	amber_glow_mat.emission_energy_multiplier = 2.8
	_festival_mats.append(amber_glow_mat)

	# South motorsport gantry arch + North Tankstelle canopy
	var steel_tforms: Array[Transform3D] = [
		# South Motorsport Gantry
		Transform3D(Basis.IDENTITY, Vector3(center.x - 16.0, GROUND_Y + 6.5, center.y - 45.0)).scaled_local(Vector3(1.4, 13.0, 1.4)),
		Transform3D(Basis.IDENTITY, Vector3(center.x + 16.0, GROUND_Y + 6.5, center.y - 45.0)).scaled_local(Vector3(1.4, 13.0, 1.4)),
		Transform3D(Basis.IDENTITY, Vector3(center.x, GROUND_Y + 12.6, center.y - 45.0)).scaled_local(Vector3(33.4, 1.6, 1.6)),
		# North Tankstelle Service Canopy columns
		Transform3D(Basis.IDENTITY, Vector3(center.x - 20.0, GROUND_Y + 3.2, center.y + 42.0)).scaled_local(Vector3(0.9, 6.4, 0.9)),
		Transform3D(Basis.IDENTITY, Vector3(center.x, GROUND_Y + 3.2, center.y + 42.0)).scaled_local(Vector3(0.9, 6.4, 0.9)),
		Transform3D(Basis.IDENTITY, Vector3(center.x + 20.0, GROUND_Y + 3.2, center.y + 42.0)).scaled_local(Vector3(0.9, 6.4, 0.9)),
	]
	_add_multimesh("RaststatteSteelFrame", ubox, steel_tforms, steel_mat, 800.0)
	_add_multimesh("RaststatteCanopyRoof", ubox, [
		Transform3D(Basis.IDENTITY, Vector3(center.x, GROUND_Y + 6.8, center.y + 42.0)).scaled_local(Vector3(48.0, 1.1, 13.0)),
		# Fuel pump islands under canopy
		Transform3D(Basis.IDENTITY, Vector3(center.x - 10.0, GROUND_Y + 1.15, center.y + 42.0)).scaled_local(Vector3(1.6, 2.3, 4.2)),
		Transform3D(Basis.IDENTITY, Vector3(center.x + 10.0, GROUND_Y + 1.15, center.y + 42.0)).scaled_local(Vector3(1.6, 2.3, 4.2)),
	], canopy_mat, 800.0)
	_add_multimesh("RaststatteNeonBlue", ubox, [
		Transform3D(Basis.IDENTITY, Vector3(center.x, GROUND_Y + 11.4, center.y - 44.1)).scaled_local(Vector3(28.0, 0.75, 0.28)),
		Transform3D(Basis.IDENTITY, Vector3(center.x, GROUND_Y + 6.8, center.y + 35.4)).scaled_local(Vector3(47.2, 0.42, 0.25)),
	], blue_glow_mat, 800.0)
	_add_multimesh("RaststatteNeonAmber", ubox, [
		Transform3D(Basis.IDENTITY, Vector3(center.x - 15.1, GROUND_Y + 6.0, center.y - 44.1)).scaled_local(Vector3(0.38, 10.5, 0.28)),
		Transform3D(Basis.IDENTITY, Vector3(center.x + 15.1, GROUND_Y + 6.0, center.y - 44.1)).scaled_local(Vector3(0.38, 10.5, 0.28)),
	], amber_glow_mat, 800.0)

	# Solid colliders for Raststatte columns so cars don't pass through steel supports
	var r_body: StaticBody3D = StaticBody3D.new()
	r_body.name = "RaststatteCollider"
	r_body.collision_layer = 1
	r_body.collision_mask = 0
	for col_p: Vector3 in [
		Vector3(center.x - 16.0, GROUND_Y + 4.0, center.y - 45.0),
		Vector3(center.x + 16.0, GROUND_Y + 4.0, center.y - 45.0),
		Vector3(center.x - 20.0, GROUND_Y + 3.2, center.y + 42.0),
		Vector3(center.x, GROUND_Y + 3.2, center.y + 42.0),
		Vector3(center.x + 20.0, GROUND_Y + 3.2, center.y + 42.0),
	]:
		var cs: CollisionShape3D = CollisionShape3D.new()
		var bs: BoxShape3D = BoxShape3D.new()
		bs.size = Vector3(1.4, 8.0, 1.4)
		cs.shape = bs
		cs.position = col_p
		r_body.add_child(cs)
	_container.add_child(r_body)

	# Warm Raststatte floodlights
	for lx: float in [-95.0, -35.0]:
		var light: OmniLight3D = OmniLight3D.new()
		light.light_color = Color(1.0, 0.86, 0.62, 1.0)
		light.light_energy = 15.0
		light.omni_range = 56.0
		light.omni_attenuation = 1.35
		light.shadow_enabled = false
		light.distance_fade_enabled = true
		light.distance_fade_begin = 180.0
		light.distance_fade_length = 45.0
		light.position = Vector3(lx, GROUND_Y + 9.5, 140.0)
		_container.add_child(light)
		_street_spots.append(light)


func _build_motorway_ramps() -> void:
	# 1. Flush Merge Gore Apron at A81 East Opening (Z = -90..-40, X = +8.00 tapering to +18.05)
	_build_merge_gore_apron("AusfahrtGoreApron", -90.0, -40.0, true)

	# 2. Ausfahrt Tanndorf (Off-Ramp):
	#    Starts at X=13.25 (width 9.6 => asphalt X=8.45..18.05, West parapet X=8.00..8.45 strictly FLUSH with A81 barrier!)
	#    Ends flush alongside west edge of Autobahn A5 (103.2, ROAD_Y, 92.0) keeping all 4 A5 lanes unobstructed!
	_build_smooth_ramp(
		"AusfahrtTanndorf",
		Vector3(13.25, 0.0, -40.0), Vector3(0.0, 0.0, 1.0),
		Vector3(103.2, ROAD_Y, 92.0), Vector3(0.0, 0.0, 1.0),
		9.6
	)
	# Ground-level merge lane apron connecting Ausfahrt bottom cleanly into Autobahn A5 (Z = 92..126, X = 98.4..108.0)
	_build_ground_merge_taper("AusfahrtA5Merge", 92.0, 126.0, true)

	# 3. Ground-level exit lane apron peeling off west edge of Autobahn A5 (Z = 154..184, X = 98.4..108.0)
	_build_ground_merge_taper("AuffahrtA5Merge", 154.0, 184.0, false)

	# 4. Auffahrt A81 Nord (On-Ramp):
	#    Flush from A5 west edge (103.2, ROAD_Y, 184.0) -> X=13.25 (West parapet X=8.00..8.45 FLUSH with A81 barrier!)
	_build_smooth_ramp(
		"AuffahrtA81Nord",
		Vector3(103.2, ROAD_Y, 184.0), Vector3(0.0, 0.0, 1.0),
		Vector3(13.25, 0.0, 320.0), Vector3(0.0, 0.0, 1.0),
		9.6
	)

	# 5. Flush Merge Gore Apron at A81 East Opening (Z = +320..+370, X = +18.05 tapering to +8.00)
	_build_merge_gore_apron("AuffahrtGoreApron", 320.0, 370.0, false)


func _build_ground_merge_taper(taper_name: String, z_start: float, z_end: float, tapers_in: bool) -> void:
	# Flush ground-level acceleration/deceleration lane alongside Autobahn A5 west edge (X = 108.0)
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var x_a5: float = 108.0
	var x_w0: float = 98.4 if tapers_in else 107.6
	var x_w1: float = 107.6 if tapers_in else 98.4
	var a: Vector3 = Vector3(x_w0, ROAD_Y, z_start)
	var b: Vector3 = Vector3(x_a5, ROAD_Y, z_start)
	var c: Vector3 = Vector3(x_a5, ROAD_Y, z_end)
	var d: Vector3 = Vector3(x_w1, ROAD_Y, z_end)
	# CW viewed from +Y: a (minX, minZ) -> b (maxX, minZ) -> c (maxX, maxZ) -> d (minX, maxZ)
	_emit_quad(st, a, b, c, d, Vector3.UP, Vector2(0.0, z_start), Vector2(1.0, z_start), Vector2(1.0, z_end), Vector2(0.0, z_end))
	st.generate_tangents()
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = taper_name
	mi.mesh = st.commit()
	mi.material_override = _make_asphalt_mat(9.6, 1.0, false)
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(mi)


func _build_merge_gore_apron(apron_name: String, z_start: float, z_end: float, is_off_ramp: bool) -> void:
	var st_road: SurfaceTool = SurfaceTool.new()
	st_road.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_conc: SurfaceTool = SurfaceTool.new()
	st_conc.begin(Mesh.PRIMITIVE_TRIANGLES)

	var steps: int = 10
	var x_in: float = 8.0
	var wall_t: float = 0.45
	var wall_h: float = 1.15
	var deck_d: float = 1.20

	for i: int in range(steps):
		var t0: float = float(i) / float(steps)
		var t1: float = float(i + 1) / float(steps)
		var z0: float = lerpf(z_start, z_end, t0)
		var z1: float = lerpf(z_start, z_end, t1)
		var w0: float = lerpf(0.0, 10.05, t0) if is_off_ramp else lerpf(10.05, 0.0, t0)
		var w1: float = lerpf(0.0, 10.05, t1) if is_off_ramp else lerpf(10.05, 0.0, t1)
		var x_out0: float = x_in + maxf(w0, 0.05)
		var x_out1: float = x_in + maxf(w1, 0.05)

		var a: Vector3 = Vector3(x_in, 0.0, z0)
		var b: Vector3 = Vector3(x_in, 0.0, z1)
		var c: Vector3 = Vector3(x_out1, 0.0, z1)
		var d: Vector3 = Vector3(x_out0, 0.0, z0)
		# CW winding viewed from +Y (+X right, +Z down): a (top-left) -> d (top-right) -> c (bot-right) -> b (bot-left)
		_emit_quad(st_road, a, d, c, b, Vector3.UP, Vector2(0.0, z0), Vector2(1.0, z0), Vector2(1.0, z1), Vector2(0.0, z1))

		# Solid outer angled concrete barrier + deck fascia + soffit
		var edge_dir: Vector3 = (c - d).normalized()
		var out_n: Vector3 = Vector3.UP.cross(edge_dir).normalized() # points +X outward
		var bo0: Vector3 = d + out_n * wall_t
		var bo1: Vector3 = c + out_n * wall_t
		var ti0: Vector3 = d + Vector3.UP * wall_h
		var ti1: Vector3 = c + Vector3.UP * wall_h
		var to0: Vector3 = bo0 + Vector3.UP * wall_h
		var to1: Vector3 = bo1 + Vector3.UP * wall_h
		# Barrier inner face (-out_n), top (+Y, CW: ti0->to0->to1->ti1), outer (+out_n)
		_emit_quad(st_conc, ti0, ti1, c, d, -out_n, Vector2(0, z0), Vector2(0, z1), Vector2(1, z1), Vector2(1, z0))
		_emit_quad(st_conc, ti0, to0, to1, ti1, Vector3.UP, Vector2(0, z0), Vector2(1, z0), Vector2(1, z1), Vector2(0, z1))
		_emit_quad(st_conc, to1, to0, bo0, bo1, out_n, Vector2(0, z1), Vector2(0, z0), Vector2(1, z0), Vector2(1, z1))
		# Outer deck fascia & underside soffit (CW from -Y: di1->df1->df0->di0)
		var df0: Vector3 = bo0 - Vector3.UP * deck_d
		var df1: Vector3 = bo1 - Vector3.UP * deck_d
		var di0: Vector3 = a - Vector3.UP * deck_d
		var di1: Vector3 = b - Vector3.UP * deck_d
		_emit_quad(st_conc, bo1, bo0, df0, df1, out_n, Vector2(0, z1), Vector2(0, z0), Vector2(1, z0), Vector2(1, z1))
		_emit_quad(st_conc, di1, df1, df0, di0, Vector3.DOWN, Vector2(0, z1), Vector2(1, z1), Vector2(1, z0), Vector2(0, z0))
		if i == 0:
			_emit_quad(st_conc, ti0, d, bo0, to0, -edge_dir, Vector2(0, 0), Vector2(0, 1), Vector2(1, 1), Vector2(1, 0))
		if i == steps - 1:
			_emit_quad(st_conc, to1, bo1, c, ti1, edge_dir, Vector2(0, 0), Vector2(0, 1), Vector2(1, 1), Vector2(1, 0))

	st_road.generate_tangents()
	var r_mesh: ArrayMesh = st_road.commit()
	var r_inst: MeshInstance3D = MeshInstance3D.new()
	r_inst.name = apron_name
	r_inst.mesh = r_mesh
	r_inst.material_override = _make_asphalt_mat(9.6, 1.0, false)
	r_inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_container.add_child(r_inst)
	_attach_trimesh(r_inst, r_mesh, 1.0)

	st_conc.generate_tangents()
	var c_mesh: ArrayMesh = st_conc.commit()
	var c_inst: MeshInstance3D = MeshInstance3D.new()
	c_inst.name = apron_name + "_Barrier"
	c_inst.mesh = c_mesh
	c_inst.material_override = _make_stone_mat(Color(0.42, 0.40, 0.37, 1.0))
	c_inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_container.add_child(c_inst)
	_attach_trimesh(c_inst, c_mesh, 0.22)


func _build_smooth_ramp(
	ramp_name: String,
	p_start: Vector3, tan_start: Vector3,
	p_end: Vector3, tan_end: Vector3,
	width_m: float
) -> void:
	var steps: int = 40
	var pts: Array[Vector3] = []
	var dists: Array[float] = []
	var chord: float = p_start.distance_to(p_end)
	var h_scale: float = chord * 0.55

	var total_d: float = 0.0
	for i: int in range(steps + 1):
		var t: float = float(i) / float(steps)
		var t2: float = t * t
		var t3: float = t2 * t
		var h00: float = 2.0 * t3 - 3.0 * t2 + 1.0
		var h10: float = t3 - 2.0 * t2 + t
		var h01: float = -2.0 * t3 + 3.0 * t2
		var h11: float = t3 - t2
		var pt: Vector3 = h00 * p_start + h10 * (tan_start * h_scale) + h01 * p_end + h11 * (tan_end * h_scale)
		pt.y = lerpf(p_start.y, p_end.y, t * t * (3.0 - 2.0 * t))
		if i > 0:
			total_d += pts[i - 1].distance_to(pt)
		pts.append(pt)
		dists.append(total_d)

	var st_road: SurfaceTool = SurfaceTool.new()
	st_road.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_wall: SurfaceTool = SurfaceTool.new()
	st_wall.begin(Mesh.PRIMITIVE_TRIANGLES)

	var half_w: float = width_m * 0.5
	var wall_t: float = 0.45
	var wall_h: float = 1.15
	var deck_d: float = 1.10
	var pier_tforms: Array[Transform3D] = []
	var pier_body: StaticBody3D = StaticBody3D.new()
	pier_body.name = ramp_name + "_PierColliders"
	pier_body.collision_layer = 1
	pier_body.collision_mask = 0

	# Precompute continuous per-vertex tangent frames so adjacent curved ramp quads share
	# EXACT identical edge vertices (zero triangular sliver gaps in mesh or shadows!).
	var rights: Array[Vector3] = []
	var ups: Array[Vector3] = []
	rights.resize(steps + 1)
	ups.resize(steps + 1)
	for i: int in range(steps + 1):
		var fwd_i: Vector3
		if i == 0:
			fwd_i = (pts[1] - pts[0]).normalized()
		elif i == steps:
			fwd_i = (pts[steps] - pts[steps - 1]).normalized()
		else:
			fwd_i = (pts[i + 1] - pts[i - 1]).normalized()
		var r_i: Vector3 = fwd_i.cross(Vector3.UP).normalized()
		var u_i: Vector3 = r_i.cross(fwd_i).normalized()
		rights[i] = r_i
		ups[i] = u_i

	for i: int in range(steps):
		var p0: Vector3 = pts[i]
		var p1: Vector3 = pts[i + 1]
		var r_vec0: Vector3 = rights[i]
		var r_vec1: Vector3 = rights[i + 1]
		var u_vec0: Vector3 = ups[i]
		var u_vec1: Vector3 = ups[i + 1]
		var right: Vector3 = ((r_vec0 + r_vec1) * 0.5).normalized()
		var up: Vector3 = ((u_vec0 + u_vec1) * 0.5).normalized()
		var d0: float = dists[i]
		var d1: float = dists[i + 1]

		var l0: Vector3 = p0 - r_vec0 * half_w
		var r0: Vector3 = p0 + r_vec0 * half_w
		var l1: Vector3 = p1 - r_vec1 * half_w
		var r1: Vector3 = p1 + r_vec1 * half_w

		# Road top deck (CW from +Y)
		_emit_quad(st_road, l0, l1, r1, r0, up, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))

		# Solid watertight bridge deck fascia + soffit + thick 3D concrete parapets (zero backface holes or shadow slits!)
		var lo0: Vector3 = p0 - r_vec0 * (half_w + wall_t)
		var lo1: Vector3 = p1 - r_vec1 * (half_w + wall_t)
		var ro0: Vector3 = p0 + r_vec0 * (half_w + wall_t)
		var ro1: Vector3 = p1 + r_vec1 * (half_w + wall_t)

		var l_bot0: Vector3 = lo0 - u_vec0 * deck_d
		var l_bot1: Vector3 = lo1 - u_vec1 * deck_d
		var r_bot0: Vector3 = ro0 - u_vec0 * deck_d
		var r_bot1: Vector3 = ro1 - u_vec1 * deck_d

		# Keep parapets clear only at ground-road merge end (where y < GROUND_Y + 0.6)
		var has_walls: bool = minf(p0.y, p1.y) > GROUND_Y + 0.55
		var prev_has_walls: bool = (i > 0) and (minf(pts[i - 1].y, p0.y) > GROUND_Y + 0.55)
		var next_has_walls: bool = (i + 2 <= steps) and (minf(p1.y, pts[i + 2].y) > GROUND_Y + 0.55)
		if has_walls:
			var tli0: Vector3 = l0 + u_vec0 * wall_h
			var tli1: Vector3 = l1 + u_vec1 * wall_h
			var tlo0: Vector3 = lo0 + u_vec0 * wall_h
			var tlo1: Vector3 = lo1 + u_vec1 * wall_h

			var tri0: Vector3 = r0 + u_vec0 * wall_h
			var tri1: Vector3 = r1 + u_vec1 * wall_h
			var tro0: Vector3 = ro0 + u_vec0 * wall_h
			var tro1: Vector3 = ro1 + u_vec1 * wall_h

			# Left (-right, East) parapet: inner (+right), top (+up), outer (-right)
			_emit_quad(st_wall, tli0, tli1, l1, l0, right, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))
			_emit_quad(st_wall, tlo0, tlo1, tli1, tli0, up, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))
			_emit_quad(st_wall, tlo1, tlo0, l_bot0, l_bot1, -right, Vector2(0, d1), Vector2(0, d0), Vector2(1, d0), Vector2(1, d1))

			# Right (+right, West) parapet: inner (-right), top (+up), outer (+right)
			_emit_quad(st_wall, tri1, tri0, r0, r1, -right, Vector2(0, d1), Vector2(0, d0), Vector2(1, d0), Vector2(1, d1))
			_emit_quad(st_wall, tri0, tri1, tro1, tro0, up, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))
			_emit_quad(st_wall, tro0, tro1, r_bot1, r_bot0, right, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))

			# Solid underside soffit
			_emit_quad(st_wall, r_bot0, r_bot1, l_bot1, l_bot0, -up, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))

			# Watertight solid end-caps whenever parapets start or stop (zero hollow open concrete tubes!)
			var seg_fwd: Vector3 = (p1 - p0).normalized()
			if not prev_has_walls:
				_emit_quad(st_wall, tli0, tlo0, l_bot0, l0 - u_vec0 * deck_d, -seg_fwd, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_quad(st_wall, tro0, tri0, r0 - u_vec0 * deck_d, r_bot0, -seg_fwd, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_quad(st_wall, r0, l0, l_bot0, r_bot0, -seg_fwd, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
			if not next_has_walls:
				_emit_quad(st_wall, tlo1, tli1, l1 - u_vec1 * deck_d, l_bot1, seg_fwd, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_quad(st_wall, tri1, tro1, r_bot1, r1 - u_vec1 * deck_d, seg_fwd, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_quad(st_wall, l1, r1, r_bot1, l_bot1, seg_fwd, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))

		# Grounded concrete support piers under elevated ramp sections (strictly clear of ground streets!)
		if i % 8 == 4 and p0.y > GROUND_Y + 2.4 and _is_clear_of_ground_roads(p0.x, p0.z, 3.0):
			var ph: float = (p0.y - deck_d + 0.15) - GROUND_Y
			var pc: Vector3 = Vector3(p0.x, GROUND_Y + ph * 0.5, p0.z)
			pier_tforms.append(Transform3D(Basis.IDENTITY, pc).scaled_local(Vector3(2.0, ph, 2.0)))
			var pcs: CollisionShape3D = CollisionShape3D.new()
			var pbs: BoxShape3D = BoxShape3D.new()
			pbs.size = Vector3(2.0, ph, 2.0)
			pcs.shape = pbs
			pcs.position = pc
			pier_body.add_child(pcs)

	st_road.generate_tangents()
	var road_mesh: ArrayMesh = st_road.commit()
	var road_inst: MeshInstance3D = MeshInstance3D.new()
	road_inst.name = ramp_name
	road_inst.mesh = road_mesh
	road_inst.material_override = _make_asphalt_mat(width_m, 1.0, true)
	road_inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_container.add_child(road_inst)
	_attach_trimesh(road_inst, road_mesh, 1.0)

	st_wall.generate_tangents()
	var wall_mesh: ArrayMesh = st_wall.commit()
	var wall_inst: MeshInstance3D = MeshInstance3D.new()
	wall_inst.name = ramp_name + "_Walls"
	wall_inst.mesh = wall_mesh
	wall_inst.material_override = _make_stone_mat(Color(0.40, 0.38, 0.35, 1.0))
	wall_inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_container.add_child(wall_inst)
	_attach_trimesh(wall_inst, wall_mesh, 0.22)

	var ubox: BoxMesh = BoxMesh.new()
	ubox.size = Vector3.ONE
	_add_multimesh(ramp_name + "_Piers", ubox, pier_tforms, _make_stone_mat(Color(0.34, 0.32, 0.29, 1.0)), 850.0)
	_container.add_child(pier_body)
	_minimap_roads.append({"from": Vector2(p_start.x, p_start.z), "to": Vector2(p_end.x, p_end.z), "width": width_m, "kind": "ramp"})


func _emit_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, uva: Vector2, uvb: Vector2, uvc: Vector2, uvd: Vector2) -> void:
	st.set_normal(n); st.set_uv(uva); st.add_vertex(a)
	st.set_normal(n); st.set_uv(uvb); st.add_vertex(b)
	st.set_normal(n); st.set_uv(uvc); st.add_vertex(c)
	st.set_normal(n); st.set_uv(uva); st.add_vertex(a)
	st.set_normal(n); st.set_uv(uvc); st.add_vertex(c)
	st.set_normal(n); st.set_uv(uvd); st.add_vertex(d)


func _attach_trimesh(parent_node: Node3D, mesh: ArrayMesh, friction_val: float) -> void:
	var shape: ConcavePolygonShape3D = mesh.create_trimesh_shape()
	if shape == null:
		return
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var pm: PhysicsMaterial = PhysicsMaterial.new()
	pm.friction = friction_val
	pm.bounce = 0.04
	body.physics_material_override = pm
	var cs: CollisionShape3D = CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	parent_node.add_child(body)


func _is_clear_of_ground_roads(x: float, z: float, margin: float) -> bool:
	for rx: float in [-510.0, -180.0, 120.0, 235.0]:
		var hw: float = 12.0 if absf(rx - 120.0) < 1.0 else 11.0
		if absf(x - rx) < (hw + margin):
			return false
	for rz: float in [-480.0, -180.0, 140.0, 480.0]:
		if absf(z - rz) < (11.5 + margin):
			return false
	# Raststatte Plaza (-65, 140)
	if absf(x + 65.0) < (54.0 + margin) and absf(z - 140.0) < (54.0 + margin):
		return false
	return true


func _is_clear_of_autobahn_loop(x: float, z: float, clearance: float) -> bool:
	# Elevated Autobahn A81 geometry:
	# Front Straight: X = 0, Z in [-450..+450]
	# Back Tunnel:    X = -360, Z in [-450..+450]
	# North Sweeper:  center (-180, +450), radius 180 (Z >= 450)
	# South Sweeper:  center (-180, -450), radius 180 (Z <= -450)
	if z >= -450.0 and z <= 450.0:
		if absf(x) < clearance:
			return false
		if absf(x + 360.0) < clearance:
			return false
	if z > 450.0 - clearance:
		var dn: float = absf(Vector2(x + 180.0, z - 450.0).length() - 180.0)
		if dn < clearance:
			return false
	if z < -450.0 + clearance:
		var ds: float = absf(Vector2(x + 180.0, z + 450.0).length() - 180.0)
		if ds < clearance:
			return false
	# Keep clear of ramp corridors (X in [0..130], Z in [-98..+378])
	if x > -12.0 and x < 126.0 and z > -98.0 and z < 378.0:
		return false
	return true


func _build_german_villages() -> void:
	# Handcrafted German Fachwerk Villages (Tanndorf, Waldkirch-Ost, Waldkirch-West, Sudtal):
	# Individual multi-story houses with overhanging terracotta & slate roofs, chimneys,
	# Tanndorf Dorfkirche (village church with steeple), warm village lanterns, and per-house solid collision.
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 20260501

	_building_mat = ShaderMaterial.new()
	_building_mat.shader = load("res://shaders/fh4_building.gdshader") as Shader
	_building_mat.set_shader_parameter("stone_albedo_tex", PbrTextureFactoryScript.get_stone_masonry_albedo())
	_building_mat.set_shader_parameter("stone_normal_tex", PbrTextureFactoryScript.get_stone_masonry_normal())
	_building_mat.set_shader_parameter("window_emission_scale", 1.0)
	_building_mat.set_shader_parameter("daytime_factor", 0.0)

	var body: StaticBody3D = StaticBody3D.new()
	body.name = "VillageBuildingsCollider"
	body.collision_layer = 1
	body.collision_mask = 0

	var house_tforms: Array[Transform3D] = []
	var gable_tforms: Array[Transform3D] = []
	var terracotta_roof_tforms: Array[Transform3D] = []
	var slate_roof_tforms: Array[Transform3D] = []
	var chimney_tforms: Array[Transform3D] = []
	var fence_tforms: Array[Transform3D] = []

	# Village quarters: (x_min, x_max, z_min, z_max, cols, rows, village_tag)
	# Every single block is strictly clear of the elevated Autobahn A81 (X=0, X=-360, sweepers) and all roads!
	var quarters: Array[Dictionary] = [
		# 1. TANNDORF (East Lakeside Village between Autobahn A5 X=120 and Titisee Uferstrasse X=235)
		{"x0": 152.0, "x1": 204.0, "z0": -444.0, "z1": -216.0, "cols": 2, "rows": 6},
		{"x0": 152.0, "x1": 204.0, "z0": -144.0, "z1": -58.0, "cols": 2, "rows": 3}, # South of Dorfkirche
		{"x0": 152.0, "x1": 204.0, "z0": 20.0, "z1": 106.0, "cols": 2, "rows": 3},   # North of Dorfkirche
		{"x0": 152.0, "x1": 204.0, "z0": 176.0, "z1": 444.0, "cols": 2, "rows": 7},

		# 2. WALDKIRCH-OST (Between Back Tunnel X=-360 and Talstrasse X=-180; X >= -312 => >48m clear of tunnel!)
		{"x0": -308.0, "x1": -212.0, "z0": -436.0, "z1": -218.0, "cols": 3, "rows": 5},
		{"x0": -308.0, "x1": -212.0, "z0": -142.0, "z1": 104.0, "cols": 3, "rows": 6},
		{"x0": -308.0, "x1": -212.0, "z0": 178.0, "z1": 436.0, "cols": 3, "rows": 5},

		# 3. WALDKIRCH-WEST (Between West Forest Highway X=-510 and Back Tunnel X=-360; X <= -408 => >48m clear!)
		{"x0": -476.0, "x1": -410.0, "z0": -434.0, "z1": -218.0, "cols": 2, "rows": 5},
		{"x0": -476.0, "x1": -410.0, "z0": -142.0, "z1": 104.0, "cols": 2, "rows": 5},
		{"x0": -476.0, "x1": -410.0, "z0": 178.0, "z1": 434.0, "cols": 2, "rows": 5},

		# 4. SUEDTAL HAMLET (South of Ausfahrt between A81 Front X=0 and A5 X=120)
		{"x0": 42.0, "x1": 92.0, "z0": -438.0, "z1": -218.0, "cols": 2, "rows": 5},
	]

	for q: Dictionary in quarters:
		var x0: float = float(q["x0"])
		var x1: float = float(q["x1"])
		var z0: float = float(q["z0"])
		var z1: float = float(q["z1"])
		var cols: int = int(q["cols"])
		var rows: int = int(q["rows"])
		var dx: float = (x1 - x0) / float(maxi(cols - 1, 1))
		var dz: float = (z1 - z0) / float(maxi(rows - 1, 1))

		for r: int in range(rows):
			for c: int in range(cols):
				# Leave occasional cozy village courtyards/gardens (~18% open lots) for organic feel
				if rng.randf() < 0.16:
					continue
				var cx: float = (x0 + float(c) * dx if cols > 1 else (x0 + x1) * 0.5) + rng.randf_range(-4.2, 4.2)
				var cz: float = (z0 + float(r) * dz if rows > 1 else (z0 + z1) * 0.5) + rng.randf_range(-5.5, 5.5)

				var w: float = rng.randf_range(12.5, 17.8)
				var d: float = rng.randf_range(9.5, 13.0)
				var h: float = rng.randf_range(6.4, 10.2)

				# Choose orientation FIRST so footprint Rect2 & clearance checks use exact rotated XZ extents!
				var base_yaw: float = 0.0 if (rng.randf() < 0.65) else (PI * 0.5)
				var yaw: float = base_yaw + deg_to_rad(rng.randf_range(-4.0, 4.0))
				var c_y: float = absf(cos(yaw))
				var s_y: float = absf(sin(yaw))
				var ext_x: float = c_y * w * 0.5 + s_y * d * 0.5
				var ext_z: float = s_y * w * 0.5 + c_y * d * 0.5
				var half_diag: float = Vector2(ext_x, ext_z).length()

				if not _is_clear_of_ground_roads(cx, cz, maxf(ext_x, ext_z) + 3.5):
					continue
				if not _is_clear_of_autobahn_loop(cx, cz, half_diag + 26.0):
					continue

				# Ensure no overlap with previously placed houses using exact rotated bounds
				var rect: Rect2 = Rect2(cx - ext_x - 2.5, cz - ext_z - 2.5, (ext_x + 2.5) * 2.0, (ext_z + 2.5) * 2.0)
				var overlaps: bool = false
				for prev_r: Rect2 in _building_footprints:
					if prev_r.intersects(rect):
						overlaps = true
						break
				if overlaps:
					continue

				_building_footprints.append(rect)
				_village_building_count += 1

				var b_basis: Basis = Basis(Vector3.UP, yaw)
				var center: Vector3 = Vector3(cx, GROUND_Y + h * 0.5, cz)

				# Solid per-house collision box
				var cs: CollisionShape3D = CollisionShape3D.new()
				var bs: BoxShape3D = BoxShape3D.new()
				bs.size = Vector3(w, h, d)
				cs.shape = bs
				cs.transform = Transform3D(b_basis, center)
				body.add_child(cs)

				house_tforms.append(Transform3D(b_basis, center).scaled_local(Vector3(w, h, d)))

				# Authentic German steep overhanging gable roof (ridge along LONG axis w!) + Fachwerk gable walls
				var roof_h: float = clampf(d * 0.48, 4.2, 6.2)
				gable_tforms.append(Transform3D(b_basis, Vector3(cx, GROUND_Y + h - roof_h * 0.5, cz)).scaled_local(Vector3(w, roof_h, d)))
				var roof_xf: Transform3D = Transform3D(b_basis, Vector3(cx, GROUND_Y + h + roof_h * 0.5 - 0.08, cz)).scaled_local(Vector3(w + 1.8, roof_h, d + 2.0))
				if rng.randf() < 0.68:
					terracotta_roof_tforms.append(roof_xf)
				else:
					slate_roof_tforms.append(roof_xf)

				# Brick chimney rising cleanly out of roof slope
				if rng.randf() < 0.72:
					var chim_off: Vector3 = b_basis * Vector3(w * 0.24, h + roof_h * 0.72, d * 0.16)
					chimney_tforms.append(Transform3D(b_basis, Vector3(cx, GROUND_Y, cz) + chim_off).scaled_local(Vector3(1.15, 2.8, 1.15)))

				# Low stone garden wall along front yard (only if clear of roads and other houses)
				if rng.randf() < 0.45:
					var f_world: Vector3 = Vector3(cx, GROUND_Y, cz) + b_basis * Vector3(0.0, 0.55, d * 0.5 + 2.1)
					if _is_clear_of_ground_roads(f_world.x, f_world.z, 2.0):
						fence_tforms.append(Transform3D(b_basis, f_world).scaled_local(Vector3(w * 0.80, 1.1, 0.45)))

	# --- TANNDORF DORFKIRCHE (Iconic Alpine Village Church at X=178, Z=-20) ---
	var ch_x: float = 178.0
	var ch_z: float = -20.0
	_building_footprints.append(Rect2(ch_x - 16.0, ch_z - 22.0, 32.0, 44.0))
	_village_building_count += 1
	# Plastered Alpine stone church nave (distinct from half-timbered cottage houses!)
	var nave_sz: Vector3 = Vector3(15.0, 12.0, 26.0)
	var nave_c: Vector3 = Vector3(ch_x, GROUND_Y + nave_sz.y * 0.5, ch_z)
	var nave_cs: CollisionShape3D = CollisionShape3D.new()
	var nave_bs: BoxShape3D = BoxShape3D.new()
	nave_bs.size = nave_sz
	nave_cs.shape = nave_bs
	nave_cs.position = nave_c
	body.add_child(nave_cs)
	# Church stone bell tower (Kirchturm) + tall copper-patina spire
	var tower_sz: Vector3 = Vector3(7.6, 26.0, 7.6)
	var tower_c: Vector3 = Vector3(ch_x, GROUND_Y + tower_sz.y * 0.5, ch_z - 14.5)
	var tower_cs: CollisionShape3D = CollisionShape3D.new()
	var tower_bs: BoxShape3D = BoxShape3D.new()
	tower_bs.size = tower_sz
	tower_cs.shape = tower_bs
	tower_cs.position = tower_c
	body.add_child(tower_cs)

	var ubox: BoxMesh = BoxMesh.new()
	ubox.size = Vector3.ONE
	var roof_eaves_mesh: ArrayMesh = _create_eaves_roof_mesh()
	var gable_walls_mesh: ArrayMesh = _create_gable_walls_mesh()

	# Church nave slate roof rotated 90 deg so ridge runs cleanly along the 26m Z length!
	var ch_roof_basis: Basis = Basis(Vector3.UP, PI * 0.5)
	slate_roof_tforms.append(Transform3D(ch_roof_basis, Vector3(ch_x, GROUND_Y + 12.0 + 3.6 - 0.08, ch_z)).scaled_local(Vector3(27.8, 7.2, 16.8)))

	var spire_cone: CylinderMesh = CylinderMesh.new()
	spire_cone.top_radius = 0.08
	spire_cone.bottom_radius = 4.2
	spire_cone.height = 15.0
	spire_cone.radial_segments = 8
	var copper_mat: StandardMaterial3D = StandardMaterial3D.new()
	copper_mat.albedo_color = Color(0.20, 0.44, 0.36, 1.0) # Aged verdigris Alpine copper spire
	copper_mat.metallic = 0.35
	copper_mat.roughness = 0.52

	_church_glow_mat = StandardMaterial3D.new()
	_church_glow_mat.albedo_color = Color(1.0, 0.84, 0.44, 1.0)
	_church_glow_mat.emission_enabled = true
	_church_glow_mat.emission = Color(1.0, 0.78, 0.34, 1.0)
	_church_glow_mat.emission_energy_multiplier = 2.8

	var church_plaster_mat: StandardMaterial3D = _make_stone_mat(Color(0.76, 0.71, 0.61, 1.0))
	_add_multimesh("TanndorfChurchNave", ubox, [
		Transform3D(Basis.IDENTITY, nave_c).scaled_local(nave_sz),
	], church_plaster_mat, 1400.0)
	_add_multimesh("TanndorfChurchNaveGables", gable_walls_mesh, [
		Transform3D(ch_roof_basis, Vector3(ch_x, GROUND_Y + 12.0 - 3.6, ch_z)).scaled_local(Vector3(26.0, 7.2, 15.0)),
	], church_plaster_mat, 1400.0)
	_add_multimesh("TanndorfChurchTower", ubox, [
		Transform3D(Basis.IDENTITY, tower_c).scaled_local(tower_sz),
	], _make_stone_mat(Color(0.60, 0.56, 0.49, 1.0)), 1400.0)
	_add_multimesh("TanndorfChurchSpire", spire_cone, [
		Transform3D(Basis.IDENTITY, Vector3(ch_x, GROUND_Y + 26.0 + 7.4, ch_z - 14.5)),
	], copper_mat, 1400.0)

	var church_win_tforms: Array[Transform3D] = [
		Transform3D(Basis.IDENTITY, Vector3(ch_x, GROUND_Y + 22.0, ch_z - 14.5)).scaled_local(Vector3(7.85, 2.8, 2.2)),
		Transform3D(Basis.IDENTITY, Vector3(ch_x, GROUND_Y + 22.0, ch_z - 14.5)).scaled_local(Vector3(2.2, 2.8, 7.85)),
	]
	for wz_off: float in [-8.0, -2.5, 3.0, 8.5]:
		church_win_tforms.append(Transform3D(Basis.IDENTITY, Vector3(ch_x, GROUND_Y + 6.4, ch_z + wz_off)).scaled_local(Vector3(15.22, 4.4, 1.55)))
	_add_multimesh("TanndorfChurchBelfryGlow", ubox, church_win_tforms, _church_glow_mat, 1200.0, false)

	_container.add_child(body)

	# Commit batched MultiMeshes for all village houses, Fachwerk gables, overhanging roofs, chimneys & garden walls
	_add_multimesh("GermanVillageHouses", ubox, house_tforms, _building_mat, 1150.0)
	_add_multimesh("GermanVillageGables", gable_walls_mesh, gable_tforms, _building_mat, 1150.0)
	_add_multimesh("VillageTerracottaRoofs", roof_eaves_mesh, terracotta_roof_tforms, _make_roof_mat(Color(0.54, 0.21, 0.12, 1.0)), 1150.0)
	_add_multimesh("VillageSlateRoofs", roof_eaves_mesh, slate_roof_tforms, _make_roof_mat(Color(0.14, 0.16, 0.20, 1.0)), 1150.0)

	var brick_mat: StandardMaterial3D = _make_stone_mat(Color(0.46, 0.20, 0.15, 1.0))
	_add_multimesh("VillageChimneys", ubox, chimney_tforms, brick_mat, 800.0)
	_add_multimesh("VillageGardenWalls", ubox, fence_tforms, _make_stone_mat(Color(0.42, 0.40, 0.36, 1.0)), 650.0)


func _build_roadside_details() -> void:
	# 1. Authentic German white-and-black reflective Leitpfosten (delineator posts) along A5, Forest Highway & Lakeside Drive
	var post_mesh: BoxMesh = BoxMesh.new()
	post_mesh.size = Vector3(0.14, 1.05, 0.08)
	var post_mat: StandardMaterial3D = StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.94, 0.94, 0.92, 1.0)
	post_mat.roughness = 0.42

	var refl_mesh: BoxMesh = BoxMesh.new()
	refl_mesh.size = Vector3(0.15, 0.18, 0.10)
	var refl_mat: StandardMaterial3D = StandardMaterial3D.new()
	refl_mat.albedo_color = Color(1.0, 0.96, 0.85, 1.0)
	refl_mat.emission_enabled = true
	refl_mat.emission = Color(1.0, 0.92, 0.72, 1.0)
	refl_mat.emission_energy_multiplier = 2.6
	_festival_mats.append(refl_mat)

	var lp_tforms: Array[Transform3D] = []
	var refl_tforms: Array[Transform3D] = []

	var road_x_specs: Array[Dictionary] = [
		{"x": -510.0, "hw": 11.8, "z0": -590.0, "z1": 590.0},
		{"x": -180.0, "hw": 10.8, "z0": -600.0, "z1": 600.0},
		{"x": 120.0, "hw": 12.8, "z0": -600.0, "z1": 600.0},
		{"x": 235.0, "hw": 10.8, "z0": -600.0, "z1": 600.0},
	]
	for rs: Dictionary in road_x_specs:
		var rx: float = float(rs["x"])
		var hw: float = float(rs["hw"])
		var z: float = float(rs["z0"])
		while z <= float(rs["z1"]):
			var near_cross: bool = false
			for cz: float in [-480.0, -180.0, 140.0, 480.0]:
				if absf(z - cz) < 22.0:
					near_cross = true
					break
			# Keep clear of A5 ramp merge zone
			if absf(rx - 120.0) < 1.0 and z > 60.0 and z < 215.0:
				near_cross = true
			if not near_cross:
				for side: float in [-1.0, 1.0]:
					var px: float = rx + side * hw
					lp_tforms.append(Transform3D(Basis.IDENTITY, Vector3(px, GROUND_Y + 0.52, z)))
					refl_tforms.append(Transform3D(Basis.IDENTITY, Vector3(px, GROUND_Y + 0.82, z)))
			z += 42.0

	_add_multimesh("GermanLeitpfosten", post_mesh, lp_tforms, post_mat, 420.0, false)
	_add_multimesh("GermanLeitpfostenReflectors", refl_mesh, refl_tforms, refl_mat, 380.0, false)

	# 2. Warm European Village Lantern Streetlamps along Tanndorf & Waldkirch streets
	var lamp_pole_mesh: CylinderMesh = CylinderMesh.new()
	lamp_pole_mesh.height = 5.4
	lamp_pole_mesh.top_radius = 0.08
	lamp_pole_mesh.bottom_radius = 0.13
	var pole_mat: StandardMaterial3D = StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.14, 0.16, 0.18, 1.0)
	pole_mat.metallic = 0.72
	pole_mat.roughness = 0.40

	var bulb_mesh: SphereMesh = SphereMesh.new()
	bulb_mesh.radius = 0.28
	bulb_mesh.height = 0.56
	bulb_mesh.radial_segments = 8
	bulb_mesh.rings = 5
	_lantern_bulb_mat = StandardMaterial3D.new()
	_lantern_bulb_mat.albedo_color = Color(1.0, 0.86, 0.52, 1.0)
	_lantern_bulb_mat.emission_enabled = true
	_lantern_bulb_mat.emission = Color(1.0, 0.80, 0.40, 1.0)
	_lantern_bulb_mat.emission_energy_multiplier = 6.0

	var l_poles: Array[Transform3D] = []
	var l_bulbs: Array[Transform3D] = []
	var lamp_coords: Array[Vector2] = []
	# Along Tanndorf (west edge of Titisee Uferstrasse & east edge of A5) and Waldkirch (Dorfstrasse Mitte)
	for lz: float in [-380.0, -280.0, -100.0, -20.0, 60.0, 240.0, 340.0, 420.0]:
		lamp_coords.append(Vector2(222.5, lz))
		lamp_coords.append(Vector2(134.5, lz))
	for lx: float in [-460.0, -415.0, -295.0, -230.0, 165.0, 200.0]:
		lamp_coords.append(Vector2(lx, -166.5))

	for idx: int in range(lamp_coords.size()):
		var p2: Vector2 = lamp_coords[idx]
		l_poles.append(Transform3D(Basis.IDENTITY, Vector3(p2.x, GROUND_Y + 2.7, p2.y)))
		l_bulbs.append(Transform3D(Basis.IDENTITY, Vector3(p2.x, GROUND_Y + 5.55, p2.y)))
		# Add real warm distance-faded OmniLight3D on every 2nd village lamp for cozy night atmosphere
		if idx % 2 == 0:
			var nl: OmniLight3D = OmniLight3D.new()
			nl.light_color = Color(1.0, 0.80, 0.44, 1.0)
			nl.light_energy = 14.0
			nl.omni_range = 42.0
			nl.omni_attenuation = 1.35
			nl.shadow_enabled = false
			nl.distance_fade_enabled = true
			nl.distance_fade_begin = 150.0
			nl.distance_fade_length = 45.0
			nl.position = Vector3(p2.x, GROUND_Y + 5.3, p2.y)
			_container.add_child(nl)
			_street_spots.append(nl)

	_add_multimesh("VillageLanternPoles", lamp_pole_mesh, l_poles, pole_mat, 550.0, false)
	_add_multimesh("VillageLanternBulbs", bulb_mesh, l_bulbs, _lantern_bulb_mat, 650.0, false)

	# 3. Lakeside Wooden Jetty & Alpine Boathouse extending flush from Titisee Seawall (X=262..295.5) with deep corner pilings
	var wood_mat: StandardMaterial3D = StandardMaterial3D.new()
	wood_mat.albedo_color = Color(0.32, 0.22, 0.14, 1.0)
	wood_mat.normal_enabled = true
	wood_mat.normal_texture = PbrTextureFactoryScript.get_bark_normal_map()
	wood_mat.normal_scale = 0.45
	wood_mat.roughness = 0.85
	wood_mat.uv1_triplanar = true
	wood_mat.uv1_world_triplanar = true
	wood_mat.uv1_scale = Vector3(0.35, 0.35, 0.35)
	var ubox: BoxMesh = BoxMesh.new()
	ubox.size = Vector3.ONE
	var pier_z: float = -20.0
	var jetty_tforms: Array[Transform3D] = [
		# Pier walkway connected flush to seawall (X=262..286)
		Transform3D(Basis.IDENTITY, Vector3(274.0, GROUND_Y + 0.15, pier_z)).scaled_local(Vector3(24.0, 0.35, 5.2)),
		# Widened boathouse deck platform (X=285..295.5, Z=-24.0..-16.0) fully supporting all 4 corners of boathouse!
		Transform3D(Basis.IDENTITY, Vector3(290.25, GROUND_Y + 0.15, pier_z)).scaled_local(Vector3(10.5, 0.42, 8.2)),
	]
	for px: float in [267.0, 274.0, 281.0]:
		for pz_off: float in [-2.2, 2.2]:
			jetty_tforms.append(Transform3D(Basis.IDENTITY, Vector3(px, GROUND_Y - 2.2, pier_z + pz_off)).scaled_local(Vector3(0.45, 5.0, 0.45)))
	for bpx: float in [285.8, 290.25, 294.7]:
		for bpz: float in [-3.6, 3.6]:
			jetty_tforms.append(Transform3D(Basis.IDENTITY, Vector3(bpx, GROUND_Y - 2.3, pier_z + bpz)).scaled_local(Vector3(0.55, 5.2, 0.55)))
	_add_multimesh("TitiseeWoodenJetty", ubox, jetty_tforms, wood_mat, 750.0)

	# Boathouse seated squarely on its widened platform
	var bh_x: float = 290.25
	_add_multimesh("TitiseeBoathouse", ubox, [
		Transform3D(Basis.IDENTITY, Vector3(bh_x, GROUND_Y + 2.35, pier_z)).scaled_local(Vector3(8.6, 4.2, 6.4)),
	], wood_mat, 800.0)
	_add_multimesh("TitiseeBoathouseGables", _create_gable_walls_mesh(), [
		Transform3D(Basis.IDENTITY, Vector3(bh_x, GROUND_Y + 4.45 - 1.5, pier_z)).scaled_local(Vector3(8.6, 3.0, 6.4)),
	], wood_mat, 800.0)
	_add_multimesh("TitiseeBoathouseRoof", _create_eaves_roof_mesh(), [
		Transform3D(Basis.IDENTITY, Vector3(bh_x, GROUND_Y + 4.45 + 1.5 - 0.06, pier_z)).scaled_local(Vector3(9.8, 3.0, 7.8)),
	], _make_roof_mat(Color(0.50, 0.20, 0.12, 1.0)), 800.0)
	if _church_glow_mat != null:
		_add_multimesh("TitiseeBoathouseWin", ubox, [
			Transform3D(Basis.IDENTITY, Vector3(bh_x, GROUND_Y + 2.5, pier_z)).scaled_local(Vector3(2.2, 1.5, 6.52)),
		], _church_glow_mat, 750.0, false)

	# 4. Ground-level Autobahn A5 overhead blue gantries (at Z = -280 and Z = +290 over X = 120) with real German signs & colliders!
	var a5_steel_mat: StandardMaterial3D = StandardMaterial3D.new()
	a5_steel_mat.albedo_color = Color(0.24, 0.26, 0.29, 1.0)
	a5_steel_mat.metallic = 0.76
	a5_steel_mat.roughness = 0.36
	var a5_back_mat: StandardMaterial3D = StandardMaterial3D.new()
	a5_back_mat.albedo_color = Color(0.11, 0.13, 0.16, 1.0)
	a5_back_mat.metallic = 0.65
	a5_back_mat.roughness = 0.50

	var a5_steel: Array[Transform3D] = []
	var a5_col_body: StaticBody3D = StaticBody3D.new()
	a5_col_body.name = "AutobahnA5GantryColliders"
	a5_col_body.collision_layer = 1
	a5_col_body.collision_mask = 0

	var a5_specs: Array[Dictionary] = [
		{"z": -280.0, "route": "A5", "title": "FREIBURG   TITISEE", "sub": "Tanndorf Dorf  |  Raststatte 420m"},
		{"z": 290.0, "route": "A5", "title": "KARLSRUHE   BASEL", "sub": "A81 Auffahrt Nord  |  Schwarzwald"},
	]
	var a5_vp_root: Node = Node.new()
	a5_vp_root.name = "A5SignViewports"
	_container.add_child(a5_vp_root)

	for s_idx: int in range(a5_specs.size()):
		var sp: Dictionary = a5_specs[s_idx]
		var gz: float = float(sp["z"])
		a5_steel.append(Transform3D(Basis.IDENTITY, Vector3(106.4, GROUND_Y + 4.4, gz)).scaled_local(Vector3(0.55, 8.8, 0.55)))
		a5_steel.append(Transform3D(Basis.IDENTITY, Vector3(133.6, GROUND_Y + 4.4, gz)).scaled_local(Vector3(0.55, 8.8, 0.55)))
		a5_steel.append(Transform3D(Basis.IDENTITY, Vector3(120.0, GROUND_Y + 8.3, gz)).scaled_local(Vector3(27.8, 0.55, 0.55)))
		a5_steel.append(Transform3D(Basis.IDENTITY, Vector3(120.0, GROUND_Y + 7.2, gz)).scaled_local(Vector3(27.8, 0.35, 0.45)))

		for px: float in [106.4, 133.6]:
			var pcs: CollisionShape3D = CollisionShape3D.new()
			var pbs: BoxShape3D = BoxShape3D.new()
			pbs.size = Vector3(0.65, 8.8, 0.65)
			pcs.shape = pbs
			pcs.position = Vector3(px, GROUND_Y + 4.4, gz)
			a5_col_body.add_child(pcs)

		var sign_mat: StandardMaterial3D = _create_a5_sign_material(a5_vp_root, sp, s_idx)
		var back_mi: MeshInstance3D = MeshInstance3D.new()
		back_mi.name = "A5GantryBack_%d" % s_idx
		var b_mesh: BoxMesh = BoxMesh.new()
		b_mesh.size = Vector3(10.6, 2.7, 0.16)
		back_mi.mesh = b_mesh
		back_mi.material_override = a5_back_mat
		back_mi.position = Vector3(120.0, GROUND_Y + 7.75, gz)
		back_mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_container.add_child(back_mi)

		# Double-sided readable sign faces (facing -Z northbound & +Z southbound)
		var face_q: QuadMesh = QuadMesh.new()
		face_q.size = Vector2(10.4, 2.55)
		for side_dir: float in [-1.0, 1.0]:
			var face_mi: MeshInstance3D = MeshInstance3D.new()
			face_mi.name = "A5GantryFace_%d_%s" % [s_idx, "N" if side_dir < 0.0 else "S"]
			face_mi.mesh = face_q
			face_mi.material_override = sign_mat
			face_mi.position = Vector3(120.0, GROUND_Y + 7.75, gz + side_dir * 0.10)
			if side_dir < 0.0:
				face_mi.rotation.y = PI
			face_mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			face_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_container.add_child(face_mi)

	_add_multimesh("AutobahnA5Gantries", ubox, a5_steel, a5_steel_mat, 700.0)
	_container.add_child(a5_col_body)


func _create_eaves_roof_mesh() -> ArrayMesh:
	# Authentic thick overhanging German gable roof shell (ridge along local X -0.5..+0.5):
	# Sloped terracotta/slate outer planes, recessed underside roof soffit, and thin fascia lips
	# so the overhanging roof projects cleanly past the Fachwerk triangular gable walls!
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var th: float = 0.08
	var rl: Vector3 = Vector3(-0.5, 0.5, 0.0)
	var rr: Vector3 = Vector3(0.5, 0.5, 0.0)
	var fl: Vector3 = Vector3(-0.5, -0.5, 0.5)
	var fr: Vector3 = Vector3(0.5, -0.5, 0.5)
	var bl: Vector3 = Vector3(-0.5, -0.5, -0.5)
	var br: Vector3 = Vector3(0.5, -0.5, -0.5)

	var rli: Vector3 = rl - Vector3(0.0, th, 0.0)
	var rri: Vector3 = rr - Vector3(0.0, th, 0.0)
	var fli: Vector3 = fl - Vector3(0.0, th, 0.0)
	var fri: Vector3 = fr - Vector3(0.0, th, 0.0)
	var bli: Vector3 = bl - Vector3(0.0, th, 0.0)
	var bri: Vector3 = br - Vector3(0.0, th, 0.0)

	var n_front: Vector3 = Vector3(0.0, 0.5, 1.0).normalized()
	var n_back: Vector3 = Vector3(0.0, 0.5, -1.0).normalized()
	# Outer roof slopes (+Z and -Z)
	_emit_quad(st, rl, rr, fr, fl, n_front, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
	_emit_quad(st, rr, rl, bl, br, n_back, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
	# Underside eave slopes (facing downward so eaves never look hollow from street level)
	_emit_quad(st, rri, rli, fli, fri, -n_front, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
	_emit_quad(st, rli, rri, bri, bli, -n_back, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
	# Front & back eave fascia edges
	_emit_quad(st, fl, fr, fri, fli, Vector3(0, 0, 1), Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
	_emit_quad(st, br, bl, bli, bri, Vector3(0, 0, -1), Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
	# Thin bargeboard trim along +X and -X gable overhangs (leaving triangle open for Fachwerk gable wall!)
	_emit_quad(st, rr, rri, fri, fr, Vector3.RIGHT, Vector2(0, 0), Vector2(0, 1), Vector2(1, 1), Vector2(1, 0))
	_emit_quad(st, br, bri, rri, rr, Vector3.RIGHT, Vector2(0, 0), Vector2(0, 1), Vector2(1, 1), Vector2(1, 0))
	_emit_quad(st, fl, fli, rli, rl, Vector3.LEFT, Vector2(0, 0), Vector2(0, 1), Vector2(1, 1), Vector2(1, 0))
	_emit_quad(st, rl, rli, bli, bl, Vector3.LEFT, Vector2(0, 0), Vector2(0, 1), Vector2(1, 1), Vector2(1, 0))
	st.generate_tangents()
	return st.commit()


func _create_gable_walls_mesh() -> ArrayMesh:
	# Triangular vertical gable wall ends (Y in [+0.5..+1.5] so fh4_building.gdshader renders upper-story Fachwerk, never plinth!)
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rl: Vector3 = Vector3(-0.5, 1.5, 0.0)
	var rr: Vector3 = Vector3(0.5, 1.5, 0.0)
	var fl: Vector3 = Vector3(-0.5, 0.5, 0.5)
	var fr: Vector3 = Vector3(0.5, 0.5, 0.5)
	var bl: Vector3 = Vector3(-0.5, 0.5, -0.5)
	var br: Vector3 = Vector3(0.5, 0.5, -0.5)
	# +X gable triangle (CW: rr -> br -> fr)
	st.set_normal(Vector3.RIGHT); st.set_uv(Vector2(0.5, 0)); st.add_vertex(rr)
	st.set_normal(Vector3.RIGHT); st.set_uv(Vector2(0, 1)); st.add_vertex(br)
	st.set_normal(Vector3.RIGHT); st.set_uv(Vector2(1, 1)); st.add_vertex(fr)
	# -X gable triangle (CW: rl -> fl -> bl)
	st.set_normal(Vector3.LEFT); st.set_uv(Vector2(0.5, 0)); st.add_vertex(rl)
	st.set_normal(Vector3.LEFT); st.set_uv(Vector2(0, 1)); st.add_vertex(fl)
	st.set_normal(Vector3.LEFT); st.set_uv(Vector2(1, 1)); st.add_vertex(bl)
	st.generate_tangents()
	return st.commit()


func _create_a5_sign_material(vp_root: Node, spec: Dictionary, idx: int) -> StandardMaterial3D:
	var vp: SubViewport = SubViewport.new()
	vp.name = "A5SignVP_%d" % idx
	vp.size = Vector2i(1024, 256)
	vp.disable_3d = true
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	vp_root.add_child(vp)

	var font: SystemFont = SystemFont.new()
	font.font_names = PackedStringArray(["DIN Alternate", "Segoe UI", "Arial", "Liberation Sans"])
	font.font_weight = 700

	var root_ctrl: Control = Control.new()
	root_ctrl.size = Vector2(1024.0, 256.0)
	vp.add_child(root_ctrl)

	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.01, 0.23, 0.54, 1.0)
	bg.size = Vector2(1024.0, 256.0)
	root_ctrl.add_child(bg)

	var border: ColorRect = ColorRect.new()
	border.color = Color(0.96, 0.97, 0.98, 1.0)
	border.position = Vector2(12.0, 12.0)
	border.size = Vector2(1000.0, 232.0)
	root_ctrl.add_child(border)

	var inner: ColorRect = ColorRect.new()
	inner.color = Color(0.015, 0.25, 0.58, 1.0)
	inner.position = Vector2(22.0, 22.0)
	inner.size = Vector2(980.0, 212.0)
	root_ctrl.add_child(inner)

	var shield_b: ColorRect = ColorRect.new()
	shield_b.color = Color(0.98, 0.98, 0.99, 1.0)
	shield_b.position = Vector2(44.0, 56.0)
	shield_b.size = Vector2(138.0, 114.0)
	root_ctrl.add_child(shield_b)

	var shield_f: ColorRect = ColorRect.new()
	shield_f.color = Color(0.01, 0.19, 0.48, 1.0)
	shield_f.position = Vector2(52.0, 64.0)
	shield_f.size = Vector2(122.0, 98.0)
	root_ctrl.add_child(shield_f)

	var route_lbl: Label = Label.new()
	route_lbl.text = String(spec["route"])
	route_lbl.position = Vector2(52.0, 64.0)
	route_lbl.size = Vector2(122.0, 98.0)
	route_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	route_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	route_lbl.add_theme_font_override("font", font)
	route_lbl.add_theme_font_size_override("font_size", 56)
	route_lbl.add_theme_color_override("font_color", Color.WHITE)
	root_ctrl.add_child(route_lbl)

	var title_lbl: Label = Label.new()
	title_lbl.text = String(spec["title"])
	title_lbl.position = Vector2(204.0, 42.0)
	title_lbl.size = Vector2(780.0, 96.0)
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title_lbl.add_theme_font_override("font", font)
	title_lbl.add_theme_font_size_override("font_size", 54)
	title_lbl.add_theme_color_override("font_color", Color.WHITE)
	root_ctrl.add_child(title_lbl)

	var sub_lbl: Label = Label.new()
	sub_lbl.text = String(spec["sub"])
	sub_lbl.position = Vector2(204.0, 140.0)
	sub_lbl.size = Vector2(780.0, 68.0)
	sub_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	sub_lbl.add_theme_font_override("font", font)
	sub_lbl.add_theme_font_size_override("font_size", 36)
	sub_lbl.add_theme_color_override("font_color", Color(0.92, 0.96, 1.0, 1.0))
	root_ctrl.add_child(sub_lbl)

	var tex: ViewportTexture = vp.get_texture()
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.emission_enabled = true
	mat.emission_texture = tex
	mat.emission_energy_multiplier = 0.65
	mat.roughness = 0.24
	mat.metallic = 0.12
	return mat


func _add_multimesh(mm_name: String, mesh: Mesh, tforms: Array[Transform3D], mat: Material, fade_end: float, casts_shadow: bool = true) -> void:
	if tforms.is_empty():
		return
	var mm: MultiMesh = MultiMesh.new()
	mm.mesh = mesh
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.instance_count = tforms.size()
	for i: int in range(tforms.size()):
		mm.set_instance_transform(i, tforms[i])
	var inst: MultiMeshInstance3D = MultiMeshInstance3D.new()
	inst.name = mm_name
	inst.multimesh = mm
	inst.material_override = mat
	inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if casts_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if fade_end > 0.0:
		inst.visibility_range_begin = 0.0
		inst.visibility_range_end = fade_end
		inst.visibility_range_end_margin = 55.0
		inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	_container.add_child(inst)


func get_minimap_roads() -> Array[Dictionary]:
	return _minimap_roads


func get_building_footprints() -> Array[Rect2]:
	return _building_footprints


func get_village_building_count() -> int:
	return _village_building_count


func get_district_name(world_pos: Vector3) -> String:
	if world_pos.y > -2.5:
		if (world_pos.x < -300.0 and absf(world_pos.z) < 425.0) or (absf(world_pos.x) < 25.0 and world_pos.z >= 120.0 and world_pos.z <= 280.0):
			return "SCHWARZWALD BERGTUNNEL"
		return "AUTOBAHN A81 SCHWARZWALD"
	if world_pos.y > -16.5:
		if world_pos.z < 130.0:
			return "AUSFAHRT TANNDORF"
		return "AUFFAHRT A81 NORD"
	if Vector2(world_pos.x + 65.0, world_pos.z - 140.0).length() < 75.0:
		return "AUTOBAHN RASTSTATTE"
	if world_pos.x > 195.0:
		return "TITISEE UFERSTRASSE"
	if world_pos.x > 60.0:
		return "TANNDORF & AUTOBAHN A5"
	if world_pos.x < -490.0:
		return "SCHWARZWALDHOCHSTRASSE"
	if world_pos.x < -195.0 and absf(world_pos.z) < 460.0:
		return "WALDKIRCH DORF"
	return "SCHWARZWALD FORST"


func set_time_of_day_preset(preset: int) -> void:
	var is_day: bool = (preset == 1)
	var day_fac: float = 1.0 if is_day else (0.55 if preset == 2 else (0.42 if preset == 3 else 0.0))
	# Linear-calibrated atmospheric haze colors (prevents bright white snow-out on distant geometry)
	var fog_col: Color = Color(0.012, 0.018, 0.030) if preset == 0 else (Color(0.24, 0.12, 0.08) if preset == 2 else (Color(0.10, 0.14, 0.22) if preset == 3 else Color(0.18, 0.28, 0.40)))
	if _building_mat != null:
		_building_mat.set_shader_parameter("window_emission_scale", 0.0 if is_day else (0.58 if preset >= 2 else 1.0))
		_building_mat.set_shader_parameter("daytime_factor", day_fac)
		_building_mat.set_shader_parameter("fog_albedo", Vector3(fog_col.r, fog_col.g, fog_col.b))
	for fm: StandardMaterial3D in _festival_mats:
		fm.emission_energy_multiplier = 0.7 if is_day else 3.0
	if _lantern_bulb_mat != null:
		_lantern_bulb_mat.emission_energy_multiplier = 0.0 if is_day else (4.2 if preset >= 2 else 6.0)
	if _church_glow_mat != null:
		_church_glow_mat.emission_energy_multiplier = 0.0 if is_day else (1.8 if preset >= 2 else 2.8)
	for l: OmniLight3D in _street_spots:
		if is_instance_valid(l):
			l.visible = not is_day
			l.light_energy = 7.5 if preset >= 2 else 11.0
