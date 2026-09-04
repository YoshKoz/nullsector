extends Control
## Soliton-style radar: guard positions and live vision cones, north-up,
## centred on the player.
##
## The radar is jammed for the whole of ALERT and EVASION. Taking the player's
## information away at exactly the moment they most need it is the deliberate
## design tension the original was built around, not an oversight.

## How many metres from the player the radar edge represents.
@export var radar_range_m: float = 22.0
@export var margin: float = 16.0

const COLOR_BG := Color(0.02, 0.06, 0.09, 0.82)
const COLOR_BORDER := Color(0.15, 0.85, 1.0, 0.75)
const COLOR_GRID := Color(0.15, 0.85, 1.0, 0.12)
const COLOR_ROOM_EDGE := Color(0.15, 0.85, 1.0, 0.58)
const COLOR_COVER := Color(0.15, 0.85, 1.0, 0.38)
const COLOR_PLAYER := Color(0.3, 1.0, 0.6)
const COLOR_GUARD := Color(1.0, 0.35, 0.35)
const COLOR_CONE := Color(1.0, 0.35, 0.35, 0.22)
const COLOR_CONE_HOT := Color(1.0, 0.8, 0.2, 0.38)
const COLOR_JAM := Color(1.0, 0.3, 0.25)

const CONE_SEGMENTS := 18

var _rng := RandomNumberGenerator.new()
var _player: Node3D = null
var _font: Font


func _ready() -> void:
	_rng.randomize()
	_font = ThemeDB.fallback_font
	position = Vector2(margin, margin)
	custom_minimum_size = Vector2(210, 210)
	size = custom_minimum_size


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	var centre := size * 0.5
	var radius: float = minf(size.x, size.y) * 0.5 - 4.0

	draw_circle(centre, radius, COLOR_BG)

	if AlertManager.is_radar_jammed():
		_draw_jammed(centre, radius)
	else:
		_draw_contacts(centre, radius)

	draw_arc(centre, radius, 0.0, TAU, 64, COLOR_BORDER, 2.0, true)
	_draw_gauge()


# --- normal operation -----------------------------------------------------


func _draw_contacts(centre: Vector2, radius: float) -> void:
	var scale_px: float = radius / radar_range_m

	# Range rings, for a sense of distance.
	draw_arc(centre, radius * 0.5, 0.0, TAU, 48, COLOR_GRID, 1.0, true)
	draw_line(centre - Vector2(radius, 0), centre + Vector2(radius, 0), COLOR_GRID, 1.0)
	draw_line(centre - Vector2(0, radius), centre + Vector2(0, radius), COLOR_GRID, 1.0)

	var player := _get_player()
	if player == null:
		return
	var origin := player.global_position
	_draw_room_geometry(centre, radius, scale_px, origin)

	for node in get_tree().get_nodes_in_group("guard"):
		var guard := node as Guard
		if guard == null or not is_instance_valid(guard):
			continue
		var offset := guard.global_position - origin
		var flat := Vector2(offset.x, offset.z)
		if flat.length() > radar_range_m * 1.35:
			continue
		var guard_px: Vector2 = centre + flat * scale_px
		_draw_cone(guard_px, guard, scale_px, radius, centre)
		# Guards just outside the window still get a cone but no blip.
		if flat.length() <= radar_range_m:
			draw_circle(guard_px, 4.0, COLOR_GUARD)

	# Player sits at the centre, pointing the way they face.
	_draw_player_marker(centre, player)


## The arena is part of the stealth information: without its cover blocks the
## guard cones are hard to interpret and the alternate routes look accidental.
func _draw_room_geometry(
	centre: Vector2, radius: float, scale_px: float, origin: Vector3
) -> void:
	var room := get_tree().get_first_node_in_group("room") as Room
	if room == null:
		return

	var half_room := room.room_size * 0.5
	_draw_world_rect(
		Rect2(-half_room, room.room_size),
		origin,
		centre,
		radius,
		scale_px,
		COLOR_ROOM_EDGE,
		2.0
	)

	var count: int = mini(room.partition_positions.size(), room.partition_sizes.size())
	for i in count:
		var position: Vector3 = room.partition_positions[i]
		var block_size: Vector3 = room.partition_sizes[i]
		var half_size := Vector2(block_size.x, block_size.z) * 0.5
		_draw_world_rect(
			Rect2(Vector2(position.x, position.z) - half_size, half_size * 2.0),
			origin,
			centre,
			radius,
			scale_px,
			COLOR_COVER,
			1.5
		)


func _draw_world_rect(
	rect: Rect2,
	origin: Vector3,
	centre: Vector2,
	radius: float,
	scale_px: float,
	color: Color,
	width: float
) -> void:
	var corners := PackedVector2Array([
		rect.position,
		rect.position + Vector2(rect.size.x, 0.0),
		rect.end,
		rect.position + Vector2(0.0, rect.size.y),
	])
	for i in 4:
		_draw_world_segment(
			corners[i], corners[(i + 1) % 4], origin, centre, radius, scale_px, color, width
		)


