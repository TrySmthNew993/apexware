@tool
extends Node3D
class_name TokyoEnvironment

## Schwarzwald (Black Forest) & Alpine Valley Environment:
## - High-resolution 180x180 sculpted Schwarzwald mountain terrain & Titisee Lake basin
## - Dense multi-tiered Black Forest (1,150+ 3-tier spruce/pine conifers, multi-lobe beech & birch trees,
##   forest shrubs & mossy granite boulders) with strict road, Autobahn & village clearance
## - Collision-safe Autobahn A81 viaduct piers (zero street obstruction)
## - Foothill alpine chalets, Burg Hohenfels hilltop castle, northern stone arch viaduct,
##   and Alpine ridge wind turbines
## - All structures mathematically grounded to get_terrain_height(x, z).

const CLEARANCE_M: float = 34.0
const GROUND_Y: float = -18.0
const BARRIER_TOP_Y: float = 1.15
const PILLAR_SPACING_M: float = 40.0
const PbrTextureFactoryScript = preload("res://scripts/pbr_texture_factory.gd")

@export var build_environment: bool = true
@export var visibility_end: float = 1050.0

var _track: Node3D = null
var _open_world: Node3D = null
var _container: Node3D = null
var _terrain_mat: ShaderMaterial = null
var _building_mat: ShaderMaterial = null
var _water_mat: ShaderMaterial = null
var _flood_lamp_mat: StandardMaterial3D = null
var _castle_mat: StandardMaterial3D = null
var _beacon_mat: StandardMaterial3D = null
var _building_footprints: Array[Rect2] = []
var _tree_positions: Array[Vector2] = []
var _forest_tree_count: int = 0


static func get_terrain_height(x: float, z: float) -> float:
	# Unified flat valley + lake rectangle: X in [-595..+720], Z in [-665..+665].
	# Guarantees 100% C1-continuous terrain across the entire 2600x2600m map with ZERO cliff seams!
	var valley_x: float = maxf(0.0, maxf(-595.0 - x, x - 720.0))
	var valley_z: float = maxf(0.0, absf(z) - 665.0)
	var out_dist: float = Vector2(valley_x, valley_z).length()

	# Titisee alpine lake basin (strictly east of seawall X > 264, within X < 720 and |Z| < 665)
	if x > 264.0 and x < 720.0 and absf(z) < 665.0:
		var edge_x: float = minf(x - 264.0, 720.0 - x)
		var edge_z: float = 665.0 - absf(z)
		var basin_t: float = clampf(minf(edge_x, edge_z) / 36.0, 0.0, 1.0)
		return lerpf(GROUND_Y, GROUND_Y - 4.5, basin_t * basin_t * (3.0 - 2.0 * basin_t))

	if out_dist <= 0.1:
		return GROUND_Y

	# Smooth rolling Black Forest foothills rising into dramatic Alpine mountain ridges
	var rise_t: float = clampf(out_dist / 165.0, 0.0, 1.0)
	var smooth_rise: float = rise_t * rise_t * (3.0 - 2.0 * rise_t)
	var ridge_a: float = sin(x * 0.0052 + 0.7) * cos(z * 0.0046 - 0.4) * 0.5 + 0.5
	var ridge_b: float = sin(x * 0.0115 - z * 0.0088) * 0.5 + 0.5
	var ridge_c: float = cos(x * 0.0028 + z * 0.0031 + 1.2) * 0.5 + 0.5
	var hill_h: float = 20.0 + ridge_a * 64.0 + ridge_b * 28.0 + ridge_c * 18.0
	return GROUND_Y + hill_h * smooth_rise


func _ready() -> void:
	if Engine.is_editor_hint():
		if build_environment:
			_build()
		return
	_build()


func _build() -> void:
	_clear()
	_building_footprints.clear()
	_tree_positions.clear()
	_forest_tree_count = 0

	_container = Node3D.new()
	_container.name = "_GeneratedTokyoEnv"
	add_child(_container)

	_track = get_parent().get_node_or_null("TrackShutoku")
	if _track == null:
		push_error("TokyoEnvironment: sibling TrackShutoku node not found")
		return
	var loop_len: float = _track.get_loop_length()
	if loop_len <= 0.0:
		return

	# Ensure sibling TokyoOpenWorld has built its village footprints so zero trees spawn inside houses
	_open_world = get_parent().get_node_or_null("TokyoOpenWorld")
	if _open_world != null:
		if _open_world.has_method("ensure_built"):
			_open_world.call("ensure_built")
		if _open_world.has_method("get_building_footprints"):
			var raw_fps: Variant = _open_world.call("get_building_footprints")
			if raw_fps is Array:
				for fp: Variant in raw_fps:
					if fp is Rect2:
						_building_footprints.append(fp as Rect2)

	_build_schwarzwald_terrain()
	_build_titisee_lake()
	_build_pillars(loop_len)
	_build_foothill_chalets()
	_build_schwarzwald_forests()
	_build_alpine_landmarks()
	_build_autobahn_furniture(loop_len)


func _clear() -> void:
	var existing: Node = get_node_or_null("_GeneratedTokyoEnv")
	if existing != null:
		existing.queue_free()


func _apply_fade(inst: GeometryInstance3D, range_end: float, casts_shadow: bool = false) -> void:
	inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if casts_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if range_end > 0.0:
		inst.visibility_range_begin = 0.0
		inst.visibility_range_end = range_end
		inst.visibility_range_end_margin = 65.0
		inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF


func _add_multimesh(mm_name: String, mesh: Mesh, tforms: Array[Transform3D], mat: Material, range_end: float = -1.0, casts_shadow: bool = true) -> void:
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
	_apply_fade(inst, visibility_end if range_end < 0.0 else range_end, casts_shadow)
	_container.add_child(inst)


func _std_mat(alb: Color, emi: Color, energy: float, met: float, rough: float) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = alb
	if energy > 0.0:
		m.emission_enabled = true
		m.emission = emi
		m.emission_energy_multiplier = energy
	m.metallic = met
	m.roughness = rough
	return m


func _stone_concrete_mat(tint: Color = Color(0.32, 0.30, 0.27, 1.0)) -> StandardMaterial3D:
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


