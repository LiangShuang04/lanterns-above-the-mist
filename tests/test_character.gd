extends "res://tests/run_tests.gd"
## Standalone entry point for the lead's team test runner.
func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	var platform := StaticBody3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(40, 1, 40)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	platform.add_child(collision)
	main.add_child(platform)
	platform.position = Vector3(100, 29.5, 100)
	await combat_checks(main.get_node("Player"))
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
