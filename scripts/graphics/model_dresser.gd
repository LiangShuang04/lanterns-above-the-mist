class_name ModelDresser
extends Node
## Dresses the player model and every enemy / NPC as it enters the world with the shared
## PBR material library (Materials.get_material, object-space triplanar, tint kept).
## Targets are dressed once each after their model exists; surfaces owned by another
## system (material_override, shader/emissive/transparent overrides, FX glows) are skipped.
## Work happens on node_added and deferred scans only: no per-frame cost.

const META_DONE := "model_dresser_done"
const META_COUNT := "model_dresser_surfaces"
const META_QUEUED := "model_dresser_queued"
const META_TRIES := "model_dresser_tries"
const RETRY_LIMIT := 12

static var _skinned_cache: Dictionary = {}

var _world: Node3D
var _player: Node3D
var _queue: Array = []
var _queue_armed := false
var dressed_roots := 0
var dressed_surfaces := 0

static func install(world: Node3D) -> Node:
	if world == null:
		return null
	var old := world.get_node_or_null("ModelDresser")
	if old is ModelDresser:
		return old
	if old:
		world.remove_child(old)
		old.queue_free()
	var d := ModelDresser.new()
	d.name = "ModelDresser"
	world.add_child(d)
	return d

func _ready() -> void:
	_world = get_parent() as Node3D
	if _world == null:
		return
	_player = _world.get_node_or_null("Player") as Node3D
	var tree := get_tree()
	if tree != null:
		tree.node_added.connect(_on_node_added)
	call_deferred("_scan_world")

func _scan_world() -> void:
	if not is_instance_valid(_world):
		return
	if _player == null or not is_instance_valid(_player):
		_player = _world.get_node_or_null("Player") as Node3D
	if _player != null:
		_request(_player)
	var tree := get_tree()
	if tree == null:
		return
	for group in ["enemy", "npc", "NPC", "player"]:
		for n in tree.get_nodes_in_group(group):
			if is_instance_valid(n) and n is Node3D and _world == n:
				continue
			if is_instance_valid(n) and n is Node3D and _world.is_ancestor_of(n):
				_request(n)

func _on_node_added(n: Node) -> void:
	if _world == null or not is_instance_valid(_world):
		return
	if not (n is Node3D) or not _world.is_ancestor_of(n):
		return
	if n.has_meta(META_QUEUED):
		return
	n.set_meta(META_QUEUED, true)
	_enqueue("added", n)

func _enqueue(kind: String, node: Node) -> void:
	if not is_instance_valid(node):
		return
	_queue.append([kind, node])
	if not _queue_armed:
		_queue_armed = true
		call_deferred("_drain_queue")

func _drain_queue() -> void:
	_queue_armed = false
	var batch := _queue
	_queue = []
	for item in batch:
		var node: Variant = item[1]
		if not is_instance_valid(node):
			continue
		if str(item[0]) == "added":
			_resolve_added(node)
		else:
			_process_root(node)
	if not _queue.is_empty() and not _queue_armed:
		_queue_armed = true
		call_deferred("_drain_queue")

func _resolve_added(n: Node) -> void:
	if not is_instance_valid(n):
		return
	if n.has_meta(META_QUEUED):
		n.remove_meta(META_QUEUED)
	var target := _find_target(n)
	if target != null:
		_request(target)

func _find_target(n: Node) -> Node:
	var c := n
	while c != null:
		if _is_target(c):
			return c
		if c == _world:
			break
		c = c.get_parent()
	return null

func _is_target(c: Node) -> bool:
	if not (c is Node3D):
		return false
	if c.is_in_group("enemy") or c.is_in_group("npc") or c.is_in_group("NPC") or c.is_in_group("player"):
		return true
	if c == _player:
		return true
	if c.name == &"Player" and c.get_parent() == _world:
		return true
	return false

func _request(root: Node) -> void:
	if root == null or not is_instance_valid(root) or root.has_meta(META_DONE):
		return
	if root.has_meta(META_QUEUED):
		return
	root.set_meta(META_QUEUED, true)
	_enqueue("root", root)

func _process_root(root: Node) -> void:
	if not is_instance_valid(root):
		return
	if root.has_meta(META_QUEUED):
		root.remove_meta(META_QUEUED)
	if root.has_meta(META_DONE):
		return
	if not is_instance_valid(_world) or not _is_target(root):
		return
	var meshes := _collect_meshes(root)
	if meshes.is_empty():
		var tries := int(root.get_meta(META_TRIES, 0))
		if tries < RETRY_LIMIT:
			root.set_meta(META_TRIES, tries + 1)
			root.set_meta(META_QUEUED, true)
			_enqueue("root", root)
		return
	if root.has_meta(META_TRIES):
		root.remove_meta(META_TRIES)
	var changed := _dress_meshes(meshes)
	root.set_meta(META_DONE, true)
	root.set_meta(META_COUNT, changed)
	dressed_roots += 1
	dressed_surfaces += changed

func _collect_meshes(root: Node) -> Array:
	var meshes: Array = []
	if root is MeshInstance3D:
		meshes.append(root)
	for m in root.find_children("*", "MeshInstance3D", true, false):
		meshes.append(m)
	return meshes

