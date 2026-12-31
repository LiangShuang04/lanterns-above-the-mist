extends SceneTree
## Pill furnace prop tests (story 009): the kiln is a cast-bronze cauldron on a ring of
## hearth stones with a real fire (ash, embers, flames).
##   godot --headless --path . --script res://tests/test_prop_furnace.gd
## Windowed close-up shot: godot --path . --script res://tests/test_prop_furnace.gd -- <out_dir>

var failures := 0
var world: Node3D

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Furnace prop tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		out.append(node as MeshInstance3D)
	for child in node.get_children():
		_meshes(child, out)

## Draw calls as the renderer sees them: one per surface of every visible mesh.
func _draw_calls(node: Node) -> int:
	var list: Array[MeshInstance3D] = []
	_meshes(node, list)
	var n := 0
	for mi in list:
		if mi.is_visible_in_tree():
			n += mi.mesh.get_surface_count()
	for child in node.get_children():
		if child is MultiMeshInstance3D and (child as MultiMeshInstance3D).multimesh != null:
			n += 1
		elif child is CPUParticles3D:
			n += 1
	return n

func _aabb(node: Node, xf := Transform3D.IDENTITY) -> AABB:
	var t := xf
	if node is Node3D:
		t = xf * (node as Node3D).transform
	var result := AABB()
	var have := false
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		result = t * (node as MeshInstance3D).mesh.get_aabb()
		have = true
	if node is MultiMeshInstance3D and (node as MultiMeshInstance3D).multimesh != null:
		# MultiMesh transforms cannot be read back headless (dummy renderer): use the
		# ember points the builder recorded instead
		var pts: Variant = (node as MultiMeshInstance3D).get_meta("ember_points", null)
		if pts is PackedVector3Array:
			for p in (pts as PackedVector3Array):
				var b := AABB(t * p, Vector3.ZERO)
				result = result.merge(b) if have else b
				have = true
	for child in node.get_children():
		var box := _aabb(child, t)
		if box.size != Vector3.ZERO:
			result = result.merge(box) if have else box
			have = true
	return result

func _surface_material(mi: MeshInstance3D, i: int) -> Material:
	var m: Material = mi.material_override
	if m == null:
		m = mi.get_surface_override_material(i)
	if m == null and mi.mesh != null:
		m = mi.mesh.surface_get_material(i)
	return m

