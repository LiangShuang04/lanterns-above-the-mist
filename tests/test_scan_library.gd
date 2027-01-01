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

## A two-material glTF: one mesh, two primitives, same triangle, materials mat_a / mat_b.
func _gltf_two_mats(s: float) -> String:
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
		+ '"materials":[{"name":"mat_a","pbrMetallicRoughness":{"baseColorFactor":[1.0,0.0,0.0,1.0]}},'
		+ '{"name":"mat_b","pbrMetallicRoughness":{"baseColorFactor":[0.0,0.0,1.0,1.0]}}],'
		+ '"meshes":[{"primitives":['
		+ '{"attributes":{"POSITION":0},"indices":1,"material":0},'
		+ '{"attributes":{"POSITION":0},"indices":1,"material":1}]}],'
		+ '"buffers":[{"uri":"data:application/octet-stream;base64,%s","byteLength":%d}],'
		+ '"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36,"target":34962},'
		+ '{"buffer":0,"byteOffset":36,"byteLength":6,"target":34963}],'
		+ '"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3",'
		+ '"min":[0.0,0.0,0.0],"max":[%s,%s,0.0]},'
		+ '{"bufferView":1,"componentType":5123,"count":3,"type":"SCALAR"}]}') % [b64, data.size(), s, s]

## A one-triangle glTF with normals, tangents, UVs and a textured wet-rock material
## (arm.png is the metallicRoughness + occlusion map, rough green 0.30).
func _gltf_textured(s: float) -> String:
	var sp := StreamPeerBuffer.new()
	for v in [Vector3.ZERO, Vector3(s, 0, 0), Vector3(0, s, 0)]:
		sp.put_float(v.x)
		sp.put_float(v.y)
		sp.put_float(v.z)
	for i in 3:
		sp.put_float(0.0)
		sp.put_float(0.0)
		sp.put_float(1.0)
	for i in 3:
		sp.put_float(1.0)
		sp.put_float(0.0)
		sp.put_float(0.0)
		sp.put_float(1.0)
	for uv in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)]:
		sp.put_float(uv.x)
		sp.put_float(uv.y)
	sp.put_u16(0)
	sp.put_u16(1)
	sp.put_u16(2)
	var data := sp.get_data_array()
	var b64 := Marshalls.raw_to_base64(data)
	return ('{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],'
		+ '"nodes":[{"mesh":0,"name":"scan"}],'
		+ '"images":[{"uri":"arm.png"},{"uri":"diff.png"},{"uri":"nor.png"}],'
		+ '"samplers":[{"magFilter":9729,"minFilter":9987}],'
		+ '"textures":[{"sampler":0,"source":0},{"sampler":0,"source":1},{"sampler":0,"source":2}],'
		+ '"materials":[{"name":"wet_rock","pbrMetallicRoughness":{"baseColorTexture":{"index":1},'
		+ '"metallicFactor":0.0,"roughnessFactor":0.30,"metallicRoughnessTexture":{"index":0}},'
		+ '"normalTexture":{"index":2},"occlusionTexture":{"index":0},"doubleSided":true}],'
		+ '"meshes":[{"primitives":[{"attributes":{"POSITION":0,"NORMAL":1,"TANGENT":2,"TEXCOORD_0":3},'
		+ '"indices":4,"material":0}]}],'
		+ '"buffers":[{"uri":"data:application/octet-stream;base64,%s","byteLength":%d}],'
		+ '"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36,"byteStride":12,"target":34962},'
		+ '{"buffer":0,"byteOffset":36,"byteLength":36,"byteStride":12,"target":34962},'
		+ '{"buffer":0,"byteOffset":72,"byteLength":48,"byteStride":16,"target":34962},'
		+ '{"buffer":0,"byteOffset":120,"byteLength":24,"byteStride":8,"target":34962},'
		+ '{"buffer":0,"byteOffset":144,"byteLength":6,"target":34963}],'
		+ '"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3",'
		+ '"min":[0.0,0.0,0.0],"max":[%s,%s,0.0]},'
		+ '{"bufferView":1,"componentType":5126,"count":3,"type":"VEC3"},'
		+ '{"bufferView":2,"componentType":5126,"count":3,"type":"VEC4"},'
		+ '{"bufferView":3,"componentType":5126,"count":3,"type":"VEC2"},'
		+ '{"bufferView":4,"componentType":5123,"count":3,"type":"SCALAR"}]}') % [b64, data.size(), s, s]

# ------------------------------------------------------------------ cases

func _cc0_sizes() -> void:
	var text := FileAccess.get_file_as_string("res://tools/fetch_assets.py")
	var start := text.find("TEXTURES = {")
	var end := text.find("\n}", start)
	check(start >= 0 and end > start, "F2: fetch_assets.py TEXTURES table is readable")
	var widths := {}
	if start >= 0 and end > start:
		var block := text.substr(start, end - start)
		var re := RegEx.new()
		re.compile("\"([A-Za-z0-9_]+)\"\\s*:\\s*([0-9.]+)")
		for m in re.search_all(block):
			widths[m.get_string(1)] = float(m.get_string(2))
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/scan_library.json"))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var needs: Dictionary = (parsed as Dictionary).get("needs", {}) as Dictionary
	var ok := not widths.is_empty()
	var checked := 0
	for id in needs:
		var n: Dictionary = needs[id]
		var cs := String(n.get("cc0", ""))
		if cs == "" or not widths.has(cs):
			continue
		checked += 1
		var v: Variant = n.get("cc0_size_m", null)
		if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
			ok = false
			print("  need %s has cc0 %s but no cc0_size_m" % [id, cs])
		elif absf(float(v) - float(widths[cs])) > 0.001:
			ok = false
			print("  need %s cc0_size_m %s != TEXTURES[%s] %s" % [id, str(v), cs, str(widths[cs])])
	check(ok and checked > 0, "F2: every need whose cc0 slug is in fetch_assets TEXTURES has cc0_size_m equal to that tile width (%d needs)" % checked)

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
	var kept := needs.get("ground_stone_paving", {}) as Dictionary
	check(String(kept.get("replaces", "")) == "monastery_stone_floor" and String(kept.get("cc0", "x")) == "", "monastery_stone_floor paving is kept (no cc0 swap)")
	var gf := needs.get("ground_forest", {}) as Dictionary
	check(String(gf.get("cc0", "x")) == "", "ground_forest cc0 is off: the original forest floor stays in the start area")
	var gfh := needs.get("ground_forest_high", {}) as Dictionary
	check(String(gfh.get("cc0", "")) == "forest_floor" and String(gfh.get("kind", "")) == "terrain" and String(gfh.get("replaces", "x")) == "", "forest_floor stays pinned on the ground_forest_high need for higher ground")
	_pins_and_cc0(needs)

