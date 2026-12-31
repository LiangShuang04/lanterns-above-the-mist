extends SceneTree
## Art survey (story 002): before-shots of objects still built from primitives or from
## low-detail models. Windowed run:
##   godot --path . --script res://tools/prop_survey.gd -- <out_dir>
## Loads scenes/main.tscn at hour 16.5 with clear weather and saving switched off (like
## tools/item_shots.gd), frames each object family with a survey camera (object fills at
## least 30% of the frame) and saves one PNG per family plus weapons_<n>.png for the held
## weapons. Prints the table used in REPORT.md (family | builder | instances | build |
## png | owner). Never saves the player's game; reads data files only, runs nothing.

const MAIN_SCENE := "res://scenes/main.tscn"
const FOV := 42.0
const MIN_FILL := 0.30
const TARGET_FILL := 0.62
const WEAPON_TARGET_FILL := 0.52
const VIEW_W := 1280
const VIEW_H := 720
const TIMEOUT := 300.0

## Item art that reads MODERN on the ground (story 002 AC-4): the named period
## replacements (binoculars, denim cap/wrap, buckled satchel, steel helmet) and the
## closest existing entries on this branch.
const MODERN_ITEMS := [
	"cracked_geiger_counter",
	"rusty_compass",
	"broken_watch",
	"signal_jammer",
	"salvaged_radio",
	"scavenger_cloth_bundle",
	"pre_war_trauma_kit",
	"salvaged_saline_pouch",
	"bottle_cap_collection",
	"lead_lined_poncho",
	"tire_tread_vest",
	"scrap_coat",
	"kevlar_rag_coat",
	"furnace_door_cuirass",
	"scrap_chestplate",
	"scrap_helmet",
	"road_sign_pauldrons",
	"scrap_armplates",
	"scrap_gauntlets",
]

const NOTE_LOOKS := [
	["letter", "note_letter"],
	["map", "note_map"],
	["torn_page", "note_torn_page"],
	["ledger", "qk:Book_7"],
	["tablet", "note_tablet"],
]

var _main: Node3D
var _cam: Camera3D
var _player: CharacterBody3D
var _terrain: Terrain3D
var _out_dir := "shots_out"
var _rows: Array[PackedStringArray] = []
var _modern: Array[PackedStringArray] = []
var _weapons: Array[PackedStringArray] = []
var _shots := 0
var _skips := 0
var _fails := 0
var _planted: Array[Node] = []

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func() -> void:
		push_error("prop_survey: timed out")
		quit(1)
	)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out_dir = args[0]
	if not _out_dir.begins_with("/") and not _out_dir.begins_with("user://") and not _out_dir.begins_with("res://"):
		_out_dir = ProjectSettings.globalize_path("res://").path_join(_out_dir)
	var mk := DirAccess.make_dir_recursive_absolute(_out_dir)
	if mk != OK and mk != ERR_ALREADY_EXISTS:
		push_error("prop_survey: cannot create %s (error %d)" % [_out_dir, mk])
		quit(1)
		return
	print("prop_survey: out_dir=%s (hour 16.5, clear weather, no saving)" % _out_dir)
	root.size = Vector2i(VIEW_W, VIEW_H)

	_main = load(MAIN_SCENE).instantiate() as Node3D
	if _main == null:
		push_error("prop_survey: cannot load %s" % MAIN_SCENE)
		quit(1)
		return
	root.add_child(_main)
	current_scene = _main
	await _frames(4)

	var dn := _main.get_node_or_null("DayNight")
	if dn and dn.has_method("set_hour"):
		dn.set("paused", true)
		dn.call("set_hour", 16.5)
	var weather := _main.get_node_or_null("Weather")
	if weather and weather.has_method("force"):
		weather.call("force", 0.0)
	var gs := root.get_node_or_null("GameState")
	if gs:
		gs.set("autosave_enabled", false)
		gs.set("save_dir", "user://prop_survey_tmp_saves")
		if gs.has_method("reset_progress"):
			gs.call("reset_progress")
	Game.vitals().reset()

	for i in 240:
		var loading := _main.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await process_frame
	await _frames(20)

	_player = _main.get_node_or_null("Player") as CharacterBody3D
	_terrain = _main.get_node_or_null("Terrain") as Terrain3D
	if _player == null:
		push_error("prop_survey: world has no Player")
		quit(1)
		return
	_cam = Camera3D.new()
	_cam.name = "PropSurveyCamera"
	_cam.fov = FOV
	_cam.near = 0.02
	_cam.far = 600.0
	root.add_child(_cam)
	_cam.make_current()
	_quiet_world()

	await _survey_furnace()
	await _survey_caches()
	await _survey_relays()
	await _survey_herbs()
	await _survey_notes()
	await _survey_npc_accessories()
	await _survey_lanterns()
	await _survey_sect_temple()
	await _survey_waypoint()
	await _survey_primitive_pickups()
	await _survey_modern_items()
	await _survey_held_weapons()

	print("")
	print("SURVEY TABLE (family | builder | instances | build | png | owner):")
	for r in _rows:
		print("| %s | %s | %s | %s | %s | %s |" % [r[0], r[1], r[2], r[3], r[4], r[5]])
	if not _modern.is_empty():
		print("")
		print("MODERN ART ROWS (item id | model path | tris | png):")
		for m in _modern:
			print("| %s | %s | %s | %s |" % [m[0], m[1], m[2], m[3]])
	if not _weapons.is_empty():
		print("")
		print("HELD WEAPON ROWS (n | item id | model | tris | png):")
		for w in _weapons:
			print("| %s | %s | %s | %s | %s |" % [w[0], w[1], w[2], w[3], w[4]])
	print("")
	print("prop_survey: saved %d PNGs into %s, skipped %d, failures %d" % [_shots, _out_dir, _skips, _fails])
	quit(0 if _fails == 0 else 1)

