class_name ItemArt
extends RefCounted
## Real item and spell art: data/item_art.json maps every item to an icon, a model,
## optional presentation fields (scale, tint, metal, rough, glow, rot, icon_rot), and
## its source. Items with no entry (or no model/icon file) fall back to Pickup's look
## boxes and InventoryUI._swatch's painted icon, so new content never breaks.

const ART_PATH := "res://data/item_art.json"
const ICON_DIR := "res://assets/items/icons/"
const POLYHAVEN := "res://assets/items/models/%s/%s.gltf"
const QUATERNIUS := "res://assets/items/models/quaternius/%s.gltf"
const OUTFITS := "res://assets/items/models/outfits/%s.gltf"
const OWN := "res://assets/items/own/%s.glb"
const WEAPON := "res://assets/models/weapon_%s.glb"
const VIEW_RANGE := 50.0
const VIEW_FADE := 10.0
## Own models (assets/items/own) get the PBR material library (Materials) in ground
## pickups and icons; kit/outfit/scan models keep their own materials. The tile scale
## keeps the scan grain readable on hand-sized props.
const OWN_DIR := "res://assets/items/own/"
const OWN_MAT_SCALE := 3.0
## Baked aged-paper textures for the note models (tools/bake_paper.gd, from the CC0
## ambientCG Paper001/Paper003 scans): applied to the note paper surfaces only.
const PAPER_ALBEDO := "res://assets/items/paper/paper_aged_albedo.png"
const PAPER_NORMAL := "res://assets/items/paper/paper_fibre_normal.png"
const PAPER_MATS: Array[String] = ["cloth_paper", "cloth_paper_flap", "cloth_map_paper", "cloth_map_roll", "cloth_page_paper"]
const PAPER_TILE := 0.11
## The library's bronze/iron use the metal_plate scan (diamond tread: looks like wicker
## on small props, see AMENDMENTS.md), so own bronze/iron surfaces use rusty_metal_02
## with low normal strength instead.
const RUSTY_TEX := "res://assets/polyhaven/textures/rusty_metal_02/rusty_metal_02_%s_1k.jpg"
## Baked dress textures (tools/bake_dress_textures.gd): the greyscale rust scan albedo and
## the fine grey noise fallback, with their linear means in meta.json.
const BAKED_DIR := "res://assets/items/baked/"
const BAKED_META := BAKED_DIR + "meta.json"

static var _art: Dictionary = {}
static var _loaded := false
static var _models: Dictionary = {}
static var _pieces: Dictionary = {}
static var _icons: Dictionary = {}
static var _spell_icons: Dictionary = {}
static var _materials: Dictionary = {}
static var _gray_textures: Dictionary = {}
static var _pair_meshes: Dictionary = {}
static var _story_models: Dictionary = {}
static var _own_metals: Dictionary = {}
static var _baked_meta: Dictionary = {}
static var _baked_meta_loaded := false
static var _fine_noise: Texture2D
static var _paper_loaded := false
static var _paper_albedo: Texture2D
static var _paper_normal: Texture2D

static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	if not FileAccess.file_exists(ART_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(ART_PATH))
	if parsed is Dictionary:
		_art = parsed

static func entry(item_id: String) -> Dictionary:
	_load()
	var items: Variant = _art.get("items", {})
	return items.get(item_id, {}) if items is Dictionary else {}

static func spell_entry(spell_id: String) -> Dictionary:
	_load()
	var spells: Variant = _art.get("spells", {})
	return spells.get(spell_id, {}) if spells is Dictionary else {}

## Story-note props (scripts/story/story.gd): data/item_art.json "story_notes" maps a
## note id to a model spec ("qk:Book_7", "note_tablet", ...) or {model, tint, scale}.
## An id with no story_notes entry falls back to its item entry (same model spec).
static func story_note_entry(note_id: String) -> Dictionary:
	_load()
	var notes: Variant = _art.get("story_notes", {})
	if notes is Dictionary:
		var e: Variant = (notes as Dictionary).get(note_id, null)
		if e is String:
			return {"model": e}
		if e is Dictionary:
			return e
	return entry(note_id)

static func story_note_model_path(note_id: String) -> String:
	var e := story_note_entry(note_id)
	var spec := str(e.get("model", ""))
	if spec == "":
		return ""
	return _resolve_model(spec, str(e.get("source", "own")), spec, {})

static func story_note_model(note_id: String) -> PackedScene:
	if _story_models.has(note_id):
		return _story_models[note_id]
	var path := story_note_model_path(note_id)
	var scene: PackedScene = null
	if path != "" and ResourceLoader.exists(path):
		scene = load(path) as PackedScene
	_story_models[note_id] = scene
	return scene

