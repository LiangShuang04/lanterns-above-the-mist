extends SceneTree
## Story 010: the player is in group "player".
## Run: godot --headless --path . --script res://tests/test_player_group.gd

var failures := 0
var main: Node3D

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Player group tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func _run() -> void:
	var st := Game.state()
	if st != null:
		st.autosave_enabled = false
		st.set_physics_process(false)
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(10)
	var group := get_nodes_in_group("player")
	check(group.size() == 1, "group \"player\" holds exactly one node (got %d)" % group.size())
	if group.size() == 1:
		var node := group[0] as Node
		check(node == main.get_node_or_null("Player"), "the node in group \"player\" is the Player")
		check(node.is_in_group("player"), "Player reports is_in_group(\"player\")")
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
