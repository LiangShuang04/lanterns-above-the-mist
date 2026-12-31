extends SceneTree
## Gamepad support for the gameplay screens (gp-pad): insights (TraceScreen) and the kiln
## (Alchemy). Focus, pad navigation, A activates, B / ui_cancel closes, the heat minigame
## stoked with the right trigger, and the insights open binding on the pad.
##   godot --headless --path . --script res://tests/test_gameplay_pad.gd

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Gameplay pad tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _joy_button(button: JoyButton) -> void:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await frames(1)
	var up := InputEventJoypadButton.new()
	up.button_index = button
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await frames(1)

func _joy_axis(axis: JoyAxis, value: float) -> void:
	var e := InputEventJoypadMotion.new()
	e.axis = axis
	e.axis_value = value
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await frames(1)

func _has_pad_event(action: String, want_axis: int = -1, want_button: int = -1) -> bool:
	if not InputMap.has_action(action):
		return false
	for e in InputMap.action_get_events(action):
		if want_axis >= 0 and e is InputEventJoypadMotion and (e as InputEventJoypadMotion).axis == want_axis and (e as InputEventJoypadMotion).axis_value > 0.0:
			return true
		if want_button >= 0 and e is InputEventJoypadButton and (e as InputEventJoypadButton).button_index == want_button:
			return true
	return false

func _has_any_pad_event(action: String) -> bool:
	if not InputMap.has_action(action):
		return false
	for e in InputMap.action_get_events(action):
		if e is InputEventJoypadButton or e is InputEventJoypadMotion:
			return true
	return false

func _focus_visible(b: BaseButton) -> bool:
	if b == null:
		return false
	var s := b.get_theme_stylebox("focus")
	if not (s is StyleBoxFlat):
		return false
	var sb := s as StyleBoxFlat
	return sb.border_width_left >= 2 and not sb.draw_center and sb.border_color.is_equal_approx(UiTheme.WARM)