func _tri_count(mesh: Mesh) -> int:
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

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	world = main
	await frames(15)

	# --- the kiln is still the kiln ------------------------------------------------------
	var kilns := get_nodes_in_group("furnace")
	check(kilns.size() == 1, "exactly one kiln in group furnace")
	if kilns.is_empty():
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var kiln := kilns[0] as Node3D
	check(kiln is StaticBody3D, "kiln is still a StaticBody3D")
	check(kiln.get_parent() != null and kiln.get_parent().name == "Herbs" and kiln.name == "Kiln",
		"kiln keeps its name and place under Herbs")
	check(Vector2(kiln.global_position.x, kiln.global_position.z).length() < 12.0,
		"the kiln stands near the start (%.1f m)" % Vector2(kiln.global_position.x, kiln.global_position.z).length())
	check(kiln.has_method("set_heat"), "kiln still exposes set_heat")
	var col := kiln.get_node_or_null("Collider") as CollisionShape3D
	check(col != null and col.shape is CylinderShape3D, "kiln keeps its CylinderShape3D collider")
	if col and col.shape is CylinderShape3D:
		var cs := col.shape as CylinderShape3D
		check(is_equal_approx(cs.radius, 0.6) and is_equal_approx(cs.height, 1.5) and col.position.is_equal_approx(Vector3(0, 0.75, 0)),
			"collider size and place unchanged (r %.2f, h %.2f)" % [cs.radius, cs.height])

	# --- AC-1: cast-bronze cauldron ------------------------------------------------------
	var cauldron := kiln.get_node_or_null("Cauldron") as Node3D
	check(cauldron != null, "kiln shows the Cauldron model node")
	var cauldron_meshes: Array[MeshInstance3D] = []
	if cauldron:
		_meshes(cauldron, cauldron_meshes)
	check(cauldron_meshes.size() >= 1, "Cauldron model has a mesh (%d mesh node(s))" % cauldron_meshes.size())
	if cauldron_meshes.size() >= 1:
		var cmi := cauldron_meshes[0]
		var mat := _surface_material(cmi, 0)
		check(mat is StandardMaterial3D, "cauldron surface is a StandardMaterial3D")
		if mat is StandardMaterial3D:
			var sm := mat as StandardMaterial3D
			check(sm.resource_name == "furnace_bronze" and not sm.resource_name.contains("metal_plate"),
				"cauldron uses the furnace's own cast-bronze material, not the diamond-plate scan (%s)" % sm.resource_name)
			check(sm.albedo_texture == null, "bronze has no tread-plate albedo scan")
			check(sm.metallic >= 0.7 and sm.metallic <= 0.95 and sm.roughness >= 0.4 and sm.roughness <= 0.6,
				"cast bronze is aged metal, roughness ~0.5 (metallic %.2f, rough %.2f)" % [sm.metallic, sm.roughness])
			check(sm.normal_enabled and sm.normal_texture != null
				and sm.normal_texture.resource_path.contains("rusty_metal_02")
				and sm.normal_scale <= 0.4 and sm.uv1_triplanar,
				"bronze uses the rusty_metal_02 normal scan at low strength (scale %.2f)" % sm.normal_scale)
			check(sm.detail_enabled and sm.detail_albedo != null and sm.detail_blend_mode == BaseMaterial3D.BLEND_MODE_MUL,
				"bronze has the verdigris detail layer (a bit of patina)")
			if sm.detail_albedo is ImageTexture:
				var vimg := (sm.detail_albedo as ImageTexture).get_image()
				var green := 0
				var strong := 0
				var total := 0
				for y in range(0, vimg.get_height(), 2):
					for x in range(0, vimg.get_width(), 2):
						var c := vimg.get_pixel(x, y)
						var d := c.g - c.r
						if d > 0.015:
							green += 1
						if d > 0.05:
							strong += 1
						total += 1
				var gf := float(green) / float(maxi(total, 1))
				var sf := float(strong) / float(maxi(total, 1))
				check(gf > 0.02 and gf < 0.8, "verdigris patina is present but soft (%.0f%% patina pixels)" % (gf * 100.0))
				check(sf < 0.12, "verdigris spots are faint, not hard green blobs (%.1f%% strong)" % (sf * 100.0))
			# the material is shared: a second furnace uses the very same instance
			var twin := Herbs.Furnace.new()
			twin.name = "TwinKiln"
			root.add_child(twin)
			await frames(1)
			var tc := twin.get_node_or_null("Cauldron") as Node3D
			var tm: Array[MeshInstance3D] = []
			if tc:
				_meshes(tc, tm)
			check(tm.size() >= 1 and _surface_material(tm[0], 0) == mat, "cast-bronze material is shared between furnaces")
			twin.queue_free()
			await frames(2)

	# --- hearth: ring of bevelled stones, soot fading to stone ---------------------------
	var hearth := kiln.get_node_or_null("Hearth") as MeshInstance3D
	check(hearth != null and hearth.mesh != null, "hearth is one assembled stone-ring mesh")
	if hearth and hearth.mesh:
		check(_tri_count(hearth.mesh) >= 150, "hearth ring is built from bevelled stones (%d tris)" % _tri_count(hearth.mesh))
		var hm := hearth.material_override as BaseMaterial3D
		check(hm != null and hm.resource_name.begins_with("stone_") and hm.albedo_texture != null
			and hm.normal_enabled and hm.uv1_triplanar and hm.roughness >= 0.8,
			"hearth stones use the material library's stone scan (%s)" % (hm.resource_name if hm else "none"))
		check(hm != null and hm.vertex_color_use_as_albedo, "hearth stone is tinted per vertex (soot fade)")
		var arrays := hearth.mesh.surface_get_arrays(0)
		var cols: Variant = arrays[Mesh.ARRAY_COLOR] if arrays.size() > Mesh.ARRAY_COLOR else null
		check(cols is PackedColorArray and (cols as PackedColorArray).size() > 0, "hearth mesh carries vertex colours")
		if cols is PackedColorArray:
			var lo := 2.0
			var hi := -1.0
			var buckets := {}
			for c in (cols as PackedColorArray):
				var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
				lo = minf(lo, l)
				hi = maxf(hi, l)
				buckets[int(l * 10.0)] = true
			check(lo < 0.3 and hi > 0.65, "soot: inner stones are charred dark, outer rim lighter (%.2f..%.2f)" % [lo, hi])
			check(buckets.size() >= 5, "soot fades smoothly through several shades (%d shades)" % buckets.size())

	# --- fire: ash bed, embers, flames ---------------------------------------------------
	check(kiln.get_node_or_null("Mouth") == null, "the flat glowing mouth tile on the slab is gone")
	var ash := kiln.get_node_or_null("AshBed") as MeshInstance3D
	check(ash != null and ash.mesh != null, "dark ash bed sits under the pot")
	var ash_m: StandardMaterial3D = null
	if ash and ash.material_override is StandardMaterial3D:
		ash_m = ash.material_override as StandardMaterial3D
		check(ash_m.albedo_color.v < 0.2 and ash_m.albedo_texture != null and ash_m.roughness >= 0.9,
			"ash bed is dark and matte with mottled ash scan")
		check(ash_m.emission_enabled and ash_m.emission_texture != null and ash_m.emission.r > ash_m.emission.b,
			"ash bed has glowing ember cracks (emission texture, warm)")
	var mouth_mat := kiln.get("mouth_mat") as StandardMaterial3D
	var embers := kiln.get_node_or_null("Embers") as MultiMeshInstance3D
	check(embers != null and embers.multimesh != null and embers.multimesh.instance_count >= 9,
		"ember chunks on the ash (%d instances)" % (embers.multimesh.instance_count if embers and embers.multimesh else 0))
	var ember_shader: ShaderMaterial = null
	if embers:
		ember_shader = embers.material_override as ShaderMaterial
		var chunk_mesh := embers.multimesh.mesh if embers.multimesh else null
		check(ember_shader != null and ember_shader.shader != null and ember_shader.resource_name == "furnace_ember"
			and ember_shader.shader.code.contains("EMISSION") and ember_shader.shader.code.contains("COLOR"),
			"embers use the charcoal-crack shader driven by per-vertex heat")
		check(chunk_mesh is ArrayMesh and _tri_count(chunk_mesh) >= 40,
			"ember mesh is an irregular low-poly charcoal chunk (%d tris)" % (_tri_count(chunk_mesh) if chunk_mesh else 0))
		if chunk_mesh is ArrayMesh:
			var carr: Variant = chunk_mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
			if carr is PackedColorArray:
				var dark := 0
				var hot := 0
				for c in (carr as PackedColorArray):
					if c.r < 0.35:
						dark += 1
					if c.r >= 0.6:
						hot += 1
				var n := maxi((carr as PackedColorArray).size(), 1)
				check(float(dark) / float(n) > 0.55, "ember chunks are mostly dark charcoal (%d%% dark)" % (100 * dark / n))
				check(hot >= 3 and float(hot) / float(n) < 0.5, "ember chunks have hot cracks/edges (%d%% hot verts)" % (100 * hot / n))
		if embers.multimesh:
			var pts: Variant = embers.get_meta("ember_points", null)
			check(pts is PackedVector3Array and (pts as PackedVector3Array).size() == embers.multimesh.instance_count,
				"ember points recorded for audit")
			if pts is PackedVector3Array:
				var on_ash := true
				var rmax := 0.0
				for p in (pts as PackedVector3Array):
					if p.y < 0.14 or p.y > 0.3 or Vector2(p.x, p.z).length() > 0.46:
						on_ash = false
					rmax = maxf(rmax, Vector2(p.x, p.z).length())
				check(on_ash, "all charcoal chunks are clustered under the pot on the ash (r <= 0.46, max %.2f)" % rmax)
		if ember_shader:
			var hc: Variant = ember_shader.get_shader_parameter("hot_color")
			check(hc is Color and (hc as Color).r > (hc as Color).b, "ember glow is warm orange")
	var flames := kiln.get_node_or_null("Flames") as CPUParticles3D
	check(flames != null and flames.amount >= 18 and flames.mesh != null, "more flame particles rise off the embers (%d)" % (flames.amount if flames else 0))
	if flames:
		check(flames.lifetime >= 0.8 and flames.lifetime <= 1.5 and flames.mesh is QuadMesh, "taller-lived flame quads (lifetime %.2fs)" % flames.lifetime)
		if flames.mesh is QuadMesh:
			var qs := (flames.mesh as QuadMesh).size
			check(qs.y >= 0.36, "flame quads are tall enough to lick the pot belly (%.2f m)" % qs.y)
		check(flames.scale_amount_max >= 1.1 and flames.initial_velocity_max >= 0.6,
			"flames reach up the pot belly (scale max %.2f, speed max %.2f)" % [flames.scale_amount_max, flames.initial_velocity_max])
		check(flames.color_ramp != null and flames.color_ramp.get_point_count() >= 3, "flame colour ramps yellow → orange → out")
		var fm := (flames.mesh as QuadMesh).material as StandardMaterial3D if flames.mesh is QuadMesh else null
		check(fm != null and fm.blend_mode == BaseMaterial3D.BLEND_MODE_ADD and fm.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
			and fm.billboard_mode == BaseMaterial3D.BILLBOARD_ENABLED and fm.albedo_texture != null,
			"flames are additive unshaded billboards with a soft flame texture")
		check(flames.visibility_range_end > 0.0 and flames.visibility_range_end <= 80.0,
			"flames have a distance cutoff (%.0f m)" % flames.visibility_range_end)

	var light := kiln.get_node_or_null("FireLight") as OmniLight3D
	check(light != null and light.light_color.r > light.light_color.b and is_equal_approx(light.omni_range, 5.5),
		"kiln light is still a warm 5.5 m omni light")
	if light and mouth_mat and ash_m and ember_shader:
		var e0 := mouth_mat.emission_energy_multiplier
		var a0 := ash_m.emission_energy_multiplier
		var s0 := float(ember_shader.get_shader_parameter("energy"))
		var l0 := light.light_energy
		kiln.call("set_heat", 1.0)
		check(mouth_mat.emission_energy_multiplier > e0 and ash_m.emission_energy_multiplier > a0
			and float(ember_shader.get_shader_parameter("energy")) > s0 and light.light_energy > l0,
			"set_heat brightens the ember cracks, ash glow and light")
		kiln.call("set_heat", 0.0)

	# --- about today's size (in the kiln's own frame, before its yaw) -------------------
	var box := _aabb(kiln, kiln.global_transform.affine_inverse())
	check(box.size.y >= 0.95 and box.size.y <= 1.5, "kiln is about today's height (%.2f m)" % box.size.y)
	check(box.size.x >= 1.0 and box.size.x <= 1.8 and box.size.z >= 1.0 and box.size.z <= 1.8,
		"kiln is about today's footprint (%.2f x %.2f m)" % [box.size.x, box.size.z])
	var cx := box.get_center().x
	var cz := box.get_center().z
	check(absf(cx) < 0.15 and absf(cz) < 0.15, "kiln is centred on its origin (%.2f, %.2f)" % [cx, cz])
	check(box.position.y >= -0.12 and box.position.y <= 0.08, "hearth sits on the ground (bottom %.2f)" % box.position.y)

	# --- AC-2: draw calls, fallback -----------------------------------------------------
	var calls := _draw_calls(kiln)
	check(calls <= 6, "kiln draw calls %d <= today's 4 + 2" % calls)

	var fallback := Herbs.Furnace.new()
	fallback.name = "FallbackKiln"
	fallback.model_path = "res://assets/items/models/quaternius/NoSuchCauldron.gltf"
	root.add_child(fallback)
	await frames(2)
	check(fallback.get_node_or_null("Cauldron") == null, "fallback build is used when the model cannot load")
	check(fallback.get_node_or_null("BronzeBody") != null and fallback.get_node_or_null("BronzeRim") != null
		and fallback.get_node_or_null("StonePlinth") != null,
		"fallback builds today's bronze body, rim and stone plinth")
	check(fallback.get_node_or_null("Mouth") != null and fallback.get_node_or_null("FireLight") != null
		and fallback.get_node_or_null("Collider") != null,
		"fallback keeps mouth, light and collider")
	check(fallback.get_node_or_null("Hearth") == null and fallback.get_node_or_null("Flames") == null,
		"fallback does not add the hearth ring or flames")
	check(fallback.is_in_group("furnace") and fallback.has_method("set_heat"), "fallback keeps group and set_heat")
	var fb_calls := _draw_calls(fallback)
	check(fb_calls <= 6, "fallback draw calls %d <= 6" % fb_calls)
	var fbox := _aabb(fallback, fallback.global_transform.affine_inverse())
	check(fbox.size.y >= 0.95 and fbox.size.y <= 1.5, "fallback is today's size (%.2f m)" % fbox.size.y)
	fallback.queue_free()
	await frames(2)

	var args := OS.get_cmdline_user_args()
	if args.size() >= 1:
		await _shot(args[0])

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

