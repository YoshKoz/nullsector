class_name Guard
extends CharacterBody3D
## Patrolling guard with an interruptible radio call.
##
## RADIOING is the signature mechanic of this whole project. Being seen is not
## an instant loss: the guard must finish a radio call before the facility goes
## on alert, and breaking line of sight during that window cancels it. That one
## rule is the difference between generic stealth and MGS-style stealth, which
## is exactly what Milestone 1 exists to test.
##
## Locomotion deliberately avoids NavigationAgent3D for now. It is still flagged
## experimental in 4.7 and carries live bugs around gravity and finished-path
## detection. One flat room does not need it. Everything routes through
## _move_toward_point(), so dropping in a navmesh later is a one-method change.

enum State { PATROL, SUSPICIOUS, RADIOING, CHASE, SEARCH, RETURN }

@export var patrol_speed: float = 1.8
@export var caution_speed: float = 2.4
@export var alert_speed: float = 3.6
## Seconds spent standing at each patrol waypoint.
@export var waypoint_pause: float = 1.5
## How long the radio call takes. This is the player's window to break sight.
@export var radio_time: float = 1.5
## How long the guard pokes around after hearing something.
@export var investigate_look_time: float = 3.0
## How long a guard keeps sweeping before giving up and going back to patrol.
@export var search_time: float = 12.0
@export var arrive_distance: float = 0.6
@export var turn_speed: float = 6.0
@export var search_radius: float = 5.0

const GRAVITY := 22.0
const ACCEL := 12.0

## Set by the room builder. World-space points this guard walks between.
var waypoints: Array[Vector3] = []

var state: State = State.PATROL
var state_time: float = 0.0

@onready var vision: VisionSensor = $VisionSensor
@onready var hearing: HearingSensor = $HearingSensor
@onready var _mesh: MeshInstance3D = $Body/Mesh

var _waypoint_index: int = 0
var _pause_timer: float = 0.0
var _target_point: Vector3 = Vector3.ZERO
var _has_target: bool = false
var _look_timer: float = 0.0
var _search_elapsed: float = 0.0
var _material: StandardMaterial3D
var _rng := RandomNumberGenerator.new()

const COLOR_CALM := Color(0.25, 0.75, 1.0)
const COLOR_SUSPICIOUS := Color(1.0, 0.78, 0.2)
const COLOR_RADIO := Color(1.0, 0.45, 0.1)
const COLOR_HOSTILE := Color(1.0, 0.18, 0.22)


func _ready() -> void:
	add_to_group("guard")
	_rng.randomize()
	if _mesh.material_override != null:
		_material = (_mesh.material_override as StandardMaterial3D).duplicate()
		_mesh.material_override = _material
	vision.player_spotted.connect(_on_player_spotted)
	hearing.noise_heard.connect(_on_noise_heard)
	AlertManager.state_changed.connect(_on_alert_state_changed)
	if waypoints.is_empty():
		waypoints = [global_position]
	_set_state(State.PATROL)


func _physics_process(delta: float) -> void:
	state_time += delta
	AlertManager.set_guard_sees_player(self, vision.has_line_of_sight)

	match state:
		State.PATROL:
			_tick_patrol(delta)
		State.SUSPICIOUS:
			_tick_suspicious(delta)
		State.RADIOING:
			_tick_radioing(delta)
		State.CHASE:
			_tick_chase(delta)
		State.SEARCH:
			_tick_search(delta)
		State.RETURN:
			_tick_return(delta)

	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta

	move_and_slide()
	_update_color()


func _exit_tree() -> void:
	# Never leave a stale line-of-sight claim behind on the global manager.
	AlertManager.set_guard_sees_player(self, false)


func state_name() -> String:
	match state:
		State.PATROL:
			return "PATROL"
		State.SUSPICIOUS:
			return "SUSPICIOUS"
		State.RADIOING:
			return "RADIOING"
		State.CHASE:
			return "CHASE"
		State.SEARCH:
			return "SEARCH"
		State.RETURN:
			return "RETURN"
	return "?"


func reset() -> void:
	vision.reset()
	hearing.reset()
	_waypoint_index = 0
	_search_elapsed = 0.0
	velocity = Vector3.ZERO
	_set_state(State.PATROL)


# --- states ---------------------------------------------------------------


func _tick_patrol(delta: float) -> void:
	if _pause_timer > 0.0:
		_pause_timer -= delta
		_halt()
		return
	if waypoints.is_empty():
		_halt()
		return
	var target: Vector3 = waypoints[_waypoint_index % waypoints.size()]
	if _move_toward_point(target, _current_patrol_speed(), delta):
		_waypoint_index = (_waypoint_index + 1) % waypoints.size()
		_pause_timer = waypoint_pause


func _tick_suspicious(delta: float) -> void:
	if _has_target and not _move_toward_point(_target_point, _current_patrol_speed(), delta):
		return
	# Arrived: sweep the area by turning on the spot.
	_has_target = false
	_halt()
	_look_timer += delta
	rotation.y += sin(_look_timer * 2.2) * 2.0 * delta
	if _look_timer >= investigate_look_time:
		_set_state(State.RETURN)


