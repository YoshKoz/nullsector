class_name LevelLibrary
extends RefCounted
## The facility's areas, in order.
##
## Index 0 is the hand-tuned chamber the stealth loop was built against, and it
## stays authored on purpose: the generator is judged against it, so it must not
## be produced by it. Everything after is generated from a fixed seed, which
## means the same index always yields the same area on every machine and in
## every test run, while still being layouts nobody placed by hand.

## Fixed seeds rather than sequential integers, so neighbouring areas do not
## come out as near-identical variations of one another.
const AREA_SEEDS: Array[int] = [40507, 91183, 22764, 68390, 15528, 77241]

const AREA_ARCHETYPES: Array[int] = [
	LevelGenerator.Archetype.CORRIDOR_GRID,
	LevelGenerator.Archetype.CHAMBERS,
	LevelGenerator.Archetype.OFFSET_ROWS,
	LevelGenerator.Archetype.CORRIDOR_GRID,
	LevelGenerator.Archetype.CHAMBERS,
	LevelGenerator.Archetype.OFFSET_ROWS,
]

## Each area gets its own cold and sensor tint, which is most of what makes one
## part of the facility feel like somewhere other than the last.
const AREA_PALETTES: Array[Color] = [
	Color(0.30, 0.52, 0.78),
	Color(0.36, 0.46, 0.72),
	Color(0.26, 0.56, 0.70),
	Color(0.40, 0.44, 0.66),
	Color(0.24, 0.50, 0.76),
	Color(0.34, 0.58, 0.72),
]


static func area_count() -> int:
	return AREA_SEEDS.size() + 1


## Area 0 is the authored chamber; 1 and up are generated.
static func area(index: int) -> LevelDefinition:
	if index <= 0:
		return training_chamber()
	var slot: int = (index - 1) % AREA_SEEDS.size()
	var level := LevelGenerator.generate(AREA_SEEDS[slot], AREA_ARCHETYPES[slot])
	level.display_name = "Area %02d // %s" % [index, level.archetype.to_upper()]
	level.sensor_color = AREA_PALETTES[slot]
	return level


## The original test chamber, kept exactly as it was tuned.
##
## Three offset rows of chunky blocks form a compact S-route: the alternating
## gaps create several viable paths, but the guard's loop crosses both the
## central junction and the final approach.
static func training_chamber() -> LevelDefinition:
	var level := LevelDefinition.new()
	level.display_name = "Training Chamber"
	level.archetype = "authored"
	level.room_size = Vector2(30.0, 24.0)
	level.wall_height = 5.5
	level.wall_thickness = 1.35
	# Moved in off the west wall. The original corner spawn at (-12, 0, 9) sits
	# in a strip along the west wall where bodies are not drawn from the fixed
	# camera, so the mission opened with the operative invisible. See
	# `docs/known-issues.md`.
	level.player_spawn = Vector3(-9.0, 0.0, 9.5)
	level.goal_position = Vector3(12.0, 0.0, -9.7)
	level.goal_size = Vector3(2.5, 0.2, 2.5)
	level.camera_height = 34.0

	level.cover_positions = [
		Vector3(-8.0, 0.0, 5.5),
		Vector3(1.0, 0.0, 5.5),
		Vector3(10.5, 0.0, 5.5),
		Vector3(-11.0, 0.0, -1.0),
		Vector3(-2.5, 0.0, -1.0),
		Vector3(8.0, 0.0, -1.0),
		Vector3(-8.0, 0.0, -7.2),
		Vector3(2.0, 0.0, -7.2),
	]
	level.cover_sizes = [
		Vector3(6.0, 3.6, 4.5),
		Vector3(6.0, 3.6, 4.5),
		Vector3(5.0, 3.6, 4.5),
		Vector3(4.0, 3.6, 5.0),
		Vector3(7.0, 3.6, 4.0),
		Vector3(6.0, 3.6, 4.0),
		Vector3(6.0, 3.6, 3.2),
		Vector3(6.0, 3.6, 3.2),
	]

	# Two patrols, not six: a room this size reads clearly with one route to plan
	# around and one dedicated sentry to force a second decision, not a crowd.
	#
	# The main patrol walks the S-route and crosses both the central junction and
	# the final approach -- the timing puzzle the chamber was built to test.
	# The goal sentry then closes the one question that patrol leaves open: it
	# holds the direct approach to the extraction gate. Its cone only reaches the
	# doorway while it is near the middle of its own beat (see docs/missions.md),
	# so a patient player can walk it, but a mistimed player has two honest outs:
	# knock on the terminal at its north end to pull it away, or wait it out.
	level.guard_routes = [
		PackedVector3Array([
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
		]),
		PackedVector3Array([
			Vector3(13.8, 0.0, 2.2),
			Vector3(13.8, 0.0, -8.0),
		]),
	]
	return level


## Mission 2: a small, single-corridor puzzle built to ask a different question
## than the training chamber does. The chamber rewards staying unseen; this one
## is built so a glimpse is likely, and the test is whether the player reacts to
## it -- breaking sight before the guard's radio call lands -- rather than
## whether they avoided it altogether. See `docs/missions.md` for the full note.
static func signal_interlock() -> LevelDefinition:
	var level := LevelDefinition.new()
	level.display_name = "Signal Interlock"
	level.archetype = "authored"
	level.room_size = Vector2(18.0, 14.0)
	level.wall_height = 5.5
	level.wall_thickness = 1.35
	level.player_spawn = Vector3(-6.5, 0.0, 5.0)
	level.goal_position = Vector3(7.0, 0.0, -4.5)
	level.goal_size = Vector3(2.5, 0.2, 2.5)
	level.camera_height = 20.0
	level.camera_back = 4.5
	level.camera_fov = 52.0
	level.camera_look_offset_x = 2.5
	level.cold_color = Color(0.02, 0.035, 0.06)
	level.sensor_color = Color(0.24, 0.6, 0.46)

	level.cover_positions = [
		Vector3(-4.5, 0.0, 0.0),   # Interlock wall, west leaf.
		Vector3(4.5, 0.0, 0.0),    # Interlock wall, east leaf. 2 m gap between them.
		Vector3(0.0, 0.0, -5.0),   # Duck bay: cover just past the doorway.
		Vector3(-6.5, 0.0, 1.5),   # South cover: safe spot to learn wall-press.
	]
	level.cover_sizes = [
		Vector3(7.0, 3.6, 2.0),
		Vector3(7.0, 3.6, 2.0),
		Vector3(2.2, 3.6, 2.0),
		Vector3(3.0, 3.6, 2.5),
	]

	level.guard_routes = [
		PackedVector3Array([
			Vector3(-6.0, 0.0, -2.6),
			Vector3(6.0, 0.0, -2.6),
		]),
	]
	return level