## Builds a story note prop model scaled so its longest side is `target` metres, with
## its OWN material copies (never the shared pickup materials) so reading one note
## recolours only that prop. Returns null when the note has no model.
static func story_note_node(note_id: String, target := 0.36) -> Node3D:
	var e := story_note_entry(note_id)
	var scene := story_note_model(note_id)
	if e.is_empty() or scene == null:
		return null
	var source := scene.instantiate() as Node3D
	if source == null:
		return null
	var holder := Node3D.new()
	holder.name = "StoryNoteModel"
	holder.add_child(source)
	var box := _aabb(source)
	var longest := maxf(box.size.x, maxf(box.size.y, box.size.z))
	if longest <= 0.0:
		holder.free()
		return null
	var k := target * float(e.get("scale", 1.0)) / longest
	source.scale = Vector3.ONE * k
	box = _aabb(source)
	source.position = Vector3(-box.get_center().x, -box.position.y, -box.get_center().z)
	# Story note models lie flat (sculta top = local -z). Stand them up readable toward
	# the same side as the old box (normal local -z, top up); data "rot" overrides.
	holder.rotation_degrees = rot_degrees(e.get("rot", [60.0, 180.0, 0.0]))
	var tint := str(e.get("tint", ""))
	var meshes: Array[MeshInstance3D] = []
	_collect_mesh_nodes(source, meshes)
	for mi in meshes:
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var src_mat := mi.mesh.surface_get_material(i)
			var mat: StandardMaterial3D
			if src_mat is StandardMaterial3D:
				mat = (src_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
			else:
				mat = StandardMaterial3D.new()
			if _is_tablet_stone(mat.resource_name):
				_matte_tablet(mat)
			if str(e.get("tint", "")) == "":
				_apply_paper(mat, mat.resource_name)
			if tint != "":
				mat.albedo_color = Color.html(tint)
			if e.has("metal"):
				mat.metallic = float(e.get("metal"))
			if e.has("rough"):
				mat.roughness = float(e.get("rough"))
			if mi.mesh.get_surface_count() == 1:
				mi.material_override = mat
			else:
				mi.set_surface_override_material(i, mat)
	return holder

## The unique StandardMaterial3D copies of a node built by story_note_node.
static func story_note_materials(node: Node3D) -> Array[StandardMaterial3D]:
	var out: Array[StandardMaterial3D] = []
	if node == null:
		return out
	var meshes: Array[MeshInstance3D] = []
	_collect_mesh_nodes(node, meshes)
	for mi in meshes:
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var mat: Material = mi.get_surface_override_material(i)
			if mat == null:
				mat = mi.material_override
			if mat is StandardMaterial3D and not out.has(mat):
				out.append(mat)
	return out

static func _resolve_model(model_spec: String, source: String, item_id: String, item: Dictionary) -> String:
	if model_spec.begins_with("qk:"):
		return QUATERNIUS % model_spec.substr(3)
	if model_spec.begins_with("outfits:"):
		return OUTFITS % model_spec.substr(8)
	if model_spec.begins_with("own:"):
		return OWN % model_spec.substr(4)
	if model_spec.begins_with("project:"):
		return WEAPON % model_spec.substr(8)
	if source == "own":
		return OWN % (model_spec if model_spec != "" else item_id)
	if source == "project" or (model_spec == "" and item.get("category", "") == "weapon"):
		return WEAPON % (model_spec if model_spec != "" else item_id)
	if model_spec == "":
		return ""
	return POLYHAVEN % [model_spec, model_spec]

## All model paths for an item ("model" may be a string, an array of strings, or empty).
static func model_paths(item_id: String, item: Dictionary = {}) -> Array[String]:
	var e := entry(item_id)
	var model_spec: Variant = e.get("model", "")
	var list: Array = model_spec if model_spec is Array else [model_spec]
	var source := str(e.get("source", ""))
	var out: Array[String] = []
	for m in list:
		var path := _resolve_model(str(m), source, item_id, item)
		if path != "":
			out.append(path)
	return out

## First model path (kept for callers that want one path).
static func model_path(item_id: String, item: Dictionary = {}) -> String:
	var paths := model_paths(item_id, item)
	return paths[0] if paths.size() > 0 else ""

static func _model_key(item_id: String, item: Dictionary) -> String:
	return "|".join(model_paths(item_id, item))

static func model(item_id: String) -> PackedScene:
	if _models.has(item_id):
		return _models[item_id]
	var item := Game.items().get_item(item_id)
	var paths := model_paths(item_id, item)
	var scene: PackedScene = null
	if paths.size() == 1:
		if ResourceLoader.exists(paths[0]):
			scene = load(paths[0]) as PackedScene
	elif paths.size() > 1:
		var root := Node3D.new()
		root.name = "ItemModels"
		var ok := true
		for p in paths:
			if not ResourceLoader.exists(p):
				ok = false
				break
			var res := load(p) as PackedScene
			var inst := res.instantiate() as Node3D if res != null else null
			if inst == null:
				ok = false
				break
			root.add_child(inst)
			inst.owner = root
		if ok and root.get_child_count() > 0:
			var packed := PackedScene.new()
			if packed.pack(root) == OK:
				scene = packed
		root.free()
	_models[item_id] = scene
	return scene

static func icon(item: Dictionary) -> Texture2D:
	var id := str(item.get("id", ""))
	if id == "":
		return null
	if _icons.has(id):
		return _icons[id]
	var e := entry(id)
	if e.is_empty():
		_icons[id] = null
		return null
	var file := str(e.get("icon", id + ".png"))
	var path := file if file.begins_with("res://") else ICON_DIR + file
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	_icons[id] = tex
	return tex

static func spell_icon(spell_id: String) -> Texture2D:
	if _spell_icons.has(spell_id):
		return _spell_icons[spell_id]
	var e := spell_entry(spell_id)
	var file := str(e.get("icon", "spell_%s.png" % spell_id))
	var path := file if file.begins_with("res://") else ICON_DIR + file
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	_spell_icons[spell_id] = tex
	return tex

static func rot_degrees(rot: Variant) -> Vector3:
	if rot is Array and (rot as Array).size() >= 3:
		return Vector3(float(rot[0]), float(rot[1]), float(rot[2]))
	if rot is Array and (rot as Array).size() == 1:
		return Vector3(0, float(rot[0]), 0)
	if rot is float or rot is int:
		return Vector3(0, float(rot), 0)
	return Vector3.ZERO

## Builds the same placed, tinted, sized model the ground pickup uses.
## With for_icon=true the entry's "icon_rot" (when present) replaces "rot" so
## garments can stand upright facing the camera while lying flat in the world.
static func node_for(item: Dictionary, for_icon := false) -> Node3D:
	var id := str(item.get("id", ""))
	if id == "":
		return null
	var scene := model(id)
	if scene == null:
		return null
	var source := scene.instantiate() as Node3D
	if source == null:
		return null
	var holder := Node3D.new()
	holder.name = "ItemModel"
	holder.add_child(source)
	var e := entry(id)
	if e.has("pair_gap"):
		_apply_pair(source, float(e.get("pair_gap")))
	var rot: Variant = e.get("rot", null)
	if for_icon and e.has("icon_rot"):
		rot = e.get("icon_rot")
	_apply_rot(source, rot)
	var look: Dictionary = item.get("look", {})
	var size_arr: Array = look.get("size", [0.2, 0.2, 0.2])
	var size := Vector3(float(size_arr[0]), float(size_arr[1]), float(size_arr[2]))
	var box := _aabb(source)
	var longest := maxf(box.size.x, maxf(box.size.y, box.size.z))
	if longest <= 0.0:
		holder.free()
		return null
	var target := maxf(size.x, maxf(size.y, size.z)) * float(e.get("scale", 1.0))
	var k := target / longest
	source.scale = Vector3.ONE * k
	box = _aabb(source)
	source.position = Vector3(-box.get_center().x, -box.position.y, -box.get_center().z)
	return holder

## Places the item model under parent and appends its MeshInstance3D pieces to meshes.
static func place(parent: Node3D, item: Dictionary, meshes: Array[MeshInstance3D], for_icon := false) -> Node3D:
	var holder := node_for(item, for_icon)
	if holder == null:
		return null
	var source := holder.get_child(0) as Node3D
	var id := str(item.get("id", ""))
	_prepare_pieces(source, id, _model_key(id, item), item, meshes, [0])
	parent.add_child(holder)
	return holder

static func _apply_rot(node: Node3D, rot: Variant) -> void:
	node.rotation_degrees = rot_degrees(rot)

## Splits a mirrored T-pose left+right pair (arms) by vertex x sign, mirrors the left
## half so both point the same way, and places them side by side along z with a gap of
## pair_gap * one piece's width. Split meshes are cached and shared.
static func _apply_pair(root: Node3D, pair_gap: float) -> void:
	var nodes: Array[MeshInstance3D] = []
	_collect_mesh_nodes(root, nodes)
	for mi in nodes:
		if mi.mesh == null:
			continue
		var mesh := mi.mesh
		var mesh_key := mesh.resource_path if mesh.resource_path != "" else "mesh%d" % mesh.get_instance_id()
		var right_parts: Array[ArrayMesh] = []
		var left_parts: Array[ArrayMesh] = []
		for i in mesh.get_surface_count():
			var rkey := "%s|%d|R" % [mesh_key, i]
			var lkey := "%s|%d|L" % [mesh_key, i]
			var rm: ArrayMesh = _pair_meshes.get(rkey)
			var lm: ArrayMesh = _pair_meshes.get(lkey)
			if rm == null or lm == null:
				var arrays := mesh.surface_get_arrays(i)
				var mat := mesh.surface_get_material(i)
				var ptype: int = mesh.surface_get_primitive_type(i)
				rm = _build_half(arrays, ptype, false)
				lm = _build_half(arrays, ptype, true)
				if rm:
					rm.surface_set_material(0, mat)
				if lm:
					lm.surface_set_material(0, mat)
				_pair_meshes[rkey] = rm
				_pair_meshes[lkey] = lm
			if rm:
				right_parts.append(rm)
			if lm:
				left_parts.append(lm)
		if right_parts.is_empty() and left_parts.is_empty():
			continue
		var rb := AABB()
		var have_r := false
		for rm in right_parts:
			var b := _mesh_aabb(rm)
			rb = rb.merge(b) if have_r else b
			have_r = true
		var lb := AABB()
		var have_l := false
		for lm in left_parts:
			var b := _mesh_aabb(lm)
			lb = lb.merge(b) if have_l else b
			have_l = true
		var width := maxf(rb.size.z if have_r else 0.0, lb.size.z if have_l else 0.0)
		if width <= 0.0001:
			width = maxf(rb.size.x if have_r else 0.0, lb.size.x if have_l else 0.0)
		var gap := maxf(0.0, pair_gap) * width
		var right_max_z := rb.position.z + rb.size.z if have_r else 0.0
		var offset_z := (right_max_z + gap) - (lb.position.z if have_l else 0.0)
		mi.mesh = null
		for rm in right_parts:
			var rn := MeshInstance3D.new()
			rn.name = "PairR%d" % mi.get_child_count()
			rn.mesh = rm
			mi.add_child(rn)
		for lm in left_parts:
			var ln := MeshInstance3D.new()
			ln.name = "PairL%d" % mi.get_child_count()
			ln.mesh = lm
			ln.position = Vector3(0.0, 0.0, offset_z)
			mi.add_child(ln)

static func _collect_mesh_nodes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		out.append(node as MeshInstance3D)
	for child in node.get_children():
		_collect_mesh_nodes(child, out)

## Builds one half of a surface (triangles whose centroid x is <0 or >=0), compacted
## to just its vertices. The left half is mirrored in x (and its winding flipped) so
## both halves extend toward +x.
static func _build_half(arrays: Array, ptype: int, left: bool) -> ArrayMesh:
	if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX] == null:
		return null
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var nverts := verts.size()
	var idx: PackedInt32Array
	if arrays[Mesh.ARRAY_INDEX] != null:
		idx = arrays[Mesh.ARRAY_INDEX]
	else:
		idx = PackedInt32Array()
		idx.resize(nverts)
		for i in nverts:
			idx[i] = i
	var old_to_new := PackedInt32Array()
	old_to_new.resize(nverts)
	old_to_new.fill(-1)
	var used := PackedInt32Array()
	var new_idx := PackedInt32Array()
	for t in range(0, idx.size() - 2, 3):
		var ia := idx[t]
		var ib := idx[t + 1]
		var ic := idx[t + 2]
		var cx := (verts[ia].x + verts[ib].x + verts[ic].x) / 3.0
		if (cx < 0.0) != left:
			continue
		for old in [ia, ib, ic]:
			if old_to_new[old] < 0:
				old_to_new[old] = used.size()
				used.append(old)
		if left:
			new_idx.append(old_to_new[ia])
			new_idx.append(old_to_new[ic])
			new_idx.append(old_to_new[ib])
		else:
			new_idx.append(old_to_new[ia])
			new_idx.append(old_to_new[ib])
			new_idx.append(old_to_new[ic])
	if used.is_empty():
		return null
	var out: Array = []
	out.resize(arrays.size())
	for ai in arrays.size():
		if ai == Mesh.ARRAY_INDEX:
			continue
		var src: Variant = arrays[ai]
		if src == null:
			continue
		if ai == Mesh.ARRAY_VERTEX:
			var vout := PackedVector3Array()
			vout.resize(used.size())
			for j in used.size():
				var v := verts[used[j]]
				vout[j] = Vector3(-v.x if left else v.x, v.y, v.z)
			out[ai] = vout
		elif ai == Mesh.ARRAY_NORMAL:
			var nsrc: PackedVector3Array = src
			var nout := PackedVector3Array()
			nout.resize(used.size())
			for j in used.size():
				var n := nsrc[used[j]]
				nout[j] = Vector3(-n.x if left else n.x, n.y, n.z)
			out[ai] = nout
		elif ai == Mesh.ARRAY_TANGENT:
			var tsrc: PackedFloat32Array = src
			var tout := PackedFloat32Array()
			tout.resize(used.size() * 4)
			for j in used.size():
				var base: int = used[j] * 4
				var ob: int = j * 4
				tout[ob] = -tsrc[base] if left else tsrc[base]
				tout[ob + 1] = tsrc[base + 1]
				tout[ob + 2] = tsrc[base + 2]
				tout[ob + 3] = -tsrc[base + 3] if left else tsrc[base + 3]
			out[ai] = tout
		else:
			var d: Variant = src.duplicate()
			d.resize(0)
			for old in used:
				d.append(src[old])
			out[ai] = d
	out[Mesh.ARRAY_INDEX] = new_idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(ptype, out)
	return m