func _pins_and_cc0(needs: Dictionary) -> void:
	var pins_parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://tools/cc0_pins.json"))
	check(typeof(pins_parsed) == TYPE_DICTIONARY, "tools/cc0_pins.json parses as JSON")
	var pfiles: Dictionary = {}
	var budget := 0.0
	if typeof(pins_parsed) == TYPE_DICTIONARY:
		var pd: Dictionary = pins_parsed
		check(int(pd.get("version", -1)) == 1, "tools/cc0_pins.json version is 1")
		var fv: Variant = pd.get("files", {})
		if typeof(fv) == TYPE_DICTIONARY:
			pfiles = fv
		budget = float(pd.get("budget_bytes", 0.0))
		check(budget > 0.0 and budget <= 1073741824.0, "budget_bytes is at most 1 GiB")
	check(not pfiles.is_empty(), "tools/cc0_pins.json lists pinned files (%d)" % pfiles.size())
	var pins_ok := true
	var total := 0
	var forbidden := ["pine_tree_01", "fir_tree_01", "pine_sapling_medium", "tree_small_02"]
	var forbidden_hit := false
	for rel in pfiles:
		var e: Dictionary = pfiles[rel]
		var url := String(e.get("url", ""))
		var md5 := String(e.get("md5", ""))
		var rs := String(rel)
		var safe := not rs.begins_with("/") and not rs.contains("..") and not rs.contains("\\")
		if not (url.begins_with("https://dl.polyhaven.org/") and md5.length() == 32 and md5 == md5.to_lower() and safe):
			pins_ok = false
			print("  bad pin: %s" % rs)
		var sz := int(e.get("size", -1))
		if sz < 0:
			pins_ok = false
		else:
			total += sz
		for bad in forbidden:
			if rs.contains(String(bad)):
				forbidden_hit = true
	check(pins_ok, "every pin has a Poly Haven URL, a lowercase md5, a size and a safe relative path")
	check(total > 0 and float(total) <= budget, "pinned total %.1f MB is within the %.0f MB budget" % [total / 1e6, budget / 1e6])
	check(not forbidden_hit, "the too-big tree slugs (pine_tree_01, fir_tree_01, pine_sapling_medium, tree_small_02) are not fetched")
	var want_assets := ["forest_floor", "forest_leaves_02", "japanese_stone_wall", "mossy_stone_wall",
		"worn_mossy_plasterwall", "grey_roof_tiles_02", "mossy_cobblestone", "cliff_side",
		"rock_face_04", "mud_forest", "snow_02", "dry_decay_leaves", "boulder_01", "rock_face_01",
		"mountainside", "rock_moss_set_02", "tree_stump_01", "root_cluster_01", "moss_01",
		"shrub_03", "grass_medium_02", "nettle_plant", "periwinkle_plant", "pine_sapling_small",
		"ceramic_vase_02", "brass_pot_01", "wooden_bucket_01", "stone_fire_pit"]
	var missing_assets: Array = []
	for a in want_assets:
		var found := false
		for rel in pfiles:
			if String(rel).begins_with("textures/%s/" % a) or String(rel).begins_with("models/%s/" % a):
				found = true
				break
		if not found:
			missing_assets.append(a)
	check(missing_assets.is_empty(), "all 28 new CC0 assets are pinned%s" % ["" if missing_assets.is_empty() else ": " + ", ".join(missing_assets)])
	var cc0_ok := true
	var cc0_pins_ok := true
	var seen_cc0 := {}
	for id in needs:
		var n: Dictionary = needs[id]
		var cv: Variant = n.get("cc0", null)
		if typeof(cv) != TYPE_STRING:
			cc0_ok = false
			print("  need %s has no cc0 string" % id)
			continue
		var cs := String(cv)
		if cs == "":
			continue
		if seen_cc0.has(cs):
			cc0_ok = false
			print("  cc0 slug %s shared by %s and %s" % [cs, seen_cc0[cs], id])
		seen_cc0[cs] = String(id)
		var found2 := false
		for rel in pfiles:
			if String(rel).begins_with("textures/%s/" % cs) or String(rel).begins_with("models/%s/" % cs):
				found2 = true
				break
		if not found2:
			cc0_pins_ok = false
			print("  cc0 slug %s (need %s) has no pin" % [cs, id])
	check(cc0_ok, "every need has a cc0 string and no cc0 slug is shared")
	check(cc0_pins_ok, "every cc0 slug is pinned in tools/cc0_pins.json")
	var unattached: Array = []
	for a in want_assets:
		# mud_forest is fetched but deliberately not attached: ground_mud keeps the original brown_mud_leaves_01.
		if not seen_cc0.has(a) and a != "mud_forest":
			unattached.append(a)
	check(unattached.is_empty(), "every new CC0 asset is attached to a need (except mud_forest)%s" % ["" if unattached.is_empty() else ": " + ", ".join(unattached)])

