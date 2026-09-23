extends Node
## Headless verification of the Milestone 1 stealth systems.
##
## Run with:
##   godot --headless --path . res://tests/test_stealth.tscn
##
## It runs as a scene rather than a --script main loop, because replacing the
## main loop skips autoload registration and AlertManager would not exist.
##
## These assert the behaviours the milestone actually exists to prove, above all
## that breaking line of sight during a guard's radio call cancels the alert.

var _failures: int = 0
var _checks: int = 0

var _main: Node3D
var _room: Room
var _player: Player
var _guard: Guard

# An open corner of the room with no cover between the two points, so vision
# tests are not accidentally blocked by a partition.
const CLEAR_GUARD_POS := Vector3(-12.0, 0.0, -10.8)
const CLEAR_PLAYER_POS := Vector3(-7.0, 0.0, -10.8)

# The west-middle block crosses this line and is tall enough to break the
# eye-to-chest ray between these two points.
const BLOCKED_GUARD_POS := Vector3(-11.0, 0.0, 3.0)
const BLOCKED_PLAYER_POS := Vector3(-11.0, 0.0, -5.0)


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	_main = load("res://scenes/main.tscn").instantiate() as Node3D
	get_tree().root.add_child(_main)
	await get_tree().process_frame
	await get_tree().process_frame

	_room = _main.get_node("Room") as Room
	_player = _room.player
	_guard = _room.guard

	if _player == null or _guard == null:
		push_error("Scene did not spawn player and guard")
		AudioDirector.shutdown()
		await get_tree().create_timer(0.2).timeout
		get_tree().quit(1)
		return

	# Isolate single-guard scenarios from the additional live patrols.
	for sentry in _room.guards:
		if sentry != _guard:
			sentry.process_mode = Node.PROCESS_MODE_DISABLED
			sentry.collision_layer = 0
			sentry.collision_mask = 0

	# Pin the guard in place so tests control facing, not the patrol route.
	_guard.waypoints = [CLEAR_GUARD_POS]

	await _test_cone_detection()
	await _test_radio_interrupt_cancels_alert()
	await _test_radio_completion_raises_alert()
	await _test_prone_avoids_detection()
	await _test_cover_blocks_sight()
	await _test_visible_cone_stops_at_cover()
	await _test_noise_triggers_investigation()
	await _test_wall_knock_distracts_guard()
	await _test_wall_press_switches_to_corner_camera()
	_test_prone_is_silent()
	_test_player_stances_match_plan()
	_test_room_proportions_and_goal_readability()
	await _test_movement_noise_thresholds()
	await _test_alert_decays_through_states()
	await _test_goal_completes_mission()
	_test_level_framework()
	await _test_guard_pathfinding()
	await _test_solid_objects()
	await _test_missions()

	print("")
	if _failures == 0:
		print("PASS  %d/%d checks" % [_checks, _checks])
	else:
		print("FAIL  %d of %d checks failed" % [_failures, _checks])
	AudioDirector.shutdown()
	await get_tree().create_timer(0.2).timeout
	get_tree().quit(1 if _failures > 0 else 0)


# --- tests ----------------------------------------------------------------


## The generator is only worth having if a level nobody has ever looked at can
## be trusted to be playable, so these check the guarantees rather than the
## output: every area validates, the same seed always yields the same area, and
## the validator actually rejects layouts that break those guarantees.
func _test_level_framework() -> void:
	_scenario("generated areas are playable, repeatable and checked")

	var invalid := ""
	for i in LevelLibrary.area_count():
		var area: LevelDefinition = LevelLibrary.area(i)
		var report: Dictionary = LevelGenerator.validate(area)
		if not report.ok:
			invalid = "%s: %s" % [area.display_name, report.reason]
	_check(LevelLibrary.area_count() >= 4, "the facility has several areas (%d)" % LevelLibrary.area_count())
	_check(invalid == "", "every library area passes validation (%s)" % invalid)
	_check(LevelLibrary.area(0).archetype == "authored", "area 0 is the hand-tuned chamber, not a generated one")

	# Same seed, same level: areas have to be identical across machines and runs
	# or nothing about a layout can be tuned, tested or reported.
	var first: LevelDefinition = LevelGenerator.generate(4242, LevelGenerator.Archetype.CORRIDOR_GRID)
	var again: LevelDefinition = LevelGenerator.generate(4242, LevelGenerator.Archetype.CORRIDOR_GRID)
	_check(first.cover_positions == again.cover_positions, "the same seed lays out the same cover")
	_check(first.guard_routes == again.guard_routes, "the same seed lays out the same patrols")
	var other: LevelDefinition = LevelGenerator.generate(4243, LevelGenerator.Archetype.CORRIDOR_GRID)
	_check(first.cover_positions != other.cover_positions, "a different seed lays out different cover")

	var failures := 0
	var reason := ""
	var attempts := 0
	for archetype in [
		LevelGenerator.Archetype.OFFSET_ROWS,
		LevelGenerator.Archetype.CORRIDOR_GRID,
		LevelGenerator.Archetype.CHAMBERS,
	]:
		for s in 20:
			var generated: LevelDefinition = LevelGenerator.generate(1000 + s * 37, archetype)
			var report: Dictionary = LevelGenerator.validate(generated)
			attempts += 1
			if not report.ok:
				failures += 1
				reason = str(report.reason)
	_check(failures == 0, "%d seeds across every archetype all generate playable areas (%s)" % [attempts, reason])

	# A validator that never rejects anything proves nothing about the levels it
	# passed, so each guarantee is checked against a level that breaks it.
	var sealed_in: LevelDefinition = LevelLibrary.training_chamber()
	sealed_in.cover_positions.append(sealed_in.goal_position)
	sealed_in.cover_sizes.append(Vector3(4.0, 3.6, 4.0))
	_check(not LevelGenerator.validate(sealed_in).ok, "a goal buried in cover is rejected")

	var walled_off: LevelDefinition = LevelLibrary.training_chamber()
	walled_off.cover_positions.append(Vector3(0.0, 0.0, 0.0))
	walled_off.cover_sizes.append(Vector3(walled_off.room_size.x, 3.6, walled_off.room_size.y))
	_check(not LevelGenerator.validate(walled_off).ok, "an area with no route from spawn to goal is rejected")

	var bare: LevelDefinition = LevelLibrary.training_chamber()
	bare.cover_positions.clear()
	bare.cover_sizes.clear()
	_check(not LevelGenerator.validate(bare).ok, "an empty floor with no cover is rejected")

	var trivial: LevelDefinition = LevelLibrary.training_chamber()
	trivial.goal_position = trivial.player_spawn + Vector3(1.0, 0.0, 0.0)
	_check(not LevelGenerator.validate(trivial).ok, "a goal next to the spawn is rejected")

	# Bigger areas carry more patrols, which is the point of having areas at all.
	var populated := 0
	for i in LevelLibrary.area_count():
		if LevelLibrary.area(i).guard_count() > 1:
			populated += 1
	_check(populated > 0, "larger areas field more than one patrol (%d of %d)" % [populated, LevelLibrary.area_count()])