## Splits every mesh surface into its own piece with a shared material for this
## model + tint + finish, so pickups of the same item share materials and each
## pickup can be highlighted without lighting its twins. Ground pieces cast no shadows.
static func _prepare_pieces(node: Node, item_id: String, model_key: String, item: Dictionary, meshes: Array[MeshInstance3D], counter: Array) -> void:
	for child in node.get_children():
		_prepare_pieces(child, item_id, model_key, item, meshes, counter)
	if node is MeshInstance3D and node.mesh:
		var mi := node as MeshInstance3D
		var original: Mesh = mi.mesh
		var node_key := int(counter[0])
		counter[0] = node_key + 1
		for i in original.get_surface_count():
			var piece := MeshInstance3D.new()
			piece.name = "Piece%d" % i
			var key := "%s|%d|%d" % [model_key, node_key, i]
			var single: ArrayMesh
			if _pieces.has(key):
				single = _pieces[key]
			else:
				single = ArrayMesh.new()
				single.add_surface_from_arrays(original.surface_get_primitive_type(i), original.surface_get_arrays(i))
				_pieces[key] = single
			piece.mesh = single
			var src_mat := original.surface_get_material(i)
			var part_key := node_key if model_key.begins_with(OWN_DIR) else 0
			var mat := _shared_material(src_mat, model_key, part_key, i, item_id, item)
			piece.material_override = mat
			piece.set_meta("base_mat", mat)
			piece.visibility_range_end = VIEW_RANGE
			piece.visibility_range_end_margin = VIEW_FADE
			piece.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			piece.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			piece.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			mi.add_child(piece)
			meshes.append(piece)
		mi.mesh = null