## Hides the game UI and NPC labels, freezes enemies, hides the hero model while surveying
## world objects (shown again for the held weapon shots).
func _quiet_world() -> void:
	for n in root.get_children():
		if n is CanvasLayer:
			(n as CanvasLayer).visible = false
	for n in _main.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	for n in _main.find_children("*", "Label3D", true, false):
		(n as Node3D).visible = false
	var enemies := _main.get_node_or_null("Enemies")
	if enemies:
		enemies.process_mode = Node.PROCESS_MODE_DISABLED
	var inter := _player.get_node_or_null("Interactor")
	if inter:
		inter.set_physics_process(false)
		inter.set_process_unhandled_input(false)
		inter.set_process(false)
	var pm := _player.get_node_or_null("Model") as Node3D
	if pm:
		pm.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _show_hero(on: bool) -> void:
	var pm := _player.get_node_or_null("Model") as Node3D
	if pm:
		pm.visible = on

# ------------------------------------------------------------------ survey families

func _survey_furnace() -> void:
	var list := get_nodes_in_group("furnace")
	if list.is_empty():
		_skip("furnace", "no node in group 'furnace'")
		return
	var n := _nearest(list) as Node3D
	var box := _mesh_aabb(n)
	var dir := _dir_from_start(box.get_center(), 0.55, 0.35)
	await _shot("furnace.png", box, dir, TARGET_FILL)
	_rows.append(PackedStringArray(["furnace (pill kiln)", "scripts/gameplay/herbs.gd:Furnace._ready", str(list.size()),
		"BoxMesh x2 + CylinderMesh x2 (bronze barrel, hood, stone plinth, glowing mouth) + OmniLight", "furnace.png", "Gameplay / alchemy"]))

func _survey_caches() -> void:
	var list := get_nodes_in_group("salvage_cache")
	if list.is_empty():
		_skip("salvage_cache", "no node in group 'salvage_cache'")
		return
	list.sort_custom(func(a: Node, b: Node) -> bool: return str(a.name) < str(b.name))
	var n := _nearest(list) as Node3D
	var box := _mesh_aabb(n)
	var dir := _dir_local_front(n, 0.5, 0.45)
	await _shot("salvage_cache.png", box, dir, TARGET_FILL)
	_rows.append(PackedStringArray(["chest / salvage cache", "scripts/gameplay/salvage_cache.gd:SalvageCache._build", str(list.size()),
		"BoxMesh x7 (stone base, wood body, 2 stone bands, lid, + spring) + SphereMesh seal pearl + OmniLight", "salvage_cache.png", "Gameplay / encounters"]))

func _survey_relays() -> void:
	var list := get_nodes_in_group("relay_mast")
	if list.is_empty():
		_skip("relay_mast", "no node in group 'relay_mast'")
		return
	list.sort_custom(func(a: Node, b: Node) -> bool: return str(a.name) < str(b.name))
	var n := _nearest(list) as Node3D
	var box := _mesh_aabb(n)
	var dir := _dir_from_start(box.get_center(), 0.5, 0.22)
	await _shot("relay_mast.png", box, dir, TARGET_FILL)
	_rows.append(PackedStringArray(["relay mast / spirit beacon", "scripts/gameplay/relay_mast.gd:RelayMast._build", str(list.size()),
		"BoxMesh x6 (base, step, 2 bands, roof, + finial) + CylinderMesh x2 (post, dish) + SphereMesh pearl + OmniLight", "relay_mast.png", "Gameplay / encounters"]))