func _test_cone_detection() -> void:
	_scenario("suspicion fills when the player stands in the cone")
	await _setup_clear_sightline()
	await _wait(0.2)
	var early: float = _guard.vision.suspicion
	_check(early > 0.0, "suspicion starts rising within 0.2s (got %.2f)" % early)
	_check(early < 1.0, "detection is gradual, not instant (got %.2f)" % early)

	await _wait(1.0)
	_check(_guard.vision.suspicion >= 1.0, "fully spotted after ~1.2s")
	_check(
		_guard.state == Guard.State.RADIOING,
		"guard begins radio call, not an instant alert (state %s)" % _guard.state_name()
	)
	_check(
		AlertManager.state == AlertManager.State.NORMAL,
		"facility is still NORMAL while the call is in progress"
	)


func _test_radio_interrupt_cancels_alert() -> void:
	_scenario("breaking line of sight during the radio call cancels the alert")
	await _setup_clear_sightline()
	await _wait(1.0)
	if not _check(_guard.state == Guard.State.RADIOING, "guard reached RADIOING"):
		return

	# The escape: get out of sight before the call lands.
	_player.global_position = Vector3(12.0, 0.1, 10.0)
	await _wait(0.2)

	_check(
		AlertManager.state == AlertManager.State.NORMAL,
		"no alert was raised (state %s)" % AlertManager.state_name()
	)
	_check(
		_guard.state == Guard.State.SEARCH,
		"guard switches to SEARCH instead (state %s)" % _guard.state_name()
	)


func _test_radio_completion_raises_alert() -> void:
	_scenario("staying visible through the whole call raises the alert")
	await _setup_clear_sightline()
	# Detection (~0.6s) plus the full radio window (1.5s), with margin.
	await _wait(2.6)
	_check(
		AlertManager.state == AlertManager.State.ALERT,
		"facility went to ALERT (state %s)" % AlertManager.state_name()
	)
	_check(AlertManager.is_radar_jammed(), "radar is jammed during ALERT")
	_check(_main.result == 2, "sneaking mission failed on alert (result %d)" % _main.result)


func _test_prone_avoids_detection() -> void:
	_scenario("going prone shrinks sight range enough to break detection")
	# 9 m out: inside the 14 m standing range, outside the 6.3 m prone range.
	var far_pos := Vector3(-3.0, 0.1, -10.8)

	await _setup_clear_sightline(far_pos)
	await _wait(0.8)
	var standing: float = _guard.vision.suspicion
	_check(standing > 0.0, "standing at 9 m is detected (susp %.2f)" % standing)

	await _setup_clear_sightline(far_pos)
	_player.stance = Player.Stance.PRONE
	_player._apply_stance()
	await _wait(0.8)
	var prone: float = _guard.vision.suspicion
	_check(prone == 0.0, "prone at 9 m is not detected (susp %.2f)" % prone)
	_player.stance = Player.Stance.STAND
	_player._apply_stance()


func _test_cover_blocks_sight() -> void:
	_scenario("a partition between guard and player blocks the sight ray")
	_reset()
	_guard.waypoints = [BLOCKED_GUARD_POS]
	_guard.global_position = BLOCKED_GUARD_POS + Vector3.UP * 0.1
	_guard.rotation.y = 0.0  # forward is -Z, straight at the crate
	_player.global_position = BLOCKED_PLAYER_POS + Vector3.UP * 0.1
	await _wait(0.8)
	_check(
		_guard.vision.suspicion == 0.0,
		"suspicion stays at zero behind cover (got %.2f)" % _guard.vision.suspicion
	)
	_check(not _guard.vision.has_line_of_sight, "sensor reports no line of sight")
	_guard.waypoints = [CLEAR_GUARD_POS]


