extends Control
## Tuning instrumentation, toggled with F3.
##
## This is not optional polish. Milestone 1 is a feel-tuning exercise, and every
## number that decides whether the player gets seen -- suspicion rate, stance
## range multipliers, noise radii -- is invisible without this. Tuning a hidden
## system is guesswork.

@export var enabled_on_start: bool = true

var _label: Label
var _panel: PanelContainer
var _draw_3d: MeshInstance3D
var _mesh: ImmediateMesh
var _player: Node3D = null

const RING_SEGMENTS := 40


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_panel()
	visible = enabled_on_start


func _build_panel() -> void:
	_panel = PanelContainer.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.02, 0.05, 0.08, 0.8)
	style.border_color = Color(0.15, 0.85, 1.0, 0.5)
	style.set_border_width_all(1)
	style.set_content_margin_all(8)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)
	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_label = Label.new()
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_size_override("font_size", 13)
	_label.add_theme_color_override("font_color", Color(0.7, 0.95, 1.0))
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_panel.add_child(_label)


## Built lazily against the player's own parent rather than the scene root.
## The root is not always a Node3D -- under the screenshot and test harnesses it
## is a plain Node -- and anchoring to the 3D world the player lives in works in
## every case.
func _build_3d_draw() -> void:
	var player := _get_player()
	if player == null:
		return
	var host := player.get_parent()
	if host == null or not (host is Node3D):
		return
	_mesh = ImmediateMesh.new()
	_draw_3d = MeshInstance3D.new()
	_draw_3d.name = "DebugDraw3D"
	_draw_3d.mesh = _mesh
	# Debug lines should be readable through geometry, not buried in it.
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.no_depth_test = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_draw_3d.material_override = mat
	host.add_child(_draw_3d)


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("debug_toggle"):
		visible = not visible
		AudioDirector.play_ui_switch()
		if _draw_3d != null:
			_draw_3d.visible = visible
	if not visible:
		return
	_label.text = _build_text()
	_redraw_3d()


# --- text -----------------------------------------------------------------


func _build_text() -> String:
	var lines: Array[String] = []
	lines.append("E KNOCK   F3 DEBUG   R RESET")
	lines.append("PERFORMANCE  %d FPS" % Engine.get_frames_per_second())
	lines.append(
		"\nALERT  %s\nGAUGE  %.1f / %.1f"
		% [AlertManager.state_name(), AlertManager.gauge, AlertManager.gauge_max]
	)
	lines.append("DETECTED  %s" % ("YES" if AlertManager.is_player_seen() else "NO"))
	if AlertManager.has_last_known:
		var lk := AlertManager.last_known_position
		lines.append("LAST KNOWN  %.1f, %.1f" % [lk.x, lk.z])

	var player := _get_player() as Player
	if player != null:
		var position := player.global_position
		lines.append(
			(
				"\nPLAYER  %s"
				+ "\nPOSITION  X %+.2f  Y %+.2f  Z %+.2f"
				+ "\nVELOCITY  X %+.2f  Z %+.2f"
				+ "\nSPEED %.1f M/S  NOISE %.1f M"
				+ "\nVISIBILITY X%.2f  COVER %s"
			)
			% [
				player.stance_name(),
				position.x,
				position.y,
				position.z,
				player.velocity.x,
				player.velocity.z,
				player.current_speed,
				player.get_noise_radius(),
				player.get_visibility_multiplier(),
				"YES" if player.is_wall_pressed else "NO",
			]
		)

	for node in get_tree().get_nodes_in_group("guard"):
		var guard := node as Guard
		if guard == null:
			continue
		var los: String = "LOS" if guard.vision.has_line_of_sight else "   "
		var extra := ""
		if guard.state == Guard.State.RADIOING:
			extra = "  radio %.2f / %.2f" % [guard.state_time, guard.radio_time]
		lines.append(
			"\nGUARD  %-10s  %s\nSUSP %s %.2f%s"
			% [
				guard.state_name(),
				los,
				_bar(guard.vision.suspicion, 10),
				guard.vision.suspicion,
				extra,
			]
		)
	return "\n".join(lines)