func _no_scans() -> void:
	_rm_dir(FIX_ROOT)
	_mk(FIX_ROOT + "/empty")
	_mk(FIX_ROOT + "/empty_cc0")
	ScanLibrary.set_root(FIX_ROOT + "/empty")
	ScanLibrary.set_cc0_root(FIX_ROOT + "/empty_cc0")
	check(not ScanLibrary.has_scan("ground_forest"), "no manifest, no cc0: has_scan(need id) is false")
	check(not ScanLibrary.has_scan("forrest_ground_01"), "no manifest, no cc0: has_scan(slug) is false")
	check(not ScanLibrary.has_scan("trim_ruin"), "no cc0 files: has_scan(wall need) is false")
	check(ScanLibrary.texture("ground_forest", "albedo") == null, "no manifest: texture is null")
	check(ScanLibrary.size_m("ground_forest") == 1.8, "no manifest: size_m falls back to the needs table (1.8)")
	check(ScanLibrary.size_m("nonexistent_xyz") == 2.0, "no manifest: unknown need size_m is 2.0")
	check(ScanLibrary.model_path("fern") == "", "no manifest: model_path is empty")
	check(ScanLibrary.meshes("fern").is_empty(), "no manifest: meshes is empty")
	check(ScanLibrary.multimesh("fern", [Transform3D.IDENTITY], 0.0) == null, "no manifest: multimesh is null")
	var fb := StandardMaterial3D.new()
	fb.resource_name = "my_fallback"
	check(ScanLibrary.material("nonexistent_xyz", fb) == fb, "no manifest: material returns the fallback")
	check(ScanLibrary.triplanar_material("rock_surface") == null, "no manifest, no cc0: triplanar_material is null (callers keep today's material)")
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
	_mk(fx + "/big_need")
	_mk(fx + "/two_mats")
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
	_png(fx + "/big_need/albedo.png", Color(0.2, 0.8, 0.3), 256)
	_write(fx + "/fern/lod0.gltf", _gltf_triangle(1.0))
	_write(fx + "/fern/lod1.gltf", _gltf_triangle(0.5))
	_write(fx + "/two_mats/two_mats.gltf", _gltf_two_mats(1.0))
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
		"big_need": {"kind": "surface", "size_m": 2.0, "files": {
			"albedo": "big_need/albedo.png"}},
		"two_mats_need": {"kind": "model", "size_m": 1.0, "files": {
			"lod0": "two_mats/two_mats.gltf"}},
	}
	_write(fx + "/manifest.json", JSON.stringify(manifest))
	ScanLibrary.set_root(fx)
	ScanLibrary.set_cc0_root(FIX_ROOT + "/empty_cc0")

	check(ScanLibrary.has_scan("ground_forest") and ScanLibrary.has_scan("forrest_ground_01"), "has_scan answers for the need id and the replaced slug")
	check(ScanLibrary.has_scan("fern") and not ScanLibrary.has_scan("nonexistent_xyz"), "has_scan is true for a listed need, false for an unknown one")
	var alb: Texture2D = ScanLibrary.texture("ground_forest", "alb_h")
	check(alb != null and alb.get_image() != null and alb.get_image().get_size() == Vector2i(64, 64), "texture(alb_h) loads the fixture png (64x64)")
	check(ScanLibrary.texture("forrest_ground_01", "albedo") != null, "a terrain scan also answers albedo/normal/roughness")
	check(ScanLibrary.texture("ground_forest", "roughness") != null, "texture(roughness) loads")
	check(ScanLibrary.texture("fern", "albedo") == null, "a model need has no albedo texture")
	var big_path := fx + "/big_need/albedo.png"
	var t_small: Texture2D = ScanLibrary.texture("big_need", "albedo", 64)
	check(t_small != null and t_small.get_image() != null and t_small.get_image().get_size() == Vector2i(64, 64), "F7: texture(max_size) downscales a 256 px scan to 64 px for terrain use")
	check(not ScanLibrary._tex_cache.has(big_path) and ScanLibrary._tex_cache.has(big_path + "@64"), "F7: the resized texture is cached instead of the full-res source")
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
	check(rm is StandardMaterial3D and (rm as StandardMaterial3D).albedo_texture != null and (rm as StandardMaterial3D).normal_enabled and (rm as StandardMaterial3D).ao_enabled and (rm as StandardMaterial3D).roughness_texture == null and is_equal_approx((rm as StandardMaterial3D).roughness, 0.85) and is_zero_approx((rm as StandardMaterial3D).metallic) and (rm as StandardMaterial3D).metallic_texture == null, "material() builds a dry rock scan material (albedo, normal, AO; no roughness/metallic map, roughness 0.85, metallic 0)")
	var tri_manifest: BaseMaterial3D = ScanLibrary.triplanar_material("rock_surface")
	check(tri_manifest is StandardMaterial3D and tri_manifest.albedo_texture != null and tri_manifest.normal_enabled and tri_manifest.uv1_triplanar and tri_manifest.uv1_world_triplanar and absf(tri_manifest.uv1_scale.x - 0.5) < 0.001 and tri_manifest.roughness_texture == null and is_equal_approx(tri_manifest.roughness, 0.85) and is_zero_approx(tri_manifest.metallic) and tri_manifest.metallic_texture == null, "triplanar_material uses the manifest scan albedo+normal with uv1_scale 1/size_m (0.5 for 2 m) and renders rock dry")
	var dm: Material = ScanLibrary.material("moss_patch")
	check(dm is StandardMaterial3D and (dm as StandardMaterial3D).transparency == BaseMaterial3D.TRANSPARENCY_ALPHA, "material() of a decal is transparent")
	var da_img: Image = (dm as StandardMaterial3D).albedo_texture.get_image()
	check(da_img != null and da_img.get_pixel(0, 0).a < 0.9, "the opacity map is folded into the albedo alpha (a=%.2f)" % da_img.get_pixel(0, 0).a)
	check(not ScanLibrary._tex_cache.has(fx + "/moss_patch/moss_patch_albedo.png") and not ScanLibrary._tex_cache.has(fx + "/moss_patch/moss_patch_opacity.png"), "F7: the opacity fold drops the separate full-res albedo/opacity textures from the cache")
	var tm_entries: Array = ScanLibrary.meshes("two_mats_need")
	var tm_mats: Array = (tm_entries[0] as Dictionary).get("materials", []) if tm_entries.size() == 1 else []
	check(tm_entries.size() == 1 and tm_mats.size() == 2 and tm_mats[0] != null and tm_mats[1] != null and tm_mats[0] != tm_mats[1], "F3: meshes() carries every surface material of a multi-material glTF")
	var tmm: Node3D = ScanLibrary.multimesh("two_mats_need", [Transform3D.IDENTITY], 0.0)
	var tmm_ok := false
	if tmm != null and tmm.get_child_count() == 1:
		var tm_mmi := tmm.get_child(0) as MultiMeshInstance3D
		var tm_mesh := tm_mmi.multimesh.mesh as ArrayMesh if tm_mmi != null and tm_mmi.multimesh != null else null
		if tm_mesh != null and tm_mesh.get_surface_count() == 2:
			var ma: Material = tm_mesh.surface_get_material(0)
			var mb: Material = tm_mesh.surface_get_material(1)
			tmm_ok = ma != null and mb != null and ma != mb and tm_mmi.material_override == null
	check(tmm_ok, "F3: multimesh keeps both per-surface materials and sets no material_override")
	if tmm != null:
		tmm.free()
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
	var mma: Node3D = ScanLibrary.multimesh("fern", [Transform3D.IDENTITY], 0.0)
	var mmb: Node3D = ScanLibrary.multimesh("fern", [Transform3D.IDENTITY], 0.0)
	var same_mesh := false
	if mma != null and mmb != null and mma.get_child_count() == 1 and mmb.get_child_count() == 1:
		var mesh_a: Mesh = (mma.get_child(0) as MultiMeshInstance3D).multimesh.mesh
		var mesh_b: Mesh = (mmb.get_child(0) as MultiMeshInstance3D).multimesh.mesh
		same_mesh = is_same(mesh_a, mesh_b)
	check(same_mesh, "F7: multimesh() reuses the cached merged mesh instead of duplicating vertex data")
	if mma != null:
		mma.free()
	if mmb != null:
		mmb.free()

func _no_orphans() -> void:
	var fx := FIX_ROOT + "/fixtures"
	ScanLibrary.set_root(fx)
	ScanLibrary.set_cc0_root(FIX_ROOT + "/empty_cc0")
	var before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var ms: Array = ScanLibrary.meshes("fern")
	check(ms.size() == 1, "orphans: meshes() loads the gltf fixture")
	var ms2: Array = ScanLibrary.meshes("fern")
	check(ms2 == ms and int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) == before, "orphans: meshes() caches only resources, no orphan nodes kept")
	var tfs: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D(Basis(), Vector3(2, 0, 0))]
	var mm: Node3D = ScanLibrary.multimesh("fern", tfs, 30.0)
	check(mm != null, "orphans: multimesh() builds from the fixture")
	if mm != null:
		mm.free()
	var after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	check(after == before, "orphans: no orphan nodes after meshes()/multimesh() (orphans %d, baseline %d)" % [after, before])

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
		"zero_need": {"kind": "surface", "size_m": 0.0, "files": {}},
		"neg_need": {"kind": "surface", "size_m": -2.0, "files": {}},
		"escape_need": {"kind": "model", "size_m": 1.0, "files": {
			"albedo": "../escape_albedo.png", "normal": "/abs/normal.png", "lod0": "../escape.gltf"}},
		"drive_need": {"kind": "surface", "size_m": 1.0, "files": {"albedo": "C:/escape_albedo.png"}},
	}
	_write(bx + "/manifest.json", JSON.stringify(manifest))
	_mk(bx + "/gltf_need")
	_mk(bx + "/png_need")
	_write(bx + "/gltf_need/bad.gltf", "this is not a gltf file")
	_png(FIX_ROOT + "/escape_albedo.png", Color(0.9, 0.9, 0.9), 8)
	_write(FIX_ROOT + "/escape.gltf", _gltf_triangle(1.0))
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
	check(ScanLibrary.size_m("zero_need") == 2.0 and ScanLibrary.size_m("neg_need") == 2.0, "F1: a zero or negative manifest size_m returns the default 2.0")
	check(ScanLibrary.texture("escape_need", "albedo") == null and ScanLibrary.texture("escape_need", "normal") == null, "F9: manifest paths with .. or a leading / are rejected")
	check(ScanLibrary.texture("drive_need", "albedo") == null, "F9: a manifest path with a drive letter is rejected")
	check(ScanLibrary.model_path("escape_need") == "", "F9: a manifest model path escaping the root is rejected")