func _run() -> void:
	var inv := Game.inventory()
	var gs := Game.state()
	# keep the player's real saves out of this test
	var real_dir: String = gs.save_dir
	gs.save_dir = "user://test_gameplay_pad_saves"
	inv.clear()
	Game.vitals().reset()
	await frames(2)

	# --- input bindings: insights has an open pad binding, the kiln bellows is context-only ---
	check(_has_any_pad_event("perks") and _has_pad_event("perks", -1, JOY_BUTTON_DPAD_DOWN),
		"Insights (perks) has an open pad binding (D-pad Down)")
	var lt_clash: Array = []
	for a in InputMap.get_actions():
		var an := str(a)
		if an.begins_with("spell_"):
			continue
		for ev in InputMap.action_get_events(a):
			if ev is InputEventJoypadMotion and (ev as InputEventJoypadMotion).axis == JOY_AXIS_TRIGGER_LEFT:
				lt_clash.append(an)
	check(lt_clash.is_empty(), "LT is the spell modifier only (not on perks or other actions: %s)" % str(lt_clash))
	check(not InputMap.has_action("kiln_stoke"),
		"The kiln bellows has no global action (stoking is handled only inside the kiln screen)")
	var rt_clash := false
	for a in InputMap.get_actions():
		if str(a) == "spirit_sense":
			continue
		for ev in InputMap.action_get_events(a):
			if ev is InputEventJoypadMotion and (ev as InputEventJoypadMotion).axis == JOY_AXIS_TRIGGER_RIGHT:
				rt_clash = true
	check(not rt_clash, "The right trigger is bound to spirit_sense only (no gameplay action)")
	check(_has_any_pad_event("interact"), "Interact has its pad binding (X) for the kiln prompt")

	# --- insights screen --------------------------------------------------------------
	var prog := root.get_node_or_null("Progression")
	check(prog != null, "Progression autoload exists")
	if prog != null:
		prog.reset()
		prog.points = 3
		prog.ranks = {}
		prog.traces_changed.emit()
	var host := Node3D.new()
	root.add_child(host)
	var screen := load("res://scripts/gameplay/trace_screen.gd").new() as TraceScreen
	host.add_child(screen)
	await frames(2)
	check(not screen.visible, "Insights builds closed")

	if prog != null:
		await _joy_button(JOY_BUTTON_DPAD_DOWN)
		await frames(2)
		check(screen.visible, "Pad D-pad Down opens the Insights screen")
		var fo := root.get_viewport().gui_get_focus_owner()
		check(fo is Button and screen.is_ancestor_of(fo), "Insights opens with focus on a button inside it (%s)" % (str(fo.name) if fo else "none"))
		check(fo != null and str(fo.name) == "Trace_live_wire", "Initial focus is on the first buyable insight (%s)" % (str(fo.name) if fo else "none"))
		check(fo is BaseButton and _focus_visible(fo as BaseButton), "Focused insight card shows a visible warm focus ring")
		var card_styles_ok := true
		for c in screen.cards:
			if c.focus_mode != Control.FOCUS_ALL or not _focus_visible(c):
				card_styles_ok = false
		check(card_styles_ok, "Every insight card is focusable with a focus ring")

		# d-pad moves focus
		var moved := fo
		for btn in [JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_LEFT]:
			await _joy_button(btn)
			var cur := root.get_viewport().gui_get_focus_owner()
			if cur != fo and cur is Button and screen.is_ancestor_of(cur):
				moved = cur
				break
		check(moved != fo and moved is Button and screen.is_ancestor_of(moved), "D-pad moves focus between insight cards (%s -> %s)" % [str(fo.name), str(moved.name)])
		# left stick moves focus too
		screen.focus_card("live_wire")
		await frames(1)
		var before_stick := root.get_viewport().gui_get_focus_owner()
		await _joy_axis(JOY_AXIS_LEFT_X, 1.0)
		await _joy_axis(JOY_AXIS_LEFT_X, 0.0)
		var after_stick := root.get_viewport().gui_get_focus_owner()
		check(before_stick != null and after_stick != null and after_stick != before_stick and after_stick is Button and screen.is_ancestor_of(after_stick),
			"Left stick moves focus between insight cards (%s -> %s)" % [str(before_stick.name) if before_stick else "none", str(after_stick.name) if after_stick else "none"])

		# A activates the focused card
		screen.focus_card("live_wire")
		await frames(1)
		await _joy_button(JOY_BUTTON_A)
		await frames(2)
		check(prog.rank("live_wire") == 1 and prog.points == 2, "Pad A buys the focused insight (%d rank, %d points)" % [int(prog.rank("live_wire")), int(prog.points)])
		check(screen.visible and root.get_viewport().gui_get_focus_owner() is Button and screen.is_ancestor_of(root.get_viewport().gui_get_focus_owner()),
			"Focus stays inside Insights after buying")

		# B closes the screen
		await _joy_button(JOY_BUTTON_B)
		await frames(2)
		check(not screen.visible, "Pad B closes the Insights screen")
		await _joy_button(JOY_BUTTON_DPAD_DOWN)
		await frames(2)
		check(screen.visible, "Pad D-pad Down opens Insights again after closing")
		await _joy_button(JOY_BUTTON_B)
		await frames(2)
	screen.queue_free()
	await frames(2)

	# --- kiln / alchemy screen --------------------------------------------------------
	var alchemy := load("res://scripts/gameplay/alchemy.gd").new() as Alchemy
	host.add_child(alchemy)
	await frames(2)
	check(not alchemy.visible, "Kiln screen builds closed")
	inv.clear()
	inv.add("mistvein_grass", 3)
	inv.add("dewspring_root", 1)
	alchemy.call("open")
	await frames(2)
	check(alchemy.visible, "Kiln screen opens")
	var afo := root.get_viewport().gui_get_focus_owner()
	check(afo is Button and alchemy.is_ancestor_of(afo), "Kiln opens with focus on a button inside it (%s)" % (str(afo.name) if afo else "none"))
	check(afo is BaseButton and _focus_visible(afo as BaseButton), "Focused kiln button shows a visible warm focus ring")
	check(afo != null and not (afo as Button).disabled, "Initial focus is on an enabled Refine button (%s)" % (str(afo.name) if afo else "none"))
	var ref_styles_ok := true
	for id in alchemy._recipe_buttons:
		var b: Button = alchemy._recipe_buttons[id]
		if b.focus_mode != Control.FOCUS_ALL or not _focus_visible(b):
			ref_styles_ok = false
	check(ref_styles_ok, "Every Refine button is focusable with a focus ring")

	# A starts the focused recipe
	await _joy_button(JOY_BUTTON_A)
	await frames(2)
	check(alchemy.get("running") == true, "Pad A activates Refine and starts the heat minigame")
	check(inv.count_of("mistvein_grass") == 0 and inv.count_of("dewspring_root") == 0, "Starting with A consumes the herbs")

	# the right trigger stokes the bellows: heat rises while held
	Input.action_release("attack")
	var heat0: float = alchemy.get("heat")
	await _joy_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
	await frames(20)
	var heat1: float = alchemy.get("heat")
	await _joy_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
	await frames(20)
	var heat2: float = alchemy.get("heat")
	check(heat1 > heat0 + 0.5, "Holding the pad trigger stokes the heat (%.1f -> %.1f)" % [heat0, heat1])
	check(heat2 < heat1, "Releasing the trigger lets the heat cool (%.1f -> %.1f)" % [heat1, heat2])

	# B aborts the run and puts the herbs back
	await _joy_button(JOY_BUTTON_B)
	await frames(2)
	check(not alchemy.visible, "Pad B closes the kiln screen")
	check(alchemy.get("running") == false, "Pad B aborts a running refinement")
	check(inv.count_of("mistvein_grass") == 3 and inv.count_of("dewspring_root") == 1, "Aborting with B refunds the herbs")
	await _joy_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
	await frames(2)
	check(alchemy.get("_pad_stoke") == false, "The right trigger does nothing while the kiln screen is closed")
	await _joy_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
	await frames(1)

	# reopen with A and finish a whole run using only the pad trigger
	alchemy.call("open")
	await frames(2)
	check(alchemy.visible, "Kiln reopens")
	await _joy_button(JOY_BUTTON_A)
	await frames(2)
	check(alchemy.get("running") == true, "Pad A starts a second refinement")
	var rt_down := false
	var finished := false
	for i in range(1800):
		await physics_frame
		if alchemy.get("running") != true:
			finished = true
			break
		var heat: float = alchemy.get("heat")
		var phase: int = alchemy.get("phase")
		var phases: Array = Alchemy.PHASES
		var band: Array = phases[mini(phase, phases.size() - 1)]
		var want_down := heat < float(band[0]) + 5.0
		if not want_down and heat > float(band[1]) - 5.0:
			want_down = false
		if want_down != rt_down:
			rt_down = want_down
			var e := InputEventJoypadMotion.new()
			e.axis = JOY_AXIS_TRIGGER_RIGHT
			e.axis_value = 1.0 if rt_down else 0.0
			Input.parse_input_event(e)
			Input.flush_buffered_events()
	Input.action_release("attack")
	await _joy_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
	await frames(2)
	check(finished and alchemy.get("running") == false, "A full refinement run finishes while stoked only with the pad trigger")
	var got := inv.count_of("ninefold_dew_pill_crude") + inv.count_of("ninefold_dew_pill_sound") + inv.count_of("ninefold_dew_pill_sublime")
	check(got == 1, "The pad-played run produced one graded pellet (%d)" % got)
	check(alchemy.visible and root.get_viewport().gui_get_focus_owner() is Button and alchemy.is_ancestor_of(root.get_viewport().gui_get_focus_owner()),
		"After refining, focus returns inside the kiln screen")
	await _joy_button(JOY_BUTTON_B)
	await frames(2)
	check(not alchemy.visible, "Pad B closes the kiln screen after refining")

	# cleanup
	alchemy.queue_free()
	host.queue_free()
	await frames(2)
	inv.clear()
	Game.vitals().reset()
	if prog != null:
		prog.reset()
	gs.save_dir = real_dir
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
