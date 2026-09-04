extends Node
## Small event-driven audio layer for the prototype. Gameplay systems keep
## emitting semantic events; this singleton decides which restrained cue fits.

const WALL_KNOCK_PATH := "res://assets/audio/kenney/wall_knock.ogg"
const FOOTSTEP_METAL_PATH := "res://assets/audio/kenney/footstep_metal.ogg"
const ALERT_PATH := "res://assets/audio/kenney/alert.ogg"
const CONFIRMATION_PATH := "res://assets/audio/kenney/confirmation.ogg"
const UI_SWITCH_PATH := "res://assets/audio/kenney/ui_switch.ogg"
const RADAR_JAM_PATH := "res://assets/audio/kenney/radar_jam.ogg"

const POOL_SIZE := 5
const STEP_COOLDOWN_MSEC := 130

var _pool: Array[AudioStreamPlayer] = []
var _radar_player: AudioStreamPlayer
var _last_step_msec := 0
var _rng := RandomNumberGenerator.new()
var _wall_knock: AudioStream
var _footstep_metal: AudioStream
var _alert: AudioStream
var _confirmation: AudioStream
var _ui_switch: AudioStream
var _radar_jam: AudioStream


func _ready() -> void:
	_rng.randomize()
	# Runtime loading lets the editor complete its first asset scan before this
	# autoload asks for newly-added imported audio resources.
	_wall_knock = load(WALL_KNOCK_PATH) as AudioStream
	_footstep_metal = load(FOOTSTEP_METAL_PATH) as AudioStream
	_alert = load(ALERT_PATH) as AudioStream
	_confirmation = load(CONFIRMATION_PATH) as AudioStream
	_ui_switch = load(UI_SWITCH_PATH) as AudioStream
	_radar_jam = load(RADAR_JAM_PATH) as AudioStream
	for i in POOL_SIZE:
		var player := AudioStreamPlayer.new()
		player.name = "Effect%d" % i
		add_child(player)
		_pool.append(player)

	_radar_player = AudioStreamPlayer.new()
	_radar_player.name = "RadarInterference"
	_radar_player.stream = _radar_jam
	_radar_player.volume_db = -20.0
	add_child(_radar_player)
	_radar_player.finished.connect(_loop_radar_interference)

	NoiseBus.noise_emitted.connect(_on_noise_emitted)
	AlertManager.state_changed.connect(_on_alert_state_changed)


func _on_noise_emitted(_position: Vector3, radius: float) -> void:
	if radius >= 11.0:
		_play(_wall_knock, -7.0, _rng.randf_range(0.93, 1.06))
		return
	if radius <= 0.0:
		return
	var now := Time.get_ticks_msec()
	if now - _last_step_msec < STEP_COOLDOWN_MSEC:
		return
	_last_step_msec = now
	var loudness := remap(clampf(radius, 2.5, 10.0), 2.5, 10.0, -19.0, -8.0)
	_play(_footstep_metal, loudness, _rng.randf_range(0.91, 1.08))


func _on_alert_state_changed(old_state: int, new_state: int) -> void:
	if new_state == AlertManager.State.ALERT:
		_play(_alert, -5.0)
	if new_state == AlertManager.State.ALERT or new_state == AlertManager.State.EVASION:
		if not _radar_player.playing:
			_radar_player.play()
	else:
		_radar_player.stop()
		if old_state != AlertManager.State.NORMAL and new_state == AlertManager.State.NORMAL:
			_play(_confirmation, -9.0)


func play_success() -> void:
	_play(_confirmation, -4.0, 0.95)


func play_ui_switch() -> void:
	_play(_ui_switch, -13.0)


func _loop_radar_interference() -> void:
	if AlertManager.is_radar_jammed():
		_radar_player.play()


func _play(stream: AudioStream, volume_db: float, pitch: float = 1.0) -> void:
	if stream == null:
		return
	var player := _pool[0]
	for candidate in _pool:
		if not candidate.playing:
			player = candidate
			break
	player.stream = stream
	player.volume_db = volume_db
	player.pitch_scale = pitch
	player.play()
