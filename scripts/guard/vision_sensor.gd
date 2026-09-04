class_name VisionSensor
extends Node3D
## Guard eyes. Four gates, cheapest first: range, cone, line of sight, then a
## suspicion meter that fills over time rather than flipping instantly.
##
## The meter is the point. A binary "seen / not seen" flag makes detection feel
## arbitrary; a meter that fills faster the more centred and the closer the
## player is gives the player a readable moment to react.

signal player_spotted
signal suspicion_changed(value: float)

## Total cone width in degrees. The sensor checks half of this either side.
@export var fov_degrees: float = 90.0
## Sight range in metres against a standing player.
@export var range_m: float = 14.0
## Eye height above the guard's origin.
@export var eye_height: float = 1.5
## Suspicion gained per second under ideal conditions (dead centre, adjacent).
## 2.5 means roughly 0.4s from first glimpse to full detection.
@export var base_rate: float = 2.5
## Suspicion is shed at this fraction of base_rate once the player breaks any gate.
@export var decay_multiplier: float = 0.5
## Only layer 1 (world) blocks sight, so guard and player bodies never self-block.
@export_flags_3d_physics var world_mask: int = 1

## 0.0 unaware, 1.0 fully spotted.
var suspicion: float = 0.0
## True while every gate passes this frame. The guard's radio window watches this.
var has_line_of_sight: bool = false
## Where the player was when last actually seen.
var last_seen_position: Vector3 = Vector3.ZERO

var _player: Node3D = null
var _spotted_emitted: bool = false


func _physics_process(delta: float) -> void:
	var rate := _compute_fill_rate()
	has_line_of_sight = rate > 0.0

	if has_line_of_sight:
		last_seen_position = _player.global_position
		suspicion = minf(suspicion + rate * delta, 1.0)
	else:
		suspicion = maxf(suspicion - base_rate * decay_multiplier * delta, 0.0)

	suspicion_changed.emit(suspicion)

	if suspicion >= 1.0:
		if not _spotted_emitted:
			_spotted_emitted = true
			player_spotted.emit()
	else:
		_spotted_emitted = false


func reset() -> void:
	suspicion = 0.0
	has_line_of_sight = false
	_spotted_emitted = false


## Effective range this frame, accounting for the player's stance and the
## facility-wide alert level. Exposed so the radar can draw a truthful cone.
func get_effective_range() -> float:
	var stance_mult := 1.0
	var p := _get_player()
	if p != null and p.has_method("get_visibility_multiplier"):
		stance_mult = p.get_visibility_multiplier()
	return range_m * stance_mult * AlertManager.get_range_multiplier()


func get_effective_fov() -> float:
	return fov_degrees * AlertManager.get_fov_multiplier()


# --- internals -----------------------------------------------------------


func _get_player() -> Node3D:
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Node3D
	return _player


func _compute_fill_rate() -> float:
	var p := _get_player()
	if p == null:
		return 0.0

	var effective_range := get_effective_range()
	if effective_range <= 0.0:
		return 0.0

	var eye := global_position + Vector3.UP * eye_height
	var target: Vector3 = (
		p.get_sight_target_position()
		if p.has_method("get_sight_target_position")
		else p.global_position
	)

	var to_target := target - eye
	var dist := to_target.length()
	# Gate 1: range.
	if dist > effective_range or dist < 0.001:
		return 0.0

	# Gate 2: cone.
	var half_fov := deg_to_rad(get_effective_fov()) * 0.5
	var forward := -global_transform.basis.z
	var angle := forward.angle_to(to_target)
	if angle > half_fov:
		return 0.0

	# Gate 3: line of sight. An empty result means nothing blocked the ray.
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(eye, target, world_mask)
	if space.intersect_ray(query):
		return 0.0

	# Gate 4: weight the fill rate by how centred and how close the player is.
	var angle_factor := 1.0 - (angle / half_fov)
	var dist_factor := 1.0 - (dist / effective_range)
	return base_rate * (0.35 + 0.65 * angle_factor) * (0.3 + 0.7 * dist_factor)
