class_name Room
extends Node3D
## Builds the test chamber procedurally.
##
## The room is generated in code rather than hand-placed in the scene file
## because every surface is an untextured box driven by one world-space grid
## shader. Editing an array of positions is far faster than dragging nodes, and
## it keeps the scene file small enough to reason about.

@export var player_scene: PackedScene
@export var guard_scene: PackedScene

## Interior floor dimensions in metres (X by Z).
@export var room_size: Vector2 = Vector2(30.0, 24.0)
## Three player-heights tall keeps the chamber feeling enclosed at this scale.
@export var wall_height: float = 5.5
@export var wall_thickness: float = 1.35

@export var player_spawn: Vector3 = Vector3(-12.0, 0.0, 9.0)
@export var goal_position: Vector3 = Vector3(12.0, 0.0, -9.7)
@export var goal_size: Vector3 = Vector3(2.5, 0.2, 2.5)

@export var guard_spawn: Vector3 = Vector3(12.0, 0.0, 9.0)
## The guard walks the puzzle route in both directions. Repeating the inner
## waypoints on the return trip avoids asking the simple Milestone 1 movement
## code to walk through a partition before navmesh pathfinding exists.
@export var guard_waypoints: Array[Vector3] = [
	Vector3(12.0, 0.0, 9.0),
	Vector3(6.0, 0.0, 9.0),
	Vector3(6.0, 0.0, 2.2),
	Vector3(3.0, 0.0, 2.2),
	Vector3(3.0, 0.0, -4.2),
	Vector3(12.0, 0.0, -4.2),
	Vector3(12.0, 0.0, -8.0),
	Vector3(12.0, 0.0, -4.2),
	Vector3(3.0, 0.0, -4.2),
	Vector3(3.0, 0.0, 2.2),
	Vector3(6.0, 0.0, 2.2),
	Vector3(6.0, 0.0, 9.0),
]

## Chunky modular blocks form three offset rows. Their alternating gaps create
## several viable routes, but the guard's loop crosses the central junction and
## the final approach. This matches VR Missions' cover-and-timing puzzles more
## closely than thin maze walls or a room full of unrelated crates.
@export var partition_positions: Array[Vector3] = [
	Vector3(-8.0, 0.0, 5.5),
	Vector3(1.0, 0.0, 5.5),
	Vector3(10.5, 0.0, 5.5),
	Vector3(-11.0, 0.0, -1.0),
	Vector3(-2.5, 0.0, -1.0),
	Vector3(8.0, 0.0, -1.0),
	Vector3(-8.0, 0.0, -7.2),
	Vector3(2.0, 0.0, -7.2),
]
@export var partition_sizes: Array[Vector3] = [
	Vector3(6.0, 3.6, 4.5),
	Vector3(6.0, 3.6, 4.5),
	Vector3(5.0, 3.6, 4.5),
	Vector3(4.0, 3.6, 5.0),
	Vector3(7.0, 3.6, 4.0),
	Vector3(6.0, 3.6, 4.0),
	Vector3(6.0, 3.6, 3.2),
	Vector3(6.0, 3.6, 3.2),
]

## A high, near-overhead view keeps every alternating opening visible while
## retaining enough perspective to read wall height and the guard's facing.
@export var camera_height: float = 34.0
@export var camera_back: float = 7.0
@export var camera_fov: float = 52.0
## The HUD owns the right-hand rail, so bias the look target east to keep the
## complete arena centred in the remaining playfield.
@export var camera_look_offset_x: float = 4.0
## Time taken to ease between the overhead and contextual cover views.
@export var camera_transition_duration: float = 0.55
## Prevents a single missed wall probe from reversing the camera transition.
@export var camera_contact_grace: float = 0.08
@export var peek_camera_fov: float = 58.0

## Grid palette. The original alternated cyan, gold and green between missions;
## this is a single uniform change.
@export var grid_color: Color = Color(0.15, 0.85, 1.0)
## Cover remains almost black between bright one-metre grid lines, like the
## large solid volumes in the reference missions.
@export var partition_color: Color = Color(0.2, 0.95, 1.0)
@export var partition_base_color: Color = Color(0.008, 0.025, 0.035)

