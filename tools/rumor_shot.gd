extends SceneTree
## Rumour polish screenshots (needs a window, not --headless):
##   godot --path . --script res://tools/rumor_shot.gd -- <out_dir>
## Loads main.tscn, hears the mistsea_ray rumour, reveals the fog around its mark and saves
## three PNGs into <out_dir>: worldmap.png (map open on the mark), minimap.png (player near
## the mark, minimap crop) and journal.png (bestiary entry with its rumour line).

const KING_ID := "mistsea_ray"

class KingStub extends Node3D:
	var enemy_id := KING_ID
	var state := "idle"
	var health := 10.0

var out_dir := "user://rumor_shot"
var main: Node3D
var player: CharacterBody3D
var terrain: Terrain3D
var data: MapData

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	call_deferred("_run")

func _wait(s: float) -> void:
	await create_timer(s, true).timeout

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _shot(name: String, crop := Rect2i()) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	if crop.size.x > 0:
		img = img.get_region(crop)
	var path := "%s/%s.png" % [out_dir, name]
	var err := img.save_png(path)
	print("saved %s (err %d)" % [path, err])

func _ground(x: float, z: float) -> float:
	if terrain != null and terrain.data != null:
		return terrain.data.get_height(Vector3(x, 0.0, z))
	return 0.0

func _find_king() -> Node3D:
	for e in get_nodes_in_group("enemy"):
		if not is_instance_valid(e) or not (e is Node3D):
			continue
		if str(e.get("enemy_id")) == KING_ID:
			return e as Node3D
	return null

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var gs := root.get_node_or_null("GameState")
	if gs != null:
		if "continue_on_start" in gs:
			gs.set("continue_on_start", false)
		if "autosave_enabled" in gs:
			gs.set("autosave_enabled", false)
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	await _wait(1.5)
	player = main.get_node("Player") as CharacterBody3D
	terrain = main.get_node_or_null("Terrain") as Terrain3D
	data = main.get_node_or_null("MapData") as MapData
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var journal := main.get_node_or_null("Journal") as Journal
	if data == null or full == null or journal == null or player == null:
		push_error("rumor_shot: world is missing Player, MapData, WorldMap or Journal")
		quit(1)
		return
	if "invulnerable" in player:
		player.set("invulnerable", true)
	Game.vitals().reset()
	var king := _find_king()
	if king == null:
		var stub := KingStub.new()
		stub.name = "mistsea_ray_stub"
		root.add_child(stub)
		stub.global_position = Vector3(24.0, 0.0, -28.0)
		stub.add_to_group("enemy")
		stub.set_physics_process(false)
		king = stub
	var mark := MapData._round_rumor(Vector2(king.global_position.x, king.global_position.z))
	# stand at the mark so the fog opens around it, then hear the rumour
	player.global_position = Vector3(mark.x, _ground(mark.x, mark.y) + 1.0, mark.y)
	await _wait(0.4)
	data.reveal_around(player.global_position, true)
	var heard: bool = data.hear_rumor(KING_ID)
	print("hear_rumor('%s') -> %s at %s" % [KING_ID, str(heard), str(mark)])
	await _wait(0.5)

	# world map open, centred on the mark with the fog cleared around it
	full.open()
	await _wait(0.9)
	await _shot("worldmap")
	full.close()
	await _wait(0.5)

	# minimap: the player stands a little short of the mark, so the mark shows inside the rim
	var near := mark + Vector2(10.0, -8.0)
	player.global_position = Vector3(near.x, _ground(near.x, near.y) + 1.0, near.y)
	await _wait(1.0)
	var s := float(root.size.x) / 1280.0
	var mini_crop := Rect2i(Vector2i(int((1280 - 22 - 180 - 30) * s), 0), Vector2i(int(240 * s), int(240 * s)))
	await _shot("minimap", mini_crop)

	# journal: the bestiary entry for the rumoured king shows its rumour line
	if not journal.visible:
		journal.toggle()
	journal.tabs.current_tab = 1
	if journal.bestiary != null:
		journal.bestiary.selected = KING_ID
		journal.bestiary.refresh()
	await _wait(0.5)
	await _shot("journal")
	if journal.visible:
		journal.toggle()
	await _wait(0.2)
	quit(0)
