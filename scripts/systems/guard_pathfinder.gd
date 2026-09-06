extends RefCounted
## Shared visibility graph around cover, with clearance for a guard capsule.
const CLEARANCE := 0.54
var _level: LevelDefinition
var _graph := AStar3D.new()
var _corners: Array[Vector3] = []


func build(level: LevelDefinition) -> void:
	_level = level
	_graph.clear()
	_corners.clear()
	for i in level.cover_positions.size():
		var rect := level.cover_rect(i).grow(CLEARANCE + 0.02)
		for point in [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]:
			var corner := Vector3(point.x, 0.0, point.y)
			if walkable(corner):
				_graph.add_point(_corners.size(), corner)
				_corners.append(corner)
	for i in _corners.size():
		for j in range(i):
			if clear_segment(_corners[i], _corners[j]):
				_graph.connect_points(i, j)


func walkable(point: Vector3) -> bool:
	return _level.is_inside(point, CLEARANCE) and not _level.is_blocked(point, CLEARANCE)


func clear_segment(from: Vector3, to: Vector3) -> bool:
	if not walkable(from) or not walkable(to):
		return false
	for i in _level.cover_positions.size():
		var rect := _level.cover_rect(i).grow(CLEARANCE)
		var box := AABB(Vector3(rect.position.x, -1.0, rect.position.y), Vector3(rect.size.x, 2.0, rect.size.y))
		if box.intersects_segment(Vector3(from.x, 0, from.z), Vector3(to.x, 0, to.z)) != null:
			return false
	return true


func find_path(from: Vector3, target: Vector3) -> PackedVector3Array:
	from.y = 0.0
	target.y = 0.0
	if not walkable(from):
		return PackedVector3Array()
	# Knocks originate on walls; investigate the closest accessible floor point.
	if not walkable(target):
		var best := INF
		var projected := target
		for point in _corners:
			var distance := point.distance_squared_to(target)
			if distance < best:
				best = distance
				projected = point
		target = projected
	if clear_segment(from, target):
		return PackedVector3Array([from, target])
	var start_id := _corners.size()
	var end_id := start_id + 1
	_graph.add_point(start_id, from)
	_graph.add_point(end_id, target)
	for i in _corners.size():
		if clear_segment(from, _corners[i]):
			_graph.connect_points(start_id, i)
		if clear_segment(target, _corners[i]):
			_graph.connect_points(end_id, i)
	var result := _graph.get_point_path(start_id, end_id)
	_graph.remove_point(start_id)
	_graph.remove_point(end_id)
	return result
