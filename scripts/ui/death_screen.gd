class_name DeathScreen
extends UiScreen
## On Vitals.died: after a short beat, the screen sinks into ink with a drawn-out "FALLEN"
## plaque in pale gold and cinnabar, one original line of parting, and "Rise Again".
## Respawn calls Game.state().respawn() when the backend exists, else Vitals.reset() and
## reloads the scene.

const DELAY := 0.9
const FALLEN := Color(0.88, 0.36, 0.27)
const FALLEN_LINES := [
	"Your breath thins into the mountain mist.",
	"The lantern gutters out before its hour.",
	"Your dao ends mid-stroke; the peaks keep their counsel.",
	"What you gathered returns to the five elements.",
	"You fall between heartbeats. The valley does not look up.",
	"The spirit slips from your channels like dawn fog.",
	"A disciple is stilled; the mountain does not bow.",
	"Your name lingers in the pines, then thins.",
	"The last step was steep. Rest a while, then climb.",
	"The mist closes over the path behind you.",
	"Your pulse quiets. Somewhere, a bell is struck once.",
	"You are not the first to kneel to this peak.",
]

var title: Label
var message: Label
var respawn_button: Button
var _tween: Tween

func _ready() -> void:
	layer = 9
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("ui_screen")
	_build_base(Color(0.025, 0.035, 0.03, 0.86))
	var col := _center_panel(480)
	var panel := col.get_parent() as PanelContainer
	if panel:
		panel.add_theme_stylebox_override("panel", UiTheme.box(Color(0.045, 0.06, 0.055, 0.92), Color(UiTheme.WARM, 0.45), 1, 28.0, 6))
	col.add_theme_constant_override("separation", 12)
	var over := UiTheme.label(col, 12, UiTheme.DIM)
	over.text = "THE PATH ENDS HERE"
	over.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var spaced := FontVariation.new()
	spaced.base_font = UiTheme.font()
	spaced.spacing_glyph = 4
	over.add_theme_font_override("font", spaced)
	title = UiTheme.label(col, 46, FALLEN)
	title.text = "FALLEN"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var title_font := FontVariation.new()
	title_font.base_font = UiTheme.font()
	title_font.spacing_glyph = 8
	title.add_theme_font_override("font", title_font)
	title.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.75))
	title.add_theme_constant_override("shadow_outline_size", 6)
	col.add_child(_rule())
	message = UiTheme.label(col, 16)
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	message.custom_minimum_size = Vector2(410, 52)
	message.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.add_child(_rule())
	respawn_button = UiTheme.button(col, "Rise Again", respawn, Vector2(188, 40))
	respawn_button.focus_mode = Control.FOCUS_ALL
	var focus := UiTheme.box(Color(0, 0, 0, 0), UiTheme.WARM, 2, 6.0)
	focus.draw_center = false
	respawn_button.add_theme_stylebox_override("focus", focus)
	respawn_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var tail := UiTheme.label(col, 12, UiTheme.DIM)
	tail.text = "The mist will take you back."
	tail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	visible = false
	var v := Game.vitals()
	if v.has_signal("died"):
		v.connect("died", _on_died)

## A thin pale-gold rule with a small jade diamond at its centre.
func _rule() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	var l := ColorRect.new()
	l.color = Color(UiTheme.WARM, 0.42)
	l.custom_minimum_size = Vector2(176, 1)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	var gem := UiTheme.label(row, 11, UiTheme.JADE)
	gem.text = "◆"
	gem.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var r := ColorRect.new()
	r.color = Color(UiTheme.WARM, 0.42)
	r.custom_minimum_size = Vector2(176, 1)
	r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(r)
	return row

func _on_died() -> void:
	if _tween:
		_tween.kill()
	_tween = create_tween()
	_tween.tween_interval(DELAY)
	_tween.tween_callback(show_screen)

func pick_line() -> String:
	return FALLEN_LINES[int(Time.get_ticks_usec() / 997) % FALLEN_LINES.size()]

func show_screen() -> void:
	# close the pack or the pause menu first
	for n in get_tree().get_nodes_in_group("ui_screen"):
		if n != self and n.visible:
			if n.has_method("resume"):
				n.resume()
			elif n.has_method("toggle"):
				n.toggle()
	var hud := get_tree().get_first_node_in_group("hud")
	if hud and hud.get("toast_label"):
		hud.toast_label.modulate.a = 0.0
	message.text = pick_line()
	root.modulate.a = 0.0
	visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if respawn_button != null and is_instance_valid(respawn_button):
		respawn_button.grab_focus.call_deferred()
	create_tween().tween_property(root, "modulate:a", 1.0, 0.6)

func respawn() -> void:
	visible = false
	if _tween:
		_tween.kill()
	get_tree().paused = false
	var st := Game.state()
	if st and st.has_method("respawn"):
		st.call("respawn")
	else:
		Game.vitals().reset()
		get_tree().reload_current_scene()
