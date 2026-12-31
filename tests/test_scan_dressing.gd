extends SceneTree
## tests/test_scan_dressing.gd — review fixes F4 (Dressing.ruin_material keeps the
## trim-sheet shader on the purpose-built trim sheet, never feeds a plain wall scan to it)
## and F11 (Dressing.paint_ground resolves terrain control ids by layer name, like
## GroundPaint). Fixtures are generated under user://; no scan file is read from the repo.

const FIX_ROOT := "user://ms_fixdress_test"
const TRIM_DIR := "res://assets/polyhaven/textures/trim_ruin"

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("test_scan_dressing timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

# ------------------------------------------------------------------ helpers

func _rm_dir(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	for sub in d.get_directories():
		_rm_dir(path.path_join(sub))

func _mk(path: String) -> void:
	var d := DirAccess.open("user://")
	assert(d != null)
	assert(d.make_dir_recursive(path.trim_prefix("user://")) == OK or DirAccess.dir_exists_absolute(path))

func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	assert(f != null)
	f.store_string(text)
	f.flush()

func _png(path: String, color: Color, size := 16) -> void:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(color)
	assert(img.save_png(path) == OK)

# ------------------------------------------------------------------ F4: ruin material

func _ruin_material_keeps_trim_sheet() -> void:
	var empty := FIX_ROOT + "/empty"
	_rm_dir(empty)
	_mk(empty)
	# Failing state A: a Megascans manifest wall scan for the wall_stone need (replaces
	# trim_ruin): albedo, normal, roughness and ao, no trimmed halves.
	var fx := FIX_ROOT + "/manifest_wall"
	_rm_dir(fx)
	_mk(fx + "/wall_stone")
	_png(fx + "/wall_stone/albedo.png", Color(1.0, 0.0, 0.0))
	_png(fx + "/wall_stone/normal.png", Color(0.5, 0.5, 1.0))
	_png(fx + "/wall_stone/roughness.png", Color(0.5, 0.5, 0.5))
	_png(fx + "/wall_stone/ao.png", Color(1.0, 1.0, 1.0))
	_write(fx + "/manifest.json", JSON.stringify({"wall_stone": {"kind": "surface", "size_m": 2.7, "files": {
		"albedo": "wall_stone/albedo.png", "normal": "wall_stone/normal.png",
		"roughness": "wall_stone/roughness.png", "ao": "wall_stone/ao.png"}}}))
	# Failing state B: the fetched CC0 wall scan (japanese_stone_wall) with no manifest.
	var cc := FIX_ROOT + "/cc0_wall"
	_rm_dir(cc)
	_mk(cc + "/textures/japanese_stone_wall")
	_png(cc + "/textures/japanese_stone_wall/japanese_stone_wall_diff_1k.png", Color(0.6, 0.6, 0.5))
	_png(cc + "/textures/japanese_stone_wall/japanese_stone_wall_nor_gl_1k.png", Color(0.5, 0.5, 1.0))
	_png(cc + "/textures/japanese_stone_wall/japanese_stone_wall_arm_1k.png", Color(1.0, 0.8, 0.0))
	_ruin_case("manifest wall scan", fx, empty)
	_ruin_case("cc0 wall scan", empty, cc)
	ScanLibrary.set_root(ScanLibrary.DEFAULT_ROOT)
	ScanLibrary.set_cc0_root(ScanLibrary.CC0_DEFAULT_ROOT)

func _ruin_case(label: String, root_dir: String, cc0_dir: String) -> void:
	ScanLibrary.set_root(root_dir)
	ScanLibrary.set_cc0_root(cc0_dir)
	var scan_alb := ScanLibrary.texture("trim_ruin", "albedo")
	check(scan_alb != null, "%s: precondition: a non-trim wall scan answers texture(trim_ruin, albedo)" % label)
	var mat := Dressing.ruin_material()
	var trim_diff := TRIM_DIR + "/trim_ruin_diff.png"
	if ResourceLoader.exists(trim_diff):
		check(mat is ShaderMaterial, "%s: ruin material is the trim-sheet ShaderMaterial" % label)
		if mat is ShaderMaterial:
			var sm := mat as ShaderMaterial
			check(sm.shader != null and sm.shader.resource_path == "res://shaders/ruin.gdshader", "%s: ruin shader is used" % label)
			var alb := sm.get_shader_parameter("albedo_tex") as Texture2D
			check(alb != null and alb != scan_alb and alb.resource_path == trim_diff, "%s: albedo_tex is the trim sheet, not the wall scan" % label)
			var nor := sm.get_shader_parameter("normal_tex") as Texture2D
			check(nor != null and nor.resource_path == TRIM_DIR + "/trim_ruin_nor_gl.png", "%s: normal_tex is the trim sheet normal map" % label)
			var arm := sm.get_shader_parameter("arm_tex") as Texture2D
			check(arm != null and arm.resource_path == TRIM_DIR + "/trim_ruin_arm.png", "%s: arm_tex carries the trim sheet roughness/AO (not left white)" % label)
			check(absf(float(sm.get_shader_parameter("metres")) - 2.7) < 0.001, "%s: metres is the trim sheet's 2.7 m tile" % label)
	else:
		check(mat is StandardMaterial3D, "%s: without the trim sheet the ruin falls back to plain stone, never the wall scan" % label)

# ------------------------------------------------------------------ F11: paint_ground ids

func _make_terrain(layer_names: Array[String]) -> Terrain3D:
	var terrain := Terrain3D.new()
	terrain.region_size = 64
	terrain.free_editor_textures = false
	root.add_child(terrain)
	for x in range(-1, 1):
		for z in range(-1, 1):
			terrain.data.add_region_blank(Vector2i(x, z), false)
	for i in layer_names.size():
		var t := Terrain3DTextureAsset.new()
		t.name = layer_names[i]
		terrain.assets.set_texture_asset(i, t)
	return terrain

func _paint_ground_slots() -> void:
	var rects: Array[Rect2] = []
	# 1. Layers compacted in a different order than world.gd's list: grass has the low slot,
	#    forest floor and rocky sit higher. Ids must follow the names, not the numbers.
	var t1 := _make_terrain(["grass", "forest floor", "rocky"])
	var forest1 := Dressing.layer_slot(t1, Dressing.GROUND_FOREST_LAYER)
	var rocky1 := Dressing.layer_slot(t1, Dressing.GROUND_ROCKY_LAYER)
	var grass1 := Dressing.layer_slot(t1, "grass")
	check(forest1 == 1 and rocky1 == 2 and grass1 == 0, "layer_slot finds compacted layers by name (forest %d, rocky %d, grass %d)" % [forest1, rocky1, grass1])
	Dressing.paint_ground(t1, rects)
	var wrong_ids := 0
	var track_ok := true
	var track_n := 0
	var stony_n := 0
	for x in range(0, 64):
		for z in range(0, 64):
			var p := Vector3(x, 0, z)
			var base := t1.data.get_control_base_id(p)
			var over := t1.data.get_control_overlay_id(p)
			if base != forest1 and base != rocky1:
				wrong_ids += 1
			if over != forest1 and over != rocky1:
				wrong_ids += 1
			var on_track := absf(z - Dressing.track_z(x)) < 0.6
			if on_track:
				track_n += 1
				if base != rocky1 or over != forest1:
					track_ok = false
			elif base == forest1 and over == rocky1 and t1.data.get_control_blend(p) > 0.1:
				stony_n += 1
	check(wrong_ids == 0, "compacted layers: every painted cell uses the forest/rocky slots (never grass); %d bad ids" % wrong_ids)
	check(track_n > 0 and track_ok, "compacted layers: track cells use base=rocky (%d), overlay=forest (%d) [%d cells]" % [rocky1, forest1, track_n])
	check(stony_n > 0, "compacted layers: stony patches use base=forest (%d), overlay=rocky (%d) [%d cells]" % [forest1, rocky1, stony_n])
	t1.queue_free()

	# 2. Partial fetch: the rocky layer was skipped, grass packed into slot 1 (the old
	#    hardcoded id 1). Paint must stay on forest floor, never paint the grass slot.
	var t2 := _make_terrain(["forest floor", "grass"])
	check(Dressing.layer_slot(t2, Dressing.GROUND_ROCKY_LAYER) == -1, "rocky missing: layer_slot(rocky) is -1")
	Dressing.paint_ground(t2, rects)
	var off_forest := 0
	for x in range(0, 64):
		for z in range(0, 64):
			var p := Vector3(x, 0, z)
			if t2.data.get_control_base_id(p) != 0 or t2.data.get_control_overlay_id(p) != 0:
				off_forest += 1
	check(off_forest == 0, "rocky missing: every painted cell stays on forest floor slot 0, never the grass slot 1 (%d off)" % off_forest)
	t2.queue_free()

	# 3. Forest floor missing: paint leaves the controls alone (GroundPaint bails too).
	var t3 := _make_terrain(["grass", "rocky"])
	check(Dressing.layer_slot(t3, Dressing.GROUND_FOREST_LAYER) == -1, "forest missing: layer_slot(forest floor) is -1")
	var probe := Vector3(10, 0, 5)
	t3.data.set_control_base_id(probe, 1)
	t3.data.set_control_overlay_id(probe, 1)
	t3.data.set_control_blend(probe, 0.5)
	Dressing.paint_ground(t3, rects)
	var kept_blend := absf(t3.data.get_control_blend(probe) - 0.5) < 0.01
	check(t3.data.get_control_base_id(probe) == 1 and t3.data.get_control_overlay_id(probe) == 1 and kept_blend, "forest missing: paint_ground leaves existing control ids and blends untouched (got %d/%d blend %.4f)" % [t3.data.get_control_base_id(probe), t3.data.get_control_overlay_id(probe), t3.data.get_control_blend(probe)])
	t3.queue_free()

func _run() -> void:
	_ruin_material_keeps_trim_sheet()
	_paint_ground_slots()
	ScanLibrary.set_root(ScanLibrary.DEFAULT_ROOT)
	ScanLibrary.set_cc0_root(ScanLibrary.CC0_DEFAULT_ROOT)
	_rm_dir(FIX_ROOT)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
