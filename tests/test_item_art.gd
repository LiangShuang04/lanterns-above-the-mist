extends SceneTree
## Item and spell art tests: godot --headless --path . --script res://tests/test_item_art.gd

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("Item art test suite timed out")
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

func _icon_stats(img: Image) -> Dictionary:
	var transparent := 0
	var opaque := 0
	var white := 0
	var bright := 0.0
	var border_alpha := 0.0
	var w := img.get_width()
	var h := img.get_height()
	var total := w * h
	for y in h:
		for x in w:
			var c := img.get_pixel(x, y)
			if x < 3 or x >= w - 3 or y < 3 or y >= h - 3:
				border_alpha = maxf(border_alpha, c.a)
			if c.a < 0.05:
				transparent += 1
			elif c.a > 0.5:
				opaque += 1
				bright += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
				if c.r > 0.9 and c.g > 0.9 and c.b > 0.9:
					white += 1
	return {"transparent": transparent, "opaque": opaque, "bright": bright, "border_alpha": border_alpha,
		"cover": float(opaque) / float(total), "white_frac": float(white) / maxf(1.0, float(opaque))}

func _dir_size(path: String) -> int:
	var total := 0
	var dir := DirAccess.open(path)
	if dir == null:
		return 0
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not name.begins_with("."):
			var full := path.path_join(name)
			if dir.current_is_dir():
				total += _dir_size(full)
			else:
				var f := FileAccess.open(full, FileAccess.READ)
				if f:
					total += f.get_length()
		name = dir.get_next()
	dir.list_dir_end()
	return total