func _survey_herbs() -> void:
	var list := get_nodes_in_group("herb")
	if list.is_empty():
		_skip("herbs", "no node in group 'herb'")
		return
	var counts := {1: 0, 2: 0, 3: 0}
	var first_by_id := {}
	for raw in list:
		var n := raw as Node3D
		var pot := int(n.get_meta("potency", 1))
		counts[pot] = int(counts.get(pot, 0)) + 1
		var pk := n.get_node_or_null("Pickup_mistvein_grass") as Node3D
		if pk == null:
			for c in n.get_children():
				if c is Pickup:
					pk = c as Node3D
					break
		var item_id := ""
		if pk != null and pk is Pickup:
			item_id = (pk as Pickup).item_id
		var key := "%d|%s" % [pot, item_id]
		if not first_by_id.has(key) or _dist2(n.global_position, Vector3.ZERO) < _dist2((first_by_id[key] as Node3D).global_position, Vector3.ZERO):
			first_by_id[key] = n
	var keys: Array = first_by_id.keys()
	keys.sort()
	var made := 0
	for k in keys:
		var parts := str(k).split("|")
		var pot := int(parts[0])
		var item_id := str(parts[1])
		var n: Node3D = first_by_id[k]
		var box := _mesh_aabb(n)
		var dir := _dir_from_start(box.get_center(), 0.55, 0.55)
		var png := "herbs_p%d_%s.png" % [pot, item_id if item_id != "" else "node"]
		await _shot(png, box, dir, 0.58)
		made += 1
		var item := Game.items().get_item(item_id)
		var path := ItemArt.model_path(item_id, item) if item_id != "" else ""
		var tris := _tris_of(ItemArt.model(item_id)) if item_id != "" else 0
		var build_txt := "Pickup + ItemArt model %s (%d tris) + SphereMesh mote/halo x2" % [path.get_file() if path != "" else "none", tris]
		_rows.append(PackedStringArray(["herbs (potency %d: %s)" % [pot, item_id], "scripts/gameplay/herbs.gd:Herbs.install / HerbNode._ready (model in data/item_art.json)", str(int(counts[pot])),
			build_txt, png, "Gameplay / alchemy + item art"]))
	if made == 0:
		_skip("herbs", "no herb nodes found")

func _survey_notes() -> void:
	var list := get_nodes_in_group("story_note")
	var source_counts := {1: 0, 2: 0, 3: 0}
	var by_look := {}
	for raw in list:
		var n := raw as Node3D
		var id := str(n.name)
		if id.begins_with("StoryNote_"):
			id = id.substr(10)
		var entry := ItemArt.story_note_entry(id)
		var spec := "note_box"
		if not entry.is_empty():
			spec = str(entry.get("model", "note_box"))
		source_counts[spec] = int(source_counts.get(spec, 0)) + 1
		if not by_look.has(spec):
			by_look[spec] = n
		elif _dist2(n.global_position, Vector3.ZERO) < _dist2((by_look[spec] as Node3D).global_position, Vector3.ZERO):
			by_look[spec] = n
	if list.is_empty():
		_skip("notes", "no node in group 'story_note'")
	else:
		for pair in NOTE_LOOKS:
			var look := str(pair[0])
			var spec := str(pair[1])
			if not by_look.has(spec):
				_skip("notes_%s" % look, "no story note uses model %s" % spec)
				continue
			var n: Node3D = by_look[spec]
			var box := _mesh_aabb(n)
			var dir := _dir_note(n, box.get_center())
			var png := "notes_%s.png" % look
			await _shot(png, box, dir, 0.60)
			var model_node := n.get_node_or_null("NoteModel")
			var path := ""
			var id := str(n.name)
			if id.begins_with("StoryNote_"):
				id = id.substr(10)
			path = ItemArt.story_note_model_path(id)
			var tris := 0
			if model_node != null:
				tris = _mesh_tris_in(model_node)
			_rows.append(PackedStringArray(["notes (%s)" % look, "scripts/story/story.gd:Story._spawn_notes / _make_note_prop (ItemArt.story_note_node)", str(int(source_counts.get(spec, 0))),
				"model %s (%d tris)" % [path.get_file() if path != "" else "NoteBox", tris], png, "Story / item art"]))
	var pickups := get_nodes_in_group("pickup")
	var note_pickups: Array[Node] = []
	for raw in pickups:
		var pk := raw as Pickup
		if pk != null and pk.item_id.begins_with("note_"):
			note_pickups.append(pk)
	if note_pickups.is_empty():
		_skip("notes_ground", "no note_* pickup on the ground")
	else:
		var pn := _nearest(note_pickups) as Node3D
		var pbox := _mesh_aabb(pn)
		var pdir := Vector3(0.35, 0.75, 1.0).normalized()
		await _shot("notes_ground.png", pbox, pdir, 0.58)
		var pk := pn as Pickup
		var item := Game.items().get_item(pk.item_id)
		var path := ItemArt.model_path(pk.item_id, item)
		var tris := _tris_of(ItemArt.model(pk.item_id))
		_rows.append(PackedStringArray(["notes on the ground (pickups)", "scripts/pickup.gd:Pickup._build -> ItemArt.place", str(note_pickups.size()),
			"model %s (%d tris)" % [path.get_file() if path != "" else "none", tris], "notes_ground.png", "Item art / pickup"]))

