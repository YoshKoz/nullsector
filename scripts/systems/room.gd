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

## Which area of the facility to build. 0 is the authored training chamber and
## anything higher is generated; see `LevelLibrary`.
@export var area_index: int = 0
## Set this to build a specific level instead of looking one up by index, which
## is what the tests use to build a layout and then assert against it.
@export var level: LevelDefinition

## Interior floor dimensions in metres (X by Z). Populated from the level.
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
## The HUD owns the right-hand rail, so shift the whole camera east to keep the
## complete arena centred in the remaining playfield.
@export var camera_look_offset_x: float = 4.0
## Ease into and out of cover view without a rapid full-screen sweep.
@export var camera_transition_duration: float = 0.65
## Once in the corner view, follow the operative with enough damping to avoid
## reproducing every tiny correction against the collision wall.
@export var peek_camera_follow_rate: float = 2.0
## Prevents a single missed wall probe from reversing the camera transition.
@export var camera_contact_grace: float = 0.08
@export var peek_camera_fov: float = 58.0

## Thermal palette. The chamber is cold and almost black; the only bright things
## in the frame are the ones giving off heat. Both are populated from the level,
## so one area of the facility reads as a different place from the last.
@export var cold_color: Color = Color(0.020, 0.035, 0.060)
@export var sensor_color: Color = Color(0.30, 0.52, 0.78)
## Heat of the set dressing that is still under power. Well below a body, so
## machinery never competes with a guard for attention.
@export var prop_heat: float = 0.34

const PROP_DIR := "res://assets/models/quaternius_megakit/"
## Slow enough to read as idle machinery rather than as a running rotor.
const FAN_SPIN_SPEED := 1.1
## Clearance kept between the contextual camera and any wall it would enter.
## Comfortably above the camera's 0.08 near plane.
const CAMERA_WALL_MARGIN := 0.35
## Fraction of the head-to-camera line the clamp may give back per second.
const CAMERA_CLAMP_RELEASE_RATE := 1.6
## The extraction point is the one cold bright thing in the chamber: open air on
## the far side of it. Reading as cold is what keeps it from being mistaken for
## a body or a powered machine on a sensor image made of heat.
const GOAL_COLD := Color(0.62, 0.88, 1.0)

# Collision layers are bitmasks, so layer N is 1 << (N - 1).
const WORLD_LAYER := 1  # layer 1
const PLAYER_LAYER := 2  # layer 2
const GOAL_LAYER := 8  # layer 4

signal goal_reached

var player: Player
var pathfinder = preload("res://scripts/systems/guard_pathfinder.gd").new()
## The primary patrol, and the one the tuning and the tests address.
var guard: Guard
## Every patrol in the area, in the order the level lists them.
var guards: Array[Guard] = []
var camera: Camera3D
var peek_camera: Camera3D
var _peek_blend := 0.0
var _peek_contact_grace_left := 0.0
var _peek_target_transform := Transform3D.IDENTITY
var _peek_safe_transform := Transform3D.IDENTITY
var _peek_clamp_fraction := 1.0
var _peek_latched := false

var _fan: Node3D

var _grid_material: ShaderMaterial
var _wall_material: ShaderMaterial
var _partition_material: ShaderMaterial
var _prop_material: ShaderMaterial


func _ready() -> void:
	add_to_group("room")
	_build()


## Tears down whatever is built and rebuilds from `new_level`. Used to switch
## missions at runtime; the caller is responsible for resetting mission state
## (`Mission._start()`) once the new geometry and actors are in place.
func load_level(new_level: LevelDefinition) -> void:
	level = new_level
	for child in get_children():
		child.free()
	_build()


func _build() -> void:
	_apply_level()
	_grid_material = _make_grid_material()
	_wall_material = _make_wall_material()
	_partition_material = _make_partition_material()
	_prop_material = _make_prop_material()
	_build_environment()
	_build_floor()
	_build_walls()
	_build_partitions()
	_build_set_dressing()
	_build_guard_navigation()
	_build_goal()
	_build_camera()
	_spawn_actors()


