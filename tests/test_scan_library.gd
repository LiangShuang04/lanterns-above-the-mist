extends SceneTree
## tests/test_scan_library.gd — the Megascans scan library: the needs file, the runtime
## manifest, fixtures and broken files. Fixtures are generated at runtime in user://; no
## scan file is ever read from the repo (assets/megascans holds none).

const FIX_ROOT := "user://ms_scanlib_test"
const A_IDS := ["ground_grass", "ground_forest", "ground_moss", "ground_soil_rocky",
	"ground_stone_paving", "rock_cliff", "rock_formation", "rock_boulder", "rock_mossy_small",
	"fallen_trunk", "fern", "grass_clump", "grass_tall", "shrub", "roof_tile", "rock_surface",
	"wall_stone", "planks_wood"]
const A_KINDS := {"ground_grass": "terrain", "ground_forest": "terrain", "ground_moss": "terrain",
	"ground_soil_rocky": "terrain", "ground_stone_paving": "terrain", "rock_cliff": "model",
	"rock_formation": "model", "rock_boulder": "model", "rock_mossy_small": "model",
	"fallen_trunk": "model", "fern": "model", "grass_clump": "model", "grass_tall": "model",
	"shrub": "model", "roof_tile": "model", "rock_surface": "surface", "wall_stone": "surface",
	"planks_wood": "surface"}
const WANT_IDS := ["moss_patch", "leaf_decal", "crack_decal", "bamboo_stalk", "pine_tree",
	"deadwood", "tree_roots", "mushrooms", "herbs", "stone_steps", "roof_tile", "bronze",
	"pottery", "lantern", "snow", "marsh_mud", "red_leaf_ground", "cave_rock"]
## Every Poly Haven slug the hooked scripts use (world.gd, dressing.gd, materials.gd, scenery.gd).
const USED_SLUGS := ["forrest_ground_01", "coast_sand_01", "rock_face_03", "dry_ground_rocks",
	"leafy_grass", "brown_mud_leaves_01", "monastery_stone_floor", "weathered_brown_planks",
	"concrete_wall_008", "cotton_jersey", "marble_01", "mossy_rock", "rocky_terrain_02",
	"metal_plate", "rusty_metal_02", "corrugated_iron", "rough_linen", "denim_fabric",
	"fabric_pattern_07", "brown_leather", "fabric_leather_02", "trim_ruin", "rock_moss_set_01",
	"fern_02", "grass_medium_01", "namaqualand_boulder_02", "dead_tree_trunk", "shrub_02",
	"weed_plant_02", "dry_branches_medium_01", "rock_07", "old_tyre", "covered_car",
	"metal_jerrycan", "Barrel_01", "concrete_road_barrier"]

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("test_scan_library timed out")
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
	assert(d.make_dir_recursive(path.trim_prefix("user://")) == OK)

func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	assert(f != null)
	f.store_string(text)
	f.flush()

func _png(path: String, color: Color, size := 64) -> void:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(color)
	assert(img.save_png(path) == OK)

## A one-triangle glTF with an embedded buffer: (0,0,0), (s,0,0), (0,s,0).
func _gltf_triangle(s: float) -> String:
	var sp := StreamPeerBuffer.new()
	for v in [Vector3.ZERO, Vector3(s, 0, 0), Vector3(0, s, 0)]:
		sp.put_float(v.x)
		sp.put_float(v.y)
		sp.put_float(v.z)
	sp.put_u16(0)
	sp.put_u16(1)
	sp.put_u16(2)
	var data := sp.get_data_array()
	var b64 := Marshalls.raw_to_base64(data)
	return ('{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],'
		+ '"nodes":[{"mesh":0,"name":"scan"}],'
		+ '"meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1}]}],'
		+ '"buffers":[{"uri":"data:application/octet-stream;base64,%s","byteLength":%d}],'
		+ '"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36,"target":34962},'
		+ '{"buffer":0,"byteOffset":36,"byteLength":6,"target":34963}],'
		+ '"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3",'
		+ '"min":[0.0,0.0,0.0],"max":[%s,%s,0.0]},'
		+ '{"bufferView":1,"componentType":5123,"count":3,"type":"SCALAR"}]}') % [b64, data.size(), s, s]

# ------------------------------------------------------------------ cases