func _test_noise_triggers_investigation() -> void:
	_scenario("a loud footstep behind a guard makes it investigate")
	_reset()
	_guard.global_position = CLEAR_GUARD_POS + Vector3.UP * 0.1
	_guard.rotation.y = 0.0
	# Well out of sight, so only hearing can be responsible.
	_player.global_position = Vector3(12.0, 0.1, 10.0)
	await _wait(0.2)

	var noise_at := CLEAR_GUARD_POS + Vector3(3.0, 0.0, 0.0)
	NoiseBus.emit_noise(noise_at, Player.NOISE_RUN)
	await _wait(0.2)

	_check(
		_guard.state == Guard.State.SUSPICIOUS,
		"guard investigates the noise (state %s)" % _guard.state_name()
	)


func _test_wall_knock_distracts_guard() -> void:
	_scenario("knocking on nearby cover draws a guard to the impact point")
	_reset()
	var guard_pos := Vector3(-11.0, 0.0, -10.0)
	_guard.waypoints = [guard_pos]
	_guard.global_position = guard_pos + Vector3.UP * 0.1
	_guard.rotation.y = 0.0
	# Stand just south of the west-middle block and face north into its edge.
	_player.global_position = Vector3(-11.0, 0.1, -4.2)
	_player.rotation.y = PI
	_player._knock_cooldown = 0.0
	await _wait(0.1)

	_check(_player.try_knock(), "E action finds adjacent cover")
	await _wait(0.2)
	_check(NoiseBus.last_radius == Player.NOISE_KNOCK, "knock emits a 12 m distraction")
	_check(
		_guard.state == Guard.State.SUSPICIOUS,
		"guard investigates the knock (state %s)" % _guard.state_name()
	)
	_check(not _player.try_knock(), "knock cooldown prevents sound spam")


func _test_wall_press_switches_to_corner_camera() -> void:
	_scenario("pressing into cover switches to its nearest corner view")
	_reset()
	# Partition3 has its south face at z=-3.5 and ends at x=-13 and x=-9.
	_player.global_position = Vector3(-11.8, 0.1, -3.85)
	await get_tree().physics_frame
	_player._update_wall_press(Vector3.FORWARD * -1.0)
	_room._update_camera_mode(0.0)

	_check(_player.is_wall_pressed, "movement into adjacent cover enters wall-press")
	_check(_player.wall_normal.z < -0.9, "wall contact records the outward face normal")
	_check(
		absf(_player.wall_corner_position.x + 13.0) < 0.1,
		"peek selects the closer physical end of the cover block"
	)
	_check(_room.peek_camera.current, "blend camera becomes current without a cut")
	_check(
		_room.peek_camera.global_transform.is_equal_approx(_room.camera.global_transform),
		"corner transition begins exactly at the overhead camera"
	)
	var overhead_position := _room.camera.global_position
	_room._update_camera_mode(_room.camera_transition_duration * 0.5)
	var halfway_position := _room.peek_camera.global_position
	_check(
		not halfway_position.is_equal_approx(overhead_position)
		and not halfway_position.is_equal_approx(_room._peek_target_transform.origin),
		"camera occupies an intermediate position midway through the transition"
	)
	_room._update_camera_mode(_room.camera_transition_duration * 0.5)
	# The settled position is the aim point after the wall clamp, which is not
	# the stored target whenever geometry stands in the way, so this asserts the
	# move finished rather than comparing against the raw target.
	var settled := _room.peek_camera.global_position
	_check(
		not settled.is_equal_approx(overhead_position),
		"camera completes the eased shift to the corner view"
	)
	_room._update_camera_mode(1.0 / 60.0)
	_check(
		_room.peek_camera.global_position.distance_to(settled) < 0.02,
		"a settled corner camera holds still instead of oscillating"
	)
	_check(
		_player._camera_relative(Vector2(0.0, -1.0)).is_equal_approx(
			Basis(Vector3.UP, _room.camera.global_rotation.y) * Vector3(0.0, 0.0, -1.0)
		),
		"corner view does not rotate movement controls"
	)

	_player.clear_wall_press()
	var settled_corner_position := _room.peek_camera.global_position
	_room._update_camera_mode(1.0 / 60.0)
	_check(
		_room.peek_camera.global_position.is_equal_approx(settled_corner_position),
		"one missed wall-contact frame does not reverse the camera"
	)
	_room._update_camera_mode(_room.camera_transition_duration * 0.5)
	_check(_room.peek_camera.current, "corner camera remains active while blending out")
	_room._update_camera_mode(_room.camera_transition_duration * 0.5)
	_check(_room.camera.current, "releasing the wall restores the overhead camera")
	_test_corner_camera_stays_in_the_room()


