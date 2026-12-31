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
	stage.queue_free()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