# Collision layers are bitmasks, so layer N is 1 << (N - 1).
const WORLD_LAYER := 1  # layer 1
const PLAYER_LAYER := 2  # layer 2
const GOAL_LAYER := 8  # layer 4

signal goal_reached

var player: Player
var guard: Guard
var camera: Camera3D
var peek_camera: Camera3D
var _peek_blend := 0.0
var _peek_contact_grace_left := 0.0
var _peek_target_transform := Transform3D.IDENTITY

var _grid_material: ShaderMaterial
var _wall_material: ShaderMaterial
var _partition_material: ShaderMaterial


func _ready() -> void:
	add_to_group("room")
	_grid_material = _make_grid_material()
	_wall_material = _make_wall_material()
	_partition_material = _make_partition_material()
	_build_environment()
	_build_floor()
	_build_walls()
	_build_partitions()
	_build_set_dressing()
	_build_goal()
	_build_camera()
	_spawn_actors()


func _process(delta: float) -> void:
	_update_camera_mode(delta)


## Puts the player and guard back where they started without rebuilding geometry.
func reset() -> void:
	if is_instance_valid(player):
		player.clear_wall_press()
		player.global_position = player_spawn + Vector3.UP * 0.1
		player.velocity = Vector3.ZERO
	if is_instance_valid(camera):
		_peek_blend = 0.0
		_peek_contact_grace_left = 0.0
		peek_camera.global_transform = camera.global_transform
		camera.current = true
	if is_instance_valid(guard):
		guard.global_position = guard_spawn + Vector3.UP * 0.1
		guard.reset()


# --- construction ---------------------------------------------------------


func _make_grid_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/vr_grid.gdshader")
	mat.set_shader_parameter("base_color", Color(0.015, 0.03, 0.05))
	mat.set_shader_parameter("line_color", grid_color)
	mat.set_shader_parameter("grid_size", 1.0)
	mat.set_shader_parameter("line_width", 0.02)
	mat.set_shader_parameter("line_energy", 2.2)
	mat.set_shader_parameter("major_every", 5.0)
	mat.set_shader_parameter("major_boost", 2.0)
	return mat


## Walls use a tighter, hotter grid than the floor. Besides separating the
## boundary visually, the extra horizontal divisions make their scale readable
## from the fixed overhead camera.
func _make_wall_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/vr_grid.gdshader")
	mat.set_shader_parameter("base_color", Color(0.02, 0.055, 0.075))
	mat.set_shader_parameter("line_color", grid_color.lightened(0.12))
	mat.set_shader_parameter("grid_size", 0.75)
	mat.set_shader_parameter("line_width", 0.028)
	mat.set_shader_parameter("line_energy", 2.0)
	mat.set_shader_parameter("major_every", 4.0)
	mat.set_shader_parameter("major_boost", 1.8)
	return mat


## Cover has to be legible at a glance. A one-metre grid makes each block feel
## like a deliberate level-design module instead of a thin generic wall.
func _make_partition_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/vr_grid.gdshader")
	mat.set_shader_parameter("base_color", partition_base_color)
	mat.set_shader_parameter("line_color", partition_color)
	mat.set_shader_parameter("grid_size", 1.0)
	mat.set_shader_parameter("line_width", 0.032)
	mat.set_shader_parameter("line_energy", 3.0)
	mat.set_shader_parameter("major_every", 2.0)
	mat.set_shader_parameter("major_boost", 2.2)
	return mat


## One solid box: mesh, collision and grid material. Everything in the room is
## built from this, which is why the aesthetic costs nothing.
func _make_box(
	box_name: String, size: Vector3, centre: Vector3, material: ShaderMaterial = null
) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = box_name
	body.collision_layer = WORLD_LAYER
	body.collision_mask = 0
	body.position = centre

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	mesh_instance.mesh = box_mesh
	mesh_instance.material_override = _grid_material if material == null else material
	body.add_child(mesh_instance)

	var collider := CollisionShape3D.new()
	collider.name = "Collision"
	var shape := BoxShape3D.new()
	shape.size = size
	collider.shape = shape
	body.add_child(collider)

	add_child(body)
	return body