## The corner composition switches beyond the midpoint without jitter
## or settling inside solid geometry.
func _test_corner_camera_stays_in_the_room() -> void:
	_scenario("the corner camera switches at the midpoint and stays outside walls")
	_reset()
	# Partition4 spans x=-6..1 with its south face at z=1.0. Its midpoint is the
	# worst case: both ends are equidistant there.
	var press := Vector3(0.0, 0.0, -1.0)
	_player.global_position = Vector3(-2.6, 0.1, 1.45)
	_player.clear_wall_press()
	_player._update_wall_press(press)
	var corner_before: Vector3 = _player.wall_corner_position
	_check(_player.is_wall_pressed, "pressing the middle of a long wall anchors normally")

	# Jitter back and forth across the midpoint, which is what the operative does
	# while lining up a peek.
	var switches := 0
	for i in 40:
		_player.global_position.x = -2.5 + (0.06 if i % 2 == 0 else -0.06)
		_player.global_position.y = 0.001 + i * 0.0001
		_player._update_wall_press(press)
		if not _player.wall_corner_position.is_equal_approx(corner_before):
			switches += 1
			corner_before = _player.wall_corner_position
	_check(switches == 0, "jitter inside the midpoint dead zone never flips the watched end (%d)" % switches)

	# Walking beyond the midpoint switches ends during the same wall press.
	_player.global_position = Vector3(-2.6, 0.1, 1.45)
	_player.clear_wall_press()
	_player._update_wall_press(press)
	var start_corner: Vector3 = _player.wall_corner_position
	_room._update_camera_mode(_room.camera_transition_duration)
	var previous_camera := _room.peek_camera.global_transform
	var worst_camera_step := 0.0
	var total_camera_travel := 0.0
	var inside_solid := ""
	# Stay within Partition4's -6..1 span; leaving the wall correctly exits the
	# press and returns to the overhead camera, which is a separate behaviour.
	for i in 80:
		_player.global_position.x += 0.02
		_player._update_wall_press(press)
		_room._update_camera_mode(1.0 / 60.0)
		var camera_step := _room.peek_camera.global_position.distance_to(previous_camera.origin)
		worst_camera_step = maxf(worst_camera_step, camera_step)
		total_camera_travel += camera_step
		previous_camera = _room.peek_camera.global_transform
		# Only the settled view matters. The camera crosses a block's top corner
		# on its way down from overhead, which is a fast transit, not a resting
		# place, and clamping it there would drag the overhead camera too.
		if _room._peek_blend >= 1.0:
			var solid := _solid_containing(_room.peek_camera.global_position)
			if solid != "":
				inside_solid = solid
	_check(
		_player.wall_corner_position.x > start_corner.x + 6.0,
		"crossing the midpoint selects the opposite corner without releasing"
	)
	_check(
		total_camera_travel > 0.25 and worst_camera_step < 0.15,
		"corner shot follows smoothly (travel %.3f m, worst step %.3f m)"
		% [total_camera_travel, worst_camera_step]
	)
	_check(
		inside_solid == "",
		"the corner camera never sits inside solid geometry (entered %s)" % inside_solid
	)
	_player.clear_wall_press()
	_room._update_camera_mode(_room.camera_transition_duration)
	_room._update_camera_mode(_room.camera_transition_duration)
	_test_pressed_camera_never_oscillates()


## Two ways the contextual camera used to shake once it had settled, both of
## which read in play as the view vibrating rather than as anything obviously
## wrong: a wall clamp that fed its own next input, and a press that dropped and
## re-entered on alternate frames at the outside corner of a block.
func _test_pressed_camera_never_oscillates() -> void:
	_scenario("a settled wall press holds a steady camera on every face and corner")
	_reset()

	var cases: Array = []
	for i in _room.partition_positions.size():
		var centre: Vector3 = _room.partition_positions[i]
		var size: Vector3 = _room.partition_sizes[i]
		for along in [-0.3, 0.0, 0.3]:
			cases.append([Vector3(centre.x + size.x * along, 0.1, centre.z + size.z * 0.5 + 0.45), Vector3(0, 0, -1)])
			cases.append([Vector3(centre.x + size.x * along, 0.1, centre.z - size.z * 0.5 - 0.45), Vector3(0, 0, 1)])
			cases.append([Vector3(centre.x + size.x * 0.5 + 0.45, 0.1, centre.z + size.z * along), Vector3(-1, 0, 0)])
			cases.append([Vector3(centre.x - size.x * 0.5 - 0.45, 0.1, centre.z + size.z * along), Vector3(1, 0, 0)])
		# Standing off an outside corner and pushing into it diagonally.
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				cases.append([
					Vector3(centre.x + (size.x * 0.5 + 0.4) * sx, 0.1, centre.z + (size.z * 0.5 + 0.4) * sz),
					Vector3(-sx, 0, -sz).normalized(),
				])

	var oscillating := 0
	var flapping := 0
	var worst_step := 0.0
	for case in cases:
		_player.clear_wall_press()
		_player.global_position = case[0]
		_room._peek_blend = 0.0
		_room._peek_contact_grace_left = 0.0
		_room._peek_clamp_fraction = 1.0
		_room._peek_latched = false
		_room._peek_target_transform = _room.camera.global_transform
		var previous := Vector3.ZERO
		var max_step := 0.0
		var drops := 0
		for frame in 160:
			_player._update_wall_press(case[1])
			_room._update_camera_mode(1.0 / 60.0)
			if not _player.is_wall_pressed:
				drops += 1
			if frame > 120:
				max_step = maxf(max_step, _room.peek_camera.global_position.distance_to(previous))
			previous = _room.peek_camera.global_position
		if max_step > 0.02:
			oscillating += 1
		# A press that neither holds for the whole run nor fails for the whole
		# run is entering and leaving, which is the alternating-frame bug.
		if drops > 0 and drops < 160:
			flapping += 1
		worst_step = maxf(worst_step, max_step)

	_check(
		oscillating == 0,
		"no press position leaves the camera oscillating (%d of %d, worst %.3f m/frame)"
		% [oscillating, cases.size(), worst_step]
	)
	_check(
		flapping == 0,
		"no press position enters and drops on alternate frames (%d of %d)" % [flapping, cases.size()]
	)
	_player.clear_wall_press()
	_room._update_camera_mode(_room.camera_transition_duration)
	_room._update_camera_mode(_room.camera_transition_duration)