func _schema() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/scan_library.json"))
	check(typeof(parsed) == TYPE_DICTIONARY, "data/scan_library.json parses as JSON")
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var d: Dictionary = parsed
	check(int(d.get("version", -1)) == 1, "version is 1")
	var needs: Variant = d.get("needs", {})
	check(typeof(needs) == TYPE_DICTIONARY and not needs.is_empty(), "needs is a non-empty dictionary (%d needs)" % (needs as Dictionary).size())
	var keys_ok := true
	var kind_ok := true
	var pri_ok := true
	var match_ok := true
	var size_ok := true
	for id in needs:
		var n: Dictionary = needs[id]
		if not (n.has("kind") and n.has("replaces") and n.has("size_m") and n.has("priority") and n.has("title") and n.has("url") and n.has("match")):
			keys_ok = false
		if not String(n.get("kind", "")) in ["terrain", "surface", "model", "decal"]:
			kind_ok = false
		if not String(n.get("priority", "")) in ["A", "B", "C"]:
			pri_ok = false
		if float(n.get("size_m", 0.0)) <= 0.0:
			size_ok = false
		var m: Variant = n.get("match", null)
		if typeof(m) != TYPE_ARRAY:
			match_ok = false
		else:
			for w in m:
				if String(w) != String(w).to_lower() or String(w) == "":
					match_ok = false
	check(keys_ok, "every need has kind, replaces, size_m, priority, title, url, match")
	check(kind_ok, "every kind is terrain|surface|model|decal")
	check(pri_ok, "every priority is A|B|C")
	check(size_ok, "every size_m is positive")
	check(match_ok, "every match entry is a non-empty lowercase word")
	var a_ids := []
	for id in needs:
		if String(needs[id].get("priority", "")) == "A":
			a_ids.append(String(id))
	a_ids.sort()
	var want_a := A_IDS.duplicate()
	want_a.sort()
	check(a_ids == want_a, "the 18 priority-A ids are exactly the BATCH_A ones")
	var a_filled := true
	for id in A_IDS:
		if not needs.has(id):
			a_filled = false
			print("  A need %s is missing" % id)
			continue
		var n: Dictionary = needs[id]
		if String(n.get("title", "")) == "" or String(n.get("url", "")) == "":
			a_filled = false
			print("  A need %s lacks a title or a url" % id)
		if String(n.get("kind", "")) != String(A_KINDS.get(id, "")):
			a_filled = false
			print("  A need %s kind is %s, expected %s" % [id, n.get("kind", ""), A_KINDS.get(id, "")])
	check(a_filled, "every priority-A need carries its BATCH_A title, url and kind")
	var seen_slugs := {}
	var uniq_ok := true
	for id in needs:
		var r := String(needs[id].get("replaces", ""))
		if r == "":
			continue
		if seen_slugs.has(r):
			uniq_ok = false
			print("  slug %s is shared by %s and %s" % [r, seen_slugs[r], id])
		else:
			seen_slugs[r] = String(id)
	check(uniq_ok, "no two needs share a non-empty replaces slug")
	var known_ok := true
	for id in needs:
		var r := String(needs[id].get("replaces", ""))
		if r != "" and not USED_SLUGS.has(r):
			known_ok = false
			print("  need %s replaces unknown slug %s" % [id, r])
	check(known_ok, "every non-empty replaces is a Poly Haven slug the hooked scripts use")
	var wants_ok := true
	for id in WANT_IDS:
		if not needs.has(id) or String(needs[id].get("replaces", "x")) != "":
			wants_ok = false
			print("  want %s missing or has a replaces" % id)
	check(wants_ok, "the wanted content (moss, bamboo, pine, ... cave rock) is listed with empty replaces")

