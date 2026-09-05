extends Node
## Renders the main scene and writes PNGs to disk.
##
## Headless runs never compile shaders, so the grid material is unverified until
## something actually rasterises a frame. This harness does that, and the images
## double as a way to check the look without sitting in front of the window.
##
## Run with:
##   godot --path . res://tests/screenshot.tscn -- <output_dir>

var _main: Node3D
var _out_dir: String = "/tmp"


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		_out_dir = arg
	# Saving into a directory that does not exist fails per-file with a bare
	# "error 7", so create it up front instead.
	var err := DirAccess.make_dir_recursive_absolute(_out_dir)
	if err != OK and not DirAccess.dir_exists_absolute(_out_dir):
		push_error("could not create output directory %s (error %d)" % [_out_dir, err])
		get_tree().quit(1)
		return
	_run.call_deferred()


func _run() -> void:
	_main = load("res://scenes/main.tscn").instantiate() as Node3D
	get_tree().root.add_child(_main)

	var room: Room = _main.get_node("Room")
	var player: Player = room.player
	var guard: Guard = room.guard

	# 1: the room at rest, guard on patrol, radar clear.
	await _settle(40)
	await _shot("01_normal")

	# 2: player standing in the guard's cone, suspicion climbing.
	guard.waypoints = [Vector3(-12.0, 0.0, -10.0)]
	guard.global_position = Vector3(-12.0, 0.1, -10.0)
	guard.rotation.y = -PI * 0.5
	player.global_position = Vector3(-7.0, 0.1, -10.0)
	await _settle(20)
	await _shot("02_spotted")

	# 3: alert raised, radar jammed. Waits on the state rather than a frame
	# count, because screenshot readback stalls make frame counts unreliable.
	await _wait_for_alert(8.0)
	await _shot("03_alert")

	print("screenshots written to %s" % _out_dir)
	AudioDirector.shutdown()
	await get_tree().create_timer(0.2).timeout
	get_tree().quit(0)


func _settle(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


func _wait_for_alert(timeout_seconds: float) -> void:
	var frames: int = int(ceil(timeout_seconds * 60.0))
	for i in frames:
		await get_tree().physics_frame
		if AlertManager.state == AlertManager.State.ALERT:
			# A few more frames so the jamming static has something to show.
			await _settle(5)
			return
	push_error("alert was never raised within %.1fs" % timeout_seconds)


func _shot(shot_name: String) -> void:
	# Wait for the frame to actually be drawn before reading it back.
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var path := "%s/%s.png" % [_out_dir, shot_name]
	var err := image.save_png(path)
	if err != OK:
		push_error("could not write %s (error %d)" % [path, err])
	else:
		print("wrote %s" % path)
