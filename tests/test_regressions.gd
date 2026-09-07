extends Node
## Focused reproductions from the gameplay QA audit.
var failures := 0
var checks := 0
var main: Node3D
var room: Room

func _ready() -> void:
	run.call_deferred()

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures += 1
	print("%s %s" % ["PASS" if condition else "FAIL", description])

func run() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	get_tree().root.add_child(main)
	await get_tree().physics_frame
	room = main.get_node("Room")
	room.process_mode = Node.PROCESS_MODE_DISABLED
	main.set_process(false)
	test_restart()
	test_overlapping_radio_calls()
	await test_restart_cancels_alarm()
	await test_telemetry_bounds()
	print("QA: %d/%d checks passed" % [checks - failures, checks])
	main.queue_free()
	await get_tree().process_frame
	AudioDirector.shutdown()
	await get_tree().create_timer(0.3).timeout
	get_tree().quit(1 if failures else 0)

func test_restart() -> void:
	var player := room.player
	var guard := room.guard
	player.stance = Player.Stance.PRONE
	player._apply_stance()
	player.rotation.y = 1.0
	player.current_speed = 4.0
	player.is_running = true
	player._knock_cooldown = 0.8
	player._noise_cooldown = 1.0
	guard.rotation.y = 2.0
	guard._pause_timer = 1.3
	main._start()
	check(player.stance == Player.Stance.STAND and is_equal_approx(player._capsule.height, Player.HEIGHT_STAND), "restart restores standing stance and collider")
	check(player.current_speed == 0.0 and not player.is_running, "restart clears stale movement readout")
	check(player._knock_cooldown == 0.0 and player._noise_cooldown == 0.0, "restart clears player sound cooldowns")
	check(is_zero_approx(player.rotation.y) and is_zero_approx(guard.rotation.y), "restart restores initial actor facing")
	check(guard._pause_timer == 0.0, "restart clears previous patrol pause")
	check(main.result == main.Result.PLAYING and not main.result_label.visible and AlertManager.state == AlertManager.State.NORMAL, "restart resets result UI and alert")

func test_overlapping_radio_calls() -> void:
	var first: Guard = room.guards[0]
	var second: Guard = room.guards[1]
	first._set_state(Guard.State.RADIOING)
	second._set_state(Guard.State.RADIOING)
	first._set_state(Guard.State.SEARCH)
	AudioDirector._radio_blip_timer = 0.0
	AudioDirector._process(0.31)
	check(AudioDirector._radio_blip_timer > 0.0, "cancelling one guard leaves the other guard radio audible")
	second._set_state(Guard.State.SEARCH)
	AudioDirector._radio_blip_timer = 0.0
	AudioDirector._process(0.31)
	check(AudioDirector._radio_blip_timer == 0.0, "cancelling the last radio stops repeat blips")

func test_restart_cancels_alarm() -> void:
	AlertManager.raise_alert(room.player.global_position)
	main._start()
	# Clear already emitted cues; any subsequent beep comes from the old timer.
	for player in AudioDirector._pool:
		player.stop()
		player.stream = null
	await get_tree().create_timer(0.2).timeout
	var stale_alarm := false
	for player in AudioDirector._pool:
		stale_alarm = stale_alarm or player.stream == AudioDirector._alert_beep
	check(not stale_alarm, "restarting cancels delayed alarm beeps from the failed attempt")
	AlertManager.raise_alert(room.player.global_position)
	var fresh_alarm := false
	for player in AudioDirector._pool:
		fresh_alarm = fresh_alarm or player.stream == AudioDirector._alert_beep
	check(fresh_alarm, "a new attempt can still play its own alarm")
	main._start()

func test_telemetry_bounds() -> void:
	var overlay: Control = main.get_node("UI/HudRail/DebugOverlay")
	overlay._process(0.0)
	await get_tree().process_frame
	await get_tree().process_frame
	check(overlay._panel.size.y <= overlay.size.y + 1.0, "six-guard telemetry stays inside its allotted HUD panel")

	var scroll := overlay._panel.get_node_or_null("TelemetryScroll") as ScrollContainer
	check(scroll != null, "telemetry provides a scroll container")
	if scroll != null:
		scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
		await get_tree().process_frame
		check(scroll.scroll_vertical > 0 and overlay._label.get_global_rect().end.y <= scroll.get_global_rect().end.y + 1.0, "scrolling reaches the final guard readout")
