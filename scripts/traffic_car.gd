extends RigidBody3D
class_name TrafficCar

## Procedural Japanese highway AI vehicle (RigidBody3D + Jolt velocity servo).
## Supports 5 JDM archetypes with zero external assets, IDM adaptive cruise,
## safe overtaking with 1.2s amber blinker lead-in, fast-lane yielding to the player,
## and physical collision deflection with GPUParticles3D sparks + smooth recovery.

enum Archetype {
	SEDAN = 0,
	KEI_VAN = 1,
	COUPE = 2,
	SUV_90S = 3,
	BOX_TRUCK = 4,
}

enum AIState {
	CRUISE = 0,
	SIGNALING = 1,
	CHANGING_LANE = 2,
	DEFLECTED = 3,
	RECOVERING = 4,
}

const SIGNAL_LEAD_TIME: float = 1.20
const LANE_CHANGE_DURATION: float = 1.80
const DEFLECT_DURATION: float = 1.10
const RECOVERY_DURATION: float = 0.80
const BLINKER_FREQ_HZ: float = 2.5

const ARCHETYPE_SPECS: Dictionary = {
	Archetype.SEDAN: {
		"dims": Vector3(1.76, 1.42, 4.65),
		"mass": 1480.0,
		"min_kmh": 85.0,
		"max_kmh": 102.0,
		"pref_lane": -1,
	},
	Archetype.KEI_VAN: {
		"dims": Vector3(1.48, 1.86, 3.40),
		"mass": 1400.0,
		"min_kmh": 75.0,
		"max_kmh": 88.0,
		"pref_lane": 0,
	},
	Archetype.COUPE: {
		"dims": Vector3(1.78, 1.28, 4.42),
		"mass": 1420.0,
		"min_kmh": 96.0,
		"max_kmh": 115.0,
		"pref_lane": 1,
	},
	Archetype.SUV_90S: {
		"dims": Vector3(1.84, 1.88, 4.70),
		"mass": 2150.0,
		"min_kmh": 82.0,
		"max_kmh": 96.0,
		"pref_lane": -1,
	},
	Archetype.BOX_TRUCK: {
		"dims": Vector3(2.15, 2.85, 6.40),
		"mass": 3500.0,
		"min_kmh": 75.0,
		"max_kmh": 86.0,
		"pref_lane": 0,
	},
}

# Public contract properties for TrafficManager & verification tests.
var archetype: int = Archetype.SEDAN
var current_lane: int = 0
var target_lane: int = 0
var track_dist: float = 0.0
var current_speed_ms: float = 25.0
var desired_speed_ms: float = 25.0
var is_braking: bool = false
var blinker_state: int = 0 # 0=OFF, -1=LEFT, 1=RIGHT
var blinker_timer: float = 0.0
var is_yielding: bool = false
var is_active: bool = false
var is_network_replica: bool = false
var pool_index: int = -1
var dimensions: Vector3 = Vector3(1.76, 1.42, 4.65)
var preferred_lane: int = -1

var _net_target_pos: Vector3 = Vector3.ZERO
var _net_target_rot: Quaternion = Quaternion.IDENTITY
var _net_target_vel: Vector3 = Vector3.ZERO
var _net_age: float = 0.0
var _net_has_snapshot: bool = false

var _track: TrackShutoku = null
var _manager: Node = null
var _ai_state: int = AIState.CRUISE
var _current_lat_offset: float = -2.6
var _lane_start_lat: float = -2.6
var _lane_target_lat: float = -2.6
var _lane_change_progress: float = 0.0
var _lane_change_cooldown: float = 0.0
var _deflect_timer: float = 0.0
var _recovery_timer: float = 0.0
var _recovery_start_lat: float = -2.6
var _pre_step_vel: Vector3 = Vector3.ZERO
var _spark_cooldown: float = 0.0
var _yield_ack_timer: float = 0.0
var _blink_phase: float = 0.0
var _brake_blend: float = 0.0
var _paint_color: Color = Color(0.88, 0.88, 0.86, 1.0)

var _collider: CollisionShape3D = null
var _visual_root: Node3D = null
var _forward_ray: RayCast3D = null
var _headlight_omni: OmniLight3D = null
var _spark_particles: GPUParticles3D = null
var _taillight_mat: StandardMaterial3D = null
var _blinker_left_mat: StandardMaterial3D = null
var _blinker_right_mat: StandardMaterial3D = null


func _ready() -> void:
	_setup_physics_body()
	_ensure_child_nodes()
	configure_archetype(archetype, _paint_color)
	deactivate()


func setup_refs(track: TrackShutoku, manager: Node) -> void:
	_track = track
	_manager = manager


func _setup_physics_body() -> void:
	collision_layer = 0
	collision_mask = 0
	gravity_scale = 0.0
	can_sleep = false
	continuous_cd = true
	contact_monitor = true
	max_contacts_reported = 4
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.25

	var phys_mat: PhysicsMaterial = PhysicsMaterial.new()
	phys_mat.friction = 0.25
	phys_mat.bounce = 0.12
	physics_material_override = phys_mat

	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)