## Names the world box containing a point, or "" if it is in open space. Every
## surface in the chamber is a single-sided box, so a camera inside one sees
## straight through it.
func _solid_containing(point: Vector3) -> String:
	for child in _room.get_children():
		var body := child as StaticBody3D
		if body == null:
			continue
		var collider := body.get_node_or_null("Collision") as CollisionShape3D
		if collider == null or not collider.shape is BoxShape3D:
			continue
		var local: Vector3 = collider.to_local(point)
		var half: Vector3 = (collider.shape as BoxShape3D).size * 0.5
		if absf(local.x) <= half.x and absf(local.y) <= half.y and absf(local.z) <= half.z:
			return body.name
	return ""


func _test_prone_is_silent() -> void:
	_scenario("crawling emits no noise at all")
	_reset()
	_player.stance = Player.Stance.PRONE
	_player._apply_stance()
	_player.current_speed = 0.8
	_check(_player.get_noise_radius() == 0.0, "prone noise radius is 0")

	_player.stance = Player.Stance.CROUCH
	_player._apply_stance()
	_check(
		_player.get_noise_radius() == Player.NOISE_CROUCH,
		"crouching is quiet but audible (%.1f m)" % _player.get_noise_radius()
	)

	_player.stance = Player.Stance.STAND
	_player.is_running = true
	_player._apply_stance()
	_check(
		_player.get_noise_radius() == Player.NOISE_RUN,
		"running is loud (%.1f m)" % _player.get_noise_radius()
	)
	_player.is_running = false


func _test_player_stances_match_plan() -> void:
	_scenario("stance speeds and collider heights match the milestone plan")
	_reset()
	_player.stance = Player.Stance.STAND
	_player.is_running = false
	_player._apply_stance()
	_check(_player._stance_speed() == Player.SPEED_WALK, "walking speed is 2.6 m/s")
	_check(_player._stance_height() == Player.HEIGHT_STAND, "standing height is 1.8 m")

	_player.is_running = true
	_check(_player._stance_speed() == Player.SPEED_RUN, "running speed is 5.0 m/s")

	_player.stance = Player.Stance.CROUCH
	_player.is_running = false
	_player._apply_stance()
	_check(_player._stance_speed() == Player.SPEED_CROUCH, "crouch speed is 1.6 m/s")
	_check(_player._stance_height() == Player.HEIGHT_CROUCH, "crouch height is 1.2 m")

	_player.stance = Player.Stance.PRONE
	_player._apply_stance()
	_check(_player._stance_speed() == Player.SPEED_PRONE, "prone speed is 0.8 m/s")
	_check(_player._stance_height() == Player.HEIGHT_PRONE, "prone height is 0.5 m")

	_player.stance = Player.Stance.STAND
	_player._apply_stance()


func _test_room_proportions_and_goal_readability() -> void:
	_scenario("the large chamber has substantial walls and a visible objective")
	_check(
		_room.wall_height >= Player.HEIGHT_STAND * 3.0,
		"walls are at least three standing players tall (%.1f m)" % _room.wall_height
	)
	_check(_room.wall_thickness >= 1.25, "boundary walls are visibly thick (%.2f m)" % _room.wall_thickness)
	var north_mesh := _room.get_node("WallNorth/Mesh") as MeshInstance3D
	_check(
		north_mesh != null and is_equal_approx((north_mesh.mesh as BoxMesh).size.y, _room.wall_height),
		"rendered wall geometry matches the configured height"
	)
	_check(_room.has_node("Goal/GoalBeacon"), "goal has a room-scale extraction beacon")
	_check(_room.partition_sizes.size() >= 8, "room has a full set of modular cover blocks")
	var chunky_partitions := 0
	for i in _room.partition_sizes.size():
		var size: Vector3 = _room.partition_sizes[i]
		if minf(size.x, size.z) >= 3.0 and size.y >= Player.HEIGHT_STAND * 1.75:
			chunky_partitions += 1
		_check(_room.has_node("Partition%d" % i), "partition %d has physical geometry" % i)
		_check(_room.has_node("Partition%d/Outline" % i), "partition %d has a luminous top outline" % i)
	_check(
		chunky_partitions == _room.partition_sizes.size(),
		"every partition is a tall, thick cover volume (%d/%d)"
		% [chunky_partitions, _room.partition_sizes.size()]
	)
	_check(_room.has_node("Goal/GoalFrameTop"), "goal is framed as a visible extraction gate")
	_check(_room.is_in_group("room"), "room geometry is exposed to the Soliton radar")

	# At this pitch the view direction is close to the world up vector look_at
	# resolves roll against, so any sideways aim tips the whole chamber on screen
	# and takes the movement controls with it.
	var basis: Basis = _room.camera.global_transform.basis
	_check(
		basis.x.is_equal_approx(Vector3.RIGHT),
		"overhead camera is not rolled: world +X is exactly screen right (%s)" % basis.x.snappedf(0.001)
	)
	_check(
		absf(_room.camera.global_rotation.y) < 0.0001,
		"overhead camera has no yaw, so WASD lines up with the screen"
	)
	_test_set_dressing()