func _cc0() -> void:
	var cc := FIX_ROOT + "/cc0"
	var empty := FIX_ROOT + "/empty_cc0"
	_rm_dir(cc)
	_mk(cc)
	# CC0 Poly Haven layout: textures/<slug>/<slug>_<file>_1k.<ext> + read-only packed terrain maps.
	_mk(cc + "/textures/forest_floor")
	_png(cc + "/textures/forest_floor/forest_floor_alb_h.png", Color(0.9, 0.2, 0.2))
	_png(cc + "/textures/forest_floor/forest_floor_nrm_r.png", Color(0.5, 0.5, 1.0))
	_png(cc + "/textures/forest_floor/forest_floor_diff_1k.png", Color(0.9, 0.2, 0.2))
	_png(cc + "/textures/forest_floor/forest_floor_nor_gl_1k.png", Color(0.5, 0.5, 1.0))
	_png(cc + "/textures/forest_floor/forest_floor_arm_1k.png", Color(1.0, 0.8, 0.0))
	_mk(cc + "/textures/japanese_stone_wall")
	_png(cc + "/textures/japanese_stone_wall/japanese_stone_wall_diff_1k.png", Color(0.6, 0.6, 0.5))
	_png(cc + "/textures/japanese_stone_wall/japanese_stone_wall_nor_gl_1k.png", Color(0.5, 0.5, 1.0))
	_png(cc + "/textures/japanese_stone_wall/japanese_stone_wall_arm_1k.png", Color(1.0, 0.8, 0.0))
	_mk(cc + "/textures/worn_mossy_plasterwall")
	var zero := FileAccess.open(cc + "/textures/worn_mossy_plasterwall/worn_mossy_plasterwall_diff_1k.png", FileAccess.WRITE)
	zero.flush()
	zero = null
	_mk(cc + "/models/boulder_01")
	_write(cc + "/models/boulder_01/boulder_01_lite.gltf", _gltf_triangle(2.0))
	# Model folders can hold the CC0 textures a triplanar material asks for (rock_cliff).
	_mk(cc + "/models/mountainside")
	_mk(cc + "/models/mountainside/textures")
	_write(cc + "/models/mountainside/mountainside_lite.gltf", _gltf_triangle(2.0))
	_png(cc + "/models/mountainside/textures/mountainside_diff_1k.png", Color(0.55, 0.5, 0.45))
	_png(cc + "/models/mountainside/textures/mountainside_nor_gl_1k.png", Color(0.5, 0.5, 1.0))
	_png(cc + "/models/mountainside/textures/mountainside_arm_1k.png", Color(1.0, 0.8, 0.0))
	_mk(cc + "/textures/cliff_side")
	_png(cc + "/textures/cliff_side/cliff_side_diff_1k.png", Color(0.5, 0.48, 0.45))
	_png(cc + "/textures/cliff_side/cliff_side_nor_gl_1k.png", Color(0.5, 0.5, 1.0))
	_png(cc + "/textures/cliff_side/cliff_side_arm_1k.png", Color(1.0, 0.8, 0.0))

	ScanLibrary.set_root(empty)
	ScanLibrary.set_cc0_root(cc)
	check(ScanLibrary.has_scan("ground_forest_high"), "cc0: has_scan(high ground forest need) is true when forest_floor is fetched")
	check(not ScanLibrary.has_scan("ground_forest") and not ScanLibrary.has_scan("forrest_ground_01"), "cc0: ground_forest has no cc0, so has_scan is false for it and its replaced slug")
	check(ScanLibrary.has_scan("trim_ruin"), "cc0: a need with a replaces slug resolves its cc0 asset (trim_ruin -> wall_stone)")
	check(not ScanLibrary.has_scan("shrub"), "cc0: a need whose cc0 files were not fetched is false")
	check(ScanLibrary.size_m("ground_forest") == 1.8 and ScanLibrary.size_m("ground_forest_high") == 4.0, "F2: size_m uses cc0_size_m (forest_floor 4 m) when the CC0 source is served and the needs size_m (1.8) for ground_forest without cc0")
	var alb_h: Texture2D = ScanLibrary.texture("ground_forest_high", "alb_h")
	check(alb_h != null and alb_h.get_image().get_size() == Vector2i(64, 64), "cc0: texture(alb_h) loads the packed terrain map")
	check(ScanLibrary.texture("ground_forest_high", "nrm_r") != null, "cc0: texture(nrm_r) loads")
	var alb: Texture2D = ScanLibrary.texture("ground_forest_high", "albedo")
	check(alb != null and alb.get_image().get_pixel(0, 0).r > 0.8, "cc0: albedo loads the diff map for the need's cc0 asset")
	check(ScanLibrary.texture("ground_forest_high", "normal") != null, "cc0: normal loads the nor_gl map")
	check(ScanLibrary.texture("ground_forest_high", "roughness") == null, "cc0: no separate roughness map (null, arm is used by material())")
	check(ScanLibrary.texture("forrest_ground_01", "albedo") == null, "cc0: the old forest floor slug no longer resolves a scan")
	check(ScanLibrary.texture("shrub", "albedo") == null, "cc0: unfetched need texture is null")
	var wall: Material = ScanLibrary.material("trim_ruin")
	check(wall is StandardMaterial3D and (wall as BaseMaterial3D).albedo_texture != null and (wall as BaseMaterial3D).normal_enabled and String(wall.resource_name) == "cc0_japanese_stone_wall" and (wall as BaseMaterial3D).roughness_texture == null and is_equal_approx((wall as BaseMaterial3D).roughness, 0.85) and is_zero_approx((wall as BaseMaterial3D).metallic) and (wall as BaseMaterial3D).metallic_texture == null and (wall as StandardMaterial3D).ao_enabled and (wall as StandardMaterial3D).ao_texture != null and (wall as StandardMaterial3D).ao_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_RED, "cc0: material() uses the cc0 asset before the old replaces asset and converts the ORM stone material to a dry StandardMaterial3D (AO from ORM red)")
	var ground: Material = ScanLibrary.material("ground_forest_high")
	check(ground is ORMMaterial3D and (ground as BaseMaterial3D).albedo_texture != null, "cc0: material() builds an ORM material from diff/nor/arm")
	var unfetched: Material = ScanLibrary.material("shrub")
	check(unfetched is StandardMaterial3D and String(unfetched.resource_name).begins_with("plain_"), "cc0: material() of an unfetched need with no replaces is plain")
	check(ScanLibrary.texture("wall_concrete", "albedo") == null, "cc0: a zero-byte cc0 texture answers null")
	check(ScanLibrary.material("wall_concrete") is BaseMaterial3D, "cc0: material() of a broken cc0 texture still answers")
	check(ScanLibrary.model_path("rock_boulder").ends_with("models/boulder_01/boulder_01_lite.gltf"), "cc0: model_path(0) finds the _lite gltf")
	check(ScanLibrary.model_path("rock_boulder", 1) == "", "cc0: no lod1 for a single-lite Poly Haven model")
	check(ScanLibrary.model_path("namaqualand_boulder_02").ends_with("boulder_01_lite.gltf"), "cc0: model_path resolves through the replaces slug")
	check(ScanLibrary.model_path("shrub") == "", "cc0: model_path of an unfetched model is empty")
	var ms: Array = ScanLibrary.meshes("rock_boulder")
	check(ms.size() == 1 and (ms[0] as Dictionary).has("mesh"), "cc0: meshes() returns the cc0 gltf mesh")
	check(ScanLibrary.meshes("shrub").is_empty(), "cc0: meshes() of an unfetched model is empty")
	var tfs: Array[Transform3D] = [Transform3D.IDENTITY]
	var mm: Node3D = ScanLibrary.multimesh("rock_boulder", tfs, 30.0)
	check(mm != null and mm.get_child_count() == 1, "cc0: multimesh() uses the cc0 model even with a visibility end")
	if mm != null:
		mm.free()
	# triplanar material for procedural meshes: model-folder textures and surface textures
	check(ScanLibrary.texture("rock_cliff", "albedo") != null and ScanLibrary.texture("rock_cliff", "normal") != null, "cc0: model-folder textures (rock_cliff -> mountainside) answer texture()")
	var tri_model: BaseMaterial3D = ScanLibrary.triplanar_material("rock_cliff", Color(0.9, 0.88, 0.85), 12.0)
	check(tri_model != null and tri_model is StandardMaterial3D and tri_model.albedo_texture != null and tri_model.normal_enabled and tri_model.normal_texture != null and tri_model.uv1_triplanar and tri_model.uv1_world_triplanar and absf(tri_model.uv1_scale.x - 1.0 / 12.0) < 0.001 and tri_model.albedo_color.is_equal_approx(Color(0.9, 0.88, 0.85)) and tri_model.roughness_texture == null and is_equal_approx(tri_model.roughness, 0.85) and is_zero_approx(tri_model.metallic) and tri_model.metallic_texture == null and (tri_model as StandardMaterial3D).ao_enabled and (tri_model as StandardMaterial3D).ao_texture != null and (tri_model as StandardMaterial3D).ao_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_RED, "cc0: triplanar_material(rock_cliff) reads the model-folder albedo+normal, tinted, world triplanar at the given tile metres, dry with AO from ORM red")
	var tri_surface: BaseMaterial3D = ScanLibrary.triplanar_material("rock_surface")
	check(tri_surface != null and tri_surface is StandardMaterial3D and tri_surface.albedo_texture != null and tri_surface.normal_texture != null and absf(tri_surface.uv1_scale.x - 0.25) < 0.001 and tri_surface.roughness_texture == null and is_equal_approx(tri_surface.roughness, 0.85) and is_zero_approx(tri_surface.metallic) and tri_surface.metallic_texture == null, "cc0: triplanar_material(rock_surface) uses the need's size_m tile (4 m -> 0.25) and renders rock dry")
	check(ScanLibrary.triplanar_material("shrub") == null and ScanLibrary.triplanar_material("snow") == null, "cc0: triplanar_material of an unfetched need is null")
	# height-band ground scans (snow / dry leaves) come from their needs when fetched
	check(ScanLibrary.has_scan("snow") == false and ScanLibrary.has_scan("red_leaf_ground") == false, "cc0: snow and red leaf needs are not fetched in this fixture")
	# Resolution order: Megascans manifest beats cc0, even when both are fetched.
	var order := FIX_ROOT + "/order"
	_rm_dir(order)
	_mk(order)
	_png(order + "/green.png", Color(0.1, 0.9, 0.1))
	_mk(order + "/models")
	_write(order + "/rock.gltf", _gltf_triangle(1.0))
	_write(order + "/manifest.json", JSON.stringify({
		"ground_forest": {"kind": "terrain", "size_m": 4.0, "files": {"albedo": "green.png"}},
		"rock_boulder": {"kind": "model", "size_m": 2.0, "files": {"lod0": "rock.gltf"}},
	}))
	ScanLibrary.set_root(order)
	var ordered: Texture2D = ScanLibrary.texture("ground_forest", "albedo")
	check(ordered != null and ordered.get_image().get_pixel(0, 0).g > 0.8, "order: the Megascans manifest wins over cc0 for texture()")
	var om: Material = ScanLibrary.material("ground_forest")
	check(om is StandardMaterial3D and String(om.resource_name) == "scan_ground_forest" and (om as BaseMaterial3D).albedo_texture.get_image().get_pixel(0, 0).g > 0.8, "order: the Megascans manifest wins over cc0 for material()")
	check(ScanLibrary.model_path("rock_boulder").ends_with("order/rock.gltf"), "order: the Megascans manifest wins over cc0 for model_path()")
	var oms: Array = ScanLibrary.meshes("rock_boulder")
	check(oms.size() == 1 and absf(((oms[0] as Dictionary)["mesh"] as Mesh).get_aabb().size.x - 1.0) < 0.001, "order: the Megascans manifest wins over cc0 for meshes()")
	# Without the new files, the library answers exactly as before.
	ScanLibrary.set_root(empty)
	ScanLibrary.set_cc0_root(empty)
	check(not ScanLibrary.has_scan("ground_forest") and ScanLibrary.texture("forrest_ground_01", "alb_h") == null and ScanLibrary.meshes("rock_boulder").is_empty(), "no cc0 files: library answers false/null/empty as before")
	check(ScanLibrary.material("trim_ruin") != null and Dressing.ruin_material() != null, "no cc0 files: Dressing.ruin_material still answers")
	ScanLibrary.set_root(empty)
	ScanLibrary.set_cc0_root(cc)

