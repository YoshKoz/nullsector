class_name Player
extends CharacterBody3D
## Player operative. Three stances trading speed against noise and visibility.
##
## Stance is the whole stealth vocabulary in Milestone 1:
##   PRONE  is silent and hard to see, but barely moves.
##   RUN    crosses the room fast and can be heard across it.
## Everything else sits between those two poles.

enum Stance { STAND, CROUCH, PRONE }

const SPEED_RUN := 5.0
const SPEED_WALK := 2.6
const SPEED_CROUCH := 1.6
const SPEED_PRONE := 0.8

## Radius within which a guard hears a footstep. Prone is genuinely silent.
const NOISE_RUN := 10.0
const NOISE_WALK := 5.0
const NOISE_CROUCH := 2.5
const NOISE_PRONE := 0.0
## A deliberate tap against nearby cover. Loud enough to pull one guard away,
## but far quieter than a gunshot would be in later weapon missions.
const NOISE_KNOCK := 12.0
const KNOCK_RANGE := 1.35
const KNOCK_COOLDOWN := 0.8

## Pressing movement into nearby cover automatically anchors the operative to
## its face. The room uses the exposed end of that exact collider for its
## contextual corner camera.
const WALL_PRESS_RANGE := 0.95
const WALL_PRESS_ENTER_DOT := 0.62
const WALL_PRESS_HOLD_DOT := 0.3

## Multiplies a guard's sight range. Crawling is what makes cover-less
## approaches possible.
const VIS_STAND := 1.0
const VIS_CROUCH := 0.7
const VIS_PRONE := 0.45

const HEIGHT_STAND := 1.8
const HEIGHT_CROUCH := 1.2
const HEIGHT_PRONE := 0.5

const CAPSULE_RADIUS := 0.25
const GRAVITY := 22.0
const ACCEL := 14.0
const TURN_SPEED := 12.0

@onready var _collider: CollisionShape3D = $Collider
@onready var _body: Node3D = $Body

var stance: Stance = Stance.STAND
var is_running: bool = false
var current_speed: float = 0.0
var is_wall_pressed: bool = false
var wall_normal: Vector3 = Vector3.ZERO
var wall_corner_position: Vector3 = Vector3.ZERO

var _pressed_wall: StaticBody3D

var _noise_cooldown: float = 0.0
var _knock_cooldown: float = 0.0
var _capsule: CapsuleShape3D


func _ready() -> void:
	add_to_group("player")
	# The shape is duplicated so runtime height changes never write back into
	# a resource shared with another scene.
	_capsule = (_collider.shape as CapsuleShape3D).duplicate()
	_collider.shape = _capsule
	_apply_stance()


func _physics_process(delta: float) -> void:
	_handle_stance_input()
	_knock_cooldown = maxf(_knock_cooldown - delta, 0.0)
	if Input.is_action_just_pressed("action"):
		try_knock()

	var input := Input.get_vector("move_left", "move_right", "move_fwd", "move_back")
	var direction := _camera_relative(input)
	_update_wall_press(direction)
	var movement_direction := direction
	if is_wall_pressed:
		# Keep sliding along cover available while cancelling the component that
		# would continuously push the capsule into the collider.
		movement_direction = direction.slide(wall_normal)
		movement_direction.y = 0.0
		if movement_direction.length_squared() > 0.001:
			movement_direction = movement_direction.normalized()

	var target_speed := _stance_speed()
	var target_velocity := movement_direction * target_speed

	velocity.x = move_toward(velocity.x, target_velocity.x, ACCEL * delta)
	velocity.z = move_toward(velocity.z, target_velocity.z, ACCEL * delta)

	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta

	move_and_slide()
	# The floor is one flat box and its top is always exactly y = 0 (see
	# Room._build_floor). is_on_floor() can miss contact for a frame -- a
	# stance resize mid-press or a slide against cover both do it -- letting
	# gravity tick before the capsule re-settles, which occasionally tunnels
	# it a hair below the floor. Clamping to the known floor height catches
	# that without waiting on a real collision to push the body back out.
	if global_position.y < 0.0:
		global_position.y = 0.0
		velocity.y = 0.0

	current_speed = Vector2(velocity.x, velocity.z).length()
	if is_wall_pressed:
		_face_direction(-wall_normal, delta)
	elif direction.length_squared() > 0.001:
		_face_direction(direction, delta)
	_tick_noise(delta)


# --- queried by the guard's vision sensor --------------------------------


## Guards multiply their sight range by this. Lower means harder to see.
func get_visibility_multiplier() -> float:
	match stance:
		Stance.CROUCH:
			return VIS_CROUCH
		Stance.PRONE:
			return VIS_PRONE
		_:
			return VIS_STAND