func _ensure_child_nodes() -> void:
	if _collider == null:
		_collider = CollisionShape3D.new()
		_collider.name = "BoxCollider"
		add_child(_collider)

	if _visual_root == null:
		_visual_root = Node3D.new()
		_visual_root.name = "ProceduralVisuals"
		add_child(_visual_root)

	if _forward_ray == null:
		_forward_ray = RayCast3D.new()
		_forward_ray.name = "ForwardRadarRay"
		_forward_ray.enabled = true
		_forward_ray.collide_with_areas = false
		_forward_ray.collide_with_bodies = true
		_forward_ray.collision_mask = 6 # Player_Vehicle | Traffic_Vehicles
		_forward_ray.hit_from_inside = false
		_forward_ray.add_exception(self)
		add_child(_forward_ray)

	if _headlight_omni == null:
		_headlight_omni = OmniLight3D.new()
		_headlight_omni.name = "HeadlightOmni"
		_headlight_omni.light_color = Color(1.0, 0.92, 0.78, 1.0)
		_headlight_omni.light_energy = 1.45
		_headlight_omni.omni_range = 16.0
		_headlight_omni.omni_attenuation = 1.4
		_headlight_omni.shadow_enabled = false
		_headlight_omni.distance_fade_enabled = true
		_headlight_omni.distance_fade_begin = 95.0
		_headlight_omni.distance_fade_length = 30.0
		add_child(_headlight_omni)

	if _spark_particles == null:
		_spark_particles = _build_spark_particles()
		add_child(_spark_particles)


func _build_spark_particles() -> GPUParticles3D:
	var p: GPUParticles3D = GPUParticles3D.new()
	p.name = "ImpactSparks"
	p.one_shot = true
	p.emitting = false
	p.amount = 28
	p.lifetime = 0.36
	p.explosiveness = 0.92
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var pmat: ParticleProcessMaterial = ParticleProcessMaterial.new()
	pmat.direction = Vector3(0.0, 0.45, -0.3)
	pmat.spread = 85.0
	pmat.initial_velocity_min = 4.5
	pmat.initial_velocity_max = 12.5
	pmat.gravity = Vector3(0.0, -14.0, 0.0)
	pmat.scale_min = 0.6
	pmat.scale_max = 1.4
	pmat.color = Color(1.0, 0.72, 0.22, 1.0)
	p.process_material = pmat

	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = Vector3(0.04, 0.04, 0.14)
	var mesh_mat: StandardMaterial3D = StandardMaterial3D.new()
	mesh_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh_mat.albedo_color = Color(1.0, 0.85, 0.38, 1.0)
	mesh_mat.emission_enabled = true
	mesh_mat.emission = Color(1.0, 0.65, 0.15, 1.0)
	mesh_mat.emission_energy_multiplier = 4.5
	mesh.material = mesh_mat
	p.draw_pass_1 = mesh
	return p


func configure_archetype(arch_id: int, paint_color: Color) -> void:
	archetype = clampi(arch_id, Archetype.SEDAN, Archetype.BOX_TRUCK)
	_paint_color = paint_color
	var spec: Dictionary = ARCHETYPE_SPECS[archetype]
	dimensions = spec["dims"] as Vector3
	mass = float(spec["mass"])
	preferred_lane = int(spec["pref_lane"])
	var min_s: float = float(spec["min_kmh"]) / 3.6
	var max_s: float = float(spec["max_kmh"]) / 3.6
	desired_speed_ms = lerpf(min_s, max_s, 0.5)

	if not is_inside_tree():
		return

	_ensure_child_nodes()

	var box_shape: BoxShape3D = BoxShape3D.new()
	var col_h: float = maxf(dimensions.y - 0.12, 0.5)
	box_shape.size = Vector3(dimensions.x, col_h, dimensions.z)
	_collider.shape = box_shape
	_collider.position = Vector3(0.0, 0.12 + col_h * 0.5, 0.0)

	_forward_ray.position = Vector3(0.0, minf(0.75, dimensions.y * 0.45), dimensions.z * 0.5 + 0.08)
	_forward_ray.target_position = Vector3(0.0, 0.0, 95.0)
	_headlight_omni.position = Vector3(0.0, 0.58, dimensions.z * 0.5 + 0.65)

	_rebuild_procedural_meshes()


