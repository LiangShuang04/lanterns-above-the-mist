extends SceneTree
## Story 014 - tests for scripts/world_gen/biomes.gd (the seeded biome field).
## Pure logic: no scene, no ground, no autoloads touched.
##
## AC-1: the config (data/world_gen/biomes.json) parses and every biome carries a
##       ground scan slug (folder exists), tree/rock densities and fog tint; the
##       spawn radius of 150 m is meadow.
## AC-2: deterministic per seed (two instances bit-identical, a different seed
##       diverges); continuous (no weight jumps > 0.1 per metre along a 2 km path,
##       fixed and gently varying height/slope); at least 4 biomes within 2 km of
##       spawn for seeds 1337, 4242, 555.
## Exit codes: 0 all checks passed, 1 a check failed.

const CONFIG := "res://data/world_gen/biomes.json"
const TIMEOUT := 120.0
const SEEDS := [1337, 4242, 555]
const EXPECTED_IDS := ["meadow", "bamboo_forest", "pine_highland", "karst", "snow_peak", "marsh"]
const PATH_END := Vector2(1400.0, 1400.0) # 1980 m from spawn, inside the 2 km radius
const STEP := 1.0 # metres per continuity sample
const MAX_JUMP_PER_M := 0.1

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func() -> void:
		push_error("World biomes tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _run() -> void:
	var t0 := Time.get_ticks_msec()
	_config_checks()
	for s in SEEDS:
		_seed_checks(int(s))
	_cost_report()
	print("Result: %d failure(s), %.0f ms" % [failures, float(Time.get_ticks_msec() - t0)])
	quit(0 if failures == 0 else 1)

func _config_checks() -> void:
	print("== data/world_gen/biomes.json ==")
	check(FileAccess.file_exists(CONFIG), "config exists at res://data/world_gen/biomes.json")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CONFIG))
	check(parsed is Dictionary, "config parses as a JSON object")
	if not (parsed is Dictionary):
		return
	var biomes_raw: Variant = (parsed as Dictionary).get("biomes", [])
	var count: int = biomes_raw.size() if biomes_raw is Array else -1
	check(biomes_raw is Array and count == 6, "six biome entries (got %d)" % count)
	var ids: Array = []
	for b_raw in (biomes_raw if biomes_raw is Array else []):
		if b_raw is Dictionary:
			ids.append(String((b_raw as Dictionary).get("id", "")))
	check(ids == EXPECTED_IDS, "biome ids are the design list: %s" % str(ids))
	var tex_dir := DirAccess.open("res://assets/polyhaven/textures")
	for b_raw in (biomes_raw if biomes_raw is Array else []):
		if not (b_raw is Dictionary):
			continue
		var e: Dictionary = b_raw
		var id := String(e.get("id", "?"))
		var slug := String(e.get("ground_slug", ""))
		check(not slug.is_empty(), "%s: ground_slug set (%s)" % [id, slug])
		check(tex_dir != null and tex_dir.dir_exists(slug),
				"%s: ground scan folder exists (assets/polyhaven/textures/%s)" % [id, slug])
		var trees := float(e.get("tree_density", -1.0))
		var rocks := float(e.get("rock_density", -1.0))
		check(trees >= 0.0 and trees <= 1.0, "%s: tree_density in 0..1 (%.3f)" % [id, trees])
		check(rocks >= 0.0 and rocks <= 1.0, "%s: rock_density in 0..1 (%.3f)" % [id, rocks])
		var tint: Variant = e.get("fog_tint", [])
		check(tint is Array and (tint as Array).size() == 3, "%s: fog_tint is [r, g, b]" % id)
		var tint_ok := true
		if tint is Array:
			for c in (tint as Array):
				tint_ok = tint_ok and float(c) >= 0.0 and float(c) <= 1.0
		check(tint_ok, "%s: fog_tint components in 0..1" % id)