func _scenery_hooks() -> void:
	# The place-the-pinned-scans story: peaks/ridges use the fetched CC0 scans through ScanLibrary,
	# and with no CC0 files the old procedural look stays (same counts, no scan nodes, old material).
	ScanLibrary.set_root(ScanLibrary.DEFAULT_ROOT)
	ScanLibrary.set_cc0_root(ScanLibrary.CC0_DEFAULT_ROOT)
	Scenery.reset_scan_caches()
	if not ScanLibrary.has_scan("rock_cliff") or not ScanLibrary.has_scan("pine_tree") or not ScanLibrary.has_scan("snow") or not ScanLibrary.has_scan("red_leaf_ground"):
		check(true, "scenery hooks: CC0 files not fetched in this checkout, scan structure checks skipped")
		ScanLibrary.set_root(ScanLibrary.DEFAULT_ROOT)
		ScanLibrary.set_cc0_root(ScanLibrary.CC0_DEFAULT_ROOT)
		return
	var s := Scenery.new()
	s._build_peaks()
	var peaks := s.get_node_or_null("Peaks")
	check(peaks != null and peaks.get_node_or_null("KarstNear") != null and peaks.get_node_or_null("KarstHorizon") != null, "scenery: the karst peak rings are built")
	var rocks := s.get_node_or_null("PeakRocks")
	check(rocks != null and rocks.get_child_count() >= 2, "scenery: CC0 cliff outcrops are placed around the far peaks (PeakRocks, %d nodes)" % (rocks.get_child_count() if rocks else 0))
	var rock_ok := rocks != null and rocks.get_child_count() > 0
	if rocks != null:
		for c in rocks.get_children():
			var mmi := c as MultiMeshInstance3D
			if mmi == null or mmi.multimesh == null or mmi.multimesh.instance_count <= 0 or mmi.multimesh.mesh == null:
				rock_ok = false
				continue
			var rmat := mmi.multimesh.mesh.surface_get_material(0) as BaseMaterial3D
			if rmat == null or rmat.albedo_texture == null or not rmat.normal_enabled or rmat.normal_texture == null:
				rock_ok = false
	check(rock_ok, "scenery: peak rocks are CC0 scan meshes with scan albedo+normal materials")
	var cover := s.get_node_or_null("PeakCover")
	var cover_ok := cover != null and cover.get_child_count() >= 3
	var cover_modes := {}
	if cover != null:
		for c in cover.get_children():
			var cmi := c as MeshInstance3D
			if cmi == null or cmi.mesh == null:
				cover_ok = false
				continue
			for si in cmi.mesh.get_surface_count():
				var cmat := cmi.mesh.surface_get_material(si) as BaseMaterial3D
				if cmat == null or cmat.albedo_texture == null or not cmat.uv1_triplanar or not cmat.uv1_world_triplanar or cmat.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA or not cmat.vertex_color_use_as_albedo:
					cover_ok = false
					continue
				cover_modes[String(cmat.resource_name)] = true
				var arr := cmi.mesh.surface_get_arrays(si)
				var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
				if cols == null or cols.is_empty():
					cover_ok = false
					continue
				var lo := 1.0
				var hi := 0.0
				for col in cols:
					lo = minf(lo, col.a)
					hi = maxf(hi, col.a)
				if lo > 0.1 or hi < 0.9:
					cover_ok = false
	check(cover_ok and cover_modes.has("triplanar_snow") and cover_modes.has("triplanar_red_leaf_ground"), "scenery: high peak tops get alpha/height-blended snow + dry leaf covers (hints %d, %s)" % [cover_modes.size(), str(cover_modes.keys())])
	var scan_pines := 0
	var scan_pines_ok := false
	if peaks != null:
		for c in peaks.get_children():
			if c is MultiMeshInstance3D and String(c.name).begins_with("PinesScan"):
				var pmmi := c as MultiMeshInstance3D
				if pmmi.multimesh != null and pmmi.multimesh.instance_count > 0 and pmmi.visibility_range_end > 0.0:
					scan_pines += pmmi.multimesh.instance_count
					var pmat := pmmi.multimesh.mesh.surface_get_material(0) as BaseMaterial3D
					if pmat != null and pmat.albedo_texture != null:
						scan_pines_ok = true
	check(scan_pines >= 10 and scan_pines_ok, "scenery: the nearest pine clumps use pine_sapling_small scaled up (%d instances, MultiMesh with a visibility range)" % scan_pines)
	var floats := s.get_node_or_null("FloatingPeaks")
	var float_scan_children := 0
	if floats != null:
		for f in floats.get_children():
			for cc in f.get_children():
				if cc is MeshInstance3D and (cc as MeshInstance3D).mesh != null:
					float_scan_children += 1
	check(float_scan_children >= 4, "scenery: floating mountains carry rock_face_01 / mountainside scan rocks (%d)" % float_scan_children)
	s.free()
	# Far ridges with the scans: the ridge shader takes the scan albedo as cliff_tex.
	var ridge_world := Node3D.new()
	Dressing.far_ridges(ridge_world)
	var ridge_layers := _ridge_layers(ridge_world)
	var scan_alb: Texture2D = ScanLibrary.texture("rock_cliff", "albedo")
	var ridge_ok := ridge_layers.size() >= 3 and scan_alb != null
	for r in ridge_layers:
		var rmat := (r as MeshInstance3D).material_override as ShaderMaterial
		if rmat == null or rmat.shader == null or not rmat.shader.resource_path.ends_with("shaders/far_ridge.gdshader"):
			ridge_ok = false
			continue
		var cliff_tex: Variant = rmat.get_shader_parameter("cliff_tex")
		var cliff_mix := float(rmat.get_shader_parameter("cliff_mix")) if rmat.get_shader_parameter("cliff_mix") != null else 0.0
		if not (cliff_tex is Texture2D) or cliff_mix <= 0.0 or not _same_texture(cliff_tex as Texture2D, scan_alb):
			ridge_ok = false
	check(ridge_ok, "scenery: far ridges use the shader with the scan albedo as cliff_tex and cliff_mix > 0 (%d ridges)" % ridge_layers.size())
	ridge_world.free()
	# Without CC0 files everything falls back to the pre-scan look.
	ScanLibrary.set_cc0_root(FIX_ROOT + "/empty_cc0")
	Scenery.reset_scan_caches()
	check(Scenery._scan_rock_variants("rock_cliff").is_empty() and Scenery._pine_scan_variants().is_empty() and Scenery._cover_material("snow", Color.WHITE, 0) == null, "scenery: no CC0 files -> no scan rocks, scan pines or snow/leaf cover materials")
	var s0 := Scenery.new()
	s0._build_peaks()
	var peaks0 := s0.get_node_or_null("Peaks")
	var pines0 := peaks0.get_node_or_null("Pines") as MultiMeshInstance3D if peaks0 else null
	var scan0 := 0
	if peaks0 != null:
		for c in peaks0.get_children():
			if c is MultiMeshInstance3D and (String(c.name) == "PinesScan" or String(c.name).begins_with("PinesScan")):
				scan0 += 1
	check(pines0 != null and pines0.multimesh != null and pines0.multimesh.instance_count >= 600 and scan0 == 0, "scenery: no CC0 files -> all pines stay the procedural cone clumps (%d)" % (pines0.multimesh.instance_count if pines0 and pines0.multimesh else 0))
	check(s0.get_node_or_null("PeakRocks") == null and s0.get_node_or_null("PeakCover") == null, "scenery: no CC0 files -> no PeakRocks or PeakCover nodes are added")
	s0.free()
	var rw0 := Node3D.new()
	Dressing.far_ridges(rw0)
	var ridge_layers0 := _ridge_layers(rw0)
	var ridge0_ok := ridge_layers0.size() >= 3
	for r in ridge_layers0:
		var m0 := (r as MeshInstance3D).material_override as ShaderMaterial
		if m0 == null or m0.shader == null or not m0.shader.resource_path.ends_with("shaders/far_ridge.gdshader"):
			ridge0_ok = false
			continue
		var mix0: Variant = m0.get_shader_parameter("cliff_mix")
		var tex0: Variant = m0.get_shader_parameter("cliff_tex")
		var mix_val := float(mix0) if mix0 != null else 0.0
		var scan_tex: Texture2D = ScanLibrary.texture("rock_cliff", "albedo")
		if scan_tex != null and tex0 is Texture2D and _same_texture(tex0 as Texture2D, scan_tex):
			ridge0_ok = false
		if tex0 is Texture2D:
			if not String((tex0 as Texture2D).resource_path).contains("rocky_terrain_02") or mix_val <= 0.0:
				ridge0_ok = false
		elif tex0 != null or mix_val > 0.001:
			ridge0_ok = false
	check(ridge0_ok, "scenery: no CC0 files -> far ridges keep the shader with the old rocky_terrain_02 fallback, never the rock_cliff scan (%d ridges)" % ridge_layers0.size())
	rw0.free()
	ScanLibrary.set_root(ScanLibrary.DEFAULT_ROOT)
	ScanLibrary.set_cc0_root(ScanLibrary.CC0_DEFAULT_ROOT)
	Scenery.reset_scan_caches()

