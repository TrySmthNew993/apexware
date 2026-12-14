extends SceneTree

const GameSettings = preload("res://scripts/game_settings.gd")

func _initialize() -> void:
	_run()

func _run() -> void:
	GameSettings.has_user_selection = false
	GameSettings.traffic_density = GameSettings.TrafficDensity.OFF

	var packed: PackedScene = load("res://scenes/main.tscn") as PackedScene
	var main_inst: Node = packed.instantiate()
	root.add_child(main_inst)
	for _i: int in range(30):
		await physics_frame

	var open_world: Node = main_inst.get_node("TokyoOpenWorld")
	var tokyo_env: Node = main_inst.get_node("TokyoEnvironment")
	var track: Node = main_inst.get_node("TrackShutoku")

	print("=== 1. REAL OBB CHECK FROM VillageBuildingsCollider ===")
	var vcol: StaticBody3D = open_world.find_child("VillageBuildingsCollider", true, false) as StaticBody3D
	var obbs: Array[Dictionary] = []
	for child: Node in vcol.get_children():
		if child is CollisionShape3D:
			var cs: CollisionShape3D = child as CollisionShape3D
			var bs: BoxShape3D = cs.shape as BoxShape3D
			if bs != null:
				obbs.append({"pos": cs.global_position, "half": bs.size * 0.5, "basis": cs.global_transform.basis})
	print("Loaded %d real building OBBs" % obbs.size())

	var hh_overlaps: int = 0
	for i: int in range(obbs.size()):
		for j: int in range(i + 1, obbs.size()):
			var a: Dictionary = obbs[i]
			var b: Dictionary = obbs[j]
			# Skip church nave vs church tower (last 2 shapes intentionally adjacent)
			if i >= obbs.size() - 2 and j >= obbs.size() - 2:
				continue
			if (a["pos"] as Vector3).distance_to(b["pos"] as Vector3) > 35.0:
				continue
			if _obb_overlap_xz(a, b):
				hh_overlaps += 1
				print("  REAL HOUSE-HOUSE OVERLAP: #%d pos=%s half=%s vs #%d pos=%s half=%s" % [i, str(a["pos"]), str(a["half"]), j, str(b["pos"]), str(b["half"])])
	print("Total REAL house-house OBB overlaps: %d" % hh_overlaps)

	var tree_pts: Array = tokyo_env.call("get_tree_positions") as Array
	var th_trunk_overlaps: int = 0
	var th_crown_overlaps: int = 0
	for tp_v: Variant in tree_pts:
		var tp: Vector2 = tp_v as Vector2
		for idx: int in range(obbs.size()):
			var h: Dictionary = obbs[idx]
			var rel: Vector3 = (h["basis"] as Basis).transposed() * (Vector3(tp.x, (h["pos"] as Vector3).y, tp.y) - (h["pos"] as Vector3))
			var half: Vector3 = h["half"]
			if absf(rel.x) < half.x and absf(rel.z) < half.z:
				th_trunk_overlaps += 1
				print("  TREE TRUNK INSIDE HOUSE #%d: tree=(%.1f, %.1f) house=%s rel=(%.1f, %.1f) half=(%.1f, %.1f)" % [idx, tp.x, tp.y, str(h["pos"]), rel.x, rel.z, half.x, half.z])
			elif absf(rel.x) < half.x + 2.5 and absf(rel.z) < half.z + 2.5:
				th_crown_overlaps += 1
				if th_crown_overlaps <= 8:
					print("  TREE CROWN CLIPPING HOUSE #%d: tree=(%.1f, %.1f) house=%s rel=(%.1f, %.1f) half=(%.1f, %.1f)" % [idx, tp.x, tp.y, str(h["pos"]), rel.x, rel.z, half.x, half.z])
	print("Total tree TRUNKS inside real house OBBs: %d" % th_trunk_overlaps)
	print("Total tree CROWNS (<2.5m) clipping real house OBBs: %d" % th_crown_overlaps)

	print("=== 2. CHECK A81 STREETLAMP POLES / CHEVRONS / REFLECTORS IN RAMP OPENINGS ===")
	var lights: Node = track.find_child("ShutokuLights", true, false)
	var bad_poles: int = 0
	if lights != null:
		for c: Node in lights.get_children():
			if c is MeshInstance3D:
				var p: Vector3 = (c as MeshInstance3D).global_position
				if p.x > 7.5 and p.y > -1.0 and p.y < 5.0 and ((p.z >= -92.0 and p.z <= -36.0) or (p.z >= 316.0 and p.z <= 372.0)):
					bad_poles += 1
					print("  LIGHT MESH IN RAMP OPENING: %s at %s" % [c.name, str(p)])
	print("Bad light meshes in ramp openings: %d" % bad_poles)

	print("=== 3. CHECK GROUND STREETLAMPS vs HOUSES & ROADS ===")
	# Check Ausfahrt/Auffahrt ramp clearance over ground roads & buildings
	var car: VehicleBody3D = main_inst.get_node("PlayerCar") as VehicleBody3D
	var space: PhysicsDirectSpaceState3D = car.get_world_3d().direct_space_state
	for x_p: float in [7.6, 7.8, 7.95]:
		for z_p: float in [-41.0, -40.0, -39.0, 319.0, 320.0, 321.0]:
			var h1: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(
				Vector3(x_p, 0.5, z_p - 1.5), Vector3(x_p, 0.5, z_p + 1.5), 1
			))
			if not h1.is_empty():
				print("  ENCROACHMENT at X=%.2f near Z=%.1f -> hit=%s node=%s" % [x_p, z_p, str(h1["position"]), str(h1["collider"].get_parent().name if h1["collider"].get_parent() else h1["collider"].name)])

	quit(0)

func _obb_overlap_xz(a: Dictionary, b: Dictionary) -> bool:
	# Separating Axis Theorem in 2D XZ
	var pa: Vector2 = Vector2((a["pos"] as Vector3).x, (a["pos"] as Vector3).z)
	var pb: Vector2 = Vector2((b["pos"] as Vector3).x, (b["pos"] as Vector3).z)
	var ba: Basis = a["basis"]
	var bb: Basis = b["basis"]
	var ha: Vector3 = a["half"]
	var hb: Vector3 = b["half"]
	var axes: Array[Vector2] = [
		Vector2(ba.x.x, ba.x.z).normalized(),
		Vector2(ba.z.x, ba.z.z).normalized(),
		Vector2(bb.x.x, bb.x.z).normalized(),
		Vector2(bb.z.x, bb.z.z).normalized(),
	]
	var d: Vector2 = pb - pa
	for ax: Vector2 in axes:
		var ra: float = absf(ax.dot(Vector2(ba.x.x, ba.x.z))) * ha.x + absf(ax.dot(Vector2(ba.z.x, ba.z.z))) * ha.z
		var rb: float = absf(ax.dot(Vector2(bb.x.x, bb.x.z))) * hb.x + absf(ax.dot(Vector2(bb.z.x, bb.z.z))) * hb.z
		if absf(d.dot(ax)) >= (ra + rb):
			return false
	return true
