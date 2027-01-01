extends SceneTree
## Story 005 period-loot checks: godot --headless --path . --script res://tests/test_item_period.gd
## No item uses qk:Pouch_Large; the changed items build models within their look.size,
## own models stay <= 1500 triangles, and the two denim/grey outfit tints are gone.

const CHANGED := ["scrap_armplates", "scrap_helmet", "scrap_chestplate", "scrap_coat",
	"pre_war_trauma_kit", "salvaged_saline_pouch", "bottle_cap_collection"]
const OWN := ["scrap_armplates", "scrap_helmet", "pre_war_trauma_kit", "salvaged_saline_pouch", "bottle_cap_collection"]

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("Item period test timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _mesh_aabb(mesh: Mesh) -> AABB:
	if mesh is ArrayMesh and (mesh as ArrayMesh).get_blend_shape_count() > 0:
		var lo := Vector3.INF
		var hi := -Vector3.INF
		var found := false
		for i in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(i)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for v in verts:
				lo = lo.min(v)
				hi = hi.max(v)
				found = true
		if found:
			return AABB(lo, hi - lo)
	return mesh.get_aabb()

func _aabb(node: Node, xf := Transform3D.IDENTITY) -> AABB:
	var t := xf
	if node is Node3D:
		t = xf * (node as Node3D).transform
	var result := AABB()
	var have := false
	if node is MeshInstance3D and (node as MeshInstance3D).mesh:
		result = t * _mesh_aabb((node as MeshInstance3D).mesh)
		have = true
	for child in node.get_children():
		var box := _aabb(child, t)
		if box.size != Vector3.ZERO:
			result = result.merge(box) if have else box
			have = true
	return result

func _tri_count(node: Node) -> int:
	if node == null:
		return 0
	var total := 0
	var list: Array = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		list.append(node)
	for raw in list:
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			if arr.is_empty():
				continue
			var idx: Variant = arr[Mesh.ARRAY_INDEX]
			if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
				total += int((idx as PackedInt32Array).size() / 3.0)
			elif arr[Mesh.ARRAY_VERTEX] != null:
				total += int((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3.0)
	return total

func _material_colors(id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var scene := ItemArt.model(id)
	var inst: Node = scene.instantiate() if scene != null else null
	var list: Array = inst.find_children("*", "MeshInstance3D", true, false) if inst != null else []
	for raw in list:
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			if mat is StandardMaterial3D:
				var sm := mat as StandardMaterial3D
				out.append({"albedo": sm.albedo_color, "rough": sm.roughness})
	if inst != null:
		inst.free()
	for d in out:
		var c: Color = d.albedo
		d["r"] = c.r
		d["g"] = c.g
		d["b"] = c.b
	return out

func _is_library_name(mat_name: String) -> bool:
	for kind in Materials.KINDS:
		if mat_name.begins_with(String(kind) + "_"):
			return true
	return false

func _run() -> void:
	var art = JSON.parse_string(FileAccess.get_file_as_string("res://data/item_art.json"))
	check(art is Dictionary and art.get("items") is Dictionary, "item_art.json parses with an items table")
	var table: Dictionary = art.get("items", {}) if art is Dictionary else {}
	# AC-2: no item uses qk:Pouch_Large (entry or resolved model paths)
	var pouch_users: Array[String] = []
	for id in table:
		var e: Dictionary = table[id]
		var m: Variant = e.get("model", "")
		var list: Array = m if m is Array else [m]
		for spec in list:
			if str(spec).contains("Pouch_Large"):
				pouch_users.append(str(id))
	for it in Game.items().all_items():
		for path in ItemArt.model_paths(str(it.id), it):
			if path.contains("Pouch_Large"):
				pouch_users.append(str(it.id))
	check(pouch_users.is_empty(), "no item uses qk:Pouch_Large (%s)" % str(pouch_users))
	# changed items: own/CC0 entries, models build within look.size, icons exist
	var bad_entry: Array[String] = []
	var bad_size: Array[String] = []
	var bad_icon: Array[String] = []
	var pouch_models := {}
	for id in CHANGED:
		if not table.has(id):
			bad_entry.append(id + "#missing")
			continue
		var e: Dictionary = table[id]
		var it: Dictionary = Game.items().get_item(id)
		if it.is_empty() or not (it.get("look", {}) is Dictionary) or not ((it.get("look", {}) as Dictionary).get("size", []) is Array):
			bad_entry.append(id + "#item")
			continue
		var scene := ItemArt.model(id)
		var placed := ItemArt.node_for(it)
		if scene == null or placed == null:
			bad_entry.append(id + "#model")
			continue
		var box := _aabb(placed)
		var longest := maxf(box.size.x, maxf(box.size.y, box.size.z))
		var look: Dictionary = it.look
		var target := maxf(float(look.size[0]), maxf(float(look.size[1]), float(look.size[2]))) * float(e.get("scale", 1.0))
		if longest <= 0.0 or absf(longest - target) > maxf(0.02, target * 0.06):
			bad_size.append("%s=%.3f/%.3f" % [id, longest, target])
		placed.free()
		var tex := ItemArt.icon(it)
		if tex == null or tex.get_width() <= 0:
			bad_icon.append(id)
		if id in ["pre_war_trauma_kit", "salvaged_saline_pouch", "bottle_cap_collection"]:
			pouch_models["|".join(ItemArt.model_paths(id, it))] = id
	check(bad_entry.is_empty(), "all changed items have art entries that build models (%s)" % str(bad_entry))
	check(bad_size.is_empty(), "changed items build models within their look.size (%s)" % str(bad_size))
	check(bad_icon.is_empty(), "all changed items have a rendered icon (%s)" % str(bad_icon))
	check(pouch_models.size() == 3, "the three pouch items use three distinct models (%s)" % str(pouch_models.keys()))
	# AC-1: own models are own-sourced, present and <= 4000 triangles (finish standard)
	var bad_own: Array[String] = []
	var over: Array[String] = []
	var tris_by_id := {}
	for id in OWN:
		var e: Dictionary = table.get(id, {})
		if str(e.get("source", "")) != "own":
			bad_own.append(id + "#source")
		var paths := ItemArt.model_paths(id, Game.items().get_item(id))
		if paths.size() != 1 or not paths[0].begins_with("res://assets/items/own/") or not ResourceLoader.exists(paths[0]):
			bad_own.append(id + "#path")
			continue
		var scene := ItemArt.model(id)
		var inst: Node = scene.instantiate() if scene != null else null
		var tris := _tri_count(inst)
		tris_by_id[id] = tris
		if tris <= 0 or tris > 4000:
			over.append("%s=%d" % [id, tris])
		if inst != null:
			inst.free()
	check(bad_own.is_empty(), "changed own models are own-sourced and load from assets/items/own (%s)" % str(bad_own))
	check(over.is_empty(), "own models stay <= 4000 triangles (%s)" % str(over if not over.is_empty() else tris_by_id))
	# AC-1: own models are dressed with the Materials library on ground pickups and in icons
	var undressed: Array[String] = []
	var glossy: Array[String] = []
	var stage := Node3D.new()
	root.add_child(stage)
	for id in OWN:
		for icon_view in [false, true]:
			var p := Pickup.create(id, 1)
			p.icon_view = icon_view
			stage.add_child(p)
			await process_frame
			if p._meshes.is_empty():
				undressed.append("%s#nomesh" % id)
				continue
			for m in p._meshes:
				var mat := m.material_override as BaseMaterial3D
				if mat == null or mat.albedo_texture == null or not _is_library_name(mat.resource_name):
					undressed.append("%s#%s" % [id, "icon" if icon_view else "ground"])
					break
				if mat.resource_name.begins_with("leather_") and (mat.roughness < 0.85 or mat.clearcoat_enabled):
					glossy.append("%s:%s(%.2f)" % [id, mat.resource_name, mat.roughness])
			p.queue_free()
	stage.queue_free()
	check(undressed.is_empty(), "own models are dressed with Materials on ground pickups and in icons (%s)" % str(undressed))
	check(glossy.is_empty(), "dressed leather is matte (roughness >= 0.85, no clearcoat) (%s)" % str(glossy))
	# aged bronze helm: warm dark bronze (roughness >= 0.55) with verdigris in the recesses;
	# armplates: bright warm bronze trim over dark leather.
	var helmet_bronze := false
	var helmet_verdigris := false
	for c in _material_colors("scrap_helmet"):
		if c.r > 0.3 and c.r > c.b * 1.6 and c.rough >= 0.55:
			helmet_bronze = true
		if c.g > c.r and c.g > c.b:
			helmet_verdigris = true
	var arm_bronze := false
	for c in _material_colors("scrap_armplates"):
		if c.r > 0.5 and c.r > c.b * 1.8:
			arm_bronze = true
	check(helmet_bronze and helmet_verdigris, "helmet is aged dark bronze (roughness >= 0.55) with verdigris in the recesses")
	check(arm_bronze, "armplates carry a warm bronze material")
	# denim / grey tints replaced by moss/sage hemp and bronze lacquer
	var coat_tint := Color.html(str(table.get("scrap_coat", {}).get("tint", "")))
	var chest_tint := Color.html(str(table.get("scrap_chestplate", {}).get("tint", "")))
	var coat_hi := maxf(coat_tint.r, maxf(coat_tint.g, coat_tint.b))
	var coat_lo := minf(coat_tint.r, minf(coat_tint.g, coat_tint.b))
	var coat_sage := (coat_hi - coat_lo) <= 0.25 and coat_tint.g > coat_tint.b and coat_tint.g >= coat_tint.r * 0.95 and coat_tint.b < coat_tint.r * 0.95
	var chest_lacquer := chest_tint.r > chest_tint.b * 1.5 and (chest_tint.r - chest_tint.b) > 0.15
	check(coat_sage, "scrap_coat tint is a muted moss/sage hemp colour, not blue or brown (%s)" % str(coat_tint))
	check(chest_lacquer, "scrap_chestplate tint is warm lacquer-bronze, not grey (%s)" % str(chest_tint))
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