func _no_scans() -> void:
	_rm_dir(FIX_ROOT)
	_mk(FIX_ROOT + "/empty")
	ScanLibrary.set_root(FIX_ROOT + "/empty")
	check(not ScanLibrary.has_scan("ground_forest"), "no manifest: has_scan(need id) is false")
	check(not ScanLibrary.has_scan("forrest_ground_01"), "no manifest: has_scan(slug) is false")
	check(ScanLibrary.texture("ground_forest", "albedo") == null, "no manifest: texture is null")
	check(ScanLibrary.size_m("ground_forest") == 4.0, "no manifest: size_m falls back to the needs table (4.0)")
	check(ScanLibrary.size_m("nonexistent_xyz") == 2.0, "no manifest: unknown need size_m is 2.0")
	check(ScanLibrary.model_path("fern") == "", "no manifest: model_path is empty")
	check(ScanLibrary.meshes("fern").is_empty(), "no manifest: meshes is empty")
	check(ScanLibrary.multimesh("fern", [Transform3D.IDENTITY], 0.0) == null, "no manifest: multimesh is null")
	var fb := StandardMaterial3D.new()
	fb.resource_name = "my_fallback"
	check(ScanLibrary.material("nonexistent_xyz", fb) == fb, "no manifest: material returns the fallback")
	var plain: Material = ScanLibrary.material("moss_patch")
	check(plain is StandardMaterial3D and (plain as StandardMaterial3D).albedo_texture == null, "no manifest: material without a scan is a plain material")
	# The hooks keep their old answers with no manifest.
	check((Materials.get_material("stone") as BaseMaterial3D).albedo_texture != null, "no manifest: Materials still answers (stone has an albedo texture)")
	check(Dressing.ruin_material() != null, "no manifest: Dressing.ruin_material still answers")
	fb = null