func _rebuild_procedural_meshes() -> void:
	for child: Node in _visual_root.get_children():
		child.queue_free()

	var w: float = dimensions.x
	var h: float = dimensions.y
	var l: float = dimensions.z

	var paint_mat: StandardMaterial3D = StandardMaterial3D.new()
	paint_mat.albedo_color = _paint_color
	paint_mat.metallic = 0.28
	paint_mat.roughness = 0.34
	paint_mat.clearcoat_enabled = true
	paint_mat.clearcoat = 0.45
	paint_mat.clearcoat_roughness = 0.18

	var glass_mat: StandardMaterial3D = StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.03, 0.035, 0.05, 1.0)
	glass_mat.metallic = 0.15
	glass_mat.roughness = 0.06

	var trim_mat: StandardMaterial3D = StandardMaterial3D.new()
	trim_mat.albedo_color = Color(0.08, 0.085, 0.095, 1.0)
	trim_mat.roughness = 0.65

	var cargo_mat: StandardMaterial3D = StandardMaterial3D.new()
	cargo_mat.albedo_color = Color(0.84, 0.85, 0.87, 1.0)
	cargo_mat.metallic = 0.25
	cargo_mat.roughness = 0.42

	var tire_mat: StandardMaterial3D = StandardMaterial3D.new()
	tire_mat.albedo_color = Color(0.05, 0.05, 0.055, 1.0)
	tire_mat.roughness = 0.85

	var rim_mat: StandardMaterial3D = StandardMaterial3D.new()
	rim_mat.albedo_color = Color(0.68, 0.70, 0.74, 1.0)
	rim_mat.metallic = 0.82
	rim_mat.roughness = 0.28

	var headlight_mat: StandardMaterial3D = StandardMaterial3D.new()
	headlight_mat.albedo_color = Color(1.0, 0.96, 0.86, 1.0)
	headlight_mat.emission_enabled = true
	headlight_mat.emission = Color(1.0, 0.94, 0.78, 1.0)
	headlight_mat.emission_energy_multiplier = 3.2

	_taillight_mat = StandardMaterial3D.new()
	_taillight_mat.albedo_color = Color(0.75, 0.06, 0.04, 1.0)
	_taillight_mat.emission_enabled = true
	_taillight_mat.emission = Color(1.0, 0.08, 0.04, 1.0)
	_taillight_mat.emission_energy_multiplier = 1.3

	_blinker_left_mat = StandardMaterial3D.new()
	_blinker_left_mat.albedo_color = Color(0.45, 0.22, 0.02, 1.0)
	_blinker_left_mat.emission_enabled = true
	_blinker_left_mat.emission = Color(1.0, 0.55, 0.05, 1.0)
	_blinker_left_mat.emission_energy_multiplier = 0.0

	_blinker_right_mat = StandardMaterial3D.new()
	_blinker_right_mat.albedo_color = Color(0.45, 0.22, 0.02, 1.0)
	_blinker_right_mat.emission_enabled = true
	_blinker_right_mat.emission = Color(1.0, 0.55, 0.05, 1.0)
	_blinker_right_mat.emission_energy_multiplier = 0.0

	# Silhouette body + tinted greenhouse per archetype.
	match archetype:
		Archetype.KEI_VAN:
			_add_box("BodyMain", Vector3(w * 0.96, h * 0.44, l * 0.96), Vector3(0.0, 0.20 + h * 0.22, 0.0), paint_mat)
			_add_box("CabinBox", Vector3(w * 0.90, h * 0.44, l * 0.88), Vector3(0.0, 0.20 + h * 0.64, -l * 0.02), paint_mat)
			_add_box("Windows", Vector3(w * 0.915, h * 0.30, l * 0.80), Vector3(0.0, 0.20 + h * 0.62, 0.01), glass_mat)
			_add_box("BumperF", Vector3(w * 0.98, 0.16, 0.16), Vector3(0.0, 0.24, l * 0.48), trim_mat)
			_add_box("BumperR", Vector3(w * 0.98, 0.16, 0.16), Vector3(0.0, 0.24, -l * 0.48), trim_mat)
		Archetype.COUPE:
			_add_box("BodyLow", Vector3(w * 0.98, h * 0.46, l * 0.98), Vector3(0.0, 0.18 + h * 0.23, 0.0), paint_mat)
			_add_box("CabinFastback", Vector3(w * 0.80, h * 0.36, l * 0.46), Vector3(0.0, 0.18 + h * 0.61, -l * 0.05), glass_mat)
			_add_box("RoofCap", Vector3(w * 0.74, 0.08, l * 0.30), Vector3(0.0, 0.18 + h * 0.80, -l * 0.04), paint_mat)
			_add_box("RearWing", Vector3(w * 0.90, 0.05, 0.20), Vector3(0.0, 0.18 + h * 0.56, -l * 0.45), paint_mat)
			_add_box("Splitter", Vector3(w * 0.99, 0.09, 0.22), Vector3(0.0, 0.19, l * 0.47), trim_mat)
		Archetype.SUV_90S:
			_add_box("BodyLower", Vector3(w * 0.97, h * 0.42, l * 0.96), Vector3(0.0, 0.24 + h * 0.21, 0.0), paint_mat)
			_add_box("BodyUpper", Vector3(w * 0.88, h * 0.40, l * 0.66), Vector3(0.0, 0.24 + h * 0.60, -l * 0.12), paint_mat)
			_add_box("Windows", Vector3(w * 0.90, h * 0.31, l * 0.60), Vector3(0.0, 0.24 + h * 0.60, -l * 0.10), glass_mat)
			_add_box("RoofRackL", Vector3(0.06, 0.06, l * 0.46), Vector3(w * 0.34, h * 0.97, -l * 0.14), trim_mat)
			_add_box("RoofRackR", Vector3(0.06, 0.06, l * 0.46), Vector3(-w * 0.34, h * 0.97, -l * 0.14), trim_mat)
			_add_box("SpareWheel", Vector3(0.62, 0.62, 0.22), Vector3(0.0, h * 0.48, -l * 0.49), tire_mat)
			_add_box("BumperF", Vector3(w * 0.99, 0.18, 0.18), Vector3(0.0, 0.28, l * 0.48), trim_mat)
		Archetype.BOX_TRUCK:
			_add_box("ChassisRail", Vector3(w * 0.82, 0.24, l * 0.95), Vector3(0.0, 0.36, 0.0), trim_mat)
			_add_box("TruckCab", Vector3(w * 0.92, h * 0.64, l * 0.25), Vector3(0.0, 0.36 + h * 0.32, l * 0.36), paint_mat)
			_add_box("CabWindshield", Vector3(w * 0.86, h * 0.26, 0.14), Vector3(0.0, 0.36 + h * 0.44, l * 0.485), glass_mat)
			_add_box("CargoBox", Vector3(w * 0.99, h * 0.78, l * 0.71), Vector3(0.0, 0.48 + h * 0.39, -l * 0.13), cargo_mat)
			_add_box("CargoTrimTop", Vector3(w * 1.00, 0.08, l * 0.72), Vector3(0.0, 0.48 + h * 0.77, -l * 0.13), trim_mat)
			_add_box("RearGuard", Vector3(w * 0.92, 0.14, 0.14), Vector3(0.0, 0.34, -l * 0.49), trim_mat)
		_: # Archetype.SEDAN
			_add_box("BodyLower", Vector3(w * 0.97, h * 0.46, l * 0.98), Vector3(0.0, 0.18 + h * 0.23, 0.0), paint_mat)
			_add_box("Cabin", Vector3(w * 0.84, h * 0.38, l * 0.50), Vector3(0.0, 0.18 + h * 0.62, -l * 0.03), glass_mat)
			_add_box("Roof", Vector3(w * 0.78, 0.07, l * 0.34), Vector3(0.0, 0.18 + h * 0.80, -l * 0.04), paint_mat)
			_add_box("BumperF", Vector3(w * 0.98, 0.14, 0.15), Vector3(0.0, 0.22, l * 0.49), trim_mat)
			_add_box("BumperR", Vector3(w * 0.98, 0.14, 0.15), Vector3(0.0, 0.22, -l * 0.49), trim_mat)

	# 4 procedural wheels.
	var wheel_r: float = 0.38 if archetype == Archetype.BOX_TRUCK else (0.35 if archetype == Archetype.SUV_90S else 0.30)
	var wheel_w: float = 0.22
	var wx: float = w * 0.46
	var wz_f: float = l * 0.31
	var wz_r: float = -l * 0.31
	for wp: Vector3 in [
		Vector3(wx, wheel_r, wz_f),
		Vector3(-wx, wheel_r, wz_f),
		Vector3(wx, wheel_r, wz_r),
		Vector3(-wx, wheel_r, wz_r),
	]:
		_add_wheel(wp, wheel_r, wheel_w, tire_mat, rim_mat)

	# Front headlights, rear taillights, and corner amber turn signals.
	var hl_y: float = 0.52 if archetype != Archetype.BOX_TRUCK else 0.72
	var tl_y: float = 0.56 if archetype != Archetype.BOX_TRUCK else 0.68
	var light_x: float = w * 0.34
	_add_box("HeadlightL", Vector3(0.28, 0.12, 0.06), Vector3(light_x, hl_y, l * 0.495), headlight_mat)
	_add_box("HeadlightR", Vector3(0.28, 0.12, 0.06), Vector3(-light_x, hl_y, l * 0.495), headlight_mat)
	_add_box("TaillightL", Vector3(0.32, 0.13, 0.06), Vector3(light_x, tl_y, -l * 0.495), _taillight_mat)
	_add_box("TaillightR", Vector3(0.32, 0.13, 0.06), Vector3(-light_x, tl_y, -l * 0.495), _taillight_mat)

	var sig_x: float = w * 0.45
	_add_box("BlinkerFL", Vector3(0.12, 0.11, 0.12), Vector3(sig_x, hl_y, l * 0.485), _blinker_left_mat)
	_add_box("BlinkerRL", Vector3(0.12, 0.11, 0.12), Vector3(sig_x, tl_y, -l * 0.485), _blinker_left_mat)
	_add_box("BlinkerFR", Vector3(0.12, 0.11, 0.12), Vector3(-sig_x, hl_y, l * 0.485), _blinker_right_mat)
	_add_box("BlinkerRR", Vector3(0.12, 0.11, 0.12), Vector3(-sig_x, tl_y, -l * 0.485), _blinker_right_mat)