func _process(delta: float) -> void:
	_update_camera_mode(delta)
	if is_instance_valid(_fan):
		_fan.rotate_y(FAN_SPIN_SPEED * delta)


## Puts the player and guard back where they started without rebuilding geometry.
func reset() -> void:
	if is_instance_valid(player):
		player.reset()
		player.global_position = player_spawn + Vector3.UP * 0.1
	if is_instance_valid(camera):
		_peek_blend = 0.0
		_peek_contact_grace_left = 0.0
		_peek_latched = false
		_peek_safe_transform = camera.global_transform
		peek_camera.global_transform = camera.global_transform
		camera.current = true
	for i in guards.size():
		var sentry: Guard = guards[i]
		if not is_instance_valid(sentry):
			continue
		sentry.global_position = level.guard_spawn(i) + Vector3.UP * 0.1
		sentry.reset()


# --- level ----------------------------------------------------------------


## Copies the chosen level's data into the fields the builders read. Keeping the
## builders reading plain fields rather than reaching into the resource means a
## level can still be overridden piecemeal in the inspector for tuning.
func _apply_level() -> void:
	if level == null:
		level = LevelLibrary.area(area_index)
	var report: Dictionary = LevelGenerator.validate(level)
	if not report.ok:
		# Loud, but not fatal: a broken layout should be obvious while still
		# building, so it can be looked at rather than only read about in a log.
		push_error("Level '%s' failed validation: %s" % [level.display_name, report.reason])

	room_size = level.room_size
	wall_height = level.wall_height
	wall_thickness = level.wall_thickness
	player_spawn = level.player_spawn
	goal_position = level.goal_position
	goal_size = level.goal_size
	camera_height = level.camera_height
	camera_back = level.camera_back
	camera_fov = level.camera_fov
	camera_look_offset_x = level.camera_look_offset_x
	cold_color = level.cold_color
	sensor_color = level.sensor_color

	partition_positions = level.cover_positions.duplicate()
	partition_sizes = level.cover_sizes.duplicate()

	# Guard 0's route is mirrored onto the legacy single-guard fields so the
	# existing tuning and tests keep addressing the primary patrol directly.
	if level.guard_count() > 0:
		guard_spawn = level.guard_spawn(0)
		guard_waypoints.clear()
		for point in level.guard_routes[0]:
			guard_waypoints.append(point)


# --- construction ---------------------------------------------------------


## The floor is the coldest thing in the chamber and carries the calibration
## lattice, which is the only distance cue left once the grid look is gone.
func _make_grid_material() -> ShaderMaterial:
	var mat := _make_thermal_material()
	mat.set_shader_parameter("top_gain", 0.045)
	mat.set_shader_parameter("rim_gain", 0.0)
	mat.set_shader_parameter("grid_size", 2.0)
	mat.set_shader_parameter("grid_gain", 0.075)
	mat.set_shader_parameter("sweep_gain", 0.10)
	return mat


## Shared base for every cold surface, so an area's palette is set in one place.
func _make_thermal_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/thermal_surface.gdshader")
	mat.set_shader_parameter("cold_color", cold_color)
	mat.set_shader_parameter("sensor_color", sensor_color)
	mat.set_shader_parameter("sweep_span", maxf(room_size.x, room_size.y) * 1.6)
	return mat


## The shell reads almost entirely through its rim, which is what draws the
## boundary of the play space without lighting the inside of it.
func _make_wall_material() -> ShaderMaterial:
	var mat := _make_thermal_material()
	mat.set_shader_parameter("top_gain", 0.05)
	mat.set_shader_parameter("rim_gain", 0.14)
	mat.set_shader_parameter("grid_size", 2.0)
	mat.set_shader_parameter("grid_gain", 0.05)
	mat.set_shader_parameter("sweep_gain", 0.06)
	return mat


## Cover has to be legible at a glance, and under a near-overhead camera a block
## is mostly its own lid. So cover leans on the top term far harder than the
## shell does: a bright top face and a hot rim is a readable solid.
func _make_partition_material() -> ShaderMaterial:
	var mat := _make_thermal_material()
	mat.set_shader_parameter("top_gain", 0.16)
	mat.set_shader_parameter("rim_gain", 0.22)
	mat.set_shader_parameter("grid_size", 1.0)
	mat.set_shader_parameter("grid_gain", 0.07)
	mat.set_shader_parameter("sweep_gain", 0.13)
	return mat


