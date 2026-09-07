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
## All movement states use the room's shared cover navigation graph.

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
@onready var _body: Node3D = $Body

var _waypoint_index: int = 0
var _pause_timer: float = 0.0
var _target_point: Vector3 = Vector3.ZERO
var _has_target: bool = false
var _look_timer: float = 0.0
var _search_elapsed: float = 0.0
var _material: ShaderMaterial
var _path := PackedVector3Array()
var _path_index := 0
var _path_target := Vector3.INF
var _repath_left := 0.0

var _rng := RandomNumberGenerator.new()

## Body temperature by state, on the sensor's 0..1 scale.
##
## This is the whole threat readout. On a thermal image the player has no HUD
## telling them what a guard is thinking, so the guard has to run visibly hotter
## as it works: an idle patrol is merely warm, one that has seen something is
## glowing, and one hunting is near the top of the scale. Every value sits below
## the operative's own 0.95 so the player can always find themselves.
const HEAT_CALM := 0.50
const HEAT_SUSPICIOUS := 0.68
const HEAT_RADIO := 0.78
const HEAT_HOSTILE := 0.88


func _ready() -> void:
	add_to_group("guard")
	_rng.randomize()
	# One shared material across every part of the body, so a state change heats
	# the whole guard rather than just whichever piece happened to be the mesh.
	_material = _shared_body_material()
	vision.player_spotted.connect(_on_player_spotted)
	hearing.noise_heard.connect(_on_noise_heard)
	AlertManager.state_changed.connect(_on_alert_state_changed)
	if waypoints.is_empty():
		waypoints = [global_position]
	_set_state(State.PATROL)


func _physics_process(delta: float) -> void:
	state_time += delta
	_repath_left = maxf(0.0, _repath_left - delta)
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
	# See Player._physics_process: the floor's top is always exactly y = 0, so
	# a missed is_on_floor() frame is clamped here rather than left to tunnel.
	if global_position.y < 0.0:
		global_position.y = 0.0
		velocity.y = 0.0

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
	_path.clear()
	_path_target = Vector3.INF
	_repath_left = 0.0
	vision.reset()
	hearing.reset()
	_waypoint_index = 0
	_pause_timer = 0.0
	rotation = Vector3.ZERO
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
		_path_target = Vector3.INF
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
		_path_target = Vector3.INF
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


func _on_noise_heard(noise_position: Vector3) -> void:
	# A noise never outranks having actual eyes on the player.
	if state == State.RADIOING or state == State.CHASE or state == State.SEARCH:
		return
	_target_point = noise_position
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


## Returns true only after reaching the accessible end of the route.
func _move_toward_point(target: Vector3, speed: float, delta: float) -> bool:
	var room := get_parent() as Room
	if room == null:
		_halt()
		return false
	if _path_target == Vector3.INF or (_repath_left <= 0.0 and (target.distance_squared_to(_path_target) > 0.25 or _path.is_empty())):
		_path = room.pathfinder.find_path(global_position, target)
		_path_index = 1
		_path_target = target
		_repath_left = 0.35
	if _path.is_empty():
		_halt()
		return false
	while _path_index < _path.size():
		var offset := _path[_path_index] - global_position
		offset.y = 0.0
		var threshold := arrive_distance if _path_index == _path.size() - 1 else 0.08
		if offset.length() > threshold:
			break
		_path_index += 1
	if _path_index >= _path.size():
		_halt()
		return true
	var to_target := _path[_path_index] - global_position
	to_target.y = 0.0
	var dist := to_target.length()
	var dir := to_target / dist
	# Brake at bends so acceleration cannot cut through the padded corner.
	var step_speed := minf(minf(speed, sqrt(2.0 * ACCEL * dist)), dist / maxf(delta, 0.001))
	velocity.x = move_toward(velocity.x, dir.x * step_speed, ACCEL * delta)
	velocity.z = move_toward(velocity.z, dir.z * step_speed, ACCEL * delta)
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
	var room := get_parent() as Room
	for attempt in 16:
		var angle := _rng.randf_range(0.0, TAU)
		var radius := _rng.randf_range(1.0, search_radius)
		var point := origin + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
		if room != null and room.pathfinder.walkable(point) and not room.pathfinder.find_path(global_position, point).is_empty():
			return point
	return global_position



# --- presentation ---------------------------------------------------------


func _set_state(new_state: State) -> void:
	var was_radioing := state == State.RADIOING
	_path_target = Vector3.INF
	state = new_state
	state_time = 0.0
	# The escape window is the mechanic the whole demo tests, so it gets its own
	# start and cancel cues. Reaching CHASE means the call landed, and the alarm
	# already covers that.
	if new_state == State.RADIOING:
		AudioDirector.play_radio_call()
	elif was_radioing and new_state != State.CHASE:
		AudioDirector.play_radio_cancelled()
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


## Duplicates the body material once and re-applies it to every mesh under Body,
## so all the parts share a single instance that can be heated in one write.
func _shared_body_material() -> ShaderMaterial:
	var meshes: Array[Node] = _body.find_children("*", "MeshInstance3D", true, false)
	var shared: ShaderMaterial = null
	for node in meshes:
		var mesh_instance: MeshInstance3D = node
		if shared == null:
			var source := mesh_instance.material_override as ShaderMaterial
			if source == null:
				return null
			shared = source.duplicate() as ShaderMaterial
		mesh_instance.material_override = shared
	return shared


func _update_color() -> void:
	if _material == null:
		return
	var heat := HEAT_CALM
	match state:
		State.SUSPICIOUS:
			heat = HEAT_SUSPICIOUS
		State.RADIOING:
			heat = HEAT_RADIO
		State.CHASE, State.SEARCH:
			heat = HEAT_HOSTILE
		_:
			# Warms as suspicion climbs, so the player can read how close they
			# are to being called in before it happens.
			heat = lerpf(HEAT_CALM, HEAT_SUSPICIOUS, vision.suspicion)
	_material.set_shader_parameter("heat", heat)