func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.01, 0.015, 0.025)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.1, 0.15, 0.2)
	env.ambient_light_energy = 0.6
	# Bloom is what sells the simulated-space look.
	env.glow_enabled = true
	env.glow_intensity = 0.9
	env.glow_bloom = 0.15
	env.glow_hdr_threshold = 0.9
	env.fog_enabled = true
	env.fog_light_color = Color(0.02, 0.05, 0.08)
	env.fog_density = 0.012

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)


func _build_floor() -> void:
	_make_box(
		"Floor",
		Vector3(room_size.x, wall_thickness, room_size.y),
		Vector3(0.0, -wall_thickness * 0.5, 0.0)
	)


func _build_walls() -> void:
	var half_x := room_size.x * 0.5
	var half_z := room_size.y * 0.5
	var t := wall_thickness
	var h := wall_height
	var y := h * 0.5

	_make_box("WallNorth", Vector3(room_size.x + t * 2.0, h, t), Vector3(0, y, -half_z - t * 0.5), _wall_material)
	_make_box("WallSouth", Vector3(room_size.x + t * 2.0, h, t), Vector3(0, y, half_z + t * 0.5), _wall_material)
	_make_box("WallWest", Vector3(t, h, room_size.y), Vector3(-half_x - t * 0.5, y, 0), _wall_material)
	_make_box("WallEast", Vector3(t, h, room_size.y), Vector3(half_x + t * 0.5, y, 0), _wall_material)


func _build_partitions() -> void:
	var count: int = mini(partition_positions.size(), partition_sizes.size())
	for i in count:
		var size: Vector3 = partition_sizes[i]
		var pos: Vector3 = partition_positions[i]
		var block := _make_box(
			"Partition%d" % i,
			size,
			Vector3(pos.x, size.y * 0.5, pos.z),
			_partition_material
		)
		_add_block_outline(block, size)


## A sparse set of readable industrial props gives the repeated cover blocks
## identities without turning the VR chamber into a conventional space level.
## They are display-only and sit above collision, so stealth routes stay exact.
func _build_set_dressing() -> void:
	var dressing := Node3D.new()
	dressing.name = "SetDressing"
	add_child(dressing)
	_add_space_prop(
		dressing,
		"OperationsTerminal",
		"res://assets/models/kenney_space_kit/desk_computer.glb",
		Vector3(-8.0, 3.64, 5.5),
		Vector3(2.0, 0.0, 1.5),
		3.2,
		0.0
	)
	_add_space_prop(
		dressing,
		"PowerGenerator",
		"res://assets/models/kenney_space_kit/machine_generator.glb",
		Vector3(-2.5, 3.64, -1.0),
		Vector3(1.95, 0.0, 1.4375),
		3.4,
		PI * 0.5
	)
	_add_space_prop(
		dressing,
		"SupplyRail",
		"res://assets/models/kenney_space_kit/barrels_rail.glb",
		Vector3(8.0, 3.64, -1.0),
		Vector3(2.0, 0.0, 1.5),
		3.4,
		-PI * 0.5
	)


func _add_space_prop(
	parent: Node3D,
	prop_name: String,
	resource_path: String,
	position: Vector3,
	model_origin: Vector3,
	scale_factor: float,
	yaw: float
) -> void:
	var scene := load(resource_path) as PackedScene
	if scene == null:
		push_warning("Could not load set-dressing asset: %s" % resource_path)
		return
	var anchor := Node3D.new()
	anchor.name = prop_name
	anchor.position = position
	anchor.rotation.y = yaw
	anchor.scale = Vector3.ONE * scale_factor
	parent.add_child(anchor)
	var model := scene.instantiate() as Node3D
	if model == null:
		return
	# Kenney's kit shares one atlas-space origin. Rebase each selected model so
	# rotations happen around its footprint and its lowest point rests on cover.
	model.position = -model_origin
	anchor.add_child(model)