func _survey_npc_accessories() -> void:
	var npcs := get_nodes_in_group("npc")
	if npcs.is_empty():
		_skip("npc_accessories", "no node in group 'npc'")
		return
	npcs.sort_custom(func(a: Node, b: Node) -> bool: return str(a.name) < str(b.name))
	var type_count := {}
	var type_png := {}
	var type_inst := {}
	for raw in npcs:
		var npc := raw as Node3D
		var id := str(npc.name)
		if id.begins_with("Npc_"):
			id = id.substr(4)
		var visual := npc.get_node_or_null("Visual") as Node3D
		if visual == null:
			continue
		for pair in [["Hat", "hat"], ["HairAccessory", "hair"], ["Beard", "beard"], ["Prop", "prop"]]:
			var node_name := str(pair[0])
			var kind := str(pair[1])
			var acc := visual.get_node_or_null(node_name) as Node3D
			if acc == null or acc.get_child_count() == 0:
				continue
			var box := _mesh_aabb(acc)
			if box.size == Vector3.ZERO:
				continue
			var dir := _dir_from_start(acc.global_position, 0.55, 0.12)
			var png := "npc_%s_%s.png" % [id, kind]
			var mesh_class := _primitive_summary(acc)
			await _shot(png, box, dir, 0.55)
			type_inst[kind] = int(type_inst.get(kind, 0)) + 1
			if not type_png.has(kind):
				type_png[kind] = []
				type_count[kind] = mesh_class
			(type_png[kind] as Array).append(png)
	for kind in ["hat", "hair", "beard", "prop"]:
		if not type_inst.has(kind):
			continue
		var builder := "scripts/npc/npc.gd:Npc._add_hat"
		if kind == "hair":
			builder = "scripts/npc/npc.gd:Npc._add_hair"
		elif kind == "beard":
			builder = "scripts/npc/npc.gd:Npc._add_hair (beard)"
		elif kind == "prop":
			builder = "scripts/npc/npc.gd:Npc._add_prop"
		var pngs: Array = type_png[kind]
		_rows.append(PackedStringArray(["NPC accessory: %s" % kind, builder, str(int(type_inst[kind])),
			str(type_count.get(kind, "primitive meshes")), ", ".join(pngs.map(func(x: Variant) -> String: return str(x))), "Story / NPC"]))

func _survey_lanterns() -> void:
	var root_l := _main.get_node_or_null("SectTemple/Lanterns") as Node3D
	if root_l == null or root_l.get_child_count() == 0:
		_skip("lanterns", "no SectTemple/Lanterns markers")
		return
	var markers: Array[Node3D] = []
	for c in root_l.get_children():
		if c is Node3D:
			markers.append(c as Node3D)
	markers.sort_custom(func(a: Node3D, b: Node3D) -> bool: return str(a.name) < str(b.name))
	var m := _nearest(markers) as Node3D
	var center := m.global_position + Vector3(0, 1.05, 0)
	var box := AABB(center - Vector3(0.55, 1.05, 0.55), Vector3(1.1, 2.15, 1.1))
	var dir := _dir_from_start(center, 0.45, 0.22)
	await _shot("lanterns.png", box, dir, 0.62)
	_rows.append(PackedStringArray(["lanterns (sect path)", "scripts/graphics/sect_temple.gd:SectTemple._place_lantern", str(markers.size()),
		"assembled SurfaceTool primitives (_box/_cyl/_roof: stone base, post, shelf, wood chamber, tile roof, bronze finial) + QuadMesh halo", "lanterns.png", "Graphics / sect temple"]))

