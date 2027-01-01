extends SceneTree
## Story 011: NPC hats, beards, hair and hand props are modelled, not smooth primitives.
##   godot --headless --path . --script res://tests/test_prop_npc.gd

const OWN := "res://assets/items/own/"
const MODELS: Array[String] = [
	"npc_hat_hood", "npc_hat_cap", "npc_hat_helmet",
	"npc_hair_topknot_pin", "npc_hair_bun", "npc_hair_headband",
	"npc_beard",
	"npc_prop_lantern", "npc_prop_crossbow", "npc_prop_staff", "npc_prop_satchel",
]
const MAX_TRIS := 1200
const DIALOGUES := ["dialogue_elder_mu", "dialogue_herbalist_lin", "dialogue_rival_shu", "dialogue_trader_an"]

var failures := 0

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Prop NPC test suite timed out")
		quit(1)
	)

func _mesh_nodes(node: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if node is MeshInstance3D:
		out.append(node as MeshInstance3D)
	for c in node.find_children("*", "MeshInstance3D", true, false):
		if c is MeshInstance3D:
			out.append(c as MeshInstance3D)
	return out

func _tri_count(mesh: Mesh) -> int:
	var tris := 0
	for i in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(i)
		if arrays.size() <= Mesh.ARRAY_VERTEX or arrays[Mesh.ARRAY_VERTEX] == null:
			continue
		var idx: Variant = arrays[Mesh.ARRAY_INDEX] if arrays.size() > Mesh.ARRAY_INDEX else null
		if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
			tris += (idx as PackedInt32Array).size() / 3
		else:
			tris += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	return tris

func _asset_tris(node: Node) -> int:
	var total := 0
	for mi in _mesh_nodes(node):
		if mi.mesh != null:
			total += _tri_count(mi.mesh)
	return total

func _asset_aabb(node: Node3D, space: Node3D) -> AABB:
	var box := AABB()
	var have := false
	var inv := space.global_transform.affine_inverse()
	for mi in _mesh_nodes(node):
		if mi.mesh == null:
			continue
		var b: AABB = (inv * mi.global_transform) * mi.get_aabb()
		box = box.merge(b) if have else b
		have = true
	return box

func _make_npc(id: String, look: Dictionary) -> Npc:
	var holder := Node3D.new()
	root.add_child(holder)
	var npc := Npc.new()
	npc.setup({"npc": id, "name": id, "look": look})
	holder.add_child(npc)
	return npc

func _run() -> void:
	await _models_budget()
	await _dressed_materials()
	await _shared_between_npcs()
	await _placed_and_shaped()
	await _story_npcs()
	await _skin_surfaces()
	await _dresser_leaves_accessories()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _models_budget() -> void:
	var all_ok := true
	for m in MODELS:
		var path := OWN + m + ".glb"
		var exists := ResourceLoader.exists(path)
		check(exists, "model %s.glb exists" % m)
		if not exists:
			all_ok = false
			continue
		var scene := load(path) as PackedScene
		var inst := scene.instantiate() as Node3D if scene != null else null
		check(inst != null, "%s instantiates as a Node3D" % m)
		if inst == null:
			all_ok = false
			continue
		var tris := _asset_tris(inst)
		check(tris > 0 and tris <= MAX_TRIS, "%s has %d triangles (1..%d)" % [m, tris, MAX_TRIS])
		inst.free()
	check(all_ok, "all 11 NPC accessory models exist and load")

func _dressed_materials() -> void:
	var npc := _make_npc("prop_mat_test", {"hat": "cap", "hair": "bun", "beard": true, "prop": "lantern"})
	await process_frame
	var bad_lib := {"bronze_metal_plate": true, "iron_metal_plate": true}
	var dressed := 0
	var own_metal := 0
	var flat := 0
	var tagged := 0
	var surfaces := 0
	for acc_name in ["Hat", "HairAccessory", "Beard", "Prop"]:
		var acc := npc.find_child(acc_name, true, false)
		check(acc != null, "accessory node %s exists" % acc_name)
		if acc == null:
			continue
		for mi in _mesh_nodes(acc):
			if mi.mesh == null:
				continue
			for si in mi.mesh.get_surface_count():
				surfaces += 1
				var ov := mi.get_surface_override_material(si) as BaseMaterial3D
				if ov == null:
					flat += 1
					continue
				if ov.has_meta(Npc.ACCESSORY_META):
					tagged += 1
				var rn := ov.resource_name.to_lower()
				check(not bad_lib.has(rn), "%s surface %d does not use the tread metal scan (%s)" % [acc_name, si, rn])
				if rn.begins_with("bronze_") or rn.begins_with("iron_"):
					if ov.albedo_texture != null and ov.uv1_triplanar:
						own_metal += 1
					else:
						flat += 1
				else:
					if ov.albedo_texture != null and ov.uv1_triplanar:
						dressed += 1
					else:
						flat += 1
	check(flat == 0, "every accessory surface has scan-based material (flat %d)" % flat)
	check(dressed >= 4, "cloth/hair/leather/wood surfaces dressed by the material library (%d)" % dressed)
	check(own_metal >= 1, "bronze/iron fittings use the rust-metal material, not tread plate (%d)" % own_metal)
	check(surfaces > 0 and tagged == surfaces, "every accessory surface material carries %s (%d/%d)" % [Npc.ACCESSORY_META, tagged, surfaces])
	(npc.get_parent() as Node).queue_free()

func _shared_between_npcs() -> void:
	var look := {"hat": "helmet", "hair": "topknot_pin", "beard": [0.8, 0.78, 0.74], "prop": "staff", "prop_color": [0.4, 0.3, 0.2]}
	var a := _make_npc("prop_share_a", look)
	var b := _make_npc("prop_share_b", look)
	await process_frame
	var all_shared := true
	var checked := 0
	for acc_name in ["Hat", "HairAccessory", "Beard", "Prop"]:
		var ma := _mesh_nodes(a.find_child(acc_name, true, false))
		var mb := _mesh_nodes(b.find_child(acc_name, true, false))
		if ma.size() == 0 or ma.size() != mb.size():
			all_shared = false
			continue
		for i in ma.size():
			var mesh_a := ma[i].mesh
			var mesh_b := mb[i].mesh
			checked += 1
			if mesh_a == null or mesh_b == null or mesh_a.get_instance_id() != mesh_b.get_instance_id():
				all_shared = false
	check(checked >= 4 and all_shared, "two NPCs with the same look share the model mesh resources (%d meshes)" % checked)
	var mats_shared := true
	var mats_checked := 0
	for acc_name in ["Hat", "HairAccessory", "Beard", "Prop"]:
		var ca := _mesh_nodes(a.find_child(acc_name, true, false))
		var cb := _mesh_nodes(b.find_child(acc_name, true, false))
		for i in mini(ca.size(), cb.size()):
			if ca[i].mesh == null or cb[i].mesh == null:
				continue
			for si in mini(ca[i].mesh.get_surface_count(), cb[i].mesh.get_surface_count()):
				var ma := ca[i].get_surface_override_material(si)
				var mb := cb[i].get_surface_override_material(si)
				mats_checked += 1
				if ma == null or mb == null or ma.get_instance_id() != mb.get_instance_id():
					mats_shared = false
	check(mats_checked >= 4 and mats_shared, "two NPCs with the same look share their accessory materials (%d surfaces)" % mats_checked)
	check(a.get_node_or_null("Visual/Hat") != null and b.get_node_or_null("Visual/Hat") != null, "accessories stay under Visual/Hat as before")
	(a.get_parent() as Node).queue_free()
	(b.get_parent() as Node).queue_free()

func _placed_and_shaped() -> void:
	var cases := [
		[{"hat": "hood"}, "Hat", Vector3(0.0, 1.66, 0.0), Vector3(0.30, 0.30, 0.25)],
		[{"hat": "cap"}, "Hat", Vector3(0.0, 1.80, 0.0), Vector3(0.30, 0.30, 0.20)],
		[{"hat": "helmet"}, "Hat", Vector3(0.0, 1.72, 0.0), Vector3(0.30, 0.30, 0.20)],
		[{"hair": "topknot_pin"}, "HairAccessory", Vector3(0.0, 1.79, 0.045), Vector3(0.20, 0.12, 0.12)],
		[{"hair": "bun"}, "HairAccessory", Vector3(0.0, 1.77, 0.08), Vector3(0.12, 0.12, 0.10)],
		[{"hair": "headband"}, "HairAccessory", Vector3(0.0, 1.70, 0.0), Vector3(0.15, 0.15, 0.10)],
		[{"prop": "lantern"}, "Prop", Vector3(0.34, 0.86, -0.10), Vector3(0.10, 0.10, 0.10)],
		[{"prop": "staff"}, "Prop", Vector3(0.31, 0.96, -0.12), Vector3(0.20, 0.20, 0.20)],
		[{"prop": "satchel"}, "Prop", Vector3(-0.25, 0.94, 0.02), Vector3(0.25, 0.35, 0.20)],
		[{"prop": "crossbow"}, "Prop", Vector3(0.26, 1.00, 0.10), Vector3(0.30, 0.30, 0.30)],
	]
	var i := 0
	for c in cases:
		var look: Dictionary = c[0]
		var acc_name := str(c[1])
		var want: Vector3 = c[2]
		var tol: Vector3 = c[3]
		var npc := _make_npc("prop_place_%d" % i, look)
		i += 1
		await process_frame
		var acc := npc.find_child(acc_name, true, false) as Node3D
		check(acc != null, "%s: %s node exists" % [str(look), acc_name])
		if acc == null:
			(npc.get_parent() as Node).queue_free()
			continue
		var meshes := _mesh_nodes(acc)
		check(meshes.size() >= 1, "%s: modelled mesh present (not primitives)" % str(look))
		var box := _asset_aabb(acc, npc)
		var close := absf(box.get_center().x - want.x) <= tol.x and absf(box.get_center().y - want.y) <= tol.y and absf(box.get_center().z - want.z) <= tol.z
		check(close, "%s: model sits where the primitive did (center %s, want ~%s)" % [str(look), str(box.get_center()), str(want)])
		(npc.get_parent() as Node).queue_free()
	# Beard is a sculpted mass, not a flat wedge: wide, deep, long and many triangles.
	var beard_npc := _make_npc("prop_beard_shape", {"beard": [0.8, 0.78, 0.74]})
	await process_frame
	var beard := beard_npc.find_child("Beard", true, false) as Node3D
	check(beard != null, "beard node exists")
	if beard != null:
		var bbox := _asset_aabb(beard, beard_npc)
		var btris := _asset_tris(beard)
		check(bbox.size.x >= 0.13 and bbox.size.z >= 0.07 and bbox.size.y >= 0.25, "beard is a full volume (size %s)" % str(bbox.size))
		check(btris >= 300, "beard is modelled with strand/curl geometry (%d triangles)" % btris)
		var bcenter := bbox.get_center()
		check(bcenter.y > 1.35 and bcenter.y < 1.62 and bcenter.x > -0.02 and bcenter.x < 0.02, "beard hangs on the chin (center %s)" % str(bcenter))
	(beard_npc.get_parent() as Node).queue_free()

func _story_npcs() -> void:
	var looks := []
	for dname in DIALOGUES:
		var path := "res://data/%s.json" % dname
		if not FileAccess.file_exists(path):
			continue
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			var look: Variant = (parsed as Dictionary).get("look", {})
			if look is Dictionary:
				looks.append([dname, look as Dictionary])
	check(looks.size() == 4, "4 story NPC dialogues carry looks (%d)" % looks.size())
	for entry in looks:
		var dname := str(entry[0])
		var look: Dictionary = entry[1]
		var npc := _make_npc("prop_" + dname, look)
		await process_frame
		var hat_kind := str(look.get("hat", "none"))
		var hair_kind := str(look.get("hair", "none"))
		var prop_kind := str(look.get("prop", "none"))
		if hat_kind != "none":
			var hat := npc.find_child("Hat", true, false) as Node3D
			check(hat != null and _asset_tris(hat) > 0, "%s: modelled hat %s present" % [dname, hat_kind])
		if hair_kind != "none":
			var hair := npc.find_child("HairAccessory", true, false) as Node3D
			check(hair != null and _asset_tris(hair) > 0, "%s: modelled hair %s present" % [dname, hair_kind])
		if prop_kind != "none":
			var prop := npc.find_child("Prop", true, false) as Node3D
			check(prop != null and _asset_tris(prop) > 0, "%s: modelled prop %s present" % [dname, prop_kind])
		if look.has("beard"):
			var beard := npc.find_child("Beard", true, false) as Node3D
			check(beard != null and _asset_tris(beard) > 300, "%s: modelled beard present" % dname)
		if hat_kind == "hood":
			var face_pt := npc.global_transform * Vector3(0, 1.64, -0.09)
			var face_covered := false
			for mi in _mesh_nodes(npc):
				var anc := mi.get_parent()
				var in_hat := false
				while anc != null and anc != npc:
					if str(anc.name) == "Hat":
						in_hat = true
						break
					anc = anc.get_parent()
				if not in_hat:
					continue
				var box: AABB = mi.global_transform * mi.get_aabb()
				if box.has_point(face_pt):
					face_covered = true
			check(not face_covered, "%s: hood is open, no hat mesh covers the face" % dname)
		check(npc.is_in_group("npc"), "%s: npc stays in group npc" % dname)
		check(npc.get_node_or_null("Visual") != null and npc.find_child("NameTag", true, false) != null, "%s: visual and name tag unchanged" % dname)
		if dname == "dialogue_elder_mu":
			var base_hair := 0
			for mi in _mesh_nodes(npc):
				if mi.mesh == null or _in_accessory(mi, npc):
					continue
				for si in mi.mesh.get_surface_count():
					var bm := mi.mesh.surface_get_material(si)
					var am := mi.get_active_material(si)
					if (bm != null and String(bm.resource_name) == "hair") or (am != null and String(am.resource_name) == "hair"):
						base_hair += 1
			check(base_hair == 0, "elder_mu: sheet-strip fringe/base hair surface removed (%d surfaces left)" % base_hair)
		(npc.get_parent() as Node).queue_free()

func _snapshot_accessories(npc: Npc) -> Dictionary:
	var snap := {}
	for acc_name in ["Hat", "HairAccessory", "Beard", "Prop"]:
		var acc := npc.find_child(acc_name, true, false) as Node3D
		if acc == null:
			continue
		for mi in _mesh_nodes(acc):
			if mi.mesh == null:
				continue
			for si in mi.mesh.get_surface_count():
				var ov := mi.get_surface_override_material(si)
				snap["%s|%d|%d" % [acc_name, mi.get_instance_id(), si]] = ov.get_instance_id() if ov != null else 0
	return snap

func _in_accessory(mi: Node, root: Node) -> bool:
	var anc := mi.get_parent()
	while anc != null and anc != root:
		if str(anc.name) in ["Hat", "HairAccessory", "Beard", "Prop"]:
			return true
		anc = anc.get_parent()
	return false

func _skin_luminance(mat: BaseMaterial3D) -> float:
	var c := mat.albedo_color
	if mat.albedo_texture != null:
		var img := mat.albedo_texture.get_image()
		if img != null and not img.is_empty():
			if img.is_compressed():
				img.decompress()
			if img.get_width() > 32 or img.get_height() > 32:
				img.resize(32, 32, Image.INTERPOLATE_BILINEAR)
			var sum := Vector3.ZERO
			var w := img.get_width()
			var h := img.get_height()
			for y in h:
				for x in w:
					var p := img.get_pixel(x, y)
					sum += Vector3(p.r, p.g, p.b)
			var n := float(maxi(1, w * h))
			c = Color(c.r * sum.x / n, c.g * sum.y / n, c.b * sum.z / n, 1.0)
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b

func _skin_ok(mat: BaseMaterial3D) -> bool:
	if mat == null:
		return false
	if not is_zero_approx(mat.metallic):
		return false
	if mat.roughness < 0.5:
		return false
	var lum := _skin_luminance(mat)
	return lum >= 0.15 and lum <= 0.65

func _skin_surfaces() -> void:
	var tones := {}
	var seen := 0
	for dname in DIALOGUES:
		var path := "res://data/%s.json" % dname
		if not FileAccess.file_exists(path):
			continue
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not (parsed is Dictionary):
			continue
		var look: Variant = (parsed as Dictionary).get("look", {})
		if not (look is Dictionary):
			continue
		var npc_id := str((parsed as Dictionary).get("npc", "skin_" + dname))
		var npc := _make_npc(npc_id, look as Dictionary)
		await process_frame
		var skin_count := 0
		for mi in _mesh_nodes(npc):
			if mi.mesh == null or mi.material_override != null or _in_accessory(mi, npc):
				continue
			for si in mi.mesh.get_surface_count():
				var base := mi.mesh.surface_get_material(si)
				if base == null or String(base.resource_name) != "skin":
					continue
				skin_count += 1
				seen += 1
				var mat := mi.get_active_material(si) as BaseMaterial3D
				check(mat != null, "%s: skin surface %d has a material" % [dname, si])
				if mat == null:
					continue
				check(is_zero_approx(mat.metallic), "%s: skin metallic is 0 (%.3f)" % [dname, mat.metallic])
				check(mat.roughness >= 0.5, "%s: skin roughness >= 0.5 (%.3f)" % [dname, mat.roughness])
				var lum := _skin_luminance(mat)
				check(lum >= 0.15 and lum <= 0.65, "%s: skin albedo luminance natural (%.3f, albedo %s)" % [dname, lum, str(mat.albedo_color)])
				check(mat.has_meta(Npc.SKIN_META), "%s: skin material carries %s" % [dname, Npc.SKIN_META])
				tones[mat.albedo_color.to_html(false)] = true
		check(skin_count >= 4, "%s: all body skin surfaces found (%d)" % [dname, skin_count])
		(npc.get_parent() as Node).queue_free()
	check(seen > 0, "story NPCs have skin surfaces (%d)" % seen)
	check(tones.size() >= 3, "villagers have several different skin tones (%d distinct)" % tones.size())

func _dresser_leaves_accessories() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	for i in 40:
		await process_frame
	check(main.get_node_or_null("ModelDresser") is ModelDresser, "world installs a ModelDresser")
	var story := get_nodes_in_group("npc")
	var story_surfaces := 0
	var story_tagged := 0
	for n in story:
		if not main.is_ancestor_of(n) or not (n is Npc):
			continue
		var npc := n as Npc
		for acc_name in ["Hat", "HairAccessory", "Beard", "Prop"]:
			var acc := npc.find_child(acc_name, true, false) as Node3D
			if acc == null:
				continue
			for mi in _mesh_nodes(acc):
				if mi.mesh == null:
					continue
				for si in mi.mesh.get_surface_count():
					story_surfaces += 1
					var ov := mi.get_surface_override_material(si)
					if ov != null and ov.has_meta(Npc.ACCESSORY_META):
						story_tagged += 1
	check(story_surfaces > 0 and story_tagged == story_surfaces, "in-game story NPC accessory materials carry %s and survive the dresser (%d/%d surfaces)" % [Npc.ACCESSORY_META, story_tagged, story_surfaces])
	var world_skin := 0
	var world_skin_ok := 0
	for n in story:
		if not main.is_ancestor_of(n) or not (n is Npc):
			continue
		for mi in _mesh_nodes(n):
			if mi.mesh == null or mi.material_override != null or _in_accessory(mi, n):
				continue
			for si in mi.mesh.get_surface_count():
				var base := mi.mesh.surface_get_material(si)
				if base == null or String(base.resource_name) != "skin":
					continue
				world_skin += 1
				var mat := mi.get_active_material(si) as BaseMaterial3D
				if _skin_ok(mat) and mat.has_meta(Npc.SKIN_META):
					world_skin_ok += 1
	check(world_skin > 0 and world_skin_ok == world_skin, "in-world story NPC skin surfaces stay matte natural skin after the dresser (%d/%d)" % [world_skin_ok, world_skin])

	var extra := _make_npc("prop_dresser_test", {"hat": "cap", "hair": "bun", "beard": true, "prop": "lantern"})
	var holder := extra.get_parent() as Node
	holder.remove_child(extra)
	main.add_child(extra)
	var before := _snapshot_accessories(extra)
	check(before.size() > 0, "extra NPC has accessory surfaces to watch (%d)" % before.size())
	for i in 8:
		await process_frame
	check(extra.has_meta(ModelDresser.META_DONE), "world dresser processed the extra NPC")
	var after := _snapshot_accessories(extra)
	var unchanged := before.size() == after.size() and before.size() > 0
	for k in before:
		if not after.has(k) or int(after[k]) != int(before[k]):
			unchanged = false
	check(unchanged, "dresser leaves every accessory surface override instance unchanged (%d surfaces)" % before.size())
	holder.queue_free()
	main.queue_free()
	await process_frame
