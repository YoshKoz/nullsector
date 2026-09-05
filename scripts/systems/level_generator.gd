class_name LevelGenerator
extends RefCounted
## Builds and validates a `LevelDefinition` from a seed.
##
## Generation is deliberately archetype-driven rather than free-form. A stealth
## layout is only interesting when its cover forms readable routes with real
## sightline breaks, and unconstrained random boxes reliably produce neither. So
## each archetype lays out a shape that is known to work and the seed only moves
## the pieces within it.
##
## Nothing here is trusted on faith: `validate()` re-derives reachability from
## the finished data, and `generate()` keeps re-rolling until a layout passes.
## That is what makes it safe to ship a level nobody has ever looked at.

enum Archetype { OFFSET_ROWS, CORRIDOR_GRID, CHAMBERS }

## Flood-fill resolution. Half a metre is finer than any gap the archetypes
## produce, so a corridor can never be missed as impassable.
const CELL := 0.5
## Player capsule radius plus slack, used to grow cover when testing free space.
const BODY_RADIUS := 0.45
## Guards are wider than the player and turn while walking, so their routes are
## checked against a larger footprint than a gap the player could slip through.
const GUARD_RADIUS := 0.6
## Straight-line movement is sampled at this spacing when clearing a patrol leg.
const LEG_SAMPLE := 0.25
## How many complete layouts to try before giving up on a seed.
const MAX_ATTEMPTS := 24
## Fraction of the floor that must be cover. Below this the area is a bare room
## with nowhere to break a sightline; above it there is no room left to move.
## The authored training chamber sits at 26%.
const MIN_COVER_DENSITY := 0.12
const MAX_COVER_DENSITY := 0.42
## Spawn-to-goal distance as a fraction of the room diagonal, so every area is
## an actual traverse rather than a short walk.
const MIN_SPAWN_GOAL_SPAN := 0.55
## How far off the shell walls generated spawns, goals and patrol points are
## placed. This is a placement preference, not a validation rule.
##
## A body standing within about three metres of the west or north wall is not
## drawn from this fixed camera -- an open bug, see `docs/known-issues.md`. It
## is deliberately not enforced in `validate()`: the training chamber's goal
## stands 2.3 m off the north wall and is plainly visible, so the effect is not
## a simple distance rule, and turning a guess into a hard constraint would
## reject good layouts for a reason that has not been established. Keeping
## generated content off the walls costs nothing and avoids the zone anyway.
const SHELL_CLEARANCE := 3.5


## Returns a validated level, or the closest attempt if every roll failed. The
## fallback still builds: a level that is ugly beats a level that cannot load.
static func generate(level_seed: int, archetype: int = Archetype.OFFSET_ROWS) -> LevelDefinition:
	var last: LevelDefinition = null
	for attempt in MAX_ATTEMPTS:
		var rng := RandomNumberGenerator.new()
		# Mixing the attempt into the seed keeps the whole thing deterministic:
		# the same seed always walks the same sequence of attempts.
		rng.seed = hash(str(level_seed, ":", archetype, ":", attempt))
		var level := _lay_out(rng, level_seed, archetype)
		_place_objectives(level, rng)
		_place_guards(level, rng)
		last = level
		if validate(level).ok:
			return level
	push_warning("LevelGenerator: seed %d produced no valid layout in %d attempts" % [level_seed, MAX_ATTEMPTS])
	return last


