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
const CLEAR_GUARD_POS := Vector3(-12.0, 0.0, -10.0)
const CLEAR_PLAYER_POS := Vector3(-7.0, 0.0, -10.0)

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
		get_tree().quit(1)
		return

	# Pin the guard in place so tests control facing, not the patrol route.
	_guard.waypoints = [CLEAR_GUARD_POS]

	await _test_cone_detection()
	await _test_radio_interrupt_cancels_alert()
	await _test_radio_completion_raises_alert()
	await _test_prone_avoids_detection()
	await _test_cover_blocks_sight()
	await _test_noise_triggers_investigation()
	await _test_wall_knock_distracts_guard()
	await _test_wall_press_switches_to_corner_camera()
	await _test_prone_is_silent()
	_test_player_stances_match_plan()
	_test_room_proportions_and_goal_readability()
	await _test_movement_noise_thresholds()
	await _test_alert_decays_through_states()
	await _test_goal_completes_mission()

	print("")
	if _failures == 0:
		print("PASS  %d/%d checks" % [_checks, _checks])
	else:
		print("FAIL  %d of %d checks failed" % [_failures, _checks])
	get_tree().quit(1 if _failures > 0 else 0)


# --- tests ----------------------------------------------------------------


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
	var far_pos := Vector3(-3.0, 0.1, -9.0)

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
	_check(
		_room.peek_camera.global_position.is_equal_approx(_room._peek_target_transform.origin),
		"camera completes the smooth move to the corner view"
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