func _foliage_mat(tint: Color) -> StandardMaterial3D:
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = tint
	m.albedo_texture = PbrTextureFactoryScript.get_foliage_detail()
	m.roughness = 0.86
	m.metallic_specular = 0.18
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(0.55, 0.55, 0.55)
	return m


func _build_schwarzwald_terrain() -> void:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Expanded 220x220 terrain grid (3300x3300m, 15m quads) with checkerboard diagonals to eliminate hillside striping & world-edge cut-off
	var grid_n: int = 220
	var half_span: float = 1650.0
	var cx: float = -120.0
	var cz: float = 0.0
	var step: float = (half_span * 2.0) / float(grid_n)

	var verts: Array[Vector3] = []
	var norms: Array[Vector3] = []
	verts.resize((grid_n + 1) * (grid_n + 1))
	norms.resize((grid_n + 1) * (grid_n + 1))

	for iz: int in range(grid_n + 1):
		var wz: float = cz - half_span + float(iz) * step
		for ix: int in range(grid_n + 1):
			var wx: float = cx - half_span + float(ix) * step
			var wy: float = get_terrain_height(wx, wz)
			var idx: int = iz * (grid_n + 1) + ix
			verts[idx] = Vector3(wx, wy, wz)
			var hx: float = get_terrain_height(wx + 4.0, wz) - get_terrain_height(wx - 4.0, wz)
			var hz: float = get_terrain_height(wx, wz + 4.0) - get_terrain_height(wx, wz - 4.0)
			norms[idx] = Vector3(-hx, 8.0, -hz).normalized()

	for iz: int in range(grid_n):
		for ix: int in range(grid_n):
			var i00: int = iz * (grid_n + 1) + ix
			var i10: int = i00 + 1
			var i01: int = i00 + (grid_n + 1)
			var i11: int = i01 + 1

			if (ix + iz) % 2 == 0:
				st.set_normal(norms[i00]); st.set_uv(Vector2(float(ix), float(iz))); st.add_vertex(verts[i00])
				st.set_normal(norms[i10]); st.set_uv(Vector2(float(ix + 1), float(iz))); st.add_vertex(verts[i10])
				st.set_normal(norms[i11]); st.set_uv(Vector2(float(ix + 1), float(iz + 1))); st.add_vertex(verts[i11])

				st.set_normal(norms[i00]); st.set_uv(Vector2(float(ix), float(iz))); st.add_vertex(verts[i00])
				st.set_normal(norms[i11]); st.set_uv(Vector2(float(ix + 1), float(iz + 1))); st.add_vertex(verts[i11])
				st.set_normal(norms[i01]); st.set_uv(Vector2(float(ix), float(iz + 1))); st.add_vertex(verts[i01])
			else:
				st.set_normal(norms[i00]); st.set_uv(Vector2(float(ix), float(iz))); st.add_vertex(verts[i00])
				st.set_normal(norms[i10]); st.set_uv(Vector2(float(ix + 1), float(iz))); st.add_vertex(verts[i10])
				st.set_normal(norms[i01]); st.set_uv(Vector2(float(ix), float(iz + 1))); st.add_vertex(verts[i01])

				st.set_normal(norms[i10]); st.set_uv(Vector2(float(ix + 1), float(iz))); st.add_vertex(verts[i10])
				st.set_normal(norms[i11]); st.set_uv(Vector2(float(ix + 1), float(iz + 1))); st.add_vertex(verts[i11])
				st.set_normal(norms[i01]); st.set_uv(Vector2(float(ix), float(iz + 1))); st.add_vertex(verts[i01])

	st.generate_tangents()
	_terrain_mat = ShaderMaterial.new()
	_terrain_mat.shader = load("res://shaders/fh4_terrain.gdshader") as Shader
	_terrain_mat.set_shader_parameter("grass_albedo_tex", PbrTextureFactoryScript.get_grass_albedo_detail())
	_terrain_mat.set_shader_parameter("grass_normal_tex", PbrTextureFactoryScript.get_grass_normal_map())
	_terrain_mat.set_shader_parameter("rock_albedo_tex", PbrTextureFactoryScript.get_rock_albedo_detail())
	_terrain_mat.set_shader_parameter("rock_normal_tex", PbrTextureFactoryScript.get_rock_normal_map())
	_terrain_mat.set_shader_parameter("daytime_factor", 0.0)

	var terrain_inst: MeshInstance3D = MeshInstance3D.new()
	terrain_inst.name = "SchwarzwaldTerrain"
	terrain_inst.mesh = st.commit()
	terrain_inst.material_override = _terrain_mat
	_apply_fade(terrain_inst, 0.0)
	_container.add_child(terrain_inst)


func _build_titisee_lake() -> void:
	var sh: Shader = Shader.new()
	sh.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