## Checks the things a level must satisfy to be playable at all. Returns
## `{ok: bool, reason: String}` so a failure can be reported rather than guessed.
static func validate(level: LevelDefinition) -> Dictionary:
	if level.cover_positions.size() != level.cover_sizes.size():
		return {"ok": false, "reason": "cover position and size arrays disagree"}
	if not level.is_inside(level.player_spawn, 1.0):
		return {"ok": false, "reason": "player spawn is outside the chamber"}
	if not level.is_inside(level.goal_position, 1.0):
		return {"ok": false, "reason": "goal is outside the chamber"}
	if level.is_blocked(level.player_spawn, BODY_RADIUS):
		return {"ok": false, "reason": "player spawn is inside cover"}
	if level.is_blocked(level.goal_position, BODY_RADIUS):
		return {"ok": false, "reason": "goal is inside cover"}
	if level.guard_routes.is_empty():
		return {"ok": false, "reason": "level has no guards"}

	for i in level.guard_routes.size():
		var route: PackedVector3Array = level.guard_routes[i]
		if route.size() < 2:
			return {"ok": false, "reason": "guard %d has no route" % i}
		for point in route:
			if level.is_blocked(point, GUARD_RADIUS):
				return {"ok": false, "reason": "guard %d has a waypoint in cover" % i}
			if not level.is_inside(point, 0.8):
				return {"ok": false, "reason": "guard %d turns outside the chamber" % i}
		# The movement code walks straight at the next waypoint, so every leg has
		# to be walkable in a straight line or the guard grinds against a block.
		for p in route.size():
			var from: Vector3 = route[p]
			var to: Vector3 = route[(p + 1) % route.size()]
			if not is_leg_clear(level, from, to, GUARD_RADIUS):
				return {"ok": false, "reason": "guard %d cannot walk leg %d" % [i, p]}

	if not is_reachable(level, level.player_spawn, level.goal_position):
		return {"ok": false, "reason": "goal cannot be reached from the spawn"}

	# Beyond "can it be played at all", these are the two ways a technically
	# valid layout still is not worth playing: an empty floor with nothing to
	# hide behind, and a goal sitting next to the spawn.
	var floor_area: float = level.room_size.x * level.room_size.y
	var covered := 0.0
	for size in level.cover_sizes:
		covered += size.x * size.z
	var density: float = covered / maxf(floor_area, 1.0)
	if density < MIN_COVER_DENSITY:
		return {"ok": false, "reason": "only %.0f%% cover, nothing to hide behind" % (density * 100.0)}
	if density > MAX_COVER_DENSITY:
		return {"ok": false, "reason": "%.0f%% cover, too little floor left" % (density * 100.0)}

	var diagonal: float = level.room_size.length()
	var separation: float = level.player_spawn.distance_to(level.goal_position)
	if separation < diagonal * MIN_SPAWN_GOAL_SPAN:
		return {"ok": false, "reason": "goal is only %.1f m from the spawn" % separation}
	return {"ok": true, "reason": ""}


## Straight-line walkability between two points, sampled against grown cover.
static func is_leg_clear(level: LevelDefinition, from: Vector3, to: Vector3, radius: float) -> bool:
	var span := to - from
	span.y = 0.0
	var distance := span.length()
	if distance < 0.001:
		return true
	var steps := int(ceil(distance / LEG_SAMPLE))
	for s in range(steps + 1):
		var point := from + span * (float(s) / float(steps))
		if level.is_blocked(point, radius) or not level.is_inside(point, 0.2):
			return false
	return true


## Flood fill across the free floor. This is the only honest reachability test:
## the straight-line checks say a guard can walk a leg, but only a fill proves
## the player can get from one end of the chamber to the other at all.
static func is_reachable(level: LevelDefinition, from: Vector3, to: Vector3) -> bool:
	var columns := int(ceil(level.room_size.x / CELL))
	var rows := int(ceil(level.room_size.y / CELL))
	if columns <= 0 or rows <= 0:
		return false

	var blocked := PackedByteArray()
	blocked.resize(columns * rows)
	for cz in rows:
		for cx in columns:
			var point := _cell_centre(level, cx, cz)
			blocked[cz * columns + cx] = 1 if level.is_blocked(point, BODY_RADIUS) else 0

	var start := _cell_of(level, from, columns, rows)
	var target := _cell_of(level, to, columns, rows)
	if start.x < 0 or target.x < 0:
		return false
	if blocked[start.y * columns + start.x] == 1 or blocked[target.y * columns + target.x] == 1:
		return false

	var seen := PackedByteArray()
	seen.resize(columns * rows)
	var queue: Array[Vector2i] = [start]
	seen[start.y * columns + start.x] = 1
	while not queue.is_empty():
		var cell: Vector2i = queue.pop_back()
		if cell == target:
			return true
		for step in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var next: Vector2i = cell + step
			if next.x < 0 or next.y < 0 or next.x >= columns or next.y >= rows:
				continue
			var index: int = next.y * columns + next.x
			if seen[index] == 1 or blocked[index] == 1:
				continue
			seen[index] = 1
			queue.append(next)
	return false