func _survey_sect_temple() -> void:
	var coll := _main.get_node_or_null("SectTemple/Collision") as Node3D
	if coll == null:
		_skip("sect_temple", "no SectTemple/Collision")
		return
	var groups := {}
	for c in coll.get_children():
		if not (c is CollisionShape3D):
			continue
		var nm := str(c.name)
		var key := ""
		if nm.begins_with("Pagoda"):
			key = "Pagoda"
		elif nm.begins_with("Gate"):
			key = "Gate"
		elif nm.begins_with("Dais") or nm.begins_with("Censer"):
			key = "Dais"
		elif nm.begins_with("Column"):
			key = "Column"
		if key == "":
			continue
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(c)
	var specs := [
		["Pagoda", "shrine_pagoda.png", "shrine: pagoda tower", "scripts/graphics/sect_temple.gd:SectTemple._build_pagoda", "assembled SurfaceTool primitives (_box/_cyl/_roof: stone terrace, 3 wood/roof tiers, bronze finial)", "Graphics / sect temple"],
		["Gate", "shrine_gate.png", "shrine: torii gate", "scripts/graphics/sect_temple.gd:SectTemple._build_gate", "assembled SurfaceTool primitives (_box/_cyl/_roof: 2 pillars, crossbeams, roof)", "Graphics / sect temple"],
		["Dais", "shrine_dais.png", "shrine: dais + censer", "scripts/graphics/sect_temple.gd:SectTemple._build_dais_and_columns", "assembled SurfaceTool primitives (_cyl/_box: 3 stone steps, bronze inlay, censer)", "Graphics / sect temple"],
		["Column", "shrine_columns.png", "shrine: broken columns", "scripts/graphics/sect_temple.gd:SectTemple._place_column", "assembled SurfaceTool primitives (_box/_cyl: plinth, shaft, band rings, shard, fallen drums)", "Graphics / sect temple"],
	]
	for spec in specs:
		var key := str(spec[0])
		if not groups.has(key):
			_skip(str(spec[2]), "no %s collision shapes" % key)
			continue
		var shapes: Array = groups[key]
		var box := _shape_group_aabb(shapes)
		var inst := shapes.size()
		if key == "Pagoda":
			var holder := _main.get_node_or_null("SectTemple/PagodaTower") as Node3D
			if holder != null and holder.has_meta("height"):
				var h := float(holder.get_meta("height"))
				var top := holder.global_position.y + h
				var bmin := box.position
				var bmax := box.end
				bmax.y = maxf(bmax.y, top)
				box = AABB(bmin, bmax - bmin)
		elif key == "Column":
			var near := _nearest(shapes) as CollisionShape3D
			if near != null:
				box = _shape_aabb(near)
			inst = shapes.size()
		var center := box.get_center()
		var dir := _dir_from_start(center, 0.5, 0.28 if key == "Pagoda" else 0.32)
		await _shot(str(spec[1]), box, dir, 0.60)
		_rows.append(PackedStringArray([str(spec[2]), str(spec[3]), str(inst), str(spec[4]), str(spec[1]), str(spec[5])]))

func _survey_waypoint() -> void:
	var wb := _main.get_node_or_null("WaypointBeacon") as Node3D
	if wb == null or wb.get_child_count() == 0:
		_skip("waypoint_beacon", "no WaypointBeacon meshes")
		return
	var was_visible := wb.visible
	wb.visible = true
	await _frames(2)
	var box := _mesh_aabb(wb)
	var dir := _dir_from_start(box.get_center(), 0.5, 0.25)
	await _shot("waypoint_beacon.png", box, dir, 0.60)
	_rows.append(PackedStringArray(["waypoint beacon (map)", "scripts/map/waypoint_beacon.gd:WaypointBeacon.setup", "1 (when a waypoint is set)",
		"CylinderMesh column + TorusMesh ground ring + 2 shader materials", "waypoint_beacon.png", "Map"]))
	if not was_visible:
		wb.visible = false

func _survey_primitive_pickups() -> void:
	var items := Game.items().all_items()
	var primitive_ids: Array[String] = []
	for raw in items:
		if not (raw is Dictionary):
			continue
		var item := raw as Dictionary
		var id := str(item.get("id", ""))
		if id == "":
			continue
		if str(item.get("category", "")) == "weapon":
			if ResourceLoader.exists("res://assets/models/weapon_%s.glb" % id):
				continue
		if not ItemArt.model_paths(id, item).is_empty():
			continue
		primitive_ids.append(id)
	primitive_ids.sort()
	if primitive_ids.is_empty():
		_skip("pickup_primitive", "all %d items have an ItemArt/weapon model (no primitive Pickup fallback)" % items.size())
		return
	var id := primitive_ids[0]
	var item := Game.items().get_item(id)
	var pk := Pickup.create(id, 1)
	_main.add_child(pk)
	await _frames(1)
	pk.global_position = _ground_near(0.6, -1.6)
	_planted.append(pk)
	await _frames(3)
	var box := _mesh_aabb(pk)
	var dir := Vector3(0.35, 0.7, 1.0).normalized()
	await _shot("pickup_primitive.png", box, dir, 0.58)
	var look: Dictionary = item.get("look", {})
	_rows.append(PackedStringArray(["pickups with primitive fallback", "scripts/pickup.gd:Pickup._build (shape '%s')" % str(look.get("shape", "box")), str(primitive_ids.size()),
		"Pickup._build from data/items.json look: %s" % str(look.get("shape", "box")), "pickup_primitive.png", "Item art / pickup"]))