func _dress_meshes(meshes: Array) -> int:
	var changed := 0
	for entry in meshes:
		var mi := entry as MeshInstance3D
		if mi == null or not is_instance_valid(mi):
			continue
		var mesh: Mesh = mi.mesh
		if mesh == null:
			continue
		if mi.material_override != null:
			continue
		for i in range(mesh.get_surface_count()):
			var base_mat := mesh.surface_get_material(i)
			var ov := mi.get_surface_override_material(i)
			var src: Material = ov if ov != null else base_mat
			if src == null:
				src = mi.get_active_material(i)
			if _is_protected(base_mat, ov, src):
				continue
			var src_name := ""
			var tint := Color(1, 1, 1)
			if src != null:
				src_name = src.resource_name
				if src is BaseMaterial3D:
					tint = (src as BaseMaterial3D).albedo_color
			var kind := _kind_for_surface(src, src_name, tint)
			var skinned := _surface_is_skinned(mi, mesh, i)
			var mat: Material
			if ov is BaseMaterial3D:
				# Owner-tinted override (e.g. an NPC's robe colour): dress it but keep the
				# owner's exact albedo colour instead of the mean-corrected library albedo.
				mat = _owner_material(kind, tint, skinned)
			else:
				mat = _material(kind, tint, skinned)
			mi.set_surface_override_material(i, mat)
			changed += 1
	return changed

func _is_protected(base_mat: Material, ov: Material, src: Material) -> bool:
	if ov != null:
		if ov is ShaderMaterial:
			return true
		if _is_library_material(ov):
			return true
		if not ov.get_meta_list().is_empty():
			return true
		if _name_is_effect(ov.resource_name):
			return true
		if ov is BaseMaterial3D and (ov as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			return true
	for m in [base_mat, src]:
		if m == null:
			continue
		if m is ShaderMaterial:
			return true
		if _name_is_effect(m.resource_name):
			return true
		if m is BaseMaterial3D and (m as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			return true
	return false

static func _is_library_material(m: Material) -> bool:
	if not (m is BaseMaterial3D):
		return false
	if (m as BaseMaterial3D).albedo_texture == null:
		return false
	var n := String(m.resource_name)
	if n == "":
		return false
	for kind in Materials.KINDS:
		if n.begins_with(String(kind) + "_"):
			return true
	return n.ends_with("_skinned")

func _name_is_effect(material_name: String) -> bool:
	return material_name.to_lower().begins_with("emit_") or "_emit_" in material_name.to_lower()

func _kind_for_surface(src: Material, src_name: String, tint: Color) -> String:
	var kind := Materials.kind_for(src_name)
	var matched := not Materials.is_unmatched(src_name)
	var emissive := false
	if src is BaseMaterial3D:
		var bm := src as BaseMaterial3D
		emissive = bm.emission_enabled and bm.emission_energy_multiplier > 0.02 and bm.emission != Color(0, 0, 0)
	if emissive and kind != "spirit_glow" and kind != "glass":
		kind = "spirit_glow"
	if kind == "spirit_glow" and tint.v < 0.45:
		kind = "stone"
	elif kind == "cloth" and not matched and tint.s < 0.25 and tint.v < 0.3:
		kind = "stone"
	return kind

func _surface_is_skinned(mi: MeshInstance3D, mesh: Mesh, surface: int) -> bool:
	if mi.skin != null:
		return true
	if mesh is ArrayMesh:
		var fmt := (mesh as ArrayMesh).surface_get_format(surface)
		if fmt & Mesh.ARRAY_FORMAT_BONES:
			return true
	return false

static func _material(kind: String, tint: Color, skinned: bool) -> Material:
	var base := Materials.get_material(kind, tint, false, 1.0)
	if not skinned:
		return base
	var key := "%s|%.4f,%.4f,%.4f,%.4f" % [kind, tint.r, tint.g, tint.b, tint.a]
	if _skinned_cache.has(key):
		return _skinned_cache[key]
	var m := base.duplicate() as BaseMaterial3D
	if m == null:
		return base
	m.normal_scale *= 0.55
	m.resource_name = String(base.resource_name) + "_skinned"
	_skinned_cache[key] = m
	return m

static func _owner_material(kind: String, tint: Color, skinned: bool) -> Material:
	var key := "owner|%s|%.4f,%.4f,%.4f,%.4f|%s" % [kind, tint.r, tint.g, tint.b, tint.a, skinned]
	if _skinned_cache.has(key):
		return _skinned_cache[key]
	var base := Materials.get_material(kind, tint, false, 1.0) as BaseMaterial3D
	if base == null:
		return Materials.get_material(kind, tint, false, 1.0)
	var m := base.duplicate() as BaseMaterial3D
	if m == null:
		return base
	m.albedo_color = tint
	if skinned:
		m.normal_scale *= 0.55
	m.resource_name = String(base.resource_name) + ("_owner_skinned" if skinned else "_owner")
	_skinned_cache[key] = m
	return m

static func clear_caches() -> void:
	_skinned_cache.clear()