static func _shared_material(src: Material, model_key: String, part_key: int, surface: int, item_id: String, item: Dictionary) -> StandardMaterial3D:
	var e := entry(item_id)
	var key := "%s|%d|%d|%s|%s|%s|%s|%s" % [
		model_key, part_key, surface, str(e.get("tint", "")), str(e.get("metal", "")),
		str(e.get("rough", "")), str(e.get("glow", "")), str(item.get("look", {}).get("color", ""))]
	if _materials.has(key):
		return _materials[key]
	if model_key.begins_with(OWN_DIR):
		var own := _own_material(src, e)
		if own != null:
			_materials[key] = own
			return own
	var m: StandardMaterial3D
	if src is StandardMaterial3D:
		m = (src as StandardMaterial3D).duplicate() as StandardMaterial3D
	else:
		m = StandardMaterial3D.new()
	var tint_s := str(e.get("tint", ""))
	var tint := Color.WHITE
	if tint_s != "":
		tint = Color.html(tint_s)
		if model_key.contains("/outfits/") and m.albedo_texture is Texture2D:
			m.albedo_texture = _desaturated(m.albedo_texture as Texture2D)
		m.albedo_color = Color(tint.r, tint.g, tint.b, m.albedo_color.a)
	if e.has("metal"):
		m.metallic = float(e.get("metal"))
	if e.has("rough"):
		m.roughness = float(e.get("rough"))
	var glow: Variant = e.get("glow", null)
	if glow is String and str(glow) != "":
		m.emission_enabled = true
		m.emission = Color.html(str(glow))
		m.emission_energy_multiplier = 0.45
	elif (glow is float or glow is int) and float(glow) > 0.0:
		m.emission_enabled = true
		m.emission = tint if tint_s != "" else Color.html(str(item.get("look", {}).get("color", "#ffffff")))
		m.emission_energy_multiplier = minf(float(glow), 0.5)
	_materials[key] = m
	return m