func _add_box(node_name: String, box_size: Vector3, pos: Vector3, mat: Material) -> void:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = node_name
	var bm: BoxMesh = BoxMesh.new()
	bm.size = box_size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_visual_root.add_child(mi)


func _add_wheel(pos: Vector3, radius: float, width: float, tire_mat: Material, rim_mat: Material) -> void:
	var tire: MeshInstance3D = MeshInstance3D.new()
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = width
	cyl.radial_segments = 14
	tire.mesh = cyl
	tire.material_override = tire_mat
	tire.position = pos
	tire.rotation_degrees = Vector3(0.0, 0.0, 90.0)
	tire.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_visual_root.add_child(tire)

	var rim: MeshInstance3D = MeshInstance3D.new()
	var rcyl: CylinderMesh = CylinderMesh.new()
	rcyl.top_radius = radius * 0.60
	rcyl.bottom_radius = radius * 0.60
	rcyl.height = width + 0.02
	rcyl.radial_segments = 10
	rim.mesh = rcyl
	rim.material_override = rim_mat
	rim.position = pos
	rim.rotation_degrees = Vector3(0.0, 0.0, 90.0)
	rim.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_visual_root.add_child(rim)


func activate_at(dist: float, lane: int, speed_ms: float) -> void:
	_ensure_child_nodes()
	var spec: Dictionary = ARCHETYPE_SPECS[archetype]
	var min_s: float = float(spec["min_kmh"]) / 3.6
	var max_s: float = float(spec["max_kmh"]) / 3.6

	current_lane = clampi(lane, 0, TrackShutoku.LANE_COUNT - 1)
	target_lane = current_lane
	track_dist = _track.wrap_track_distance(dist) if _track != null else dist
	desired_speed_ms = clampf(speed_ms, min_s, max_s)
	current_speed_ms = desired_speed_ms
	_current_lat_offset = TrackShutoku.LANE_LATERAL_OFFSETS[current_lane]
	_lane_start_lat = _current_lat_offset
	_lane_target_lat = _current_lat_offset
	_lane_change_progress = 0.0
	_lane_change_cooldown = 1.5
	_deflect_timer = 0.0
	_recovery_timer = 0.0
	_spark_cooldown = 0.0
	_ai_state = AIState.CRUISE
	is_braking = false
	blinker_state = 0
	blinker_timer = 0.0
	is_yielding = false
	is_active = true

	visible = true
	process_mode = Node.PROCESS_MODE_INHERIT
	collision_layer = 4 # Traffic_Vehicles
	collision_mask = 6  # Player_Vehicle | Traffic_Vehicles
	gravity_scale = 0.0

	if _track != null:
		var xform: Transform3D = _get_lateral_track_transform(track_dist, _current_lat_offset)
		global_transform = xform
		var init_vel: Vector3 = xform.basis.z * current_speed_ms
		_pre_step_vel = init_vel
		linear_velocity = init_vel
		angular_velocity = Vector3.ZERO
		if is_inside_tree():
			PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xform)
			PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, init_vel)
			PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)