func _draw_world_segment(
	world_a: Vector2,
	world_b: Vector2,
	origin: Vector3,
	centre: Vector2,
	radius_px: float,
	scale_px: float,
	color: Color,
	width: float
) -> void:
	var local_a := world_a - Vector2(origin.x, origin.z)
	var local_b := world_b - Vector2(origin.x, origin.z)
	var clipped := _clip_segment_to_circle(local_a, local_b, radar_range_m)
	if clipped.size() != 2:
		return
	draw_line(centre + clipped[0] * scale_px, centre + clipped[1] * scale_px, color, width, true)


func _clip_segment_to_circle(a: Vector2, b: Vector2, radius: float) -> PackedVector2Array:
	var direction := b - a
	var quadratic_a := direction.dot(direction)
	if quadratic_a <= 0.000001:
		return PackedVector2Array([a, b]) if a.length() <= radius else PackedVector2Array()
	var quadratic_b := 2.0 * a.dot(direction)
	var quadratic_c := a.dot(a) - radius * radius
	var discriminant := quadratic_b * quadratic_b - 4.0 * quadratic_a * quadratic_c
	if discriminant < 0.0:
		return PackedVector2Array()
	var root := sqrt(discriminant)
	var t0 := (-quadratic_b - root) / (2.0 * quadratic_a)
	var t1 := (-quadratic_b + root) / (2.0 * quadratic_a)
	var first: float = maxf(0.0, minf(t0, t1))
	var last: float = minf(1.0, maxf(t0, t1))
	if last < first:
		return PackedVector2Array()
	return PackedVector2Array([a + direction * first, a + direction * last])


func _draw_cone(guard_px: Vector2, guard: Guard, scale_px: float, radius: float, centre: Vector2) -> void:
	var sensor := guard.vision
	if sensor == null:
		return
	var range_px: float = sensor.get_effective_range() * scale_px
	var half_fov: float = deg_to_rad(sensor.get_effective_fov()) * 0.5

	# World forward is -Z; on a north-up radar that maps straight to (x, z).
	var forward := -guard.global_transform.basis.z
	var base_angle := atan2(forward.z, forward.x)

	var points := PackedVector2Array()
	points.append(guard_px)
	for i in CONE_SEGMENTS + 1:
		var t := float(i) / float(CONE_SEGMENTS)
		var a := base_angle - half_fov + half_fov * 2.0 * t
		points.append(guard_px + Vector2(cos(a), sin(a)) * range_px)

	var hot: bool = sensor.suspicion > 0.05
	var color: Color = COLOR_CONE_HOT if hot else COLOR_CONE
	if hot:
		color.a = lerpf(COLOR_CONE.a, COLOR_CONE_HOT.a, sensor.suspicion)
	draw_colored_polygon(points, color)


func _draw_player_marker(centre: Vector2, player: Node3D) -> void:
	var forward := -player.global_transform.basis.z
	var angle := atan2(forward.z, forward.x)
	var tip := centre + Vector2(cos(angle), sin(angle)) * 8.0
	var left := centre + Vector2(cos(angle + 2.4), sin(angle + 2.4)) * 6.0
	var right := centre + Vector2(cos(angle - 2.4), sin(angle - 2.4)) * 6.0
	draw_colored_polygon(PackedVector2Array([tip, left, right]), COLOR_PLAYER)


# --- jamming --------------------------------------------------------------


func _draw_jammed(centre: Vector2, radius: float) -> void:
	# Reseeding every frame is what makes the static crawl.
	_rng.seed = Time.get_ticks_msec()
	for i in 90:
		var a := _rng.randf_range(0.0, TAU)
		var r := _rng.randf_range(0.0, radius)
		var p := centre + Vector2(cos(a), sin(a)) * r
		var shade := _rng.randf_range(0.15, 0.5)
		draw_circle(p, _rng.randf_range(0.8, 2.0), Color(0.5, 0.7, 0.8, shade))

	for i in 5:
		var y := centre.y + _rng.randf_range(-radius, radius)
		var half_w: float = sqrt(maxf(radius * radius - pow(y - centre.y, 2.0), 0.0))
		draw_line(
			Vector2(centre.x - half_w, y),
			Vector2(centre.x + half_w, y),
			Color(1.0, 1.0, 1.0, _rng.randf_range(0.05, 0.18)),
			1.0
		)

	var label := "JAMMED"
	var text_size := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 18)
	draw_string(
		_font,
		centre - Vector2(text_size.x * 0.5, -6.0),
		label,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		18,
		COLOR_JAM
	)


# --- alert gauge ----------------------------------------------------------


func _draw_gauge() -> void:
	if AlertManager.gauge_max <= 0.0:
		return
	var bar_rect := Rect2(Vector2(6.0, size.y - 14.0), Vector2(size.x - 12.0, 8.0))
	draw_rect(bar_rect, Color(0.05, 0.08, 0.1, 0.85))

	var ratio: float = clampf(AlertManager.gauge / AlertManager.gauge_max, 0.0, 1.0)
	var fill := bar_rect
	fill.size.x *= ratio
	draw_rect(fill, COLOR_JAM if AlertManager.state == AlertManager.State.ALERT else Color(1.0, 0.72, 0.2))
	draw_rect(bar_rect, COLOR_BORDER, false, 1.0)

	draw_string(
		_font,
		bar_rect.position + Vector2(2.0, -4.0),
		AlertManager.state_name(),
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		12,
		COLOR_BORDER
	)


func _get_player() -> Node3D:
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Node3D
	return _player