func _bar(value: float, width: int) -> String:
	var filled: int = int(round(clampf(value, 0.0, 1.0) * width))
	return "[%s%s]" % ["#".repeat(filled), ".".repeat(width - filled)]


# --- 3d overlay -----------------------------------------------------------


func _redraw_3d() -> void:
	if _mesh == null:
		_build_3d_draw()
		if _mesh == null:
			return
	_mesh.clear_surfaces()
	_mesh.surface_begin(Mesh.PRIMITIVE_LINES)

	# Most recent footstep noise, fading out over a second.
	var age := NoiseBus.seconds_since_last_noise()
	if age < 1.0 and NoiseBus.last_radius > 0.0:
		var alpha: float = 1.0 - age
		_ring(
			NoiseBus.last_position,
			NoiseBus.last_radius,
			Color(1.0, 0.85, 0.2, alpha * 0.9)
		)

	# Where guards think the player is.
	if AlertManager.has_last_known:
		_cross(AlertManager.last_known_position, 1.0, Color(1.0, 0.3, 0.3, 0.9))

	# Each guard's live sight range, which shrinks as the player goes prone.
	for node in get_tree().get_nodes_in_group("guard"):
		var guard := node as Guard
		if guard == null or guard.vision == null:
			continue
		_cone(guard, Color(1.0, 0.4, 0.4, 0.55))

	_mesh.surface_end()


func _ring(centre: Vector3, radius: float, color: Color) -> void:
	var y := centre.y + 0.06
	for i in RING_SEGMENTS:
		var a0 := TAU * float(i) / float(RING_SEGMENTS)
		var a1 := TAU * float(i + 1) / float(RING_SEGMENTS)
		_mesh.surface_set_color(color)
		_mesh.surface_add_vertex(Vector3(centre.x + cos(a0) * radius, y, centre.z + sin(a0) * radius))
		_mesh.surface_set_color(color)
		_mesh.surface_add_vertex(Vector3(centre.x + cos(a1) * radius, y, centre.z + sin(a1) * radius))


func _cross(centre: Vector3, s: float, color: Color) -> void:
	var y := centre.y + 0.06
	for pair in [
		[Vector3(-s, 0, 0), Vector3(s, 0, 0)],
		[Vector3(0, 0, -s), Vector3(0, 0, s)],
	]:
		_mesh.surface_set_color(color)
		_mesh.surface_add_vertex(Vector3(centre.x + pair[0].x, y, centre.z + pair[0].z))
		_mesh.surface_set_color(color)
		_mesh.surface_add_vertex(Vector3(centre.x + pair[1].x, y, centre.z + pair[1].z))


func _cone(guard: Guard, color: Color) -> void:
	var sensor := guard.vision
	var r := sensor.get_effective_range()
	var half := deg_to_rad(sensor.get_effective_fov()) * 0.5
	var origin := guard.global_position + Vector3.UP * 0.08
	var forward := -guard.global_transform.basis.z
	var base := atan2(forward.z, forward.x)

	var prev := Vector3.ZERO
	for i in RING_SEGMENTS + 1:
		var t := float(i) / float(RING_SEGMENTS)
		var a := base - half + half * 2.0 * t
		var p := origin + Vector3(cos(a) * r, 0.0, sin(a) * r)
		if i == 0:
			# Edge from the guard out to the start of the arc.
			_mesh.surface_set_color(color)
			_mesh.surface_add_vertex(origin)
			_mesh.surface_set_color(color)
			_mesh.surface_add_vertex(p)
		else:
			_mesh.surface_set_color(color)
			_mesh.surface_add_vertex(prev)
			_mesh.surface_set_color(color)
			_mesh.surface_add_vertex(p)
		prev = p
	# Closing edge back to the guard.
	_mesh.surface_set_color(color)
	_mesh.surface_add_vertex(prev)
	_mesh.surface_set_color(color)
	_mesh.surface_add_vertex(origin)


func _get_player() -> Node3D:
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as Node3D
	return _player
