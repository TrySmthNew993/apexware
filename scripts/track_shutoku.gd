@tool
extends Node3D
class_name TrackShutoku

## Shuto Expressway (Shutoku) procedural placeholder builder & trimesh collider generator.
## Generates a 2.93 km closed-loop Tokyo elevated expressway with two sodium-lit tunnels,
## banked sweepers, Jersey barriers, and ConcavePolygonShape3D colliders.
## Any external .glb dropped under ExternalTrackGLBSlot automatically receives trimesh collision.

const ROAD_WIDTH: float = 16.0
const STRAIGHT_HALF_LEN: float = 450.0
const CURVE_RADIUS: float = 180.0
const MAX_BANK_DEG: float = 5.5
const BARRIER_WIDTH: float = 0.45
const BARRIER_HEIGHT: float = 1.15
const TUNNEL_CLEAR_HEIGHT: float = 6.2
const TUNNEL_WALL_THICKNESS: float = 0.75
const PbrTextureFactoryScript = preload("res://scripts/pbr_texture_factory.gd")

const COLOR_SODIUM_2400K: Color = Color(1.0, 0.784, 0.420, 1.0) # #ffc86b muted sodium-yellow
const COLOR_LED_5500K: Color = Color(1.0, 0.875, 0.620, 1.0)    # #ffdf9e warm yellowish-cream highway lamp

const LANE_COUNT: int = 2
const LANE_LEFT_SLOW: int = 0
const LANE_RIGHT_FAST: int = 1
const LANE_LATERAL_OFFSETS: Array[float] = [-2.6, 2.6] # along frame["right"] (- = left, + = right)

@export var build_procedural_shutoku: bool = true
@export var generate_colliders_for_external_glb: bool = true
@export var show_editor_preview: bool = true
@export var build_legacy_skyline: bool = false

var _runtime_container: Node3D = null
var _open_street_spots: Array[SpotLight3D] = []
var _led_bulb_mat: StandardMaterial3D = null
var _city_mat: ShaderMaterial = null
var _beacon_mat: StandardMaterial3D = null
var _loop_frames: Array[Dictionary] = []
var _total_loop_length: float = 0.0


func _ready() -> void:
	if Engine.is_editor_hint():
		if show_editor_preview:
			_rebuild_track()
		return
	_rebuild_track()


func _rebuild_track() -> void:
	if _runtime_container != null and is_instance_valid(_runtime_container):
		_runtime_container.queue_free()
		_runtime_container = null

	var existing: Node = get_node_or_null("_GeneratedShutoku")
	if existing != null:
		existing.queue_free()

	var external_slot: Node3D = get_node_or_null("ExternalTrackGLBSlot") as Node3D
	var has_external_geometry: bool = external_slot != null and _has_mesh_descendants(external_slot)

	if has_external_geometry and generate_colliders_for_external_glb:
		generate_trimesh_colliders_for_node(external_slot)

	_loop_frames = _build_loop_frames()
	_total_loop_length = float(_loop_frames[_loop_frames.size() - 1]["dist"]) if not _loop_frames.is_empty() else 0.0

	if not build_procedural_shutoku or has_external_geometry:
		return

	_open_street_spots.clear()
	_led_bulb_mat = null
	_city_mat = null
	_beacon_mat = null

	_runtime_container = Node3D.new()
	_runtime_container.name = "_GeneratedShutoku"
	# Intentionally leave owner null so @tool editor previews never dirty track_shutoku.tscn.
	add_child(_runtime_container)

	_build_road_mesh_and_collider(_loop_frames)
	_build_viaduct_deck_and_fascia(_loop_frames)
	_build_expansion_joints(_loop_frames)
	_build_guardrail_meshes_and_collider(_loop_frames)
	_build_japan_highway_details(_loop_frames)
	_build_corner_chevrons(_loop_frames)
	_build_tunnel_and_overpass_structures(_loop_frames)
	_build_highway_lighting(_loop_frames)
	if build_legacy_skyline:
		_build_tokyo_skyline(_loop_frames)


func _has_mesh_descendants(root: Node) -> bool:
	for child: Node in root.get_children():
		if child is MeshInstance3D:
			return true
		if _has_mesh_descendants(child):
			return true
	return false


func generate_trimesh_colliders_for_node(target_root: Node3D) -> void:
	var stack: Array[Node] = [target_root]
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		for child: Node in current.get_children():
			stack.append(child)
		if current is MeshInstance3D:
			var mesh_inst: MeshInstance3D = current as MeshInstance3D
			if mesh_inst.mesh == null:
				continue
			if mesh_inst.get_node_or_null("AutoTrimeshBody") != null:
				continue
			var lower_name: String = mesh_inst.name.to_lower()
			var is_barrier: bool = (
				lower_name.contains("guard")
				or lower_name.contains("barrier")
				or lower_name.contains("wall")
				or lower_name.contains("rail")
			)
			var friction_val: float = 0.22 if is_barrier else 1.0
			var bounce_val: float = 0.08 if is_barrier else 0.0
			_attach_trimesh_collider(mesh_inst, mesh_inst.mesh, "AutoTrimeshBody", friction_val, bounce_val)


func _attach_trimesh_collider(
	parent_node: Node3D,
	mesh_res: Mesh,
	body_name: String,
	friction_val: float,
	bounce_val: float
) -> void:
	if Engine.is_editor_hint():
		return
	var trimesh: ConcavePolygonShape3D = mesh_res.create_trimesh_shape()
	if trimesh == null:
		return
	trimesh.backface_collision = true

	var body: StaticBody3D = StaticBody3D.new()
	body.name = body_name
	var phys_mat: PhysicsMaterial = PhysicsMaterial.new()
	phys_mat.friction = friction_val
	phys_mat.bounce = bounce_val
	body.physics_material_override = phys_mat

	var col_shape: CollisionShape3D = CollisionShape3D.new()
	col_shape.name = "TrimeshShape"
	col_shape.shape = trimesh
	body.add_child(col_shape)
	parent_node.add_child(body)


func _build_loop_frames() -> Array[Dictionary]:
	var frames: Array[Dictionary] = []
	var total_dist: float = 0.0
	var max_bank_rad: float = deg_to_rad(MAX_BANK_DEG)

	# 1. Front Elevated Straight: X = 0.0, Z = -450 -> +450 (900m, forward +Z).
	var straight_steps: int = 90
	var straight_len: float = STRAIGHT_HALF_LEN * 2.0
	for i: int in range(straight_steps):
		var t: float = float(i) / float(straight_steps)
		var z_pos: float = lerpf(-STRAIGHT_HALF_LEN, STRAIGHT_HALF_LEN, t)
		var pos: Vector3 = Vector3(0.0, 0.0, z_pos)
		var fwd: Vector3 = Vector3(0.0, 0.0, 1.0)
		var in_tun: bool = z_pos >= 120.0 and z_pos <= 280.0
		frames.append(_make_frame(pos, fwd, 0.0, total_dist, in_tun, "front_straight"))
		total_dist += straight_len / float(straight_steps)

	# 2. North Banked Overpass Sweeper: 180 deg clockwise around (-180, 0, 450).
	var curve_steps: int = 48
	var curve_arc_step: float = (PI * CURVE_RADIUS) / float(curve_steps)
	for i: int in range(curve_steps):
		var t: float = float(i) / float(curve_steps)
		var theta: float = t * PI
		var pos: Vector3 = Vector3(
			-CURVE_RADIUS + CURVE_RADIUS * cos(theta),
			0.0,
			STRAIGHT_HALF_LEN + CURVE_RADIUS * sin(theta)
		)
		var fwd: Vector3 = Vector3(-sin(theta), 0.0, cos(theta)).normalized()
		var bank: float = sin(t * PI) * max_bank_rad
		frames.append(_make_frame(pos, fwd, bank, total_dist, false, "north_sweeper"))
		total_dist += curve_arc_step

	# 3. Back Wangan Deep Tunnel Straight: X = -360.0, Z = +450 -> -450 (900m, forward -Z).
	for i: int in range(straight_steps):
		var t: float = float(i) / float(straight_steps)
		var z_pos: float = lerpf(STRAIGHT_HALF_LEN, -STRAIGHT_HALF_LEN, t)
		var pos: Vector3 = Vector3(-CURVE_RADIUS * 2.0, 0.0, z_pos)
		var fwd: Vector3 = Vector3(0.0, 0.0, -1.0)
		var in_tun: bool = z_pos >= -425.0 and z_pos <= 425.0
		frames.append(_make_frame(pos, fwd, 0.0, total_dist, in_tun, "back_tunnel"))
		total_dist += straight_len / float(straight_steps)

	# 4. South Banked Overpass Sweeper: 180 deg clockwise around (-180, 0, -450).
	for i: int in range(curve_steps + 1):
		var t: float = float(i) / float(curve_steps)
		var theta: float = PI + t * PI
		var pos: Vector3 = Vector3(
			-CURVE_RADIUS + CURVE_RADIUS * cos(theta),
			0.0,
			-STRAIGHT_HALF_LEN + CURVE_RADIUS * sin(theta)
		)
		var fwd: Vector3 = Vector3(-sin(theta), 0.0, cos(theta)).normalized()
		var bank: float = sin(t * PI) * max_bank_rad
		frames.append(_make_frame(pos, fwd, bank, total_dist, false, "south_sweeper"))
		if i < curve_steps:
			total_dist += curve_arc_step

	return frames


func _make_frame(
	pos: Vector3,
	fwd: Vector3,
	bank_rad: float,
	dist: float,
	in_tunnel: bool,
	segment_tag: String
) -> Dictionary:
	# Right-hand vector points toward the inside of the clockwise loop.
	var flat_right: Vector3 = fwd.cross(Vector3.UP).normalized()
	var road_up: Vector3 = (Vector3.UP * cos(bank_rad) + flat_right * sin(bank_rad)).normalized()
	var banked_right: Vector3 = fwd.cross(road_up).normalized()
	return {
		"pos": pos,
		"forward": fwd,
		"right": banked_right,
		"up": road_up,
		"dist": dist,
		"in_tunnel": in_tunnel,
		"segment": segment_tag
	}


func _emit_cw_quad(
	st: SurfaceTool,
	p_tl: Vector3,
	p_tr: Vector3,
	p_br: Vector3,
	p_bl: Vector3,
	nrm: Vector3,
	uv_tl: Vector2,
	uv_tr: Vector2,
	uv_br: Vector2,
	uv_bl: Vector2
) -> void:
	# Godot PRIMITIVE_TRIANGLES uses clockwise front-face winding.
	st.set_normal(nrm)
	st.set_uv(uv_tl)
	st.add_vertex(p_tl)
	st.set_normal(nrm)
	st.set_uv(uv_tr)
	st.add_vertex(p_tr)
	st.set_normal(nrm)
	st.set_uv(uv_br)
	st.add_vertex(p_br)

	st.set_normal(nrm)
	st.set_uv(uv_tl)
	st.add_vertex(p_tl)
	st.set_normal(nrm)
	st.set_uv(uv_br)
	st.add_vertex(p_br)
	st.set_normal(nrm)
	st.set_uv(uv_bl)
	st.add_vertex(p_bl)