## Windowed check shot (run without --headless, args: <out_dir>): waits for the loading
## overlay to finish, hides the UI, and frames the kiln from the mouth side at ~1.9 m,
## slightly above, looking at the hearth and the fire under the pot.
func _shot(out_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	var kiln := get_nodes_in_group("furnace")[0] as Node3D
	if kiln == null:
		return
	# wait for the loading screen to go away, then let the world settle
	for i in 300:
		var loading := world.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await process_frame
	await frames(20)
	for n in root.get_children():
		if n is CanvasLayer:
			(n as CanvasLayer).visible = false
	for n in world.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	for n in world.find_children("*", "Label3D", true, false):
		(n as Node3D).visible = false
	var pm := world.get_node_or_null("Player/Model") as Node3D
	if pm:
		pm.visible = false
	var cam := Camera3D.new()
	cam.name = "FurnaceShotCamera"
	cam.fov = 42.0
	cam.near = 0.02
	cam.far = 300.0
	root.add_child(cam)
	var center := kiln.global_position + Vector3(0, 0.55, 0)
	var front := -kiln.global_basis.z
	front.y = 0.0
	front = front.normalized()
	var side := Vector3.UP.cross(front).normalized()
	var dir := (front + side * 0.4 + Vector3.UP * 0.38).normalized()
	cam.global_position = center + dir * 1.9
	cam.look_at(center, Vector3.UP)
	cam.make_current()
	for i in 30:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	var path := out_dir.path_join("furnace_close.png")
	img.save_png(path)
	print("SHOT: %s (camera %.1f m from the kiln centre, mouth side, after loading)" % [path, dir.length() * 1.9])