## Machinery still under power runs warm, which is both why the props are
## visible at all in a cold chamber and why they never look like cover: heat
## reads as equipment, and cover reads as a cold mass.
func _make_prop_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/thermal_heat.gdshader")
	mat.set_shader_parameter("heat", prop_heat)
	mat.set_shader_parameter("edge_cooling", 0.34)
	mat.set_shader_parameter("radiance", 1.0)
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
	env.background_color = Color(0.004, 0.006, 0.012)
	# Every surface shader is unshaded, so ambient light does nothing but lift
	# the black point. It is kept very low: the sensor image has to bottom out at
	# near-black or a warm body stops being the brightest thing on screen.
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.04, 0.06, 0.09)
	env.ambient_light_energy = 0.25

	# Bloom does the work a real sensor's blooming does: heat spills past the
	# edge of the thing radiating it. The threshold sits just under the coldest
	# body temperature, so cold geometry never blooms and bodies always do.
	env.glow_enabled = true
	env.glow_intensity = 1.15
	env.glow_bloom = 0.25
	env.glow_strength = 1.1
	env.glow_hdr_threshold = 0.72
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE

	env.fog_enabled = true
	env.fog_light_color = Color(0.01, 0.02, 0.035)
	env.fog_density = 0.016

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
## Each model has solid bounds; guard navigation includes floor-level props.
##
## Every prop is authored at real-world scale and stripped of its own textures,
## then re-lit with the same world-space grid shader as the walls. That is what
## keeps detailed geometry reading as simulated hardware rather than as art
## imported from a different game.
func _build_set_dressing() -> void:
	var dressing := Node3D.new()
	dressing.name = "SetDressing"
	add_child(dressing)

	var top := 3.6  # Partition height: props stand on the cover blocks.
	_add_prop(dressing, "OperationsTerminal", "Prop_Computer", Vector3(-8.0, top, 5.5), 0.0)
	_add_prop(dressing, "AccessTerminal", "Prop_Computer", Vector3(2.0, top, 5.5), PI)
	# Kept as a member so the blades can turn. A single moving element stops the
	# chamber reading as a still image on the fixed camera.
	_fan = _add_prop(dressing, "PowerGenerator", "Prop_Fan_Small", Vector3(-2.5, top, -1.0), 0.0)
	_add_prop(dressing, "SupplyRail", "Prop_Rail_3", Vector3(8.0, top, 0.4), 0.0)
	_add_prop(dressing, "SupplyBarrelA", "Prop_Barrel_Large", Vector3(9.1, top, -1.6), 0.6)
	_add_prop(dressing, "SupplyBarrelB", "Prop_Barrel_Large", Vector3(9.7, top, -1.0), -1.1)
	_add_prop(dressing, "FloorVent", "Prop_Vent_Big", Vector3(-12.0, 0.07, 10.7), 0.0)
	# Marks the objective wall from across the room without adding HUD furniture.
	# Mounted at the height its own origin encodes, and inset far enough that no
	# part of the panel reaches the wall face behind it.
	_add_prop(dressing, "GoalAccessPoint", "Prop_AccessPoint", Vector3(9.0, 0.0, -11.28), 0.0, false)

	# Full-height pipes give the chamber a floor-to-ceiling axis that the cover
	# blocks alone never establish. They stand off the north wall rather than
	# against it: pressed right up to the boundary they stop being drawn at all,
	# and the corners the first version used are barely inside the fixed frame.
	# This keeps them clear of both the wall and the partition row at z = -8.8.
	var pipe_z := -room_size.y * 0.5 + 2.5
	for i in [-4.5, 6.5]:
		_add_prop(dressing, "WallPipes%d" % int(i), "Column_Pipes", Vector3(i, 0.0, pipe_z), 0.0)