func deactivate() -> void:
	is_active = false
	is_braking = false
	blinker_state = 0
	blinker_timer = 0.0
	is_yielding = false
	_ai_state = AIState.CRUISE
	visible = false
	collision_layer = 0
	collision_mask = 0
	gravity_scale = 0.0
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	process_mode = Node.PROCESS_MODE_DISABLED


func get_current_lateral_offset() -> float:
	return _current_lat_offset


func is_deflected() -> bool:
	return _ai_state == AIState.DEFLECTED


func set_network_replica_mode(enabled: bool) -> void:
	is_network_replica = enabled
	_net_has_snapshot = false
	_net_age = 0.0
	if _forward_ray != null:
		_forward_ray.enabled = not enabled


func apply_network_snapshot(
	arch: int,
	paint_color: Color,
	pos: Vector3,
	rot: Quaternion,
	vel: Vector3,
	braking: bool,
	blinker: int,
	deflected: bool
) -> void:
	if arch != archetype or not _paint_color.is_equal_approx(paint_color):
		configure_archetype(arch, paint_color)

	if not is_active:
		is_active = true
		visible = true
		process_mode = Node.PROCESS_MODE_INHERIT
		collision_layer = 4
		collision_mask = 6
		gravity_scale = 0.0
		_net_has_snapshot = false

	_net_target_pos = pos
	_net_target_rot = rot.normalized()
	_net_target_vel = vel
	_net_age = 0.0
	is_braking = braking
	blinker_state = blinker
	current_speed_ms = vel.length()
	_ai_state = AIState.DEFLECTED if deflected else AIState.CRUISE

	if not _net_has_snapshot:
		_net_has_snapshot = true
		global_transform = Transform3D(Basis(_net_target_rot), _net_target_pos)
		linear_velocity = vel
		angular_velocity = Vector3.ZERO


func apply_remote_collision(impulse_vel: Vector3, hit_world_pos: Vector3) -> void:
	if not is_active or is_network_replica:
		return
	if _spark_particles != null and _spark_cooldown <= 0.0:
		var local_spark: Vector3 = to_local(hit_world_pos)
		local_spark.x = clampf(local_spark.x, -dimensions.x * 0.55, dimensions.x * 0.55)
		local_spark.y = clampf(local_spark.y, 0.35, dimensions.y * 0.75)
		local_spark.z = clampf(local_spark.z, -dimensions.z * 0.55, dimensions.z * 0.55)
		_spark_particles.position = local_spark
		_spark_particles.restart()
		_spark_particles.emitting = true
		_spark_cooldown = 0.25

	if _ai_state != AIState.DEFLECTED:
		_ai_state = AIState.DEFLECTED
		collision_mask = 7
		gravity_scale = 1.0
		blinker_state = 0
		blinker_timer = 0.0
		is_yielding = false
	_deflect_timer = DEFLECT_DURATION
	linear_velocity = linear_velocity.lerp(impulse_vel, 0.55)
	linear_velocity.y = clampf(linear_velocity.y, -4.0, 2.5)


func _get_lateral_track_transform(dist: float, lat_from_center: float) -> Transform3D:
	var extra: float = lat_from_center - TrackShutoku.LANE_LATERAL_OFFSETS[0]
	return _track.get_lane_transform(dist, 0, extra, 0.0)