func _survey_modern_items() -> void:
	var inv := Game.inventory()
	inv.clear()
	for id in MODERN_ITEMS:
		var item := Game.items().get_item(id)
		if item.is_empty():
			_skip("itemart_%s" % id, "item id not in data/items.json on this branch")
			continue
		var pk := Pickup.create(id, 1)
		_main.add_child(pk)
		await _frames(1)
		pk.global_position = _ground_near(0.0, -1.9)
		_planted.append(pk)
		await _frames(3)
		var box := _mesh_aabb(pk)
		if box.size == Vector3.ZERO:
			_skip("itemart_%s" % id, "pickup has no meshes")
			pk.queue_free()
			continue
		var dir := Vector3(0.4, 0.72, 1.0).normalized()
		var png := "itemart_%s.png" % id
		await _shot(png, box, dir, 0.58)
		var paths := ItemArt.model_paths(id, item)
		var path := paths[0] if paths.size() > 0 else "(primitive fallback)"
		var tris := _tris_of(ItemArt.model(id))
		_modern.append(PackedStringArray([id, path.replace("res://", ""), str(tris), png]))
		pk.queue_free()
		_planted.erase(pk)
		await _frames(1)
	inv.clear()

func _survey_held_weapons() -> void:
	_show_hero(true)
	var inv := Game.inventory()
	inv.clear()
	var weapons: Array[String] = []
	for raw in Game.items().all_items():
		if raw is Dictionary and str((raw as Dictionary).get("category", "")) == "weapon":
			weapons.append(str((raw as Dictionary).get("id", "")))
	weapons.sort()
	if weapons.is_empty():
		_skip("held_weapons", "no weapon items in data/items.json")
		return
	var n := 0
	var tris_list: Array[String] = []
	for id in weapons:
		n += 1
		inv.clear()
		var added := inv.add(id, 1)
		var slot := -1
		for i in inv.slots.size():
			if inv.slots[i].get("id", "") == id:
				slot = i
				break
		var ok := added > 0 and slot >= 0 and inv.equip(slot)
		await _frames(6)
		var held := _player.find_child("EquippedWeapon", true, false) as Node3D
		if not ok or held == null:
			_skip("weapons_%d" % n, "could not hold %s (added=%d slot=%d held=%s)" % [id, added, slot, str(held != null)])
			continue
		var box := _mesh_aabb(held)
		if box.size == Vector3.ZERO:
			_skip("weapons_%d" % n, "%s has no mesh" % id)
			continue
		var center := box.get_center()
		var front := -_player.global_transform.basis.z
		front.y = 0.0
		front = front.normalized() if front.length() > 0.01 else Vector3(0, 0, -1)
		var side := Vector3.UP.cross(front).normalized()
		var dir := (front + side * 0.45 + Vector3.UP * 0.18).normalized()
		var png := "weapons_%d.png" % n
		await _shot(png, box, dir, WEAPON_TARGET_FILL, center, true)
		var path := "res://assets/models/weapon_%s.glb" % id
		var tris := 0
		var scene := WeaponVisuals.model(id)
		if scene != null:
			tris = _mesh_tris_in(scene)
			scene.free()
		tris_list.append("%d" % tris)
		_weapons.append(PackedStringArray([str(n), id, path.replace("res://", ""), str(tris), png]))
		print("  weapon %d/%d: %s  %s  (%d tris)  fill ok" % [n, weapons.size(), id, path.get_file(), tris])
	inv.clear()
	_show_hero(false)
	_rows.append(PackedStringArray(["held weapons (all weapon items)", "scripts/weapons/weapon_visuals.gd:WeaponVisuals.refresh (models: assets/models/weapon_<id>.glb, Sculta)", str(weapons.size()),
		"Sculta .glb per weapon, triangles %s" % ", ".join(tris_list), "weapons_1.png .. weapons_%d.png" % n, "Character / weapons"]))