## `rest_on_surface` snaps the model so its lowest vertex sits exactly on the
## anchor's Y. The kit's origins are authored per-model and several sit a few
## centimetres below the geometry, which is enough to sink a prop into whatever
## it stands on. Wall-mounted pieces pass false and keep their authored height.
func _add_prop(
	parent: Node3D,
	prop_name: String,
	model_name: String,
	origin: Vector3,
	yaw: float,
	rest_on_surface: bool = true
) -> Node3D:
	var resource_path := "%s%s.glb" % [PROP_DIR, model_name]
	var scene := load(resource_path) as PackedScene
	if scene == null:
		push_warning("Could not load set-dressing asset: %s" % resource_path)
		return null
	var anchor := Node3D.new()
	anchor.name = prop_name
	anchor.position = origin
	anchor.rotation.y = yaw
	parent.add_child(anchor)
	var model := scene.instantiate() as Node3D
	if model == null:
		return null
	anchor.add_child(model)
	_apply_prop_material(model)
	if rest_on_surface:
		model.position.y -= _model_lowest_point(model)
	if not _place_prop_without_overlap(anchor):
		anchor.free()
		return null
	var bounds := _prop_bounds(anchor)
	var body := StaticBody3D.new()
	body.name = "PropCollision"
	body.collision_layer = WORLD_LAYER
	body.collision_mask = 0
	anchor.add_child(body)
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	body.global_transform = Transform3D(Basis.IDENTITY, bounds.get_center())
	shape.size = bounds.size
	collider.shape = shape
	body.add_child(collider)
	return anchor


func _prop_bounds(prop: Node3D) -> AABB:
	var bounds := AABB()
	var first := true
	for node in prop.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		var world_bounds := mesh.global_transform * mesh.get_aabb()
		bounds = world_bounds if first else bounds.merge(world_bounds)
		first = false
	return bounds


func _prop_fits(prop: Node3D) -> bool:
	var bounds := _prop_bounds(prop).grow(-0.005)
	var half := room_size * 0.5
	if bounds.position.x < -half.x or bounds.end.x > half.x or bounds.position.z < -half.y or bounds.end.z > half.y or bounds.position.y < 0.0:
		return false
	for i in partition_positions.size():
		var size: Vector3 = partition_sizes[i]
		var centre: Vector3 = partition_positions[i] + Vector3.UP * size.y * 0.5
		if bounds.intersects(AABB(centre - size * 0.5, size)):
			return false
	for other in prop.get_parent().get_children():
		if other != prop and bounds.intersects(_prop_bounds(other)):
			return false
	return true


func _place_prop_without_overlap(prop: Node3D) -> bool:
	var supported := prop.position.y < 2.0
	var initial := _prop_bounds(prop)
	for i in partition_positions.size():
		var footprint := Rect2(Vector2(initial.position.x, initial.position.z), Vector2(initial.size.x, initial.size.z))
		if absf(initial.position.y - partition_sizes[i].y) < 0.05 and level.cover_rect(i).encloses(footprint):
			supported = true
	if supported and _prop_fits(prop):
		return true
	# Fixed dressing anchors may land in cover in generated rooms. Seat them
	# on actual block tops, checking the entire model and its neighbours.
	for i in partition_positions.size():
		for x in [-0.25, 0.0, 0.25]:
			for z in [-0.25, 0.0, 0.25]:
				var bounds := _prop_bounds(prop)
				var target: Vector3 = partition_positions[i] + Vector3(x * partition_sizes[i].x, partition_sizes[i].y + 0.02, z * partition_sizes[i].z)
				prop.global_position += target - Vector3(bounds.get_center().x, bounds.position.y, bounds.get_center().z)
				var footprint := Rect2(Vector2(_prop_bounds(prop).position.x, _prop_bounds(prop).position.z), Vector2(bounds.size.x, bounds.size.z))
				if level.cover_rect(i).encloses(footprint) and _prop_fits(prop):
					return true
	return false


func _build_guard_navigation() -> void:
	var navigation_level := level.duplicate_level()
	for prop in get_node("SetDressing").get_children():
		var bounds := _prop_bounds(prop)
		if bounds.position.y < Player.HEIGHT_STAND:
			navigation_level.cover_positions.append(bounds.get_center())
			navigation_level.cover_sizes.append(bounds.size)
	pathfinder.build(navigation_level)