## Set dressing is the one part of the room loaded from disk, so a missing or
## renamed asset fails silently as a push_warning at runtime. These checks turn
## that into a test failure, and pin the two rules the dressing must obey: it
## stays solid, and its bounds never overlap walls or neighbouring props.
func _test_set_dressing() -> void:
	var dressing := _room.get_node_or_null("SetDressing")
	_check(dressing != null, "room has a set-dressing layer")
	if dressing == null:
		return

	var props := dressing.get_children()
	_check(props.size() >= 8, "set dressing places a full prop set (%d)" % props.size())

	var half_x: float = _room.room_size.x * 0.5
	var half_z: float = _room.room_size.y * 0.5
	var meshed := 0
	var overridden := 0
	var solid := 0
	var floor_level := 0
	var escaped := ""
	var sunk := ""
	for prop in props:
		var node := prop as Node3D
		if node == null:
			continue
		var meshes := node.find_children("*", "MeshInstance3D", true, false)
		if meshes.is_empty():
			_check(false, "%s failed to load its model" % node.name)
			continue
		meshed += 1

		# A prop reaching past the interior face of a wall pokes out the far side
		# of it, and one below its own anchor sinks into whatever it stands on.
		var bounds := AABB()
		for i in meshes.size():
			var mesh_instance := meshes[i] as MeshInstance3D
			var world_aabb: AABB = mesh_instance.global_transform * mesh_instance.get_aabb()
			bounds = world_aabb if i == 0 else bounds.merge(world_aabb)
		var high: Vector3 = bounds.position + bounds.size
		if (bounds.position.x < -half_x or high.x > half_x
				or bounds.position.z < -half_z or high.z > half_z):
			escaped = node.name
		if bounds.position.y < node.position.y - 0.001:
			sunk = node.name
		var all_overridden := true
		for mesh in meshes:
			if (mesh as MeshInstance3D).material_override == null:
				all_overridden = false
		if all_overridden:
			overridden += 1
		if not node.find_children("*", "CollisionObject3D", true, false).is_empty():
			solid += 1
		# Anything resting on the floor must sit above it, or it z-fights.
		if node.position.y < 1.0 and node.position.y > 0.0:
			floor_level += 1

	_check(meshed == props.size(), "every prop loaded its model (%d/%d)" % [meshed, props.size()])
	_check(
		overridden == props.size(),
		"every prop is re-lit by the project's own shader (%d/%d)" % [overridden, props.size()]
	)
	_check(solid == props.size(), "every prop has collision to prevent actors and cameras passing through")
	_check(escaped == "", "no prop clips through a boundary wall (%s)" % escaped)
	_check(sunk == "", "no prop sinks into the surface it rests on (%s)" % sunk)
	_check(floor_level > 0, "some dressing sits at floor level, not only on cover")
	_check(_room._fan != null, "the generator fan exists as an animated element")


func _test_movement_noise_thresholds() -> void:
	_scenario("crouch-walking stays unheard where running triggers investigation")
	_reset()
	_guard.waypoints = [CLEAR_GUARD_POS]
	_guard.global_position = CLEAR_GUARD_POS + Vector3.UP * 0.1
	_guard.rotation.y = 0.0
	# Four metres to the guard's side: outside the vision cone, beyond crouch
	# hearing (2.5 m), but comfortably inside the 10 m running radius.
	_player.global_position = CLEAR_GUARD_POS + Vector3(4.0, 0.1, 0.0)
	_player.stance = Player.Stance.CROUCH
	_player.is_running = false
	_player._apply_stance()
	_player.current_speed = Player.SPEED_CROUCH
	_player._noise_cooldown = 0.0
	_player._tick_noise(0.0)
	await _wait(0.2)
	_check(_guard.state == Guard.State.PATROL, "crouch-walking at 4 m causes no reaction")

	_reset()
	_guard.waypoints = [CLEAR_GUARD_POS]
	_guard.global_position = CLEAR_GUARD_POS + Vector3.UP * 0.1
	_guard.rotation.y = 0.0
	_player.global_position = CLEAR_GUARD_POS + Vector3(4.0, 0.1, 0.0)
	_player.stance = Player.Stance.STAND
	_player.is_running = true
	_player._apply_stance()
	_player.current_speed = Player.SPEED_RUN
	_player._noise_cooldown = 0.0
	_player._tick_noise(0.0)
	await _wait(0.2)
	_check(_guard.state == Guard.State.SUSPICIOUS, "running at 4 m triggers investigation")
	_player.is_running = false
	_player.current_speed = 0.0