static func _is_paper_material(mat_name: String) -> bool:
	return PAPER_MATS.has(mat_name)

## Stone tablet materials (note_tablet) dress as flat matte carved stone so the tablet
## never reads glossy/wet: roughness 0.92, specular 0.3, no roughness map or clearcoat.
## Colours follow the ruins' pale grey carved stone (SectTemple.STONE_TINT): pale granite
## face, slightly darker worn edge/stains and dark cut letters in the grooves.
const TABLET_GREY := BAKED_DIR + "stone_tablet_grey.png"
const TABLET_TINT := Color(0.59, 0.67, 0.87)
const TABLET_EDGE_TINT := Color(0.55, 0.63, 0.80)
const TABLET_STAIN_TINT := Color(0.57, 0.65, 0.84)
const TABLET_GROOVE_TINT := Color(0.38, 0.43, 0.56)
static var _tablet_greys: Dictionary = {}

static func _is_tablet_stone(mat_name: String) -> bool:
	return mat_name.begins_with("stone_tablet")

## Desaturated (greyscale) pale carved stone albedo for tablet surfaces, pre-baked by
## tools/bake_dress_textures.gd into assets/items/baked/stone_tablet_grey.png. Falls back to
## Materials' greyscale copy of the scan when the baked file is missing.
static func _tablet_grey_albedo(tex: Texture2D) -> Texture2D:
	if _tablet_greys.has("baked"):
		return _tablet_greys["baked"] as Texture2D
	if ResourceLoader.exists(TABLET_GREY):
		var baked := load(TABLET_GREY) as Texture2D
		if baked != null:
			_tablet_greys["baked"] = baked
			return baked
	if tex == null:
		return null
	var key := tex.resource_path if tex.resource_path != "" else str(tex.get_instance_id())
	if _tablet_greys.has(key):
		return _tablet_greys[key] as Texture2D
	var r := Materials._desaturate(tex)
	_tablet_greys[key] = r["tex"]
	return r["tex"] as Texture2D