func _physics_process(delta: float) -> void:
	if not is_active or delta <= 0.0 or _track == null:
		return

	_lane_change_cooldown = maxf(0.0, _lane_change_cooldown - delta)
	_spark_cooldown = maxf(0.0, _spark_cooldown - delta)

	if is_network_replica:
		_net_age += delta
		var target_pos: Vector3 = _net_target_pos + _net_target_vel * minf(_net_age, 0.14)
		var pos_err: Vector3 = target_pos - global_position
		if pos_err.length() > 16.0:
			global_transform = Transform3D(Basis(_net_target_rot), target_pos)
			linear_velocity = _net_target_vel
			angular_velocity = Vector3.ZERO
		else:
			var corr: Vector3 = pos_err * 10.0
			if corr.length() > 16.0:
				corr = corr.normalized() * 16.0
			linear_velocity = _net_target_vel + corr
			var q_curr: Quaternion = global_transform.basis.get_rotation_quaternion()
			var q_err: Quaternion = (_net_target_rot * q_curr.inverse()).normalized()
			if q_err.w < 0.0:
				q_err = -q_err
			var q_vec: Vector3 = Vector3(q_err.x, q_err.y, q_err.z)
			var v_len: float = q_vec.length()
			if v_len > 0.0001:
				var ang: float = 2.0 * atan2(v_len, q_err.w)
				angular_velocity = (q_vec / v_len) * (ang * 12.0)
			else:
				angular_velocity = Vector3.ZERO

		var proj_rep: Dictionary = _track.project_world_position_to_track(global_position)
		if not proj_rep.is_empty():
			track_dist = float(proj_rep["dist"])
			_current_lat_offset = float(proj_rep["lateral_offset"])
		_update_light_visuals(delta)
		return

	if _ai_state == AIState.DEFLECTED:
		_process_deflected(delta)
		_pre_step_vel = linear_velocity
		_update_light_visuals(delta)
		return

	_update_idm_speed(delta)
	_update_lane_state_machine(delta)

	track_dist = _track.wrap_track_distance(track_dist + current_speed_ms * delta)
	var target_xform: Transform3D = _get_lateral_track_transform(track_dist, _current_lat_offset)

	# Subtle steering yaw during lateral lane interpolation.
	if _ai_state == AIState.CHANGING_LANE:
		var yaw_dir: float = -1.0 if target_lane > current_lane else 1.0
		var yaw_rad: float = yaw_dir * deg_to_rad(4.0) * sin(PI * clampf(_lane_change_progress, 0.0, 1.0))
		target_xform.basis = target_xform.basis * Basis(Vector3.UP, yaw_rad)

	# Velocity-driven Jolt RigidBody3D servo (never global_transform teleporting or freeze=true).
	var fwd: Vector3 = target_xform.basis.z
	var desired_fwd_vel: Vector3 = fwd * current_speed_ms
	var pos_err: Vector3 = target_xform.origin - global_position - desired_fwd_vel * delta
	var correction_vel: Vector3 = pos_err * 9.0
	# Limit vertical & lateral correction impulse speed for smooth elevation/banking tracking.
	if correction_vel.length() > 12.0:
		correction_vel = correction_vel.normalized() * 12.0
	linear_velocity = desired_fwd_vel + correction_vel

	var q_target: Quaternion = target_xform.basis.get_rotation_quaternion()
	var q_curr: Quaternion = global_transform.basis.get_rotation_quaternion()
	var q_err: Quaternion = (q_target * q_curr.inverse()).normalized()
	if q_err.w < 0.0:
		q_err = -q_err
	var q_vec: Vector3 = Vector3(q_err.x, q_err.y, q_err.z)
	var vec_len: float = q_vec.length()
	if vec_len > 0.0001:
		var angle: float = 2.0 * atan2(vec_len, q_err.w)
		angular_velocity = (q_vec / vec_len) * (angle * 12.0)
	else:
		angular_velocity = Vector3.ZERO

	_pre_step_vel = linear_velocity
	_update_light_visuals(delta)


func _update_idm_speed(delta: float) -> void:
	var best_gap: float = 999.0
	var lead_speed: float = desired_speed_ms

	# 1. Manager spatial query along current/target lane corridor.
	if _manager != null and _manager.has_method("get_lead_vehicle_info"):
		var lane_check: int = target_lane if _ai_state == AIState.CHANGING_LANE else current_lane
		var info: Dictionary = _manager.call("get_lead_vehicle_info", self, lane_check)
		if not info.is_empty():
			best_gap = float(info["gap"])
			lead_speed = float(info["speed"])

	# 2. Forward RayCast3D check against Traffic_Vehicles | Player_Vehicle.
	if _forward_ray != null:
		_forward_ray.force_raycast_update()
		if _forward_ray.is_colliding():
			var collider: Object = _forward_ray.get_collider()
			var hit_pt: Vector3 = _forward_ray.get_collision_point()
			var ray_origin: Vector3 = _forward_ray.global_position
			var ray_gap: float = maxf(0.2, ray_origin.distance_to(hit_pt))
			var hit_speed: float = current_speed_ms
			if collider is TrafficCar:
				hit_speed = (collider as TrafficCar).current_speed_ms
			elif collider is RigidBody3D:
				var rb: RigidBody3D = collider as RigidBody3D
				hit_speed = maxf(0.0, rb.linear_velocity.dot(global_transform.basis.z))
			if ray_gap < best_gap:
				best_gap = ray_gap
				lead_speed = hit_speed

	# IDM (Intelligent Driver Model) acceleration.
	var a_max: float = 2.4
	var b_comf: float = 3.2
	var s0: float = 4.0
	var time_headway: float = 1.45
	var v_target: float = maxf(desired_speed_ms, 1.0)
	var free_term: float = pow(current_speed_ms / v_target, 4.0)
	var interact_term: float = 0.0
	if best_gap < 110.0:
		var dv: float = current_speed_ms - lead_speed
		var s_star: float = s0 + maxf(0.0, current_speed_ms * time_headway + (current_speed_ms * dv) / (2.0 * sqrt(a_max * b_comf)))
		interact_term = pow(s_star / maxf(best_gap, 0.35), 2.0)

	var accel: float = clampf(a_max * (1.0 - free_term - interact_term), -8.5, 2.4)
	if best_gap < 6.0 and current_speed_ms > lead_speed:
		accel = minf(accel, -5.5)

	current_speed_ms = clampf(current_speed_ms + accel * delta, 0.0, desired_speed_ms * 1.15)
	is_braking = accel < -0.7 or (best_gap < 14.0 and current_speed_ms > lead_speed + 2.0)