## Guards raycast to this point, not to the feet.
func get_sight_target_position() -> Vector3:
	return global_position + Vector3.UP * (_stance_height() * 0.6)


func get_noise_radius() -> float:
	if current_speed < 0.15:
		return 0.0
	match stance:
		Stance.PRONE:
			return NOISE_PRONE
		Stance.CROUCH:
			return NOISE_CROUCH
		_:
			return NOISE_RUN if is_running else NOISE_WALK


func stance_name() -> String:
	match stance:
		Stance.CROUCH:
			return "CROUCH"
		Stance.PRONE:
			return "PRONE"
		_:
			return "RUN" if is_running and current_speed > 0.15 else "STAND"


## Tapping E while facing close cover emits the sound from the impact point,
## so guards investigate the wall rather than the player's exact position.
func try_knock() -> bool:
	if _knock_cooldown > 0.0:
		return false
	var origin := global_position + Vector3.UP * minf(_stance_height() * 0.5, 0.8)
	var forward := -global_transform.basis.z
	var query := PhysicsRayQueryParameters3D.create(
		origin, origin + forward * KNOCK_RANGE, Room.WORLD_LAYER
	)
	query.exclude = [get_rid()]
	query.collide_with_areas = false
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return false
	_knock_cooldown = KNOCK_COOLDOWN
	NoiseBus.emit_noise(hit.position as Vector3, NOISE_KNOCK)
	return true


## Restore a fresh attempt, including stance, facing and sound timing.
func reset() -> void:
	clear_wall_press()
	stance = Stance.STAND
	is_running = false
	current_speed = 0.0
	velocity = Vector3.ZERO
	rotation = Vector3.ZERO
	_noise_cooldown = 0.0
	_knock_cooldown = 0.0
	_apply_stance()


## Clears the contextual cover state. Room.reset() also calls this so a
## restart can never leave the close camera active at the spawn point.
func clear_wall_press() -> void:
	is_wall_pressed = false
	_pressed_wall = null
	wall_normal = Vector3.ZERO
	wall_corner_position = Vector3.ZERO


# --- internals -----------------------------------------------------------


func _handle_stance_input() -> void:
	var changed := false
	if Input.is_action_just_pressed("crouch"):
		stance = Stance.STAND if stance == Stance.CROUCH else Stance.CROUCH
		changed = true
	if Input.is_action_just_pressed("prone"):
		stance = Stance.STAND if stance == Stance.PRONE else Stance.PRONE
		changed = true
	# Running only makes sense upright.
	is_running = Input.is_action_pressed("run") and stance == Stance.STAND
	if changed:
		_apply_stance()


func _stance_speed() -> float:
	match stance:
		Stance.CROUCH:
			return SPEED_CROUCH
		Stance.PRONE:
			return SPEED_PRONE
		_:
			return SPEED_RUN if is_running else SPEED_WALK


func _stance_height() -> float:
	match stance:
		Stance.CROUCH:
			return HEIGHT_CROUCH
		Stance.PRONE:
			return HEIGHT_PRONE
		_:
			return HEIGHT_STAND


func _apply_stance() -> void:
	var height := _stance_height()
	# A capsule cannot be shorter than its own two hemispheres.
	_capsule.height = maxf(height, CAPSULE_RADIUS * 2.0)
	_collider.position.y = _capsule.height * 0.5
	# The visual is one unit tall at rest, so scaling it by the stance height
	# keeps mesh and collider in agreement without a second resource.
	_body.scale = Vector3(1.0, height / HEIGHT_STAND, 1.0)
	_body.position.y = height * 0.5


