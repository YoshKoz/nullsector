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
var _outline_frame: int = -1
var _outline := PackedVector3Array()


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
	_outline_frame = -1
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


## World-space floor footprint shared by the radar and the 3D overlay.
## Rays stop at the first world collider, just like the detection sensor.
func get_visible_outline() -> PackedVector3Array:
	var frame := Engine.get_physics_frames()
	if _outline_frame == frame:
		return _outline
	_outline_frame = frame
	_outline.clear()
	var eye := global_position + Vector3.UP * eye_height
	var forward := -global_transform.basis.z
	var heading := atan2(forward.z, forward.x)
	var half_fov := deg_to_rad(get_effective_fov()) * 0.5
	var sight_range := get_effective_range()
	var angles: Array[float] = []
	for i in 49:
		angles.append(lerpf(-half_fov, half_fov, float(i) / 48.0))
	# Sample both sides of obstacle corners as well as the regular arc. This
	# preserves sharp shadow edges instead of cutting triangles through cover.
	var room := get_parent().get_parent() as Room
	if room != null:
		var rectangles: Array[Rect2] = [Rect2(-room.room_size * 0.5, room.room_size)]
		for i in room.level.cover_positions.size():
			rectangles.append(room.level.cover_rect(i))
		for rect in rectangles:
			for corner in [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]:
				var offset: Vector2 = corner - Vector2(eye.x, eye.z)
				var angle := wrapf(offset.angle() - heading, -PI, PI)
				for epsilon in [-0.0001, 0.0, 0.0001]:
					var sample: float = angle + epsilon
					if sample > -half_fov and sample < half_fov:
						angles.append(sample)
	angles.sort()
	_outline.append(global_position)
	var space := get_world_3d().direct_space_state
	var previous_angle := -INF
	for angle in angles:
		if angle - previous_angle < 0.000001:
			continue
		previous_angle = angle
		var direction := Vector3(cos(heading + angle), 0.0, sin(heading + angle))
		var endpoint := eye + direction * sight_range
		var query := PhysicsRayQueryParameters3D.create(eye, endpoint, world_mask)
		query.collide_with_areas = false
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			endpoint = hit.position
		endpoint.y = global_position.y
		_outline.append(endpoint)
	return _outline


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