func _build_road_mesh_and_collider(frames: Array[Dictionary]) -> void:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var half_w: float = ROAD_WIDTH * 0.5
	for i: int in range(frames.size() - 1):
		var f0: Dictionary = frames[i]
		var f1: Dictionary = frames[i + 1]

		var pos0: Vector3 = f0["pos"]
		var r0: Vector3 = f0["right"]
		var u0: Vector3 = f0["up"]
		var d0: float = f0["dist"]

		var pos1: Vector3 = f1["pos"]
		var r1: Vector3 = f1["right"]
		var u1: Vector3 = f1["up"]
		var d1: float = f1["dist"]

		var nrm: Vector3 = ((u0 + u1) * 0.5).normalized()

		# Looking from +Y down onto road: p00 (left, s0) -> p01 (left, s1) -> p11 (right, s1) -> p10 (right, s0) is CW.
		var p_left0: Vector3 = pos0 - r0 * half_w
		var p_right0: Vector3 = pos0 + r0 * half_w
		var p_left1: Vector3 = pos1 - r1 * half_w
		var p_right1: Vector3 = pos1 + r1 * half_w

		_emit_cw_quad(
			st,
			p_left0, p_left1, p_right1, p_right0,
			nrm,
			Vector2(0.0, d0), Vector2(0.0, d1), Vector2(1.0, d1), Vector2(1.0, d0)
		)

	st.generate_tangents()
	var road_mesh: ArrayMesh = st.commit()

	var asphalt_shader: Shader = load("res://shaders/asphalt_pbr.gdshader") as Shader
	var road_mat: ShaderMaterial = ShaderMaterial.new()
	road_mat.shader = asphalt_shader
	road_mat.set_shader_parameter("road_width_meters", ROAD_WIDTH)
	road_mat.set_shader_parameter("lane_count", 2.0)
	road_mat.set_shader_parameter("show_lane_markings", true)
	road_mat.set_shader_parameter("uk_road_style", true)
	road_mat.set_shader_parameter("shoulder_paint_color", Color(0.93, 0.93, 0.91, 1.0))
	road_mat.set_shader_parameter("use_detail_textures", true)
	road_mat.set_shader_parameter("aggregate_normal_tex", PbrTextureFactoryScript.get_asphalt_normal_map())
	road_mat.set_shader_parameter("aggregate_detail_tex", PbrTextureFactoryScript.get_asphalt_albedo_detail())

	var road_inst: MeshInstance3D = MeshInstance3D.new()
	road_inst.name = "ShutokuRoadSurface"
	road_inst.mesh = road_mesh
	road_inst.material_override = road_mat
	road_inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_runtime_container.add_child(road_inst)

	_attach_trimesh_collider(road_inst, road_mesh, "RoadTrimeshCollider", 1.0, 0.0)


func _build_guardrail_meshes_and_collider(frames: Array[Dictionary]) -> void:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var half_w: float = ROAD_WIDTH * 0.5
	var sides: Array[float] = [-1.0, 1.0]

	for side_sign: float in sides:
		for i: int in range(frames.size() - 1):
			var f0: Dictionary = frames[i]
			var f1: Dictionary = frames[i + 1]

			var d0: float = f0["dist"]
			var d1: float = f1["dist"]
			if _is_ramp_opening((d0 + d1) * 0.5, side_sign):
				continue

			var pos0: Vector3 = f0["pos"]
			var r0: Vector3 = f0["right"]
			var u0: Vector3 = f0["up"]

			var pos1: Vector3 = f1["pos"]
			var r1: Vector3 = f1["right"]
			var u1: Vector3 = f1["up"]

			var inner_off: float = side_sign * half_w
			var outer_off: float = side_sign * (half_w + BARRIER_WIDTH)

			var b_in0: Vector3 = pos0 + r0 * inner_off
			var b_out0: Vector3 = pos0 + r0 * outer_off
			var t_in0: Vector3 = b_in0 + u0 * BARRIER_HEIGHT
			var t_out0: Vector3 = b_out0 + u0 * BARRIER_HEIGHT

			var b_in1: Vector3 = pos1 + r1 * inner_off
			var b_out1: Vector3 = pos1 + r1 * outer_off
			var t_in1: Vector3 = b_in1 + u1 * BARRIER_HEIGHT
			var t_out1: Vector3 = b_out1 + u1 * BARRIER_HEIGHT

			var top_nrm: Vector3 = ((u0 + u1) * 0.5).normalized()
			var inward_nrm: Vector3 = (-side_sign * ((r0 + r1) * 0.5)).normalized()
			var outward_nrm: Vector3 = -inward_nrm
			var fwd_nrm: Vector3 = ((f0["forward"] as Vector3) + (f1["forward"] as Vector3)).normalized()

			var prev_open: bool = (i > 0) and _is_ramp_opening((float(frames[i - 1]["dist"]) + d0) * 0.5, side_sign)
			var next_open: bool = (i + 2 < frames.size()) and _is_ramp_opening((d1 + float(frames[i + 2]["dist"])) * 0.5, side_sign)

			if side_sign < 0.0:
				# Left barrier (-right): inner face faces +right; top faces +up.
				_emit_cw_quad(st, t_out0, t_out1, t_in1, t_in0, top_nrm, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))
				_emit_cw_quad(st, t_in0, t_in1, b_in1, b_in0, inward_nrm, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))
				_emit_cw_quad(st, t_out1, t_out0, b_out0, b_out1, outward_nrm, Vector2(0, d1), Vector2(0, d0), Vector2(1, d0), Vector2(1, d1))
				if prev_open:
					_emit_cw_quad(st, t_in0, t_out0, b_out0, b_in0, -fwd_nrm, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				if next_open:
					_emit_cw_quad(st, t_out1, t_in1, b_in1, b_out1, fwd_nrm, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
			else:
				# Right barrier (+right): inner face faces -right; top faces +up.
				_emit_cw_quad(st, t_in0, t_in1, t_out1, t_out0, top_nrm, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))
				_emit_cw_quad(st, t_in1, t_in0, b_in0, b_in1, inward_nrm, Vector2(0, d1), Vector2(0, d0), Vector2(1, d0), Vector2(1, d1))
				_emit_cw_quad(st, t_out0, t_out1, b_out1, b_out0, outward_nrm, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))

	st.generate_tangents()
	var barrier_mesh: ArrayMesh = st.commit()

	var concrete_mat: ShaderMaterial = _create_gritty_concrete_material(Color(0.42, 0.40, 0.36, 1.0), 0.52)

	var barrier_inst: MeshInstance3D = MeshInstance3D.new()
	barrier_inst.name = "ShutokuGuardrails"
	barrier_inst.mesh = barrier_mesh
	barrier_inst.material_override = concrete_mat
	barrier_inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_runtime_container.add_child(barrier_inst)

	# Low friction on guardrails lets cars scrape/spark off barriers instead of catching.
	_attach_trimesh_collider(barrier_inst, barrier_mesh, "GuardrailTrimeshCollider", 0.22, 0.08)


