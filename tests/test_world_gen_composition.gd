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

	scene.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