func _materials_model_slug() -> void:
	var mx := FIX_ROOT + "/mat_model"
	_rm_dir(mx)
	_mk(mx)
	_write(mx + "/manifest.json", JSON.stringify({
		"roof_tile": {"kind": "model", "size_m": 2.0, "files": {}},
	}))
	ScanLibrary.set_root(mx)
	ScanLibrary.set_cc0_root(FIX_ROOT + "/empty_cc0")
	Materials._slug_cache.clear()
	var picked := Materials._pick_slug("roof_tile")
	check(picked != "roof_tile", "F5: _pick_slug skips a model need (roof_tile) that serves no surface albedo (picked %s)" % picked)
	check(Materials.active_scan("roof_tile") == "", "F5: active_scan(roof_tile) is empty when the only roof_tile scan is a model")
	Materials._slug_cache.clear()

func _ridge_layers(world: Node3D) -> Array:
	var holder := world.get_node_or_null("FarRidges")
	if holder == null:
		return []
	return holder.get_children().filter(func(c): return c is MeshInstance3D)

func _same_texture(a: Texture2D, b: Texture2D) -> bool:
	if a == null or b == null:
		return false
	if a == b:
		return true
	if a.get_size() != b.get_size():
		return false
	var ia := a.get_image()
	var ib := b.get_image()
	if ia == null or ib == null or ia.is_empty() or ib.is_empty():
		return false
	if ia.is_compressed():
		ia = ia.duplicate()
		ia.decompress()
	if ib.is_compressed():
		ib = ib.duplicate()
		ib.decompress()
	var step_x := maxi(1, ia.get_width() / 8)
	var step_y := maxi(1, ia.get_height() / 8)
	for y in range(0, ia.get_height(), step_y):
		for x in range(0, ia.get_width(), step_x):
			var ca := ia.get_pixel(x, y)
			var cb := ib.get_pixel(x, y)
			if absf(ca.r - cb.r) > 0.002 or absf(ca.g - cb.g) > 0.002 or absf(ca.b - cb.b) > 0.002:
				return false
	return true