## Hot top edges make the obstacle silhouette readable from the fixed camera.
## Only the four upper edges are needed: they evoke the reference's luminous
## wireframe volumes without multiplying geometry on faces the player cannot see.
func _add_block_outline(body: StaticBody3D, size: Vector3) -> void:
	var outline := Node3D.new()
	outline.name = "Outline"
	body.add_child(outline)
	var edge_mat := _make_emissive_material(partition_color.lightened(0.15), 4.0)
	var edge_width := 0.085
	var top_y := size.y * 0.5 + edge_width * 0.5
	_add_visual_box(outline, "NorthEdge", Vector3(size.x, edge_width, edge_width), Vector3(0, top_y, -size.z * 0.5), edge_mat)
	_add_visual_box(outline, "SouthEdge", Vector3(size.x, edge_width, edge_width), Vector3(0, top_y, size.z * 0.5), edge_mat)
	_add_visual_box(outline, "WestEdge", Vector3(edge_width, edge_width, size.z), Vector3(-size.x * 0.5, top_y, 0), edge_mat)
	_add_visual_box(outline, "EastEdge", Vector3(edge_width, edge_width, size.z), Vector3(size.x * 0.5, top_y, 0), edge_mat)


func _add_visual_box(parent: Node, box_name: String, size: Vector3, pos: Vector3, material: Material) -> MeshInstance3D:
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = box_name
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	mesh_instance.mesh = box_mesh
	mesh_instance.position = pos
	mesh_instance.material_override = material
	parent.add_child(mesh_instance)
	return mesh_instance


