extends Node
## Small event-driven audio layer for the prototype. Gameplay systems keep
## emitting semantic events; this singleton decides which restrained cue fits.

const AUDIO_DIR := "res://assets/audio/rubberduck/"

const WALL_KNOCK_PATH := AUDIO_DIR + "wall_knock.ogg"
const FOOTSTEP_METAL_PATH := AUDIO_DIR + "footstep_metal.ogg"
const ALERT_BEEP_PATH := AUDIO_DIR + "alert_beep.ogg"
const CONFIRMATION_PATH := AUDIO_DIR + "confirmation.ogg"
const UI_SWITCH_PATH := AUDIO_DIR + "ui_switch.ogg"
const RADIO_CALL_PATH := AUDIO_DIR + "radio_call.ogg"
const RADIO_CANCEL_PATH := AUDIO_DIR + "radio_cancel.ogg"
const RADAR_JAM_PATH := AUDIO_DIR + "radar_jam.ogg"
const AMBIENCE_PATH := AUDIO_DIR + "ambience.ogg"

const POOL_SIZE := 5
const STEP_COOLDOWN_MSEC := 130
## An alarm is three rising beeps, not one. Building it from a single short
## beep keeps the asset set small and makes the interval tunable.
const ALERT_BURST_COUNT := 3
const ALERT_BURST_INTERVAL := 0.16
## Blips repeat for as long as a guard holds the call, so the escape window is
## audible rather than something the player has to watch the guard's colour for.
const RADIO_BLIP_INTERVAL := 0.3

var _pool: Array[AudioStreamPlayer] = []
var _radar_player: AudioStreamPlayer
var _ambience_player: AudioStreamPlayer
var _last_step_msec := 0
var _rng := RandomNumberGenerator.new()
var _radio_blip_timer := 0.0
var _wall_knock: AudioStream
var _footstep_metal: AudioStream
var _alert_beep: AudioStream
var _confirmation: AudioStream
var _ui_switch: AudioStream
var _radio_call: AudioStream
var _radio_cancel: AudioStream
var _radar_jam: AudioStream
var _ambience: AudioStream
var _shutting_down := false
var _alert_burst_id := 0


func _ready() -> void:
	_rng.randomize()
	# Runtime loading lets the editor complete its first asset scan before this
	# autoload asks for newly-added imported audio resources.
	_wall_knock = load(WALL_KNOCK_PATH) as AudioStream
	_footstep_metal = load(FOOTSTEP_METAL_PATH) as AudioStream
	_alert_beep = load(ALERT_BEEP_PATH) as AudioStream
	_confirmation = load(CONFIRMATION_PATH) as AudioStream
	_ui_switch = load(UI_SWITCH_PATH) as AudioStream
	_radio_call = load(RADIO_CALL_PATH) as AudioStream
	_radio_cancel = load(RADIO_CANCEL_PATH) as AudioStream
	_radar_jam = _load_looping(RADAR_JAM_PATH)
	_ambience = _load_looping(AMBIENCE_PATH)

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

	_ambience_player = AudioStreamPlayer.new()
	_ambience_player.name = "FacilityHum"
	_ambience_player.stream = _ambience
	_ambience_player.volume_db = -26.0
	add_child(_ambience_player)
	if _ambience != null:
		_ambience_player.play()

	NoiseBus.noise_emitted.connect(_on_noise_emitted)
	AlertManager.state_changed.connect(_on_alert_state_changed)


func _process(delta: float) -> void:
	if _shutting_down:
		return
	if not _has_radio_call():
		return
	_radio_blip_timer -= delta
	if _radio_blip_timer > 0.0:
		return
	_radio_blip_timer = RADIO_BLIP_INTERVAL
	_play(_radio_call, -11.0, _rng.randf_range(0.97, 1.05))


## Calls belong to guards, so one interrupted call cannot silence another.
func _has_radio_call() -> bool:
	if AlertManager.is_alerted():
		return false
	for guard in get_tree().get_nodes_in_group("guard"):
		if guard.state == Guard.State.RADIOING:
			return true
	return false


func _on_noise_emitted(_position: Vector3, radius: float) -> void:
	if _shutting_down:
		return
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
	if _shutting_down:
		return
	if new_state == AlertManager.State.ALERT:
		_play_alert_burst()
	if new_state == AlertManager.State.ALERT or new_state == AlertManager.State.EVASION:
		if not _radar_player.playing:
			_radar_player.play()
	else:
		_radar_player.stop()
		if old_state != AlertManager.State.NORMAL and new_state == AlertManager.State.NORMAL:
			_play(_confirmation, -9.0)


## A guard has started the interruptible radio call.
func play_radio_call() -> void:
	_radio_blip_timer = 0.0


## The call was broken before it landed. This cue is the reward for the escape,
## while any other guard still radioing keeps its repeating warning.
func play_radio_cancelled() -> void:
	_play(_radio_cancel, -8.0, 0.9)


func play_success() -> void:
	_play(_confirmation, -4.0, 0.95)


func play_ui_switch() -> void:
	_play(_ui_switch, -13.0)


func _play_alert_burst() -> void:
	_alert_burst_id += 1
	var burst_id := _alert_burst_id
	for i in ALERT_BURST_COUNT:
		if i > 0:
			await get_tree().create_timer(ALERT_BURST_INTERVAL).timeout
		if _shutting_down or burst_id != _alert_burst_id:
			return
		# Each beep sits a semitone above the last, which reads as escalation.
		_play(_alert_beep, -5.0, 1.0 + 0.06 * i)


## Godot's Ogg importer defaults to a one-shot stream, and the .import files
## that would carry a loop flag are not committed. Setting it here keeps the
## looping beds correct on a fresh checkout.
func _load_looping(path: String) -> AudioStream:
	var stream := load(path) as AudioStream
	var ogg := stream as AudioStreamOggVorbis
	if ogg != null:
		ogg.loop = true
	return stream


func _play(stream: AudioStream, volume_db: float, pitch: float = 1.0) -> void:
	if _shutting_down or stream == null:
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


## A new attempt must not inherit effects or pending beeps from the old one.
func reset() -> void:
	_alert_burst_id += 1
	_radio_blip_timer = 0.0
	_last_step_msec = -STEP_COOLDOWN_MSEC
	for player in _pool:
		player.stop()
		player.stream = null
	_radar_player.stop()


## Stop active playback before the audio server and imported Ogg resources are
## torn down. This also gives headless runners a deterministic cleanup point.
func shutdown() -> void:
	if _shutting_down:
		return
	_shutting_down = true
	for player in _pool:
		player.stop()
		player.stream = null
		player.queue_free()
	_pool.clear()
	if _radar_player != null:
		_radar_player.stop()
		_radar_player.stream = null
		_radar_player.queue_free()
		_radar_player = null
	if _ambience_player != null:
		var ogg := _ambience_player.stream as AudioStreamOggVorbis
		if ogg != null:
			ogg.loop = false
		_ambience_player.stop()
		_ambience_player.stream = null
		_ambience_player.queue_free()
		_ambience_player = null
	_wall_knock = null
	_footstep_metal = null
	_alert_beep = null
	_confirmation = null
	_ui_switch = null
	_radio_call = null
	_radio_cancel = null
	_radar_jam = null
	_ambience = null


func _exit_tree() -> void:
	shutdown()
