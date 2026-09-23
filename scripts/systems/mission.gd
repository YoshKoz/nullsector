extends Node3D
## Milestone 1 mission rules: reach the goal, do not trip the alarm.
##
## In the original's sneaking missions an alert IS the failure state -- there is
## no fighting your way out. That single rule is what forces the player to treat
## the guard's radio window as the real puzzle.

enum Result { PLAYING, SUCCESS, FAILED }

@onready var room: Room = $Room
@onready var result_label: Label = $UI/ResultLabel
@onready var footer_label: Label = $UI/HudRail/Footer

var result: Result = Result.PLAYING


func _ready() -> void:
	room.goal_reached.connect(_on_goal_reached)
	AlertManager.state_changed.connect(_on_alert_state_changed)
	_start()


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("restart"):
		_start()
	if Input.is_action_just_pressed("mission_1"):
		_load_mission(LevelLibrary.training_chamber())
	if Input.is_action_just_pressed("mission_2"):
		_load_mission(LevelLibrary.signal_interlock())


func _load_mission(new_level: LevelDefinition) -> void:
	room.load_level(new_level)
	_start()


func _start() -> void:
	result = Result.PLAYING
	AlertManager.reset()
	room.reset()
	AudioDirector.reset()
	result_label.hide()
	if footer_label != null:
		footer_label.text = "NULLSECTOR // %s   [1/2 SWITCH]" % room.level.display_name.to_upper()


func _on_goal_reached() -> void:
	if result != Result.PLAYING:
		return
	result = Result.SUCCESS
	AudioDirector.play_success()
	_show_result(
		"MISSION COMPLETE",
		"UNDETECTED\nR TO RESTART",
		Color(0.3, 1.0, 0.6)
	)


func _on_alert_state_changed(_old: int, new_state: int) -> void:
	if result != Result.PLAYING:
		return
	if new_state == AlertManager.State.ALERT:
		result = Result.FAILED
		_show_result(
			"MISSION FAILED",
			"ALERT RAISED\nR TO RESTART",
			Color(1.0, 0.25, 0.3)
		)


func _show_result(title: String, subtitle: String, color: Color) -> void:
	result_label.text = "%s\n%s" % [title, subtitle]
	result_label.add_theme_color_override("font_color", color)
	result_label.show()
