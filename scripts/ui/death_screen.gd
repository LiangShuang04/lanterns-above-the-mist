class_name DeathScreen
extends UiScreen
## On Vitals.died: after a short beat, the screen goes dark red-black with "You died", a
## line from data/ui_text.json death_messages, and Respawn. Respawn calls
## Game.state().respawn() when the backend exists, else Vitals.reset() and reloads the scene.

const DELAY := 0.9

var title: Label
var message: Label
var respawn_button: Button
var _tween: Tween

func _ready() -> void:
	layer = 9
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("ui_screen")
	_build_base(Color(0.06, 0.01, 0.0, 0.72))
	var col := _center_panel(440)
	title = UiTheme.label(col, 34, Color(0.86, 0.30, 0.22))
	title.text = "You died"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	message = UiTheme.label(col, 15)
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	message.custom_minimum_size = Vector2(400, 44)
	respawn_button = UiTheme.button(col, "Respawn", respawn, Vector2(0, 38))
	visible = false
	Game.vitals().died.connect(_on_died)

func _on_died() -> void:
	if _tween:
		_tween.kill()
	_tween = create_tween()
	_tween.tween_interval(DELAY)
	_tween.tween_callback(show_screen)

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
	message.text = UiTheme.pick("death_messages", "The wasteland claims another.")
	root.modulate.a = 0.0
	visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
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