func _tick_radioing(delta: float) -> void:
	_halt()
	_face_point(vision.last_seen_position, delta)

	# The escape window: lose the guard's eyes and the call never lands.
	if not vision.has_line_of_sight:
		AlertManager.set_last_known(vision.last_seen_position)
		_set_state(State.SEARCH)
		return

	if state_time >= radio_time:
		AlertManager.raise_alert(vision.last_seen_position)
		_set_state(State.CHASE)


func _tick_chase(delta: float) -> void:
	if vision.has_line_of_sight:
		AlertManager.set_last_known(vision.last_seen_position)
	var target := AlertManager.last_known_position
	if _move_toward_point(target, alert_speed, delta):
		_halt()
		_face_point(target, delta)


func _tick_search(delta: float) -> void:
	_search_elapsed += delta
	if _search_elapsed >= search_time and not AlertManager.is_alerted():
		_set_state(State.RETURN)
		return
	if not _has_target or _move_toward_point(_target_point, _current_patrol_speed(), delta):
		_target_point = _pick_search_point()
		_has_target = true


func _tick_return(delta: float) -> void:
	if waypoints.is_empty():
		_set_state(State.PATROL)
		return
	if not _has_target:
		_waypoint_index = _nearest_waypoint_index()
		_target_point = waypoints[_waypoint_index]
		_has_target = true
	if _move_toward_point(_target_point, _current_patrol_speed(), delta):
		_has_target = false
		_pause_timer = waypoint_pause
		_set_state(State.PATROL)


# --- reactions ------------------------------------------------------------


func _on_player_spotted() -> void:
	if state == State.RADIOING or state == State.CHASE:
		return
	if AlertManager.is_alerted():
		# Facility already knows. No radio call needed, go straight at them.
		AlertManager.raise_alert(vision.last_seen_position)
		_set_state(State.CHASE)
	else:
		_set_state(State.RADIOING)


func _on_noise_heard(position: Vector3) -> void:
	# A noise never outranks having actual eyes on the player.
	if state == State.RADIOING or state == State.CHASE or state == State.SEARCH:
		return
	_target_point = position
	_has_target = true
	_set_state(State.SUSPICIOUS)


func _on_alert_state_changed(_old: int, new_state: int) -> void:
	match new_state:
		AlertManager.State.ALERT:
			if state != State.RADIOING:
				_set_state(State.CHASE)
		AlertManager.State.EVASION:
			_set_state(State.SEARCH)
		AlertManager.State.CAUTION, AlertManager.State.NORMAL:
			if state == State.CHASE or state == State.SEARCH:
				_set_state(State.RETURN)


# --- movement -------------------------------------------------------------


## Single choke point for guard locomotion. Swap the body of this method for a
## NavigationAgent3D query at Milestone 2 and every state gets pathfinding.
## Returns true once the guard has arrived.
func _move_toward_point(target: Vector3, speed: float, delta: float) -> bool:
	var to_target := target - global_position
	to_target.y = 0.0
	var dist := to_target.length()
	if dist <= arrive_distance:
		_halt()
		return true
	var dir := to_target / dist
	velocity.x = move_toward(velocity.x, dir.x * speed, ACCEL * delta)
	velocity.z = move_toward(velocity.z, dir.z * speed, ACCEL * delta)
	_face_direction(dir, delta)
	return false


func _halt() -> void:
	velocity.x = 0.0
	velocity.z = 0.0


func _face_point(point: Vector3, delta: float) -> void:
	var dir := point - global_position
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		return
	_face_direction(dir.normalized(), delta)


func _face_direction(dir: Vector3, delta: float) -> void:
	# Forward is -Z, so the yaw pointing -Z along dir is atan2(-x, -z).
	# Guarded against a zero vector, which is what makes look_at() throw.
	if dir.length_squared() < 0.0001:
		return
	var target_yaw := atan2(-dir.x, -dir.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, turn_speed * delta)


func _current_patrol_speed() -> float:
	return caution_speed if AlertManager.state == AlertManager.State.CAUTION else patrol_speed


func _nearest_waypoint_index() -> int:
	var best := 0
	var best_dist := INF
	for i in waypoints.size():
		var d := global_position.distance_squared_to(waypoints[i])
		if d < best_dist:
			best_dist = d
			best = i
	return best


func _pick_search_point() -> Vector3:
	var origin := AlertManager.last_known_position
	var angle := _rng.randf_range(0.0, TAU)
	var radius := _rng.randf_range(1.0, search_radius)
	return origin + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)


# --- presentation ---------------------------------------------------------


func _set_state(new_state: State) -> void:
	state = new_state
	state_time = 0.0
	match new_state:
		State.SUSPICIOUS:
			_look_timer = 0.0
		State.SEARCH:
			_search_elapsed = 0.0
			_has_target = false
		State.RETURN:
			_has_target = false
		State.PATROL:
			_has_target = false


func _update_color() -> void:
	if _material == null:
		return
	var color := COLOR_CALM
	match state:
		State.SUSPICIOUS:
			color = COLOR_SUSPICIOUS
		State.RADIOING:
			color = COLOR_RADIO
		State.CHASE, State.SEARCH:
			color = COLOR_HOSTILE
		_:
			# Warm toward orange as suspicion climbs, so the player can read it.
			color = COLOR_CALM.lerp(COLOR_SUSPICIOUS, vision.suspicion)
	_material.albedo_color = color
	_material.emission = color
