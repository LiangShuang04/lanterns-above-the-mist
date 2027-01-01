extends SceneTree
## Story 026 (and story 020): pangolin beast skin.
## Run: godot --headless --path . --script res://tests/test_enemies_beast_skin.gd
## Shots: godot --path . --script res://tests/test_enemies_beast_skin.gd -- shots <out_dir>

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180).timeout.connect(func():
		push_error("Beast skin tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func _run() -> void:
	if Game.state():
		Game.state().set_physics_process(false)
	if Game.vitals():
		Game.vitals().reset()
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and str(args[0]).trim_prefix("--") == "shots":
		await _shots(str(args[1]) if args.size() > 1 else ".godot/shots")
		quit(0 if failures == 0 else 1)
		return
	await _checks()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func definition(id: String) -> Dictionary:
	for entry in Spawner.definitions():
		if entry is Dictionary and str((entry as Dictionary).get("id", "")) == id:
			return (entry as Dictionary).duplicate(true)
	return {}

func spawn_actor(scene: Node3D, id: String, uid: String, ground: Vector3, skin_on: bool) -> WastelandEnemy:
	var def := definition(id)
	def.loot = []
	BeastSkin.enabled = skin_on
	var script := Spawner.enemy_script(id)
	var actor := script.new() as WastelandEnemy
	actor.configure(def, uid, scene.get_node("Player") as CharacterBody3D, scene.get_node("Enemies/Navigation") as EnemyNavigation)
	scene.get_node("Enemies").add_child(actor)
	BeastSkin.enabled = true
	actor.set_physics_process(false)
	actor.global_position = ground
	actor.home = ground
	actor.model.rotation.y = 0.0
	actor.animate(0.016, 0.0)
	return actor

func surface_overrides(actor: WastelandEnemy) -> Array:
	var out: Array = []
	for node in actor.model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance == null or mesh_instance.mesh == null:
			continue
		for index in mesh_instance.mesh.get_surface_count():
			var source := mesh_instance.mesh.surface_get_material(index) as StandardMaterial3D
			var over := mesh_instance.get_surface_override_material(index)
			out.append({"mesh": mesh_instance, "index": index, "source": source, "override": over, "slot": BeastSkin.slot_for(source) if source != null else ""})
	return out

func _checks() -> void:
	var scene := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(scene)
	current_scene = scene
	await frames(4)
	var terrain := scene.get_node("Terrain") as Terrain3D
	var player := scene.get_node("Player") as CharacterBody3D
	player.set_physics_process(false)
	for enemy in get_nodes_in_group("enemy"):
		enemy.set_physics_process(false)
	var at := Vector3(3.0, 0.0, -4.0)
	at.y = float(terrain.data.get_height(at)) + 0.05
	var hound := spawn_actor(scene, "rust_hound", "skin_test_hound#0", at, true)
	var surfaces := surface_overrides(hound)
	var hide_ok := true
	var scale_ok := true
	var emissive_ok := true
	var weak_ok := true
	var weak := hound.model.find_child("weak_point", true, false) as Node3D
	var hide_count := 0
	var scale_count := 0
	for entry in surfaces:
		var over: Material = entry["override"]
		var source: StandardMaterial3D = entry["source"]
		var slot := str(entry["slot"])
		var mesh_node := entry["mesh"] as Node
		if weak != null and (mesh_node == weak or weak.is_ancestor_of(mesh_node)):
			if over is ShaderMaterial and (over as ShaderMaterial).resource_name.begins_with("beastskin_"):
				weak_ok = false
			continue
		if slot == "hide":
			hide_count += 1
			if not (over is ShaderMaterial):
				hide_ok = false
				print("  hide not shader: ", over)
			else:
				var sm := over as ShaderMaterial
				var tint: Color = sm.get_shader_parameter("tint_color")
				var ok_hide := sm.resource_name == "beastskin_hide" and float(sm.get_shader_parameter("roughness_base")) >= 0.68 and float(sm.get_shader_parameter("specular_amount")) <= 0.15 and float(sm.get_shader_parameter("moss_amount")) > 0.0 and tint.s <= 0.22
				if not ok_hide:
					print("  hide bad: name=%s rough=%s spec=%s moss=%s tint=%s" % [sm.resource_name, str(sm.get_shader_parameter("roughness_base")), str(sm.get_shader_parameter("specular_amount")), str(sm.get_shader_parameter("moss_amount")), str(tint)])
				hide_ok = hide_ok and ok_hide
		elif slot == "scale":
			scale_count += 1
			if not (over is ShaderMaterial) or (over as ShaderMaterial).resource_name != "beastskin_scale":
				scale_ok = false
		if source != null:
			var nm := source.resource_name.to_lower()
			if source.emission_enabled or "emit" in nm or "eye" in nm or "lens" in nm:
				if over is ShaderMaterial and (over as ShaderMaterial).resource_name.begins_with("beastskin_"):
					emissive_ok = false
	check(hide_count > 0 and hide_ok, "AC-3: pangolin hide is the wet stone-grey BeastSkin shader (%d hide surfaces, rough >= 0.68, low spec, moss uniform, low-sat tint)" % hide_count)
	check(scale_count > 0 and scale_ok, "AC-3: pangolin plates use the BeastSkin scale cell shader (%d scale surfaces)" % scale_count)
	check(emissive_ok, "AC-3: emissive pangolin surfaces are untouched by BeastSkin")
	check(weak_ok and weak != null, "AC-3: weak_point surfaces are untouched by BeastSkin")
	# Other beasts are not touched.
	var other := spawn_actor(scene, "heron", "skin_test_heron#0", at + Vector3(4.0, 0.0, 0.0), true)
	var other_ok := true
	for entry in surface_overrides(other):
		var over: Material = entry["override"]
		if over is ShaderMaterial and (over as ShaderMaterial).resource_name.begins_with("beastskin_"):
			other_ok = false
	check(other_ok, "AC-3: BeastSkin is not applied to other beasts (heron stays legacy)")
	other.free()
	hound.free()
	await frames(2)
	scene.queue_free()
	await frames(2)

func crop_stats(img: Image, rect: Rect2i) -> String:
	var lumas: Array[float] = []
	var sat_sum := 0.0
	var r_sum := 0.0
	var g_sum := 0.0
	var b_sum := 0.0
	var bright := 0
	var grad_sum := 0.0
	var grad_count := 0
	for y in range(maxi(rect.position.y, 1), mini(rect.end.y, img.get_height()), 2):
		for x in range(maxi(rect.position.x, 1), mini(rect.end.x, img.get_width()), 2):
			var c := img.get_pixel(x, y)
			r_sum += c.r
			g_sum += c.g
			b_sum += c.b
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			lumas.append(l)
			sat_sum += c.s
			if l > 0.62:
				bright += 1
			var n := img.get_pixel(x - 1, y)
			var ln := n.r * 0.2126 + n.g * 0.7152 + n.b * 0.0722
			var d := img.get_pixel(x, y - 1)
			var ld := d.r * 0.2126 + d.g * 0.7152 + d.b * 0.0722
			grad_sum += absf(l - ln) + absf(l - ld)
			grad_count += 1
	var count := maxf(float(lumas.size()), 1.0)
	var mean := 0.0
	for l in lumas:
		mean += l
	mean /= count
	var variance := 0.0
	for l in lumas:
		variance += (l - mean) * (l - mean)
	variance /= count
	return "mean_rgb=(%.2f,%.2f,%.2f) mean_luma=%.3f std_luma=%.3f grad=%.4f mean_sat=%.3f bright=%.1f%%" % [r_sum / count, g_sum / count, b_sum / count, mean, sqrt(variance), grad_sum / maxf(float(grad_count), 1.0), sat_sum / count, 100.0 * float(bright) / count]

func mean_diff(a: Image, b: Image, rect: Rect2i) -> float:
	var total := 0.0
	var count := 0
	for y in range(maxi(rect.position.y, 0), mini(rect.end.y, minf(a.get_height(), b.get_height())), 2):
		for x in range(maxi(rect.position.x, 0), mini(rect.end.x, minf(a.get_width(), b.get_width())), 2):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			total += absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b)
			count += 1
	return total / maxf(float(count), 1.0)

func actor_screen_rect(camera: Camera3D, actor: WastelandEnemy) -> Rect2i:
	var min_v := Vector2(1e9, 1e9)
	var max_v := Vector2(-1e9, -1e9)
	for node in actor.model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance == null or mesh_instance.mesh == null:
			continue
		var box := mesh_instance.get_aabb()
		for i in 8:
			var world_point := mesh_instance.global_transform * box.get_endpoint(i)
			if camera.is_position_behind(world_point):
				continue
			var screen_point := camera.unproject_position(world_point)
			min_v = Vector2(minf(min_v.x, screen_point.x), minf(min_v.y, screen_point.y))
			max_v = Vector2(maxf(max_v.x, screen_point.x), maxf(max_v.y, screen_point.y))
	if min_v.x > max_v.x:
		return Rect2i(0, 0, 1, 1)
	var rect_pos := Vector2i(maxi(int(min_v.x), 0), maxi(int(min_v.y), 0))
	var rect_end := Vector2i(mini(int(max_v.x), root.size.x), mini(int(max_v.y), root.size.y))
	return Rect2i(rect_pos, rect_end - rect_pos)

func scaled_copy(img: Image, w: int, h: int) -> Image:
	var copy := img.duplicate() as Image
	copy.resize(w, h, Image.INTERPOLATE_LANCZOS)
	return copy

func grid_image(images: Array, cols: int, cell_w: int, cell_h: int) -> Image:
	var rows := int(ceil(float(images.size()) / float(cols)))
	var grid := Image.create(cols * cell_w, rows * cell_h, false, Image.FORMAT_RGBA8)
	for index in images.size():
		var cell := scaled_copy(images[index] as Image, cell_w, cell_h)
		cell.convert(Image.FORMAT_RGBA8)
		grid.blit_rect(cell, Rect2i(0, 0, cell_w, cell_h), Vector2i((index % cols) * cell_w, (index / cols) * cell_h))
	return grid

func _look(camera: Camera3D, eye_dir: Vector3, center: Vector3, distance := 3.0) -> void:
	camera.global_position = center + eye_dir.normalized() * distance
	camera.look_at(center)
	camera.reset_physics_interpolation()

func _capture(scene: Node3D, label: Label, text: String, path: String) -> Image:
	label.text = text
	for i in 4:
		await process_frame
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(path)
	return img

func _spawn_old_body(scene: Node3D, ground: Vector3, provider: WastelandEnemy) -> Node3D:
	var path := ProjectSettings.globalize_path("res://.godot/old_pangolin.glb")
	if not FileAccess.file_exists(path):
		return null
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return null
	var node := doc.generate_scene(state) as Node3D
	if node == null:
		return null
	node.name = "OldPangolinBody"
	scene.add_child(node)
	node.global_position = ground
	var materials_script: Variant = provider.call("_find_script_class", "Materials")
	if materials_script is Script:
		Materials.dress(node)
		for node_child in node.find_children("*", "MeshInstance3D", true, false):
			var mesh_instance := node_child as MeshInstance3D
			if mesh_instance != null:
				mesh_instance.visibility_range_end = 70
				provider.call("_dress_mesh_instance", mesh_instance, materials_script)
	return node

func _shots(out_dir: String) -> void:
	var raw_dir := out_dir
	if not (raw_dir.begins_with("res://") or raw_dir.begins_with("user://") or raw_dir.is_absolute_path()):
		raw_dir = "res://" + raw_dir
	var dir := ProjectSettings.globalize_path(raw_dir)
	DirAccess.make_dir_recursive_absolute(dir)
	root.size = Vector2i(1280, 720)
	if Game.state():
		Game.state().set_physics_process(false)
	if Game.vitals():
		Game.vitals().reset()
	var scene := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(scene)
	current_scene = scene
	await frames(25)
	var loading := scene.get_node_or_null("Loading")
	if loading:
		loading.free()
	for layer in scene.find_children("*", "CanvasLayer", true, false):
		layer.visible = false
	var player := scene.get_node("Player") as CharacterBody3D
	player.set_physics_process(false)
	player.invulnerable = true
	var player_model := player.get_node_or_null("Model") as Node3D
	if player_model:
		player_model.visible = false
	var rig := player.get_node_or_null("CameraRig")
	if rig is Node:
		(rig as Node).set_process(false)
	for enemy in get_nodes_in_group("enemy"):
		if enemy is Node3D:
			(enemy as Node3D).visible = false
		enemy.set_physics_process(false)
	var terrain := scene.get_node("Terrain") as Terrain3D
	var camera := root.get_viewport().get_camera_3d()
	camera.reparent(scene, true)
	camera.top_level = true
	var label_layer := CanvasLayer.new()
	label_layer.name = "ShotLabels"
	scene.add_child(label_layer)
	var label := Label.new()
	label.position = Vector2(30.0, 22.0)
	label.add_theme_font_size_override("font_size", 34)
	label.add_theme_color_override("font_color", Color(1, 1, 1))
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	label.add_theme_constant_override("outline_size", 8)
	label_layer.add_child(label)
	var ground := Vector3(3.0, 0.0, -4.0)
	ground.y = float(terrain.data.get_height(ground)) + 0.05
	player.global_position = Vector3(ground.x, 0.0, ground.z + 3.0)
	player.global_position.y = float(terrain.data.get_height(player.global_position))
	var actor := spawn_actor(scene, "rust_hound", "pangolin_shots#0", ground, false)
	var old_body := _spawn_old_body(scene, ground, actor)
	print("OLD BODY %s" % ("loaded from .godot/old_pangolin.glb (main tube body)" if old_body != null else "missing; before falls back to the new body legacy"))
	if old_body != null:
		actor.visible = false
	var center := ground + Vector3(0.0, 0.52, 0.0)
	var pair_dir := Vector3(2.5, 0.75, -0.9)
	var side_dir := Vector3(1.0, 0.22, 0.0)
	var front_dir := Vector3(0.14, 0.22, -1.0)
	var back_dir := Vector3(0.14, 0.22, 1.0)

	# --- pair.png: 3 m before/after on the same actor ---
	_look(camera, pair_dir, center, 3.0)
	var before_pair := await _capture(scene, label, "BEFORE  ·  3 m", dir.path_join("pair_before.png"))
	var before_crop := actor_screen_rect(camera, actor)
	print("PAIR BEFORE got: %s" % crop_stats(before_pair, before_crop))
	# --- sheet row: side / front / back before ---
	var before_views: Array = []
	for view in [["side", side_dir], ["front", front_dir], ["back", back_dir]]:
		_look(camera, view[1], center, 3.0)
		var img := await _capture(scene, label, "BEFORE  ·  %s" % str(view[0]).to_upper(), dir.path_join("sheet_before_%s.png" % str(view[0])))
		before_views.append(img)
	BeastSkin.enabled = true
	var changed := BeastSkin.apply(actor)
	if old_body != null:
		old_body.visible = false
	actor.visible = true
	print("BeastSkin applied to %d surfaces" % changed)
	var slot_summary := {}
	for entry in surface_overrides(actor):
		var over: Material = entry["override"]
		var slot := str(entry["slot"])
		if slot == "" or over == null:
			continue
		if slot_summary.has(slot):
			continue
		if over is ShaderMaterial:
			var sm := over as ShaderMaterial
			slot_summary[slot] = "%s rough=%.2f spec=%.2f slots=%d" % [sm.resource_name, float(sm.get_shader_parameter("roughness_base")), float(sm.get_shader_parameter("specular_amount")), 0]
	for slot in slot_summary:
		var count := 0
		for entry in surface_overrides(actor):
			if str(entry["slot"]) == slot:
				count += 1
		print("  %-5s x%d %s" % [slot, count, slot_summary[slot]])
	_look(camera, pair_dir, center, 3.0)
	var after_pair := await _capture(scene, label, "AFTER  ·  3 m", dir.path_join("pair_after.png"))
	var after_crop := actor_screen_rect(camera, actor)
	print("PAIR AFTER  got: %s" % crop_stats(after_pair, after_crop))
	print("PAIR DIFF actor mean_abs=%.3f" % mean_diff(before_pair, after_pair, after_crop))
	var pair := grid_image([before_pair, after_pair], 2, 1280, 720)
	var pair_path := dir.path_join("pair.png")
	pair.save_png(pair_path)
	print("PAIR %s (%dx%d)" % [pair_path, pair.get_width(), pair.get_height()])
	# --- sheet row: side / front / back after ---
	var after_views: Array = []
	for view in [["side", side_dir], ["front", front_dir], ["back", back_dir]]:
		_look(camera, view[1], center, 3.0)
		var img := await _capture(scene, label, "AFTER  ·  %s" % str(view[0]).to_upper(), dir.path_join("sheet_after_%s.png" % str(view[0])))
		after_views.append(img)
	var sheet_images: Array = []
	sheet_images.append_array(before_views)
	sheet_images.append_array(after_views)
	var sheet := grid_image(sheet_images, 3, 640, 360)
	var sheet_path := dir.path_join("sheet.png")
	sheet.save_png(sheet_path)
	print("SHEET %s (%dx%d; 3 columns side/front/back, top before, bottom after)" % [sheet_path, sheet.get_width(), sheet.get_height()])

	# --- walk.png: 6 frames side view of the procedural leg motion ---
	_look(camera, side_dir, center, 3.0)
	var move_speed := float(actor.data.get("move_speed", 4.0))
	var step := move_speed * 0.05 * 0.9
	var walk_images: Array = []
	for frame in 6:
		actor.animate(0.05, step)
		var img := await _capture(scene, label, "WALK  ·  frame %d / 6" % (frame + 1), dir.path_join("walk_%d.png" % (frame + 1)))
		walk_images.append(img)
	var walk := grid_image(walk_images, 3, 640, 360)
	var walk_path := dir.path_join("walk.png")
	walk.save_png(walk_path)
	print("WALK %s (%dx%d)" % [walk_path, walk.get_width(), walk.get_height()])
	actor.free()
	await frames(2)
	quit(0)
