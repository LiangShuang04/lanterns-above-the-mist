extends SceneTree
## Pill furnace prop tests (story 009 + story 019 follow-ups): the kiln is a cast-bronze
## cauldron on an uneven ring of hearth stones with grass tufts in the gaps, soot/worn bronze,
## 5-7 additive-free billboard flame tongues around the pot's foot, thin smoke and sparks, and
## a dark simmering brew in the pot with slow bubbles and faint radial-puff steam (stronger
## while refining). set_heat is per furnace.
##   godot --headless --path . --script res://tests/test_prop_furnace.gd
## Windowed close-ups (day and night, written to ./shots_out unless an out_dir argument is given):
##   godot --path . --script res://tests/test_prop_furnace.gd [-- <out_dir>]

const FURNACE_SCRIPT := "res://scripts/gameplay/furnace.gd"
const HERBS_SCRIPT := "res://scripts/gameplay/herbs.gd"

var failures := 0
var world: Node3D

func _initialize() -> void:
	call_deferred("_run")
	create_timer(260.0).timeout.connect(func():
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

func _lum(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722

## World-space AABB of a herb node's pickup meshes.
func _herb_world_aabb(node: Node3D) -> AABB:
	var p := node.get("pickup") as Pickup
	if p == null:
		return AABB(node.global_position, Vector3.ZERO)
	var box := AABB()
	var have := false
	for mi in p._meshes:
		if mi == null or mi.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while n != null and n != p:
			if n is Node3D:
				xf = (n as Node3D).transform * xf
			n = n.get_parent()
		var b := p.global_transform * xf * mi.mesh.get_aabb()
		box = box.merge(b) if have else b
		have = true
	return box if have else AABB(node.global_position, Vector3.ZERO)

func _herb_height(node: Node3D) -> float:
	var p := node.get("pickup") as Pickup
	if p == null:
		return 0.0
	var lo := INF
	var hi := -INF
	for mi in p._meshes:
		if mi == null or mi.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while n != null and n != p:
			if n is Node3D:
				xf = (n as Node3D).transform * xf
			n = n.get_parent()
		var b := xf * mi.mesh.get_aabb()
		lo = minf(lo, b.position.y)
		hi = maxf(hi, b.position.y + b.size.y)
	if lo == INF:
		return 0.0
	return hi - lo

## World-space vertex centroid of a herb node's pickup meshes: the visible plant mass
## (not the empty corner of its bounding box), used to aim the close-up camera.
func _herb_visual_centre(node: Node3D) -> Vector3:
	var p := node.get("pickup") as Pickup
	if p == null:
		return node.global_position + Vector3.UP * 0.17
	var sum := Vector3.ZERO
	var n := 0
	for mi in p._meshes:
		if mi == null or mi.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var cur: Node = mi
		while cur != null and cur != p:
			if cur is Node3D:
				xf = (cur as Node3D).transform * xf
			cur = cur.get_parent()
		var world := p.global_transform * xf
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			if arr.is_empty() or arr[Mesh.ARRAY_VERTEX] == null:
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for i in range(0, verts.size(), 3):
				sum += world * verts[i]
				n += 1
	if n == 0:
		return node.global_position + Vector3.UP * 0.17
	return sum / float(n)

func _particle_profile(p: CPUParticles3D) -> Dictionary:
	var max_alpha := 0.0
	if p.color_ramp != null:
		for c in p.color_ramp.colors:
			max_alpha = maxf(max_alpha, c.a)
	var mat: StandardMaterial3D = null
	if p.mesh is QuadMesh:
		mat = (p.mesh as QuadMesh).material as StandardMaterial3D
	var tex: Texture2D = mat.albedo_texture if mat else null
	return {
		"material": mat,
		"max_alpha": max_alpha,
		"tex_name": tex.resource_name if tex else "",
	}

func _flame_material(p: CPUParticles3D) -> Material:
	if p != null and p.mesh is QuadMesh:
		return (p.mesh as QuadMesh).material
	return null

func _heat_state(node: Node3D) -> Dictionary:
	var ember_energy := -1.0
	var embers := node.get_node_or_null("Embers") as MultiMeshInstance3D
	if embers and embers.material_override is ShaderMaterial:
		ember_energy = float((embers.material_override as ShaderMaterial).get_shader_parameter("energy"))
	var mouth_energy := -1.0
	var mouth := node.get("mouth_mat") as StandardMaterial3D
	if mouth:
		mouth_energy = mouth.emission_energy_multiplier
	var ash_energy := -1.0
	var ash := node.get("ash_mat") as StandardMaterial3D
	if ash:
		ash_energy = ash.emission_energy_multiplier
	var light_e := -1.0
	var light := node.get_node_or_null("FireLight") as OmniLight3D
	if light:
		light_e = light.light_energy
	var flame_strength := -1.0
	var flame_speed := -1.0
	var flames := node.get_node_or_null("Flames") as CPUParticles3D
	if flames:
		flame_strength = flames.color.a
		flame_speed = flames.speed_scale
	var brew_activity := -1.0
	var brew := node.get_node_or_null("Brew") as MeshInstance3D
	if brew and brew.material_override is ShaderMaterial:
		brew_activity = float((brew.material_override as ShaderMaterial).get_shader_parameter("activity"))
	var smoke_r := -1.0
	var smoke := node.get_node_or_null("Smoke") as CPUParticles3D
	if smoke:
		smoke_r = smoke.color.a
	var sparks_r := -1.0
	var sparks := node.get_node_or_null("Sparks") as CPUParticles3D
	if sparks:
		sparks_r = sparks.color.a
	var steam_r := -1.0
	var steam := node.get_node_or_null("Steam") as CPUParticles3D
	if steam:
		steam_r = steam.color.a
	return {
		"mouth": mouth_energy,
		"ash": ash_energy,
		"ember": ember_energy,
		"light": light_e,
		"flame_strength": flame_strength,
		"flame_speed": flame_speed,
		"brew_activity": brew_activity,
		"smoke": smoke_r,
		"sparks": sparks_r,
		"steam": steam_r,
	}

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	world = main
	await frames(15)

	# --- AC-5: class Furnace lives in its own file, Herbs.Furnace still works ------------
	var furnace_script := load(FURNACE_SCRIPT) as Script
	check(furnace_script != null, "scripts/gameplay/furnace.gd exists and compiles")
	check(Herbs.Furnace == furnace_script, "Herbs.Furnace is an alias of scripts/gameplay/furnace.gd")
	var herbs_src := FileAccess.get_file_as_string(HERBS_SCRIPT)
	check(not herbs_src.contains("class Furnace extends"), "herbs.gd no longer declares class Furnace")
	check(herbs_src.contains("preload(\"res://scripts/gameplay/furnace.gd\")"), "herbs.gd keeps a preload alias for Furnace")
	check(herbs_src.contains("class HerbNode extends"), "herbs.gd still holds HerbNode (only Furnace moved)")

	# --- the kiln is still the kiln ------------------------------------------------------
	var kilns := get_nodes_in_group("furnace")
	check(kilns.size() == 1, "exactly one kiln in group furnace")
	if kilns.is_empty():
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var kiln := kilns[0] as Node3D
	check(kiln.get_script() == furnace_script, "kiln is an instance of scripts/gameplay/furnace.gd")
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

	# --- AC-4: cast-bronze cauldron — darker, uneven, soot belly, worn rim/rings ----------
	var cauldron := kiln.get_node_or_null("Cauldron") as Node3D
	check(cauldron != null, "kiln shows the Cauldron model node")
	var cauldron_meshes: Array[MeshInstance3D] = []
	if cauldron:
		_meshes(cauldron, cauldron_meshes)
	check(cauldron_meshes.size() >= 1, "Cauldron model has a mesh (%d mesh node(s))" % cauldron_meshes.size())
	var bronze_mat: ShaderMaterial = null
	var twin_done := false
	if cauldron_meshes.size() >= 1:
		var cmi := cauldron_meshes[0]
		var mat := _surface_material(cmi, 0)
		check(mat is ShaderMaterial, "cauldron surface is a ShaderMaterial (cast bronze)")
		if mat is ShaderMaterial:
			bronze_mat = mat as ShaderMaterial
			var bs := bronze_mat.shader
			check(bronze_mat.resource_name == "furnace_bronze" and not bronze_mat.resource_name.contains("metal_plate"),
				"cauldron uses the furnace's own cast-bronze material (%s)" % bronze_mat.resource_name)
			check(bs != null and bs.code.contains("soot") and bs.code.contains("worn_bright")
				and bs.code.contains("rim") and bs.code.contains("ring_a") and bs.code.contains("ring_b"),
				"bronze shader has soot on the belly and worn bright metal on the rim and rings")
			var dark: Color = bronze_mat.get_shader_parameter("bronze_dark")
			var mid: Color = bronze_mat.get_shader_parameter("bronze_mid")
			var worn: Color = bronze_mat.get_shader_parameter("worn_bright")
			var soot: Color = bronze_mat.get_shader_parameter("soot_color")
			check(dark is Color and mid is Color and worn is Color and soot is Color, "bronze colour uniforms are set")
			if dark is Color and mid is Color and worn is Color and soot is Color:
				check(_lum(dark) < 0.25 and _lum(mid) < 0.34 and _lum(dark) < _lum(mid),
					"bronze base is darker and uneven (dark %.2f, mid %.2f lum)" % [_lum(dark), _lum(mid)])
				check(_lum(worn) > _lum(mid) * 1.5, "worn rim/ring metal reads noticeably brighter (%.2f lum)" % _lum(worn))
				check(_lum(soot) < 0.06, "soot colour is near black (%.2f lum)" % _lum(soot))
			var rim_y: Variant = bronze_mat.get_shader_parameter("rim_y")
			var ra: Variant = bronze_mat.get_shader_parameter("ring_a")
			var rb: Variant = bronze_mat.get_shader_parameter("ring_b")
			check(rim_y is float and (rim_y as float) > 0.58 and (rim_y as float) < 0.8
				and ra is float and (ra as float) > 0.15 and (ra as float) < 0.45
				and rb is float and (rb as float) > 0.4 and (rb as float) < 0.68,
				"rim and ring heights sit on the cauldron body (%.2f, %.2f, %.2f)" % [float(rim_y), float(ra), float(rb)])
			var nor: Variant = bronze_mat.get_shader_parameter("normal_tex")
			check(nor is Texture2D and (nor as Texture2D).resource_path.contains("rusty_metal_02")
				and float(bronze_mat.get_shader_parameter("normal_depth")) <= 0.4,
				"bronze keeps the rusty_metal_02 normal scan at low depth")
			var vtex: Variant = bronze_mat.get_shader_parameter("verdigris_tex")
			check(vtex is Texture2D, "bronze has the verdigris detail layer (patina)")
			if vtex is Texture2D and vtex is ImageTexture:
				var vimg := (vtex as ImageTexture).get_image()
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
			twin_done = true
	check(twin_done, "twin furnace bronze check ran")

	# --- AC-4: hearth ring — uneven stones, a few gaps with grass tufts -------------------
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
				var l := _lum(c)
				lo = minf(lo, l)
				hi = maxf(hi, l)
				buckets[int(l * 10.0)] = true
			check(lo < 0.3 and hi > 0.65, "soot: inner stones are charred dark, outer rim lighter (%.2f..%.2f)" % [lo, hi])
			check(buckets.size() >= 5, "soot fades smoothly through several shades (%d shades)" % buckets.size())
		var tops_v: Variant = hearth.get_meta("stone_tops", null)
		check(tops_v is PackedFloat32Array and (tops_v as PackedFloat32Array).size() == 11,
			"hearth records the 11 stone tops")
		if tops_v is PackedFloat32Array and (tops_v as PackedFloat32Array).size() >= 2:
			var tmin := 9.0
			var tmax := -9.0
			for t in (tops_v as PackedFloat32Array):
				tmin = minf(tmin, t)
				tmax = maxf(tmax, t)
			check(tmax - tmin >= 0.07, "hearth stones are more uneven in height (%.3f m spread)" % (tmax - tmin))
		var gaps_v: Variant = hearth.get_meta("gaps", null)
		check(gaps_v is Array and (gaps_v as Array).size() == 11, "hearth records its stone gaps")
		var broad: Array = []
		var narrow_max := 0.0
		if gaps_v is Array:
			for g in (gaps_v as Array):
				var d: Dictionary = g
				var w := float(d.g0) + float(d.g1)
				if w >= 0.045:
					broad.append(d)
				else:
					narrow_max = maxf(narrow_max, w)
		check(broad.size() >= 2 and broad.size() <= 6, "a few stones are set apart with wider gaps (%d broad gaps)" % broad.size())
		if not broad.is_empty():
			var broad_min := 9.0
			for d in broad:
				broad_min = minf(broad_min, float(d.g0) + float(d.g1))
			check(broad_min > narrow_max * 1.8, "the broad gaps stand out from the narrow seams (%.3f vs %.3f rad)" % [broad_min, narrow_max])
		var tufts := kiln.get_node_or_null("Tufts") as MeshInstance3D
		check(tufts != null and tufts.mesh != null, "grass tufts grow in the hearth gaps")
		if tufts and tufts.mesh:
			check(_tri_count(tufts.mesh) >= 30, "tufts are real blade geometry (%d tris)" % _tri_count(tufts.mesh))
			var gm := tufts.material_override as StandardMaterial3D
			check(gm != null and gm.vertex_color_use_as_albedo and gm.cull_mode == BaseMaterial3D.CULL_DISABLED,
				"tufts use a double-sided vertex-coloured grass material")
			var tarr := tufts.mesh.surface_get_arrays(0)
			var tcol: Variant = tarr[Mesh.ARRAY_COLOR] if tarr.size() > Mesh.ARRAY_COLOR else null
			if tcol is PackedColorArray and (tcol as PackedColorArray).size() > 0:
				var greenish := 0
				for c in (tcol as PackedColorArray):
					if c.g > c.r and c.g > c.b:
						greenish += 1
				check(float(greenish) / float((tcol as PackedColorArray).size()) > 0.9, "tuft blades are green")
			var tpts: Variant = tufts.get_meta("tuft_points", null)
			check(tpts is PackedVector3Array and (tpts as PackedVector3Array).size() == broad.size() and broad.size() >= 2,
				"one tuft per broad gap (%d tufts)" % ((tpts as PackedVector3Array).size() if tpts is PackedVector3Array else 0))
			if tpts is PackedVector3Array:
				var placed_ok := true
				var near_gap := 0
				for p in (tpts as PackedVector3Array):
					var r := Vector2(p.x, p.z).length()
					if r < 0.6 or r > 0.75 or p.y > 0.06:
						placed_ok = false
					var ang := atan2(p.z, p.x)
					for d in broad:
						var centre := (float(d.a0) + float(d.a1)) * 0.5
						var diff := absf(wrapf(ang - centre, -PI, PI))
						if diff < 0.2:
							near_gap += 1
							break
				check(placed_ok, "tufts stand in the stone ring at the hearth surface")
				check(near_gap == (tpts as PackedVector3Array).size(), "every tuft sits in a broad gap (%d/%d)" % [near_gap, (tpts as PackedVector3Array).size()])

	# --- AC-1: fire — orange tapered flames, thin smoke, sparks --------------------------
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

	# 5-7 additive-free billboard flame tongues around the pot's foot
	var flames := kiln.get_node_or_null("Flames") as CPUParticles3D
	check(flames != null and flames.mesh != null, "flame tongues are particles around the pot foot (Flames)")
	if flames and flames.mesh:
		var fp := _particle_profile(flames)
		var fm := fp.material as StandardMaterial3D
		check(fm != null and fm.blend_mode == BaseMaterial3D.BLEND_MODE_MIX and fm.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
			and fm.billboard_mode == BaseMaterial3D.BILLBOARD_ENABLED and fm.albedo_texture != null,
			"flames are additive-free unshaded billboards (MIX, not ADD)")
		check(str(fp.tex_name).contains("flame_tongue"),
			"flames use the generated soft tongue texture (%s)" % str(fp.tex_name))
		check(flames.amount >= 5 and flames.amount <= 7, "5-7 separate flame tongues (%d)" % flames.amount)
		check(flames.emission_shape == CPUParticles3D.EMISSION_SHAPE_RING
			and flames.emission_ring_radius >= 0.3 and flames.emission_ring_radius <= 0.5
			and flames.emission_ring_inner_radius < flames.emission_ring_radius,
			"tongues are emitted in a ring around the pot's foot (r %.2f..%.2f)" % [flames.emission_ring_inner_radius, flames.emission_ring_radius])
		var fq := flames.mesh as QuadMesh
		check(fq != null and fq.size.y >= 0.8, "flame quads are tall enough to lick the pot belly (%.2f m)" % (fq.size.y if fq else 0.0))
		check(fq != null and fq.size.x >= 0.42, "flame tongues are wide, not thin spikes (%.2f m quad)" % (fq.size.x if fq else 0.0))
		if fq != null:
			var spacing := TAU * flames.emission_ring_radius / float(maxi(flames.amount, 1))
			var tongue_w := fq.size.x * 0.86 * flames.scale_amount_min
			check(tongue_w >= spacing * 0.8, "neighbouring tongues overlap under the belly (base %.2f m vs %.2f m spacing)" % [tongue_w, spacing])
		check(flames.lifetime >= 0.5 and flames.lifetime <= 1.3, "each tongue flickers on its own life (life %.2fs)" % flames.lifetime)
		check(flames.initial_velocity_max > 0.2 and flames.gravity.y > 0.0, "tongues rise from the embers toward the pot belly")
		check(flames.scale_amount_curve != null and flames.scale_amount_curve.get_point_count() >= 2, "tongues grow then taper over their life")
		check(flames.color_ramp != null and flames.color_ramp.get_point_count() >= 3, "flame colour ramps yellow core to deep orange to out")
		if flames.color_ramp != null:
			var fc0: Color = flames.color_ramp.colors[0]
			var fclast: Color = flames.color_ramp.colors[flames.color_ramp.get_point_count() - 1]
			var fcmid: Color = flames.color_ramp.colors[flames.color_ramp.get_point_count() / 2]
			check(fc0.r > 0.85 and fc0.g > 0.5 and fclast.a <= 0.01, "flame ramp starts warm and fades out transparent")
			check(fcmid.r > fcmid.g and fcmid.g > fcmid.b, "flame ramp stays orange/amber (no white wash)")
		if fm != null and fm.albedo_texture is ImageTexture:
			var fimg := (fm.albedo_texture as ImageTexture).get_image()
			var soft := 0
			var opaque := 0
			var yellow_core := 0
			var deep_outer := 0
			for fy in range(0, fimg.get_height(), 2):
				for fx in range(0, fimg.get_width(), 2):
					var c := fimg.get_pixel(fx, fy)
					if c.a > 0.05 and c.a < 0.85:
						soft += 1
					if c.a >= 0.5 and c.r > 0.55 and c.g < 0.5 and c.b < 0.22:
						deep_outer += 1
					if c.a >= 0.9:
						opaque += 1
						if c.g > 0.55 and c.r > 0.9 and c.b < 0.5:
							yellow_core += 1
			check(soft > 60, "flame tongue has soft alpha edges and tip (%d soft pixels)" % soft)
			check(opaque > 10 and yellow_core * 8 >= opaque and yellow_core * 2 < opaque,
				"flame yellow is only in the core (%d/%d opaque px)" % [yellow_core, opaque])
			check(deep_outer > opaque, "flame outer is deeper orange/red (%d px vs %d opaque)" % [deep_outer, opaque])
		check(flames.visibility_range_end > 0.0 and flames.visibility_range_end <= 60.0,
			"flames have a distance cutoff (%.0f m)" % flames.visibility_range_end)

	# thin smoke above the fire
	var smoke := kiln.get_node_or_null("Smoke") as CPUParticles3D
	check(smoke != null and smoke.mesh != null and smoke.amount <= 10, "thin smoke emitter above the fire (%d particles)" % (smoke.amount if smoke else 0))
	if smoke:
		var sp := _particle_profile(smoke)
		var sm := sp.material as StandardMaterial3D
		check(sm != null and sm.blend_mode == BaseMaterial3D.BLEND_MODE_MIX and sm.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED,
			"smoke is unshaded alpha-mix (not additive)")
		check(str(sp.tex_name).contains("twirl_02") or str(sp.tex_name).contains("circle_03") or str(sp.tex_name).contains("dirt_03"),
			"smoke reuses a CC0 fx texture (%s)" % str(sp.tex_name))
		check(float(sp.max_alpha) <= 0.45 and float(sp.max_alpha) > 0.05, "smoke is thin (max alpha %.2f)" % float(sp.max_alpha))
		check(smoke.lifetime >= 1.5, "smoke drifts slowly (lifetime %.1fs)" % smoke.lifetime)
		check(smoke.visibility_range_end > 0.0 and smoke.visibility_range_end <= 60.0,
			"smoke has a distance cutoff (%.0f m)" % smoke.visibility_range_end)
	# a few sparks
	var sparks := kiln.get_node_or_null("Sparks") as CPUParticles3D
	check(sparks != null and sparks.mesh != null and sparks.amount >= 2 and sparks.amount <= 12,
		"a few sparks rise from the embers (%d)" % (sparks.amount if sparks else 0))
	if sparks:
		var kp := _particle_profile(sparks)
		var km := kp.material as StandardMaterial3D
		check(km != null and km.blend_mode == BaseMaterial3D.BLEND_MODE_MIX and km.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED,
			"sparks are unshaded alpha-mix billboards")
		check(str(kp.tex_name).contains("spark_05"), "sparks reuse the CC0 fx texture spark_05.png (%s)" % str(kp.tex_name))
		check(sparks.visibility_range_end > 0.0 and sparks.visibility_range_end <= 60.0,
			"sparks have a distance cutoff (%.0f m)" % sparks.visibility_range_end)

	# --- AC-2: brew in the pot — dark, slow bubbles, faint steam -------------------------
	var brew := kiln.get_node_or_null("Brew") as MeshInstance3D
	check(brew != null and brew.mesh != null, "a brew surface sits in the pot opening")
	var brew_mat: ShaderMaterial = null
	if brew and brew.mesh:
		brew_mat = brew.material_override as ShaderMaterial
		check(brew_mat != null and brew_mat.shader != null and brew_mat.resource_name == "furnace_brew",
			"brew uses the furnace_brew shader material")
		var by := brew.position.y
		check(by > 1.08 and by < 1.2, "brew sits just below the pot rim (y %.2f)" % by)
		var disc := brew.mesh as CylinderMesh
		check(disc != null and disc.top_radius >= 0.4 and disc.top_radius <= 0.55,
			"brew disc fills the pot opening (r %.2f)" % (disc.top_radius if disc else 0.0))
		if brew_mat and brew_mat.shader:
			var bcode := brew_mat.shader.code
			check(bcode.contains("activity") and bcode.contains("bubble") and bcode.contains("TIME"),
				"brew shader has slow time-driven bubbles driven by activity")
			check(bcode.count("bubbles(") <= 2, "brew uses one sparse bubble layer (fewer rings)")
			var deep: Color = brew_mat.get_shader_parameter("deep_color")
			var brewc: Color = brew_mat.get_shader_parameter("brew_color")
			var bubblec: Color = brew_mat.get_shader_parameter("bubble_color")
			var foamc: Color = brew_mat.get_shader_parameter("foam_color")
			check(deep is Color and brewc is Color and bubblec is Color and foamc is Color, "brew colours are set")
			if deep is Color and brewc is Color and bubblec is Color and foamc is Color:
				check(deep.r > deep.g and deep.g > deep.b and brewc.r > brewc.g and brewc.g > brewc.b
					and bubblec.r > bubblec.g and bubblec.g > bubblec.b,
					"brew is warm amber-brown, not blue-black")
				check(_lum(deep) >= 0.07 and _lum(deep) < 0.2 and _lum(brewc) > 0.15 and _lum(brewc) < 0.38,
					"brew liquid is warm amber-brown, readable but not bright (lum %.3f / %.3f)" % [_lum(deep), _lum(brewc)])
				check(_lum(bubblec) > _lum(brewc) and _lum(bubblec) < 0.55, "bubble rims are lighter amber, not bright")
				check(_lum(foamc) > _lum(bubblec) and _lum(foamc) < 0.75, "foam/ripple highlights stay warm amber")
			check(bcode.contains("EMISSION"), "brew carries a low warm emission so it stays readable at night")
			check(bcode.contains("warp") and bcode.contains("hash2") and bcode.contains("present"),
				"brew ripples and bubbles are domain-warped, sparse and uneven (no regular ring grid)")
			check(brew_mat.get_shader_parameter("noise_tex") is Texture2D, "brew swirl noise texture is set")
		check(brew.visibility_range_end > 0.0 and brew.visibility_range_end <= 60.0,
			"brew has a distance cutoff (%.0f m)" % brew.visibility_range_end)
	var steam := kiln.get_node_or_null("Steam") as CPUParticles3D
	check(steam != null and steam.mesh != null and steam.amount <= 6, "a few large soft steam puffs over the brew (%d)" % (steam.amount if steam else 0))
	if steam:
		var tp := _particle_profile(steam)
		var tm := tp.material as StandardMaterial3D
		check(tm != null and tm.blend_mode == BaseMaterial3D.BLEND_MODE_MIX and tm.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED,
			"steam is unshaded alpha-mix")
		var stex: Texture2D = tm.albedo_texture if tm else null
		check(stex is GradientTexture2D and (stex as GradientTexture2D).fill == GradientTexture2D.FILL_RADIAL
			and str(tp.tex_name).contains("puff"),
			"steam uses a soft radial puff, not the ring texture (%s)" % str(tp.tex_name))
		if stex is GradientTexture2D:
			var sg := (stex as GradientTexture2D).gradient
			check(sg != null and sg.colors[0].a > 0.5 and sg.colors[sg.get_point_count() - 1].a <= 0.01,
				"steam puff fades from opaque centre to transparent edge")
		check(int(tp.tex_name.find("circle_03")) < 0, "steam no longer uses the circle_03 hoop")
		check(float(tp.max_alpha) <= 0.15 and float(tp.max_alpha) > 0.03, "steam is faint (max alpha %.2f)" % float(tp.max_alpha))
		check(steam.scale_amount_max >= 0.3, "steam puffs are large, not dots (scale max %.2f)" % steam.scale_amount_max)
		check(steam.color.r <= 0.9, "steam is tinted soft grey, not pure white (r %.2f)" % steam.color.r)
		check(steam.lifetime >= 3.0, "steam rises slowly (lifetime %.1fs)" % steam.lifetime)
		check(steam.visibility_range_end > 0.0 and steam.visibility_range_end <= 60.0,
			"steam has a distance cutoff (%.0f m)" % steam.visibility_range_end)

	# idle vs refining: sleep heat 0.12 (Alchemy idle glow) vs 0.8 (hot refining fire)
	kiln.call("set_heat", 0.12)
	var idle_state := _heat_state(kiln)
	kiln.call("set_heat", 0.8)
	var hot_state := _heat_state(kiln)
	check(float(idle_state.brew_activity) <= 0.01 and float(hot_state.brew_activity) > 0.6,
		"brew bubbles/shimmer strengthen while refining (activity %.2f -> %.2f)" % [float(idle_state.brew_activity), float(hot_state.brew_activity)])
	check(float(idle_state.steam) > 0.1 and float(hot_state.steam) > float(idle_state.steam) + 0.4,
		"steam is faint at idle and much stronger while refining (%.2f -> %.2f)" % [float(idle_state.steam), float(hot_state.steam)])
	check(float(idle_state.flame_strength) < float(hot_state.flame_strength) and float(idle_state.light) < float(hot_state.light),
		"idle fire is cooler than a refining fire")

	# --- heat follows set_heat, on this furnace only (AC-1 + AC-3) -------------------------
	var light := kiln.get_node_or_null("FireLight") as OmniLight3D
	check(light != null and light.light_color.r > light.light_color.b and is_equal_approx(light.omni_range, 5.5),
		"kiln light is still a warm 5.5 m omni light")
	var full: Dictionary = {}
	var cold: Dictionary = {}
	if light and mouth_mat and ash_m and ember_shader:
		kiln.call("set_heat", 0.0)
		cold = _heat_state(kiln)
		kiln.call("set_heat", 1.0)
		full = _heat_state(kiln)
		check(float(full.mouth) > float(cold.mouth) and float(full.ash) > float(cold.ash)
			and float(full.ember) > float(cold.ember) and float(full.light) > float(cold.light),
			"set_heat brightens the ember cracks, ash glow, mouth and light")
		check(float(full.flame_strength) > float(cold.flame_strength) and float(full.smoke) > float(cold.smoke)
			and float(full.sparks) > float(cold.sparks),
			"brightness follows set_heat: flame tongues, smoke and sparks all rise from 0 to 1 heat")
		check(float(full.flame_strength) <= 1.0 and float(cold.flame_strength) >= 0.0, "flame strength stays in 0..1")

	# AC-3: a twin furnace's heat is untouched by the kiln's set_heat (instance materials)
	var twin2 := Herbs.Furnace.new()
	twin2.name = "IsolationKiln"
	root.add_child(twin2)
	await frames(1)
	twin2.call("set_heat", 0.35)
	kiln.call("set_heat", 0.2)
	var twin_before := _heat_state(twin2)
	var kiln_embers := kiln.get_node_or_null("Embers") as MultiMeshInstance3D
	var twin_embers := twin2.get_node_or_null("Embers") as MultiMeshInstance3D
	var kiln_flames := kiln.get_node_or_null("Flames") as CPUParticles3D
	var twin_flames := twin2.get_node_or_null("Flames") as CPUParticles3D
	var kiln_brew := kiln.get_node_or_null("Brew") as MeshInstance3D
	var twin_brew := twin2.get_node_or_null("Brew") as MeshInstance3D
	check(kiln_embers != null and twin_embers != null and kiln_embers.material_override != twin_embers.material_override,
		"ember material is per furnace (not shared)")
	check(kiln_flames != null and twin_flames != null and _flame_material(kiln_flames) != null
		and _flame_material(kiln_flames) != _flame_material(twin_flames),
		"flame billboard material is per furnace (not shared)")
	check(kiln_brew != null and twin_brew != null and kiln_brew.material_override != twin_brew.material_override,
		"brew material is per furnace (not shared)")
	check(kiln.get("mouth_mat") != twin2.get("mouth_mat") and kiln.get("ash_mat") != twin2.get("ash_mat"),
		"mouth and ash materials are per furnace")
	kiln.call("set_heat", 1.0)
	var twin_after := _heat_state(twin2)
	var untouched := true
	var changed := []
	for k in twin_before:
		if absf(float(twin_before[k]) - float(twin_after[k])) > 0.0001:
			untouched = false
			changed.append(str(k))
	check(untouched, "set_heat(1.0) on the kiln leaves a twin furnace's state untouched %s" % str(changed))
	var twin_own := _heat_state(twin2)
	twin2.call("set_heat", 0.9)
	var twin_now := _heat_state(twin2)
	check(float(twin_now.flame_strength) > float(twin_own.flame_strength) and float(twin_now.ember) > float(twin_own.ember)
		and float(twin_now.brew_activity) > float(twin_own.brew_activity),
		"the twin furnace's own set_heat still drives its fire")
	var kiln_after_twin := _heat_state(kiln)
	check(is_equal_approx(float(kiln_after_twin.flame_strength), float(full.flame_strength))
		and (full.is_empty() or is_equal_approx(float(kiln_after_twin.ember), float(full.ember))),
		"the kiln's heat is untouched by the twin's set_heat")
	var child_count := kiln.get_child_count()
	kiln.call("set_heat", 0.4)
	await frames(1)
	check(kiln.get_child_count() == child_count, "set_heat allocates no nodes (pooled emitters)")
	twin2.queue_free()
	await frames(2)

	# --- about today's size (in the kiln's own frame, before its yaw) -------------------
	var box := _aabb(kiln, kiln.global_transform.affine_inverse())
	check(box.size.y >= 0.95 and box.size.y <= 1.5, "kiln is about today's height (%.2f m)" % box.size.y)
	check(box.size.x >= 1.0 and box.size.x <= 1.8 and box.size.z >= 1.0 and box.size.z <= 1.8,
		"kiln is about today's footprint (%.2f x %.2f m)" % [box.size.x, box.size.z])
	var cx := box.get_center().x
	var cz := box.get_center().z
	check(absf(cx) < 0.15 and absf(cz) < 0.15, "kiln is centred on its origin (%.2f, %.2f)" % [cx, cz])
	check(box.position.y >= -0.12 and box.position.y <= 0.08, "hearth sits on the ground (bottom %.2f)" % box.position.y)

	# --- draw calls (frame-time budget), fallback ----------------------------------------
	var calls := _draw_calls(kiln)
	check(calls <= 12, "kiln draw calls %d <= 12 (cauldron, hearth, tufts, ash, embers, flames, brew, smoke, sparks, steam)" % calls)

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

	# --- Story 025: herbs read as shaded plants, star glint, no sphere/halo/light ----
	var herb_nodes := get_nodes_in_group("herb")
	check(herb_nodes.size() >= 42, "herb nodes present for the look checks (%d)" % herb_nodes.size())
	var ids_seen := {}
	var bad_shade: Array = []
	var bad_var: Array = []
	var no_emission: Array = []
	var white_emission: Array = []
	var no_glint: Array = []
	var bad_glint: Array = []
	var spheres: Array = []
	var lights: Array = []
	var glint_view_ok := true
	var glint_size_ok := true
	var glint_above := true
	var glint_not_disc := true
	var glint_alpha_day := 1.0
	var glint_alpha_night := 0.0
	var sample_set := false
	for h in herb_nodes:
		var node := h as Node3D
		var p: Pickup = node.get("pickup") as Pickup
		var item_id := str(node.get("item_id"))
		if p == null or p._meshes.is_empty():
			continue
		ids_seen[item_id] = int(node.get_meta("potency", 0))
		for mi in p._meshes:
			if mi.mesh == null:
				continue
			var mat := mi.material_override as StandardMaterial3D
			if mat == null or mat.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
				if not bad_shade.has(item_id):
					bad_shade.append(item_id)
				continue
			if not mat.emission_enabled:
				no_emission.append(item_id)
			elif mat.emission.r > 0.9 and mat.emission.g > 0.9 and mat.emission.b > 0.9:
				white_emission.append(item_id)
			if not mat.vertex_color_use_as_albedo or not mat.backlight_enabled or mat.metallic > 0.01:
				if not bad_shade.has(item_id):
					bad_shade.append(item_id)
			var arrays := mi.mesh.surface_get_arrays(0)
			var cols: Variant = arrays[Mesh.ARRAY_COLOR] if arrays.size() > Mesh.ARRAY_COLOR else null
			if not (cols is PackedColorArray) or (cols as PackedColorArray).is_empty():
				if not bad_var.has(item_id):
					bad_var.append(item_id)
			else:
				var glo := 9.0
				var ghi := -9.0
				var rlo := 9.0
				var rhi := -9.0
				for c in (cols as PackedColorArray):
					glo = minf(glo, c.g)
					ghi = maxf(ghi, c.g)
					rlo = minf(rlo, c.r)
					rhi = maxf(rhi, c.r)
				if ghi - glo < 0.08 or rhi - rlo < 0.05:
					if not bad_var.has(item_id):
						bad_var.append(item_id)
		var gl := node.get_node_or_null("HerbGlint") as MeshInstance3D
		if gl == null or gl.mesh == null or not (gl.mesh is QuadMesh):
			no_glint.append(item_id)
		else:
			if gl.visibility_range_end <= 0.0 or gl.visibility_range_end > 60.0:
				glint_view_ok = false
			var q := gl.mesh as QuadMesh
			if q.size.x < 0.14 or q.size.x > 0.22:
				glint_size_ok = false
			var gm := gl.material_override as StandardMaterial3D
			if gm == null or gm.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED \
					or gm.blend_mode != BaseMaterial3D.BLEND_MODE_ADD \
					or gm.billboard_mode != BaseMaterial3D.BILLBOARD_ENABLED \
					or gm.albedo_texture == null or gl.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF \
					or gm.no_depth_test:
				bad_glint.append(item_id)
			if gm != null and gm.no_depth_test:
				glint_above = false
			if gl.position.y < 0.42:
				glint_above = false
			else:
				var gtex := gm.albedo_texture
				if gtex is ImageTexture and str(gtex.resource_name).contains("glint"):
					var gi := (gtex as ImageTexture).get_image()
					var gw := gi.get_width()
					var gh := gi.get_height()
					var gcx := gw / 2
					var gcy := gh / 2
					var axis_a := gi.get_pixel(gcx + gw / 4, gcy).a
					var diag_a := gi.get_pixel(gcx + gw / 8, gcy + gh / 8).a
					var corner_a := gi.get_pixel(1, 1).a
					if axis_a <= diag_a or corner_a > 0.05:
						glint_not_disc = false
				else:
					bad_glint.append(item_id)
		for sub in node.find_children("*", "MeshInstance3D", true, false):
			if (sub as MeshInstance3D).mesh is SphereMesh:
				spheres.append(item_id)
		for lit in node.find_children("*", "Light3D", true, false):
			lights.append(item_id)
		if not sample_set and gl != null and gl.material_override is StandardMaterial3D:
			sample_set = true
			var gm2 := gl.material_override as StandardMaterial3D
			node.set_process(false)
			node.call("_refresh_glow", 1.0)
			node.call("_update_glint")
			glint_alpha_day = gm2.albedo_color.a
			node.call("_refresh_glow", 0.0)
			node.call("_update_glint")
			glint_alpha_night = gm2.albedo_color.a
			node.call("_refresh_glow", 1.0)
			node.call("_update_glint")
			node.set_process(true)
	check(ids_seen.has("mistvein_grass") and ids_seen.has("dewspring_root") and ids_seen.has("cloudgauge_fern") and ids_seen.has("palefire_bloom"),
		"all four herb kinds are placed (%s)" % str(ids_seen.keys()))
	check(bad_shade.is_empty(), "every herb leaf material is lit, cutout, backlit and non-metallic (bad: %s)" % str(bad_shade))
	check(no_emission.is_empty() and white_emission.is_empty(),
		"herbs keep only a faint grade-coloured emission, never white (%s / %s)" % [str(no_emission), str(white_emission)])
	check(bad_var.is_empty(), "every herb leaf mesh carries varied leaf colours per vertex (bad: %s)" % str(bad_var))
	var dew_entry := ItemArt.entry("dewspring_root")
	check(str(dew_entry.get("model", "")) == "fern_02" and str(dew_entry.get("source", "")) == "fern_02"
		and str(dew_entry.get("licence", "")) == "CC0",
		"dewspring_root swapped to the CC0 fern_02 plant scan (was the pale ginger root lump)")
	check(no_glint.is_empty() and bad_glint.is_empty(),
		"every herb has a star billboard glint with a glint texture (missing %s, bad %s)" % [str(no_glint), str(bad_glint)])
	check(glint_view_ok and glint_size_ok, "glint has a distance cutoff (<= 60 m) and is a 0.18 m star quad that reads at 8 m")
	check(glint_above and Herbs.HerbNode.GLINT_DEPTH_OFFSET <= 0.3,
		"glint keeps depth test on (never shines through walls/boulders) and stays above the grass by height %.2f m + <= 0.3 m (%.2f m) toward the camera" % [Herbs.HerbNode.GLINT_HEIGHT, Herbs.HerbNode.GLINT_DEPTH_OFFSET])
	check(glint_not_disc, "glint texture is a star (rays reach further than the diagonals, corners empty), not a disc")
	check(glint_alpha_night > glint_alpha_day and glint_alpha_day > 0.4 and glint_alpha_night <= 1.0,
		"glint is faint by day and brighter at night (%.2f -> %.2f)" % [glint_alpha_day, glint_alpha_night])
	check(spheres.is_empty() and lights.is_empty(),
		"no sphere mesh and no light remains around herbs (%s / %s)" % [str(spheres), str(lights)])
	var pickup_spheres := 0
	for pk in get_nodes_in_group("pickup"):
		for sub in (pk as Node).find_children("*", "MeshInstance3D", true, false):
			if (sub as MeshInstance3D).mesh is SphereMesh:
				pickup_spheres += 1
	check(pickup_spheres == 0, "no pickup in the world shows a sphere mesh (%d)" % pickup_spheres)

	# --- round 2: herbs stand ~0.35 m tall and green ones stay leaf-green ---------------
	var heights_bad: Array = []
	var green_bad: Array = []
	var leaf_blue_bad: Array = []
	var green_ids := ["mistvein_grass", "dewspring_root", "cloudgauge_fern"]
	for h in herb_nodes:
		var node := h as Node3D
		var id := str(node.get("item_id"))
		var p := node.get("pickup") as Pickup
		if p == null:
			continue
		var hh := _herb_height(node)
		if hh < 0.30 or hh > 0.42:
			heights_bad.append("%s=%.2f" % [id, hh])
		for mi in p._meshes:
			if mi == null or mi.mesh == null:
				continue
			var mat := mi.material_override as StandardMaterial3D
			if mat != null and id in green_ids:
				var c := mat.albedo_color
				if not (c.g > c.b and c.g > c.r * 0.95 and c.b <= c.g):
					green_bad.append("%s %s" % [id, c.to_html(false)])
			var arr := mi.mesh.surface_get_arrays(0)
			var cols: Variant = arr[Mesh.ARRAY_COLOR] if arr.size() > Mesh.ARRAY_COLOR else null
			if cols is PackedColorArray and (cols as PackedColorArray).size() > 0:
				var mr := 0.0
				var mg := 0.0
				var mb := 0.0
				for c in (cols as PackedColorArray):
					mr += c.r
					mg += c.g
					mb += c.b
				var nn := float((cols as PackedColorArray).size())
				if mg / nn <= mb / nn or mg / nn < (mr / nn) * 0.95:
					leaf_blue_bad.append("%s verts" % id)
	check(heights_bad.is_empty(), "every herb stands about 0.35 m tall (%s)" % str(heights_bad))
	check(green_bad.is_empty(), "green herbs have leaf-green albedo, green dominant with no uniform teal (%s)" % str(green_bad))
	check(leaf_blue_bad.is_empty(), "leaf colour variation stays green-dominant, only a slight blue-green shift (%s)" % str(leaf_blue_bad))

	# --- AC-6: day and night close-ups (windowed runs only) -----------------------------
	if DisplayServer.get_name() != "headless":
		var args := OS.get_cmdline_user_args()
		var out_dir := args[0] if args.size() >= 1 else "shots_out"
		await _shots(out_dir)

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

## Windowed close-ups into out_dir (default ./shots_out): the kiln at the mouth side and a
## view into the pot, by day and by night. Prints brightness and orange-pixel numbers.
func _shots(out_dir: String) -> void:
	var abs_dir := out_dir
	if not out_dir.is_absolute_path():
		abs_dir = ProjectSettings.globalize_path("res://").path_join(out_dir)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var kiln := get_nodes_in_group("furnace")[0] as Node3D
	if kiln == null:
		return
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
	var dn := world.get_node_or_null("DayNight")
	if dn:
		dn.set("paused", true)
		if dn.has_method("set_hour"):
			dn.call("set_hour", 12.5)
	var weather := world.get_node_or_null("Weather")
	if weather and weather.has_method("force"):
		weather.call("force", 0.0)
	kiln.call("set_heat", 0.55)
	var cam := Camera3D.new()
	cam.name = "FurnaceShotCamera"
	cam.fov = 42.0
	cam.near = 0.02
	cam.far = 300.0
	root.add_child(cam)
	var front := -kiln.global_basis.z
	front.y = 0.0
	front = front.normalized()
	var side := Vector3.UP.cross(front).normalized()
	var views := [
		# name, centre offset, camera direction (front, side, up), distance, hour, label
		["furnace_close", Vector3(0, 0.55, 0), Vector3(1.0, 0.4, 0.38), 1.9, 12.5, "hearth + fire + pot, mouth side, slightly above"],
		["furnace_pot", Vector3(0, 1.05, 0), Vector3(0.55, 0.25, 0.9), 1.45, 12.5, "looking down into the brew in the pot"],
	]
	for v in views:
		var view_name: String = str(v[0])
		var off: Vector3 = v[1]
		var dvec: Vector3 = v[2]
		var dist: float = float(v[3])
		var desc: String = str(v[5])
		var centre: Vector3 = kiln.global_position + off
		var dir := (front * dvec.x + side * dvec.y + Vector3.UP * dvec.z).normalized()
		cam.global_position = centre + dir * dist
		cam.look_at(centre, Vector3.UP)
		cam.make_current()
		for light_i in ["day", "night"]:
			var hour := 12.5 if light_i == "day" else 23.5
			if dn and dn.has_method("set_hour"):
				dn.call("set_hour", hour)
			for i in 30:
				await process_frame
			await RenderingServer.frame_post_draw
			var img := root.get_viewport().get_texture().get_image()
			if img == null:
				print("SHOT FAILED: %s_%s (no viewport image)" % [view_name, light_i])
				continue
			var path := abs_dir.path_join("%s_%s.png" % [view_name, light_i])
			img.save_png(path)
			print("SHOT: %s (%s; %s; heat 0.55; camera %.1f m from centre)" % [path, desc, light_i, dist])
			print("  brightness: %s" % _shot_stats(img))
	# herb shots (story 025 AC-2/AC-4 + round 2): one herb of each potency from 8 m
	# (camera aimed exactly at the herb, in the frame centre) and from 1.5 m looking down.
	if dn and dn.has_method("set_hour"):
		dn.call("set_hour", 12.5)
	await frames(20)
	var away := Vector3(1.0, 0.0, 0.45).normalized()
	for pot_i in [1, 2, 3]:
		var chosen: Node3D = null
		var chosen_away := away
		for h in get_nodes_in_group("herb"):
			var hn := h as Node3D
			if int(hn.get_meta("potency", 0)) != pot_i or hn.get("pickup") == null:
				continue
			var b0 := _herb_world_aabb(hn)
			var gl0 := hn.get_node_or_null("HerbGlint") as MeshInstance3D
			var star0 := gl0.global_position if gl0 != null else b0.get_center() + Vector3.UP * 0.46
			for yi in 12:
				var dir := away.rotated(Vector3.UP, TAU * float(yi) / 12.0)
				var cam_pos := b0.get_center() + dir * 8.0 + Vector3.UP * 0.9
				if _clear_view(world, cam_pos, star0) and _clear_view(world, cam_pos, b0.get_center()):
					chosen = hn
					chosen_away = dir
					break
			if chosen != null:
				break
		if chosen == null:
			print("HERB SHOT MISSING: potency %d has no live herb with a clear 8 m view" % pot_i)
			check(false, "potency %d herb exists for the shots" % pot_i)
			continue
		away = chosen_away
		var box := _herb_world_aabb(chosen)
		var centre := box.get_center()
		var glint := chosen.get_node_or_null("HerbGlint") as MeshInstance3D
		# --- 8 m view, aimed exactly at the herb centre ---
		cam.fov = 70.0
		cam.global_position = centre + away * 8.0 + Vector3.UP * 0.9
		cam.look_at(centre, Vector3.UP)
		cam.make_current()
		for i in 25:
			await process_frame
		await RenderingServer.frame_post_draw
		var img8 := root.get_viewport().get_texture().get_image()
		if img8 == null:
			print("HERB SHOT FAILED: potency %d 8m" % pot_i)
			check(false, "8 m herb shot rendered (potency %d)" % pot_i)
		else:
			var hpath := abs_dir.path_join("herb_p%d_8m.png" % pot_i)
			img8.save_png(hpath)
			var cpx := cam.unproject_position(centre)
			var w8 := float(img8.get_width())
			var h8 := float(img8.get_height())
			var px_per_m := h8 / (2.0 * 8.0 * tan(deg_to_rad(cam.fov) * 0.5))
			var quad_px := 0.0
			var star_px := cpx
			if glint != null and glint.mesh is QuadMesh:
				quad_px = (glint.mesh as QuadMesh).size.x * glint.scale.x * px_per_m
				star_px = cam.unproject_position(glint.global_position)
			var sr := _star_report(img8, star_px, quad_px)
			var peak := sr["peak"] as Vector2
			var crop_path := abs_dir.path_join("herb_p%d_8m_crop.png" % pot_i)
			var crop_desc := _save_herb_crop(img8, peak, crop_path)
			print("SHOT: %s (potency %d herb from 8.0 m, noon daylight, fov 70, aimed at herb centre %.0f,%.0f)" % [hpath, pot_i, cpx.x, cpx.y])
			print("  herb crop: %s" % _herb_crop_stats(img8, cpx, px_per_m, 8.0))
			print("  star: projected (%.1f, %.1f)  peak (%d, %d)  quad %.1f px  bright bbox %dx%d px  bright %d px  max lum %.2f  surround %.2f  crop %s" % [
				star_px.x, star_px.y, int(peak.x), int(peak.y), quad_px,
				int(sr["w"]), int(sr["h"]), int(sr["bright"]), float(sr["max"]), float(sr["surround"]), crop_desc])
			var centre_err := cpx.distance_to(Vector2(w8 * 0.5, h8 * 0.5))
			check(centre_err <= 2.0, "potency %d 8 m shot aims at the herb, it sits in the frame centre (off by %.1f px)" % [pot_i, centre_err])
			check(quad_px >= 10.0, "potency %d herb star keeps at least 10 px at 8 m (quad %.1f px)" % [pot_i, quad_px])
			var peak_err := peak.distance_to(star_px)
			check(int(sr["bright"]) >= 10 and peak_err <= maxf(8.0, quad_px * 0.8),
				"potency %d herb star glint is clearly visible at 8 m (bright %d px, peak %.1f px from star, max %.2f vs surround %.2f)" % [pot_i, int(sr["bright"]), peak_err, float(sr["max"]), float(sr["surround"])])
			check(FileAccess.file_exists(crop_path), "potency %d 200x200 star crop written (herb_p%d_8m_crop.png)" % [pot_i, pot_i])
		# --- 1.5 m view, camera aiming at the plant's own visible mass, looking down ---
		cam.fov = 50.0
		var target15 := _herb_visual_centre(chosen)
		var elev := deg_to_rad(48.0)
		cam.global_position = target15 + away * 1.5 * cos(elev) + Vector3.UP * 1.5 * sin(elev)
		cam.look_at(target15, Vector3.UP)
		cam.make_current()
		for i in 25:
			await process_frame
		await RenderingServer.frame_post_draw
		var img15 := root.get_viewport().get_texture().get_image()
		if img15 == null:
			print("HERB SHOT FAILED: potency %d 1_5m" % pot_i)
			check(false, "1.5 m herb shot rendered (potency %d)" % pot_i)
		else:
			var hpath15 := abs_dir.path_join("herb_p%d_1_5m.png" % pot_i)
			img15.save_png(hpath15)
			var px_per_m15 := float(img15.get_height()) / (2.0 * 1.5 * tan(deg_to_rad(cam.fov) * 0.5))
			var ext := _projected_extent(cam, box)
			var tpx := cam.unproject_position(target15)
			var terrs := Vector2(tpx.x - float(img15.get_width()) * 0.5, tpx.y - float(img15.get_height()) * 0.5).length()
			var galpha := 0.0
			if glint != null and glint.material_override is StandardMaterial3D:
				galpha = (glint.material_override as StandardMaterial3D).albedo_color.a
			print("SHOT: %s (potency %d herb from 1.5 m aimed at the plant, looking down, noon daylight, fov 50)" % [hpath15, pot_i])
			print("  herb crop: %s" % _herb_crop_stats(img15, tpx, px_per_m15, 1.5))
			print("  herb spans %.0f x %.0f px (%.0f%% height x %.0f%% width of frame), aim off centre %.1f px, glint alpha %.2f" % [
				ext.x, ext.y, 100.0 * ext.y / float(img15.get_height()), 100.0 * ext.x / float(img15.get_width()), terrs, galpha])
			check(terrs <= 2.0, "potency %d close-up aims at the herb itself (plant centroid %.1f px from frame centre)" % [pot_i, terrs])
			check(ext.x >= 180.0 and ext.y >= 90.0, "potency %d close-up fills a good part of the frame (%.0f x %.0f px)" % [pot_i, ext.x, ext.y])
			check(galpha <= 0.05, "potency %d glint fades out below 3 m (alpha %.2f)" % [pot_i, galpha])
	cam.queue_free()

## Brightness, warm-orange share and near-white share of a screenshot.
func _shot_stats(img: Image) -> String:
	var w := img.get_width()
	var h := img.get_height()
	var total := 0
	var lum_sum := 0.0
	var orange := 0
	var orange_lum := 0.0
	var white := 0
	for y in range(0, h, 3):
		for x in range(0, w, 3):
			var c := img.get_pixel(x, y)
			var l := _lum(c)
			lum_sum += l
			total += 1
			if l > 0.97:
				white += 1
			if c.r > c.g * 1.25 and c.r > c.b * 2.0 and c.r > 0.35:
				orange += 1
				orange_lum += l
	return "mean %.2f  orange %.1f%% (mean lum %.2f)  white %.2f%%" % [
		lum_sum / maxf(float(total), 1.0), 100.0 * float(orange) / maxf(float(total), 1.0),
		orange_lum / maxf(float(orange), 1.0), 100.0 * float(white) / maxf(float(total), 1.0)]

## True when nothing solid sits between two world points (used to pick a clear camera
## direction for the herb shots now that the glint keeps depth test on).
func _clear_view(w: Node3D, from: Vector3, to: Vector3) -> bool:
	var space := w.get_world_3d().direct_space_state
	if space == null:
		return true
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = false
	q.collide_with_bodies = true
	var exclude: Array[RID] = []
	for n in [w.get_node_or_null("Player"), w.get_node_or_null("Herbs")]:
		if n is CollisionObject3D:
			exclude.append((n as CollisionObject3D).get_rid())
	q.exclude = exclude
	return space.intersect_ray(q).is_empty()

## Screen-space bounding extent (px) of a world AABB seen through cam.
func _projected_extent(cam: Camera3D, box: AABB) -> Vector2:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for i in 8:
		var p := box.position + Vector3(float(i & 1), float((i >> 1) & 1), float((i >> 2) & 1)) * box.size
		var s := cam.unproject_position(p)
		lo = Vector2(minf(lo.x, s.x), minf(lo.y, s.y))
		hi = Vector2(maxf(hi.x, s.x), maxf(hi.y, s.y))
	return hi - lo

## Finds the star glint in a frame: searches a window around the projected glint for its
## peak, measures the surrounding ground brightness and the bright-pixel bounding box.
func _star_report(img: Image, star_px: Vector2, quad_px: float) -> Dictionary:
	var w := img.get_width()
	var h := img.get_height()
	var sx := int(round(star_px.x))
	var sy := int(round(star_px.y))
	var half := maxi(8, int(ceil(quad_px * 0.9)))
	var best := -1.0
	var peak := Vector2(sx, sy)
	for y in range(maxi(0, sy - half), mini(h, sy + half + 1)):
		for x in range(maxi(0, sx - half), mini(w, sx + half + 1)):
			var l := _lum(img.get_pixel(x, y))
			if l > best:
				best = l
				peak = Vector2(x, y)
	var r0 := float(half) * 2.0
	var r1 := r0 + 8.0
	var sur_sum := 0.0
	var sur_n := 0
	for y in range(maxi(0, int(sy - r1 - 1)), mini(h, int(sy + r1 + 2))):
		for x in range(maxi(0, int(sx - r1 - 1)), mini(w, int(sx + r1 + 2))):
			var d := Vector2(x - sx, y - sy).length()
			if d >= r0 and d <= r1:
				sur_sum += _lum(img.get_pixel(x, y))
				sur_n += 1
	var sur := sur_sum / maxf(float(sur_n), 1.0)
	var thr := sur + 0.12
	var bright := 0
	var x0 := w
	var x1 := -1
	var y0 := h
	var y1 := -1
	for y in range(maxi(0, sy - half), mini(h, sy + half + 1)):
		for x in range(maxi(0, sx - half), mini(w, sx + half + 1)):
			if _lum(img.get_pixel(x, y)) > thr:
				bright += 1
				x0 = mini(x0, x)
				x1 = maxi(x1, x)
				y0 = mini(y0, y)
				y1 = maxi(y1, y)
	return {
		"peak": peak, "max": best, "surround": sur, "bright": bright,
		"w": (x1 - x0 + 1) if bright > 0 else 0, "h": (y1 - y0 + 1) if bright > 0 else 0,
	}

## Saves a 200x200 crop of img centred on centre (clamped to the frame).
func _save_herb_crop(img: Image, centre: Vector2, path: String) -> String:
	var size := 200
	var w := img.get_width()
	var h := img.get_height()
	var cw := mini(size, w)
	var ch := mini(size, h)
	var x0 := clampi(int(round(centre.x)) - cw / 2, 0, maxi(0, w - cw))
	var y0 := clampi(int(round(centre.y)) - ch / 2, 0, maxi(0, h - ch))
	var crop := img.get_region(Rect2i(x0, y0, cw, ch))
	crop.save_png(path)
	return "%dx%d at %d,%d" % [cw, ch, x0, y0]

## Herb crop numbers around the projected herb centre: mean/max brightness inside the crop,
## the surrounding ground brightness, bright glint pixels (clearly above the surround) and the
## share of teal pixels (a teal sphere/halo would show up here).
func _herb_crop_stats(img: Image, centre: Vector2, px_per_m: float, dist: float) -> String:
	var close := dist < 4.0
	var r_crop := int(maxf(24.0, px_per_m * 0.22)) if close else int(maxf(6.0, px_per_m * 1.1))
	var r_in0 := int(round(float(r_crop) * (1.25 if close else 1.6)))
	var r_in1 := int(round(float(r_crop) * (1.65 if close else 2.3)))
	var w := img.get_width()
	var h := img.get_height()
	var cx := int(round(centre.x))
	var cy := int(round(centre.y))
	var n := 0
	var lum_sum := 0.0
	var lum_max := 0.0
	var teal := 0
	var sur_n := 0
	var sur_sum := 0.0
	for y in range(maxi(0, cy - r_in1), mini(h, cy + r_in1)):
		for x in range(maxi(0, cx - r_in1), mini(w, cx + r_in1)):
			var dx := x - cx
			var dy := y - cy
			var d := sqrt(float(dx * dx + dy * dy))
			if d > float(r_in1):
				continue
			var c := img.get_pixel(x, y)
			var l := _lum(c)
			if d <= float(r_crop):
				n += 1
				lum_sum += l
				lum_max = maxf(lum_max, l)
				if c.g > c.r * 1.12 and c.b > c.r * 1.05 and c.g > 0.3:
					teal += 1
			elif d >= float(r_in0):
				sur_n += 1
				sur_sum += l
	var sur := sur_sum / maxf(float(sur_n), 1.0)
	var bright := 0
	if n > 0:
		for y in range(maxi(0, cy - r_crop), mini(h, cy + r_crop)):
			for x in range(maxi(0, cx - r_crop), mini(w, cx + r_crop)):
				var dx2 := x - cx
				var dy2 := y - cy
				if dx2 * dx2 + dy2 * dy2 > r_crop * r_crop:
					continue
				if _lum(img.get_pixel(x, y)) > sur + 0.12:
					bright += 1
	return "crop %dpx  mean %.2f  max %.2f  surround %.2f  bright %d/%d px  teal %.1f%% (%d px)" % [
		r_crop, lum_sum / maxf(float(n), 1.0), lum_max, sur, bright, n,
		100.0 * float(teal) / maxf(float(n), 1.0), teal]
