class_name LevelDefinition
extends Resource
## One playable area: its shell, its cover layout, and where everyone starts.
##
## This is pure data with no engine objects in it, which is what lets a level be
## generated, validated and compared before anything is built. `Room` is the only
## thing that turns one of these into geometry, so a level can be checked in a
## headless test without a scene tree.

@export var display_name: String = "Training Chamber"
## Which generator shape produced this, or "authored" when it was written by hand.
@export var archetype: String = "authored"
@export var level_seed: int = 0

# --- shell ----------------------------------------------------------------

## Interior floor dimensions in metres (X by Z).
@export var room_size: Vector2 = Vector2(30.0, 24.0)
@export var wall_height: float = 5.5
@export var wall_thickness: float = 1.35

# --- cover ----------------------------------------------------------------

## Centres of each cover block, on the floor plane. Y is ignored; blocks are
## always seated on the floor and raised by half their own height when built.
@export var cover_positions: Array[Vector3] = []
@export var cover_sizes: Array[Vector3] = []

# --- objectives -----------------------------------------------------------

@export var player_spawn: Vector3 = Vector3(-12.0, 0.0, 9.0)
@export var goal_position: Vector3 = Vector3(12.0, 0.0, -9.7)
@export var goal_size: Vector3 = Vector3(2.5, 0.2, 2.5)

## One entry per guard. Each route's first point doubles as that guard's spawn.
## Routes are stored already closed, so a guard walks the loop and retraces it
## without the movement code ever needing to path through cover.
@export var guard_routes: Array[PackedVector3Array] = []

# --- presentation ---------------------------------------------------------

@export var camera_height: float = 34.0
@export var camera_back: float = 7.0
@export var camera_fov: float = 52.0
@export var camera_look_offset_x: float = 4.0

## Per-area palette. Distinct areas of the facility read as distinct places
## largely through this, so it travels with the layout rather than with `Room`.
@export var cold_color: Color = Color(0.02, 0.035, 0.06)
@export var sensor_color: Color = Color(0.30, 0.52, 0.78)


func guard_count() -> int:
	return guard_routes.size()


## First point of a route, which is where that guard is placed.
func guard_spawn(index: int) -> Vector3:
	if index < 0 or index >= guard_routes.size() or guard_routes[index].is_empty():
		return Vector3.ZERO
	return guard_routes[index][0]


## Axis-aligned footprint of one cover block on the floor plane.
func cover_rect(index: int) -> Rect2:
	var centre: Vector3 = cover_positions[index]
	var size: Vector3 = cover_sizes[index]
	return Rect2(
		centre.x - size.x * 0.5, centre.z - size.z * 0.5, size.x, size.z
	)


## True when a point on the floor plane is inside any cover block, grown by
## `margin` so a body of that radius could not stand there either.
func is_blocked(point: Vector3, margin: float = 0.0) -> bool:
	for i in mini(cover_positions.size(), cover_sizes.size()):
		if cover_rect(i).grow(margin).has_point(Vector2(point.x, point.z)):
			return true
	return false


## True when the point is inside the chamber, leaving `margin` to the walls.
func is_inside(point: Vector3, margin: float = 0.0) -> bool:
	var half_x: float = room_size.x * 0.5 - margin
	var half_z: float = room_size.y * 0.5 - margin
	return absf(point.x) <= half_x and absf(point.z) <= half_z


func duplicate_level() -> LevelDefinition:
	var copy: LevelDefinition = duplicate(true)
	copy.cover_positions = cover_positions.duplicate()
	copy.cover_sizes = cover_sizes.duplicate()
	var routes: Array[PackedVector3Array] = []
	for route in guard_routes:
		routes.append(route.duplicate())
	copy.guard_routes = routes
	return copy
