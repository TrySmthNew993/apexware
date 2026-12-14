extends SceneTree

## Comprehensive Verification Suite for Schwarzwald Autobahn Map (Autobahns, Forest, Villages),
## PBR Texture Factory, Terrain/Lake Integrity, Full 2.93 km Tunnel/Loop Obstruction Sweep,
## Ground Road Clearance, Ramp Gore Continuity, Forest & Village Integrity,
## Arcade NOS Physics, Volumetric Headlight Cones, and Remade JDM HUD.

const GameSettings = preload("res://scripts/game_settings.gd")
const PbrTextureFactoryScript = preload("res://scripts/pbr_texture_factory.gd")
const TokyoEnvScript = preload("res://scripts/tokyo_environment.gd")

var _failures: Array[String] = []


func _initialize() -> void:
	_run()


func _check(cond: bool, label: String) -> void:
	if cond:
		print("PASS: %s" % label)
	else:
		push_error("FAIL: %s" % label)
		_failures.append(label)


func _run() -> void:
	GameSettings.has_user_selection = false
	GameSettings.traffic_density = GameSettings.TrafficDensity.OFF

	# 1. PbrTextureFactory high-res seamless NoiseTexture2D checks
	var a_alb: NoiseTexture2D = PbrTextureFactoryScript.get_asphalt_albedo_detail()
	var a_nrm: NoiseTexture2D = PbrTextureFactoryScript.get_asphalt_normal_map()
	var g_nrm: NoiseTexture2D = PbrTextureFactoryScript.get_grass_normal_map()
	var r_nrm: NoiseTexture2D = PbrTextureFactoryScript.get_rock_normal_map()
	var s_nrm: NoiseTexture2D = PbrTextureFactoryScript.get_stone_masonry_normal()
	var w_nrm: NoiseTexture2D = PbrTextureFactoryScript.get_water_normal_map()
	var bark_nrm: NoiseTexture2D = PbrTextureFactoryScript.get_bark_normal_map()
	var roof_nrm: NoiseTexture2D = PbrTextureFactoryScript.get_roof_tile_normal_map()
	var fol_alb: NoiseTexture2D = PbrTextureFactoryScript.get_foliage_detail()
	_check(a_alb != null and a_alb.width >= 512 and a_alb.seamless, "PbrTextureFactory asphalt albedo >= 512px seamless")
	_check(a_nrm != null and a_nrm.as_normal_map and a_nrm.width >= 512, "PbrTextureFactory asphalt normal map >= 512px")
	_check(g_nrm != null and r_nrm != null and s_nrm != null and w_nrm != null, "PbrTextureFactory grass, rock, stone masonry & water normal maps valid")
	_check(bark_nrm != null and bark_nrm.as_normal_map and roof_nrm != null and roof_nrm.as_normal_map and fol_alb != null, "PbrTextureFactory bark, roof tile & foliage textures valid")

	# 1b. Shader bug-fix assertions (camera-relative fog + true tangent horizontal projection)
	var bldg_sh: Shader = load("res://shaders/fh4_building.gdshader") as Shader
	var terr_sh: Shader = load("res://shaders/fh4_terrain.gdshader") as Shader
	_check(
		bldg_sh != null and bldg_sh.code.contains("CAMERA_POSITION_WORLD") and bldg_sh.code.contains("dot(world_pos.xz, horiz_dir)"),
		"fh4_building.gdshader uses camera-relative fog and exact tangent projection (no swapped X/Z smearing)"
	)
	_check(
		terr_sh != null and terr_sh.code.contains("CAMERA_POSITION_WORLD"),
		"fh4_terrain.gdshader uses camera-relative distance fog"
	)

	# 2. Schwarzwald terrain height function checks (flat valley roads, depressed lakebed, tall hills)
	var valley_h: float = TokyoEnvScript.get_terrain_height(120.0, 0.0)
	var lake_h: float = TokyoEnvScript.get_terrain_height(420.0, 0.0)
	var hill_h: float = TokyoEnvScript.get_terrain_height(-850.0, -350.0)
	var east_shore_jump: float = absf(TokyoEnvScript.get_terrain_height(722.0, 0.0) - TokyoEnvScript.get_terrain_height(718.0, 0.0))
	_check(is_equal_approx(valley_h, -18.0), "Open-World valley floor strictly flat at Y=-18.0 (got %.2f)" % valley_h)
	_check(lake_h < -20.0, "Titisee alpine lakebed depressed below water surface (got %.2f)" % lake_h)
	_check(hill_h > 10.0, "Schwarzwald mountains rise cleanly outside valley (got %.2f)" % hill_h)
	_check(east_shore_jump < 1.5, "Titisee east lakeshore terrain is C1-continuous with zero cliff seam (jump=%.2fm)" % east_shore_jump)

	# 3. Load main.tscn and verify Schwarzwald Autobahn + Forest + Villages + HUD + VFX
	var packed: PackedScene = load("res://scenes/main.tscn") as PackedScene
	_check(packed != null, "Load res://scenes/main.tscn")
	if packed == null:
		quit(1)
		return

	var main_inst: Node = packed.instantiate()
	root.add_child(main_inst)
	for _i: int in range(30):
		await physics_frame

	var open_world: Node = main_inst.get_node_or_null("TokyoOpenWorld")
	var tokyo_env: Node = main_inst.get_node_or_null("TokyoEnvironment")
	var track: Node = main_inst.get_node_or_null("TrackShutoku")
	_check(open_world != null and tokyo_env != null and track != null, "main.tscn contains TokyoOpenWorld, TokyoEnvironment & TrackShutoku")

	var lake_node: MeshInstance3D = tokyo_env.find_child("TitiseeLake", true, false) as MeshInstance3D if tokyo_env != null else null
	_check(lake_node != null and lake_node.position.x - 230.0 >= 265.0, "TitiseeLake sits strictly east of seawall (west_edge=%.1f)" % (lake_node.position.x - 230.0 if lake_node != null else -1.0))

	var roads: Array = open_world.call("get_minimap_roads") as Array if open_world != null else []
	_check(roads.size() >= 14, "TokyoOpenWorld exposes >= 14 minimap Autobahn/road/ramp/plaza segments (got %d)" % roads.size())

	# 3b. Forest & Village content verification
	var tree_count: int = int(tokyo_env.call("get_forest_tree_count")) if (tokyo_env != null and tokyo_env.has_method("get_forest_tree_count")) else 0
	_check(tree_count >= 2500, "Dense Schwarzwald forest has >= 2500 multi-tier trees (got %d)" % tree_count)

	var village_count: int = int(open_world.call("get_village_building_count")) if (open_world != null and open_world.has_method("get_village_building_count")) else 0
	var village_col: StaticBody3D = open_world.find_child("VillageBuildingsCollider", true, false) as StaticBody3D if open_world != null else null
	var church_spire: Node = open_world.find_child("TanndorfChurchSpire", true, false) if open_world != null else null
	_check(village_count >= 55, "German villages have >= 55 individual Fachwerk houses & landmarks (got %d)" % village_count)
	_check(village_col != null and village_col.get_child_count() >= 55, "VillageBuildingsCollider has per-building solid colliders (got %d)" % (village_col.get_child_count() if village_col != null else 0))
	_check(church_spire != null, "Tanndorf Dorfkirche church tower & copper spire instantiated")

	# Verify ZERO trees overlap any village building footprint
	var tree_building_overlaps: int = 0
	if tokyo_env != null and open_world != null:
		var t_pts: Array = tokyo_env.call("get_tree_positions") as Array
		var fps: Array = open_world.call("get_building_footprints") as Array
		for tp_v: Variant in t_pts:
			var tp: Vector2 = tp_v as Vector2
			for fp_v: Variant in fps:
				var fp: Rect2 = fp_v as Rect2
				if fp.has_point(tp):
					tree_building_overlaps += 1
					break
	_check(tree_building_overlaps == 0, "Zero forest trees spawn inside village buildings (overlaps=%d)" % tree_building_overlaps)

	# 3c. District detection across Autobahns, Forest, Villages, Lake & Raststatte
	if open_world != null:
		_check(open_world.call("get_district_name", Vector3(2.6, 0.4, -200.0)) == "AUTOBAHN A81 SCHWARZWALD", "District detection: Autobahn A81 Schwarzwald")
		_check(open_world.call("get_district_name", Vector3(-360.0, 0.4, 0.0)) == "SCHWARZWALD BERGTUNNEL", "District detection: Schwarzwald Bergtunnel")
		_check(open_world.call("get_district_name", Vector3(-65.0, -17.5, 140.0)) == "AUTOBAHN RASTSTATTE", "District detection: Autobahn Raststatte")
		_check(open_world.call("get_district_name", Vector3(120.0, -17.5, 0.0)) == "TANNDORF & AUTOBAHN A5", "District detection: Tanndorf & Autobahn A5")
		_check(open_world.call("get_district_name", Vector3(235.0, -17.5, 0.0)) == "TITISEE UFERSTRASSE", "District detection: Titisee Uferstrasse")
		_check(open_world.call("get_district_name", Vector3(-260.0, -17.5, 0.0)) == "WALDKIRCH DORF", "District detection: Waldkirch Dorf")
		_check(open_world.call("get_district_name", Vector3(-510.0, -17.5, 0.0)) == "SCHWARZWALDHOCHSTRASSE", "District detection: Schwarzwaldhochstrasse")

	var hud: CanvasLayer = main_inst.get_node_or_null("GameHUD") as CanvasLayer
	_check(hud != null and hud.layer == 20, "GameHUD on layer == 20")
	var tacho: Control = hud.find_child("JdmTachometer", true, false) as Control if hud != null else null
	var minimap: Control = hud.find_child("TokyoMinimap", true, false) as Control if hud != null else null
	_check(tacho != null and minimap != null and minimap.clip_contents, "Remade HUD contains custom JdmTachometer & clipped TokyoMinimap")

	var car: VehicleBody3D = main_inst.get_node_or_null("PlayerCar") as VehicleBody3D
	var vfx: Node = car.get_node_or_null("CarVFX") if car != null else null
	_check(
		vfx != null and vfx.get_node_or_null("HeadlightConeL") != null and vfx.get_node_or_null("HeadlightConeR") != null,
		"CarVFX creates HeadlightConeL & HeadlightConeR volumetric cones"
	)
	_check(
		vfx != null and vfx.get_node_or_null("PlayerReflectionProbe") != null and vfx.get_node_or_null("PlayerImpactSparks") != null,
		"CarVFX creates PlayerReflectionProbe & PlayerImpactSparks"
	)

	var space: PhysicsDirectSpaceState3D = car.get_world_3d().direct_space_state

	# 4. FULL 2.93 KM ELEVATED AUTOBAHN A81 OBSTRUCTION SWEEP (Catches buildings/piers inside tunnels!)
	var loop_len: float = float(track.call("get_loop_length"))
	var autobahn_blocks: int = 0
	var autobahn_deck_holes: int = 0
	var sweep_d: float = 0.0
	while sweep_d < loop_len:
		var f0: Dictionary = track.call("sample_track_frame", sweep_d)
		var f1: Dictionary = track.call("sample_track_frame", sweep_d + 12.0)
		for lat: float in [-2.6, 2.6]:
			var p0: Vector3 = (f0["pos"] as Vector3) + (f0["right"] as Vector3) * lat + (f0["up"] as Vector3) * 1.35
			var p1: Vector3 = (f1["pos"] as Vector3) + (f1["right"] as Vector3) * lat + (f1["up"] as Vector3) * 1.35
			var fwd_q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(p0, p1, 1)
			var fwd_hit: Dictionary = space.intersect_ray(fwd_q)
			if not fwd_hit.is_empty():
				autobahn_blocks += 1
				push_error("Autobahn blocked at dist=%.1f pos=%s hit=%s" % [sweep_d, str(p0), str(fwd_hit.get("collider"))])
			var down_from: Vector3 = (f0["pos"] as Vector3) + (f0["right"] as Vector3) * lat + (f0["up"] as Vector3) * 1.2
			var down_to: Vector3 = (f0["pos"] as Vector3) + (f0["right"] as Vector3) * lat - (f0["up"] as Vector3) * 1.2
			var down_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(down_from, down_to, 1))
			if down_hit.is_empty():
				autobahn_deck_holes += 1
		sweep_d += 12.0
	_check(autobahn_blocks == 0, "Full 2.93 km Autobahn A81 & both Bergtunnels have ZERO solid obstructions (blocks=%d)" % autobahn_blocks)
	_check(autobahn_deck_holes == 0, "Full 2.93 km Autobahn A81 deck has ZERO physics holes (holes=%d)" % autobahn_deck_holes)

	# 5. GROUND ROAD OBSTRUCTION SWEEP (All 4 lanes of A5, village roads & Raststatte-Allee Z=140)
	var ground_blocks: int = 0
	for road_x: float in [-510.0, -180.0, 111.0, 120.0, 129.0, 235.0]:
		var z_cur: float = -580.0
		while z_cur < 560.0:
			var r_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(
				Vector3(road_x, -16.6, z_cur), Vector3(road_x, -16.6, z_cur + 20.0), 1
			))
			if not r_hit.is_empty():
				ground_blocks += 1
				push_error("Ground N-S road X=%.0f blocked near Z=%.0f by %s" % [road_x, z_cur, str(r_hit.get("collider"))])
			z_cur += 20.0
	for road_z: float in [-480.0, -180.0, 140.0, 480.0]:
		var x_cur: float = -490.0
		while x_cur < 210.0:
			var r_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(
				Vector3(x_cur, -16.6, road_z), Vector3(x_cur + 20.0, -16.6, road_z), 1
			))
			if not r_hit.is_empty():
				ground_blocks += 1
				push_error("Ground E-W road Z=%.0f blocked near X=%.0f by %s" % [road_z, x_cur, str(r_hit.get("collider"))])
			x_cur += 20.0
	_check(ground_blocks == 0, "All ground Autobahns, Raststatte-Allee & village roads have ZERO pier/building obstructions (blocks=%d)" % ground_blocks)

	# 5b. Verify ZERO ramp-wall encroachment into A81 East shoulder (X=7.75) & ZERO gantry posts inside ramp zone
	var a81_shoulder_hits: int = 0
	for z_probe: float in [-90.0, -45.0, -40.0, -35.0, 315.0, 320.0, 325.0, 370.0]:
		var s_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(
			Vector3(7.75, 0.55, z_probe - 2.0), Vector3(7.75, 0.55, z_probe + 2.0), 1
		))
		if not s_hit.is_empty():
			a81_shoulder_hits += 1
			push_error("A81 East shoulder X=7.75 encroached near Z=%.1f by %s" % [z_probe, str(s_hit.get("collider"))])
	_check(a81_shoulder_hits == 0, "Autobahn A81 East shoulder (X=7.75) has ZERO ramp-wall encroachment (hits=%d)" % a81_shoulder_hits)

	var bad_gantry_posts: int = 0
	var gantries_root: Node = track.find_child("ShutokuSignGantries", true, false)
	if gantries_root != null:
		for g_node: Node in gantries_root.get_children():
			var gn3: Node3D = g_node as Node3D
			var east_post: Vector3 = gn3.global_transform * Vector3(-8.45, 1.0, 0.0)
			if east_post.x > 6.0 and east_post.z > -95.0 and east_post.z < 375.0:
				bad_gantry_posts += 1
				push_error("Gantry post inside ramp corridor at %s" % str(east_post))
	_check(bad_gantry_posts == 0, "Zero Autobahn A81 gantry posts collide with ramp openings/decks (bad=%d)" % bad_gantry_posts)

	# 5c. Verify OpenWorldGroundBody collider top matches ROAD_Y (0cm tire sinkage on ground roads!)
	var a5_ground_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(120.0, -16.0, 0.0), Vector3(120.0, -20.0, 0.0), 1))
	var a5_road_y: float = float(open_world.get("ROAD_Y")) if "ROAD_Y" in open_world else -17.96
	var ground_hit_y: float = (a5_ground_hit["position"] as Vector3).y if not a5_ground_hit.is_empty() else -99.0
	_check(absf(ground_hit_y - a5_road_y) < 0.015, "Ground road physics surface flush with ROAD_Y (hit=%.3f road=%.3f)" % [ground_hit_y, a5_road_y])

	# 6. Verify flush Ausfahrt & Auffahrt ramp gore + deck continuity
	var gore_off_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(10.5, 4.0, -55.0), Vector3(10.5, -10.0, -55.0), 1))
	var ramp_off_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(58.0, 5.0, 26.0), Vector3(58.0, -25.0, 26.0), 1))
	var ramp_on_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(58.0, 5.0, 252.0), Vector3(58.0, -25.0, 252.0), 1))
	var gore_on_hit: Dictionary = space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(10.5, 4.0, 335.0), Vector3(10.5, -10.0, 335.0), 1))
	_check(not gore_off_hit.is_empty() and absf((gore_off_hit["position"] as Vector3).y) < 0.25, "Ausfahrt merge gore apron flush at Y=0.0 (hit_y=%.2f)" % ((gore_off_hit.get("position", Vector3(0, -99, 0)) as Vector3).y))
	_check(not ramp_off_hit.is_empty() and (ramp_off_hit["position"] as Vector3).y > -17.0, "Ausfahrt Tanndorf Off-Ramp has solid elevated deck (hit_y=%.2f)" % ((ramp_off_hit.get("position", Vector3(0, -99, 0)) as Vector3).y))
	_check(not ramp_on_hit.is_empty() and (ramp_on_hit["position"] as Vector3).y > -17.0, "Auffahrt A81 Nord On-Ramp has solid elevated deck (hit_y=%.2f)" % ((ramp_on_hit.get("position", Vector3(0, -99, 0)) as Vector3).y))
	_check(not gore_on_hit.is_empty() and absf((gore_on_hit["position"] as Vector3).y) < 0.25, "Auffahrt merge gore apron flush at Y=0.0 (hit_y=%.2f)" % ((gore_on_hit.get("position", Vector3(0, -99, 0)) as Vector3).y))

	# 6b. Dynamic high-speed physics seam test: drive car onto Auffahrt A81 Nord at 140 km/h across Z=184 ground-to-ramp joint
	var seam_xf: Transform3D = Transform3D(Basis.IDENTITY, Vector3(103.2, a5_road_y + 0.42, 168.0))
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, seam_xf)
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0.0, 0.0, 38.0))
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	car.global_transform = seam_xf
	car.linear_velocity = Vector3(0.0, 0.0, 38.0)
	var seam_snag: bool = false
	for _s: int in range(36):
		await physics_frame
		if car.global_position.z >= 180.0 and car.global_position.z <= 192.0:
			if car.linear_velocity.z < 28.0 or absf(car.linear_velocity.y) > 3.0:
				seam_snag = true
	_check(not seam_snag and car.global_position.z > 190.0, "Car smoothly enters Auffahrt A81 Nord across Z=184 seam at 135+ km/h with zero snag")

	# 7. Verify solid ground collision at Autobahn Raststatte (Y = -18.0) & Wrong Way hidden
	var fest_xf: Transform3D = Transform3D(Basis(Vector3.UP, PI), Vector3(-65.0, -17.3, 140.0))
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, fest_xf)
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0.0, 0.0, -25.0))
	PhysicsServer3D.body_set_state(car.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	car.global_transform = fest_xf
	car.linear_velocity = Vector3(0.0, 0.0, -25.0)
	for _i: int in range(60):
		await physics_frame
	_check(car.global_position.y > -18.3 and car.global_position.y < -16.8, "Car drives solidly on Autobahn Raststatte ground (y=%.2f)" % car.global_position.y)
	var ww_lbl: Label = hud.get("_wrong_way_label") as Label if hud != null else null
	_check(ww_lbl != null and not ww_lbl.visible, "Wrong-way warning stays hidden while free-roaming Open-World Schwarzwald")

	# 8. Verify Arcade NOS boost drains charge & activates is_nos_active
	car.set("nos_charge", 1.0)
	var nos_start_v: float = car.linear_velocity.length()
	Input.action_press("throttle", 1.0)
	Input.action_press("nitrous_boost", 1.0)
	var saw_nos: bool = false
	for _i: int in range(45):
		await physics_frame
		if bool(car.get("is_nos_active")):
			saw_nos = true
	Input.action_release("nitrous_boost")
	Input.action_release("throttle")
	var nos_after: float = float(car.get("nos_charge"))
	_check(saw_nos and nos_after < 0.95 and car.linear_velocity.length() > nos_start_v, "Arcade NOS boost activates, drains charge (%.2f), and accelerates car" % nos_after)

	if _failures.is_empty():
		print("=== OPEN WORLD VERIFICATION COMPLETE (ALL CHECKS PASSED) ===")
		quit(0)
	else:
		push_error("=== OPEN WORLD VERIFICATION FAILED (%d checks) ===" % _failures.size())
		quit(1)