# --- layout ---------------------------------------------------------------


static func _lay_out(rng: RandomNumberGenerator, level_seed: int, archetype: int) -> LevelDefinition:
	var level := LevelDefinition.new()
	level.level_seed = level_seed
	match archetype:
		Archetype.CORRIDOR_GRID:
			level.archetype = "corridor_grid"
			level.display_name = "Service Lattice %02d" % (absi(level_seed) % 100)
			level.room_size = Vector2(rng.randf_range(28.0, 36.0), rng.randf_range(24.0, 30.0))
			_lay_out_corridor_grid(level, rng)
		Archetype.CHAMBERS:
			level.archetype = "chambers"
			level.display_name = "Sector Block %02d" % (absi(level_seed) % 100)
			level.room_size = Vector2(rng.randf_range(30.0, 38.0), rng.randf_range(26.0, 32.0))
			_lay_out_chambers(level, rng)
		_:
			level.archetype = "offset_rows"
			level.display_name = "Training Chamber %02d" % (absi(level_seed) % 100)
			level.room_size = Vector2(rng.randf_range(28.0, 34.0), rng.randf_range(22.0, 28.0))
			_lay_out_offset_rows(level, rng)
	# Camera pulls back for larger areas so the whole layout stays framed.
	level.camera_height = 26.0 + maxf(level.room_size.x, level.room_size.y) * 0.62
	return level


## Rows of wide blocks with the gaps staggered between rows, so crossing the
## chamber means weaving. This is the shape the original test chamber used.
static func _lay_out_offset_rows(level: LevelDefinition, rng: RandomNumberGenerator) -> void:
	var half_x: float = level.room_size.x * 0.5
	var rows := rng.randi_range(3, 4)
	var depth: float = level.room_size.y / float(rows + 1)
	for row in rows:
		var z: float = -level.room_size.y * 0.5 + depth * (row + 1)
		# Alternating the run's starting offset is what staggers the gaps.
		var cursor: float = -half_x + rng.randf_range(0.5, 2.5) + (0.0 if row % 2 == 0 else 3.5)
		while cursor < half_x - 3.0:
			var width: float = rng.randf_range(4.5, 7.0)
			width = minf(width, half_x - 1.0 - cursor)
			if width < 3.0:
				break
			_add_cover(
				level,
				Vector3(cursor + width * 0.5, 0.0, z),
				Vector3(width, 3.6, rng.randf_range(3.2, 4.6))
			)
			cursor += width + rng.randf_range(2.8, 4.2)


## A lattice of smaller blocks. Many short sightlines and many routes, which
## favours reading guard timing over committing to one long corridor.
static func _lay_out_corridor_grid(level: LevelDefinition, rng: RandomNumberGenerator) -> void:
	var columns := rng.randi_range(3, 4)
	var rows := rng.randi_range(3, 4)
	var step_x: float = level.room_size.x / float(columns + 1)
	var step_z: float = level.room_size.y / float(rows + 1)
	for cx in columns:
		for cz in rows:
			# Punching out roughly one block in six keeps the lattice from
			# reading as a uniform grid of identical pillars.
			if rng.randf() < 0.16:
				continue
			var centre := Vector3(
				-level.room_size.x * 0.5 + step_x * (cx + 1) + rng.randf_range(-0.7, 0.7),
				0.0,
				-level.room_size.y * 0.5 + step_z * (cz + 1) + rng.randf_range(-0.7, 0.7)
			)
			_add_cover(
				level,
				centre,
				Vector3(rng.randf_range(3.0, 4.6), 3.6, rng.randf_range(3.0, 4.6))
			)