static func _tablet_tint(mat_name: String) -> Color:
	if mat_name.begins_with("stone_tablet_groove"):
		return TABLET_GROOVE_TINT
	if mat_name.begins_with("stone_tablet_edge"):
		return TABLET_EDGE_TINT
	if mat_name.begins_with("stone_tablet_stain"):
		return TABLET_STAIN_TINT
	return TABLET_TINT

static func _matte_tablet(mat: StandardMaterial3D) -> void:
	if mat == null:
		return
	mat.albedo_color = _tablet_tint(mat.resource_name)
	mat.metallic = 0.0
	mat.roughness = 0.92
	mat.roughness_texture = null
	mat.metallic_specular = 0.3
	mat.clearcoat_enabled = false
	mat.rim_enabled = false

static func _load_paper() -> void:
	if _paper_loaded:
		return
	_paper_loaded = true
	if ResourceLoader.exists(PAPER_ALBEDO):
		_paper_albedo = load(PAPER_ALBEDO) as Texture2D
	if ResourceLoader.exists(PAPER_NORMAL):
		_paper_normal = load(PAPER_NORMAL) as Texture2D

## Baked aged-tan paper albedo + fibre normal on a note paper material (the scans are
## tiled in object space like the Materials library's own-model materials).
static func _apply_paper(mat: StandardMaterial3D, mat_name: String) -> void:
	if mat == null or not _is_paper_material(mat_name):
		return
	_load_paper()
	if _paper_albedo == null:
		return
	mat.albedo_texture = _paper_albedo
	mat.albedo_color = Color.WHITE
	mat.metallic = 0.0
	mat.metallic_texture = null
	mat.roughness = 0.94
	mat.roughness_texture = null
	mat.normal_enabled = _paper_normal != null
	mat.normal_texture = _paper_normal
	mat.normal_scale = 0.6
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = false
	mat.uv1_triplanar_sharpness = 4.0
	mat.uv1_scale = Vector3.ONE / PAPER_TILE
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.rim_enabled = false
	mat.clearcoat_enabled = false
	mat.detail_enabled = false
	mat.backlight_enabled = false
	mat.subsurf_scatter_enabled = false