func _test_alert_decays_through_states() -> void:
	_scenario("the alert decays ALERT -> EVASION -> CAUTION -> NORMAL")
	_reset()
	# Guard and player far apart and out of range, so nothing re-triggers the
	# alert while it winds down.
	_guard.global_position = CLEAR_GUARD_POS + Vector3.UP * 0.1
	_player.global_position = Vector3(12.0, 0.1, 10.0)
	await _wait(0.2)

	AlertManager.raise_alert(Vector3(-12.0, 0.0, -9.0))
	await _wait(0.1)
	_check(AlertManager.state == AlertManager.State.ALERT, "starts in ALERT")

	# Real durations are 30/20/40s. Draining the gauge directly exercises the
	# same transitions without a 90-second test.
	_check(
		await _drain_to(AlertManager.State.EVASION),
		"ALERT drains to EVASION (state %s)" % AlertManager.state_name()
	)
	_check(AlertManager.is_radar_jammed(), "radar is still jammed during EVASION")

	_check(
		await _drain_to(AlertManager.State.CAUTION),
		"EVASION drains to CAUTION (state %s)" % AlertManager.state_name()
	)
	_check(not AlertManager.is_radar_jammed(), "radar comes back in CAUTION")
	_check(
		AlertManager.get_fov_multiplier() > 1.0 and AlertManager.get_range_multiplier() > 1.0,
		"guards see wider and further in CAUTION"
	)

	_check(
		await _drain_to(AlertManager.State.NORMAL),
		"CAUTION drains back to NORMAL (state %s)" % AlertManager.state_name()
	)
	_check(
		AlertManager.get_fov_multiplier() == 1.0,
		"perception returns to baseline once NORMAL"
	)


## Empties the alert gauge and waits for the expected transition.
func _drain_to(expected: int) -> bool:
	AlertManager.gauge = 0.02
	for i in 30:
		await _wait(0.05)
		if AlertManager.state == expected:
			return true
	return false


func _test_goal_completes_mission() -> void:
	_scenario("reaching the goal undetected completes the mission")
	_reset()
	_guard.global_position = CLEAR_GUARD_POS + Vector3.UP * 0.1
	_player.global_position = _room.goal_position + Vector3.UP * 0.5
	await _wait(0.4)
	_check(_main.result == 1, "mission result is SUCCESS (got %d)" % _main.result)
	_check(
		AlertManager.state == AlertManager.State.NORMAL,
		"completed without ever raising an alert"
	)


# --- helpers --------------------------------------------------------------


## Guard at a known spot facing +X, player standing in front of it with nothing
## in between.
func _setup_clear_sightline(player_pos: Vector3 = CLEAR_PLAYER_POS) -> void:
	_reset()
	_guard.waypoints = [CLEAR_GUARD_POS]
	_guard.global_position = CLEAR_GUARD_POS + Vector3.UP * 0.1
	# Forward is -Z, so yaw of -PI/2 points the guard down +X.
	_guard.rotation.y = -PI * 0.5
	_player.global_position = player_pos + Vector3.UP * 0.1
	_player.velocity = Vector3.ZERO
	await _wait(0.1)
	# Hold the facing: the reset above may have nudged it.
	_guard.rotation.y = -PI * 0.5


## The two curated missions must each be a real, distinct puzzle: the training
## chamber is now a compact two-guard layout rather than a six-guard crowd, and
## Signal Interlock is a second, smaller mission that asks a different question
## (see docs/missions.md). This also proves the runtime mission switch rebuilds
## geometry and actors cleanly, and that restart clears state gathered mid-run
## rather than only repositioning bodies.
func _test_missions() -> void:
	_scenario("two curated missions exist, validate, and switch cleanly at runtime")
	_check(
		LevelLibrary.training_chamber().guard_count() == 2,
		"training chamber is a compact two-guard puzzle, not a crowd"
	)

	var relay := LevelLibrary.signal_interlock()
	_check(relay.guard_count() == 1, "signal interlock fields a single sentry")
	var report: Dictionary = LevelGenerator.validate(relay)
	_check(report.ok, "signal interlock validates (%s)" % report.reason)

	_room.load_level(relay)
	_main._start()
	await get_tree().process_frame
	_check(_room.level.display_name == "Signal Interlock", "room rebuilt with the new level")
	_check(_room.guards.size() == 1, "rebuilt room spawned exactly one guard")
	_check(is_instance_valid(_room.player), "rebuilt room spawned a player")
	_check(AlertManager.state == AlertManager.State.NORMAL, "switching missions resets the alert state")
	_check(_main.result == 0, "switching missions resets the mission result to PLAYING")

	# Restart must clear state gathered mid-mission, not just reposition bodies.
	AlertManager.raise_alert(Vector3.ZERO)
	await get_tree().physics_frame
	_check(_main.result == 2, "an alert mid-mission actually fails the run (sanity check)")
	_main._start()
	await get_tree().process_frame
	_check(AlertManager.state == AlertManager.State.NORMAL, "restart clears an alert raised mid-mission")
	_check(_main.result == 0, "restart clears a FAILED result back to PLAYING")

	# Switch back, proving the round trip and that the chamber keeps its shape.
	_room.load_level(LevelLibrary.training_chamber())
	_main._start()
	await get_tree().process_frame
	_check(_room.level.display_name == "Training Chamber", "switching back rebuilds the training chamber")
	_check(_room.guards.size() == 2, "training chamber keeps its two guards after a round trip")


func _reset() -> void:
	_main._start()
	_guard.rotation.y = 0.0


func _wait(seconds: float) -> void:
	var frames: int = int(ceil(seconds * 60.0))
	for i in frames:
		await get_tree().physics_frame


func _scenario(title: String) -> void:
	print("\n-- %s" % title)