func _fixtures() -> void:
	var fx := FIX_ROOT + "/fixtures"
	_rm_dir(fx)
	_mk(fx + "/ground_forest")
	_mk(fx + "/ground_grass")
	_mk(fx + "/rock_surface")
	_mk(fx + "/moss_patch")
	_mk(fx + "/fern")
	_png(fx + "/ground_forest/ground_forest_alb_h.png", Color(0.4, 0.55, 0.3))
	_png(fx + "/ground_forest/ground_forest_nrm_r.png", Color(0.5, 0.5, 0.9))
	_png(fx + "/ground_forest/ground_forest_albedo.png", Color(0.4, 0.55, 0.3))
	_png(fx + "/ground_forest/ground_forest_normal.png", Color(0.5, 0.5, 0.9))
	_png(fx + "/ground_forest/ground_forest_roughness.png", Color(0.8, 0.8, 0.8))
	_png(fx + "/ground_grass/ground_grass_alb_h.png", Color(0.5, 0.7, 0.35))
	_png(fx + "/ground_grass/ground_grass_nrm_r.png", Color(0.5, 0.5, 0.9))
	_png(fx + "/rock_surface/rock_surface_albedo.png", Color(0.55, 0.52, 0.47))
	_png(fx + "/rock_surface/rock_surface_normal.png", Color(0.5, 0.5, 0.9))
	_png(fx + "/rock_surface/rock_surface_roughness.png", Color(0.9, 0.9, 0.9))
	_png(fx + "/rock_surface/rock_surface_ao.png", Color(0.7, 0.7, 0.7))
	_png(fx + "/moss_patch/moss_patch_albedo.png", Color(0.3, 0.5, 0.25))
	_png(fx + "/moss_patch/moss_patch_opacity.png", Color(0.25, 0.25, 0.25))
	_write(fx + "/fern/lod0.gltf", _gltf_triangle(1.0))
	_write(fx + "/fern/lod1.gltf", _gltf_triangle(0.5))
	var manifest := {
		"ground_forest": {"kind": "terrain", "size_m": 4.0, "files": {
			"alb_h": "ground_forest/ground_forest_alb_h.png",
			"nrm_r": "ground_forest/ground_forest_nrm_r.png",
			"albedo": "ground_forest/ground_forest_albedo.png",
			"normal": "ground_forest/ground_forest_normal.png",
			"roughness": "ground_forest/ground_forest_roughness.png"}},
		"ground_grass": {"kind": "terrain", "files": {
			"alb_h": "ground_grass/ground_grass_alb_h.png",
			"nrm_r": "ground_grass/ground_grass_nrm_r.png"}},
		"rock_surface": {"kind": "surface", "size_m": 2.0, "files": {
			"albedo": "rock_surface/rock_surface_albedo.png",
			"normal": "rock_surface/rock_surface_normal.png",
			"roughness": "rock_surface/rock_surface_roughness.png",
			"ao": "rock_surface/rock_surface_ao.png"}},
		"moss_patch": {"kind": "decal", "size_m": 1.5, "files": {
			"albedo": "moss_patch/moss_patch_albedo.png",
			"opacity": "moss_patch/moss_patch_opacity.png"}},
		"fern": {"kind": "model", "size_m": 1.0, "files": {
			"lod0": "fern/lod0.gltf", "lod1": "fern/lod1.gltf"}},
	}
	_write(fx + "/manifest.json", JSON.stringify(manifest))
	ScanLibrary.set_root(fx)

	check(ScanLibrary.has_scan("ground_forest") and ScanLibrary.has_scan("forrest_ground_01"), "has_scan answers for the need id and the replaced slug")
	check(ScanLibrary.has_scan("fern") and not ScanLibrary.has_scan("nonexistent_xyz"), "has_scan is true for a listed need, false for an unknown one")
	var alb: Texture2D = ScanLibrary.texture("ground_forest", "alb_h")
	check(alb != null and alb.get_image() != null and alb.get_image().get_size() == Vector2i(64, 64), "texture(alb_h) loads the fixture png (64x64)")
	check(ScanLibrary.texture("forrest_ground_01", "albedo") != null, "a terrain scan also answers albedo/normal/roughness")
	check(ScanLibrary.texture("ground_forest", "roughness") != null, "texture(roughness) loads")
	check(ScanLibrary.texture("fern", "albedo") == null, "a model need has no albedo texture")
	check(ScanLibrary.texture("ground_grass", "albedo") != null, "albedo falls back to alb_h when the manifest lists only the terrain names")
	check(ScanLibrary.texture("nonexistent_xyz", "albedo") == null, "texture of an unknown need is null")
	check(ScanLibrary.size_m("ground_forest") == 4.0 and ScanLibrary.size_m("forrest_ground_01") == 4.0, "size_m reads the manifest (4.0) for id and slug")
	check(ScanLibrary.size_m("ground_grass") == 3.0, "a manifest entry without size_m falls back to the needs table (3.0)")
	check(ScanLibrary.model_path("fern").ends_with("fern/lod0.gltf"), "model_path(0) is the lod0 path")
	check(ScanLibrary.model_path("fern", 1).ends_with("fern/lod1.gltf"), "model_path(1) is the lod1 path")
	check(ScanLibrary.model_path("fern", 2) == "", "model_path of a missing lod is empty")
	check(ScanLibrary.model_path("ground_forest") == "", "model_path of a texture need is empty")
	var ms: Array = ScanLibrary.meshes("fern")
	check(ms.size() == 1 and (ms[0] as Dictionary).has("mesh") and (ms[0] as Dictionary).has("local"), "meshes() returns {mesh, local} for the lod0 gltf")
	var rm: Material = ScanLibrary.material("rock_surface")
	check(rm is StandardMaterial3D and (rm as StandardMaterial3D).albedo_texture != null and (rm as StandardMaterial3D).normal_enabled and (rm as StandardMaterial3D).roughness_texture != null and (rm as StandardMaterial3D).ao_enabled, "material() builds a scan material (albedo, normal, roughness, ao)")
	var dm: Material = ScanLibrary.material("moss_patch")
	check(dm is StandardMaterial3D and (dm as StandardMaterial3D).transparency == BaseMaterial3D.TRANSPARENCY_ALPHA, "material() of a decal is transparent")
	var da_img: Image = (dm as StandardMaterial3D).albedo_texture.get_image()
	check(da_img != null and da_img.get_pixel(0, 0).a < 0.9, "the opacity map is folded into the albedo alpha (a=%.2f)" % da_img.get_pixel(0, 0).a)
	var fm: Material = ScanLibrary.material("fern")
	check(fm is StandardMaterial3D and String(fm.resource_name).begins_with("plain_"), "a model without textures falls through to a plain material")
	fm = null
	var tfs: Array[Transform3D] = []
	for i in 4:
		tfs.append(Transform3D(Basis(), Vector3(float(i) * 2.0, 0, 0)))
	var mm0: Node3D = ScanLibrary.multimesh("fern", tfs, 0.0)
	check(mm0 != null and mm0.get_child_count() == 1, "multimesh without a visibility end has one MultiMeshInstance3D (lod0)")
	if mm0 and mm0.get_child_count() == 1:
		var mmi0: MultiMeshInstance3D = mm0.get_child(0) as MultiMeshInstance3D
		check(mmi0 != null and mmi0.multimesh != null and mmi0.multimesh.instance_count == 4 and mmi0.multimesh.mesh is ArrayMesh, "the multimesh holds every transform on an ArrayMesh")
		check(mmi0.visibility_range_end == 0.0, "without a visibility end the instance is always visible")
		var aabb: AABB = mmi0.multimesh.mesh.get_aabb()
		check(absf(aabb.position.y) < 0.001 and absf(aabb.position.x + aabb.size.x * 0.5) < 0.001, "the scan sits centred with its bottom on y=0 (%s)" % aabb)
		mm0.free()
	var mm1: Node3D = ScanLibrary.multimesh("fern", tfs, 30.0)
	check(mm1 != null and mm1.get_child_count() == 2, "multimesh with a visibility end has one instance per LOD")
	if mm1 and mm1.get_child_count() == 2:
		var a0: MultiMeshInstance3D = mm1.get_child(0) as MultiMeshInstance3D
		var a1: MultiMeshInstance3D = mm1.get_child(1) as MultiMeshInstance3D
		check(a0.name == "lod0" and a0.visibility_range_end == 30.0, "lod0 covers 0..30 m")
		check(a1.name == "lod1" and a1.visibility_range_begin == 30.0 and a1.visibility_range_end == 60.0, "lod1 covers 30..60 m")
		check((a1.multimesh.mesh.get_aabb().size.x) < (a0.multimesh.mesh.get_aabb().size.x), "lod1 really is the lighter mesh")
		mm1.free()
	check(ScanLibrary.multimesh("ground_forest", tfs, 10.0) == null, "multimesh of a texture need is null")
	check(ScanLibrary.multimesh("fern", [], 10.0) == null, "multimesh with no transforms is null")

