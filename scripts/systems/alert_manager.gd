extends Node
## Global alert state machine (autoload: AlertManager).
##
## Alert state is GLOBAL, not per-guard. One guard completing a radio call puts
## the whole facility on alert. This is the core of the MGS-style loop:
##
##   NORMAL  -- guard completes radio call -->  ALERT
##   ALERT   -- unseen until gauge empties  -->  EVASION
##   EVASION -- timer expires               -->  CAUTION
##   CAUTION -- timer expires               -->  NORMAL
##
## Being re-spotted in any non-NORMAL state snaps straight back to ALERT.

enum State { NORMAL, ALERT, EVASION, CAUTION }

signal state_changed(old_state: State, new_state: State)
signal gauge_changed(value: float, max_value: float)

## How long the player must stay unseen during ALERT before guards give up
## the direct chase and start sweeping.
const ALERT_DURATION := 30.0
## How long guards sweep the last known position before settling into CAUTION.
const EVASION_DURATION := 20.0
## How long guards stay jumpy before returning to normal patrol.
const CAUTION_DURATION := 40.0

## Guards see further and wider while in CAUTION.
const CAUTION_FOV_MULT := 1.2
const CAUTION_RANGE_MULT := 1.15

var state: State = State.NORMAL
var gauge: float = 0.0
var gauge_max: float = 0.0

## Where the player was last observed. Guards converge here during EVASION.
var last_known_position: Vector3 = Vector3.ZERO
var has_last_known: bool = false

## instance_id -> true, for every guard that currently has line of sight.
var _seeing_guards: Dictionary = {}


func _ready() -> void:
	# Keep ticking even if the game pauses the scene tree for a results screen.
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	match state:
		State.ALERT:
			if is_player_seen():
				# Guards still have eyes on: refill the gauge, no escape yet.
				_set_gauge(gauge_max)
			else:
				_set_gauge(gauge - delta)
				if gauge <= 0.0:
					_transition_to(State.EVASION)
		State.EVASION:
			if is_player_seen():
				raise_alert(last_known_position)
			else:
				_set_gauge(gauge - delta)
				if gauge <= 0.0:
					_transition_to(State.CAUTION)
		State.CAUTION:
			if is_player_seen():
				raise_alert(last_known_position)
			else:
				_set_gauge(gauge - delta)
				if gauge <= 0.0:
					_transition_to(State.NORMAL)
		State.NORMAL:
			pass


# --- public API ---------------------------------------------------------


## Called by a guard whose radio call completed, or when re-spotted while the
## facility is already on alert. Idempotent while already in ALERT.
func raise_alert(position: Vector3) -> void:
	set_last_known(position)
	if state == State.ALERT:
		_set_gauge(gauge_max)
		return
	_transition_to(State.ALERT)


func set_last_known(position: Vector3) -> void:
	last_known_position = position
	has_last_known = true


## Guards report their line of sight here every physics frame.
func set_guard_sees_player(guard: Node, sees: bool) -> void:
	var id := guard.get_instance_id()
	if sees:
		_seeing_guards[id] = true
	else:
		_seeing_guards.erase(id)


func is_player_seen() -> bool:
	return not _seeing_guards.is_empty()


func is_alerted() -> bool:
	return state != State.NORMAL


## Radar is jammed exactly when the player most needs it.
func is_radar_jammed() -> bool:
	return state == State.ALERT or state == State.EVASION


func get_fov_multiplier() -> float:
	return CAUTION_FOV_MULT if state == State.CAUTION else 1.0


func get_range_multiplier() -> float:
	return CAUTION_RANGE_MULT if state == State.CAUTION else 1.0


func state_name(s: int = -1) -> String:
	var target: int = state if s < 0 else s
	match target:
		State.NORMAL:
			return "NORMAL"
		State.ALERT:
			return "ALERT"
		State.EVASION:
			return "EVASION"
		State.CAUTION:
			return "CAUTION"
	return "?"


## Full reset, used on mission restart.
func reset() -> void:
	_seeing_guards.clear()
	has_last_known = false
	last_known_position = Vector3.ZERO
	_transition_to(State.NORMAL)


# --- internals ----------------------------------------------------------


func _transition_to(new_state: State) -> void:
	var old := state
	state = new_state
	match new_state:
		State.NORMAL:
			gauge_max = 0.0
			_set_gauge(0.0)
		State.ALERT:
			gauge_max = ALERT_DURATION
			_set_gauge(ALERT_DURATION)
		State.EVASION:
			gauge_max = EVASION_DURATION
			_set_gauge(EVASION_DURATION)
		State.CAUTION:
			gauge_max = CAUTION_DURATION
			_set_gauge(CAUTION_DURATION)
	if old != new_state:
		state_changed.emit(old, new_state)


func _set_gauge(value: float) -> void:
	var clamped := maxf(value, 0.0)
	if is_equal_approx(clamped, gauge):
		return
	gauge = clamped
	gauge_changed.emit(gauge, gauge_max)
