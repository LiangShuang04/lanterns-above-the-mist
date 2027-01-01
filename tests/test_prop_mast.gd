extends SceneTree
## Beacon mast model tests: godot --headless --path . --script res://tests/test_prop_mast.gd

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(240.0).timeout.connect(func():
		push_error("Prop mast test suite timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _aabb(node: Node, xf := Transform3D.IDENTITY) -> AABB:
	var t := xf
	if node is Node3D:
		t = xf * (node as Node3D).transform
	var result := AABB()
	var have := false
	if node is MeshInstance3D and (node as MeshInstance3D).mesh:
		result = t * (node as MeshInstance3D).mesh.get_aabb()
		have = true
	for child in node.get_children():
		var box := _aabb(child, t)
		if box.size != Vector3.ZERO:
			result = result.merge(box) if have else box
			have = true
	return result

func _tri_count(node: Node) -> int:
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

func _make_mast(id: String) -> RelayMast:
	var mast := RelayMast.new()
	mast.relay_id = id
	root.add_child(mast)
	return mast

## Windowed only: close-up shots of a real spirit beacon in the game world (main.tscn,
## real terrain and lighting), unlit and lit (jade), saved into ./shots_out.
func _capture_closeups() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var out_dir := ProjectSettings.globalize_path("res://shots_out")
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)
	var gs := root.get_node_or_null("GameState")
	if gs != null:
		gs.set("autosave_enabled", false)
		gs.set("save_dir", "user://prop_mast_shots_saves")
	var scene := load("res://scenes/main.tscn") as PackedScene
	if scene == null:
		print("SHOT: cannot load res://scenes/main.tscn")
		return
	var main := scene.instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	for i in 900:
		var loading := main.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await process_frame
	for i in 16:
		await process_frame
	var day := main.get_node_or_null("DayNight")
	if day != null:
		day.set("paused", true)
		if day.has_method("set_hour"):
			day.call("set_hour", 15.5)
	var weather := main.get_node_or_null("Weather")
	if weather != null and weather.has_method("force"):
		weather.call("force", 0.0)
	for n in root.get_children():
		if n is CanvasLayer:
			(n as CanvasLayer).visible = false
	for n in main.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	for n in main.find_children("*", "Label3D", true, false):
		(n as Node3D).visible = false
	var enemies := main.get_node_or_null("Enemies")
	if enemies != null:
		enemies.process_mode = Node.PROCESS_MODE_DISABLED
	var player := main.get_node_or_null("Player") as Node3D
	if player != null:
		var pm := player.get_node_or_null("Model") as Node3D
		if pm != null:
			pm.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var mast: RelayMast = null
	var enc := main.get_node_or_null("Encounters")
	if enc != null:
		var relays: Variant = enc.get("relays")
		if relays is Dictionary:
			mast = (relays as Dictionary).get("relay_platform", null) as RelayMast
			if mast == null and not (relays as Dictionary).is_empty():
				mast = (relays as Dictionary).values()[0] as RelayMast
	if mast == null:
		print("SHOT: no relay mast found in the main world")
		main.queue_free()
		await process_frame
		return
	var base := mast.global_position
	print("SHOT: mast %s at %s (game terrain y %.3f)" % [mast.relay_id, str(base), base.y])
	var cam := Camera3D.new()
	cam.name = "MastShotCamera"
	cam.fov = 50.0
	cam.near = 0.02
	cam.far = 400.0
	root.add_child(cam)
	cam.make_current()
	var views := [
		["foot", Vector3(1.05, 0.55, 1.05), Vector3(0.0, 0.22, 0.0)],
		["pearl", Vector3(0.95, 2.15, 1.15), Vector3(0.0, 2.46, 0.0)],
		["mast", Vector3(2.60, 1.50, 2.60), Vector3(0.0, 1.35, 0.0)],
	]
	for state in ["unlit", "lit"]:
		mast.set_lit(state == "lit", true)
		for v in views:
			cam.global_position = base + (v[1] as Vector3)
			cam.look_at(base + (v[2] as Vector3), Vector3.UP)
			for i in 5:
				await process_frame
			await RenderingServer.frame_post_draw
			var img := root.get_viewport().get_texture().get_image()
			if img != null:
				var path := out_dir.path_join("beacon_%s_%s.png" % [str(v[0]), state])
				img.save_png(path)
				var total := 0.0
				var count := 0
				for py in range(0, img.get_height(), 16):
					for px in range(0, img.get_width(), 16):
						var c := img.get_pixel(px, py)
						total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
						count += 1
				print("SHOT: %s  mean=%.3f" % [path, total / maxf(1.0, float(count))])
	mast.set_lit(false)
	cam.queue_free()
	await process_frame
	main.queue_free()
	await process_frame

func _run() -> void:
	check(ResourceLoader.exists(RelayMast.MODEL_PATH), "beacon_mast.glb exists at %s" % RelayMast.MODEL_PATH)
	check(RelayMast.shared_model() != null, "RelayMast.shared_model() loads the beacon model scene")
	var a := _make_mast("a")
	var b := _make_mast("b")
	await process_frame
	# --- AC-2: one shared mesh, one model scene for every mast ---
	var model_a := a.get_node_or_null("MastModel") as Node3D
	var model_b := b.get_node_or_null("MastModel") as Node3D
	check(model_a != null and model_b != null, "both masts show the MastModel mesh (new model, not the box fallback)")
	var meshes_a: Array = model_a.find_children("*", "MeshInstance3D", true, false) if model_a != null else []
	var meshes_b: Array = model_b.find_children("*", "MeshInstance3D", true, false) if model_b != null else []
	var shared_mesh := not meshes_a.is_empty() and meshes_a.size() == meshes_b.size()
	for i in meshes_a.size():
		var ma := (meshes_a[i] as MeshInstance3D).mesh
		var mb := (meshes_b[i] as MeshInstance3D).mesh
		if ma == null or mb == null or ma.get_instance_id() != mb.get_instance_id():
			shared_mesh = false
	check(shared_mesh, "all masts share one mesh resource (%d mesh node(s))" % meshes_a.size())
	# --- AC-2: pillar foot sinks slightly into the ground; top and footprint match the old pillar ---
	var box := _aabb(model_a) if model_a != null else AABB()
	check(box.position.y <= -0.02 and box.position.y >= -0.09, "model foot sinks slightly into the ground (min y %.3f)" % box.position.y)
	check(absf(box.position.y + box.size.y - 2.725) <= 0.06, "model top stays at 2.725 m (%.3f)" % (box.position.y + box.size.y))
	check(absf(box.size.x - 0.86) <= 0.05 and absf(box.size.z - 0.86) <= 0.05, "model footprint matches today's 0.86 m (%.3f x %.3f)" % [box.size.x, box.size.z])
	check(absf(box.get_center().x) <= 0.03 and absf(box.get_center().z) <= 0.03, "model is centred on the mast axis (%.3f, %.3f)" % [box.get_center().x, box.get_center().z])
	# --- FINISH STANDARD: triangle budget, materials from the library, no flat colour ---
	var tris := _tri_count(model_a) if model_a != null else 0
	check(tris > 500 and tris <= 4000, "beacon model stays within the 4000-triangle budget (%d tris)" % tris)
	var kinds := {}
	var bad_mats: Array[String] = []
	var shared_mats := true
	for i in meshes_a.size():
		var mi := meshes_a[i] as MeshInstance3D
		var mbi := meshes_b[i] as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var mat := mi.get_surface_override_material(s)
			var mat_b := mbi.get_surface_override_material(s) if mbi != null else null
			if mat == null or mat is StandardMaterial3D and (mat as StandardMaterial3D).albedo_texture == null:
				bad_mats.append("undressed")
				continue
			if mat_b == null or mat_b.get_instance_id() != mat.get_instance_id():
				shared_mats = false
			var rn := mat.resource_name
			var kind := rn.split("_")[0]
			kinds[kind] = true
			if not (kind in ["stone", "wood"]):
				bad_mats.append(rn)
	check(bad_mats.is_empty() and kinds.has("stone") and kinds.has("wood"), "model surfaces are dressed with the Materials library stone/wood scans (%s, bad %s)" % [str(kinds.keys()), str(bad_mats)])
	check(shared_mats, "all masts share the same dressed materials")
	# --- AC-2: stones, grass tufts and moss around the foot, shared meshes/materials, distance cutoff ---
	var foot_a := a.get_node_or_null("FootDressing") as Node3D
	var foot_b := b.get_node_or_null("FootDressing") as Node3D
	var foot_meshes_a: Array = foot_a.find_children("*", "MeshInstance3D", true, false) if foot_a != null else []
	var foot_meshes_b: Array = foot_b.find_children("*", "MeshInstance3D", true, false) if foot_b != null else []
	var stone_count := 0
	var tuft_count := 0
	var moss_count := 0
	var foot_shared := foot_meshes_a.size() >= 8 and foot_meshes_a.size() == foot_meshes_b.size()
	var foot_near := true
	var foot_textured := true
	var foot_cutoff := true
	for i in foot_meshes_a.size():
		var mi := foot_meshes_a[i] as MeshInstance3D
		var mbi := foot_meshes_b[i] as MeshInstance3D if i < foot_meshes_b.size() else null
		if mi == null or mi.mesh == null:
			foot_shared = false
			continue
		var nm := String(mi.name)
		if nm.begins_with("Stone"):
			stone_count += 1
		elif nm.begins_with("Tuft"):
			tuft_count += 1
		elif nm.begins_with("Moss"):
			moss_count += 1
		if mbi == null or mbi.mesh == null or mbi.mesh.get_instance_id() != mi.mesh.get_instance_id():
			foot_shared = false
		var pos := mi.position
		var dist := Vector2(pos.x, pos.z).length()
		if dist < 0.30 or dist > 0.72 or pos.y > 0.05 or pos.y < -0.10:
			foot_near = false
		if mi.visibility_range_end <= 0.0 or mi.visibility_range_end > 60.0:
			foot_cutoff = false
		for s in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(s)
			if nm.begins_with("Tuft"):
				if mat == null or not (mat is StandardMaterial3D) or not (mat as StandardMaterial3D).vertex_color_use_as_albedo:
					foot_textured = false
				var arr := mi.mesh.surface_get_arrays(s)
				if arr.is_empty() or not (arr[Mesh.ARRAY_COLOR] is PackedColorArray) or (arr[Mesh.ARRAY_COLOR] as PackedColorArray).is_empty():
					foot_textured = false
			elif mat == null or not (mat is BaseMaterial3D) or (mat as BaseMaterial3D).albedo_texture == null:
				foot_textured = false
			var mat_b := mbi.get_active_material(s) if mbi != null and mbi.mesh != null else null
			if mat == null or mat_b == null or mat.get_instance_id() != mat_b.get_instance_id():
				foot_shared = false
	check(foot_a != null and foot_b != null and stone_count >= 3 and tuft_count >= 2 and moss_count >= 2, "foot dressing has stones, grass tufts and moss around the pillar (%d stones, %d tufts, %d moss)" % [stone_count, tuft_count, moss_count])
	check(foot_shared, "all masts share the same foot scan meshes and materials (%d pieces)" % foot_meshes_a.size())
	check(foot_near, "foot pieces ring the plinth at 0.30-0.72 m, partly sunk into the ground")
	check(foot_textured, "foot pieces are not flat colour: stones/moss keep their scan textures, grass tufts are vertex-coloured real blades")
	check(foot_cutoff, "foot pieces have a distance cutoff (%.0f m)" % RelayMast.FOOT_VISIBILITY_RANGE)
	# --- AC-1: node names, lamp, light and collider stay as today ---
	var lamp := a.get_node_or_null("Lamp") as MeshInstance3D
	var lamp_sphere := lamp.mesh as SphereMesh if lamp != null else null
	var lamp_ok := lamp != null and lamp.mesh is SphereMesh and lamp.material_override == a.lamp_mat and lamp.position.is_equal_approx(Vector3(0, 2.46, 0)) and is_equal_approx(lamp_sphere.radius, 0.14) and lamp_sphere.radial_segments >= 32 and lamp_sphere.rings >= 16
	check(lamp_ok, "Lamp pearl is a smooth SphereMesh (r 0.14, %d segments, %d rings) with lamp_mat at (0, 2.46, 0)" % [lamp_sphere.radial_segments if lamp_sphere != null else 0, lamp_sphere.rings if lamp_sphere != null else 0])
	var pearl_ok := a.lamp_mat.albedo_texture != null and a.lamp_mat.albedo_texture is NoiseTexture2D and a.lamp_mat.emission_texture == a.lamp_mat.albedo_texture and a.lamp_mat.rim_enabled and a.lamp_mat.clearcoat_enabled and a.lamp_mat.subsurf_scatter_enabled and a.lamp_mat.backlight_enabled and a.lamp_mat.roughness >= 0.25 and a.lamp_mat.roughness <= 0.5
	check(pearl_ok and RelayMast.DARK_COLOR.v >= 0.6 and RelayMast.DARK_COLOR.s <= 0.25, "pearl is milky/cloudy: pearl albedo %.2f, cloud albedo+emission texture, soft clearcoat, rim, backlight and subsurface scatter" % RelayMast.DARK_COLOR.v)
	var light := a.get_node_or_null("LampLight") as OmniLight3D
	check(light != null and light == a.light and light.position.is_equal_approx(Vector3(0, 2.46, 0)) and is_equal_approx(light.omni_range, 6.5), "LampLight stays at (0, 2.46, 0) with range 6.5")
	var col := a.get_node_or_null("CollisionShape3D") as CollisionShape3D
	check(col != null and col.shape is BoxShape3D and (col.shape as BoxShape3D).size.is_equal_approx(Vector3(0.5, 2.6, 0.5)) and col.position.is_equal_approx(Vector3(0, 1.3, 0)), "CollisionShape3D keeps the 0.5 x 2.6 x 0.5 box at (0, 1.3, 0)")
	check(a.get_node_or_null("Beacon_a") == null and a.name == "Beacon_a", "mast keeps its Beacon_<id> name")
	check(a.is_in_group("interactable") and a.is_in_group("relay_mast") and a.is_in_group("spirit_beacon"), "groups interactable, relay_mast and spirit_beacon are kept")
	check(a.collision_layer == 1 and a.collision_mask == 1 and a.is_interactable(), "collision layers and interactability are untouched")
	# --- AC-1: lit / unlit states show exactly as today ---
	var lit_color := RelayMast.LIT_COLOR
	var dark_color := RelayMast.DARK_COLOR
	var dark_ok := a.prompt() == RelayMast.PROMPT_AWAKEN and a.lamp_mat.albedo_color.is_equal_approx(dark_color) and is_equal_approx(a.lamp_mat.emission_energy_multiplier, 0.1) and is_equal_approx(a.light.light_energy, 0.0)
	a.set_lit(true, true)
	var current_ok := a.lit and a.current and a.prompt() == "" and a.lamp_mat.albedo_color.is_equal_approx(lit_color) and is_equal_approx(a.lamp_mat.emission_energy_multiplier, 3.2) and is_equal_approx(a.light.light_energy, 2.0) and a.lamp_mat.emission.is_equal_approx(lit_color)
	a.set_lit(true, false)
	var dim_ok := a.lit and not a.current and a.prompt() == RelayMast.PROMPT_CURRENT and a.lamp_mat.albedo_color.is_equal_approx(lit_color) and is_equal_approx(a.lamp_mat.emission_energy_multiplier, 1.0) and is_equal_approx(a.light.light_energy, 0.55)
	a.set_lit(false)
	var off_ok := not a.lit and not a.current and a.prompt() == RelayMast.PROMPT_AWAKEN and a.lamp_mat.albedo_color.is_equal_approx(dark_color) and is_equal_approx(a.light.light_energy, 0.0)
	check(dark_ok and current_ok and dim_ok and off_ok, "unlit / current / dim / unlit again keep today's colours and energies (%s %s %s %s)" % [str(dark_ok), str(current_ok), str(dim_ok), str(off_ok)])
	# --- AC-2: box fallback still builds when the model is missing ---
	var saved_scene := RelayMast._model_scene
	var saved_checked := RelayMast._model_checked
	RelayMast._model_scene = null
	RelayMast._model_checked = true
	var fallback := _make_mast("fallback")
	await process_frame
	var fb_model := fallback.get_node_or_null("MastModel")
	var fb_base := false
	var fb_mesh_count := 0
	for child in fallback.get_children():
		if child is MeshInstance3D:
			var mi := child as MeshInstance3D
			if mi.name == "Lamp":
				continue
			fb_mesh_count += 1
			if mi.mesh is BoxMesh and (mi.mesh as BoxMesh).size.is_equal_approx(Vector3(0.86, 0.18, 0.86)):
				fb_base = true
	check(fb_model == null and fb_base and fb_mesh_count == 7, "missing model falls back to the box pillar (base 0.86, %d mesh pieces)" % fb_mesh_count)
	check(fallback.get_node_or_null("Lamp") != null and fallback.get_node_or_null("LampLight") != null and fallback.get_node_or_null("CollisionShape3D") != null, "box fallback keeps Lamp, LampLight and CollisionShape3D")
	RelayMast._model_scene = saved_scene
	RelayMast._model_checked = saved_checked
	a.queue_free()
	b.queue_free()
	fallback.queue_free()
	await process_frame
	await process_frame
	await _capture_closeups()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