## Two or three large masses splitting the area into sub-rooms joined by gaps,
## for areas that should feel like separate spaces rather than one open floor.
static func _lay_out_chambers(level: LevelDefinition, rng: RandomNumberGenerator) -> void:
	var half_x: float = level.room_size.x * 0.5
	var half_z: float = level.room_size.y * 0.5
	var divider_z: float = rng.randf_range(-3.0, 3.0)
	var thickness := 3.2

	# A long spine across the chamber, broken by one doorway.
	var door_x: float = rng.randf_range(-half_x * 0.45, half_x * 0.45)
	var door_width: float = rng.randf_range(3.6, 5.0)
	var left_span: float = (door_x - door_width * 0.5) - (-half_x)
	var right_span: float = half_x - (door_x + door_width * 0.5)
	if left_span > 2.0:
		_add_cover(level, Vector3(-half_x + left_span * 0.5, 0.0, divider_z), Vector3(left_span, 3.6, thickness), true)
	if right_span > 2.0:
		_add_cover(level, Vector3(half_x - right_span * 0.5, 0.0, divider_z), Vector3(right_span, 3.6, thickness), true)

	# Freestanding masses on each side of the spine give cover inside each half.
	for side in [-1.0, 1.0]:
		var count := rng.randi_range(1, 2)
		for i in count:
			var z: float = divider_z + side * rng.randf_range(4.5, half_z - 4.0)
			var centre := Vector3(rng.randf_range(-half_x + 4.0, half_x - 4.0), 0.0, z)
			_add_cover(
				level,
				centre,
				Vector3(rng.randf_range(4.0, 6.5), 3.6, rng.randf_range(3.0, 4.2))
			)


## `anchored` blocks are allowed to meet the shell. Freestanding cover must not,
## because a block sealed against a wall is cover you cannot walk around; a
## dividing wall with a doorway in it is exactly that on purpose.
static func _add_cover(
	level: LevelDefinition, centre: Vector3, size: Vector3, anchored: bool = false
) -> void:
	var half_x: float = level.room_size.x * 0.5
	var half_z: float = level.room_size.y * 0.5
	if not anchored:
		if absf(centre.x) + size.x * 0.5 > half_x - 1.2:
			return
		if absf(centre.z) + size.z * 0.5 > half_z - 1.2:
			return
	elif absf(centre.x) + size.x * 0.5 > half_x or absf(centre.z) + size.z * 0.5 > half_z:
		return
	for i in level.cover_positions.size():
		# Overlapping blocks merge into shapes the layout never intended.
		if level.cover_rect(i).grow(1.6).intersects(
			Rect2(centre.x - size.x * 0.5, centre.z - size.z * 0.5, size.x, size.z)
		):
			return
	level.cover_positions.append(centre)
	level.cover_sizes.append(size)


# --- objectives -----------------------------------------------------------


## Spawn and goal go in opposite corners, then get nudged to the nearest free
## spot. Corners are the furthest apart two points in the chamber can be, which
## is what forces a route across the whole layout.
static func _place_objectives(level: LevelDefinition, rng: RandomNumberGenerator) -> void:
	var half_x: float = level.room_size.x * 0.5
	var half_z: float = level.room_size.y * 0.5
	var flip: float = 1.0 if rng.randf() < 0.5 else -1.0
	var inset := SHELL_CLEARANCE + 0.6
	level.player_spawn = _nearest_free(
		level, Vector3(-half_x + inset, 0.0, (half_z - inset) * flip)
	)
	level.goal_position = _nearest_free(
		level, Vector3(half_x - inset, 0.0, -(half_z - inset) * flip)
	)


## Spirals outward from a preferred point until it finds standing room.
static func _nearest_free(level: LevelDefinition, preferred: Vector3, radius: float = BODY_RADIUS) -> Vector3:
	if level.is_inside(preferred, SHELL_CLEARANCE) and not level.is_blocked(preferred, radius):
		return preferred
	for ring in range(1, 40):
		var distance: float = ring * 0.6
		for slice in 16:
			var angle: float = TAU * float(slice) / 16.0
			var candidate := preferred + Vector3(cos(angle), 0.0, sin(angle)) * distance
			if level.is_inside(candidate, SHELL_CLEARANCE) and not level.is_blocked(candidate, radius):
				return candidate
	return preferred


# --- guards ---------------------------------------------------------------


