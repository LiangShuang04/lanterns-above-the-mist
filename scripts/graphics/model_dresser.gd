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
const RobeDyes = preload("res://scripts/character/robe_dyes.gd")
## Render layer reserved for the player's visual meshes: only the camera-side fill light
## uses it, so the world stays untouched.
const PLAYER_VISUAL_LAYER := 1 << 4
const FILL_NAME := "PlayerFillLight"
const LANTERN_NAME := "PlayerLanternLight"
const LANTERN_COLOR := Color(1.0, 0.80, 0.55)
const LANTERN_RANGE := 5.5
const LANTERN_NIGHT_ENERGY := 1.7
const LANTERN_DAY_ENERGY := 0.08
## Surfaces the player script weaves with its own normal-map overlay (keeps the raw
## albedo tint, so the dye is applied on top of that exact tint).
const PLAYER_WEAVE := ["coat", "trousers", "scarf", "wrap", "canvas", "bedroll"]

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
	if _is_player_root(root):
		_prep_player_visual(root)
	var changed := _dress_meshes(meshes, root)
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

func _dress_meshes(meshes: Array, root: Node = null) -> int:
	var changed := 0
	var player_root := root != null and _is_player_root(root)
	var player_overrides := _player_material_overrides(root) if player_root else {}
	var dyed_touched := false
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
			if player_root and base_mat != null:
				var base_name := String(base_mat.resource_name)
				if RobeDyes.role_for_material(base_name) != "":
					# A dyed robe surface: decide from the MESH material, never from the dye
					# override (a duplicate of an older dressed material), then re-dye below.
					if ov is ShaderMaterial or (ov is BaseMaterial3D and _name_is_effect(ov.resource_name)):
						continue
					if ov != null and not ov.get_meta_list().is_empty():
						continue
					if _is_protected(base_mat, null, base_mat):
						continue
					var mesh_tint := Color(1, 1, 1)
					if base_mat is BaseMaterial3D:
						mesh_tint = (base_mat as BaseMaterial3D).albedo_color
					var mesh_kind := _kind_for_surface(base_mat, base_name, mesh_tint)
					if not player_overrides.is_empty():
						var lname := base_name.to_lower()
						for key in player_overrides:
							if String(key).to_lower() in lname:
								mesh_kind = String(player_overrides[key])
								if mesh_kind == "spirit_glow" and mesh_tint.v < 0.45:
									mesh_kind = "stone"
								elif mesh_kind == "cloth" and mesh_tint.s < 0.25 and mesh_tint.v < 0.3:
									mesh_kind = "stone"
								break
					var mesh_skinned := _surface_is_skinned(mi, mesh, i)
					var mesh_mat: Material
					if base_name.to_lower() in PLAYER_WEAVE:
						mesh_mat = _owner_material(mesh_kind, mesh_tint, mesh_skinned)
					else:
						mesh_mat = _material(mesh_kind, mesh_tint, mesh_skinned)
					mi.set_surface_override_material(i, mesh_mat)
					changed += 1
					dyed_touched = true
					continue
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
	if dyed_touched:
		_reapply_robe(root)
	return changed

func _is_player_root(root: Node) -> bool:
	if root == null or not is_instance_valid(root):
		return false
	if root == _player or (root is Node3D and (root as Node3D).is_in_group("player")):
		return true
	if root.has_method("_apply_robe") or root.has_method("refresh_robe"):
		return true
	return root.name == &"Player" and root.get_parent() == _world

func _player_material_overrides(root: Node) -> Dictionary:
	if root == null or not is_instance_valid(root):
		return {}
	var script: Script = root.get_script() as Script
	if script == null:
		return {}
	var map := script.get_script_constant_map()
	var overrides: Variant = map.get("PLAYER_MATERIALS")
	return overrides if overrides is Dictionary else {}

func _reapply_robe(root: Node) -> void:
	if root == null or not is_instance_valid(root):
		return
	if root.has_method("refresh_robe"):
		root.call("refresh_robe")
		return
	if root.has_method("_apply_robe") and root.has_method("robe_id"):
		var cache: Variant = root.get("_robe_base")
		if cache is Dictionary:
			(cache as Dictionary).clear()
		root.call("_apply_robe", str(root.call("robe_id")))

func _prep_player_visual(root: Node) -> void:
	for m in root.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi != null:
			mi.layers |= PLAYER_VISUAL_LAYER
	_ensure_fill_light(root)
	_ensure_lantern_light(root)

func _ensure_fill_light(root: Node) -> void:
	if root == null or not is_instance_valid(root):
		return
	if root.find_child(FILL_NAME, true, false) != null:
		return
	var rig := root.get_node_or_null("CameraRig") as Node3D
	var host: Node3D = rig if rig != null else (root as Node3D)
	if host == null:
		return
	var light := OmniLight3D.new()
	light.name = FILL_NAME
	light.light_color = Color(1.0, 0.96, 0.9)
	light.light_energy = 1.3
	light.light_specular = 0.25
	light.omni_range = 7.0
	light.omni_attenuation = 1.2
	light.shadow_enabled = false
	light.light_cull_mask = PLAYER_VISUAL_LAYER
	light.position = Vector3(0.0, 0.3, 3.2) if rig != null else Vector3(0.0, 1.4, -1.5)
	host.add_child(light)

func _ensure_lantern_light(root: Node) -> void:
	if root == null or not is_instance_valid(root):
		return
	if root.find_child(LANTERN_NAME, true, false) != null:
		return
	var light := OmniLight3D.new()
	light.name = LANTERN_NAME
	light.light_color = LANTERN_COLOR
	light.light_energy = LANTERN_DAY_ENERGY
	light.light_specular = 0.2
	light.omni_range = LANTERN_RANGE
	light.omni_attenuation = 1.35
	light.shadow_enabled = false
	light.position = Vector3(0.45, 1.15, 0.2)
	root.add_child(light)
	var dn := _day_night()
	if dn != null and dn.has_signal("hour_changed"):
		var cb := Callable(self, "_on_hour_changed")
		if not dn.is_connected("hour_changed", cb):
			dn.connect("hour_changed", cb)
	_sync_night_lights()

func _on_hour_changed(_hour: float) -> void:
	_sync_night_lights()

func _day_night() -> Node:
	if _world == null or not is_instance_valid(_world):
		return null
	return _world.get_node_or_null("DayNight")

func _sync_night_lights() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var dn := _day_night()
	var night := 0.0
	if dn != null and dn.has_method("_night_factor"):
		night = clampf(float(dn.call("_night_factor")), 0.0, 1.0)
	var lantern := _player.find_child(LANTERN_NAME, true, false) as OmniLight3D
	if lantern != null:
		lantern.light_energy = lerpf(LANTERN_DAY_ENERGY, LANTERN_NIGHT_ENERGY, night)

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