## Detects deliberate pressure into a wall and records the nearest exposed end
## of the actual box collider. Continuing to hold toward the wall retains the
## state while diagonal input is projected into cover-parallel movement.
func _update_wall_press(direction: Vector3) -> void:
	if direction.length_squared() < 0.001:
		clear_wall_press()
		return

	var cast_direction := direction.normalized()
	var probes: Array[Vector3] = [cast_direction]
	if is_wall_pressed:
		if direction.dot(-wall_normal) < WALL_PRESS_HOLD_DOT:
			clear_wall_press()
			return
		# Straight into the held face first, so sliding along cover keeps the
		# same wall. Standing off an outside corner that probe leaves the block
		# entirely, though, and dropping the press there makes it re-enter on the
		# very next frame from the input direction: an alternating press that
		# whips the contextual camera. The input direction is the fallback.
		probes = [-wall_normal, cast_direction]

	var origin := global_position + Vector3.UP * minf(_stance_height() * 0.45, 0.75)
	var hit := {}
	for probe in probes:
		var query := PhysicsRayQueryParameters3D.create(
			origin, origin + probe * WALL_PRESS_RANGE, Room.WORLD_LAYER
		)
		query.exclude = [get_rid()]
		query.collide_with_areas = false
		var result := get_world_3d().direct_space_state.intersect_ray(query)
		if result.is_empty():
			continue
		var normal: Vector3 = result["normal"]
		normal.y = 0.0
		# Floors and ceilings are not cover.
		if normal.length_squared() < 0.9:
			continue
		if not is_wall_pressed and direction.dot(-normal.normalized()) < WALL_PRESS_ENTER_DOT:
			continue
		if result["collider"] as StaticBody3D == null:
			continue
		hit = result
		break

	if hit.is_empty():
		clear_wall_press()
		return

	var hit_normal: Vector3 = hit["normal"]
	hit_normal.y = 0.0
	hit_normal = hit_normal.normalized()
	var body := hit["collider"] as StaticBody3D
	# Keep face identity so midpoint hysteresis survives floor settling.
	var same_face := is_wall_pressed and _pressed_wall == body and wall_normal.dot(hit_normal) > 0.99
	wall_normal = hit_normal
	wall_corner_position = _nearest_wall_corner(body, hit["position"] as Vector3, same_face)
	_pressed_wall = body
	is_wall_pressed = true


func _nearest_wall_corner(body: StaticBody3D, hit_position: Vector3, same_face: bool = false) -> Vector3:
	var collider := body.get_node_or_null("Collision") as CollisionShape3D
	if collider == null or not collider.shape is BoxShape3D:
		return hit_position

	var box := collider.shape as BoxShape3D
	var half := box.size * 0.5
	var local_player := collider.to_local(global_position)
	var local_normal := collider.global_transform.basis.inverse() * wall_normal
	local_normal = local_normal.normalized()
	# Switch 12 cm beyond centre; tiny midpoint corrections retain the current end.
	if same_face:
		var local_corner := collider.to_local(wall_corner_position)
		var along := local_player.z if absf(local_normal.x) > absf(local_normal.z) else local_player.x
		var selected := local_corner.z if absf(local_normal.x) > absf(local_normal.z) else local_corner.x
		if along * signf(selected) >= -0.12:
			return wall_corner_position
		local_player.y = local_corner.y
	var first := local_player
	var second := local_player

	if absf(local_normal.x) > absf(local_normal.z):
		first.x = signf(local_normal.x) * half.x
		second.x = first.x
		first.z = -half.z
		second.z = half.z
	else:
		first.z = signf(local_normal.z) * half.z
		second.z = first.z
		first.x = -half.x
		second.x = half.x

	var first_global := collider.to_global(first)
	var second_global := collider.to_global(second)
	var first_dist := global_position.distance_to(first_global)
	var second_dist := global_position.distance_to(second_global)
	var nearest := first_global if first_dist <= second_dist else second_global

	return nearest


## Input is interpreted against the camera's yaw so "forward" always means
## "away from the viewer", whichever way a room's fixed camera happens to face.
func _camera_relative(input: Vector2) -> Vector3:
	if input.length_squared() < 0.001:
		return Vector3.ZERO
	var yaw := 0.0
	# Context cameras must not rotate the controls when they become current.
	# Movement remains anchored to the room's authored overhead view.
	var room := get_parent() as Room
	var cam: Camera3D = room.camera if room != null else get_viewport().get_camera_3d()
	if cam != null:
		yaw = cam.global_rotation.y
	var basis_yaw := Basis(Vector3.UP, yaw)
	var dir := basis_yaw * Vector3(input.x, 0.0, input.y)
	dir.y = 0.0
	return dir.normalized()


func _face_direction(dir: Vector3, delta: float) -> void:
	# Forward is -Z, so the yaw that points -Z along dir is atan2(-x, -z).
	var target_yaw := atan2(-dir.x, -dir.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, TURN_SPEED * delta)


func _tick_noise(delta: float) -> void:
	_noise_cooldown -= delta
	if _noise_cooldown > 0.0:
		return
	var radius := get_noise_radius()
	if radius <= 0.0:
		# Still reset the timer so the first step after standing up is prompt.
		_noise_cooldown = 0.3
		return
	NoiseBus.emit_noise(global_position, radius)
	# Faster movement means more frequent footfalls.
	_noise_cooldown = clampf(2.4 / maxf(current_speed, 0.1), 0.28, 1.2)