func _update_lane_state_machine(delta: float) -> void:
	match _ai_state:
		AIState.RECOVERING:
			_recovery_timer -= delta
			var t: float = 1.0 - clampf(_recovery_timer / RECOVERY_DURATION, 0.0, 1.0)
			var target_lat: float = TrackShutoku.LANE_LATERAL_OFFSETS[current_lane]
			_current_lat_offset = lerpf(_recovery_start_lat, target_lat, smoothstep(0.0, 1.0, t))
			if _recovery_timer <= 0.0:
				_current_lat_offset = target_lat
				_ai_state = AIState.CRUISE

		AIState.CRUISE:
			if _manager == null:
				return
			# Priority 1: Fast-lane player yielding.
			if current_lane == TrackShutoku.LANE_RIGHT_FAST and _manager.call("should_yield_to_player", self):
				var left_lane: int = TrackShutoku.LANE_LEFT_SLOW
				if _manager.call("is_lane_clear_for_change", self, left_lane):
					_yield_ack_timer = 0.35
					_begin_lane_change_signal(left_lane, true)
					return

			if _lane_change_cooldown > 0.0:
				return

			# Priority 2: Overtake slower traffic ahead.
			var lead_info: Dictionary = _manager.call("get_lead_vehicle_info", self, current_lane)
			if not lead_info.is_empty():
				var gap: float = float(lead_info["gap"])
				var lead_spd: float = float(lead_info["speed"])
				if gap < 52.0 and lead_spd < desired_speed_ms - 2.2:
					var alt_lane: int = 1 - current_lane
					if _manager.call("is_lane_clear_for_change", self, alt_lane):
						var alt_lead: Dictionary = _manager.call("get_lead_vehicle_info", self, alt_lane)
						var alt_clear_ahead: bool = alt_lead.is_empty() or float(alt_lead["gap"]) > gap + 12.0
						if alt_clear_ahead:
							_begin_lane_change_signal(alt_lane, false)
							return

			# Priority 3: Slow/heavy archetypes return to preferred left lane when safe.
			if preferred_lane >= 0 and current_lane != preferred_lane:
				if not (current_lane == TrackShutoku.LANE_RIGHT_FAST and _manager.call("should_yield_to_player", self)):
					if _manager.call("is_lane_clear_for_change", self, preferred_lane):
						var pref_lead: Dictionary = _manager.call("get_lead_vehicle_info", self, preferred_lane)
						if pref_lead.is_empty() or float(pref_lead["gap"]) > 55.0:
							_begin_lane_change_signal(preferred_lane, false)

		AIState.SIGNALING:
			blinker_timer -= delta
			# Abort safely if adjacent lane gap closes during 1.2s blinker lead-in.
			if _manager != null and not _manager.call("is_lane_clear_for_change", self, target_lane):
				_abort_lane_change()
				return
			if blinker_timer <= 0.0:
				blinker_timer = 0.0
				_ai_state = AIState.CHANGING_LANE
				_lane_change_progress = 0.0
				_lane_start_lat = _current_lat_offset
				_lane_target_lat = TrackShutoku.LANE_LATERAL_OFFSETS[target_lane]

		AIState.CHANGING_LANE:
			_lane_change_progress += delta / LANE_CHANGE_DURATION
			var smooth_t: float = smoothstep(0.0, 1.0, clampf(_lane_change_progress, 0.0, 1.0))
			_current_lat_offset = lerpf(_lane_start_lat, _lane_target_lat, smooth_t)
			if _lane_change_progress >= 1.0:
				current_lane = target_lane
				_current_lat_offset = _lane_target_lat
				_ai_state = AIState.CRUISE
				blinker_state = 0
				blinker_timer = 0.0
				is_yielding = false
				_lane_change_cooldown = 3.0


func _begin_lane_change_signal(dest_lane: int, yielding: bool) -> void:
	target_lane = clampi(dest_lane, 0, TrackShutoku.LANE_COUNT - 1)
	if target_lane == current_lane:
		return
	blinker_state = -1 if target_lane < current_lane else 1
	blinker_timer = SIGNAL_LEAD_TIME
	_blink_phase = 0.0
	is_yielding = yielding
	_ai_state = AIState.SIGNALING


func _abort_lane_change() -> void:
	target_lane = current_lane
	blinker_state = 0
	blinker_timer = 0.0
	is_yielding = false
	_ai_state = AIState.CRUISE
	_lane_change_cooldown = 1.4


