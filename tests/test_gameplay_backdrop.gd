extends SceneTree
## Screen backdrop tests (gp-backdrop): while the insights screen (TraceScreen) or the kiln
## (Alchemy) is open, the banner, controls hint, toasts, tracker, objective line (and the
## ProgressionHud block) are hidden and the backdrop is opaque enough to keep the world text
## from competing; everything is restored on close.
##   godot --headless --path . --script res://tests/test_gameplay_backdrop.gd

var failures := 0

const FAKE_HUD := """extends CanvasLayer
var banner: Control
var hint: Label
var toast_label: Label
var tracker: Control
var radio: Control
var save_note: Label
var _hint_t := 10.0
func _ready() -> void:
	layer = 5
	banner = ColorRect.new()
	banner.name = "Banner"
	add_child(banner)
	hint = Label.new()
	hint.name = "Hint"
	add_child(hint)
	toast_label = Label.new()
	toast_label.name = "ToastLabel"
	add_child(toast_label)
	tracker = ColorRect.new()
	tracker.name = "Tracker"
	add_child(tracker)
	radio = ColorRect.new()
	radio.name = "Radio"
	add_child(radio)
	save_note = Label.new()
	save_note.name = "SaveNote"
	add_child(save_note)
	banner.visible = true
	hint.visible = true
	hint.modulate.a = 1.0
	toast_label.visible = true
	toast_label.modulate.a = 1.0
	tracker.visible = true
	radio.visible = true
	save_note.visible = true
"""

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Screen backdrop tests timed out")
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

func _fake_hud() -> Node:
	var sc := GDScript.new()
	sc.source_code = FAKE_HUD
	sc.reload()
	var hud := CanvasLayer.new()
	hud.name = "FakeHud"
	hud.set_script(sc)
	hud.add_to_group("hud")
	root.add_child(hud)
	return hud

func _hud_text_hidden(hud: Node, label: String) -> bool:
	var ok := true
	for key in ["banner", "hint", "toast_label", "tracker", "radio", "save_note"]:
		var item := hud.get(key) as CanvasItem
		if item == null or item.visible:
			ok = false
			print("  still visible: %s" % key)
	if hud.hint.modulate.a > 0.001 or hud.toast_label.modulate.a > 0.001:
		ok = false
		print("  alpha still up: hint %.2f toast %.2f" % [hud.hint.modulate.a, hud.toast_label.modulate.a])
	if ok:
		print("  %s: all HUD text hidden" % label)
	return ok

func _hud_text_restored(hud: Node, label: String) -> bool:
	var ok: bool = hud.banner.visible and hud.hint.visible and hud.hint.modulate.a > 0.99 \
		and hud.toast_label.visible and hud.toast_label.modulate.a <= 0.001 \
		and hud.tracker.visible and hud.radio.visible and hud.save_note.visible
	if not ok:
		print("  not restored: banner=%s hint=%s(%.2f) toast=%s(%.2f) tracker=%s radio=%s save=%s" % [
			str(hud.banner.visible), str(hud.hint.visible), hud.hint.modulate.a,
			str(hud.toast_label.visible), hud.toast_label.modulate.a,
			str(hud.tracker.visible), str(hud.radio.visible), str(hud.save_note.visible)])
	else:
		print("  %s: HUD text restored" % label)
	return ok