func _seed_checks(seed_value: int) -> void:
	print("== seed %d ==" % seed_value)
	var field := WorldBiomes.new(seed_value)
	check(field.loaded, "field loads the config")
	check(field.biome_ids() == EXPECTED_IDS, "biome_ids() lists the six ids in config order")
	var info := field.info("karst")
	check(String(info.get("ground_slug", "")) == "rock_face_03", "info('karst') returns its config entry")
	check(field.info("not_a_biome").is_empty(), "info() of an unknown id is {}")

	# AC-1: the spawn radius is meadow.
	var pts: Array[Vector2] = [Vector2.ZERO, Vector2(149.0, 0.0)]
	for k in 16:
		var a := TAU * float(k) / 16.0
		pts.append(Vector2(cos(a), sin(a)) * 140.0)
	var bad_spawn := 0
	for p in pts:
		if field.dominant(p.x, p.y, 10.0, 0.2) != "meadow":
			bad_spawn += 1
	check(bad_spawn == 0, "all %d points within the 150 m spawn radius are meadow (%d wrong)" % [pts.size(), bad_spawn])
	var w0: Dictionary = field.weights(0.0, 0.0, 10.0, 0.2)
	check(float(w0.get("meadow", 0.0)) >= 0.999, "meadow weight at the spawn point is 1.0")
	var keys_ok := true
	for id in field.biome_ids():
		keys_ok = keys_ok and w0.has(id)
	check(keys_ok and w0.size() == field.biome_ids().size(), "weights() returns one entry per biome")

	# AC-2: determinism.
	var coords: Array[Vector2] = [
		Vector2(0, 0), Vector2(120, -60), Vector2(-260, 140), Vector2(410, 380),
		Vector2(-540, -220), Vector2(700, -120), Vector2(-320, 830), Vector2(980, 640),
		Vector2(-860, -410), Vector2(1300, 220), Vector2(240, 1500), Vector2(-1100, 900),
	]
	var same_seed := WorldBiomes.new(seed_value)
	var other_seed := WorldBiomes.new(seed_value + 1)
	var identical := true
	var diverged := 0
	for c in coords:
		var wa: Dictionary = field.weights(c.x, c.y, 12.0, 0.3)
		var wb: Dictionary = same_seed.weights(c.x, c.y, 12.0, 0.3)
		var wc: Dictionary = other_seed.weights(c.x, c.y, 12.0, 0.3)
		for id in wa:
			if float(wa[id]) != float(wb[id]):
				identical = false
			if absf(float(wa[id]) - float(wc[id])) > 0.000001:
				diverged += 1
	check(identical, "same seed: two instances bit-identical at %d fixed coordinates" % coords.size())
	check(diverged > 0, "different seed (%d) diverges at %d/%d coordinate weights" % [seed_value + 1, diverged, coords.size() * coords.size()])

	# AC-2: continuity along the 2 km path, fixed and gently varying height/slope.
	var worst := 0.0
	for pass_i in 2:
		var prev: Dictionary = {}
		var steps := int(PATH_END.length() / STEP)
		for i in range(steps + 1):
			var t := float(i) / float(steps)
			var p := PATH_END * t
			var h := 12.0 if pass_i == 0 else _path_height(t)
			var s := 0.30 if pass_i == 0 else _path_slope(t)
			var w := field.weights(p.x, p.y, h, s)
			if not prev.is_empty():
				for id in w:
					worst = maxf(worst, absf(float(w[id]) - float(prev[id])) / STEP)
			prev = w
	check(worst <= MAX_JUMP_PER_M,
			"seed %d: no weight jump over %.1f per metre along the path (worst %.4f, fixed and varying h/s)"
			% [seed_value, MAX_JUMP_PER_M, worst])

	# AC-2: at least 4 biomes within 2 km of spawn on the terrain-like path.
	var seen: Dictionary = {}
	var steps := int(PATH_END.length() / STEP)
	for i in range(steps + 1):
		var t := float(i) / float(steps)
		var p := PATH_END * t
		var id := field.dominant(p.x, p.y, _path_height(t), _path_slope(t))
		seen[id] = true
	var seen_ids: Array = seen.keys()
	seen_ids.sort()
	check(seen.size() >= 4, "seed %d: %d distinct biomes within 2 km of spawn: %s" % [seed_value, seen.size(), str(seen_ids)])

## Terrain-like inputs for the path walk: lowland start (marsh), a climb through the
## bamboo/pine bands to a snow peak, slopes rising mid-way for the karst. Smooth and
## gentle, like real terrain a few hundred metres out from spawn.
static func _path_height(t: float) -> float:
	var climb := _smooth((t - 0.30) / 0.55)
	return 5.0 + 55.0 * climb + 3.0 * sin(t * 25.0)

static func _path_slope(t: float) -> float:
	return 0.10 + 0.60 * _smooth((t - 0.25) / 0.50) + 0.10 * sin(t * 31.0)

static func _smooth(u: float) -> float:
	var t := clampf(u, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)

func _cost_report() -> void:
	var field := WorldBiomes.new(1337)
	var n := 2000
	var t0 := Time.get_ticks_usec()
	var acc := 0.0
	for i in range(n):
		var w := field.weights(float(i % 2000) - 1000.0, float(i / 7) - 300.0, 12.0 + float(i % 40), 0.3)
		acc += float(w.get("meadow", 0.0))
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("cost: %.3f ms per weights() call (6 biomes, headless; sum %.1f)" % [ms / float(n), acc])