func _build_tunnel_and_overpass_structures(frames: Array[Dictionary]) -> void:
	var st_tunnel: SurfaceTool = SurfaceTool.new()
	st_tunnel.begin(Mesh.PRIMITIVE_TRIANGLES)

	var half_w: float = ROAD_WIDTH * 0.5
	var wall_inner_x: float = half_w + BARRIER_WIDTH
	var wall_outer_x: float = wall_inner_x + TUNNEL_WALL_THICKNESS
	var has_tunnel_tris: bool = false

	for i: int in range(frames.size() - 1):
		var f0: Dictionary = frames[i]
		var f1: Dictionary = frames[i + 1]
		var pos0: Vector3 = f0["pos"]
		var r0: Vector3 = f0["right"]
		var u0: Vector3 = f0["up"]
		var d0: float = f0["dist"]

		var pos1: Vector3 = f1["pos"]
		var r1: Vector3 = f1["right"]
		var u1: Vector3 = f1["up"]
		var d1: float = f1["dist"]

		if bool(f0["in_tunnel"]) and bool(f1["in_tunnel"]):
			has_tunnel_tris = true
			var l_bot0: Vector3 = pos0 - r0 * wall_inner_x
			var l_top0: Vector3 = l_bot0 + u0 * TUNNEL_CLEAR_HEIGHT
			var l_bot1: Vector3 = pos1 - r1 * wall_inner_x
			var l_top1: Vector3 = l_bot1 + u1 * TUNNEL_CLEAR_HEIGHT

			var r_bot0: Vector3 = pos0 + r0 * wall_inner_x
			var r_top0: Vector3 = r_bot0 + u0 * TUNNEL_CLEAR_HEIGHT
			var r_bot1: Vector3 = pos1 + r1 * wall_inner_x
			var r_top1: Vector3 = r_bot1 + u1 * TUNNEL_CLEAR_HEIGHT

			var l_out_bot0: Vector3 = pos0 - r0 * wall_outer_x - u0 * 1.35
			var l_out_bot1: Vector3 = pos1 - r1 * wall_outer_x - u1 * 1.35
			var r_out_bot0: Vector3 = pos0 + r0 * wall_outer_x - u0 * 1.35
			var r_out_bot1: Vector3 = pos1 + r1 * wall_outer_x - u1 * 1.35

			var l_out_top0: Vector3 = pos0 - r0 * wall_outer_x + u0 * (TUNNEL_CLEAR_HEIGHT + 0.7)
			var l_out_top1: Vector3 = pos1 - r1 * wall_outer_x + u1 * (TUNNEL_CLEAR_HEIGHT + 0.7)
			var r_out_top0: Vector3 = pos0 + r0 * wall_outer_x + u0 * (TUNNEL_CLEAR_HEIGHT + 0.7)
			var r_out_top1: Vector3 = pos1 + r1 * wall_outer_x + u1 * (TUNNEL_CLEAR_HEIGHT + 0.7)

			var right_avg: Vector3 = ((r0 + r1) * 0.5).normalized()
			var up_avg: Vector3 = ((u0 + u1) * 0.5).normalized()
			var fwd_avg: Vector3 = ((f0["forward"] as Vector3) + (f1["forward"] as Vector3)).normalized()

			# Inner tunnel walls and ceiling soffit.
			_emit_cw_quad(st_tunnel, l_top0, l_top1, l_bot1, l_bot0, right_avg, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))
			_emit_cw_quad(st_tunnel, r_top1, r_top0, r_bot0, r_bot1, -right_avg, Vector2(0, d1), Vector2(0, d0), Vector2(1, d0), Vector2(1, d1))
			_emit_cw_quad(st_tunnel, r_top0, r_top1, l_top1, l_top0, -up_avg, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))
			# Closed exterior tunnel roof & side walls so tunnels are 100% solid 3D volumes from outside.
			_emit_cw_quad(st_tunnel, l_out_top0, l_out_top1, r_out_top1, r_out_top0, up_avg, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))
			_emit_cw_quad(st_tunnel, l_out_top1, l_out_top0, l_out_bot0, l_out_bot1, -right_avg, Vector2(0, d1), Vector2(0, d0), Vector2(1, d0), Vector2(1, d1))
			_emit_cw_quad(st_tunnel, r_out_top0, r_out_top1, r_out_bot1, r_out_bot0, right_avg, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))

			# Solid stone portal end-caps at tunnel entrance & exit.
			var prev_in: bool = (i > 0) and bool(frames[i - 1]["in_tunnel"])
			var next_in: bool = (i + 2 < frames.size()) and bool(frames[i + 2]["in_tunnel"])
			if not prev_in:
				_emit_cw_quad(st_tunnel, r_out_top0, l_out_top0, l_top0, r_top0, -fwd_avg, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_cw_quad(st_tunnel, l_top0, l_out_top0, l_out_bot0, l_bot0, -fwd_avg, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_cw_quad(st_tunnel, r_out_top0, r_top0, r_bot0, r_out_bot0, -fwd_avg, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
			if not next_in:
				_emit_cw_quad(st_tunnel, l_out_top1, r_out_top1, r_top1, l_top1, fwd_avg, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_cw_quad(st_tunnel, l_out_top1, l_top1, l_bot1, l_out_bot1, fwd_avg, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_cw_quad(st_tunnel, r_top1, r_out_top1, r_out_bot1, r_bot1, fwd_avg, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))

	if has_tunnel_tris:
		st_tunnel.generate_tangents()
		var tunnel_mesh: ArrayMesh = st_tunnel.commit()
		var tunnel_mat: ShaderMaterial = _create_tunnel_concrete_tile_material()

		var tunnel_inst: MeshInstance3D = MeshInstance3D.new()
		tunnel_inst.name = "ShutokuTunnelShells"
		tunnel_inst.mesh = tunnel_mesh
		tunnel_inst.material_override = tunnel_mat
		tunnel_inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_runtime_container.add_child(tunnel_inst)
		_attach_trimesh_collider(tunnel_inst, tunnel_mesh, "TunnelTrimeshCollider", 0.22, 0.08)

	_build_overhead_gantries(frames)


func _build_overhead_gantries(frames: Array[Dictionary]) -> void:
	var gantry_mat: StandardMaterial3D = StandardMaterial3D.new()
	gantry_mat.albedo_color = Color(0.20, 0.22, 0.25, 1.0)
	gantry_mat.metallic = 0.72
	gantry_mat.roughness = 0.42

	var sign_back_mat: StandardMaterial3D = StandardMaterial3D.new()
	sign_back_mat.albedo_color = Color(0.11, 0.13, 0.15, 1.0)
	sign_back_mat.metallic = 0.65
	sign_back_mat.roughness = 0.55

	var lamp_arm_mat: StandardMaterial3D = StandardMaterial3D.new()
	lamp_arm_mat.albedo_color = COLOR_LED_5500K
	lamp_arm_mat.emission_enabled = true
	lamp_arm_mat.emission = COLOR_LED_5500K
	lamp_arm_mat.emission_energy_multiplier = 3.2

	var post_mesh: BoxMesh = BoxMesh.new()
	post_mesh.size = Vector3(0.38, 7.4, 0.38)
	var chord_mesh: BoxMesh = BoxMesh.new()
	chord_mesh.size = Vector3(ROAD_WIDTH + 1.5, 0.24, 0.32)
	var strut_mesh: BoxMesh = BoxMesh.new()
	strut_mesh.size = Vector3(0.12, 1.12, 0.12)
	var sign_backing_mesh: BoxMesh = BoxMesh.new()
	sign_backing_mesh.size = Vector3(6.52, 2.52, 0.10)
	var sign_face_mesh: QuadMesh = QuadMesh.new()
	sign_face_mesh.size = Vector2(6.4, 2.4)
	var sign_lamp_mesh: BoxMesh = BoxMesh.new()
	sign_lamp_mesh.size = Vector3(1.4, 0.10, 0.18)
	var lamp_bracket_mesh: BoxMesh = BoxMesh.new()
	lamp_bracket_mesh.size = Vector3(0.08, 0.08, 0.82)
	var lamp_riser_mesh: BoxMesh = BoxMesh.new()
	lamp_riser_mesh.size = Vector3(0.08, 0.80, 0.08)

	var sign_presets: Array[Dictionary] = [
		{
			"route": "A81",
			"kanji": "STUTTGART   FREIBURG",
			"romanji": "Ausfahrt Tanndorf  |  Titisee  300m",
			"footer": "AUSFAHRT RECHTS   v     NO LIMIT"
		},
		{
			"route": "A5",
			"kanji": "WALDKIRCH   SCHWARZWALD",
			"romanji": "Schwarzwaldhochstrasse  |  Dorf",
			"footer": "WESTRING   v     v     RICHT 130"
		},
		{
			"route": "A81",
			"kanji": "TITISEE   BERGTUNNEL",
			"romanji": "Autobahn Nord  |  Auffahrt",
			"footer": "TUNNEL 850m   |   LICHT AN"
		},
		{
			"route": "P+R",
			"kanji": "AUTOBAHN   RASTSTATTE",
			"romanji": "Drift Arena  |  Tankstelle & Treff",
			"footer": "AUSFAHRT   v     v     FREIE FAHRT"
		},
		{
			"route": "A81",
			"kanji": "SCHWARZWALD   AUTOBAHN",
			"romanji": "Burg Hohenfels  |  Tanndorf",
			"footer": "AUTOBAHN RING   v     NO LIMIT"
		}
	]

	var vp_root: Node = Node.new()
	vp_root.name = "SignViewports"
	_runtime_container.add_child(vp_root)

	var highway_font: Font = _create_japanese_highway_font()
	var sign_materials: Array[StandardMaterial3D] = []
	for preset_idx: int in range(sign_presets.size()):
		sign_materials.append(_create_shutoku_sign_material(vp_root, highway_font, sign_presets[preset_idx], preset_idx))

	var gantries_root: Node3D = Node3D.new()
	gantries_root.name = "ShutokuSignGantries"
	_runtime_container.add_child(gantries_root)

	# First gantry sits ~65m ahead of player spawn (Z = -360 -> dist = 90m; gantry at dist = 155m).
	# Second gantry sits at dist = 320m (Z = -130m, 40m BEFORE Ausfahrt Tanndorf opening so post never hits the ramp!).
	var total_dist: float = float(frames[frames.size() - 1]["dist"])
	var gantry_dists: Array[float] = [155.0, 320.0, 845.0, 1185.0, 1690.0, 2150.0, 2610.0]
	var preset_cursor: int = 0

	for g_dist: float in gantry_dists:
		if g_dist >= total_dist:
			continue
		var frame: Dictionary = _sample_frame_at_dist(frames, g_dist)
		if bool(frame["in_tunnel"]):
			continue

		var gantry: Node3D = Node3D.new()
		var pos: Vector3 = frame["pos"]
		var fwd: Vector3 = frame["forward"]
		var right: Vector3 = frame["right"]
		var up: Vector3 = frame["up"]
		gantry.global_transform = Transform3D(Basis(right, up, -fwd).orthonormalized(), pos)

		for side_sign: float in [-1.0, 1.0]:
			var post: MeshInstance3D = MeshInstance3D.new()
			post.mesh = post_mesh
			post.material_override = gantry_mat
			post.position = Vector3(side_sign * (ROAD_WIDTH * 0.5 + 0.45), 3.7, 0.0)
			_apply_visibility_fade(post, 420.0, 40.0)
			gantry.add_child(post)

		for chord_y: float in [6.05, 7.22]:
			var chord: MeshInstance3D = MeshInstance3D.new()
			chord.mesh = chord_mesh
			chord.material_override = gantry_mat
			chord.position = Vector3(0.0, chord_y, 0.0)
			_apply_visibility_fade(chord, 420.0, 40.0)
			gantry.add_child(chord)

		# Diagonal steel truss web struts across the gantry span.
		for k: int in range(-7, 8):
			var strut: MeshInstance3D = MeshInstance3D.new()
			strut.mesh = strut_mesh
			strut.material_override = gantry_mat
			strut.position = Vector3(float(k) * 1.08, 6.63, 0.0)
			strut.rotation.z = 0.52 if (k % 2 == 0) else -0.52
			_apply_visibility_fade(strut, 360.0, 35.0)
			gantry.add_child(strut)

		var sign_back: MeshInstance3D = MeshInstance3D.new()
		sign_back.mesh = sign_backing_mesh
		sign_back.material_override = sign_back_mat
		sign_back.position = Vector3(0.0, 6.60, 0.26)
		_apply_visibility_fade(sign_back, 420.0, 40.0)
		gantry.add_child(sign_back)

		var sign_face: MeshInstance3D = MeshInstance3D.new()
		sign_face.mesh = sign_face_mesh
		sign_face.material_override = sign_materials[preset_cursor % sign_materials.size()]
		sign_face.position = Vector3(0.0, 6.60, 0.32)
		_apply_visibility_fade(sign_face, 420.0, 40.0)
		gantry.add_child(sign_face)

		for lamp_x: float in [-1.85, 1.85]:
			var riser: MeshInstance3D = MeshInstance3D.new()
			riser.mesh = lamp_riser_mesh
			riser.material_override = gantry_mat
			riser.position = Vector3(lamp_x, 7.60, 0.0)
			_apply_visibility_fade(riser, 360.0, 35.0)
			gantry.add_child(riser)

			var bracket: MeshInstance3D = MeshInstance3D.new()
			bracket.mesh = lamp_bracket_mesh
			bracket.material_override = gantry_mat
			bracket.position = Vector3(lamp_x, 7.98, 0.36)
			_apply_visibility_fade(bracket, 360.0, 35.0)
			gantry.add_child(bracket)

			var lamp: MeshInstance3D = MeshInstance3D.new()
			lamp.mesh = sign_lamp_mesh
			lamp.material_override = lamp_arm_mat
			lamp.position = Vector3(lamp_x, 7.98, 0.72)
			_apply_visibility_fade(lamp, 360.0, 35.0)
			gantry.add_child(lamp)

		preset_cursor += 1
		gantries_root.add_child(gantry)


func _create_japanese_highway_font() -> SystemFont:
	var font: SystemFont = SystemFont.new()
	font.font_names = PackedStringArray(["DIN Alternate", "Segoe UI", "Arial", "Liberation Sans"])
	font.font_weight = 700
	return font


func _create_shutoku_sign_material(
	vp_root: Node,
	highway_font: Font,
	preset: Dictionary,
	idx: int
) -> StandardMaterial3D:
	var vp: SubViewport = SubViewport.new()
	vp.name = "ShutokuSignVP_%d" % idx
	vp.size = Vector2i(1024, 384)
	vp.disable_3d = true
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	vp_root.add_child(vp)

	var root_ctrl: Control = Control.new()
	root_ctrl.position = Vector2.ZERO
	root_ctrl.size = Vector2(1024.0, 384.0)
	vp.add_child(root_ctrl)

	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.01, 0.23, 0.52, 1.0) # Authentic German Autobahn Blue (#033b85)
	bg.position = Vector2.ZERO
	bg.size = Vector2(1024.0, 384.0)
	root_ctrl.add_child(bg)

	# Crisp white outer Autobahn sign border.
	var outer_border: ColorRect = ColorRect.new()
	outer_border.color = Color(0.96, 0.97, 0.98, 1.0)
	outer_border.position = Vector2(14.0, 14.0)
	outer_border.size = Vector2(996.0, 356.0)
	root_ctrl.add_child(outer_border)

	var inner_green: ColorRect = ColorRect.new()
	inner_green.color = Color(0.015, 0.25, 0.56, 1.0)
	inner_green.position = Vector2(24.0, 24.0)
	inner_green.size = Vector2(976.0, 336.0)
	root_ctrl.add_child(inner_green)

	# Authentic German Autobahn route shield (white frame + royal blue fill or yellow for P+R).
	var badge_frame: ColorRect = ColorRect.new()
	badge_frame.color = Color(0.97, 0.98, 0.99, 1.0)
	badge_frame.position = Vector2(44.0, 46.0)
	badge_frame.size = Vector2(150.0, 128.0)
	root_ctrl.add_child(badge_frame)

	var badge_fill: ColorRect = ColorRect.new()
	var is_pr: bool = String(preset["route"]) == "P+R"
	badge_fill.color = Color(0.86, 0.64, 0.08, 1.0) if is_pr else Color(0.01, 0.19, 0.46, 1.0)
	badge_fill.position = Vector2(52.0, 54.0)
	badge_fill.size = Vector2(134.0, 112.0)
	root_ctrl.add_child(badge_fill)

	var route_lbl: Label = Label.new()
	route_lbl.text = String(preset["route"])
	route_lbl.position = Vector2(52.0, 54.0)
	route_lbl.size = Vector2(134.0, 112.0)
	route_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	route_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	route_lbl.add_theme_font_override("font", highway_font)
	route_lbl.add_theme_font_size_override("font_size", 58)
	route_lbl.add_theme_color_override("font_color", Color(0.06, 0.06, 0.08, 1.0) if is_pr else Color(1.0, 1.0, 1.0, 1.0))
	root_ctrl.add_child(route_lbl)

	var kanji_lbl: Label = Label.new()
	kanji_lbl.text = String(preset["kanji"])
	kanji_lbl.position = Vector2(204.0, 40.0)
	kanji_lbl.size = Vector2(776.0, 102.0)
	kanji_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	kanji_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	kanji_lbl.add_theme_font_override("font", highway_font)
	kanji_lbl.add_theme_font_size_override("font_size", 46)
	kanji_lbl.add_theme_color_override("font_color", Color(0.98, 0.99, 1.0, 1.0))
	root_ctrl.add_child(kanji_lbl)

	var romanji_lbl: Label = Label.new()
	romanji_lbl.text = String(preset["romanji"])
	romanji_lbl.position = Vector2(212.0, 144.0)
	romanji_lbl.size = Vector2(768.0, 62.0)
	romanji_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	romanji_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	romanji_lbl.add_theme_font_override("font", highway_font)
	romanji_lbl.add_theme_font_size_override("font_size", 40)
	romanji_lbl.add_theme_color_override("font_color", Color(0.90, 0.95, 1.0, 1.0))
	root_ctrl.add_child(romanji_lbl)

	var divider: ColorRect = ColorRect.new()
	divider.color = Color(0.92, 0.95, 0.98, 0.90)
	divider.position = Vector2(44.0, 228.0)
	divider.size = Vector2(936.0, 5.0)
	root_ctrl.add_child(divider)

	var footer_lbl: Label = Label.new()
	footer_lbl.text = String(preset["footer"])
	footer_lbl.position = Vector2(44.0, 244.0)
	footer_lbl.size = Vector2(936.0, 92.0)
	footer_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	footer_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	footer_lbl.add_theme_font_override("font", highway_font)
	footer_lbl.add_theme_font_size_override("font_size", 42)
	footer_lbl.add_theme_color_override("font_color", Color(1.0, 0.94, 0.70, 1.0))
	root_ctrl.add_child(footer_lbl)

	var tex: ViewportTexture = vp.get_texture()
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.emission_enabled = true
	mat.emission_texture = tex
	mat.emission_energy_multiplier = 0.72
	mat.roughness = 0.22
	mat.metallic = 0.12
	mat.rim_enabled = true
	mat.rim = 0.35
	mat.rim_tint = 0.2
	return mat


func _sample_frame_at_dist(frames: Array[Dictionary], target_dist: float) -> Dictionary:
	if frames.is_empty():
		return {}
	if target_dist <= float(frames[0]["dist"]):
		return frames[0]
	var last_idx: int = frames.size() - 1
	if target_dist >= float(frames[last_idx]["dist"]):
		return frames[last_idx]

	var lo: int = 0
	var hi: int = last_idx
	while lo + 1 < hi:
		var mid: int = (lo + hi) / 2
		if float(frames[mid]["dist"]) <= target_dist:
			lo = mid
		else:
			hi = mid

	var f0: Dictionary = frames[lo]
	var f1: Dictionary = frames[hi]
	var d0: float = float(f0["dist"])
	var d1: float = float(f1["dist"])
	var alpha: float = clampf((target_dist - d0) / maxf(d1 - d0, 0.0001), 0.0, 1.0)

	var pos: Vector3 = (f0["pos"] as Vector3).lerp(f1["pos"] as Vector3, alpha)
	var fwd: Vector3 = (f0["forward"] as Vector3).lerp(f1["forward"] as Vector3, alpha).normalized()
	var up: Vector3 = (f0["up"] as Vector3).lerp(f1["up"] as Vector3, alpha).normalized()
	var right: Vector3 = fwd.cross(up).normalized()
	up = right.cross(fwd).normalized()
	var in_tun: bool = bool(f0["in_tunnel"]) and bool(f1["in_tunnel"])

	return {
		"pos": pos,
		"forward": fwd,
		"right": right,
		"up": up,
		"dist": target_dist,
		"in_tunnel": in_tun,
		"segment": f0["segment"]
	}


func get_loop_length() -> float:
	if _loop_frames.is_empty():
		_loop_frames = _build_loop_frames()
		_total_loop_length = float(_loop_frames[_loop_frames.size() - 1]["dist"]) if not _loop_frames.is_empty() else 0.0
	return _total_loop_length


func wrap_track_distance(dist: float) -> float:
	var loop_len: float = get_loop_length()
	if loop_len <= 0.0:
		return 0.0
	var wrapped: float = fposmod(dist, loop_len)
	if wrapped >= loop_len or is_equal_approx(wrapped, loop_len):
		wrapped = 0.0
	return wrapped


func sample_track_frame(dist: float) -> Dictionary:
	var loop_len: float = get_loop_length()
	if _loop_frames.is_empty() or loop_len <= 0.0:
		return {}
	var d: float = wrap_track_distance(dist)
	return _sample_frame_at_dist(_loop_frames, d)


func get_lane_transform(
	dist: float,
	lane_index: int,
	lateral_extra: float = 0.0,
	height_offset: float = 0.0
) -> Transform3D:
	var f: Dictionary = sample_track_frame(dist)
	if f.is_empty():
		return Transform3D.IDENTITY
	var lane_idx: int = clampi(lane_index, 0, LANE_COUNT - 1)
	var lat: float = LANE_LATERAL_OFFSETS[lane_idx] + lateral_extra
	var origin: Vector3 = (f["pos"] as Vector3) + (f["right"] as Vector3) * lat + (f["up"] as Vector3) * height_offset
	var basis: Basis = Basis(-(f["right"] as Vector3), f["up"] as Vector3, f["forward"] as Vector3).orthonormalized()
	return Transform3D(basis, origin)


func project_world_position_to_track(world_pos: Vector3) -> Dictionary:
	var loop_len: float = get_loop_length()
	if _loop_frames.size() < 2 or loop_len <= 0.0:
		return {}

	var best_dist_sq: float = INF
	var best_idx: int = 0
	var best_t: float = 0.0

	for i: int in range(_loop_frames.size() - 1):
		var p0: Vector3 = _loop_frames[i]["pos"]
		var p1: Vector3 = _loop_frames[i + 1]["pos"]
		var seg: Vector3 = p1 - p0
		var seg_len_sq: float = seg.length_squared()
		var t: float = 0.0
		if seg_len_sq > 0.000001:
			t = clampf((world_pos - p0).dot(seg) / seg_len_sq, 0.0, 1.0)
		var closest: Vector3 = p0 + seg * t
		var d_sq: float = world_pos.distance_squared_to(closest)
		if d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best_idx = i
			best_t = t

	var d0: float = float(_loop_frames[best_idx]["dist"])
	var d1: float = float(_loop_frames[best_idx + 1]["dist"])
	var proj_dist: float = wrap_track_distance(lerpf(d0, d1, best_t))
	var f: Dictionary = sample_track_frame(proj_dist)
	var offset_vec: Vector3 = world_pos - (f["pos"] as Vector3)
	var lateral_offset: float = offset_vec.dot(f["right"] as Vector3)

	var best_lane: int = LANE_LEFT_SLOW
	var best_lane_err: float = INF
	for lane_idx: int in range(LANE_COUNT):
		var err: float = absf(lateral_offset - LANE_LATERAL_OFFSETS[lane_idx])
		if err < best_lane_err:
			best_lane_err = err
			best_lane = lane_idx

	return {
		"dist": proj_dist,
		"lane_index": best_lane,
		"lateral_offset": lateral_offset,
		"forward": f["forward"],
		"right": f["right"],
		"up": f["up"],
		"in_tunnel": f["in_tunnel"],
	}


func _build_expansion_joints(_frames: Array[Dictionary]) -> void:
	# Expansion joints are rendered cleanly inside asphalt_pbr.gdshader to eliminate coplanar Z-fighting.
	return


func _create_chevron_texture() -> ImageTexture:
	var w: int = 256
	var h: int = 128
	var img: Image = Image.create(w, h, false, Image.FORMAT_RGBA8)
	var red_col: Color = Color(0.86, 0.09, 0.12, 1.0)
	var white_col: Color = Color(0.96, 0.97, 0.99, 1.0)
	var frame_col: Color = Color(0.08, 0.09, 0.11, 1.0)

	for y: int in range(h):
		var dy: float = absf(float(y) - 63.5)
		for x: int in range(w):
			if x < 6 or x >= w - 6 or y < 6 or y >= h - 6:
				img.set_pixel(x, y, frame_col)
			else:
				# Right-pointing >>> chevron bands along outer barrier curve.
				var chevron_coord: float = float(x) + dy * 0.82
				var band: int = int(floorf(chevron_coord / 44.0))
				img.set_pixel(x, y, red_col if (band % 2 == 0) else white_col)

	return ImageTexture.create_from_image(img)


func _build_corner_chevrons(frames: Array[Dictionary]) -> void:
	var chev_tex: ImageTexture = _create_chevron_texture()
	var chev_mat: StandardMaterial3D = StandardMaterial3D.new()
	chev_mat.albedo_texture = chev_tex
	chev_mat.emission_enabled = true
	chev_mat.emission_texture = chev_tex
	chev_mat.emission_energy_multiplier = 0.85
	chev_mat.roughness = 0.20
	chev_mat.rim_enabled = true
	chev_mat.rim = 0.35

	var post_mat: StandardMaterial3D = StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.22, 0.24, 0.27, 1.0)
	post_mat.metallic = 0.72
	post_mat.roughness = 0.45

	var board_mesh: BoxMesh = BoxMesh.new()
	board_mesh.size = Vector3(1.65, 0.82, 0.08)
	var face_mesh: QuadMesh = QuadMesh.new()
	face_mesh.size = Vector2(1.62, 0.79)
	var post_mesh: CylinderMesh = CylinderMesh.new()
	post_mesh.top_radius = 0.05
	post_mesh.bottom_radius = 0.06
	post_mesh.height = 0.95

	var chevrons_root: Node3D = Node3D.new()
	chevrons_root.name = "ShutokuCornerChevrons"
	_runtime_container.add_child(chevrons_root)

	var total_dist: float = float(frames[frames.size() - 1]["dist"])
	var straight_len: float = STRAIGHT_HALF_LEN * 2.0
	var curve_len: float = PI * CURVE_RADIUS

	# Both banked curves turn right; start warning chevrons 100m before each curve entry.
	var zones: Array[Vector2] = [
		Vector2(straight_len - 100.0, straight_len + curve_len - 20.0),
		Vector2(straight_len * 2.0 + curve_len - 100.0, total_dist - 20.0)
	]

	for zone: Vector2 in zones:
		var d: float = zone.x
		while d <= zone.y:
			var f: Dictionary = _sample_frame_at_dist(frames, d)
			if not bool(f["in_tunnel"]):
				var pos: Vector3 = f["pos"]
				var fwd: Vector3 = f["forward"]
				var right: Vector3 = f["right"]
				var up: Vector3 = f["up"]

				var mount_pos: Vector3 = pos - right * (ROAD_WIDTH * 0.5 + 0.24) + up * BARRIER_HEIGHT
				var holder: Node3D = Node3D.new()
				var board_basis: Basis = Basis(right, up, -fwd).orthonormalized()
				board_basis = board_basis * Basis(Vector3.UP, deg_to_rad(14.0))
				holder.global_transform = Transform3D(board_basis, mount_pos)

				var post: MeshInstance3D = MeshInstance3D.new()
				post.mesh = post_mesh
				post.material_override = post_mat
				post.position = Vector3(0.0, 0.42, -0.05)
				_apply_visibility_fade(post, 300.0, 30.0)
				holder.add_child(post)

				var backing: MeshInstance3D = MeshInstance3D.new()
				backing.mesh = board_mesh
				backing.material_override = post_mat
				backing.position = Vector3(0.0, 0.72, 0.0)
				_apply_visibility_fade(backing, 300.0, 30.0)
				holder.add_child(backing)

				var face: MeshInstance3D = MeshInstance3D.new()
				face.mesh = face_mesh
				face.material_override = chev_mat
				face.position = Vector3(0.0, 0.72, 0.045)
				_apply_visibility_fade(face, 300.0, 30.0)
				holder.add_child(face)

				chevrons_root.add_child(holder)
			d += 26.0


func _build_tokyo_skyline(frames: Array[Dictionary]) -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 20260200

	var st_city: SurfaceTool = SurfaceTool.new()
	st_city.begin(Mesh.PRIMITIVE_TRIANGLES)

	var st_beacons: SurfaceTool = SurfaceTool.new()
	st_beacons.begin(Mesh.PRIMITIVE_TRIANGLES)
	var has_beacons: bool = false

	var road_points: Array[Vector3] = []
	for i: int in range(0, frames.size(), 4):
		road_points.append(frames[i]["pos"] as Vector3)

	var candidate_boxes: Array[Dictionary] = []

	# 1. Inner loop business canyon (Shiodome / Ginza / Toranomon feel).
	for _i: int in range(62):
		candidate_boxes.append({
			"x": rng.randf_range(-306.0, -54.0),
			"z": rng.randf_range(-390.0, 390.0),
			"w": rng.randf_range(22.0, 44.0),
			"d": rng.randf_range(22.0, 44.0),
			"h": rng.randf_range(58.0, 168.0)
		})

	# 2. East skyline (visible along player's left side on Front Straight).
	for _i: int in range(56):
		candidate_boxes.append({
			"x": rng.randf_range(46.0, 265.0),
			"z": rng.randf_range(-520.0, 580.0),
			"w": rng.randf_range(24.0, 52.0),
			"d": rng.randf_range(24.0, 52.0),
			"h": rng.randf_range(64.0, 195.0)
		})

	# 3. West, North, and South distant skyline silhouette ring.
	for _i: int in range(36):
		candidate_boxes.append({
			"x": rng.randf_range(-620.0, -412.0),
			"z": rng.randf_range(-520.0, 540.0),
			"w": rng.randf_range(28.0, 56.0),
			"d": rng.randf_range(28.0, 56.0),
			"h": rng.randf_range(70.0, 210.0)
		})
	for _i: int in range(32):
		var north_south: float = 1.0 if (_i % 2 == 0) else -1.0
		candidate_boxes.append({
			"x": rng.randf_range(-440.0, 120.0),
			"z": north_south * rng.randf_range(685.0, 845.0),
			"w": rng.randf_range(28.0, 58.0),
			"d": rng.randf_range(28.0, 58.0),
			"h": rng.randf_range(75.0, 215.0)
		})

	var base_y: float = -34.0
	var placed_footprints: Array[Vector3] = []
	for b: Dictionary in candidate_boxes:
		var bx: float = float(b["x"])
		var bz: float = float(b["z"])
		var bw: float = float(b["w"])
		var bd: float = float(b["d"])
		var bh: float = float(b["h"])

		var min_clearance: float = 36.0 + maxf(bw, bd) * 0.55
		var too_close: bool = false
		var b_flat: Vector3 = Vector3(bx, 0.0, bz)
		for rp: Vector3 in road_points:
			if b_flat.distance_to(Vector3(rp.x, 0.0, rp.z)) < min_clearance:
				too_close = true
				break
		if not too_close:
			var half_diag: float = Vector2(bw, bd).length() * 0.5
			for pf: Vector3 in placed_footprints:
				if Vector2(bx - pf.x, bz - pf.y).length() < (half_diag + pf.z + 6.0):
					too_close = true
					break
		if too_close:
			continue
		placed_footprints.append(Vector3(bx, bz, Vector2(bw, bd).length() * 0.5))

		var b_seed: float = rng.randf()
		var warm_mix: float = rng.randf_range(0.15, 0.95)
		var occupancy: float = rng.randf_range(0.28, 0.62)
		var wall_col: Color = Color(b_seed, warm_mix, occupancy, 1.0)
		var roof_col: Color = Color(b_seed, warm_mix, 0.0, 0.0)

		var hw: float = bw * 0.5
		var hd: float = bd * 0.5
		var top_y: float = base_y + bh

		var c_fl_b: Vector3 = Vector3(bx - hw, base_y, bz + hd)
		var c_fr_b: Vector3 = Vector3(bx + hw, base_y, bz + hd)
		var c_br_b: Vector3 = Vector3(bx + hw, base_y, bz - hd)
		var c_bl_b: Vector3 = Vector3(bx - hw, base_y, bz - hd)

		var c_fl_t: Vector3 = Vector3(bx - hw, top_y, bz + hd)
		var c_fr_t: Vector3 = Vector3(bx + hw, top_y, bz + hd)
		var c_br_t: Vector3 = Vector3(bx + hw, top_y, bz - hd)
		var c_bl_t: Vector3 = Vector3(bx - hw, top_y, bz - hd)

		# +Z, -Z, +X, -X vertical window facades (CW front-facing).
		_emit_colored_cw_quad(st_city, c_fl_t, c_fr_t, c_fr_b, c_fl_b, Vector3(0, 0, 1), wall_col, Vector2(0, bh), Vector2(bw, bh), Vector2(bw, 0), Vector2(0, 0))
		_emit_colored_cw_quad(st_city, c_br_t, c_bl_t, c_bl_b, c_br_b, Vector3(0, 0, -1), wall_col, Vector2(0, bh), Vector2(bw, bh), Vector2(bw, 0), Vector2(0, 0))
		_emit_colored_cw_quad(st_city, c_fr_t, c_br_t, c_br_b, c_fr_b, Vector3(1, 0, 0), wall_col, Vector2(0, bh), Vector2(bd, bh), Vector2(bd, 0), Vector2(0, 0))
		_emit_colored_cw_quad(st_city, c_bl_t, c_fl_t, c_fl_b, c_bl_b, Vector3(-1, 0, 0), wall_col, Vector2(0, bh), Vector2(bd, bh), Vector2(bd, 0), Vector2(0, 0))
		# Dark roof cap (alpha = 0 suppresses windows).
		_emit_colored_cw_quad(st_city, c_bl_t, c_br_t, c_fr_t, c_fl_t, Vector3(0, 1, 0), roof_col, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))

		# Aviation warning red beacons on tall towers (> 105m), 3D prism so visible from highway level.
		if bh > 105.0:
			has_beacons = true
			var b_sz: float = 0.65
			var b_h: float = 1.6
			var b_y0: float = top_y
			var b_y1: float = top_y + b_h
			for corner: Vector3 in [
				Vector3(bx - hw + 1.2, 0.0, bz - hd + 1.2),
				Vector3(bx + hw - 1.2, 0.0, bz + hd - 1.2)
			]:
				var c0b: Vector3 = Vector3(corner.x - b_sz, b_y0, corner.z + b_sz)
				var c1b: Vector3 = Vector3(corner.x + b_sz, b_y0, corner.z + b_sz)
				var c2b: Vector3 = Vector3(corner.x + b_sz, b_y0, corner.z - b_sz)
				var c3b: Vector3 = Vector3(corner.x - b_sz, b_y0, corner.z - b_sz)
				var c0t: Vector3 = Vector3(corner.x - b_sz, b_y1, corner.z + b_sz)
				var c1t: Vector3 = Vector3(corner.x + b_sz, b_y1, corner.z + b_sz)
				var c2t: Vector3 = Vector3(corner.x + b_sz, b_y1, corner.z - b_sz)
				var c3t: Vector3 = Vector3(corner.x - b_sz, b_y1, corner.z - b_sz)
				_emit_cw_quad(st_beacons, c0t, c1t, c1b, c0b, Vector3(0, 0, 1), Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_cw_quad(st_beacons, c2t, c3t, c3b, c2b, Vector3(0, 0, -1), Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_cw_quad(st_beacons, c1t, c2t, c2b, c1b, Vector3(1, 0, 0), Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_cw_quad(st_beacons, c3t, c0t, c0b, c3b, Vector3(-1, 0, 0), Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
				_emit_cw_quad(st_beacons, c3t, c2t, c1t, c0t, Vector3.UP, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))

	var city_shader: Shader = Shader.new()
	city_shader.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform float window_emission_scale : hint_range(0.0, 2.0) = 1.0;
uniform float is_daytime_mode : hint_range(0.0, 1.0) = 0.0;

varying vec4 bldg_data;

float hash_cell(vec2 p) {
	vec2 q = fract(p * vec2(127.1, 311.7));
	q += dot(q, q + 19.19);
	return fract(q.x * q.y);
}

void vertex() {
	bldg_data = COLOR;
}

void fragment() {
	vec3 night_col = vec3(0.022, 0.026, 0.042);
	vec3 day_col = vec3(0.14, 0.17, 0.22);
	vec3 silhouette_col = mix(night_col, day_col, is_daytime_mode);

	float is_wall = step(0.5, bldg_data.a);
	float col_idx = floor(UV.x / 2.4);
	float row_idx = floor(UV.y / 3.6);
	vec2 pane_uv = vec2(fract(UV.x / 2.4), fract(UV.y / 3.6));

	float inside_pane = step(0.18, pane_uv.x) * step(pane_uv.x, 0.82) * step(0.24, pane_uv.y) * step(pane_uv.y, 0.78);
	float floor_band = hash_cell(vec2(row_idx, bldg_data.r * 97.0));
	float cluster_bias = smoothstep(0.32, 0.92, floor_band);
	float mech_floor = step(1.5, mod(row_idx, 14.0));

	float win_rand = hash_cell(vec2(col_idx + bldg_data.r * 53.0, row_idx * 1.37));
	float lit_mask = step(1.0 - bldg_data.b * (0.45 + 0.85 * cluster_bias), win_rand) * inside_pane * mech_floor * is_wall;

	// In daytime, window panes reflect sky with lower roughness while concrete mullions stay matte.
	float day_glass = inside_pane * mech_floor * is_wall * is_daytime_mode;
	ALBEDO = mix(silhouette_col, vec3(0.22, 0.30, 0.40), day_glass * 0.65);
	ROUGHNESS = mix(0.85, 0.14, day_glass);
	METALLIC = mix(0.15, 0.65, day_glass);

	vec3 warm_win = vec3(1.0, 0.78, 0.44);
	vec3 cool_win = vec3(0.92, 0.88, 0.78);
	float win_tint_mix = clamp(bldg_data.g * 0.75 + fract(win_rand * 7.13) * 0.35 - 0.15, 0.0, 1.0);
	vec3 win_rgb = mix(cool_win, warm_win, win_tint_mix);
	float intensity = mix(0.85, 1.85, fract(win_rand * 13.7));

	EMISSION = win_rgb * lit_mask * intensity * window_emission_scale;
}
"""

	_city_mat = ShaderMaterial.new()
	_city_mat.shader = city_shader

	var city_inst: MeshInstance3D = MeshInstance3D.new()
	city_inst.name = "ShutokuTokyoSkyline"
	city_inst.mesh = st_city.commit()
	city_inst.material_override = _city_mat
	city_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	city_inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_runtime_container.add_child(city_inst)

	if has_beacons:
		_beacon_mat = StandardMaterial3D.new()
		_beacon_mat.albedo_color = Color(1.0, 0.08, 0.05, 1.0)
		_beacon_mat.emission_enabled = true
		_beacon_mat.emission = Color(1.0, 0.08, 0.05, 1.0)
		_beacon_mat.emission_energy_multiplier = 7.5

		var beacon_inst: MeshInstance3D = MeshInstance3D.new()
		beacon_inst.name = "ShutokuSkylineBeacons"
		beacon_inst.mesh = st_beacons.commit()
		beacon_inst.material_override = _beacon_mat
		beacon_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		beacon_inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_runtime_container.add_child(beacon_inst)


func _emit_colored_cw_quad(
	st: SurfaceTool,
	p_tl: Vector3,
	p_tr: Vector3,
	p_br: Vector3,
	p_bl: Vector3,
	nrm: Vector3,
	col: Color,
	uv_tl: Vector2,
	uv_tr: Vector2,
	uv_br: Vector2,
	uv_bl: Vector2
) -> void:
	st.set_color(col)
	st.set_normal(nrm)
	st.set_uv(uv_tl)
	st.add_vertex(p_tl)
	st.set_color(col)
	st.set_normal(nrm)
	st.set_uv(uv_tr)
	st.add_vertex(p_tr)
	st.set_color(col)
	st.set_normal(nrm)
	st.set_uv(uv_br)
	st.add_vertex(p_br)

	st.set_color(col)
	st.set_normal(nrm)
	st.set_uv(uv_tl)
	st.add_vertex(p_tl)
	st.set_color(col)
	st.set_normal(nrm)
	st.set_uv(uv_br)
	st.add_vertex(p_br)
	st.set_color(col)
	st.set_normal(nrm)
	st.set_uv(uv_bl)
	st.add_vertex(p_bl)


func _build_highway_lighting(frames: Array[Dictionary]) -> void:
	var lights_root: Node3D = Node3D.new()
	lights_root.name = "ShutokuLights"
	_runtime_container.add_child(lights_root)

	var pole_mat: StandardMaterial3D = StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.22, 0.24, 0.27, 1.0)
	pole_mat.metallic = 0.72
	pole_mat.roughness = 0.42

	_led_bulb_mat = StandardMaterial3D.new()
	_led_bulb_mat.albedo_color = COLOR_LED_5500K
	_led_bulb_mat.emission_enabled = true
	_led_bulb_mat.emission = COLOR_LED_5500K
	_led_bulb_mat.emission_energy_multiplier = 7.5

	var sodium_bulb_mat: StandardMaterial3D = StandardMaterial3D.new()
	sodium_bulb_mat.albedo_color = Color(1.0, 0.92, 0.72, 1.0)
	sodium_bulb_mat.emission_enabled = true
	sodium_bulb_mat.emission = Color(1.0, 0.88, 0.58, 1.0)
	sodium_bulb_mat.emission_energy_multiplier = 8.0

	var pole_mesh: CylinderMesh = CylinderMesh.new()
	pole_mesh.top_radius = 0.09
	pole_mesh.bottom_radius = 0.14
	pole_mesh.height = 7.4

	var pole_arm_mesh: BoxMesh = BoxMesh.new()
	pole_arm_mesh.size = Vector3(1.65, 0.10, 0.10)

	var pole_base_mesh: BoxMesh = BoxMesh.new()
	pole_base_mesh.size = Vector3(0.42, 0.24, 0.42)

	var led_head_mesh: BoxMesh = BoxMesh.new()
	led_head_mesh.size = Vector3(1.25, 0.14, 0.48)

	var sodium_tube_mesh: BoxMesh = BoxMesh.new()
	sodium_tube_mesh.size = Vector3(0.55, 0.14, 2.8)

	var next_open_light_dist: float = 0.0
	var next_tunnel_light_dist: float = 0.0
	var open_pole_side: float = 1.0

	for frame: Dictionary in frames:
		var dist: float = frame["dist"]
		var in_tun: bool = bool(frame["in_tunnel"])
		var pos: Vector3 = frame["pos"]
		var fwd: Vector3 = frame["forward"]
		var right: Vector3 = frame["right"]
		var up: Vector3 = frame["up"]

		if in_tun:
			if dist < next_tunnel_light_dist:
				continue
			next_tunnel_light_dist = dist + 24.0

			# Bright warm-white/yellow rectangular ceiling fixtures + steep high-contrast yellow pools.
			for side_sign: float in [-1.0, 1.0]:
				var tube: MeshInstance3D = MeshInstance3D.new()
				tube.mesh = sodium_tube_mesh
				tube.material_override = sodium_bulb_mat
				tube.global_transform = Transform3D(
					Basis(right, up, -fwd).orthonormalized(),
					pos + right * (side_sign * 4.2) + up * (TUNNEL_CLEAR_HEIGHT - 0.12)
				)
				_apply_visibility_fade(tube, 260.0, 25.0)
				lights_root.add_child(tube)

			var tun_spot: SpotLight3D = SpotLight3D.new()
			tun_spot.light_color = COLOR_SODIUM_2400K
			tun_spot.light_energy = 34.0
			tun_spot.spot_range = 44.0
			tun_spot.spot_angle = 90.0
			tun_spot.spot_attenuation = 1.40
			tun_spot.spot_angle_attenuation = 1.70
			tun_spot.light_volumetric_fog_energy = 0.45
			tun_spot.shadow_enabled = false
			tun_spot.distance_fade_enabled = true
			tun_spot.distance_fade_begin = 150.0
			tun_spot.distance_fade_length = 45.0
			var tun_head: Vector3 = pos + up * (TUNNEL_CLEAR_HEIGHT - 0.35)
			tun_spot.global_transform = Transform3D(Basis.looking_at(-up, fwd), tun_head)
			lights_root.add_child(tun_spot)

			var tun_omni: OmniLight3D = OmniLight3D.new()
			tun_omni.light_color = COLOR_SODIUM_2400K
			tun_omni.light_energy = 11.5
			tun_omni.omni_range = 28.0
			tun_omni.omni_attenuation = 1.55
			tun_omni.light_volumetric_fog_energy = 0.22
			tun_omni.shadow_enabled = false
			tun_omni.distance_fade_enabled = true
			tun_omni.distance_fade_begin = 140.0
			tun_omni.distance_fade_length = 40.0
			tun_omni.position = pos + up * (TUNNEL_CLEAR_HEIGHT - 1.65)
			lights_root.add_child(tun_omni)
		else:
			if dist < next_open_light_dist:
				continue
			next_open_light_dist = dist + 34.0
			open_pole_side = -open_pole_side
			if _is_ramp_opening(dist, open_pole_side):
				open_pole_side = -open_pole_side

			var edge_pos: Vector3 = pos + right * (open_pole_side * (ROAD_WIDTH * 0.5 + 0.35))
			var pole_basis: Basis = Basis(right, up, -fwd).orthonormalized()
			var base_plinth: MeshInstance3D = MeshInstance3D.new()
			base_plinth.mesh = pole_base_mesh
			base_plinth.material_override = pole_mat
			base_plinth.global_transform = Transform3D(pole_basis, edge_pos + up * 0.12)
			_apply_visibility_fade(base_plinth, 360.0, 35.0)
			lights_root.add_child(base_plinth)

			var pole: MeshInstance3D = MeshInstance3D.new()
			pole.mesh = pole_mesh
			pole.material_override = pole_mat
			pole.global_transform = Transform3D(pole_basis, edge_pos + up * 3.7)
			_apply_visibility_fade(pole, 360.0, 35.0)
			lights_root.add_child(pole)

			# Cantilever arm connecting pole top directly to cobra-head lamp housing (no floating head).
			var arm_pos: Vector3 = edge_pos - right * (open_pole_side * 0.72) + up * 7.26
			var arm: MeshInstance3D = MeshInstance3D.new()
			arm.mesh = pole_arm_mesh
			arm.material_override = pole_mat
			arm.global_transform = Transform3D(pole_basis, arm_pos)
			_apply_visibility_fade(arm, 360.0, 35.0)
			lights_root.add_child(arm)

			var head_pos: Vector3 = edge_pos - right * (open_pole_side * 1.45) + up * 7.25
			var lamp_head: MeshInstance3D = MeshInstance3D.new()
			lamp_head.mesh = led_head_mesh
			lamp_head.material_override = _led_bulb_mat
			lamp_head.global_transform = Transform3D(pole_basis, head_pos)
			_apply_visibility_fade(lamp_head, 360.0, 35.0)
			lights_root.add_child(lamp_head)

			var street_spot: SpotLight3D = SpotLight3D.new()
			street_spot.light_color = COLOR_LED_5500K
			street_spot.light_energy = 32.0
			street_spot.spot_range = 58.0
			street_spot.spot_angle = 96.0
			street_spot.spot_attenuation = 1.25
			street_spot.spot_angle_attenuation = 1.55
			street_spot.light_volumetric_fog_energy = 0.68
			street_spot.shadow_enabled = false
			street_spot.distance_fade_enabled = true
			street_spot.distance_fade_begin = 160.0
			street_spot.distance_fade_length = 45.0
			var target_road: Vector3 = pos + up * 0.1
			var spot_dir: Vector3 = (target_road - head_pos).normalized()
			var spot_basis: Basis = Basis.looking_at(spot_dir, fwd)
			street_spot.global_transform = Transform3D(spot_basis, head_pos - up * 0.12)
			lights_root.add_child(street_spot)
			_open_street_spots.append(street_spot)

			# Soft overhead bounce fill so guardrails, gantry trusses, and car roofs catch realistic spill.
			var bounce_omni: OmniLight3D = OmniLight3D.new()
			bounce_omni.light_color = COLOR_LED_5500K
			bounce_omni.light_energy = 1.85
			bounce_omni.omni_range = 17.0
			bounce_omni.omni_attenuation = 1.65
			bounce_omni.light_volumetric_fog_energy = 0.18
			bounce_omni.shadow_enabled = false
			bounce_omni.distance_fade_enabled = true
			bounce_omni.distance_fade_begin = 135.0
			bounce_omni.distance_fade_length = 40.0
			bounce_omni.position = head_pos - up * 1.4
			lights_root.add_child(bounce_omni)


func _apply_visibility_fade(inst: GeometryInstance3D, range_end: float, fade_margin: float = 35.0) -> void:
	inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	inst.visibility_range_begin = 0.0
	inst.visibility_range_end = range_end
	inst.visibility_range_end_margin = fade_margin
	inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF


func _create_gritty_concrete_material(base_tint: Color, normal_depth: float) -> ShaderMaterial:
	var concrete_shader: Shader = Shader.new()
	concrete_shader.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform vec4 concrete_tint : source_color = vec4(0.24, 0.24, 0.23, 1.0);
uniform float bump_depth : hint_range(0.0, 2.0) = 1.15;
uniform sampler2D detail_albedo_tex : hint_default_white, repeat_enable;
uniform sampler2D detail_normal_tex : hint_normal, repeat_enable;

float hash21(vec2 p) {
	vec2 q = fract(p * vec2(127.1, 311.7));
	q += dot(q, q + 34.5);
	return fract(q.x * q.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
	           mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm_c(vec2 p) {
	mat2 r = mat2(vec2(0.8, -0.6), vec2(0.6, 0.8));
	float v = 0.0;
	float a = 0.5;
	for (int k = 0; k < 4; k++) {
		v += a * vnoise(p);
		p = r * p * 2.1;
		a *= 0.5;
	}
	return v;
}

void fragment() {
	// UV.x = vertical (0 top -> 1 bottom), UV.y = meters along highway.
	vec2 m_uv = vec2(UV.x * 1.4, UV.y);
	float grit = fbm_c(m_uv * 5.0);
	float fine = vnoise(m_uv * 22.0);
	float dx = fbm_c((m_uv + vec2(0.03, 0.0)) * 5.0) - grit;
	float dy = fbm_c((m_uv + vec2(0.0, 0.03)) * 5.0) - grit;

	// Vertical concrete panel joints every 4.0m with dark water/grime streaks.
	float joint_d = abs(fract(UV.y / 4.0 + 0.5) - 0.5) * 4.0;
	float joint_line = smoothstep(0.05, 0.008, joint_d);
	float streak = vnoise(vec2(UV.y * 1.8, UV.x * 0.45)) * smoothstep(0.15, 0.95, UV.x);
	float road_splash = smoothstep(0.55, 1.0, UV.x);

	vec3 col = concrete_tint.rgb * (0.84 + 0.16 * grit + 0.06 * fine);
	float tex_a = texture(detail_albedo_tex, m_uv * 0.45).r;
	col *= 0.88 + 0.24 * tex_a;
	col *= 1.0 - streak * 0.16 - road_splash * 0.22;
	col = mix(col, vec3(0.045, 0.044, 0.044), joint_line * 0.45);

	vec3 tex_n = texture(detail_normal_tex, m_uv * 0.55).xyz * 2.0 - 1.0;
	vec3 ts_n = normalize(vec3(-dx * 1.4 + tex_n.x * 0.45, -dy * 1.4 + joint_line * 0.25 + tex_n.y * 0.45, 1.0));
	ALBEDO = col;
	METALLIC = 0.0;
	ROUGHNESS = clamp(0.74 + (1.0 - grit) * 0.10, 0.68, 0.88);
	SPECULAR = 0.34;
	NORMAL_MAP = ts_n * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = bump_depth;
}
"""
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = concrete_shader
	mat.set_shader_parameter("concrete_tint", base_tint)
	mat.set_shader_parameter("bump_depth", normal_depth)
	mat.set_shader_parameter("detail_albedo_tex", PbrTextureFactoryScript.get_concrete_albedo_detail())
	mat.set_shader_parameter("detail_normal_tex", PbrTextureFactoryScript.get_concrete_normal_map())
	return mat


func _create_tunnel_concrete_tile_material() -> ShaderMaterial:
	var tun_shader: Shader = Shader.new()
	tun_shader.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

varying vec3 world_nrm;

float hash21(vec2 p) {
	vec2 q = fract(p * vec2(127.1, 311.7));
	q += dot(q, q + 34.5);
	return fract(q.x * q.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
	           mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm_t(vec2 p) {
	mat2 r = mat2(vec2(0.8, -0.6), vec2(0.6, 0.8));
	float v = 0.0;
	float a = 0.5;
	for (int k = 0; k < 4; k++) {
		v += a * vnoise(p);
		p = r * p * 2.1;
		a *= 0.5;
	}
	return v;
}

void vertex() {
	world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float is_ceiling = step(0.55, abs(world_nrm.y));
	// Wall UV.x runs 0.0 at ceiling -> 1.0 at road deck; height_frac = 1.0 - UV.x.
	float height_frac = 1.0 - UV.x;
	vec2 m_uv = vec2(UV.x * 6.2, UV.y);

	float grit = fbm_t(m_uv * 2.2);
	float fine = vnoise(m_uv * 12.0);
	float dx = fbm_t((m_uv + vec2(0.04, 0.0)) * 2.2) - grit;
	float dy = fbm_t((m_uv + vec2(0.0, 0.04)) * 2.2) - grit;

	// Signature Shutoku warm yellowish-ochre lower wall paneling (#8a7236) up to ~2.5m.
	float lower_panel_mask = step(height_frac, 0.42) * (1.0 - is_ceiling);
	float coping_band = smoothstep(0.022, 0.005, abs(height_frac - 0.42)) * (1.0 - is_ceiling);

	// Ceramic/enamel tunnel tile grid on lower ochre paneling.
	float tile_u = abs(fract(m_uv.x / 0.35 + 0.5) - 0.5) * 0.35;
	float tile_v = abs(fract(m_uv.y / 0.70 + 0.5) - 0.5) * 0.70;
	float tile_grout = max(smoothstep(0.016, 0.004, tile_u), smoothstep(0.020, 0.005, tile_v));

	// Vertical concrete joint seams & exhaust grime streaks.
	float joint_d = abs(fract(UV.y / 5.0 + 0.5) - 0.5) * 5.0;
	float joint_line = smoothstep(0.055, 0.01, joint_d);
	float grime_streak = vnoise(vec2(UV.y * 1.4, height_frac * 0.6)) * (0.45 + 0.55 * (1.0 - height_frac));
	float base_soot = smoothstep(0.18, 0.0, height_frac);

	vec3 ochre_col = vec3(0.541, 0.447, 0.212) * (0.92 + 0.14 * grit + 0.03 * fine);
	ochre_col *= 1.0 - grime_streak * 0.12 - base_soot * 0.22;
	ochre_col = mix(ochre_col, vec3(0.10, 0.08, 0.05), tile_grout * 0.45);

	vec3 upper_conc = vec3(0.085, 0.082, 0.080) * (0.88 + 0.16 * grit + 0.04 * fine);
	upper_conc *= 1.0 - grime_streak * 0.18;
	upper_conc = mix(upper_conc, vec3(0.025, 0.024, 0.025), joint_line * 0.45);

	vec3 ceiling_col = vec3(0.020, 0.019, 0.020) * (0.85 + 0.20 * grit);

	vec3 final_rgb = mix(upper_conc, ochre_col, lower_panel_mask);
	final_rgb = mix(final_rgb, vec3(0.03, 0.028, 0.025), coping_band * 0.90);
	final_rgb = mix(final_rgb, ceiling_col, is_ceiling);

	float rough = mix(0.62, 0.34, lower_panel_mask);
	rough = mix(rough, 0.80, is_ceiling);
	rough = clamp(rough + (1.0 - grit) * 0.04, 0.30, 0.84);

	vec3 ts_n = normalize(vec3(-dx * 1.3 + tile_grout * lower_panel_mask * 0.25, -dy * 1.3 + joint_line * 0.2, 1.0));
	ALBEDO = final_rgb;
	METALLIC = 0.0;
	ROUGHNESS = rough;
	SPECULAR = mix(0.40, 0.65, lower_panel_mask);
	NORMAL_MAP = ts_n * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.55;
}
"""
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = tun_shader
	return mat


func _build_viaduct_deck_and_fascia(frames: Array[Dictionary]) -> void:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var half_w: float = ROAD_WIDTH * 0.5 + BARRIER_WIDTH + 0.12
	var deck_depth: float = 1.35
	var soffit_half_w: float = ROAD_WIDTH * 0.42

	for i: int in range(frames.size() - 1):
		var f0: Dictionary = frames[i]
		var f1: Dictionary = frames[i + 1]
		var pos0: Vector3 = f0["pos"]
		var r0: Vector3 = f0["right"]
		var u0: Vector3 = f0["up"]
		var d0: float = f0["dist"]
		var pos1: Vector3 = f1["pos"]
		var r1: Vector3 = f1["right"]
		var u1: Vector3 = f1["up"]
		var d1: float = f1["dist"]

		var l_top0: Vector3 = pos0 - r0 * half_w
		var r_top0: Vector3 = pos0 + r0 * half_w
		var l_bot0: Vector3 = pos0 - r0 * soffit_half_w - u0 * deck_depth
		var r_bot0: Vector3 = pos0 + r0 * soffit_half_w - u0 * deck_depth

		var l_top1: Vector3 = pos1 - r1 * half_w
		var r_top1: Vector3 = pos1 + r1 * half_w
		var l_bot1: Vector3 = pos1 - r1 * soffit_half_w - u1 * deck_depth
		var r_bot1: Vector3 = pos1 + r1 * soffit_half_w - u1 * deck_depth

		var dn: Vector3 = -((u0 + u1) * 0.5).normalized()
		var rn: Vector3 = ((r0 + r1) * 0.5).normalized()
		# Left sloped deck fascia, right sloped deck fascia, and box-girder underside.
		_emit_cw_quad(st, l_top1, l_top0, l_bot0, l_bot1, (-rn + dn * 0.4).normalized(), Vector2(0, d1), Vector2(0, d0), Vector2(1, d0), Vector2(1, d1))
		_emit_cw_quad(st, r_top0, r_top1, r_bot1, r_bot0, (rn + dn * 0.4).normalized(), Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))
		_emit_cw_quad(st, r_bot0, r_bot1, l_bot1, l_bot0, dn, Vector2(0, d0), Vector2(0, d1), Vector2(1, d1), Vector2(1, d0))

	st.generate_tangents()
	var deck_inst: MeshInstance3D = MeshInstance3D.new()
	deck_inst.name = "ShutokuViaductDeck"
	deck_inst.mesh = st.commit()
	deck_inst.material_override = _create_gritty_concrete_material(Color(0.24, 0.235, 0.225, 1.0), 0.35)
	deck_inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_runtime_container.add_child(deck_inst)


func _build_japan_highway_details(frames: Array[Dictionary]) -> void:
	var total_dist: float = float(frames[frames.size() - 1]["dist"])
	var half_w: float = ROAD_WIDTH * 0.5

	# 1. Japanese barrier delineator reflectors (white/amber left, red/amber right) every 16m.
	var refl_mesh: BoxMesh = BoxMesh.new()
	refl_mesh.size = Vector3(0.06, 0.16, 0.26)
	var refl_left_mat: StandardMaterial3D = StandardMaterial3D.new()
	refl_left_mat.albedo_color = Color(1.0, 0.96, 0.85, 1.0)
	refl_left_mat.emission_enabled = true
	refl_left_mat.emission = Color(1.0, 0.90, 0.68, 1.0)
	refl_left_mat.emission_energy_multiplier = 3.2
	var refl_right_mat: StandardMaterial3D = StandardMaterial3D.new()
	refl_right_mat.albedo_color = Color(1.0, 0.22, 0.12, 1.0)
	refl_right_mat.emission_enabled = true
	refl_right_mat.emission = Color(1.0, 0.28, 0.12, 1.0)
	refl_right_mat.emission_energy_multiplier = 3.5

	# 2. Galvanized steel top-rail pipe sections mounted on concrete Jersey barriers (open sections).
	var rail_mesh: BoxMesh = BoxMesh.new()
	rail_mesh.size = Vector3(0.10, 0.12, 8.2)
	var rail_mat: StandardMaterial3D = StandardMaterial3D.new()
	rail_mat.albedo_color = Color(0.42, 0.44, 0.46, 1.0)
	rail_mat.metallic = 0.78
	rail_mat.roughness = 0.34

	# 3. German Autobahn blue kilometer-post (Kilometerstein) markers mounted on barrier top every 100m.
	var kp_mesh: BoxMesh = BoxMesh.new()
	kp_mesh.size = Vector3(0.06, 0.55, 0.38)
	var kp_mat: StandardMaterial3D = StandardMaterial3D.new()
	kp_mat.albedo_color = Color(0.02, 0.28, 0.62, 1.0)
	kp_mat.emission_enabled = true
	kp_mat.emission = Color(0.04, 0.34, 0.72, 1.0)
	kp_mat.emission_energy_multiplier = 0.45
	kp_mat.roughness = 0.30

	var left_tforms: Array[Transform3D] = []
	var right_tforms: Array[Transform3D] = []
	var rail_tforms: Array[Transform3D] = []
	var kp_tforms: Array[Transform3D] = []

	var d: float = 8.0
	while d < total_dist - 8.0:
		var f: Dictionary = _sample_frame_at_dist(frames, d)
		var pos: Vector3 = f["pos"]
		var fwd: Vector3 = f["forward"]
		var right: Vector3 = f["right"]
		var up: Vector3 = f["up"]
		var basis: Basis = Basis(right, up, -fwd).orthonormalized()
		var in_tun: bool = bool(f["in_tunnel"])

		var in_open_left: bool = _is_ramp_opening(d, -1.0)
		if fmod(d, 16.0) < 8.0:
			if not in_open_left:
				left_tforms.append(Transform3D(basis, pos - right * (half_w - 0.02) + up * (BARRIER_HEIGHT - 0.18)))
			right_tforms.append(Transform3D(basis, pos + right * (half_w - 0.02) + up * (BARRIER_HEIGHT - 0.18)))
		if not in_tun:
			if not in_open_left:
				rail_tforms.append(Transform3D(basis, pos - right * (half_w + 0.18) + up * (BARRIER_HEIGHT + 0.14)))
				if fmod(d, 100.0) < 8.0:
					kp_tforms.append(Transform3D(basis, pos - right * (half_w + 0.22) + up * (BARRIER_HEIGHT + 0.38)))
			rail_tforms.append(Transform3D(basis, pos + right * (half_w + 0.18) + up * (BARRIER_HEIGHT + 0.14)))
		d += 8.0

	_spawn_detail_multimesh("ShutokuReflectorsLeft", refl_mesh, left_tforms, refl_left_mat, 260.0)
	_spawn_detail_multimesh("ShutokuReflectorsRight", refl_mesh, right_tforms, refl_right_mat, 260.0)
	_spawn_detail_multimesh("ShutokuBarrierTopRails", rail_mesh, rail_tforms, rail_mat, 320.0)
	_spawn_detail_multimesh("ShutokuKPMarkers", kp_mesh, kp_tforms, kp_mat, 280.0)


func _spawn_detail_multimesh(mm_name: String, mesh: Mesh, tforms: Array[Transform3D], mat: Material, fade_end: float) -> void:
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
	_apply_visibility_fade(inst, fade_end, 35.0)
	_runtime_container.add_child(inst)


func _is_ramp_opening(dist: float, side_sign: float) -> bool:
	if side_sign >= 0.0:
		return false
	# East (+X) barrier openings on Front Straight: Ausfahrt Tanndorf (360..410m => Z=-90..-40) and Auffahrt Nord (770..820m => Z=+320..+370).
	return (dist >= 360.0 and dist <= 410.0) or (dist >= 770.0 and dist <= 820.0)


func set_daytime_mode(is_day: bool) -> void:
	set_time_of_day_preset(1 if is_day else 0)


func set_time_of_day_preset(preset: int) -> void:
	var is_day: bool = (preset == 1)
	var spot_energy: float = 30.0
	var spot_color: Color = COLOR_LED_5500K
	var bulb_energy: float = 6.5
	if preset == 2: # Sunset (warm dusk transition)
		spot_energy = 20.0
		spot_color = Color(1.0, 0.80, 0.48, 1.0)
		bulb_energy = 5.2
	elif preset == 3: # Dawn (cool blue-hour soft lamps)
		spot_energy = 16.0
		spot_color = Color(1.0, 0.88, 0.66, 1.0)
		bulb_energy = 4.2
	elif is_day:
		spot_energy = 0.0
		bulb_energy = 0.0

	for spot: SpotLight3D in _open_street_spots:
		if is_instance_valid(spot):
			spot.visible = not is_day
			spot.light_energy = spot_energy
			spot.light_color = spot_color
	if _led_bulb_mat != null:
		_led_bulb_mat.emission_energy_multiplier = bulb_energy
	if _city_mat != null:
		_city_mat.set_shader_parameter("window_emission_scale", 0.0 if is_day else (0.55 if preset >= 2 else 1.0))
		_city_mat.set_shader_parameter("is_daytime_mode", 1.0 if is_day else 0.0)
	if _beacon_mat != null:
		_beacon_mat.emission_energy_multiplier = 0.4 if is_day else 7.5