## Lowest Y of a model's geometry, in the anchor's own space.
func _model_lowest_point(model: Node3D) -> float:
	var lowest := INF
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance: MeshInstance3D = node
		var aabb: AABB = model.global_transform.affine_inverse() * (
			mesh_instance.global_transform * mesh_instance.get_aabb()
		)
		lowest = minf(lowest, aabb.position.y)
	return 0.0 if is_inf(lowest) else lowest


## The stripped GLBs carry no materials at all, so an override on every mesh is
## the whole of a prop's appearance.
func _apply_prop_material(node: Node) -> void:
	var mesh_instance := node as MeshInstance3D
	if mesh_instance != null:
		mesh_instance.material_override = _prop_material
	for child in node.get_children():
		_apply_prop_material(child)


## Hot top edges make the obstacle silhouette readable from the fixed camera.
## Only the four upper edges are needed: they evoke the reference's luminous
## wireframe volumes without multiplying geometry on faces the player cannot see.
func _add_block_outline(body: StaticBody3D, size: Vector3) -> void:
	var outline := Node3D.new()
	outline.name = "Outline"
	body.add_child(outline)
	var edge_mat := _make_emissive_material(sensor_color.lightened(0.45), 1.9)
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
	var mat := _make_emissive_material(GOAL_COLD, 2.2)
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
	beam_mat.albedo_color = Color(GOAL_COLD.r, GOAL_COLD.g, GOAL_COLD.b, 0.42)
	beam_mat.emission_enabled = true
	beam_mat.emission = GOAL_COLD
	beam_mat.emission_energy_multiplier = 1.7
	beacon.material_override = beam_mat
	area.add_child(beacon)

	# A goal gate gives the player a spatial destination, not just a floor decal.
	# It remains non-solid so approaching from any route completes the mission.
	var frame_mat := _make_emissive_material(GOAL_COLD.lightened(0.2), 3.2)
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
	# The bias toward the HUD is applied to the camera and its target together.
	# Aiming sideways instead would leave the view direction with an X component,
	# and at this pitch that is nearly parallel to the world up vector look_at
	# uses to resolve roll: the result is a basis rolled by atan2(offset, back),
	# which tips the whole chamber on screen and rotates the movement controls
	# with it. Keeping the view in the ZY plane makes world +X exactly screen
	# right and world -Z exactly screen up.
	camera.position = Vector3(camera_look_offset_x, camera_height, camera_back)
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


## Metal Gear-style contextual view: pressing into cover briefly shifts from
## the fixed overhead view to a corner composition. Crossing the cover midpoint
## changes the watched end, while the composition smoothly follows the operative.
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
		var just_latched := not _peek_latched
		if just_latched:
			_peek_clamp_fraction = 1.0
			_peek_latched = true

		var safe_target := _peek_target_transform
		safe_target.origin = _unobstructed_camera_point(_peek_target_transform.origin, delta)
		if just_latched:
			_peek_safe_transform = safe_target
		else:
			var follow_weight := 1.0 - exp(-peek_camera_follow_rate * delta)
			_peek_safe_transform = _peek_safe_transform.interpolate_with(safe_target, follow_weight)

	else:
		_peek_contact_grace_left = maxf(_peek_contact_grace_left - delta, 0.0)

	var wants_peek := player.is_wall_pressed or _peek_contact_grace_left > 0.0
	var target_blend := 1.0 if wants_peek else 0.0
	var blend_speed := 1.0 / maxf(camera_transition_duration, 0.01)
	_peek_blend = move_toward(_peek_blend, target_blend, delta * blend_speed)

	if _peek_blend <= 0.0 and not wants_peek:
		_peek_clamp_fraction = 1.0
		_peek_latched = false
		peek_camera.global_transform = camera.global_transform
		peek_camera.fov = camera.fov
		camera.current = true
		return

	# Smoothstep removes the abrupt acceleration at both ends of the move. The
	# contextual camera becomes current while still exactly overlapping the
	# overhead camera, so changing cameras never causes a visible cut.
	var eased_blend := _peek_blend * _peek_blend * (3.0 - 2.0 * _peek_blend)
	# The contextual position is derived from the operative and the cover, not
	# from the geometry in between, and panning between a wall's two ends sweeps
	# the aim point straight through whatever stands between them. Every surface
	# here is a single-sided box, so a camera inside one sees through it and the
	# level appears to vanish.
	#
	# The collision-safe composition follows through a damped transform. Small
	# corrections against cover therefore do not shake the view, but walking
	# along the wall still keeps the operative framed.
	peek_camera.global_transform = camera.global_transform.interpolate_with(
		_peek_safe_transform, eased_blend
	)
	# Check the actual interpolated camera too: safe endpoints alone do not
	# prevent the transition or follow smoothing from crossing a wall.
	if eased_blend > 0.0:
		peek_camera.global_position = _clamp_camera_position(peek_camera.global_position)
	peek_camera.fov = lerpf(camera.fov, peek_camera_fov, eased_blend)
	peek_camera.current = true


