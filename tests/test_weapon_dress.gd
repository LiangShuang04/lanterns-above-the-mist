extends SceneTree
## tests/test_weapon_dress.gd — checks scripts/weapon_dress.gd.
## Run: godot --headless --path . --script res://tests/test_weapon_dress.gd

const ALLOWED := ["steel", "bronze", "gold", "jade", "lacquer", "silk", "spirit"]
const METALS := ["steel", "bronze", "gold"]
const RAPIER := "weapon_rusty_rapier"
const AXE := "weapon_radiator_axe"

var failures := 0
var _tex_means: Dictionary = {}

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("test_weapon_dress timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _weapon_paths() -> Array[String]:
	var out: Array[String] = []
	for f in DirAccess.get_files_at("res://assets/models"):
		if f.begins_with("weapon_") and f.ends_with(".glb"):
			out.append("res://assets/models/" + f)
	out.sort()
	return out

func _load_model(path: String) -> Node3D:
	var packed := load(path) as PackedScene
	if packed == null:
		return null
	return packed.instantiate() as Node3D

func _mesh_nodes(root: Node3D) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if root is MeshInstance3D:
		out.append(root as MeshInstance3D)
	for raw in root.find_children("*", "MeshInstance3D", true, false):
		out.append(raw as MeshInstance3D)
	return out

func _base_materials(root: Node3D) -> Array[Material]:
	var out: Array[Material] = []
	for mi in _mesh_nodes(root):
		if mi.mesh == null:
			continue
		for i in range(mi.mesh.get_surface_count()):
			out.append(mi.mesh.surface_get_material(i))
	return out

func _active_materials(root: Node3D) -> Array[Material]:
	var out: Array[Material] = []
	for mi in _mesh_nodes(root):
		if mi.mesh == null:
			continue
		for i in range(mi.mesh.get_surface_count()):
			out.append(mi.get_active_material(i))
	return out

func _ids(materials: Array[Material]) -> Array[int]:
	var out: Array[int] = []
	for m in materials:
		out.append(m.get_instance_id() if m != null else 0)
	return out

func _prefix(name: String) -> String:
	var lower := name.to_lower()
	var cut := lower.find("_")
	return lower if cut < 0 else lower.substr(0, cut)

func _luma3(c: Vector3) -> float:
	return 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z

func _tex_mean_linear(tex: Texture2D) -> Vector3:
	if tex == null:
		return Vector3.INF
	var id := tex.get_instance_id()
	if _tex_means.has(id):
		return _tex_means[id] as Vector3
	var img := tex.get_image()
	if img == null or img.is_empty():
		_tex_means[id] = Vector3.INF
		return Vector3.INF
	if img.is_compressed():
		img.decompress()
	img.resize(8, 8, Image.INTERPOLATE_BILINEAR)
	var sum := Vector3.ZERO
	for y in range(8):
		for x in range(8):
			var c := img.get_pixel(x, y).srgb_to_linear()
			sum += Vector3(c.r, c.g, c.b)
	sum /= 64.0
	_tex_means[id] = sum
	return sum

func _tex_luma_range(tex: Texture2D) -> float:
	if tex == null:
		return 0.0
	var img := tex.get_image()
	if img == null or img.is_empty():
		return 0.0
	if img.is_compressed():
		img.decompress()
	img.resize(16, 16, Image.INTERPOLATE_BILINEAR)
	var lo := 1.0e9
	var hi := -1.0e9
	for y in range(16):
		for x in range(16):
			var c := img.get_pixel(x, y)
			var l := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
			lo = minf(lo, l)
			hi = maxf(hi, l)
	return hi - lo

func _mat_mean_linear(mat: BaseMaterial3D) -> Vector3:
	if mat == null or mat.albedo_texture == null:
		return Vector3.INF
	var tm := _tex_mean_linear(mat.albedo_texture)
	if tm == Vector3.INF:
		return Vector3.INF
	var ac := mat.albedo_color.srgb_to_linear()
	return Vector3(tm.x * ac.r, tm.y * ac.g, tm.z * ac.b)

func _surfaces_ok(prefixes: Array[String], originals: Array[Material], active: Array[Material]) -> Array[String]:
	var issues: Array[String] = []
	for k in range(prefixes.size()):
		var prefix := prefixes[k]
		var orig := originals[k] as BaseMaterial3D
		var mat := active[k] as BaseMaterial3D
		var name := str(orig.resource_name) if orig != null else "?"
		if mat == null:
			issues.append("%s: no material" % name)
			continue
		if not mat.has_meta(WeaponDress.META):
			issues.append("%s: not marked %s" % [name, WeaponDress.META])
		if prefix == "spirit":
			if not mat.emission_enabled:
				issues.append("%s: spirit lost its glow" % name)
			elif orig != null:
				if mat.emission != orig.emission or mat.emission_energy_multiplier != orig.emission_energy_multiplier:
					issues.append("%s: spirit emission changed" % name)
		else:
			if mat.albedo_texture == null:
				issues.append("%s: no albedo texture" % name)
			if prefix in METALS:
				if mat.metallic < 0.5:
					issues.append("%s: metal is not metallic (%.2f)" % [name, mat.metallic])
				if not mat.uv1_triplanar:
					issues.append("%s: metal not triplanar" % name)
				if mat.albedo_color.r > 1.001 or mat.albedo_color.g > 1.001 or mat.albedo_color.b > 1.001:
					issues.append("%s: metal albedo gain over 1 (%.2f, %.2f, %.2f)" % [name, mat.albedo_color.r, mat.albedo_color.g, mat.albedo_color.b])
				if mat.normal_scale > 0.35:
					issues.append("%s: metal normal too strong (%.2f)" % [name, mat.normal_scale])
				if orig != null:
					var lib_kind := str(WeaponDress.METAL_KINDS[prefix])
					var lib_tile := float((Materials.KINDS[lib_kind] as Dictionary).get("tile", 0.5))
					var lib := Materials.get_material(lib_kind, Color(1, 1, 1), false, lib_tile / WeaponDress.METAL_TILE_M) as BaseMaterial3D
					if lib == null:
						issues.append("%s: Materials has no %s" % [name, lib_kind])
					else:
						if lib.has_meta(WeaponDress.META):
							issues.append("%s: shared Materials %s instance mutated" % [name, lib_kind])
						if lib.normal_texture != null and (not mat.normal_enabled or mat.normal_texture == null or mat.normal_texture.get_instance_id() != lib.normal_texture.get_instance_id()):
							issues.append("%s: metal normal is not the Materials %s normal" % [name, lib_kind])
				if prefix == "steel":
					if not mat.rim_enabled:
						issues.append("%s: steel has no brighter ground-edge rim" % name)
					if not mat.detail_enabled or mat.detail_albedo == null or mat.detail_normal == null:
						issues.append("%s: steel has no hammer/fold mark detail maps" % name)
					elif mat.detail_blend_mode != BaseMaterial3D.BLEND_MODE_MUL or mat.detail_uv_layer != BaseMaterial3D.DETAIL_UV_1:
						issues.append("%s: steel fold marks not blended as a detail layer" % name)
					elif _tex_luma_range(mat.detail_albedo) > 0.15:
						issues.append("%s: steel fold marks too strong (%.3f)" % [name, _tex_luma_range(mat.detail_albedo)])
			if orig != null:
				var target := orig.albedo_color.srgb_to_linear()
				var got := _mat_mean_linear(mat)
				if got != Vector3.INF:
					if prefix in METALS:
						# per-channel: dressed metal must keep the undressed colour (no hue shift)
						var bad := ""
						var tol := 0.15
						if absf(got.x - target.r) > maxf(0.015, tol * target.r) or absf(got.y - target.g) > maxf(0.015, tol * target.g) or absf(got.z - target.b) > maxf(0.015, tol * target.b):
							bad = " (target %.3f,%.3f,%.3f got %.3f,%.3f,%.3f)" % [target.r, target.g, target.b, got.x, got.y, got.z]
						if bad != "":
							issues.append("%s: metal colour not kept%s" % [name, bad])
					else:
						var tol := maxf(0.05, 0.4 * _luma3(Vector3(target.r, target.g, target.b)))
						if absf(_luma3(got) - _luma3(Vector3(target.r, target.g, target.b))) > tol:
							issues.append("%s: tint not kept (orig luma %.3f, got %.3f)" % [name, _luma3(Vector3(target.r, target.g, target.b)), _luma3(got)])
		# resource name keeps its original surface prefix (weapon tools read it)
		if _prefix(mat.resource_name) != prefix:
			issues.append("%s: dressed resource_name prefix '%s'" % [name, _prefix(mat.resource_name)])
	return issues

func _check_weapon(path: String) -> void:
	var label := path.get_file().get_basename()
	var a := _load_model(path)
	if a == null:
		check(false, "%s: loads" % label)
		return
	var originals := _base_materials(a)
	var names: Array[String] = []
	var prefixes: Array[String] = []
	var bad_prefix: Array[String] = []
	for raw in originals:
		var m := raw as BaseMaterial3D
		var n := str(m.resource_name) if m != null else ""
		names.append(n)
		var p := _prefix(n)
		prefixes.append(p)
		if not (p in ALLOWED):
			bad_prefix.append(n)
	WeaponDress.dress_weapon(a)
	var active := _active_materials(a)
	var issues := _surfaces_ok(prefixes, originals, active)
	if not bad_prefix.is_empty():
		issues.append("unknown material prefix(es): %s" % [bad_prefix])
	var ids_first := _ids(active)
	# idempotence: a second call changes nothing
	WeaponDress.dress_weapon(a)
	var active_again := _active_materials(a)
	var ids_again := _ids(active_again)
	if ids_again != ids_first:
		issues.append("second call changed materials")
	else:
		for k in range(active.size()):
			var m1 := active[k] as BaseMaterial3D
			var m2 := active_again[k] as BaseMaterial3D
			if m1 != null and m2 != null and (m1.albedo_color != m2.albedo_color or m1.roughness != m2.roughness or m1.metallic != m2.metallic):
				issues.append("second call changed material properties")
				break
	# sharing: a second copy of the weapon uses the same material instances
	var b := _load_model(path)
	WeaponDress.dress_weapon(b)
	var ids_b := _ids(_active_materials(b))
	if ids_b != ids_first:
		issues.append("two copies do not share material instances")
	var spirit_count := 0
	var textured_count := 0
	for k in range(prefixes.size()):
		if prefixes[k] == "spirit":
			spirit_count += 1
		else:
			textured_count += 1
	if spirit_count == 0:
		issues.append("no spirit glow surface")
	if textured_count == 0:
		issues.append("no textured surface")
	var ok := issues.is_empty()
	check(ok, "%s: %d surfaces (%d textured, %d glowing), tint kept, shared, idempotent%s" % [label, prefixes.size(), textured_count, spirit_count, "" if ok else " -> " + "; ".join(issues)])
	a.free()
	b.free()

func _check_material_override() -> void:
	for lbl in [RAPIER, AXE]:
		var path := "res://assets/models/%s.glb" % lbl
		# reference: normally dressed model
		var ref := _load_model(path)
		WeaponDress.dress_weapon(ref)
		var ref_by_name := {}
		for m in _active_materials(ref):
			if m != null:
				ref_by_name[str(m.resource_name) + "|%.4f,%.4f,%.4f" % [(m as BaseMaterial3D).albedo_color.r, (m as BaseMaterial3D).albedo_color.g, (m as BaseMaterial3D).albedo_color.b]] = m.get_instance_id()
		# pickup-style copy: every surface is a piece with material_override (a duplicate of the mesh material)
		var source := _load_model(path)
		var holder := Node3D.new()
		root.add_child(holder)
		var pieces: Array[MeshInstance3D] = []
		for raw in source.find_children("*", "MeshInstance3D", true, false):
			var mi := raw as MeshInstance3D
			if mi.mesh == null:
				continue
			var original := mi.mesh
			for i in range(original.get_surface_count()):
				var piece := MeshInstance3D.new()
				var single := ArrayMesh.new()
				single.add_surface_from_arrays(original.surface_get_primitive_type(i), original.surface_get_arrays(i))
				piece.mesh = single
				var src_mat := original.surface_get_material(i) as StandardMaterial3D
				piece.material_override = src_mat.duplicate() if src_mat != null else StandardMaterial3D.new()
				mi.add_child(piece)
				pieces.append(piece)
			mi.mesh = null
		holder.add_child(source)
		WeaponDress.dress_weapon(holder)
		var issues: Array[String] = []
		var ids_first: Array[int] = []
		for piece in pieces:
			var mat := piece.material_override as BaseMaterial3D
			if mat == null or not mat.has_meta(WeaponDress.META):
				issues.append("%s: piece not dressed" % str(mat.resource_name if mat != null else "null"))
				continue
			var prefix := str(mat.get_meta(WeaponDress.META))
			if prefix == "spirit":
				if not mat.emission_enabled:
					issues.append("%s: spirit glow lost in override" % mat.resource_name)
			elif mat.albedo_texture == null:
				issues.append("%s: override surface not textured" % mat.resource_name)
			var key := str(mat.resource_name) + "|%.4f,%.4f,%.4f" % [mat.albedo_color.r, mat.albedo_color.g, mat.albedo_color.b]
			if not ref_by_name.has(key):
				issues.append("%s: no matching mesh-path material" % mat.resource_name)
			elif ref_by_name[key] != mat.get_instance_id():
				issues.append("%s: override material not shared with mesh path" % mat.resource_name)
			ids_first.append(mat.get_instance_id())
		WeaponDress.dress_weapon(holder)
		var ids_again: Array[int] = []
		for piece in pieces:
			var mat2 := piece.material_override as BaseMaterial3D
			ids_again.append(mat2.get_instance_id() if mat2 != null else 0)
		if ids_again != ids_first:
			issues.append("second call changed material_override")
		var ok := issues.is_empty() and pieces.size() > 0
		check(ok, "%s: material_override pickup pieces dressed, shared, idempotent (%d pieces)%s" % [lbl, pieces.size(), "" if ok else " -> " + "; ".join(issues)])
		holder.queue_free()
		ref.free()

func _check_surface_override() -> void:
	var path := "res://assets/models/%s.glb" % RAPIER
	var ref := _load_model(path)
	WeaponDress.dress_weapon(ref)
	var ref_ids := _ids(_active_materials(ref))
	var model := _load_model(path)
	var issues: Array[String] = []
	var orig_names: Array[String] = []
	for mi in _mesh_nodes(model):
		if mi.mesh == null:
			continue
		for i in range(mi.mesh.get_surface_count()):
			var src := mi.mesh.surface_get_material(i) as StandardMaterial3D
			orig_names.append(str(src.resource_name) if src != null else "")
			mi.set_surface_override_material(i, src.duplicate() if src != null else StandardMaterial3D.new())
	WeaponDress.dress_weapon(model)
	var active := _active_materials(model)
	for k in range(active.size()):
		var mat := active[k] as BaseMaterial3D
		if mat == null or not mat.has_meta(WeaponDress.META):
			issues.append("%s: surface override not dressed" % orig_names[k])
			continue
		var prefix := str(mat.get_meta(WeaponDress.META))
		if prefix == "spirit":
			if not mat.emission_enabled:
				issues.append("%s: spirit glow lost" % orig_names[k])
		elif mat.albedo_texture == null:
			issues.append("%s: not textured" % orig_names[k])
	# the mesh's own materials stay untouched
	for raw in _base_materials(model):
		if raw != null and raw.has_meta(WeaponDress.META):
			issues.append("mesh resource material was mutated")
			break
	if _ids(active) != ref_ids:
		issues.append("surface override materials not shared with plain mesh path")
	var ok := issues.is_empty()
	check(ok, "%s: surface override materials dressed and shared%s" % [RAPIER, "" if ok else " -> " + "; ".join(issues)])
	model.free()
	ref.free()

func _check_unknown_untouched() -> void:
	var box := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	box.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.resource_name = "mystery_paint"
	mat.albedo_color = Color(0.2, 0.3, 0.4)
	box.material_override = mat
	WeaponDress.dress_weapon(box)
	check(box.material_override == mat and not mat.has_meta(WeaponDress.META), "unknown material prefix left untouched")
	box.free()

## AC-1: after the main scene is loaded, dressing the first weapon must take < 5 ms on the
## fastest of 5 runs. The WeaponDress caches are cleared before each run so the load path runs again.
func _check_first_dress_time() -> void:
	var main := (load("res://scenes/main.tscn") as PackedScene).instantiate() as Node3D
	if main != null:
		root.add_child(main)
		for i in 3:
			await process_frame
	var path := "res://assets/models/%s.glb" % RAPIER
	var parts: Array[String] = []
	var fastest := INF
	for run in 5:
		WeaponDress._cache.clear()
		WeaponDress._steel_ready = false
		WeaponDress._steel_marks_cache.clear()
		WeaponDress._metal_ready = false
		WeaponDress._metal_detail_cache.clear()
		WeaponDress._baked_meta_loaded = false
		WeaponDress._baked_meta = {}
		var w := _load_model(path)
		var t0 := Time.get_ticks_usec()
		WeaponDress.dress_weapon(w)
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		parts.append("%.3f ms" % ms)
		fastest = minf(fastest, ms)
		print("first weapon dress run %d: %.3f ms" % [run + 1, ms])
		w.free()
	var ok := fastest < 5.0
	if main != null:
		main.queue_free()
		await process_frame
	check(ok, "fastest first weapon dress after main scene load < 5 ms (fastest %.3f ms of 5 runs: %s)" % [fastest, ", ".join(parts)])

func _run() -> void:
	var paths := _weapon_paths()
	check(paths.size() == 15, "15 weapon models found (%d)" % paths.size())
	for path in paths:
		_check_weapon(path)
	_check_surface_override()
	_check_material_override()
	_check_unknown_untouched()
	await _check_first_dress_time()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