func _run() -> void:
	# --- unit pass: both screens against a stand-in HUD ---------------------------------
	var host := Node3D.new()
	host.name = "BackdropHost"
	root.add_child(host)
	var fake := _fake_hud()
	await frames(2)

	var screen := load("res://scripts/gameplay/trace_screen.gd").new() as TraceScreen
	host.add_child(screen)
	await frames(2)
	check(screen.dim != null and screen.dim.color.a >= 0.8, "Insights backdrop is opaque (alpha %.2f)" % (screen.dim.color.a if screen.dim else 0.0))
	screen.toggle()
	await frames(2)
	check(screen.visible and _hud_text_hidden(fake, "Insights open"), "Open Insights hides banner, hint, toasts, tracker, radio, save note")
	# HUD things re-showing themselves while the screen is open are hidden again
	fake.banner.visible = true
	fake.hint.visible = true
	fake.hint.modulate.a = 1.0
	fake.toast_label.visible = true
	fake.toast_label.modulate.a = 1.0
	fake.tracker.visible = true
	await frames(2)
	check(_hud_text_hidden(fake, "Insights re-show"), "HUD text that re-shows itself behind Insights is hidden again")
	screen.toggle()
	await frames(2)
	check(not screen.visible and _hud_text_restored(fake, "Insights closed"), "Closing Insights restores the HUD text")

	var alchemy := load("res://scripts/gameplay/alchemy.gd").new() as Alchemy
	host.add_child(alchemy)
	await frames(2)
	check(alchemy.dim != null and alchemy.dim.color.a >= 0.8, "Kiln backdrop is opaque (alpha %.2f)" % (alchemy.dim.color.a if alchemy.dim else 0.0))
	alchemy.open()
	await frames(2)
	check(alchemy.visible and _hud_text_hidden(fake, "Kiln open"), "Open Kiln hides banner, hint, toasts, tracker, radio, save note")
	alchemy.close()
	await frames(2)
	check(not alchemy.visible and _hud_text_restored(fake, "Kiln closed"), "Closing the Kiln restores the HUD text")

	alchemy.queue_free()
	screen.queue_free()
	if fake.is_inside_tree():
		fake.get_parent().remove_child(fake)
	fake.queue_free()
	await frames(2)

	# --- world pass: the real HUD, ProgressionHud and the First Steps objective line ---
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(90)

	var hud := get_first_node_in_group("hud")
	check(hud != null and hud.get("banner") != null and hud.get("hint") != null and hud.get("toast_label") != null,
		"world HUD exposes banner, hint and toast_label")
	var line := main.get_node_or_null("ObjectiveLine")
	var line_label := line.get("label") as Label if line else null
	check(line != null and line_label != null, "world has the First Steps objective line")
	var real_screen: TraceScreen = null
	var phud: ProgressionHud = null
	for n in main.get_children():
		if n is TraceScreen:
			real_screen = n
		elif n is ProgressionHud:
			phud = n
	check(real_screen != null and phud != null, "world installs TraceScreen and ProgressionHud")
	if hud == null or real_screen == null or line == null or line_label == null:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return

	await frames(8)
	check(line_label.visible and bool(line.call("is_showing")), "objective line shows in the world before any screen opens")
	hud.show_banner("Ninefold Terrace")
	hud.hint.visible = true
	hud.hint.modulate.a = 1.0
	phud.points_tag.visible = true
	phud._update_block_visible()
	await frames(2)
	check(hud.banner.visible, "banner shows before the screen opens")
	real_screen.toggle()
	await frames(3)
	check(real_screen.visible, "real Insights screen opens")
	check(not hud.banner.visible, "the 'Insight point ready' banner is hidden behind the Insights screen")
	check(not hud.hint.visible and hud.hint.modulate.a <= 0.001, "the controls hint is hidden behind the Insights screen")
	check(not line_label.visible and not bool(line.call("is_showing")), "the objective line is hidden behind the Insights screen")
	check(not hud.toast_label.visible and hud.toast_label.modulate.a <= 0.001, "toasts are hidden behind the Insights screen")
	check(not phud.block.visible, "the ProgressionHud insight-point block is hidden behind the Insights screen")
	hud.banner_line("TEST", "Suppressed banner")
	hud.toast("Suppressed toast")
	await frames(2)
	check(not hud.banner.visible and not hud.toast_label.visible and hud.toast_label.modulate.a <= 0.001,
		"new banners and toasts raised while the screen is open stay hidden")
	real_screen.toggle()
	await frames(3)
	check(hud.banner.visible, "closing Insights restores the banner")
	check(hud.hint.visible and hud.hint.modulate.a > 0.99, "closing Insights restores the controls hint")
	check(line_label.visible and bool(line.call("is_showing")), "closing Insights restores the objective line")
	check(phud.block.visible, "closing Insights restores the ProgressionHud block")
	check(hud.toast_label.visible and hud.toast_label.modulate.a <= 0.001, "toast label is ready again (transparent) after closing")

	# the kiln screen gets the same treatment in the real world
	var herbs_root := main.get_node_or_null("Herbs")
	var kiln := herbs_root.get_node_or_null("Alchemy") if herbs_root else null
	check(kiln != null, "world installs the kiln screen")
	if kiln:
		kiln.call("open")
		await frames(3)
		check(bool(kiln.visible), "real kiln screen opens")
		hud.show_banner("Ninefold Terrace")
		await frames(2)
		check(not hud.banner.visible and not hud.hint.visible and not line_label.visible,
			"banner, controls hint and objective line are hidden behind the kiln screen")
		kiln.call("close")
		await frames(3)
		check(hud.banner.visible and hud.hint.visible and line_label.visible,
			"closing the kiln restores banner, controls hint and objective line")

	phud.points_tag.visible = false
	phud._update_block_visible()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