## Walks the line from the operative's head out to the requested camera point and
## stops at the first wall, keeping the view on the playable side of it.
##
## The result is expressed as a fraction of that line and then rate-limited on
## the way out. Taken raw the clamp is a switch, and a camera grazing the edge of
## a block flips between pulled-in and free from one frame to the next. Pulling
## in stays instant, because a late clamp means a frame spent looking through a
## wall; letting go is eased, because nothing is wrong with a close camera.
func _unobstructed_camera_point(target: Vector3, delta: float) -> Vector3:
	var head := player.global_position + Vector3.UP * 1.35
	var span := target - head
	var distance := span.length()
	if distance < 0.001:
		_peek_clamp_fraction = 1.0
		return target

	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(head, target, WORLD_LAYER | 4)
	query.collide_with_areas = false
	var hit := space.intersect_ray(query)

	var wanted := 1.0
	if not hit.is_empty():
		var blocked := head.distance_to(hit["position"] as Vector3)
		wanted = clampf((blocked - CAMERA_WALL_MARGIN) / distance, 0.0, 1.0)

	if wanted < _peek_clamp_fraction:
		_peek_clamp_fraction = wanted
	else:
		_peek_clamp_fraction = move_toward(
			_peek_clamp_fraction, wanted, CAMERA_CLAMP_RELEASE_RATE * delta
		)
	return head + span * _peek_clamp_fraction


func _clamp_camera_position(target: Vector3) -> Vector3:
	var head := player.global_position + Vector3.UP * 1.35
	var shape := SphereShape3D.new()
	shape.radius = 0.12
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = Transform3D(Basis.IDENTITY, target)
	query.collision_mask = WORLD_LAYER | 4
	var space := get_world_3d().direct_space_state
	if space.intersect_shape(query, 1).is_empty():
		return target
	query.transform.origin = head
	query.motion = target - head
	var fractions := space.cast_motion(query)
	return head + query.motion * fractions[0]


func _spawn_actors() -> void:
	if player_scene != null:
		player = player_scene.instantiate() as Player
		player.position = player_spawn + Vector3.UP * 0.1
		add_child(player)

	if guard_scene == null:
		return
	# Larger areas carry more than one patrol, so the whole roster comes from the
	# level. `guard` stays the primary one, which is what the tuning addresses.
	guards.clear()
	for i in level.guard_count():
		var route: PackedVector3Array = level.guard_routes[i]
		if route.size() < 2:
			continue
		var sentry := guard_scene.instantiate() as Guard
		sentry.name = "Guard%d" % i
		sentry.position = route[0] + Vector3.UP * 0.1
		# Assigned before add_child so _ready() sees a populated route.
		var waypoints: Array[Vector3] = []
		for point in route:
			waypoints.append(point)
		sentry.waypoints = waypoints
		add_child(sentry)
		guards.append(sentry)
	if not guards.is_empty():
		guard = guards[0]


func _on_goal_body_entered(body: Node3D) -> void:
	if body.is_in_group("player"):
		goal_reached.emit()
