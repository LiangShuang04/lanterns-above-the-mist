extends "res://tests/run_tests.gd"
## UI input isolation: a UI screen blocks every gameplay action (dodge, ragdoll, jump,
## attack, cast, fly, emote, dye, meditate) and the press that closes it is ignored
## until released. Uses the real player scene and the real Options pad handler.

class FakePack extends CanvasLayer:
	func _ready() -> void:
		add_to_group("ui_screen")
		add_to_group("pack_ui")
	func toggle() -> void:
		visible = not visible

var player: CharacterBody3D
var pack: FakePack

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("UI input test suite timed out")
		quit(1)
	)

func _ensure_pad(action: String, button: JoyButton) -> void:
	if not InputMap.has_action(action):
		return
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadButton and (e as InputEventJoypadButton).button_index == button:
			return
	var ev := InputEventJoypadButton.new()
	ev.button_index = button
	InputMap.action_add_event(action, ev)

func _joy(button: JoyButton, pressed: bool) -> void:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	e.pressed = pressed
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func _run() -> void:
	_ensure_pad("dodge", JOY_BUTTON_B)
	_ensure_pad("ragdoll", JOY_BUTTON_LEFT_SHOULDER)
	_ensure_pad("ui_cancel", JOY_BUTTON_B)
	_ensure_pad("jump", JOY_BUTTON_A)
	var holder := Node3D.new()
	root.add_child(holder)
	current_scene = holder
	var ground := StaticBody3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(20, 1, 20)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	ground.add_child(collider)
	holder.add_child(ground)
	ground.position = Vector3(0, -0.5, 0)
	player = (load("res://scenes/player.tscn") as PackedScene).instantiate() as CharacterBody3D
	holder.add_child(player)
	player.global_position = Vector3(0, 0.05, 0)
	pack = FakePack.new()
	pack.visible = false
	holder.add_child(pack)
	await frames(20)
	check(player.is_on_floor() and player.state == "idle", "Player settles on the test floor before the UI checks")

	# --- open a UI screen: every gameplay action is ignored
	pack.visible = true
	await frames(2)
	check(UiScreen.any_open(self), "Test UI screen is registered open")
	var robe_before: String = player.call("cycle_robe")
	var emote_id := str(player.call("emote_list")[0])
	check(player.call("play_attack", "light") == 0.0 and player.call("play_cast", "bolt") == 0.0, "Attack and cast are ignored while a UI screen is open")
	check(player.call("play_emote", emote_id) == 0.0 and player.state != "emote", "Emote is ignored while a UI screen is open")
	check(player.call("cycle_robe") == robe_before, "Robe dye is ignored while a UI screen is open")
	player.call("set_meditating", true)
	check(player.state != "meditate", "Meditate is ignored while a UI screen is open")
	player.call("dodge", Vector3.RIGHT)
	await frames(1)
	check(player.state != "dodge" and float(player.dodge_clock) < 0.0 and not bool(player.air_dashing), "Direct dodge is ignored while a UI screen is open")
	var flight: Variant = player.get("flight")
	if flight != null:
		flight.call("mount")
	check(flight == null or not bool(flight.get("active")), "Fly mount is ignored while a UI screen is open")

	# --- LB (ragdoll) while the screen is open does not ragdoll
	_joy(JOY_BUTTON_LEFT_SHOULDER, true)
	await frames(3)
	check(player.state != "ragdoll", "Pad LB does not ragdoll while a UI screen is open")
	_joy(JOY_BUTTON_LEFT_SHOULDER, false)
	await frames(2)

	# --- jump (A) while the screen is open does nothing
	_joy(JOY_BUTTON_A, true)
	await frames(2)
	check(player.state != "jump" and player.state != "fall" and not bool(player.jump_pending), "Pad A does not jump while a UI screen is open")
	_joy(JOY_BUTTON_A, false)
	await frames(2)

	# --- B closes the screen and must not dodge for as long as it stays held
	_joy(JOY_BUTTON_B, true)
	await frames(1)
	check(not pack.visible, "Pad B closes the open UI screen")
	check(player.state != "dodge" and float(player.dodge_clock) < 0.0 and not bool(player.air_dashing), "The B press that closed the screen does not dodge")
	check(bool(player.call("action_blocked", "dodge")), "The closing dodge press stays blocked while held")
	await frames(6)
	check(player.state != "dodge" and float(player.dodge_clock) < 0.0 and not bool(player.air_dashing), "Holding B after the screen closed still does not dodge")
	_joy(JOY_BUTTON_B, false)
	await frames(2)
	check(not bool(player.call("action_blocked", "dodge")), "Releasing B clears the blocked press")

	# --- the next B press, after release, dodges normally
	_joy(JOY_BUTTON_B, true)
	await frames(2)
	check(player.state == "dodge", "A fresh B press in gameplay dodges")
	_joy(JOY_BUTTON_B, false)
	await frames(2)
	holder.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