func _make_emissive_material(color: Color, energy: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = energy
	return mat


func _build_goal() -> void:
	var area := Area3D.new()
	area.name = "Goal"
	area.position = goal_position + Vector3.UP * (goal_size.y * 0.5)
	area.collision_layer = GOAL_LAYER
	area.collision_mask = PLAYER_LAYER
	area.monitoring = true

	var collider := CollisionShape3D.new()
	collider.name = "GoalCollision"
	var shape := BoxShape3D.new()
	# Tall enough that a prone player still trips it.
	shape.size = Vector3(goal_size.x, 2.5, goal_size.z)
	collider.shape = shape
	area.add_child(collider)

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "GoalPad"
	var box_mesh := BoxMesh.new()
	box_mesh.size = goal_size
	mesh_instance.mesh = box_mesh
	var mat := _make_emissive_material(Color(0.2, 1.0, 0.55), 2.5)
	mesh_instance.material_override = mat
	area.add_child(mesh_instance)

	# The pad alone disappears behind cover from parts of the room. A translucent
	# vertical beacon keeps the objective readable without adding HUD furniture.
	var beacon := MeshInstance3D.new()
	beacon.name = "GoalBeacon"
	var beam_mesh := CylinderMesh.new()
	beam_mesh.top_radius = goal_size.x * 0.07
	beam_mesh.bottom_radius = goal_size.x * 0.07
	beam_mesh.height = wall_height * 0.72
	beacon.mesh = beam_mesh
	beacon.position.y = beam_mesh.height * 0.5
	var beam_mat := StandardMaterial3D.new()
	beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	beam_mat.albedo_color = Color(0.2, 1.0, 0.55, 0.52)
	beam_mat.emission_enabled = true
	beam_mat.emission = Color(0.2, 1.0, 0.55)
	beam_mat.emission_energy_multiplier = 2.0
	beacon.material_override = beam_mat
	area.add_child(beacon)

	# A goal gate gives the player a spatial destination, not just a floor decal.
	# It remains non-solid so approaching from any route completes the mission.
	var frame_mat := _make_emissive_material(Color(0.25, 1.0, 0.58), 4.5)
	var frame_height := 3.0
	var frame_width := goal_size.x + 0.5
	_add_visual_box(area, "GoalFrameLeft", Vector3(0.14, frame_height, 0.14), Vector3(-frame_width * 0.5, frame_height * 0.5, 0), frame_mat)
	_add_visual_box(area, "GoalFrameRight", Vector3(0.14, frame_height, 0.14), Vector3(frame_width * 0.5, frame_height * 0.5, 0), frame_mat)
	_add_visual_box(area, "GoalFrameTop", Vector3(frame_width, 0.14, 0.14), Vector3(0, frame_height, 0), frame_mat)

	area.body_entered.connect(_on_goal_body_entered)
	add_child(area)


func _build_camera() -> void:
	camera = Camera3D.new()
	camera.name = "RoomCamera"
	camera.position = Vector3(0.0, camera_height, camera_back)
	camera.current = true
	camera.fov = camera_fov
	add_child(camera)
	# Safe here: the camera is in the tree and the target is never its own origin.
	camera.look_at(Vector3(camera_look_offset_x, 0.0, 0.0), Vector3.UP)

	peek_camera = Camera3D.new()
	peek_camera.name = "CornerPeekCamera"
	peek_camera.current = false
	peek_camera.fov = peek_camera_fov
	peek_camera.near = 0.08
	add_child(peek_camera)


## Metal Gear-style contextual view: pressing into cover smoothly moves from
## overhead to close behind the operative and aims beyond the nearest end.
func _update_camera_mode(delta: float) -> void:
	if not is_instance_valid(player) or not is_instance_valid(peek_camera):
		return

	if player.is_wall_pressed:
		_peek_contact_grace_left = camera_contact_grace
		var toward_corner := player.wall_corner_position - player.global_position
		toward_corner.y = 0.0
		if toward_corner.length_squared() < 0.001:
			toward_corner = Vector3.UP.cross(player.wall_normal)
		toward_corner = toward_corner.normalized()

		var desired_position := (
			player.global_position
			- toward_corner * 1.7
			+ player.wall_normal * 2.15
			+ Vector3.UP * 2.55
		)
		var look_target := (
			player.wall_corner_position
			+ toward_corner * 2.4
			+ player.wall_normal * 0.3
			+ Vector3.UP * 0.9
		)
		_peek_target_transform = Transform3D(Basis.IDENTITY, desired_position).looking_at(
			look_target, Vector3.UP
		)

	else:
		_peek_contact_grace_left = maxf(_peek_contact_grace_left - delta, 0.0)

	var wants_peek := player.is_wall_pressed or _peek_contact_grace_left > 0.0
	var target_blend := 1.0 if wants_peek else 0.0
	var blend_speed := 1.0 / maxf(camera_transition_duration, 0.01)
	_peek_blend = move_toward(_peek_blend, target_blend, delta * blend_speed)

	if _peek_blend <= 0.0 and not wants_peek:
		peek_camera.global_transform = camera.global_transform
		peek_camera.fov = camera.fov
		camera.current = true
		return

	# Smoothstep removes the abrupt acceleration at both ends of the move. The
	# contextual camera becomes current while still exactly overlapping the
	# overhead camera, so changing cameras never causes a visible cut.
	var eased_blend := _peek_blend * _peek_blend * (3.0 - 2.0 * _peek_blend)
	peek_camera.global_transform = camera.global_transform.interpolate_with(
		_peek_target_transform, eased_blend
	)
	peek_camera.fov = lerpf(camera.fov, peek_camera_fov, eased_blend)
	peek_camera.current = true


func _spawn_actors() -> void:
	if player_scene != null:
		player = player_scene.instantiate() as Player
		player.position = player_spawn + Vector3.UP * 0.1
		add_child(player)

	if guard_scene != null:
		guard = guard_scene.instantiate() as Guard
		guard.position = guard_spawn + Vector3.UP * 0.1
		# Assigned before add_child so _ready() sees a populated route.
		guard.waypoints = guard_waypoints.duplicate()
		add_child(guard)


func _on_goal_body_entered(body: Node3D) -> void:
	if body.is_in_group("player"):
		goal_reached.emit()