func _broken() -> void:
	var bx := FIX_ROOT + "/broken"
	_rm_dir(bx)
	_mk(bx)
	_write(bx + "/manifest.json", "[]")
	ScanLibrary.set_root(bx)
	check(not ScanLibrary.has_scan("fern"), "a manifest that is not a dictionary disables the library without a crash")
	check(ScanLibrary.texture("fern", "albedo") == null and ScanLibrary.model_path("fern") == "", "a broken manifest answers null/empty")
	var manifest := {
		"broken_need": {"kind": "surface", "size_m": 2.0, "files": {
			"albedo": "nowhere/x.png", "normal": "nowhere/x.png", "roughness": "nowhere/x.png", "lod0": "nowhere/lod.gltf"}},
		"half_need": {"kind": "model", "files": "not a dictionary"},
		"gltf_need": {"kind": "model", "size_m": 1.0, "files": {"lod0": "gltf_need/bad.gltf"}},
		"png_need": {"kind": "surface", "size_m": 1.0, "files": {"albedo": "png_need/empty.png"}},
	}
	_write(bx + "/manifest.json", JSON.stringify(manifest))
	_mk(bx + "/gltf_need")
	_mk(bx + "/png_need")
	_write(bx + "/gltf_need/bad.gltf", "this is not a gltf file")
	var f := FileAccess.open(bx + "/png_need/empty.png", FileAccess.WRITE)
	f.flush()
	f = null
	ScanLibrary.set_root(bx)  # re-read the new manifest
	check(ScanLibrary.has_scan("broken_need"), "a listed need is known even when its files are missing")
	check(ScanLibrary.texture("broken_need", "albedo") == null, "a missing texture file falls back to null")
	check(ScanLibrary.model_path("broken_need") == "", "a missing lod file gives an empty model_path")
	check(ScanLibrary.material("broken_need", null) is StandardMaterial3D, "material of missing files is still a material")
	check(ScanLibrary.texture("half_need", "albedo") == null and ScanLibrary.model_path("half_need") == "", "a half-listed entry (files not a dictionary) falls back silently")
	check(ScanLibrary.size_m("half_need") == 2.0, "a half-listed entry falls back to the default size")
	check(ScanLibrary.model_path("gltf_need").ends_with("gltf_need/bad.gltf"), "model_path only checks the file exists")
	check(ScanLibrary.meshes("gltf_need").is_empty(), "a broken gltf loads no meshes")
	check(ScanLibrary.multimesh("gltf_need", [Transform3D.IDENTITY], 0.0) == null, "a broken gltf gives no multimesh")
	check(ScanLibrary.texture("png_need", "albedo") == null, "a zero-byte png falls back to null")

func _run() -> void:
	_schema()
	_no_scans()
	_fixtures()
	_broken()
	ScanLibrary.set_root(ScanLibrary.DEFAULT_ROOT)
	_rm_dir(FIX_ROOT)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)