uniform sampler2D water_normal_tex : hint_normal, repeat_enable;
uniform float daytime_factor : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	vec2 uv1 = UV * vec2(24.0, 76.0) + vec2(TIME * 0.011, TIME * 0.016);
	vec2 uv2 = UV * vec2(40.0, 124.0) - vec2(TIME * 0.015, -TIME * 0.009);
	vec3 n1 = texture(water_normal_tex, uv1).xyz * 2.0 - 1.0;
	vec3 n2 = texture(water_normal_tex, uv2).xyz * 2.0 - 1.0;
	vec3 nrm = normalize(vec3(n1.xy + n2.xy, 1.60));
	float shimmer = smoothstep(0.28, 0.85, nrm.x * 0.5 + 0.5);
	vec3 night_water = vec3(0.010, 0.022, 0.040);
	vec3 day_water = vec3(0.025, 0.115, 0.165);
	ALBEDO = mix(night_water, day_water, daytime_factor);
	METALLIC = 0.28;
	ROUGHNESS = 0.07;
	SPECULAR = 0.95;
	NORMAL_MAP = nrm * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.52;
	EMISSION = mix(vec3(0.14, 0.10, 0.04), vec3(0.05, 0.14, 0.22), daytime_factor) * (0.04 + 0.06 * shimmer);
}
"""
	_water_mat = ShaderMaterial.new()
	_water_mat.shader = sh
	_water_mat.set_shader_parameter("water_normal_tex", PbrTextureFactoryScript.get_water_normal_map())
	_water_mat.set_shader_parameter("daytime_factor", 0.0)

	# Unrotated alpine lake plane strictly east of seawall (west edge = 496 - 230 = +266.0, zero road overlap!).
	var water: MeshInstance3D = MeshInstance3D.new()
	water.name = "TitiseeLake"
	var wplane: PlaneMesh = PlaneMesh.new()
	wplane.size = Vector2(460.0, 1340.0)
	water.mesh = wplane
	water.material_override = _water_mat
	water.position = Vector3(496.0, GROUND_Y - 0.42, 0.0)
	_apply_fade(water, 0.0)
	_container.add_child(water)


func _build_pillars(loop_len: float) -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 20260201
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.height = 1.0; cyl.top_radius = 1.25; cyl.bottom_radius = 1.45
	var beam: BoxMesh = BoxMesh.new()
	beam.size = Vector3.ONE
	var mat: StandardMaterial3D = _stone_concrete_mat(Color(0.34, 0.32, 0.29, 1.0))
	var p_tforms: Array[Transform3D] = []
	var c_tforms: Array[Transform3D] = []

	var pier_body: StaticBody3D = StaticBody3D.new()
	pier_body.name = "AutobahnViaductPierColliders"
	pier_body.collision_layer = 1
	pier_body.collision_mask = 0

	var d: float = 0.0
	while d < loop_len:
		var f: Dictionary = _track.sample_track_frame(d)
		if f.is_empty():
			break
		if not bool(f["in_tunnel"]):
			var pos: Vector3 = f["pos"] as Vector3
			var up: Vector3 = f["up"] as Vector3
			var fwd: Vector3 = f["forward"] as Vector3
			var rgt: Vector3 = f["right"] as Vector3
			var cap_y: float = pos.y - 1.35
			var col_h: float = maxf(2.0, cap_y - GROUND_Y)
			# Crosshead cap beam always sits safely up at Y=-1.45 (16.5m clearance above streets)
			c_tforms.append(Transform3D(Basis(rgt, up, -fwd).orthonormalized(), pos + up * -1.45).scaled_local(Vector3(14.0, 1.2, 1.75)))
			# Only drop vertical column if completely clear of ground roads (zero street obstruction!)
			if _is_clear_of_ground_roads_only(pos.x, pos.z, 3.2):
				var mid: Vector3 = Vector3(pos.x, (cap_y + GROUND_Y) * 0.5, pos.z)
				p_tforms.append(Transform3D(Basis.IDENTITY, mid).scaled_local(Vector3(1.0, col_h, 1.0)))
				var cs: CollisionShape3D = CollisionShape3D.new()
				var cyl_s: CylinderShape3D = CylinderShape3D.new()
				cyl_s.radius = 1.40
				cyl_s.height = col_h
				cs.shape = cyl_s
				cs.position = mid
				pier_body.add_child(cs)
		d += PILLAR_SPACING_M + rng.randf_range(-3.0, 3.0)

	_add_multimesh("AutobahnViaductPillars", cyl, p_tforms, mat)
	_add_multimesh("AutobahnViaductBeams", beam, c_tforms, mat)
	_container.add_child(pier_body)


func _is_clear_of_ground_roads_only(x: float, z: float, margin: float) -> bool:
	for rx: float in [-510.0, -180.0, 120.0, 235.0]:
		var hw: float = 12.5 if absf(rx - 120.0) < 1.0 else 11.5
		if absf(x - rx) < (hw + margin):
			return false
	for rz: float in [-480.0, -180.0, 140.0, 480.0]:
		if absf(z - rz) < (12.0 + margin):
			return false
	# Autobahn Raststatte Plaza (-65, 140)
	if absf(x + 65.0) < (56.0 + margin) and absf(z - 140.0) < (56.0 + margin):
		return false
	return true


func _is_clear_of_open_roads(x: float, z: float, margin: float) -> bool:
	# Keep clear of N-S highways/boulevards, E-W Landstrassen, Raststatte Plaza, Ramp corridor, and Titisee Lake
	if x > 258.0 and x < 726.0 and absf(z) < 672.0:
		return false
	if not _is_clear_of_ground_roads_only(x, z, margin):
		return false
	# Ausfahrt / Auffahrt Ramp corridor (X in [4..132], Z in [-96..+378])
	if x > 4.0 and x < 132.0 and z > -96.0 and z < 378.0:
		return false
	return true


func _is_clear_of_buildings(x: float, z: float, radius: float) -> bool:
	var probe: Rect2 = Rect2(x - radius, z - radius, radius * 2.0, radius * 2.0)
	for fp: Rect2 in _building_footprints:
		if fp.intersects(probe):
			return false
	return true


func _is_clear_of_autobahn_loop(x: float, z: float, clearance: float) -> bool:
	if _track != null and _track.has_method("project_world_position_to_track"):
		var proj: Dictionary = _track.project_world_position_to_track(Vector3(x, 0.0, z))
		if not proj.is_empty():
			var d_lat: float = absf(float(proj["lateral_offset"]))
			var f: Dictionary = _track.sample_track_frame(float(proj["dist"]))
			if not f.is_empty():
				var tp: Vector3 = f["pos"] as Vector3
				var horiz_d: float = Vector2(x - tp.x, z - tp.z).length()
				if horiz_d < clearance or d_lat < clearance:
					return false
	return true


func _build_foothill_chalets() -> void:
	# Charming outer alpine chalets perched on gentle valley-edge meadows & lakeside foothills
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 20260512
	var ubox: BoxMesh = BoxMesh.new()
	ubox.size = Vector3.ONE
	var roof_prism: PrismMesh = PrismMesh.new()
	roof_prism.size = Vector3.ONE

	_building_mat = ShaderMaterial.new()
	_building_mat.shader = load("res://shaders/fh4_building.gdshader") as Shader
	_building_mat.set_shader_parameter("stone_albedo_tex", PbrTextureFactoryScript.get_stone_masonry_albedo())
	_building_mat.set_shader_parameter("stone_normal_tex", PbrTextureFactoryScript.get_stone_masonry_normal())
	_building_mat.set_shader_parameter("window_emission_scale", 1.0)
	_building_mat.set_shader_parameter("daytime_factor", 0.0)

	var terracotta_mat: StandardMaterial3D = StandardMaterial3D.new()
	terracotta_mat.albedo_color = Color(0.52, 0.21, 0.12, 1.0)
	terracotta_mat.normal_enabled = true
	terracotta_mat.normal_texture = PbrTextureFactoryScript.get_roof_tile_normal_map()
	terracotta_mat.normal_scale = 0.70
	terracotta_mat.roughness = 0.74
	terracotta_mat.uv1_triplanar = true
	terracotta_mat.uv1_world_triplanar = true
	terracotta_mat.uv1_scale = Vector3(0.38, 0.38, 0.38)

	var slate_mat: StandardMaterial3D = StandardMaterial3D.new()
	slate_mat.albedo_color = Color(0.14, 0.16, 0.20, 1.0)
	slate_mat.normal_enabled = true
	slate_mat.normal_texture = PbrTextureFactoryScript.get_roof_tile_normal_map()
	slate_mat.normal_scale = 0.70
	slate_mat.roughness = 0.74
	slate_mat.uv1_triplanar = true
	slate_mat.uv1_world_triplanar = true
	slate_mat.uv1_scale = Vector3(0.38, 0.38, 0.38)

	var chalet_tforms: Array[Transform3D] = []
	var terra_roofs: Array[Transform3D] = []
	var slate_roofs: Array[Transform3D] = []

	# Candidate foothill zones: West Forest edge (-582..-538), North/South valley meadows, East opposite lake bank (735..820)
	var placed: int = 0
	var tries: int = 0
	while placed < 26 and tries < 600:
		tries += 1
		var zone: int = tries % 3
		var cx: float
		var cz: float
		if zone == 0:
			cx = rng.randf_range(-576.0, -536.0)
			cz = rng.randf_range(-560.0, 560.0)
		elif zone == 1:
			cx = rng.randf_range(740.0, 825.0) # Opposite shore of Titisee lake!
			cz = rng.randf_range(-520.0, 520.0)
		else:
			cx = rng.randf_range(-460.0, 210.0)
			var sgn: float = 1.0 if (rng.randf() < 0.5) else -1.0
			cz = sgn * rng.randf_range(515.0, 625.0)

		var w: float = rng.randf_range(11.0, 15.0)
		var dep: float = rng.randf_range(9.5, 13.0)
		var rad: float = Vector2(w, dep).length() * 0.5 + 4.0
		if not _is_clear_of_open_roads(cx, cz, rad):
			continue
		if not _is_clear_of_buildings(cx, cz, rad + 4.0):
			continue
		if not _is_clear_of_autobahn_loop(cx, cz, CLEARANCE_M + rad):
			continue
		var gy: float = get_terrain_height(cx, cz)
		if gy > 14.0 or gy < GROUND_Y - 0.2:
			continue
		# Check local terrain slope isn't too steep for a chalet foundation
		var slope_diff: float = absf(get_terrain_height(cx + 6.0, cz) - gy) + absf(get_terrain_height(cx, cz + 6.0) - gy)
		if slope_diff > 4.0:
			continue

		var h: float = rng.randf_range(8.0, 12.0)
		var yaw: float = rng.randf_range(-0.35, 0.35) + (PI * 0.5 if zone == 1 else 0.0)
		var c_y: float = absf(cos(yaw))
		var s_y: float = absf(sin(yaw))
		var ext_x: float = c_y * w * 0.5 + s_y * dep * 0.5
		var ext_z: float = s_y * w * 0.5 + c_y * dep * 0.5
		var b_basis: Basis = Basis(Vector3.UP, yaw)
		# Sink base 1.8m into hillside so foundation never floats on mild slopes
		var base_y: float = gy - 1.8
		chalet_tforms.append(Transform3D(b_basis, Vector3(cx, base_y + (h + 1.8) * 0.5, cz)).scaled_local(Vector3(w, h + 1.8, dep)))
		var roof_h: float = clampf(minf(w, dep) * 0.44, 4.0, 5.8)
		var roof_xf: Transform3D = Transform3D(b_basis, Vector3(cx, gy + h + roof_h * 0.5 - 0.1, cz)).scaled_local(Vector3(w + 1.4, roof_h, dep + 1.4))
		if rng.randf() < 0.60:
			terra_roofs.append(roof_xf)
		else:
			slate_roofs.append(roof_xf)

		_building_footprints.append(Rect2(cx - ext_x - 3.0, cz - ext_z - 3.0, (ext_x + 3.0) * 2.0, (ext_z + 3.0) * 2.0))
		placed += 1

	_add_multimesh("AlpineFoothillChalets", ubox, chalet_tforms, _building_mat, 1450.0)
	_add_multimesh("FoothillTerracottaRoofs", roof_prism, terra_roofs, terracotta_mat, 1450.0)
	_add_multimesh("FoothillSlateRoofs", roof_prism, slate_roofs, slate_mat, 1450.0)


func _build_schwarzwald_forests() -> void:
	# Dense, multi-layered Black Forest (Schwarzwald):
	# - 3-tier conifer spruce/fir/pine trees (3 stacked whorls + bark-normal-mapped trunks) in 3 conifer tones
	# - Multi-lobe deciduous beech & golden-birch trees near meadows, villages & lakeshore
	# - Mossy alpine granite boulders & forest undergrowth shrubs
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 20260515

	var trunk_mesh: CylinderMesh = CylinderMesh.new()
	trunk_mesh.height = 1.0
	trunk_mesh.top_radius = 0.22
	trunk_mesh.bottom_radius = 0.38
	trunk_mesh.radial_segments = 7

	var conifer_mesh: ArrayMesh = _create_spruce_whorl_mesh()

	var dec_mesh: SphereMesh = SphereMesh.new()
	dec_mesh.radius = 1.0
	dec_mesh.height = 1.75
	dec_mesh.radial_segments = 9
	dec_mesh.rings = 5

	var boulder_mesh: SphereMesh = SphereMesh.new()
	boulder_mesh.radius = 1.0
	boulder_mesh.height = 1.35
	boulder_mesh.radial_segments = 7
	boulder_mesh.rings = 4

	var trunk_mat: StandardMaterial3D = StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.24, 0.16, 0.11, 1.0)
	trunk_mat.normal_enabled = true
	trunk_mat.normal_texture = PbrTextureFactoryScript.get_bark_normal_map()
	trunk_mat.normal_scale = 0.85
	trunk_mat.roughness = 0.92
	trunk_mat.uv1_triplanar = true
	trunk_mat.uv1_world_triplanar = true
	trunk_mat.uv1_scale = Vector3(0.45, 0.45, 0.45)

	var spruce_dark_mat: StandardMaterial3D = _foliage_mat(Color(0.038, 0.105, 0.042, 1.0))
	var pine_mid_mat: StandardMaterial3D = _foliage_mat(Color(0.058, 0.145, 0.052, 1.0))
	var fir_bright_mat: StandardMaterial3D = _foliage_mat(Color(0.088, 0.195, 0.062, 1.0))
	var beech_green_mat: StandardMaterial3D = _foliage_mat(Color(0.115, 0.240, 0.064, 1.0))
	var birch_gold_mat: StandardMaterial3D = _foliage_mat(Color(0.62, 0.36, 0.07, 1.0))
	var shrub_mat: StandardMaterial3D = _foliage_mat(Color(0.068, 0.160, 0.045, 1.0))
	var boulder_mat: StandardMaterial3D = _stone_concrete_mat(Color(0.24, 0.24, 0.23, 1.0))

	var trunks: Array[Transform3D] = []
	var spruce_cones: Array[Transform3D] = []
	var pine_cones: Array[Transform3D] = []
	var fir_cones: Array[Transform3D] = []
	var beech_crowns: Array[Transform3D] = []
	var birch_crowns: Array[Transform3D] = []
	var shrubs: Array[Transform3D] = []
	var boulders: Array[Transform3D] = []

	# Dense, multi-zone Schwarzwald Forest (~4,400+ trees!) carpeting mountains, highway edges, and valley groves:
	# Zone 0: Dense West Schwarzwald Forest Corridor directly lining Schwarzwaldhochstrasse (X in [-720..-524])
	# Zone 1: Deep West Schwarzwald Mountain Slopes (X in [-1180..-700], Z in [-1120..+1120])
	# Zone 2: North & South Alpine Foothill Forests (X in [-760..+560], |Z| in [502..1180])
	# Zone 3: Opposite Titisee Lakeshore Forest (X in [728..1180], Z in [-960..+960])
	# Zone 4: Valley Forest Groves & Autobahn Green Buffers (X in [-585..+254], Z in [-640..+640])
	var zone_targets: Array[Dictionary] = [
		{"target": 920, "max_tries": 3800, "x0": -720.0, "x1": -524.0, "z0": -720.0, "z1": 720.0, "conifer_prob": 0.88},
		{"target": 1020, "max_tries": 3800, "x0": -1180.0, "x1": -700.0, "z0": -1120.0, "z1": 1120.0, "conifer_prob": 0.86},
		{"target": 1100, "max_tries": 4800, "x0": -760.0, "x1": 560.0, "z0": 502.0, "z1": 1180.0, "mirror_z": true, "conifer_prob": 0.82},
		{"target": 720, "max_tries": 3200, "x0": 728.0, "x1": 1180.0, "z0": -960.0, "z1": 960.0, "conifer_prob": 0.80},
		{"target": 680, "max_tries": 6400, "x0": -582.0, "x1": 254.0, "z0": -640.0, "z1": 640.0, "conifer_prob": 0.68},
	]

	for zspec: Dictionary in zone_targets:
		var target: int = int(zspec["target"])
		var max_tries: int = int(zspec["max_tries"])
		var x0: float = float(zspec["x0"])
		var x1: float = float(zspec["x1"])
		var z0: float = float(zspec["z0"])
		var z1: float = float(zspec["z1"])
		var mirror_z: bool = bool(zspec.get("mirror_z", false))
		var conifer_prob: float = float(zspec["conifer_prob"])

		var placed: int = 0
		var tries: int = 0
		while placed < target and tries < max_tries:
			tries += 1
			var tx: float = rng.randf_range(x0, x1)
			var tz: float = rng.randf_range(z0, z1)
			if mirror_z and (tries % 2 == 0):
				tz = -tz

			if not _is_clear_of_open_roads(tx, tz, 5.2):
				continue
			if not _is_clear_of_buildings(tx, tz, 5.5):
				continue
			if not _is_clear_of_autobahn_loop(tx, tz, 27.0):
				continue
			# Keep Burg Hohenfels hilltop castle plateau (-750, -270) clear
			if Vector2(tx + 750.0, tz + 270.0).length() < 62.0:
				continue

			var gy: float = get_terrain_height(tx, tz)
			if gy > 68.0 or gy < GROUND_Y - 0.35:
				continue

			var sc: float = rng.randf_range(1.15, 2.25)
			var yaw: float = rng.randf_range(0.0, TAU)
			var t_basis: Basis = Basis(Vector3.UP, yaw)
			var trunk_h: float = 3.8 * sc
			# Ground trunk 1.0m below terrain so trees never float on mountain slopes
			trunks.append(Transform3D(t_basis, Vector3(tx, gy + trunk_h * 0.5 - 1.0, tz)).scaled_local(Vector3(sc * 0.9, trunk_h + 1.0, sc * 0.9)))

			if rng.randf() < conifer_prob:
				# Majestic 4-tier overlapping Schwarzwald Spruce / Fir silhouette with staggered serrated boughs!
				var tone_roll: float = rng.randf()
				var target_arr: Array[Transform3D] = spruce_cones if tone_roll < 0.38 else (pine_cones if tone_roll < 0.74 else fir_cones)
				var base_y: float = gy + trunk_h * 0.42
				var b1: Basis = Basis(Vector3.UP, yaw + 0.39)
				var b2: Basis = Basis(Vector3.UP, yaw + 0.78)
				var b3: Basis = Basis(Vector3.UP, yaw + 1.17)
				target_arr.append(Transform3D(t_basis, Vector3(tx, base_y + 2.2 * sc, tz)).scaled_local(Vector3(3.8 * sc, 5.0 * sc, 3.8 * sc)))
				target_arr.append(Transform3D(b1, Vector3(tx, base_y + 4.8 * sc, tz)).scaled_local(Vector3(3.1 * sc, 4.8 * sc, 3.1 * sc)))
				target_arr.append(Transform3D(b2, Vector3(tx, base_y + 7.2 * sc, tz)).scaled_local(Vector3(2.3 * sc, 4.5 * sc, 2.3 * sc)))
				target_arr.append(Transform3D(b3, Vector3(tx, base_y + 9.4 * sc, tz)).scaled_local(Vector3(1.4 * sc, 4.2 * sc, 1.4 * sc)))
			else:
				# Multi-lobe Deciduous Beech / Golden Birch crown
				var is_beech: bool = rng.randf() < 0.65
				var dec_arr: Array[Transform3D] = beech_crowns if is_beech else birch_crowns
				var c_y: float = gy + trunk_h + 1.4 * sc
				dec_arr.append(Transform3D(t_basis, Vector3(tx, c_y, tz)).scaled_local(Vector3(3.4 * sc, 2.9 * sc, 3.4 * sc)))
				var lobe_off: Vector3 = t_basis * Vector3(1.3 * sc, 0.8 * sc, 0.7 * sc)
				dec_arr.append(Transform3D(t_basis, Vector3(tx, c_y, tz) + lobe_off).scaled_local(Vector3(2.4 * sc, 2.2 * sc, 2.4 * sc)))

			# Forest floor undergrowth shrubs & mossy granite boulders
			if rng.randf() < 0.22:
				var s_ang: float = rng.randf_range(0.0, TAU)
				var sx: float = tx + cos(s_ang) * rng.randf_range(2.4, 4.8)
				var sz: float = tz + sin(s_ang) * rng.randf_range(2.4, 4.8)
				if _is_clear_of_open_roads(sx, sz, 2.5) and _is_clear_of_buildings(sx, sz, 2.5) and Vector2(sx + 750.0, sz + 270.0).length() > 62.0:
					var sgy: float = get_terrain_height(sx, sz)
					if sgy >= GROUND_Y - 0.2:
						if rng.randf() < 0.72:
							var ssc: float = rng.randf_range(1.1, 2.2)
							shrubs.append(Transform3D(Basis(Vector3.UP, s_ang), Vector3(sx, sgy + 0.35 * ssc, sz)).scaled_local(Vector3(1.6 * ssc, 0.95 * ssc, 1.5 * ssc)))
						else:
							var bsc: float = rng.randf_range(1.0, 2.6)
							boulders.append(Transform3D(Basis(Vector3.UP, s_ang), Vector3(sx, sgy + 0.25 * bsc, sz)).scaled_local(Vector3(1.7 * bsc, 1.0 * bsc, 1.4 * bsc)))

			_tree_positions.append(Vector2(tx, tz))
			_forest_tree_count += 1
			placed += 1

	_add_multimesh("SchwarzwaldTreeTrunks", trunk_mesh, trunks, trunk_mat, 1150.0, true)
	_add_multimesh("SchwarzwaldSpruceDark", conifer_mesh, spruce_cones, spruce_dark_mat, 1750.0, true)
	_add_multimesh("SchwarzwaldPineMid", conifer_mesh, pine_cones, pine_mid_mat, 1750.0, true)
	_add_multimesh("SchwarzwaldFirBright", conifer_mesh, fir_cones, fir_bright_mat, 1750.0, true)
	_add_multimesh("SchwarzwaldBeechCrowns", dec_mesh, beech_crowns, beech_green_mat, 1550.0, true)
	_add_multimesh("SchwarzwaldBirchGold", dec_mesh, birch_crowns, birch_gold_mat, 1550.0, true)
	_add_multimesh("ForestUndergrowthShrubs", dec_mesh, shrubs, shrub_mat, 750.0, false)
	_add_multimesh("AlpineGraniteBoulders", boulder_mesh, boulders, boulder_mat, 850.0, false)


func _create_spruce_whorl_mesh() -> ArrayMesh:
	# Organic serrated Black Forest spruce bough whorl (16 radial points alternating drooping branch tips & inner notches)
	# Replaces smooth plastic geometric cones with rich coniferous branch silhouettes!
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs: int = 16
	var apex: Vector3 = Vector3(0.0, 0.50, 0.0)
	var base_c: Vector3 = Vector3(0.0, -0.36, 0.0)
	var ring: Array[Vector3] = []
	for i: int in range(segs):
		var ang: float = float(i) * (TAU / float(segs))
		var is_tip: bool = (i % 2 == 0)
		var rad: float = 1.06 if is_tip else 0.72
		var y_off: float = -0.52 if is_tip else -0.34
		ring.append(Vector3(cos(ang) * rad, y_off, sin(ang) * rad))

	for i: int in range(segs):
		var p0: Vector3 = ring[i]
		var p1: Vector3 = ring[(i + 1) % segs]
		# Outer sloped bough face (CW viewed from outside: apex -> p0 -> p1? Check: p0=(1, -0.5, 0), p1=(cos, -0.34, sin) with +Z)
		# v1-v0 = p0 - apex = (1, -1, 0), v2-v0 = p1 - apex = (c, -0.84, s).
		# CW normal = (v2-v0) x (v1-v0): for p0=(1,-1,0), p1=(0,-1,1): (0,-1,1)x(1,-1,0) = (1, 1, 1) -> OUTWARD & UP!
		var n_out: Vector3 = (p1 - apex).cross(p0 - apex).normalized()
		st.set_normal(n_out); st.set_uv(Vector2(0.5, 0.0)); st.add_vertex(apex)
		st.set_normal(n_out); st.set_uv(Vector2(0.0, 1.0)); st.add_vertex(p0)
		st.set_normal(n_out); st.set_uv(Vector2(1.0, 1.0)); st.add_vertex(p1)
		# Underside bough skirt (CW from below: base_c -> p1 -> p0)
		var n_bot: Vector3 = (p0 - base_c).cross(p1 - base_c).normalized()
		st.set_normal(n_bot); st.set_uv(Vector2(0.5, 0.5)); st.add_vertex(base_c)
		st.set_normal(n_bot); st.set_uv(Vector2(1.0, 1.0)); st.add_vertex(p1)
		st.set_normal(n_bot); st.set_uv(Vector2(0.0, 1.0)); st.add_vertex(p0)

	st.generate_tangents()
	return st.commit()


func _build_alpine_landmarks() -> void:
	var ubox: BoxMesh = BoxMesh.new()
	ubox.size = Vector3.ONE
	var turret_cyl: CylinderMesh = CylinderMesh.new()
	turret_cyl.height = 1.0
	turret_cyl.top_radius = 1.0
	turret_cyl.bottom_radius = 1.08
	turret_cyl.radial_segments = 12
	var cone_mesh: CylinderMesh = CylinderMesh.new()
	cone_mesh.height = 1.0
	cone_mesh.top_radius = 0.05
	cone_mesh.bottom_radius = 1.15
	cone_mesh.radial_segments = 12

	_castle_mat = _stone_concrete_mat(Color(0.46, 0.43, 0.38, 1.0))
	_castle_mat.emission_enabled = true
	_castle_mat.emission = Color(0.95, 0.72, 0.36, 1.0)
	_castle_mat.emission_energy_multiplier = 0.30
	var slate_mat: StandardMaterial3D = _std_mat(Color(0.13, 0.15, 0.19, 1.0), Color.BLACK, 0.0, 0.05, 0.72)

	# 1. Burg Hohenfels (Hilltop Medieval Castle) grounded atop the NW crag (-750, -270)
	var cx: float = -750.0
	var cz: float = -270.0
	var cy: float = get_terrain_height(cx, cz) - 4.0
	var castle_walls: Array[Transform3D] = [
		Transform3D(Basis.IDENTITY, Vector3(cx, cy + 12.0, cz)).scaled_local(Vector3(54.0, 24.0, 42.0)),
		Transform3D(Basis.IDENTITY, Vector3(cx - 4.0, cy + 28.0, cz)).scaled_local(Vector3(18.0, 42.0, 18.0)), # Central keep
	]
	var castle_turrets: Array[Transform3D] = []
	var castle_spires: Array[Transform3D] = []
	for ox: float in [-24.0, 24.0]:
		for oz: float in [-18.0, 18.0]:
			var th: float = 34.0 if ox < 0.0 else 30.0
			castle_turrets.append(Transform3D(Basis.IDENTITY, Vector3(cx + ox, cy + th * 0.5, cz + oz)).scaled_local(Vector3(5.2, th, 5.2)))
			castle_spires.append(Transform3D(Basis.IDENTITY, Vector3(cx + ox, cy + th + 5.5, cz + oz)).scaled_local(Vector3(5.8, 11.5, 5.8)))
	castle_spires.append(Transform3D(Basis.IDENTITY, Vector3(cx - 4.0, cy + 49.0 + 7.0, cz)).scaled_local(Vector3(11.0, 14.0, 11.0)))

	_add_multimesh("BurgHohenfelsKeep", ubox, castle_walls, _castle_mat, 0.0)
	_add_multimesh("BurgHohenfelsTurrets", turret_cyl, castle_turrets, _castle_mat, 0.0)
	_add_multimesh("BurgHohenfelsSpires", cone_mesh, castle_spires, slate_mat, 0.0)

	# 2. Schwarzwald Stone Arch Railway Viaduct spanning northern highland gorge (Z = +790, 160m north of A81!)
	var via_basis: Basis = Basis(Vector3.UP, deg_to_rad(-8.0))
	var via_center: Vector3 = Vector3(-180.0, 28.0, 790.0)
	var via_tforms: Array[Transform3D] = [
		Transform3D(via_basis, via_center).scaled_local(Vector3(340.0, 3.0, 9.5)),
	]
	for k: int in range(-4, 5):
		var pw: Vector3 = via_center + via_basis * Vector3(float(k) * 38.0, 0.0, 0.0)
		var gy: float = get_terrain_height(pw.x, pw.z) - 3.0
		var ph: float = maxf(4.0, (via_center.y - 1.2) - gy)
		via_tforms.append(Transform3D(via_basis, Vector3(pw.x, gy + ph * 0.5, pw.z)).scaled_local(Vector3(3.8, ph, 4.4)))
	_add_multimesh("SchwarzwaldStoneViaduct", ubox, via_tforms, _stone_concrete_mat(Color(0.38, 0.36, 0.32, 1.0)), 1800.0)

	# 3. Modern German Alpine Wind Turbines (Windrader) along high western mountain ridge
	var wind_mat: StandardMaterial3D = _std_mat(Color(0.88, 0.90, 0.92, 1.0), Color.BLACK, 0.0, 0.15, 0.42)
	_beacon_mat = _std_mat(Color(1.0, 0.10, 0.06, 1.0), Color(1.0, 0.10, 0.06, 1.0), 6.5, 0.0, 0.3)
	var tower_cyl: CylinderMesh = CylinderMesh.new()
	tower_cyl.height = 1.0
	tower_cyl.top_radius = 1.0
	tower_cyl.bottom_radius = 2.2
	tower_cyl.radial_segments = 10

	var wt_towers: Array[Transform3D] = []
	var wt_blades: Array[Transform3D] = []
	var wt_beacons: Array[Transform3D] = []
	for wp: Vector2 in [Vector2(-960.0, -580.0), Vector2(-990.0, -110.0), Vector2(-940.0, 360.0), Vector2(960.0, 120.0)]:
		var gy: float = get_terrain_height(wp.x, wp.y) - 3.0
		var th: float = 68.0
		wt_towers.append(Transform3D(Basis.IDENTITY, Vector3(wp.x, gy + th * 0.5, wp.y)).scaled_local(Vector3(1.2, th, 1.2)))
		var hub: Vector3 = Vector3(wp.x, gy + th, wp.y)
		wt_blades.append(Transform3D(Basis.IDENTITY, hub).scaled_local(Vector3(5.5, 3.2, 3.2))) # Nacelle
		wt_beacons.append(Transform3D(Basis.IDENTITY, hub + Vector3(0.0, 2.2, 0.0)).scaled_local(Vector3(1.2, 1.2, 1.2)))
		for b_idx: int in range(3):
			var ang: float = float(b_idx) * (TAU / 3.0) + 0.35
			var b_basis: Basis = Basis(Vector3.RIGHT, ang)
			var b_pos: Vector3 = hub + Vector3(2.8, 0.0, 0.0) + b_basis * Vector3(0.0, 14.0, 0.0)
			wt_blades.append(Transform3D(b_basis, b_pos).scaled_local(Vector3(0.45, 28.0, 1.45)))

	_add_multimesh("AlpineWindTowers", tower_cyl, wt_towers, wind_mat, 0.0)
	_add_multimesh("AlpineWindBlades", ubox, wt_blades, wind_mat, 0.0)
	_add_multimesh("AlpineWindBeacons", ubox, wt_beacons, _beacon_mat, 0.0)


func _build_autobahn_furniture(loop_len: float) -> void:
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.height = 1.0; cyl.top_radius = 0.12; cyl.bottom_radius = 0.18
	var unit_box: BoxMesh = BoxMesh.new()
	unit_box.size = Vector3.ONE
	var pole_mat: StandardMaterial3D = _std_mat(Color(0.22, 0.24, 0.27, 1.0), Color.BLACK, 0.0, 0.72, 0.42)
	_flood_lamp_mat = _std_mat(Color(1.0, 0.84, 0.50, 1.0), Color(1.0, 0.86, 0.54, 1.0), 5.5, 0.0, 0.7)
	# Authentic German Orange Autobahn NOTRUF (Emergency SOS) call pillars mounted neatly outside barrier
	var sos_mat: StandardMaterial3D = _std_mat(Color(0.92, 0.36, 0.04, 1.0), Color(0.95, 0.42, 0.06, 1.0), 0.75, 0.15, 0.38)

	var p_tforms: Array[Transform3D] = []
	var a_tforms: Array[Transform3D] = []
	var l_tforms: Array[Transform3D] = []
	for cd: float in [loop_len * 0.20, loop_len * 0.26, loop_len * 0.70, loop_len * 0.76]:
		var f: Dictionary = _track.sample_track_frame(cd)
		if f.is_empty() or bool(f["in_tunnel"]):
			continue
		var pos: Vector3 = f["pos"] as Vector3
		var up: Vector3 = f["up"] as Vector3
		var rgt: Vector3 = f["right"] as Vector3
		var fwd: Vector3 = f["forward"] as Vector3
		var basis: Basis = Basis(rgt, up, -fwd).orthonormalized()
		for s: float in [-1.0, 1.0]:
			if _track.has_method("_is_ramp_opening") and bool(_track.call("_is_ramp_opening", cd, s)):
				continue
			var base_p: Vector3 = pos + rgt * (8.45 * s) + up * BARRIER_TOP_Y
			p_tforms.append(Transform3D(basis, base_p + up * 6.5).scaled_local(Vector3(1.0, 13.0, 1.0)))
			a_tforms.append(Transform3D(basis, base_p - rgt * (0.65 * s) + up * 12.9).scaled_local(Vector3(1.5, 0.14, 0.14)))
			l_tforms.append(Transform3D(basis, base_p - rgt * (1.25 * s) + up * 12.85).scaled_local(Vector3(1.6, 0.22, 0.45)))
	_add_multimesh("AutobahnFloodlightPoles", cyl, p_tforms, pole_mat)
	_add_multimesh("AutobahnFloodlightArms", unit_box, a_tforms, pole_mat)
	_add_multimesh("AutobahnFloodlightHeads", unit_box, l_tforms, _flood_lamp_mat)

	var sos_tforms: Array[Transform3D] = []
	var d: float = 120.0
	while d < loop_len - 80.0:
		var f: Dictionary = _track.sample_track_frame(d)
		if f.is_empty():
			break
		if not bool(f["in_tunnel"]):
			var pos: Vector3 = f["pos"] as Vector3
			var up: Vector3 = f["up"] as Vector3
			var rgt: Vector3 = f["right"] as Vector3
			var fwd: Vector3 = f["forward"] as Vector3
			var basis: Basis = Basis(rgt, up, -fwd).orthonormalized()
			# Mount neatly on the outer West (+right) shoulder outside the concrete barrier
			var sos_pos: Vector3 = pos + rgt * 8.42 + up * (BARRIER_TOP_Y + 0.55)
			sos_tforms.append(Transform3D(basis, sos_pos).scaled_local(Vector3(0.32, 1.15, 0.36)))
		d += 220.0
	_add_multimesh("AutobahnNotrufPosts", unit_box, sos_tforms, sos_mat, 420.0)


func get_forest_tree_count() -> int:
	return _forest_tree_count


func get_tree_positions() -> Array[Vector2]:
	return _tree_positions


func set_time_of_day_preset(preset: int) -> void:
	var is_day: bool = (preset == 1)
	var day_fac: float = 1.0 if is_day else (0.55 if preset == 2 else (0.42 if preset == 3 else 0.0))
	# Linear-calibrated atmospheric haze colors (keeps distant hills lush green/blue, never washed-out white!)
	var fog_col: Color = Color(0.012, 0.018, 0.030) if preset == 0 else (Color(0.24, 0.12, 0.08) if preset == 2 else (Color(0.10, 0.14, 0.22) if preset == 3 else Color(0.18, 0.28, 0.40)))
	if _terrain_mat != null:
		_terrain_mat.set_shader_parameter("daytime_factor", day_fac)
		_terrain_mat.set_shader_parameter("fog_albedo", Vector3(fog_col.r, fog_col.g, fog_col.b))
	if _building_mat != null:
		_building_mat.set_shader_parameter("window_emission_scale", 0.0 if is_day else (0.58 if preset >= 2 else 1.0))
		_building_mat.set_shader_parameter("daytime_factor", day_fac)
		_building_mat.set_shader_parameter("fog_albedo", Vector3(fog_col.r, fog_col.g, fog_col.b))
	if _water_mat != null:
		_water_mat.set_shader_parameter("daytime_factor", day_fac)
	if _flood_lamp_mat != null:
		_flood_lamp_mat.emission_energy_multiplier = 0.0 if is_day else (4.0 if preset >= 2 else 5.5)
	if _castle_mat != null:
		_castle_mat.emission_energy_multiplier = 0.0 if is_day else (0.20 if preset >= 2 else 0.35)
	if _beacon_mat != null:
		_beacon_mat.emission_energy_multiplier = 0.8 if is_day else 6.5