## Dresses an own-model surface with the project material library by material name
## (leather_*, cloth_*, wood_*, stone_* -> Materials; bronze_*/iron_* -> the own rust
## metal below). Returns null for unmatched names or when the item entry overrides the
## finish (tint/metal/rough/glow), so notes, pills and entry-driven looks keep the
## original path. Always returns a StandardMaterial3D copy so Pickup.highlight works.
static func _own_material(src: Material, e: Dictionary) -> StandardMaterial3D:
	if src == null or not (src is BaseMaterial3D):
		return null
	if e.has("tint") or e.has("metal") or e.has("rough") or e.has("glow"):
		return null
	var bm := src as BaseMaterial3D
	var mat_name := bm.resource_name
	if mat_name == "" or Materials.is_unmatched(mat_name):
		return null
	var kind := Materials.kind_for(mat_name)
	var tint := bm.albedo_color
	if kind == "stone" and _is_tablet_stone(mat_name):
		kind = "stone_carved"
		tint = _tablet_tint(mat_name)
	if kind == "spirit_glow" and tint.v < 0.45:
		kind = "stone"
	if kind == "bronze" or kind == "iron":
		return _own_metal(kind, tint, mat_name)
	var lib := Materials.get_material(kind, tint, false, OWN_MAT_SCALE)
	if lib is BaseMaterial3D:
		var copy := _standard_copy(lib as BaseMaterial3D)
		copy.resource_name = mat_name
		if _is_paper_material(mat_name):
			_apply_paper(copy, mat_name)
			return copy
		if _is_tablet_stone(mat_name):
			_matte_tablet(copy)
			copy.albedo_texture = _tablet_grey_albedo(copy.albedo_texture)
			return copy
		if kind == "leather":
			# AMENDMENTS: pouches must read matte, never glossy like plastic.
			copy.roughness = maxf(0.9, copy.roughness)
			copy.roughness_texture = null
			copy.clearcoat_enabled = false
		return copy
	return null

## StandardMaterial3D with the same textures, colours and flags as a library material
## (works for both StandardMaterial3D and ORMMaterial3D library results).
static func _standard_copy(src: BaseMaterial3D) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = src.resource_name
	m.albedo_texture = src.albedo_texture
	m.albedo_color = src.albedo_color
	m.metallic = src.metallic
	m.roughness = src.roughness
	m.metallic_specular = src.metallic_specular
	m.roughness_texture = src.roughness_texture
	m.roughness_texture_channel = src.roughness_texture_channel
	m.normal_enabled = src.normal_enabled
	m.normal_texture = src.normal_texture
	m.normal_scale = src.normal_scale
	m.uv1_triplanar = src.uv1_triplanar
	m.uv1_world_triplanar = src.uv1_world_triplanar
	m.uv1_triplanar_sharpness = src.uv1_triplanar_sharpness
	m.uv1_scale = src.uv1_scale
	m.texture_filter = src.texture_filter
	m.rim_enabled = src.rim_enabled
	m.rim = src.rim
	m.rim_tint = src.rim_tint
	m.clearcoat_enabled = src.clearcoat_enabled
	m.clearcoat = src.clearcoat
	m.clearcoat_roughness = src.clearcoat_roughness
	m.emission_enabled = src.emission_enabled
	m.emission = src.emission
	m.emission_energy_multiplier = src.emission_energy_multiplier
	m.detail_enabled = src.detail_enabled
	m.detail_albedo = src.detail_albedo
	m.detail_blend_mode = src.detail_blend_mode
	m.detail_uv_layer = src.detail_uv_layer
	m.backlight_enabled = src.backlight_enabled
	m.backlight = src.backlight
	m.subsurf_scatter_enabled = src.subsurf_scatter_enabled
	m.subsurf_scatter_strength = src.subsurf_scatter_strength
	return m