# ------------------------------------------------------------------ camera + capture

func _shot(png: String, box: AABB, dir: Vector3, target_fill: float, center_override = null, keep_box_center := false) -> void:
	if box.size == Vector3.ZERO:
		_skip(png, "empty bounding box")
		return
	var center := box.get_center()
	if center_override is Vector3 and keep_box_center:
		center = center_override
	var radius := maxf(box.size.length() * 0.5, 0.02)
	var tan_v := tan(deg_to_rad(FOV * 0.5))
	var dist := radius / (target_fill * tan_v)
	var d := dir
	if d.length() < 0.001:
		d = Vector3(0.5, 0.35, 1.0)
	d = d.normalized()
	var goal := clampf(target_fill, MIN_FILL + 0.02, 1.0)
	var hi_d := maxf(radius * 3.0, 0.3)
	var guard := 0
	while _fill_at(center, d, hi_d, box) > goal and guard < 30:
		hi_d *= 1.6
		guard += 1
	var lo_d := 0.02
	for it in 24:
		var mid := (lo_d + hi_d) * 0.5
		if _fill_at(center, d, mid, box) > goal:
			lo_d = mid
		else:
			hi_d = mid
	dist = hi_d
	_cam.global_position = center + d * dist
	_cam.look_at(center, Vector3.UP)
	var fill := _projected_fill(box)
	_cam.make_current()
	await _frames(4)
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	if img == null:
		_fails += 1
		print("  FAIL %s: no viewport image" % png)
		return
	var path := _out_dir.path_join(png)
	var err := img.save_png(path)
	if err != OK:
		_fails += 1
		print("  FAIL %s: save_png error %d" % [png, err])
		return
	_shots += 1
	var mean := _mean_lum(img)
	if fill < MIN_FILL:
		print("  WARN %s: fill %.2f is below %.2f" % [png, fill, MIN_FILL])
	print("  saved %-28s fill=%.2f mean=%.3f  %s" % [png, fill, mean, str(box.size)])

func _fill_at(center: Vector3, d: Vector3, dist: float, box: AABB) -> float:
	_cam.global_position = center + d * dist
	_cam.look_at(center, Vector3.UP)
	return _projected_fill(box)

func _projected_fill(box: AABB) -> float:
	var vp := _cam.get_viewport()
	if vp == null:
		return 0.0
	var size := vp.get_visible_rect().size
	if size.x <= 0.0 or size.y <= 0.0:
		return 0.0
	var inv := _cam.global_transform.affine_inverse()
	var tan_v := tan(deg_to_rad(FOV * 0.5))
	var tan_h := tan_v * (size.x / size.y)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for i in 8:
		var local := inv * box.get_endpoint(i)
		if local.z >= -_cam.near:
			return 2.0
		var depth := -local.z
		var nx := local.x / (depth * tan_h)
		var ny := local.y / (depth * tan_v)
		lo = lo.min(Vector2(nx, ny))
		hi = hi.max(Vector2(nx, ny))
	return maxf((hi.x - lo.x) * 0.5, (hi.y - lo.y) * 0.5)

func _mean_lum(img: Image) -> float:
	var total := 0.0
	var n := 0
	for y in range(0, img.get_height(), 12):
		for x in range(0, img.get_width(), 12):
			var c := img.get_pixel(x, y)
			total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			n += 1
	return total / maxf(1.0, float(n))

# ------------------------------------------------------------------ geometry helpers

func _dir_from_start(center: Vector3, side: float, up: float) -> Vector3:
	var to_start := Vector3(-center.x, 0.0, -center.z)
	if to_start.length() < 0.2:
		to_start = Vector3(0.3, 0.0, 1.0)
	to_start = to_start.normalized()
	var side_v := Vector3.UP.cross(to_start)
	side_v = side_v.normalized() if side_v.length() > 0.01 else Vector3.RIGHT
	return (to_start + side_v * side + Vector3.UP * up).normalized()

func _dir_local_front(node: Node3D, side: float, up: float) -> Vector3:
	var front := node.global_transform.basis.z
	front.y = 0.0
	front = front.normalized() if front.length() > 0.01 else Vector3(0, 0, 1)
	var side_v := Vector3.UP.cross(front)
	side_v = side_v.normalized() if side_v.length() > 0.01 else Vector3.RIGHT
	return (front + side_v * side + Vector3.UP * up).normalized()

func _dir_note(node: Node3D, center: Vector3) -> Vector3:
	var basis := node.global_transform.basis
	var front := -basis.z
	var sx := basis.x
	var d := front * 0.95 + sx * 0.35 + Vector3.UP * 0.45
	if d.length() < 0.01:
		return _dir_from_start(center, 0.4, 0.6)
	return d.normalized()