func _dry_rock() -> void:
	var fx := FIX_ROOT + "/dry"
	_rm_dir(fx)
	_mk(fx + "/rock_outcrop")
	_mk(fx + "/bush_need")
	_mk(fx + "/rock_panel")
	_mk(fx + "/moss_panel")
	for n in ["rock_outcrop", "bush_need"]:
		_png(fx + "/%s/arm.png" % n, Color(1.0, 0.30, 0.0))
		_png(fx + "/%s/diff.png" % n, Color(0.5, 0.48, 0.44))
		_png(fx + "/%s/nor.png" % n, Color(0.5, 0.5, 1.0))
	_write(fx + "/rock_outcrop/lod0.gltf", _gltf_textured(1.0))
	_write(fx + "/bush_need/lod0.gltf", _gltf_textured(1.0))
	for n in ["rock_panel", "moss_panel"]:
		_png(fx + "/%s/albedo.png" % n, Color(0.5, 0.48, 0.44))
		_png(fx + "/%s/normal.png" % n, Color(0.5, 0.5, 1.0))
		_png(fx + "/%s/roughness.png" % n, Color(0.3, 0.3, 0.3))
		_png(fx + "/%s/ao.png" % n, Color(0.8, 0.8, 0.8))
	_write(fx + "/manifest.json", JSON.stringify({
		"rock_outcrop": {"kind": "model", "size_m": 1.0, "files": {"lod0": "rock_outcrop/lod0.gltf"}},
		"bush_need": {"kind": "model", "size_m": 1.0, "files": {"lod0": "bush_need/lod0.gltf"}},
		"rock_panel": {"kind": "surface", "size_m": 2.0, "files": {
			"albedo": "rock_panel/albedo.png", "normal": "rock_panel/normal.png",
			"roughness": "rock_panel/roughness.png", "ao": "rock_panel/ao.png"}},
		"moss_panel": {"kind": "surface", "size_m": 2.0, "files": {
			"albedo": "moss_panel/albedo.png", "normal": "moss_panel/normal.png",
			"roughness": "moss_panel/roughness.png", "ao": "moss_panel/ao.png"}},
	}))
	ScanLibrary.set_root(fx)
	ScanLibrary.set_cc0_root(FIX_ROOT + "/empty_cc0")

	# --- dry_rock on a StandardMaterial3D: duplicate, maps cleared, source untouched, cached
	var alb := ScanLibrary.texture("rock_panel", "albedo")
	var nor := ScanLibrary.texture("rock_panel", "normal")
	var rough := ScanLibrary.texture("rock_panel", "roughness")
	var src := StandardMaterial3D.new()
	src.albedo_color = Color(0.8, 0.7, 0.6)
	src.albedo_texture = alb
	src.normal_enabled = true
	src.normal_texture = nor
	src.roughness_texture = rough
	src.roughness = 0.30
	src.metallic_texture = rough
	src.metallic = 0.40
	var d: Material = ScanLibrary.dry_rock(src)
	var sd := d as StandardMaterial3D
	check(d != null and not is_same(d, src), "dry_rock: returns a duplicate, not the source material")
	check(sd != null and sd.roughness_texture == null and is_equal_approx(sd.roughness, 0.85) and is_zero_approx(sd.metallic) and sd.metallic_texture == null, "dry_rock: clears roughness/metallic maps, roughness 0.85, metallic 0")
	check(sd != null and sd.albedo_texture == alb and sd.albedo_color.is_equal_approx(Color(0.8, 0.7, 0.6)) and sd.normal_enabled and sd.normal_texture == nor, "dry_rock: keeps albedo colour, albedo map and normal map")
	check(src.roughness_texture == rough and is_equal_approx(src.roughness, 0.30) and src.metallic_texture == rough and is_equal_approx(src.metallic, 0.40), "dry_rock: leaves the source material untouched")
	check(is_same(ScanLibrary.dry_rock(src), d), "dry_rock: the dry copy is cached per source material")

	# --- dry_rock on an ORMMaterial3D: StandardMaterial3D keeping albedo, normal, AO (orm red)
	var arm := ScanLibrary.texture("rock_panel", "ao")
	var o := ORMMaterial3D.new()
	o.resource_name = "wet_orm"
	o.albedo_color = Color(0.7, 0.6, 0.5)
	o.albedo_texture = alb
	o.normal_enabled = true
	o.normal_texture = nor
	o.orm_texture = arm
	o.roughness = 0.30
	o.metallic = 0.50
	o.ao_enabled = true
	var od := ScanLibrary.dry_rock(o) as StandardMaterial3D
	check(od != null and not is_same(od, o), "dry_rock: converts an ORM material to StandardMaterial3D (a different resource)")
	check(od != null and od.albedo_texture == alb and od.albedo_color.is_equal_approx(Color(0.7, 0.6, 0.5)) and od.normal_enabled and od.normal_texture == nor and String(od.resource_name) == "wet_orm", "dry_rock: ORM conversion keeps albedo colour/map, normal map and resource name")
	check(od != null and od.ao_enabled and od.ao_texture == arm and od.ao_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_RED, "dry_rock: ORM conversion keeps AO from the orm red channel")
	check(od != null and od.roughness_texture == null and is_equal_approx(od.roughness, 0.85) and is_zero_approx(od.metallic) and od.metallic_texture == null, "dry_rock: ORM conversion clears roughness/metallic maps, roughness 0.85, metallic 0")
	check(o is ORMMaterial3D and o.orm_texture == arm and is_equal_approx(o.roughness, 0.30) and is_equal_approx(o.metallic, 0.50), "dry_rock: the ORM source material is untouched")

	# --- material() / triplanar_material(): rock needs dry, non-rock needs untouched, cached
	var mr := ScanLibrary.material("rock_panel") as StandardMaterial3D
	check(mr != null and mr.roughness_texture == null and is_equal_approx(mr.roughness, 0.85) and is_zero_approx(mr.metallic) and mr.metallic_texture == null and mr.albedo_texture != null and mr.normal_enabled and mr.ao_enabled, "material(): dries rock needs (roughness 0.85, metallic 0, no roughness/metallic map) and keeps albedo/normal/AO")
	check(is_same(ScanLibrary.material("rock_panel"), mr), "material(): caches the dry rock material")
	var mn := ScanLibrary.material("moss_panel") as StandardMaterial3D
	check(mn != null and mn.roughness_texture != null and not is_equal_approx(mn.roughness, 0.85), "material(): leaves non-rock needs untouched (roughness map kept)")
	var tr := ScanLibrary.triplanar_material("rock_panel")
	var trs := tr as StandardMaterial3D
	check(trs != null and trs.roughness_texture == null and is_equal_approx(trs.roughness, 0.85) and is_zero_approx(trs.metallic) and trs.metallic_texture == null and trs.uv1_triplanar and trs.uv1_world_triplanar and trs.albedo_texture != null and trs.normal_texture != null, "triplanar_material(): dries rock needs and keeps albedo/normal/triplanar")
	var tn := ScanLibrary.triplanar_material("moss_panel")
	check(tn != null and tn.roughness_texture != null and not is_equal_approx(tn.roughness, 0.85), "triplanar_material(): leaves non-rock needs untouched (roughness map kept)")

	# --- meshes(): dries the entry material, materials list and mesh surfaces for rock needs
	var ms: Array = ScanLibrary.meshes("rock_outcrop")
	check(ms.size() == 1, "meshes(): the textured rock fixture loads one mesh")
	var entry_ok := false
	if ms.size() == 1:
		var e: Dictionary = ms[0]
		var em := e.get("material") as StandardMaterial3D
		var emats: Array = e.get("materials", [])
		var first_mat: StandardMaterial3D = emats[0] as StandardMaterial3D if not emats.is_empty() else null
		var smesh := e.get("mesh") as Mesh
		var smat: StandardMaterial3D = smesh.surface_get_material(0) as StandardMaterial3D if smesh != null and smesh.get_surface_count() > 0 else null
		entry_ok = em != null and first_mat != null and smat != null and is_same(em, first_mat) and is_same(smat, em) \
			and em.roughness_texture == null and is_equal_approx(em.roughness, 0.85) and is_zero_approx(em.metallic) and em.metallic_texture == null \
			and em.albedo_texture != null and em.normal_enabled
	check(entry_ok, "meshes(): rock need entries carry dry materials (entry, materials list and mesh surfaces) with albedo/normal kept")
	var bms: Array = ScanLibrary.meshes("bush_need")
	var bush_ok := false
	if bms.size() == 1:
		var bmat: Material = bms[0].get("material")
		if bmat is StandardMaterial3D:
			var bsm := bmat as StandardMaterial3D
			bush_ok = bsm.roughness_texture != null or not is_equal_approx(bsm.roughness, 0.85) or bsm.metallic_texture != null
		elif bmat is ORMMaterial3D:
			bush_ok = true
	check(bush_ok, "meshes(): non-rock model materials are left untouched")

	# --- multimesh(): rock needs dry, and tangent arrays survive _merge/_transform
	var tfs: Array[Transform3D] = [Transform3D.IDENTITY]
	var mm: Node3D = ScanLibrary.multimesh("rock_outcrop", tfs, 0.0)
	var mm_dry := false
	var tangent_ok := false
	if mm != null and mm.get_child_count() == 1:
		var mmi := mm.get_child(0) as MultiMeshInstance3D
		var mmesh: Mesh = mmi.multimesh.mesh if mmi != null and mmi.multimesh != null else null
		var mmat: Material = mmi.material_override if mmi != null and mmi.material_override != null else null
		if mmat == null and mmesh != null and mmesh.get_surface_count() > 0:
			mmat = mmesh.surface_get_material(0)
		var msm := mmat as StandardMaterial3D
		mm_dry = msm != null and msm.roughness_texture == null and is_equal_approx(msm.roughness, 0.85) and is_zero_approx(msm.metallic) and msm.metallic_texture == null and msm.albedo_texture != null and msm.normal_enabled
		if mmesh != null and mmesh.get_surface_count() > 0:
			var arr := mmesh.surface_get_arrays(0)
			var tans: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT] if arr[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
			tangent_ok = tans.size() == 12 and absf(tans[0] - 1.0) < 0.001 and absf(tans[3] - 1.0) < 0.001
	check(mm_dry, "multimesh(): rock needs render dry (merged surface material keeps roughness 0.85, metallic 0, no maps)")
	check(tangent_ok, "multimesh(): merges a mesh with tangent arrays without crashing (3 tangents, w sign kept)")
	if mm != null:
		mm.free()

	# --- _transform(): tangents are 4 floats per vertex, xyz rotated and normalized, w kept
	var arr2: Array = []
	arr2.resize(Mesh.ARRAY_MAX)
	arr2[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(1, 0, 0), Vector3(0, 1, 0)])
	arr2[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3(0, 0, 1), Vector3(0, 0, 1)])
	arr2[Mesh.ARRAY_TANGENT] = PackedFloat32Array([1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, -1.0])
	var xf := Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(3.0, 4.0, 5.0))
	ScanLibrary._transform(arr2, xf)
	var vt: PackedVector3Array = arr2[Mesh.ARRAY_VERTEX]
	var nt: PackedVector3Array = arr2[Mesh.ARRAY_NORMAL]
	var tg: PackedFloat32Array = arr2[Mesh.ARRAY_TANGENT]
	var et0 := (xf.basis * Vector3(1, 0, 0)).normalized()
	var et1 := (xf.basis * Vector3(0, 0, 1)).normalized()
	var en := (xf.basis * Vector3(0, 0, 1)).normalized()
	check(tg.size() == 8, "_transform(): keeps tangent arrays as 4 floats per vertex (got %d values)" % tg.size())
	check(vt[0].is_equal_approx(xf * Vector3(1, 0, 0)) and vt[1].is_equal_approx(xf * Vector3(0, 1, 0)) and nt[0].is_equal_approx(en), "_transform(): transforms vertices and rotates normals")
	check(Vector3(tg[0], tg[1], tg[2]).is_equal_approx(et0) and absf(tg[3] - 1.0) < 0.001 and Vector3(tg[4], tg[5], tg[6]).is_equal_approx(et1) and absf(tg[7] + 1.0) < 0.001, "_transform(): rotates tangent xyz and keeps the w sign")

	# --- Dressing._meshes(): Poly Haven rock slugs are dried (rock_07 arm green averages 0.30)
	ScanLibrary.set_root(FIX_ROOT + "/empty")
	ScanLibrary.set_cc0_root(FIX_ROOT + "/empty_cc0")
	if ResourceLoader.exists("res://assets/polyhaven/models/rock_07/rock_07_lite.gltf"):
		Dressing._mesh_cache.clear()
		var dm: Array = Dressing._meshes("rock_07")
		var d_ok := not dm.is_empty()
		for e in dm:
			var dmesh: Mesh = e[0]
			if dmesh == null or dmesh.get_surface_count() == 0:
				d_ok = false
				continue
			for s in dmesh.get_surface_count():
				var ds := dmesh.surface_get_material(s) as StandardMaterial3D
				if ds == null or ds.roughness_texture != null or not is_equal_approx(ds.roughness, 0.85) or not is_zero_approx(ds.metallic) or ds.metallic_texture != null or ds.albedo_texture == null or not ds.normal_enabled:
					d_ok = false
		check(d_ok, "Dressing._meshes(): rock slugs are dried (rock_07: roughness 0.85, metallic 0, no roughness/metallic map)")
		Dressing._mesh_cache.clear()
	else:
		check(true, "Dressing._meshes(): rock_07 CC0 model not fetched in this checkout, check skipped")
	ScanLibrary.set_root(fx)
	ScanLibrary.set_cc0_root(FIX_ROOT + "/empty_cc0")

func _run() -> void:
	_schema()
	_cc0_sizes()
	_no_scans()
	_fixtures()
	_dry_rock()
	_no_orphans()
	_broken()
	_materials_model_slug()
	_cc0()
	_scenery_hooks()
	ScanLibrary.set_root(ScanLibrary.DEFAULT_ROOT)
	ScanLibrary.set_cc0_root(ScanLibrary.CC0_DEFAULT_ROOT)
	_rm_dir(FIX_ROOT)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)