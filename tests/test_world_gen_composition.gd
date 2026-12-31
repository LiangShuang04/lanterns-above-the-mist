extends SceneTree
## Composition evidence for the misty xianxia mountain meadow prototype
## (tests/test_world_gen_composition.gd).
## Run: godot --headless --path . --script res://tests/test_world_gen_composition.gd
## Loads scenes/world_gen/prototype.tscn on a fresh slot and checks the generated
## scatter/feature summary: rock budget near spawn (AC-1), grass cover and fern patches
## (AC-2), bamboo groves and mid-distance slope pines (AC-3), tall narrow steep rock-
## textured karst peaks visible through the mist (AC-4). Deterministic per world seed.

const TIMEOUT := 300.0

var failures := 0
var checks := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("World gen composition tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	checks += 1
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame

func _luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b

func _saturation(c: Color) -> float:
	var hi := maxf(c.r, maxf(c.g, c.b))
	var lo := minf(c.r, minf(c.g, c.b))
	return 0.0 if hi <= 0.0001 else (hi - lo) / hi

## Sums instance_count over every rock MultiMeshInstance3D in the scene (works headless:
## instance_count is CPU-side data; transforms are GPU-only and read as identity headless).
func _scene_rock_multimesh_instances(ground: Node3D) -> int:
	var total := 0
	for node in ground.find_children("*", "MultiMeshInstance3D", true, false):
		var mmi := node as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null:
			continue
		var nm := String(mmi.name)
		if nm.contains("rock_07") or nm.contains("rock_moss") or nm.contains("boulder"):
			total += mmi.multimesh.instance_count
	return total

## Audits the VoxelInstancer rock layers: their slope restriction (generator) and the
## number of rock instances in every loaded 16 m block intersecting radius of spawn.
func _instancer_rock_audit(ground: Node3D, radius: float) -> Dictionary:
	var out := {"items": {}, "count": 0, "slope_ok": true}
	var inst = ground.get("instancer")
	if inst == null:
		out["slope_ok"] = false
		return out
	var lib: VoxelInstanceLibrary = inst.get_library()
	var rock_ids: Array[int] = []
	for id in lib.get_all_item_ids():
		var item = lib.get_item(id)
		if item == null:
			continue
		var nm := String(item.get_item_name())
		if nm == "":
			nm = String(item.resource_name)
		if nm in ["rock_07", "rock_moss", "boulder"]:
			rock_ids.append(id)
			var gen: VoxelInstanceGenerator = item.get_generator()
			var min_slope := 0.0
			var max_slope := 90.0
			if gen != null:
				min_slope = gen.get_min_slope_degrees()
				max_slope = gen.get_max_slope_degrees()
			out["items"][nm] = {"id": id, "min_slope_deg": min_slope, "max_slope_deg": max_slope}
			if min_slope < 30.0:
				out["slope_ok"] = false
	if rock_ids.is_empty():
		out["slope_ok"] = false
		return out
	var block := 16.0
	for gx in range(-4, 4):
		for gz in range(-4, 4):
			var wx := float(gx) * block + block * 0.5
			var wz := float(gz) * block + block * 0.5
			if Vector2(wx, wz).length() > radius + block:
				continue
			var wy: float = float(ground.call("base_height_at", wx, wz)) + 1.0
			for id in rock_ids:
				var infos: Dictionary = inst.debug_get_block_infos(Vector3(wx, wy, wz), id)
				if infos.is_empty() or not bool(infos.get("allocated", false)):
					continue
				var gp: Vector3 = Vector3(infos.get("grid_position", Vector3i.ZERO)) * block
				var aabb: AABB = infos.get("aabb", AABB())
				var nearest := Vector2(clampf(0.0, gp.x, gp.x + aabb.size.x), clampf(0.0, gp.z, gp.z + aabb.size.z))
				if nearest.length() > radius:
					continue
				var arr: Array = infos.get("instances", [])
				out["count"] = int(out["count"]) + arr.size()
	return out

func _run() -> void:
	var proto: PackedScene = load(WorldGenNavigationProbe.CORE_PROTOTYPE)
	var scene := proto.instantiate()
	var ground := scene.get_node("Ground")
	ground.call("configure", 1337, "wv_comp_%d" % Time.get_ticks_usec())
	root.add_child(scene)
	await frames(30)
	var player := scene.get_node("Player") as CharacterBody3D
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, player.global_position, 1800)
	check(ready.ready, "prototype ground ready at spawn (%d frames)" % ready.frames)
	if not ready.ready:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var summary: Dictionary = ground.call("composition_summary")
	var spawn_base: float = float(ground.call("base_height_at", 0.0, 0.0))
	print("composition summary: %s" % str(summary))

	print("== AC-1: rock budget near spawn and clustered slope rocks ==")
	check(int(summary.large_rocks_30) <= 10, "at most 10 boulders/large rocks within 30 m of spawn (got %d)" % int(summary.large_rocks_30))
	check(int(summary.rock_cluster_count) >= 4, "large rocks gathered in clusters (got %d clusters)" % int(summary.rock_cluster_count))
	check(int(summary.rocks_in_clusters) >= 20, "cluster rocks placed (%d rocks)" % int(summary.rocks_in_clusters))
	check(bool(summary.rock_cluster_node_present), "rock cluster MultiMeshes exist under TerrainFeatures")
	var min_slope := INF
	var all_steep := true
	var all_gathered := true
	for cl in summary.rock_clusters:
		var slope := float(cl.slope_deg)
		min_slope = minf(min_slope, slope)
		if slope < 8.0 or float(cl.normal_y) > 0.99:
			all_steep = false
		if int(cl.rocks) < 3 or int(cl.rocks) > 10:
			all_gathered = false
	check(all_steep, "every rock cluster sits on a slope or ledge (min slope %.1f deg)" % min_slope)
	check(all_gathered, "each cluster gathers 3-10 rocks around its centre")

	print("== AC-2: grass dominant cover, ferns in patches ==")
	check(int(summary.grass_30) >= 2000, "near grass is dense (%d within 30 m, %.2f per m2)" % [int(summary.grass_30), float(summary.grass_density_30)])
	check(float(summary.grass_cover_fraction_24) >= 0.95, "grass cover is continuous (%.1f%% of 2 m cells within 24 m)" % (float(summary.grass_cover_fraction_24) * 100.0))
	check(float(summary.grass_min_height_m) >= 0.25 and float(summary.grass_max_height_m) <= 0.8, "grass is short (%.2f..%.2f m)" % [float(summary.grass_min_height_m), float(summary.grass_max_height_m)])
	var mixed_30 := int(summary.fern_30) + int((summary.near_30 as Dictionary).get("weed", 0)) + int((summary.near_30 as Dictionary).get("shrub_02", 0)) + int((summary.near_30 as Dictionary).get("shrub_04", 0))
	check(int(summary.grass_30) > mixed_30 * 3, "grass is the dominant cover (%d vs %d ferns/weeds/shrubs within 30 m)" % [int(summary.grass_30), mixed_30])
	check(int(summary.fern_30) >= 50, "ferns present within 30 m (%d)" % int(summary.fern_30))
	check(int(summary.fern_patch_cells) >= 3 and float(summary.fern_cell_fraction) <= 0.75, "ferns sit in patches, not an even grid (%d/%d 5 m cells, %.0f%%)" % [int(summary.fern_patch_cells), int(summary.fern_total_cells), float(summary.fern_cell_fraction) * 100.0])
	check(int(summary.fern_max_per_5m_cell) >= 4, "fern patches are dense where they occur (max %d in one 5 m cell)" % int(summary.fern_max_per_5m_cell))

	print("== AC-3: bamboo groves and mid-distance slope pines ==")
	check(int(summary.grove_count_150) >= 3, "at least 3 bamboo groves within 150 m (%d)" % int(summary.grove_count_150))
	check(bool(summary.bamboo_node_present), "bamboo grove MultiMeshes exist under TerrainFeatures")
	var min_grove_h := INF
	for g in summary.groves:
		min_grove_h = minf(min_grove_h, float(g.height_max_m))
	check(min_grove_h >= 6.0, "bamboo groves are visibly tall (shortest grove %.1f m)" % min_grove_h)
	check(int(summary.pines_mid_slope) >= 15, "pines on mid-distance slopes (%d)" % int(summary.pines_mid_slope))
	check(bool(summary.pine_node_present), "slope pine MultiMeshes exist under TerrainFeatures")

	print("== AC-4: tall narrow steep karst peaks visible from spawn ==")
	check(int(summary.peak_count) >= 4 and int(summary.tall_peaks_80) >= 4, "several tall rock peaks (%d peaks, %d over 80 m)" % [int(summary.peak_count), int(summary.tall_peaks_80)])
	check(int(summary.narrow_peaks) >= 4, "peaks are narrow (%d with base_radius/height <= 0.30)" % int(summary.narrow_peaks))
	check(bool(summary.peak_node_present), "karst peak meshes exist under TerrainFeatures")
	var front_visible := 0
	var all_rock_textured := true
	var all_steep_tall := true
	for pk in summary.peaks:
		if not bool(pk.rock_textured):
			all_rock_textured = false
		if float(pk.narrow_ratio) > 0.28 or float(pk.top_y) - spawn_base < 80.0:
			all_steep_tall = false
		var pos: Vector2 = pk.position
		var az := atan2(pos.y, pos.x)
		var diff := absf(wrapf(az - (-PI * 0.5), -PI, PI))
		if diff <= 1.4 and float(pk.distance_m) <= 200.0 and float(pk.top_y) - spawn_base >= 80.0:
			front_visible += 1
	check(all_rock_textured, "every karst peak uses the rock-textured karst stone material")
	check(all_steep_tall, "every karst peak is narrow (ratio <= 0.28) and rises 80+ m above the spawn")
	check(front_visible >= 3, "at least 3 peaks stand in the start view cone within 200 m through the mist (%d)" % front_visible)

	print("== story 002 AC-1: all rock sources counted within 60 m; instancer rocks only on slopes >= 30 deg ==")
	var mesh_rocks: Dictionary = summary.get("rock_audit", {})
	var scene_mesh_total := _scene_rock_multimesh_instances(ground)
	var inst_rocks := _instancer_rock_audit(ground, 60.0)
	print("mesh rocks within 60 m: %s (scene rock MultiMesh instances %d)" % [str(mesh_rocks), scene_mesh_total])
	print("instancer rocks within 60 m: %s" % str(inst_rocks))
	check(not mesh_rocks.is_empty() and scene_mesh_total == int(mesh_rocks.get("meta_total", -1)), "every rock MultiMesh instance is counted (scene %d, audit %d)" % [scene_mesh_total, int(mesh_rocks.get("meta_total", -1))])
	var large_total := int(mesh_rocks.get("large_60", 999999)) + int(inst_rocks.count)
	check(int(mesh_rocks.get("total_60", 0)) + int(inst_rocks.count) > 0, "rock sources found (mesh %d, instancer %d)" % [int(mesh_rocks.get("total_60", 0)), int(inst_rocks.count)])
	check(large_total <= 6, "at most 6 rocks larger than 0.6 m within 60 m of spawn across ALL sources (mesh large %d + instancer %d = %d)" % [int(mesh_rocks.get("large_60", 999999)), int(inst_rocks.count), large_total])
	check(bool(inst_rocks.slope_ok), "every VoxelInstancer rock layer is restricted to slopes >= 30 deg (%s)" % str(inst_rocks.items))

	print("== story 002 AC-2: karst peaks read as rock mountains at 100-200 m ==")
	var outside_90 := true
	var detailed := true
	var skirted := true
	var greened := true
	var material_ready := true
	var strata_material := true
	for pk in summary.peaks:
		if float(pk.distance_m) <= 90.0 or float(pk.distance_m) - float(pk.get("skirt_radius_m", 0.0)) <= 90.0:
			outside_90 = false
		if int(pk.get("sides", 0)) < 28 or int(pk.get("segments", 0)) < 16:
			detailed = false
		if float(pk.get("noise_frequency", 0.0)) < 1.2 or int(pk.get("noise_octaves", 0)) < 4:
			detailed = false
		if not bool(pk.get("skirt", false)) or float(pk.get("skirt_radius_m", 0.0)) < float(pk.base_radius_m) * 1.2:
			skirted = false
		if int(pk.get("ledge_greenery_vertices", 0)) < 10 or int(pk.get("greenery_vertices", 0)) < 40:
			greened = false
		if float(pk.get("stone_scale", 0.0)) < 0.09 or float(pk.get("haze", 1.0)) > 0.08:
			material_ready = false
		if float(pk.get("veg_coverage", 0.0)) < 0.35 or not bool(pk.get("stone_tex_present", false)):
			material_ready = false
		if float(pk.get("tint_contrast", 0.0)) < 0.35 or float(pk.get("dark_luma", 1.0)) > 0.26:
			strata_material = false
	check(outside_90, "all karst peaks stay outside 90 m from spawn")
	check(detailed, "peaks have irregular silhouettes (sides >= 28, segments >= 16, stronger noise)")
	check(material_ready, "peak material textures read at distance (stone_scale >= 0.09, low haze, mist-visible rock/moss texture, veg coverage)")
	check(strata_material, "peak material has strong strata contrast (warm/dark tints separated)")
	check(skirted, "every peak has a talus/skirt flaring at its base")
	check(greened, "every peak carries greenery hints on ledges (up-facing vegetation vertices)")
	check(int(summary.get("peak_pines", 0)) >= 60, "pines clumped on peak crowns and ledges (%d)" % int(summary.get("peak_pines", 0)))

	print("== story 002 AC-3: denser, fuller pines and bamboo groves with darker saturated greens ==")
	var pine_h_mean := 0.0
	for p in summary.pines:
		pine_h_mean += float(p.height_m)
	pine_h_mean /= float(maxi(1, summary.pines.size()))
	check(int(summary.pine_count) >= 120, "more slope pines (%d, was 72)" % int(summary.pine_count))
	check(int(summary.pines_mid_slope) >= 120, "more pines on mid-distance slopes (%d)" % int(summary.pines_mid_slope))
	check(pine_h_mean >= 5.0, "pines are fuller/taller on average (mean %.2f m)" % pine_h_mean)
	check(float(summary.get("pine_xz_factor", 0.0)) >= 1.1, "pine canopies are wider/fuller (xz factor %.2f)" % float(summary.get("pine_xz_factor", 0.0)))
	var pine_eff: Color = summary.get("pine_effective_green", Color(1, 1, 1))
	var pine_sat := _saturation(pine_eff)
	check(_luma(pine_eff) <= 0.72 and pine_sat >= 0.70, "pine needles are darker and more saturated (luma %.3f <= 0.72, sat %.2f >= 0.70)" % [_luma(pine_eff), pine_sat])
	var min_stalks := 999
	var min_radius := INF
	for g in summary.groves:
		min_stalks = mini(min_stalks, int(g.stalks))
		min_radius = minf(min_radius, float(g.radius_m))
	check(min_stalks >= 30, "bamboo groves are denser (min %d stalks per grove, was 14-22)" % min_stalks)
	check(min_radius >= 3.0, "bamboo groves are wider (min radius %.2f m, was 2.40)" % min_radius)
	check(int(summary.grove_stalk_total) >= 150, "more bamboo stalks in total (%d, was 85)" % int(summary.grove_stalk_total))
	var bamboo_eff: Color = summary.get("bamboo_effective_green", Color(1, 1, 1))
	var bamboo_sat := _saturation(bamboo_eff)
	check(_luma(bamboo_eff) <= 0.36 and bamboo_sat >= 0.70, "bamboo greens are darker and more saturated (luma %.3f <= 0.36, sat %.2f >= 0.70)" % [_luma(bamboo_eff), bamboo_sat])

	scene.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