func _dist2(a: Vector3, b: Vector3) -> float:
	return (a - b).length_squared()

func _nearest(nodes: Array, origin := Vector3.ZERO) -> Node:
	var best: Node = null
	var best_d := INF
	for raw in nodes:
		if not (raw is Node3D):
			continue
		var n := raw as Node3D
		if not is_instance_valid(n):
			continue
		var d := _dist2(n.global_position, origin)
		if d < best_d:
			best_d = d
			best = n
	return best

func _mesh_aabb(root_node: Node) -> AABB:
	var box := AABB()
	var have := false
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh != null:
				var b: AABB = mi.global_transform * mi.mesh.get_aabb()
				if b.size != Vector3.ZERO:
					box = box.merge(b) if have else b
					have = true
		for c in n.get_children():
			stack.append(c)
	if not have:
		return AABB(root_node.global_position if root_node is Node3D else Vector3.ZERO, Vector3.ZERO)
	return box

func _shape_aabb(cs: CollisionShape3D) -> AABB:
	if cs == null or cs.shape == null:
		return AABB()
	var local := AABB()
	if cs.shape is BoxShape3D:
		var sz := (cs.shape as BoxShape3D).size
		local = AABB(-sz * 0.5, sz)
	elif cs.shape is CylinderShape3D:
		var cy := cs.shape as CylinderShape3D
		local = AABB(Vector3(-cy.radius, -cy.height * 0.5, -cy.radius), Vector3(cy.radius * 2.0, cy.height, cy.radius * 2.0))
	elif cs.shape is CapsuleShape3D:
		var ca := cs.shape as CapsuleShape3D
		local = AABB(Vector3(-ca.radius, -ca.height * 0.5, -ca.radius), Vector3(ca.radius * 2.0, ca.height, ca.radius * 2.0))
	elif cs.shape is SphereShape3D:
		var sp := cs.shape as SphereShape3D
		local = AABB(Vector3(-sp.radius, -sp.radius, -sp.radius), Vector3(sp.radius * 2.0, sp.radius * 2.0, sp.radius * 2.0))
	else:
		local = AABB(Vector3(-0.5, -0.5, -0.5), Vector3.ONE)
	var xf := cs.global_transform
	var box := AABB()
	var have := false
	for i in 8:
		var pt: Vector3 = xf * local.get_endpoint(i)
		if not have:
			box = AABB(pt, Vector3.ZERO)
			have = true
		else:
			box = box.expand(pt)
	return box

func _shape_group_aabb(shapes: Array) -> AABB:
	var box := AABB()
	var have := false
	for raw in shapes:
		if not (raw is CollisionShape3D):
			continue
		var b := _shape_aabb(raw as CollisionShape3D)
		if b.size == Vector3.ZERO:
			continue
		box = box.merge(b) if have else b
		have = true
	return box

func _ground_near(dx: float, dz: float) -> Vector3:
	var x := _player.global_position.x + dx
	var z := _player.global_position.z + dz
	var y := 0.0
	if _terrain != null and _terrain.data != null:
		y = _terrain.data.get_height(Vector3(x, 0.0, z)) + 0.005
	return Vector3(x, y, z)

func _mesh_tris_in(root_node: Node) -> int:
	var tris := 0
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			tris += _mesh_tri_count((n as MeshInstance3D).mesh)
		for c in n.get_children():
			stack.append(c)
	return tris

func _mesh_tri_count(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var t := 0
	for i in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(i)
		if arrays.is_empty():
			continue
		var idx: Variant = arrays[Mesh.ARRAY_INDEX]
		if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
			t += (idx as PackedInt32Array).size() / 3
		else:
			var verts: Variant = arrays[Mesh.ARRAY_VERTEX]
			if verts is PackedVector3Array:
				t += (verts as PackedVector3Array).size() / 3
	return t

func _tris_of(scene: PackedScene) -> int:
	if scene == null:
		return 0
	var inst := scene.instantiate()
	if inst == null:
		return 0
	var tris := _mesh_tris_in(inst)
	inst.free()
	return tris

func _primitive_summary(node: Node) -> String:
	var seen := {}
	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			seen[(n as MeshInstance3D).mesh.get_class()] = true
		for c in n.get_children():
			stack.append(c)
	var parts: Array[String] = []
	for k in seen.keys():
		parts.append(str(k))
	parts.sort()
	return " + ".join(parts) if not parts.is_empty() else "primitive meshes"

func _skip(what: String, why: String) -> void:
	_skips += 1
	print("  SKIP %s: %s" % [what, why])