## Builds one patrol per guard as a chain of straight, walkable legs, then
## retraces it. Retracing rather than closing the loop directly is what keeps
## the route honest without pathfinding: every leg has already been proven
## walkable in both directions.
static func _place_guards(level: LevelDefinition, rng: RandomNumberGenerator) -> void:
	level.guard_routes.clear()
	var area: float = level.room_size.x * level.room_size.y
	var wanted: int = clampi(int(area / 320.0), 1, 3)

	var candidates := _free_points(level, rng)
	if candidates.is_empty():
		return

	for guard in wanted:
		var route := _build_route(level, candidates, rng)
		if route.size() >= 2:
			level.guard_routes.append(route)
	if level.guard_routes.is_empty() and candidates.size() >= 2:
		# Degenerate layout: give one guard the shortest legal there-and-back.
		for i in candidates.size():
			for j in range(i + 1, candidates.size()):
				if is_leg_clear(level, candidates[i], candidates[j], GUARD_RADIUS):
					level.guard_routes.append(PackedVector3Array([candidates[i], candidates[j]]))
					return


## Every standing spot on a coarse lattice, shuffled so routes differ per seed.
static func _free_points(level: LevelDefinition, rng: RandomNumberGenerator) -> Array[Vector3]:
	var points: Array[Vector3] = []
	var step := 2.5
	var x: float = -level.room_size.x * 0.5 + SHELL_CLEARANCE
	while x <= level.room_size.x * 0.5 - SHELL_CLEARANCE:
		var z: float = -level.room_size.y * 0.5 + SHELL_CLEARANCE
		while z <= level.room_size.y * 0.5 - SHELL_CLEARANCE:
			var point := Vector3(x, 0.0, z)
			if not level.is_blocked(point, GUARD_RADIUS):
				points.append(point)
			z += step
		x += step
	# Fisher-Yates, so the caller can just walk the list and still get variety.
	for i in range(points.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var swap: Vector3 = points[i]
		points[i] = points[j]
		points[j] = swap
	return points


static func _build_route(
	level: LevelDefinition, candidates: Array[Vector3], rng: RandomNumberGenerator
) -> PackedVector3Array:
	var wanted_legs := rng.randi_range(3, 5)
	for start_index in candidates.size():
		var chain: Array[Vector3] = [candidates[start_index]]
		for step in wanted_legs:
			var next: int = _next_leg(level, chain, candidates)
			if next < 0:
				break
			chain.append(candidates[next])
		if chain.size() < 3:
			continue
		var route := PackedVector3Array(chain)
		# Retrace the interior so the guard ends up back at its spawn.
		for i in range(chain.size() - 2, 0, -1):
			route.append(chain[i])
		return route
	return PackedVector3Array()


## Index of the furthest candidate still reachable in one straight walk, or -1.
## Reaching for the furthest one produces long deliberate patrol legs instead of
## a guard shuffling between adjacent points.
static func _next_leg(
	level: LevelDefinition, chain: Array[Vector3], candidates: Array[Vector3]
) -> int:
	var from: Vector3 = chain[-1]
	var best := -1
	var best_distance := 0.0
	for i in candidates.size():
		var candidate: Vector3 = candidates[i]
		if chain.has(candidate):
			continue
		var distance: float = from.distance_to(candidate)
		if distance < 4.0 or distance <= best_distance:
			continue
		if not is_leg_clear(level, from, candidate, GUARD_RADIUS):
			continue
		best = i
		best_distance = distance
	return best


# --- grid helpers ---------------------------------------------------------


static func _cell_centre(level: LevelDefinition, cx: int, cz: int) -> Vector3:
	return Vector3(
		-level.room_size.x * 0.5 + (cx + 0.5) * CELL,
		0.0,
		-level.room_size.y * 0.5 + (cz + 0.5) * CELL
	)


static func _cell_of(level: LevelDefinition, point: Vector3, columns: int, rows: int) -> Vector2i:
	var cx := int(floor((point.x + level.room_size.x * 0.5) / CELL))
	var cz := int(floor((point.z + level.room_size.y * 0.5) / CELL))
	if cx < 0 or cz < 0 or cx >= columns or cz >= rows:
		return Vector2i(-1, -1)
	return Vector2i(cx, cz)