func _check(condition: bool, description: String) -> bool:
	_checks += 1
	if condition:
		print("   ok    %s" % description)
	else:
		_failures += 1
		print("   FAIL  %s" % description)
	return condition


func _test_guard_pathfinding() -> void:
	_scenario("guards navigate around cover and resume their patrol")
	_reset()
	var route: PackedVector3Array = _room.pathfinder.find_path(Vector3(-12, 0, 3), Vector3(-12, 0, -5))
	_check(route.size() > 2, "blocked pursuit takes a route around the partition")
	var safe := not route.is_empty()
	for i in range(1, route.size()):
		safe = safe and _room.pathfinder.clear_segment(route[i - 1], route[i])
	_check(safe, "every pursuit leg leaves room for the guard capsule")
	var knock_route: PackedVector3Array = _room.pathfinder.find_path(Vector3(-12, 0, 3), Vector3(-11, 0, -1))
	_check(not knock_route.is_empty() and _room.pathfinder.walkable(knock_route[-1]), "a target inside cover resolves to accessible floor")
	_guard.set_physics_process(false)
	_guard.vision.set_physics_process(false)
	_guard.hearing.set_physics_process(false)
	_guard.global_position = Vector3(-12, 0, 3) + Vector3.UP * 0.01
	_guard.velocity = Vector3.ZERO
	_guard._path_target = Vector3.INF
	var arrived := false
	for frame in 1200:
		arrived = _guard._move_toward_point(Vector3(-12, 0, -5), _guard.alert_speed, 1.0 / 60.0)
		_guard.move_and_slide()
		if arrived:
			break
		await get_tree().physics_frame
	_check(arrived and _guard.global_position.distance_to(Vector3(-12, 0, -5)) < 0.7, "guard physically reaches the far side of cover without getting stuck")
	_guard.waypoints = [Vector3(-12, 0, 3)]
	_guard._set_state(Guard.State.RETURN)
	for frame in 1200:
		_guard._tick_return(1.0 / 60.0)
		_guard.move_and_slide()
		if _guard.state == Guard.State.PATROL:
			break
		await get_tree().physics_frame
	_check(_guard.state == Guard.State.PATROL and _guard.global_position.distance_to(Vector3(-12, 0, 3)) < 0.7, "guard routes back around cover and resumes patrol")
	_guard.set_physics_process(true)
	_guard.vision.set_physics_process(true)
	_guard.hearing.set_physics_process(true)
	_reset()

	var failed_area := -1
	for area in LevelLibrary.area_count():
		var definition := LevelLibrary.area(area)
		var navigation = preload("res://scripts/systems/guard_pathfinder.gd").new()
		navigation.build(definition)
		for patrol in definition.guard_routes:
			for point in patrol:
				if navigation.find_path(point, definition.player_spawn).is_empty():
					failed_area = area
	_check(failed_area == -1, "all library patrol points can route to the spawn (failed area %d)" % failed_area)


func _test_visible_cone_stops_at_cover() -> void:
	_scenario("displayed sight ends at the first wall")
	_reset()
	_guard.set_physics_process(false)
	_guard.global_position = Vector3(-12.0, 0.01, 3.0)
	_guard.rotation.y = 0.0
	await get_tree().physics_frame
	_guard.vision._outline_frame = -1
	var outline := _guard.vision.get_visible_outline()
	var centre_distance := INF
	var has_open_ray := false
	var leaks := false
	for point in outline:
		var offset := point - _guard.global_position
		if absf(offset.x) < 0.001 and offset.z < -0.01:
			centre_distance = minf(centre_distance, offset.length())
		if offset.length() > 3.0:
			has_open_ray = true
		if offset.length() > 0.01:
			var eye := _guard.global_position + Vector3.UP * _guard.vision.eye_height
			var query := PhysicsRayQueryParameters3D.create(eye, eye + offset * 0.999, Room.WORLD_LAYER)
			leaks = leaks or not _guard.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
	_check(absf(centre_distance - 1.5) < 0.02, "forward cone ray ends on the partition face")
	_check(has_open_ray, "unblocked rays still extend past the nearby partition")
	_check(not leaks, "no sight ray extends through a wall or cover")
	_guard.set_physics_process(true)
	_reset()


func _test_solid_objects() -> void:
	_scenario("characters and props remain outside other solids")
	_reset()
	_player.set_physics_process(false)
	_guard.set_physics_process(false)
	_player.global_position = Vector3(-3, 0.01, 9.5)
	_guard.global_position = Vector3(0, 0.01, 9.5)
	await get_tree().physics_frame
	var collision := _player.move_and_collide(Vector3(5, 0, 0))
	_check(collision != null and collision.get_collider() == _guard, "player movement stops at a guard body")
	_check(_player.global_position.distance_to(_guard.global_position) >= 0.68, "colliding actors retain their combined body clearance")
	_player.set_physics_process(true)
	_guard.set_physics_process(true)
	_reset()
	var overlap := ""
	for area in LevelLibrary.area_count():
		var room := Room.new()
		room.level = LevelLibrary.area(area)
		get_tree().root.add_child(room)
		room.set_process(false)
		for prop in room.get_node("SetDressing").get_children():
			if not room._prop_fits(prop):
				overlap = "%d/%s" % [area, prop.name]
		room.free()
	_check(overlap == "", "props avoid other props, cover and shell walls in every area (%s)" % overlap)
	_room.camera.current = true
