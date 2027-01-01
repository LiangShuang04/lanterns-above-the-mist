extends SceneTree
## Graphics team temple test: three-tier pagoda landmark, paifang gate over the old path,
## warm stone lanterns along the path, broken columns and meditation dais, collision rules
## (clear of loot, ruins, start, track), determinism, materials, night glow and budget.
## godot --headless --path . --script res://tests/test_graphics_temple.gd

const TRACK_HALF := 1.7

var failures := 0

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Graphics temple test timed out")
		quit(1)
	)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _perp(p: Vector2) -> float:
	var slope := Dressing.track_z(p.x + 0.5) - Dressing.track_z(p.x - 0.5)
	return absf(p.y - Dressing.track_z(p.x)) / sqrt(1.0 + slope * slope)

func _run() -> void:
	var main := (load("res://scenes/main.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(10)
	var terrain: Terrain3D = main.get_node("Terrain")
	var temple := main.get_node_or_null("SectTemple") as SectTemple
	check(temple != null and temple.get_class() == "Node3D", "world has one SectTemple node")
	if temple == null:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	check(main.get_children().filter(func(c): return c.name == "SectTemple").size() == 1, "only one SectTemple child under the world")
	check(temple.build_ms < 5000.0, "temple builds in %.1f ms (info only)" % temple.build_ms)

	# ---- pagoda landmark
	var pagoda := temple.get_node_or_null("PagodaTower") as Node3D
	check(pagoda != null, "PagodaTower node exists")
	if pagoda:
		var tiers := pagoda.get_node_or_null("Tiers")
		check(tiers != null and tiers.get_child_count() == 3, "three-tier pagoda (%d tiers)" % (tiers.get_child_count() if tiers else 0))
		var heights: Array[float] = []
		if tiers:
			for c in tiers.get_children():
				heights.append((c as Node3D).global_position.y)
		var increasing := heights.size() == 3 and heights[1] > heights[0] + 1.0 and heights[2] > heights[1] + 1.0
		check(increasing, "tiers stack upwards")
		var ph: float = float(pagoda.get_meta("height", 0.0))
		check(ph >= 15.0, "pagoda is a tall landmark (%.1f m)" % ph)
		var pp := Vector2(pagoda.global_position.x, pagoda.global_position.z)
		check(absf(pp.x) + 5.0 < 60.5 and absf(pp.y) + 5.0 < 60.5, "pagoda sits inside the walls (%.1f, %.1f)" % [pp.x, pp.y])
		check(pp.length() > 40.0, "pagoda stands at the edge of the play area (r=%.1f m)" % pp.length())
		check(pp.y < -25.0, "pagoda is in front of the start (z=%.1f)" % pp.y)
		var angle := rad_to_deg(atan2(pp.x, -pp.y))
		check(absf(angle) < 55.0, "pagoda is in the opening view cone (%.1f deg off axis)" % angle)
		var radius := maxf(pp.length(), 1.0)
		var angular := ph / radius
		check(angular > 0.2, "pagoda is visibly tall from the start (%.0f deg)" % rad_to_deg(atan(angular)))
		# clear of the spring
		var sp: Variant = terrain.get_meta("scenery_spring", null)
		if sp is Array:
			var spring := Vector2(float(sp[0]), float(sp[1]))
			check(spring.distance_to(pp) > 9.0, "pagoda clear of the spirit spring (%.1f m)" % spring.distance_to(pp))

	# ---- materials / merged meshes
	var meshes := temple.get_node_or_null("Meshes")
	check(meshes != null, "Meshes holder exists")
	var names_used: Array[String] = []
	var mesh_count := 0
	var total_tris := 0
	var all_ok := meshes != null
	if meshes:
		for c in meshes.get_children():
			var mi := c as MeshInstance3D
			if mi == null or mi.mesh == null:
				all_ok = false
				continue
			mesh_count += 1
			var mat := mi.material_override
			if mat == null or mat.resource_name == "":
				all_ok = false
			else:
				names_used.append(String(mat.resource_name))
			var tris := 0
			for s in mi.mesh.get_surface_count():
				var arr := mi.mesh.surface_get_arrays(s)
				tris += (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
			if tris <= 0:
				all_ok = false
			total_tris += tris
	check(mesh_count == 8 and all_ok, "%d merged material meshes with materials (8 expected: the dais disc has its own material)" % mesh_count)
	var mesh_names: Array[String] = []
	if meshes:
		for c in meshes.get_children():
			mesh_names.append(String(c.name))
	check("StoneMossMesh" in mesh_names and "StoneDarkMesh" in mesh_names, "stone, dark stone and mossy stone meshes exist")
	for kind in ["stone", "wood", "roof_tile", "bronze", "spirit_glow"]:
		var found := false
		for n in names_used:
			if n.begins_with(kind + "_"):
				found = true
		check(found, "uses Materials kind '%s'" % kind)
	# dais disc: its own dark aged-bronze material (brown-olive rim/studs ~ sRGB
	# 0.27/0.20/0.11, only worn bevel edges a little lighter), dark verdigris patches
	# (~0.17/0.26/0.19) in the recessed field with bronze showing through most of it
	var bronze_mesh := temple.get_node_or_null("Meshes/BronzeMesh") as MeshInstance3D
	var disc_mesh := temple.get_node_or_null("Meshes/BronzeDiscMesh") as MeshInstance3D
	var disc_mat := disc_mesh.material_override as StandardMaterial3D if disc_mesh else null
	check(disc_mesh != null and disc_mat != null and disc_mat.resource_name.begins_with("bronze_") and disc_mat != bronze_mesh.material_override, "dais disc has its own bronze material (%s)" % (str(disc_mat.resource_name) if disc_mat else "missing"))
	if disc_mesh and disc_mesh.mesh and disc_mesh.mesh.get_surface_count() > 0:
		var darr := disc_mesh.mesh.surface_get_arrays(0)
		var cols: Variant = darr[Mesh.ARRAY_COLOR]
		var bronze_n := 0
		var worn_n := 0
		var green_n := 0
		var harsh_n := 0
		if cols is PackedColorArray:
			for c in cols:
				var d_bronze := Vector3(c.r - 0.185, c.g - 0.12, c.b - 0.015).length()
				var d_worn := Vector3(c.r - 0.22, c.g - 0.15, c.b - 0.03).length()
				var d_green := Vector3(c.r - 0.11, c.g - 0.24, c.b - 0.15).length()
				if d_green < d_bronze and d_green < d_worn:
					green_n += 1
				elif d_worn < d_bronze:
					worn_n += 1
				else:
					bronze_n += 1
				if c.r > 0.30 or c.g > 0.30 or c.b > 0.20:
					harsh_n += 1
		check(bronze_n > 0 and worn_n > 0 and green_n > 0, "dais disc is dark aged bronze with worn edges and verdigris patches (%d bronze, %d worn, %d verdigris vertices)" % [bronze_n, worn_n, green_n])
		check(harsh_n == 0, "dais disc has no bright orange/red or stray vertices (%d)" % harsh_n)
	check(disc_mat != null and disc_mat.vertex_color_use_as_albedo and disc_mat.roughness >= 0.5, "dais disc is aged (rough >= 0.5) with vertex colours as albedo")
	var lum_only := false
	if disc_mat != null and disc_mat.albedo_texture != null:
		var timg := disc_mat.albedo_texture.get_image()
		if timg != null:
			if timg.is_compressed():
				timg.decompress()
			timg.convert(Image.FORMAT_RGB8)
			lum_only = true
			var step := maxi(1, timg.get_width() / 16)
			for y in range(0, timg.get_height(), step):
				for x in range(0, timg.get_width(), step):
					var tc := timg.get_pixel(x, y)
					if absf(tc.r - tc.g) > 0.02 or absf(tc.g - tc.b) > 0.02:
						lum_only = false
	check(lum_only, "dais disc albedo grain is luminance-only (no rusty orange/red hue)")
	check(total_tris > 500 and total_tris < 40000, "reasonable triangle count (%d tris)" % total_tris)
	check(mesh_count <= 8, "at most 8 draw calls for the whole compound")

	# ---- paifang gate over the old stone path
	var gate := temple.get_node_or_null("Gate") as Node3D
	check(gate != null, "Gate node exists")
	if gate:
		var gp := Vector2(gate.global_position.x, gate.global_position.z)
		var on_path := absf(gp.y - Dressing.track_z(gp.x)) < 0.05
		check(on_path, "gate stands on the old stone path (dist %.2f m)" % absf(gp.y - Dressing.track_z(gp.x)))
		check(gp.length() > 6.0, "gate is not on the start position (%.1f m away)" % gp.length())
		check(float(gate.get_meta("clearance", 0.0)) > 2.5, "gate beam clearance %.2f m above the path" % float(gate.get_meta("clearance", 0.0)))
		var body := temple.get_node_or_null("Collision")
		var p0 := (body.get_node_or_null("GatePillar0") as CollisionShape3D) if body else null
		var p1 := (body.get_node_or_null("GatePillar1") as CollisionShape3D) if body else null
		check(p0 != null and p1 != null, "gate has two pillar collision shapes")
		if p0 and p1:
			var a := Vector2(p0.global_position.x, p0.global_position.z)
			var b := Vector2(p1.global_position.x, p1.global_position.z)
			var sep := a.distance_to(b)
			check(sep > 2.0 * TRACK_HALF + 2.0, "gate opening is wide enough for the path (pillars %.2f m apart)" % sep)
			var ha := 0.0
			if p0.shape is BoxShape3D:
				ha = (p0.shape as BoxShape3D).size.x * 0.5
			var clear_a := _perp(a) - ha
			var clear_b := _perp(b) - ha
			check(clear_a > TRACK_HALF and clear_b > TRACK_HALF, "both pillars sit outside the walkable path (%.2f / %.2f m clear)" % [minf(clear_a, clear_b), maxf(clear_a, clear_b)])

	# ---- stone lanterns along the path
	var lanterns := temple.get_node_or_null("Lanterns")
	var halos: Array[MeshInstance3D] = []
	var lanterns_on_path := true
	var worst_path := 0.0
	var halo_ok := temple.halo_material != null
	if lanterns:
		for c in lanterns.get_children():
			if not (c is Node3D):
				continue
			var halo := c.get_node_or_null("Halo") as MeshInstance3D
			if halo == null or halo.material_override != temple.halo_material:
				halo_ok = false
				continue
			halos.append(halo)
			var lp := Vector2((c as Node3D).global_position.x, (c as Node3D).global_position.z)
			var d := _perp(lp)
			if d < TRACK_HALF + 0.3 or d > TRACK_HALF + 3.5:
				lanterns_on_path = false
			worst_path = maxf(worst_path, absf(d - (TRACK_HALF + 1.05)))
	check(temple.lantern_count >= 6, "at least 6 lanterns along the path (%d)" % temple.lantern_count)
	check(halos.size() == temple.lantern_count, "every lantern has a warm glow halo (%d)" % halos.size())
	check(lanterns_on_path and worst_path < 1.2, "lanterns stand beside the path (max offset %.2f m)" % worst_path)
	if temple.halo_material:
		var hm := temple.halo_material
		check(hm.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED and hm.blend_mode == BaseMaterial3D.BLEND_MODE_ADD and hm.billboard_mode == BaseMaterial3D.BILLBOARD_ENABLED and hm.albedo_texture != null, "halo material is an additive unshaded billboard")
		var hc := hm.albedo_color
		check(hc.r > hc.g and hc.g > hc.b, "halo light is warm (%.2f, %.2f, %.2f)" % [hc.r, hc.g, hc.b])
	check(halo_ok, "all lantern halos share the warm glow material")
	check(temple.find_children("*", "OmniLight3D", true, false).is_empty(), "no dynamic lights (per-frame budget stays flat)")

	# night glow: halos bright at night, faint by day
	var dn := main.get_node_or_null("DayNight")
	if dn and dn.has_method("set_hour") and temple.halo_material:
		dn.paused = true
		dn.set_hour(12.0)
		await _frames(6)
		var day_alpha := temple.halo_material.albedo_color.a
		var day_hidden := halos.size() > 0 and not halos[0].visible
		dn.set_hour(23.5)
		await _frames(6)
		var night_alpha := temple.halo_material.albedo_color.a
		var night_shown := halos.size() > 0 and halos[0].visible
		check(night_alpha > 0.35 and day_alpha < 0.2, "lanterns glow softly at night (day alpha %.2f, night alpha %.2f)" % [day_alpha, night_alpha])
		check(day_hidden and night_shown, "halos are hidden by day and shown at night (no day overdraw)")
		dn.set_hour(16.5)
		await _frames(2)

	# ---- meditation dais and broken columns
	var dais := temple.get_node_or_null("Dais") as Node3D
	check(dais != null, "stone meditation dais exists")
	if dais:
		var dp := Vector2(dais.global_position.x, dais.global_position.z)
		check(dp.length() > 6.0, "dais is away from the start (%.1f m)" % dp.length())
		check(_perp(dp) > TRACK_HALF + 2.9, "dais is off the old path")
		var clear_rects := true
		for r in main.ruin_rects:
			if Dressing.dist_to_rect(dp, r) < 3.0:
				clear_rects = false
		check(clear_rects, "dais does not overlap any ruin rect")
		var ds := temple.get_node_or_null("Collision/Dais") as CollisionShape3D
		check(ds != null and ds.shape is CylinderShape3D, "dais has a simple cylinder collider")
		if ds and ds.shape is CylinderShape3D:
			var csh := ds.shape as CylinderShape3D
			check(csh.height < 1.0 and csh.radius < 3.2, "dais collider is low and small (r=%.2f, h=%.2f)" % [csh.radius, csh.height])

	var columns := temple.get_node_or_null("Columns")
	check(columns != null and columns.get_child_count() >= 3, "a few broken columns exist (%d)" % (columns.get_child_count() if columns else 0))
	check(temple.column_count == (columns.get_child_count() if columns else -1), "column count matches markers")
	if columns:
		var ch: Array[float] = []
		var col_ok := true
		for c in columns.get_children():
			var n := c as Node3D
			ch.append(float(n.get_meta("height", 0.0)))
			var cp := Vector2(n.global_position.x, n.global_position.z)
			if _perp(cp) < TRACK_HALF + 0.3:
				col_ok = false
			for r in main.ruin_rects:
				if Dressing.dist_to_rect(cp, r) < 0.3:
					col_ok = false
		ch.sort()
		check(col_ok, "broken columns stand clear of the path and ruin rects")
		check(ch.size() >= 3 and ch[-1] - ch[0] > 0.8, "columns are broken to different heights (%.2f .. %.2f m)" % [ch[0] if ch.size() > 0 else 0.0, ch[-1] if ch.size() > 0 else 0.0])

	# ---- collision rules: ruins, track, loot, start, footprint budget
	var body := temple.get_node_or_null("Collision") as StaticBody3D
	check(body != null, "one StaticBody3D holds the temple collision")
	if body:
		var ruin_hit: Array[String] = []
		var track_hit: Array[String] = []
		var start_hit: Array[String] = []
		var area := 0.0
		var shape_count := 0
		for cs in body.get_children():
			if not (cs is CollisionShape3D):
				continue
			var shape_node := cs as CollisionShape3D
			shape_count += 1
			var xf := shape_node.global_transform
			var pts: Array[Vector2] = []
			var extra_radius := 0.0
			var bottom := 0.0
			if shape_node.shape is BoxShape3D:
				var sz := (shape_node.shape as BoxShape3D).size
				bottom = xf.origin.y - sz.y * 0.5
				area += sz.x * sz.z
				for sx in [-1.0, 1.0]:
					for sz2 in [-1.0, 1.0]:
						var w := xf * Vector3(float(sx) * sz.x * 0.5, 0.0, float(sz2) * sz.z * 0.5)
						pts.append(Vector2(w.x, w.z))
				for sx in [-0.5, 0.0, 0.5]:
					var edge := xf * Vector3(float(sx) * sz.z, 0.0, 0.0)
					pts.append(Vector2(edge.x, edge.z))
				var center := xf * Vector3(sz.x * 0.5, 0.0, 0.0)
				pts.append(Vector2(center.x, center.z))
				pts.append(Vector2(xf.origin.x, xf.origin.z))
			elif shape_node.shape is CylinderShape3D:
				var csh := shape_node.shape as CylinderShape3D
				bottom = xf.origin.y - csh.height * 0.5
				extra_radius = csh.radius
				area += PI * csh.radius * csh.radius
				pts.append(Vector2(xf.origin.x, xf.origin.z))
			if bottom > 2.4:
				continue
			for p in pts:
				for r in main.ruin_rects:
					if r.grow(0.15).has_point(p) or Dressing.dist_to_rect(p, r) < 0.15:
						ruin_hit.append(String(shape_node.name))
				if _perp(p) - extra_radius < TRACK_HALF - 0.15:
					track_hit.append(String(shape_node.name))
				if p.distance_to(Vector2.ZERO) - extra_radius < 2.8:
					start_hit.append(String(shape_node.name))
		check(ruin_hit.is_empty(), "no temple collider overlaps a ruin rect (%s)" % [", ".join(ruin_hit) if not ruin_hit.is_empty() else "ok"])
		check(track_hit.is_empty(), "no temple collider blocks the old path (%s)" % [", ".join(track_hit) if not track_hit.is_empty() else "ok"])
		check(start_hit.is_empty(), "no temple collider blocks the start position (%s)" % [", ".join(start_hit) if not start_hit.is_empty() else "ok"])
		var total_play := 118.0 * 118.0
		check(area / total_play < 0.03 and shape_count < 40, "collision footprint is small (%.0f m2, %.1f%% of play area, %d shapes)" % [area, 100.0 * area / total_play, shape_count])

		# loot untouched: no pickup inside any collider footprint (plus a player-sized margin)
		var loot_root := main.get_node_or_null("Loot")
		var blocked: Array[String] = []
		var picked := 0
		if loot_root:
			for pick in loot_root.get_children():
				if not (pick is Node3D):
					continue
				picked += 1
				var pp3 := (pick as Node3D).global_position
				var p2 := Vector2(pp3.x, pp3.z)
				for cs in body.get_children():
					var sn := cs as CollisionShape3D
					if sn == null:
						continue
					var local := sn.global_transform.affine_inverse() * pp3
					var margin := 0.3
					if sn.shape is BoxShape3D:
						var h := (sn.shape as BoxShape3D).size * 0.5
						if absf(local.x) < h.x + margin and absf(local.z) < h.z + margin and absf(local.y) < h.y + 1.5:
							blocked.append(String(pick.name))
							break
					elif sn.shape is CylinderShape3D:
						var r := (sn.shape as CylinderShape3D).radius + margin
						if Vector2(local.x, local.z).length() < r and absf(local.y) < (sn.shape as CylinderShape3D).height * 0.5 + 1.5:
							blocked.append(String(pick.name))
							break
		check(picked > 100, "loot pickups present (%d)" % picked)
		check(blocked.is_empty(), "no loot pickup is blocked by temple collision (%s)" % [", ".join(blocked.slice(0, 5)) if not blocked.is_empty() else "ok"])

	# ---- determinism: rebuild in place and compare a full digest
	var d1 := _digest(temple)
	SectTemple.build(main, terrain, main.ruin_rects)
	await _frames(3)
	var temple2 := main.get_node_or_null("SectTemple") as SectTemple
	var d2 := _digest(temple2) if temple2 else ""
	check(d1.length() > 0 and d1 == d2, "rebuilding the temple gives identical geometry, collisions and glow (%d vs %d chars)" % [d1.length(), d2.length()])

	# ---- per-frame budget: only the shared halo material colour changes, fixed-step frames
	if temple2 and temple2.halo_material:
		temple2._process(0.016)
		var a0 := temple2.halo_material.albedo_color.a
		for i in 600:
			temple2._process(0.016)
		var a1 := temple2.halo_material.albedo_color.a
		check(is_equal_approx(a1, a0) and a1 < 0.3, "fixed-step _process only animates the halo alpha (%.3f -> %.3f)" % [a0, a1])

	# ---- windowed look: rendered frame is not black or blown out
	if DisplayServer.get_name() != "headless":
		await _frames(30)
		var img := root.get_viewport().get_texture().get_image()
		var sum := 0.0
		var samples := 0
		for y in range(0, img.get_height(), 32):
			for x in range(0, img.get_width(), 32):
				var col := img.get_pixel(x, y)
				sum += col.r * 0.2126 + col.g * 0.7152 + col.b * 0.0722
				samples += 1
		var mean := sum / maxf(1.0, float(samples))
		check(mean > 0.04 and mean < 0.9, "rendered frame mean luminance %.2f" % mean)

	main.queue_free()
	await _frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _digest(node: Node) -> String:
	var parts: Array[String] = []
	var stack: Array = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh:
				var vsum := 0.0
				var vcount := 0
				var hashes: Array[int] = []
				for s in mi.mesh.get_surface_count():
					var arr := mi.mesh.surface_get_arrays(s)
					var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
					vcount += verts.size()
					for i in range(0, verts.size(), 37):
						vsum += verts[i].x * 1.1 + verts[i].y * 1.3 + verts[i].z * 1.7
				hashes.append(int(round(vsum * 100.0)))
				parts.append("M %s %d %d %s" % [mi.name, vcount, hashes[0], str(mi.material_override.resource_name if mi.material_override else "")])
		elif n is CollisionShape3D:
			var cs := n as CollisionShape3D
			var desc := ""
			if cs.shape is BoxShape3D:
				desc = "B %s" % str((cs.shape as BoxShape3D).size)
			elif cs.shape is CylinderShape3D:
				desc = "C %.3f %.3f" % [(cs.shape as CylinderShape3D).radius, (cs.shape as CylinderShape3D).height]
			parts.append("S %s %s %.3f,%.3f,%.3f %s" % [cs.name, desc, cs.position.x, cs.position.y, cs.position.z, str(cs.basis.orthonormalized())])
		elif n is OmniLight3D:
			var l := n as OmniLight3D
			parts.append("L %s %.3f,%.3f,%.3f %.3f %.2f" % [l.name, l.position.x, l.position.y, l.position.z, l.omni_range, l.light_energy])
		elif n is Node3D:
			var nd := n as Node3D
			parts.append("N %s %.3f,%.3f,%.3f %.3f" % [nd.name, nd.position.x, nd.position.y, nd.position.z, nd.rotation.y])
		var kids := n.get_children()
		for i in range(kids.size() - 1, -1, -1):
			stack.append(kids[i])
	parts.sort()
	return "\n".join(parts)