func _run() -> void:
	var art = JSON.parse_string(FileAccess.get_file_as_string("res://data/item_art.json"))
	check(art is Dictionary and art.get("items") is Dictionary and art.get("spells") is Dictionary, "item_art.json parses with items and spells tables")
	var items_table: Dictionary = art.get("items", {})
	var spells_table: Dictionary = art.get("spells", {})
	var sources := {}
	var source_list: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/items/SOURCES.json"))
	for s in source_list:
		sources[str(s.id)] = true
	var all_items: Array = Game.items().all_items()
	var db_ids := {}
	for it in all_items:
		db_ids[str(it.id)] = it
	# every item in data/items.json has an entry with a loadable, non-blank icon with transparency and source+licence
	var missing: Array[String] = []
	var bad_icon: Array[String] = []
	var low_cover: Array[String] = []
	var white_out: Array[String] = []
	var border_cut: Array[String] = []
	var bad_glow: Array[String] = []
	var bad_source: Array[String] = []
	var bad_model: Array[String] = []
	var bad_bounds: Array[String] = []
	for id in db_ids:
		var it: Dictionary = db_ids[id]
		if not items_table.has(id):
			missing.append(id)
			continue
		var e: Dictionary = items_table[id]
		if not e.has("icon") or not e.has("source") or not e.has("licence") or str(e.get("licence", "")) == "":
			bad_source.append(id)
			continue
		if e.has("glow") and (e.glow is float or e.glow is int) and float(e.glow) > 0.5:
			bad_glow.append(id)
		var src := str(e.source)
		if not (src in ["own", "project"] or sources.has(src)):
			bad_source.append(id)
		var tex := ItemArt.icon(it)
		if tex == null:
			bad_icon.append(id)
		else:
			var img := tex.get_image()
			if img == null:
				bad_icon.append(id)
			else:
				if img.is_compressed():
					img.decompress()
				img.convert(Image.FORMAT_RGBA8)
				var st := _icon_stats(img)
				if st.transparent == 0 or st.opaque < 16 or st.bright / maxf(1.0, float(st.opaque)) < 0.05:
					print("  icon stats %s: opaque=%d cover=%.3f white=%.2f" % [id, st.opaque, st.cover, st.white_frac])
					bad_icon.append(id)
				if st.cover < 0.08:
					print("  low cover %s: %.3f" % [id, st.cover])
					low_cover.append(id)
				if st.white_frac > 0.55:
					print("  white out %s: %.3f" % [id, st.white_frac])
					white_out.append(id)
				if st.border_alpha > 0.25:
					print("  border pixel %s: max alpha %.2f" % [id, st.border_alpha])
					border_cut.append(id)
		var scene := ItemArt.model(id)
		if scene == null:
			bad_model.append(id)
		else:
			var placed := ItemArt.node_for(it)
			if placed == null:
				bad_model.append(id)
			else:
				var box := _aabb(placed)
				var longest := maxf(box.size.x, maxf(box.size.y, box.size.z))
				if longest <= 0.0 or maxf(box.size.x, maxf(box.size.y, box.size.z)) >= 1.5:
					bad_bounds.append(id)
				else:
					var look: Dictionary = it.look
					var target := maxf(float(look.size[0]), maxf(float(look.size[1]), float(look.size[2]))) * float(e.get("scale", 1.0))
					if absf(longest - target) > maxf(0.02, target * 0.06):
						bad_bounds.append(id)
				placed.free()
	check(missing.is_empty(), "every item has an item_art.json entry (%s)" % str(missing))
	check(bad_source.is_empty(), "every entry has a valid source and licence (%s)" % str(bad_source))
	check(bad_glow.is_empty(), "glow energy stays <= 0.5 so colours and detail remain visible (%s)" % str(bad_glow))
	check(bad_icon.is_empty(), "every item icon loads, is not blank and has transparent pixels (%s)" % str(bad_icon))
	check(low_cover.is_empty(), "every item icon covers at least 8%% of the square (%s)" % str(low_cover))
	check(white_out.is_empty(), "no item icon is nearly all white (%s)" % str(white_out))
	check(border_cut.is_empty(), "no item icon has alpha > 0.25 in its outer 3 px border (%s)" % str(border_cut))
	check(bad_model.is_empty(), "every item model loads (%s)" % str(bad_model))
	check(bad_bounds.is_empty(), "every placed model has sane bounds matching look.size (%s)" % str(bad_bounds))
	# spell icons
	var spells: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/spells.json"))
	var missing_spells: Array[String] = []
	var bad_spell_icon: Array[String] = []
	var low_spell_cover: Array[String] = []
	var white_spell: Array[String] = []
	for sp in spells:
		var sid := str(sp.id)
		if not spells_table.has(sid):
			missing_spells.append(sid)
			continue
		var e: Dictionary = spells_table[sid]
		if not e.has("icon") or not e.has("source") or not e.has("licence"):
			missing_spells.append(sid)
		var tex := ItemArt.spell_icon(sid)
		if tex == null:
			bad_spell_icon.append(sid)
		else:
			var img := tex.get_image()
			if img == null:
				bad_spell_icon.append(sid)
			else:
				if img.is_compressed():
					img.decompress()
				img.convert(Image.FORMAT_RGBA8)
				var st := _icon_stats(img)
				if st.transparent == 0 or st.opaque < 16:
					bad_spell_icon.append(sid)
				if st.cover < 0.08:
					low_spell_cover.append(sid)
				if st.white_frac > 0.55:
					white_spell.append(sid)
	check(spells.size() >= 5 and missing_spells.is_empty() and bad_spell_icon.is_empty(), "5 spell icons exist and are readable (%s / %s)" % [str(missing_spells), str(bad_spell_icon)])
	check(low_spell_cover.is_empty() and white_spell.is_empty(), "spell icons cover >= 8%% and are not nearly all white (%s / %s)" % [str(low_spell_cover), str(white_spell)])
	# pickups: every item builds with meshes on the ground
	var stage := Node3D.new()
	root.add_child(stage)
	var pickups := {}
	var no_meshes: Array[String] = []
	var off_ground: Array[String] = []
	var wrong_size: Array[String] = []
	for id in db_ids:
		var p := Pickup.create(id, 1)
		stage.add_child(p)
		await process_frame
		pickups[id] = p
		if p._meshes.is_empty():
			no_meshes.append(id)
			continue
		var box := _aabb(p)
		if box.size == Vector3.ZERO or absf(box.position.y) > 0.06:
			print("  off ground %s: pos=%s size=%s" % [id, str(box.position), str(box.size)])
			off_ground.append(id)
		var it: Dictionary = db_ids[id]
		var look: Dictionary = it.look
		var e: Dictionary = items_table.get(id, {})
		var target := maxf(float(look.size[0]), maxf(float(look.size[1]), float(look.size[2]))) * float(e.get("scale", 1.0))
		var longest := maxf(box.size.x, maxf(box.size.y, box.size.z))
		if it.category != "weapon" and absf(longest - target) > maxf(0.03, target * 0.08):
			wrong_size.append(id)
	check(no_meshes.is_empty(), "every Pickup builds meshes (%s)" % str(no_meshes))
	check(off_ground.is_empty(), "every Pickup model sits on the ground (%s)" % str(off_ground))
	check(wrong_size.is_empty(), "every Pickup matches look.size longest side (%s)" % str(wrong_size))
	# highlight does not leak to a twin, and same model+tint shares base materials
	var leak: Array[String] = []
	var unshared: Array[String] = []
	for id in db_ids:
		var it: Dictionary = db_ids[id]
		if it.category == "weapon":
			continue
		var a: Pickup = pickups[id]
		var b := Pickup.create(id, 1)
		stage.add_child(b)
		await process_frame
		if a._meshes.is_empty() or b._meshes.is_empty():
			continue
		var shared := true
		for i in mini(a._meshes.size(), b._meshes.size()):
			if a._meshes[i].material_override == null or a._meshes[i].material_override != b._meshes[i].material_override:
				shared = false
		if not shared:
			unshared.append(id)
		var before: Array = []
		for m in b._meshes:
			var mat := m.material_override as StandardMaterial3D
			before.append([mat, mat.emission_enabled if mat else false, mat.emission_energy_multiplier if mat else 0.0, mat.rim_enabled if mat else false, mat.rim if mat else 0.0])
		a.highlight(true)
		for i in b._meshes.size():
			var m := b._meshes[i]
			var mat := m.material_override as StandardMaterial3D
			var b0: Array = before[i]
			if mat != b0[0] or (mat and (mat.emission_enabled != b0[1] or not is_equal_approx(mat.emission_energy_multiplier, b0[2]) or mat.rim_enabled != b0[3] or not is_equal_approx(mat.rim, b0[4]))):
				leak.append(id)
				break
		a.highlight(false)
		b.queue_free()
	check(unshared.is_empty(), "pickups of the same model+tint share base materials (%s)" % str(unshared))
	check(leak.is_empty(), "highlighting a pickup does not light its twin (%s)" % str(leak))
	# assets/items stays under 25 MB
	var total_bytes := _dir_size("res://assets/items")
	check(total_bytes > 0 and total_bytes < 25 * 1024 * 1024, "assets/items stays under 25 MB (%.2f MB)" % (total_bytes / 1048576.0))
	# the old painted fallback still works for an item with no art entry
	var unknown := {"id": "__unknown_item__", "look": {"shape": "box", "size": [0.2, 0.2, 0.2], "color": "#884422", "metal": 0.2, "rough": 0.8}}
	var fallback := InventoryUI._swatch(unknown)
	check(fallback != null and fallback.get_width() > 0, "InventoryUI._swatch falls back to the painted icon when there is no art")
	var known := InventoryUI._swatch(db_ids["stagnant_water_jug"])
	check(known == ItemArt.icon(db_ids["stagnant_water_jug"]), "InventoryUI._swatch returns ItemArt.icon when available")
	# --- notes: 5 looks by content (sealed letter, map, torn page, ledger, tablet) ---
	var note_ids: Array[String] = []
	var note_models := {}
	var look_of := {}
	for id in db_ids:
		if not str(id).begins_with("note_"):
			continue
		note_ids.append(str(id))
		var paths := ItemArt.model_paths(str(id), db_ids[id])
		note_models[id] = "|".join(paths)
		var base := paths[0].get_file().get_basename() if paths.size() > 0 else ""
		look_of[id] = "ledger" if base.begins_with("Book_") else base
	var look_counts := {}
	for id in note_ids:
		look_counts[look_of[id]] = int(look_counts.get(look_of[id], 0)) + 1
	var min_look := 99
	for k in look_counts:
		min_look = mini(min_look, int(look_counts[k]))
	var distinct_models := {}
	for id in note_ids:
		distinct_models[note_models[id]] = true
	check(note_ids.size() == 15, "15 note_* items exist (%d)" % note_ids.size())
	check(distinct_models.size() >= 5, "notes use >= 5 distinct models (%d: %s)" % [distinct_models.size(), str(distinct_models.keys())])
	check(look_counts.size() == 5 and min_look >= 2, "notes fall into 5 looks, each used by >= 2 notes (%s)" % str(look_counts))
	var own_tris := {}
	var over_tris: Array[String] = []
	for id in note_ids:
		var paths := ItemArt.model_paths(id, db_ids[id])
		if paths.is_empty() or not paths[0].contains("/own/"):
			continue
		var scene := ItemArt.model(id)
		var inst: Node = scene.instantiate() if scene != null else null
		var tris := _tri_count(inst)
		own_tris[paths[0].get_file().get_basename()] = tris
		if tris <= 0 or tris > 800:
			over_tris.append("%s=%d" % [paths[0].get_file().get_basename(), tris])
		if inst != null:
			inst.free()
	check(own_tris.size() == 4 and over_tris.is_empty(), "own note models stay <= 800 triangles each (%s)" % str(over_tris if not over_tris.is_empty() else own_tris))
	# --- tablet note icons: pale grey granite (desaturated stone, warm lights must not tint it tan) ---
	var tablet_icons := 0
	var tablet_bad: Array[String] = []
	for id in note_ids:
		if look_of[id] != "note_tablet":
			continue
		tablet_icons += 1
		var ticon := ItemArt.icon(db_ids[id])
		var timg: Image = ticon.get_image() if ticon != null else null
		if timg == null or timg.is_empty():
			tablet_bad.append(id + "#noicon")
			continue
		if timg.is_compressed():
			timg.decompress()
		var sum_rgb := Vector3.ZERO
		var sum_lum := 0.0
		var n := 0
		for y in timg.get_height():
			for x in timg.get_width():
				var c := timg.get_pixel(x, y)
				if c.a > 0.5:
					sum_rgb += Vector3(c.r, c.g, c.b)
					sum_lum += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
					n += 1
		if n == 0:
			tablet_bad.append(id + "#empty")
			continue
		var mean := sum_rgb / float(n)
		var sat := (maxf(mean.x, maxf(mean.y, mean.z)) - minf(mean.x, minf(mean.y, mean.z))) / maxf(maxf(mean.x, maxf(mean.y, mean.z)), 0.0001)
		var luma := sum_lum / float(n)
		print("  tablet icon %s: mean_rgb=(%.3f,%.3f,%.3f) sat=%.3f luma=%.3f" % [id, mean.x, mean.y, mean.z, sat, luma])
		if sat > 0.08 or luma < 0.45 or luma > 0.65:
			tablet_bad.append("%s sat=%.3f luma=%.3f" % [id, sat, luma])
	check(tablet_icons == 4 and tablet_bad.is_empty(), "the four tablet note icons are pale grey granite (mean RGB sat <= 0.08, luma 0.45-0.65) (%s)" % str(tablet_bad))
	# --- pills: 3 families, 3 distinct vessels, grades share one shape and differ by tint ---
	var families := {"emberheart_": {}, "marrowspring_": {}, "ninefold_dew_": {}}
	for fam in families:
		for id in db_ids:
			if str(id).begins_with(str(fam)):
				(families[fam] as Dictionary)[str(id)] = {
					"model": "|".join(ItemArt.model_paths(str(id), db_ids[id])),
					"tint": str(items_table.get(id, {}).get("tint", "")),
				}
	var family_models := {}
	var family_problems: Array[String] = []
	for fam in families:
		var grades: Dictionary = families[fam]
		var models := {}
		var tints := {}
		for id in grades:
			models[(grades[id] as Dictionary).get("model", "")] = true
			tints[(grades[id] as Dictionary).get("tint", "")] = true
		if grades.size() < 2 or models.size() != 1:
			family_problems.append("%s grades=%d models=%s" % [str(fam), grades.size(), str(models.keys())])
		if tints.has("") or tints.size() != grades.size():
			family_problems.append("%s tints=%s" % [str(fam), str(tints.keys())])
		if models.size() == 1:
			var vessel: String = str(models.keys()[0])
			family_models[vessel] = str(fam)
			var users := 0
			for other in db_ids:
				if str(other).begins_with(str(fam)):
					continue
				if "|".join(ItemArt.model_paths(str(other), db_ids[other])) == vessel:
					users += 1
			if users > 0:
				family_problems.append("%s vessel %s also used by %d other item(s)" % [str(fam), vessel.get_file(), users])
	check(family_problems.is_empty(), "pill families: one vessel per family, tint per grade, vessel unused by other items (%s)" % str(family_problems))
	check(family_models.size() == 3, "the three pill families use 3 distinct vessels (%s)" % str(family_models.keys()))
	# --- view range / fade ---
	check(ItemArt.VIEW_RANGE >= 30.0 and ItemArt.VIEW_FADE >= 10.0, "ItemArt.VIEW_RANGE %.0f m >= 30 and VIEW_FADE %.0f m >= 10" % [ItemArt.VIEW_RANGE, ItemArt.VIEW_FADE])
	var np: Pickup = pickups.get("note_old_town_sign")
	if np != null and not np._meshes.is_empty() and np._meshes[0] != null:
		var pm := np._meshes[0]
		check(is_equal_approx(pm.visibility_range_end, ItemArt.VIEW_RANGE) and is_equal_approx(pm.visibility_range_end_margin, ItemArt.VIEW_FADE), "pickup meshes use VIEW_RANGE/VIEW_FADE (%.0f / %.0f)" % [pm.visibility_range_end, pm.visibility_range_end_margin])
	# --- story notes use the note models with one material copy per prop (AMENDMENTS.md) ---
	var story_list: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/notes_story.json"))
	var story_ids: Array[String] = []
	for n in story_list:
		if n is Dictionary:
			story_ids.append(str(n.get("id", "")))
	var story_table: Variant = art.get("story_notes", {})
	var missing_story: Array[String] = []
	for sid in story_ids:
		if not (story_table is Dictionary) or not (story_table as Dictionary).has(sid):
			missing_story.append(sid)
	check(story_ids.size() == 17 and missing_story.is_empty(), "story_notes maps all 17 story note ids to a model (%s)" % str(missing_story))
	var shared_pickup := Pickup.create("note_old_town_sign", 1)
	stage.add_child(shared_pickup)
	await process_frame
	var shared_mat: StandardMaterial3D = shared_pickup._meshes[0].material_override if not shared_pickup._meshes.is_empty() else null
	var shared_before: Array = [shared_mat.albedo_color, shared_mat.emission_enabled, shared_mat.emission, shared_mat.emission_energy_multiplier] if shared_mat != null else []
	check(shared_mat != null, "note pickup has a shared material to protect")
	var story := Story.new()
	story.name = "ItemArtStoryTest"
	root.add_child(story)
	story._spawn_notes()
	await process_frame
	var props: Array = story._note_props
	var bad_box: Array[String] = []
	var mat_users := {}
	var dup_mats: Array[String] = []
	for entry in props:
		var enode: Node3D = entry.get("node")
		var sid := str(entry.get("id", "?"))
		var model_node: Node = enode.get_node_or_null("NoteModel") if enode != null else null
		var box_node: Node = enode.get_node_or_null("NoteBox") if enode != null else null
		if model_node == null or box_node != null or (enode != null and enode.find_children("*", "MeshInstance3D", true, false).is_empty()):
			bad_box.append(sid)
		var mats: Array = entry.get("mats", [])
		if mats.is_empty():
			bad_box.append(sid + "#nomats")
		for m in mats:
			if m == shared_mat:
				bad_box.append(sid + "#shared")
			if mat_users.has(m):
				dup_mats.append("%s/%s" % [sid, str(mat_users[m])])
			mat_users[m] = sid
	check(props.size() == 17 and bad_box.is_empty(), "all 17 story notes build a model (not the box) (%d props, %s)" % [props.size(), str(bad_box)])
	check(dup_mats.is_empty(), "each story note prop has its own material copies (%s)" % str(dup_mats))
	var orient_bad: Array[String] = []
	for entry in props:
		var pnode: Node3D = entry.get("node")
		var hm: Node3D = pnode.get_node_or_null("NoteModel") if pnode != null else null
		if hm == null or hm.get_child_count() == 0:
			continue
		var hsrc := hm.get_child(0) as Node3D
		var hb := hm.transform.basis * hsrc.transform.basis
		var htop := (hb * Vector3(0, 0, -1)).normalized()
		var hface := (hb * Vector3(0, 1, 0)).normalized()
		if htop.y < 0.6 or hface.z > -0.5:
			orient_bad.append("%s top=(%.2f,%.2f,%.2f) face=(%.2f,%.2f,%.2f)" % [str(entry.get("id")), htop.x, htop.y, htop.z, hface.x, hface.y, hface.z])
	check(orient_bad.is_empty(), "all story note models stand upright (top up, face toward the player side) (%s)" % str(orient_bad))
	var a_entry: Dictionary = props[0]
	var b_entry: Dictionary = props[1]
	for entry in [a_entry, b_entry]:
		for m in entry.get("mats", []):
			story._paint_note(m, false)
	var b_before: Array = []
	for m in b_entry.get("mats", []):
		b_before.append([m.albedo_color, m.emission, m.emission_energy_multiplier, m.emission_enabled])
	var unread_ok := true
	var warm_n := 0
	var kept_n := 0
	var warm_ratio_min := INF
	var warm_ratio_max := 0.0
	for entry in props:
		for m in entry.get("mats", []):
			var base: Color = m.get_meta("base_albedo", m.albedo_color)
			var paper_stone := m.albedo_texture == null and base.r <= base.g * 1.25 and not (base.g > base.r * 1.05 and base.g > base.b * 1.1)
			if paper_stone:
				warm_n += 1
				if not m.albedo_color.is_equal_approx(Color(minf(base.r * 1.12, 1.0), base.g, base.b * 0.78, base.a)) or not m.emission_enabled or m.emission_energy_multiplier > 0.12 or m.emission.g <= m.emission.b:
					unread_ok = false
				var warm_ratio: float = m.albedo_color.r / maxf(m.albedo_color.g, 0.0001)
				var base_ratio: float = base.r / maxf(base.g, 0.0001)
				var lift: float = warm_ratio / base_ratio
				warm_ratio_min = minf(warm_ratio_min, lift)
				warm_ratio_max = maxf(warm_ratio_max, lift)
				if lift < 1.04 or lift > 1.15:
					unread_ok = false
			else:
				kept_n += 1
				if not m.albedo_color.is_equal_approx(base) or m.emission_enabled:
					unread_ok = false
			if m.rim_enabled:
				unread_ok = false
	# --- motes: 2-3 warm specks per unread note, shared resources, 1 draw, no shadow/light, ~15 m ---
	var halo_n := 0
	var light_n := 0
	var mote_bad: Array[String] = []
	var mote_count_bad := 0
	var mote_period_bad := 0
	var mote_draw_bad := 0
	var mote_shadow_bad := 0
	var mote_range_bad := 0
	var mote_warm_bad := 0
	var mote_meshes: Array = []
	var mote_mats: Array = []
	var mote_procs: Array = []
	var mote_sample: GPUParticles3D = null
	for entry in props:
		var enode: Node3D = entry.get("node")
		var sid := str(entry.get("id", "?"))
		if enode == null:
			continue
		halo_n += enode.find_children("NoteHalo", "", true, false).size()
		light_n += enode.find_children("*", "Light3D", true, false).size()
		var mn := enode.get_node_or_null("NoteMotes") as GPUParticles3D
		if mn == null:
			mote_bad.append(sid + "#missing")
			continue
		mote_sample = mn
		if mn.amount < 2 or mn.amount > 3:
			mote_count_bad += 1
		if mn.lifetime < 3.0 or mn.preprocess < 3.0:
			mote_period_bad += 1
		var pm := mn.process_material as ParticleProcessMaterial
		if pm == null or pm.orbit_velocity_min <= 0.0 or pm.orbit_velocity_max <= 0.0 or TAU / pm.orbit_velocity_min < 3.0 or TAU / pm.orbit_velocity_max < 3.0:
			mote_period_bad += 1
		if mn.draw_passes != 1 or not (mn.draw_pass_1 is Mesh):
			mote_draw_bad += 1
		if mn.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			mote_shadow_bad += 1
		if mn.visibility_range_end < 10.0 or mn.visibility_range_end > 16.0:
			mote_range_bad += 1
		if not mn.emitting or not mn.visible:
			mote_bad.append(sid + "#inactive")
		if pm != null and not (pm.color.r > pm.color.g and pm.color.g > pm.color.b):
			mote_warm_bad += 1
		for m in entry.get("mats", []):
			var meta_motes: Variant = m.get_meta("note_motes") if m.has_meta("note_motes") else null
			if meta_motes != mn:
				mote_bad.append(sid + "#meta")
		mote_meshes.append(mn.draw_pass_1)
		mote_mats.append((mn.draw_pass_1 as PrimitiveMesh).material if mn.draw_pass_1 is PrimitiveMesh else null)
		mote_procs.append(mn.process_material)
	var mesh_shared := not mote_meshes.is_empty() and mote_meshes[0] is Mesh
	var mat_shared := not mote_mats.is_empty() and mote_mats[0] is StandardMaterial3D
	var proc_shared := not mote_procs.is_empty() and mote_procs[0] is ParticleProcessMaterial
	for i in mote_meshes.size():
		mesh_shared = mesh_shared and mote_meshes[i] == mote_meshes[0]
		mat_shared = mat_shared and mote_mats[i] == mote_mats[0]
		proc_shared = proc_shared and mote_procs[i] == mote_procs[0]
	var mote_mat := mote_mats[0] as StandardMaterial3D if mat_shared else null
	var mote_mat_ok := mote_mat != null and mote_mat.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and mote_mat.blend_mode == BaseMaterial3D.BLEND_MODE_ADD and mote_mat.billboard_mode == BaseMaterial3D.BILLBOARD_PARTICLES and mote_mat.albedo_texture != null and mote_mat.albedo_color.r > mote_mat.albedo_color.g and mote_mat.albedo_color.g > mote_mat.albedo_color.b
	var read_ok := true
	for m in a_entry.get("mats", []):
		var base: Color = m.get_meta("base_albedo", m.albedo_color)
		story._paint_note(m, true)
		if m.albedo_color.r > base.r * 0.6 or m.albedo_color.g > base.g * 0.6 or m.albedo_color.b > base.b * 0.6 or m.emission_enabled or m.rim_enabled:
			read_ok = false
	var a_motes := a_entry.get("node").get_node_or_null("NoteMotes") as GPUParticles3D if a_entry.get("node") != null else null
	var read_motes_ok := a_motes != null and not a_motes.visible and not a_motes.emitting
	check(unread_ok and warm_n > 0 and kept_n > 0, "unread paper/stone is warmed (albedo x (1.12, 1.0, 0.78), paper r/g lift x%.2f..%.2f within 1.04-1.15, + yellow emission <= 0.12: %d mats) while seals, jade and ledger colour stay as authored (%d mats) (%s)" % [warm_ratio_min, warm_ratio_max, warm_n, kept_n, str(unread_ok)])
	check(halo_n == 0 and light_n == 0, "no NoteHalo ring and no light on any note (%d halos, %d lights)" % [halo_n, light_n])
	check(mote_bad.is_empty() and mote_count_bad == 0 and mote_period_bad == 0 and mote_draw_bad == 0 and mote_shadow_bad == 0 and mote_range_bad == 0 and mote_warm_bad == 0, "each unread note has 2-3 warm motes drifting slowly (lifetime/orbit period >= 3 s), 1 draw pass, no shadow, culled around 15 m (missing/meta %s, count %d, period %d, draw %d, shadow %d, range %d, warm %d)" % [str(mote_bad), mote_count_bad, mote_period_bad, mote_draw_bad, mote_shadow_bad, mote_range_bad, mote_warm_bad])
	check(mesh_shared and mat_shared and proc_shared and mote_mat_ok, "all unread notes share one mote quad mesh, one warm additive unshaded particle material and one process material (%s/%s/%s, mat %s)" % [str(mesh_shared), str(mat_shared), str(proc_shared), str(mote_mat_ok)])
	check(read_ok and read_motes_ok, "reading a note dims all its materials (<=60%%) with no emission/rim and stops/hides its motes (%s / %s)" % [str(read_ok), str(read_motes_ok)])
	for m in a_entry.get("mats", []):
		story._paint_note(m, false)
	var a_repaint_ok := a_motes != null and a_motes.visible and a_motes.emitting
	for m in a_entry.get("mats", []):
		var base: Color = m.get_meta("base_albedo", m.albedo_color)
		var paper_stone := m.albedo_texture == null and base.r <= base.g * 1.25 and not (base.g > base.r * 1.05 and base.g > base.b * 1.1)
		if paper_stone:
			if not m.emission_enabled or m.emission_energy_multiplier > 0.12 or m.emission.g <= m.emission.b:
				a_repaint_ok = false
		elif m.emission_enabled:
			a_repaint_ok = false
	check(a_repaint_ok, "repainting a note unread shows its warm glow and motes again")
	var direct_read := story._make_note_prop("note_pilgrims_stele", true)
	var dr_node: Node3D = direct_read.get("node")
	var dr_ok := dr_node != null and dr_node.get_node_or_null("NoteMotes") == null and dr_node.get_node_or_null("NoteHalo") == null
	var dr_glow := false
	for m in direct_read.get("mats", []):
		if m.emission_enabled and m.emission_energy_multiplier > 0.2:
			dr_glow = true
	check(dr_ok and not dr_glow, "a note created read has no motes, no halo and no glow")
	if dr_node != null:
		dr_node.free()
	var b_changed := false
	var b_mats: Array = b_entry.get("mats", [])
	for i in b_mats.size():
		var bm: StandardMaterial3D = b_mats[i]
		var b0: Array = b_before[i]
		if bm.albedo_color != b0[0] or bm.emission != b0[1] or not is_equal_approx(bm.emission_energy_multiplier, b0[2]) or bm.emission_enabled != b0[3]:
			b_changed = true
	check(not b_changed, "marking one story note read leaves the other props unchanged")
	var shared_after: Array = [shared_mat.albedo_color, shared_mat.emission_enabled, shared_mat.emission, shared_mat.emission_energy_multiplier] if shared_mat != null else []
	check(shared_after == shared_before, "reading a story note leaves ItemArt's shared material untouched")
	var unknown_prop: Dictionary = story._make_note_prop("__unknown_story_note__", false)
	var unode: Node3D = unknown_prop.get("node")
	var ubox: Node = unode.get_node_or_null("NoteBox") if unode != null else null
	check(unode != null and unode.get_node_or_null("NoteModel") == null and ubox is MeshInstance3D and (ubox as MeshInstance3D).mesh is BoxMesh, "an unknown story note id falls back to the box")
	var box_mat: StandardMaterial3D = (unknown_prop.get("mats", []) as Array)[0] if not (unknown_prop.get("mats", []) as Array).is_empty() else null
	var box_unread_ok := box_mat != null and box_mat.albedo_color == Color(0.82, 0.72, 0.52) and is_equal_approx(box_mat.emission_energy_multiplier, 0.9)
	story._paint_note(box_mat, true)
	var box_read_ok := box_mat != null and box_mat.albedo_color == Color(0.42, 0.38, 0.30) and is_equal_approx(box_mat.emission_energy_multiplier, 0.10)
	check(box_unread_ok and box_read_ok, "fallback box keeps the old colours: unread (0.82,0.72,0.52) / read (0.42,0.38,0.30)")
	if unode != null:
		unode.free()
	for entry in props:
		var pn: Node3D = entry.get("node")
		if pn != null and is_instance_valid(pn):
			pn.queue_free()
	story.queue_free()
	shared_pickup.queue_free()
	stage.queue_free()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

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