## Own bronze/iron: rusty_metal_02 albedo mean-matched to the tint (warm gold for bronze,
## neutral grey for iron), normal map at low strength (the scan is pitted steel plate, not
## a tread pattern), metallic 1. Fine noise fallback if the CC0 scan is not fetched.
static func _own_metal(kind: String, tint: Color, mat_name: String) -> StandardMaterial3D:
	var key := "%s|%.4f,%.4f,%.4f|%s" % [kind, tint.r, tint.g, tint.b, mat_name]
	if _own_metals.has(key):
		return _own_metals[key]
	var tint_lin := tint.srgb_to_linear()
	var target := 0.2126 * tint_lin.r + 0.7152 * tint_lin.g + 0.0722 * tint_lin.b
	var eff := Color(tint_lin.r, tint_lin.g, tint_lin.b)
	if kind == "bronze":
		eff = Color(tint_lin.r * 1.0, tint_lin.g * 0.62, tint_lin.b * 0.28)
		var wl := 0.2126 * eff.r + 0.7152 * eff.g + 0.0722 * eff.b
		if wl > 0.0001:
			var k := target / wl
			eff = Color(eff.r * k, eff.g * k, eff.b * k)
	else:
		eff = Color(target, target, target)
	var m := StandardMaterial3D.new()
	m.resource_name = mat_name
	m.metallic = 1.0
	m.roughness = 0.52 if kind == "iron" else 0.46
	var grey := _rust_albedo()
	if grey.is_empty():
		var noise := _fine_noise_texture()
		if noise != null:
			m.albedo_texture = noise
		m.albedo_color = Color(_srgb(eff.r / 0.5), _srgb(eff.g / 0.5), _srgb(eff.b / 0.5))
	else:
		var mean: Color = grey.mean
		m.albedo_texture = grey.tex
		m.albedo_color = Color(
			_srgb(eff.r / maxf(mean.r, 0.001)),
			_srgb(eff.g / maxf(mean.g, 0.001)),
			_srgb(eff.b / maxf(mean.b, 0.001)))
	var nor := _load_rust("nor_gl")
	if nor != null:
		m.normal_enabled = true
		m.normal_texture = nor
		m.normal_scale = 0.35
	m.uv1_triplanar = true
	m.uv1_world_triplanar = false
	m.uv1_triplanar_sharpness = 4.0
	m.uv1_scale = Vector3.ONE * (OWN_MAT_SCALE / 0.45)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_own_metals[key] = m
	return m

static func _load_rust(which: String) -> Texture2D:
	var path := RUSTY_TEX % which
	if not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D

static func _baked_meta_dict() -> Dictionary:
	if not _baked_meta_loaded:
		_baked_meta_loaded = true
		if FileAccess.file_exists(BAKED_META):
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(BAKED_META))
			if parsed is Dictionary:
				_baked_meta = parsed
	return _baked_meta

## Desaturated greyscale copy of the rust scan albedo plus its linear mean luminance,
## baked by tools/bake_dress_textures.gd into assets/items/baked/rust_albedo.png (+ mean in
## meta.json), so the tint's mean colour is kept when multiplied in. Returns {} when missing.
static func _rust_albedo() -> Dictionary:
	var path := BAKED_DIR + "rust_albedo.png"
	if not ResourceLoader.exists(path):
		return {}
	var tex := load(path) as Texture2D
	if tex == null:
		return {}
	var mean_l := float(_baked_meta_dict().get("rust_albedo_mean", 0.5))
	return {"tex": tex, "mean": Color(mean_l, mean_l, mean_l)}

static func _srgb(v: float) -> float:
	if v <= 0.0:
		return 0.0
	if v <= 0.0031308:
		return v * 12.92
	return 1.055 * pow(v, 1.0 / 2.4) - 0.055

## Fine grey noise (mean 0.5) used when the rusty_metal_02 scan is not fetched; baked into
## assets/items/baked/fine_noise.png.
static func _fine_noise_texture() -> Texture2D:
	if _fine_noise != null:
		return _fine_noise
	var path := BAKED_DIR + "fine_noise.png"
	if ResourceLoader.exists(path):
		_fine_noise = load(path) as Texture2D
	return _fine_noise

static func _mesh_aabb(mesh: Mesh) -> AABB:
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

## Grayscale copy of an outfit's albedo texture, cached and shared, so tint colours read clearly.
static func _desaturated(tex: Texture2D) -> Texture2D:
	var key := tex.resource_path if tex.resource_path != "" else str(tex.get_instance_id())
	if _gray_textures.has(key):
		return _gray_textures[key]
	var img := tex.get_image()
	if img == null:
		return tex
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			var g := clampf(0.18 + l * 1.6, 0.0, 1.0)
			img.set_pixel(x, y, Color(g, g, g, c.a))
	var out := ImageTexture.create_from_image(img)
	_gray_textures[key] = out
	return out

## AABB of a node subtree in the coordinate space of the caller (includes node.transform).
static func _aabb(node: Node3D, xf := Transform3D.IDENTITY) -> AABB:
	var t := xf * node.transform
	var result := AABB()
	var have := false
	if node is MeshInstance3D and (node as MeshInstance3D).mesh:
		result = t * _mesh_aabb((node as MeshInstance3D).mesh)
		have = true
	for child in node.get_children():
		if child is Node3D:
			var box := _aabb(child, t)
			if box.size != Vector3.ZERO:
				result = result.merge(box) if have else box
				have = true
	return result
