extends SceneTree
## Cinema guard tests: gameplay CanvasLayers stay hidden while a cinematic is active,
## including layers created during it, and layers created during it come back afterwards.
##   godot --headless --path . --script res://tests/test_gameplay_cinema.gd

class FakeCinematics:
	extends Node
	var active := false
	func is_active() -> bool:
		return active

var failures := 0

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await process_frame

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var world := Node3D.new()
	world.name = "GuardTestWorld"
	root.add_child(world)
	var cin := FakeCinematics.new()
	cin.name = "Cinematics"
	world.add_child(cin)
	var existing := CanvasLayer.new()
	existing.name = "ExistingHud"
	world.add_child(existing)
	var guard_script: Script = load("res://scripts/gameplay/cinema_guard.gd")
	check(guard_script != null, "cinema_guard.gd loads")
	if guard_script == null:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var guard: Node = guard_script.call("install", world)
	check(guard != null and guard.name == "CinemaGuard", "Gameplay installs a CinemaGuard")
	await frames(2)
	check(existing.visible, "gameplay layer stays visible while cinematics is idle")

	cin.active = true
	await frames(2)
	check(not existing.visible, "existing gameplay layer is hidden while cinematics is active")
	# Simulate gameplay UI re-showing itself (objective line poll, kiln prompt, ...).
	existing.visible = true
	await frames(2)
	check(not existing.visible, "gameplay layer that re-shows itself is hidden again")

	var created_during := CanvasLayer.new()
	created_during.name = "CreatedDuringCinema"
	world.add_child(created_during)
	await frames(2)
	check(not created_during.visible, "CanvasLayer created during the cinematic is hidden")

	cin.active = false
	existing.visible = true  # Cinematics._restore_other_layers restores pre-existing layers
	await frames(2)
	check(existing.visible, "pre-existing layer restored by Cinematics stays visible")
	check(created_during.visible, "layer created during the cinematic is visible again afterwards")

	world.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
