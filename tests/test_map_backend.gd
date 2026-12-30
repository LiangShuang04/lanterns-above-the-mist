extends SceneTree
## Map tests for the backend's fog grid and markers: godot --headless --path . --script res://tests/test_map_backend.gd
## Swaps the real GameState autoload for a stand-in that has only the two duck-typed backend
## features — `explored` (64×64 fog grid) and `map_markers()` — so the map takes its backend
## paths (the real backend does not have them yet). Everything else runs as usual.

var failures := 0

## The stand-in: nothing beyond the two backend features, so the map takes the backend path
## only for those.
const FAKE_STATE := """
extends Node
var explored := PackedByteArray()
var markers: Array = []
func _init() -> void:
	explored.resize(4096)
	explored.fill(0)
func map_markers() -> Array:
	return markers
"""

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _node(src: String, node_name: String) -> Node:
	var sc := GDScript.new()
	sc.source_code = src
	sc.reload()
	var n := Node.new()
	n.set_script(sc)
	n.name = node_name
	# the real autoload (e.g. the backend's GameState) is swapped out so the stand-in gets its name
	var real := root.get_node_or_null(NodePath(node_name))
	if real:
		root.remove_child(real)
		real.queue_free()
	root.add_child(n)
	return n

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("map backend test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var fake := _node(FAKE_STATE, "GameState")
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(6)
	var data := main.get_node_or_null("MapData") as MapData
	var mini := main.get_node_or_null("Minimap") as Minimap
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var player := main.get_node_or_null("Player") as Node3D
	check(data != null and mini != null and full != null and player != null, "minimap, full map and map data are in the world with the backend stand-in")
	if data == null or full == null or player == null:
		quit(1)
		return

	# --- the map reads the backend's fog grid
	check(MapData.backend_fog() and data.fog().size() == 4096, "the backend fog grid is used (backend_fog(), %d cells)" % data.fog().size())

	# --- the map writes its reveals INTO the backend array: the cell of world (0,0) is open
	var c0: Vector2i = MapData.cell_of(Vector2.ZERO)
	check(fake.explored[c0.y * MapData.FOG_N + c0.x] == 1, "reveals go into the backend grid: the cell of world (0,0) is open (%d cells open)" % fake.explored.count(1))

	# --- teleport: the cell under (-40, -40) opens, and explored_count() counts the backend array
	var spot := Vector3(-40.0, player.global_position.y + 2.0, -40.0)
	player.global_position = spot
	await create_timer(0.6).timeout
	var c1: Vector2i = MapData.cell_of(Vector2(-40.0, -40.0))
	check(fake.explored[c1.y * MapData.FOG_N + c1.x] == 1, "moving to (-40,-40) reveals the backend grid there")
	check(data.explored_count() == fake.explored.count(1), "explored_count() reads the backend grid (%d cells)" % data.explored_count())

	# --- a cell opened straight in the backend reads as explored
	var c2: Vector2i = MapData.cell_of(Vector2(50.0, 50.0))
	fake.explored[c2.y * MapData.FOG_N + c2.x] = 1
	check(data.is_explored(Vector3(50, 0, 50)), "a cell set straight in the backend grid reads as explored at (50, 50)")

	# --- backend markers land on the map
	fake.markers.append({"type": "workbench", "position": Vector3(10, 0, -10), "label": "Bench", "id": "wb1"})
	data.refresh()
	var benches: Array = data.dynamic.filter(func(m): return m.type == "workbench")
	check(benches.size() == 1 and benches[0].pos == Vector2(10, -10), "a backend workbench marker is drawn at (10, -10)")

	# --- an unknown marker type is ignored
	fake.markers.append({"type": "banana", "position": Vector3(3, 0, 3), "label": "Banana", "id": "b1"})
	data.refresh()
	check(data.dynamic.filter(func(m): return m.type == "banana").is_empty(), "a marker with an unknown type ('banana') is ignored")

	# --- a death marker is the grave
	fake.markers.append({"type": "death", "position": Vector3(-5, 0, 5)})
	data.refresh()
	check(data.grave() == Vector2(-5, 5), "a backend death marker is the grave (%s)" % str(data.grave()))

	# --- the full map opens and closes over the backend state: no error (a runtime error would
	# abort this function and trip the timeout) and no leftover pause
	fake.markers.clear()
	full.open()
	await _frames(3)
	full.close()
	await create_timer(0.4).timeout
	check(not full.is_open and not paused and not full.visible, "the full map opens and closes over the backend state; the game is not left paused")

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)