func _process_deflected(delta: float) -> void:
	# Keep deflected body grounded and upright (spin in yaw rather than barrel-rolling).
	linear_velocity.y = clampf(linear_velocity.y, -4.0, 2.5)
	angular_velocity.x *= maxf(0.0, 1.0 - 8.0 * delta)
	angular_velocity.z *= maxf(0.0, 1.0 - 8.0 * delta)
	_deflect_timer -= delta
	if _deflect_timer > 0.0:
		return

	var proj: Dictionary = _track.project_world_position_to_track(global_position)
	if proj.is_empty():
		if _manager != null and _manager.has_method("request_recycle"):
			_manager.call("request_recycle", self)
		return

	var track_up: Vector3 = proj["up"] as Vector3
	var lat_off: float = float(proj["lateral_offset"])
	var upright_dot: float = global_transform.basis.y.dot(track_up)
	if upright_dot < 0.35 or absf(lat_off) > TrackShutoku.ROAD_WIDTH * 0.52:
		if _manager != null and _manager.has_method("request_recycle"):
			_manager.call("request_recycle", self)
		return

	# Restore normal AI lane tracking & blend smoothly back onto centerline over 0.8s.
	collision_mask = 6
	gravity_scale = 0.0
	track_dist = float(proj["dist"])
	current_lane = int(proj["lane_index"])
	target_lane = current_lane
	_current_lat_offset = clampf(lat_off, -TrackShutoku.ROAD_WIDTH * 0.42, TrackShutoku.ROAD_WIDTH * 0.42)
	_recovery_start_lat = _current_lat_offset
	_recovery_timer = RECOVERY_DURATION
	var proj_fwd: Vector3 = proj["forward"] as Vector3
	current_speed_ms = clampf(linear_velocity.dot(proj_fwd), 10.0, desired_speed_ms)
	blinker_state = 0
	blinker_timer = 0.0
	is_yielding = false
	_ai_state = AIState.RECOVERING


func _on_body_entered(body: Node) -> void:
	if not is_active or body == null or body == self:
		return
	if is_network_replica:
		if body is VehicleBody3D:
			if _spark_particles != null and _spark_cooldown <= 0.0:
				var mid_w: Vector3 = (global_position + (body as Node3D).global_position) * 0.5
				var loc: Vector3 = to_local(mid_w)
				loc.x = clampf(loc.x, -dimensions.x * 0.55, dimensions.x * 0.55)
				loc.y = clampf(loc.y, 0.35, dimensions.y * 0.75)
				loc.z = clampf(loc.z, -dimensions.z * 0.55, dimensions.z * 0.55)
				_spark_particles.position = loc
				_spark_particles.restart()
				_spark_particles.emitting = true
				_spark_cooldown = 0.25
			if _manager != null and _manager.has_method("report_replica_collision"):
				_manager.call("report_replica_collision", pool_index, (body as RigidBody3D).linear_velocity, global_position)
		return
	var is_vehicle: bool = (body is TrafficCar) or (body is VehicleBody3D)
	if not is_vehicle:
		return

	var other_vel: Vector3 = (body as RigidBody3D).linear_velocity if body is RigidBody3D else Vector3.ZERO
	var rel_speed: float = (linear_velocity - other_vel).length()
	var pre_vel: Vector3 = _pre_step_vel if _pre_step_vel.length_squared() > 0.01 else (global_transform.basis.z * current_speed_ms)
	var delta_v: float = (linear_velocity - pre_vel).length()
	if maxf(rel_speed, delta_v) <= 2.5:
		return

	# Trigger GPUParticles3D impact sparks near the collision midpoint.
	if _spark_particles != null and body is Node3D and _spark_cooldown <= 0.0:
		var mid_world: Vector3 = (global_position + (body as Node3D).global_position) * 0.5
		var local_spark: Vector3 = to_local(mid_world)
		local_spark.x = clampf(local_spark.x, -dimensions.x * 0.55, dimensions.x * 0.55)
		local_spark.y = clampf(local_spark.y, 0.35, dimensions.y * 0.75)
		local_spark.z = clampf(local_spark.z, -dimensions.z * 0.55, dimensions.z * 0.55)
		_spark_particles.position = local_spark
		_spark_particles.restart()
		_spark_particles.emitting = true
		_spark_cooldown = 0.25

	if _ai_state != AIState.DEFLECTED:
		_ai_state = AIState.DEFLECTED
		collision_mask = 7 # World_Track | Player_Vehicle | Traffic_Vehicles
		gravity_scale = 1.0
		blinker_state = 0
		blinker_timer = 0.0
		is_yielding = false
		_deflect_timer = DEFLECT_DURATION
	else:
		_deflect_timer = maxf(_deflect_timer, 0.45)
	linear_velocity.y = clampf(linear_velocity.y, -4.0, 2.5)


func _update_light_visuals(delta: float) -> void:
	if _yield_ack_timer > 0.0:
		_yield_ack_timer = maxf(0.0, _yield_ack_timer - delta)
	if _taillight_mat != null:
		var ack_flash: bool = _yield_ack_timer > 0.0 and fposmod(_yield_ack_timer * 8.0, 1.0) < 0.5
		var target_tail: float = 6.5 if (is_braking or ack_flash) else 1.3
		_brake_blend = lerpf(_brake_blend, target_tail, 1.0 - exp(-18.0 * delta))
		_taillight_mat.emission_energy_multiplier = _brake_blend

	var left_emit: float = 0.0
	var right_emit: float = 0.0
	if blinker_state != 0:
		_blink_phase += delta
		var blink_on: bool = fposmod(_blink_phase * BLINKER_FREQ_HZ, 1.0) < 0.55
		if blink_on:
			if blinker_state < 0:
				left_emit = 5.5
			else:
				right_emit = 5.5
	else:
		_blink_phase = 0.0

	if _blinker_left_mat != null:
		_blinker_left_mat.emission_energy_multiplier = left_emit
	if _blinker_right_mat != null:
		_blinker_right_mat.emission_energy_multiplier = right_emit
