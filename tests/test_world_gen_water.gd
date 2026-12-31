extends SceneTree
## Story 011 — water: level choice, follow snapping, is_underwater, coverage fraction.
##
## AC-1: scripts/world_gen/water.gd (Node3D): setup(ground), follow(node), constant water
##   level, mesh follows in snapped steps, is_underwater(pos).
## AC-2: fraction of 1000 sampled columns below the level for world seeds 1337 and 4242,
##   and the spawn radius (40 m) stays dry.
## AC-3: one draw call (exactly one MeshInstance3D + one ShaderMaterial), follow does not
##   allocate nodes.
##
## The ground is a minimal STUB that mirrors scripts/world_gen/ground.gd's analytic base
## surface (base_height_at, lines 283-296, and the noise setup, lines 233-272) so the
## coverage numbers match the real terrain without building voxel terrain. ground.gd is
## being edited by another agent; the stub must be re-checked if its formula changes.
##
## Exit codes: 0 all checks passed, 1 a check failed.

const TIMEOUT := 120.0
const SEED_A := 1337
const SEED_C := 4242
const SAMPLE_COUNT := 1000
const SAMPLE_RADIUS := 400.0
const SPAWN_RADIUS := 40.0
const SPAWN_SAMPLES := 300
## Fixed RNG for the sample columns: the SAME 1000 columns for every world seed, so the
## fractions are comparable and deterministic.
const SAMPLE_SEED := 90210
## Mirrors water.gd FOLLOW_SNAP; if the node changes it, the snap check fails loudly.
const EXPECTED_SNAP := 2.0

## Mirrors ground.gd constants (lines 125-145).
const HEIGHT_OFFSET := 14.0
const MACRO_FREQ := 0.0018
const MACRO_AMP := 10.0
const BIG_FREQ := 0.006
const BIG_AMP := 5.0
const FINE_FREQ := 0.035
const FINE_AMP := 1.0
const RIDGE_FREQ := 0.0065
const RIDGE_AMP := 75.0
const CRAG_FREQ := 0.022
const CRAG_AMP := 19.0
const RANGE_FREQ := 0.0014
const RANGE_LO := -0.05
const RANGE_HI := 0.40
const SPAWN_FLAT_INNER := 40.0
const SPAWN_FLAT_OUTER := 95.0
const CLIFF_STEP := 5.0
const CLIFF_BLEND := 0.45

var failures := 0


class StubGround extends Node3D:
	## Minimal stand-in for scripts/world_gen/ground.gd: only base_height_at/height_at,
	## same formula and noise setup, no voxels, no edits.
	var world_seed: int = 0
	var _macro := FastNoiseLite.new()
	var _big := FastNoiseLite.new()
	var _fine := FastNoiseLite.new()
	var _ridge := FastNoiseLite.new()
	var _crag := FastNoiseLite.new()
	var _range := FastNoiseLite.new()

	func configure(s: int) -> void:
		world_seed = s
		_macro.seed = world_seed + 7
		_macro.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_macro.frequency = MACRO_FREQ
		_macro.fractal_type = FastNoiseLite.FRACTAL_FBM
		_macro.fractal_octaves = 3
		_macro.fractal_gain = 0.5
		_macro.fractal_lacunarity = 2.0
		_big.seed = world_seed
		_big.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_big.frequency = BIG_FREQ
		_big.fractal_type = FastNoiseLite.FRACTAL_FBM
		_big.fractal_octaves = 4
		_big.fractal_gain = 0.5
		_big.fractal_lacunarity = 2.0
		_fine.seed = world_seed + 101
		_fine.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_fine.frequency = FINE_FREQ
		_fine.fractal_octaves = 2
		_ridge.seed = world_seed + 31
		_ridge.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_ridge.frequency = RIDGE_FREQ
		_ridge.fractal_type = FastNoiseLite.FRACTAL_FBM
		_ridge.fractal_octaves = 3
		_ridge.fractal_gain = 0.5
		_ridge.fractal_lacunarity = 2.0
		_crag.seed = world_seed + 53
		_crag.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_crag.frequency = CRAG_FREQ
		_crag.fractal_type = FastNoiseLite.FRACTAL_FBM
		_crag.fractal_octaves = 3
		_crag.fractal_gain = 0.5
		_crag.fractal_lacunarity = 2.0
		_range.seed = world_seed + 77
		_range.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_range.frequency = RANGE_FREQ
		_range.fractal_type = FastNoiseLite.FRACTAL_FBM
		_range.fractal_octaves = 2
		_range.fractal_gain = 0.5
		_range.fractal_lacunarity = 2.0

	## ground.gd base_height_at (lines 283-296), verbatim formula.
	func base_height_at(x: float, z: float) -> float:
		var valley := HEIGHT_OFFSET + _macro.get_noise_2d(x, z) * MACRO_AMP \
			+ _big.get_noise_2d(x, z) * BIG_AMP + _fine.get_noise_2d(x, z) * FINE_AMP
		var range_mask := smoothstep(RANGE_LO, RANGE_HI, _range.get_noise_2d(x, z))
		var dist := sqrt(x * x + z * z)
		var gentle := smoothstep(SPAWN_FLAT_INNER, SPAWN_FLAT_OUTER, dist)
		var r1 := pow(maxf(1.0 - absf(_ridge.get_noise_2d(x, z)), 0.0), 2.0)
		var r2 := pow(maxf(1.0 - absf(_crag.get_noise_2d(x, z)), 0.0), 2.5)
		var raw := valley + (r1 * RIDGE_AMP + r2 * CRAG_AMP) * range_mask * gentle
		var t := raw / CLIFF_STEP
		var fl: float = floorf(t)
		var terr: float = (fl + smoothstep(0.25, 0.75, t - fl)) * CLIFF_STEP
		raw = lerpf(raw, terr, CLIFF_BLEND * range_mask * gentle)
		return raw * gentle + HEIGHT_OFFSET * (1.0 - gentle)

	func height_at(x: float, z: float) -> float:
		return base_height_at(x, z)


func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("Water tests timed out")
		quit(1)
	)


func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1


func _run() -> void:
	var water_script: Script = load("res://scripts/world_gen/water.gd")
	check(water_script != null, "scripts/world_gen/water.gd loads")
	var shader: Shader = load("res://scripts/world_gen/water.gdshader")
	check(shader != null, "scripts/world_gen/water.gdshader loads (compiles as text)")
	if water_script == null or shader == null:
		print("Result: %d failure(s)" % failures)
		quit(0 if failures == 0 else 1)
		return

	# --- AC-1/AC-3: the water node first (it also gives us the level accessor) ---
	var host := Node3D.new()
	root.add_child(host)
	var stub := StubGround.new()
	stub.configure(SEED_A)
	host.add_child(stub)
	var water: Node3D = water_script.new()
	host.add_child(water)
	water.call("setup", stub)
	var level := float(water.call("water_level"))
	check(level < HEIGHT_OFFSET, "water level %.2f is below the spawn basin height %.1f" % [level, HEIGHT_OFFSET])
	var surface: MeshInstance3D = water.call("surface")
	check(surface != null, "water builds a MeshInstance3D child")
	var mesh_count := 0
	for c in water.get_children():
		if c is MeshInstance3D:
			mesh_count += 1
	check(mesh_count == 1, "exactly one MeshInstance3D under the water node (one draw call): %d" % mesh_count)
	var mat: ShaderMaterial = surface.material_override
	check(mat != null and mat.shader == shader, "the plane uses the water ShaderMaterial")

	# --- AC-1: follow snapping ---
	var target := Node3D.new()
	host.add_child(target)
	target.global_position = Vector3(31.7, 14.0, -18.2)
	water.call("follow", target)
	await physics_frame
	await physics_frame
	var pos: Vector3 = surface.global_position
	check(is_equal_approx(pos.y, level), "mesh sits at the constant level y=%.2f (got %.3f)" % [level, pos.y])
	check(is_equal_approx(fmod(pos.x, EXPECTED_SNAP), 0.0) and is_equal_approx(fmod(pos.z, EXPECTED_SNAP), 0.0),
		"mesh x/z snapped to %.1f m steps (got %s)" % [EXPECTED_SNAP, pos])
	check(Vector2(pos.x - target.global_position.x, pos.z - target.global_position.z).length() <= EXPECTED_SNAP,
		"mesh follows the target within one snap step (offset %.2f m)" \
		% Vector2(pos.x - target.global_position.x, pos.z - target.global_position.z).length())
	var children_before := host.get_child_count()
	target.global_position = Vector3(122.4, 14.0, -63.9)
	await physics_frame
	await physics_frame
	pos = surface.global_position
	check(is_equal_approx(fmod(pos.x, EXPECTED_SNAP), 0.0) and is_equal_approx(fmod(pos.z, EXPECTED_SNAP), 0.0),
		"mesh re-snaps after the target moves (got %s)" % str(pos))
	check(host.get_child_count() == children_before,
		"follow allocates no nodes (host children still %d)" % children_before)

	# --- AC-1: is_underwater (needs lake and hill columns; find them on seed A) ---
	var lake_col := _find_column(stub, level, true)
	var hill_col := _find_column(stub, level, false)
	check(lake_col != Vector2.INF and hill_col != Vector2.INF,
		"sample area contains both a lake column (%s) and a hill column (%s)" % [str(lake_col), str(hill_col)])
	if lake_col != Vector2.INF:
		check(bool(water.call("is_underwater", Vector3(lake_col.x, level - 0.5, lake_col.y))),
			"is_underwater true below the level over a lake column")
		check(not bool(water.call("is_underwater", Vector3(lake_col.x, level + 0.5, lake_col.y))),
			"is_underwater false above the level over a lake column")
	if hill_col != Vector2.INF:
		check(not bool(water.call("is_underwater", Vector3(hill_col.x, level - 0.5, hill_col.y))),
			"is_underwater false below the level over a hill (the ground is above water there)")

	# --- AC-2: coverage fraction over the two world seeds, fixed 1000 columns ---
	var columns := _sample_columns(SAMPLE_COUNT, SAMPLE_RADIUS, SAMPLE_SEED)
	var heights := {}
	for seed_value in [SEED_A, SEED_C]:
		var s := StubGround.new()
		s.configure(seed_value)
		var hs: Array = []
		for co in columns:
			hs.append(s.base_height_at(co.x, co.y))
		heights[seed_value] = hs
		s.free()
	# level sweep: fraction below a range of candidate levels (evidence for the choice)
	print("level sweep (fraction of %d columns below the level):" % SAMPLE_COUNT)
	var probe := 8.0
	while probe <= 14.001:
		var line := "  level %.1f:" % probe
		for seed_value in [SEED_A, SEED_C]:
			var hs: Array = heights[seed_value]
			var below := 0
			for h in hs:
				if float(h) < probe:
					below += 1
			line += "  seed %d %.1f%%" % [seed_value, 100.0 * float(below) / float(hs.size())]
		print(line)
		probe += 0.5
	var fractions := {}
	for seed_value in [SEED_A, SEED_C]:
		var hs: Array = heights[seed_value]
		var below := 0
		var lowest := 1e9
		var highest := -1e9
		for h in hs:
			if float(h) < level:
				below += 1
			lowest = minf(lowest, float(h))
			highest = maxf(highest, float(h))
		fractions[seed_value] = float(below) / float(columns.size())
		print("seed %d: %d/%d columns below level %.2f (%.1f%%), heights %.1f..%.1f m" \
			% [seed_value, below, columns.size(), level, fractions[seed_value] * 100.0, lowest, highest])
	# determinism: a fresh stub on the same seed counts exactly the same
	var stub_again := StubGround.new()
	stub_again.configure(SEED_A)
	var below_again := 0
	for co in columns:
		if stub_again.base_height_at(co.x, co.y) < level:
			below_again += 1
	stub_again.free()
	check(float(below_again) / float(columns.size()) == fractions[SEED_A],
		"coverage is deterministic: fresh stub on seed %d counts the same %d columns below level" % [SEED_A, below_again])
	for seed_value in [SEED_A, SEED_C]:
		var pct: float = float(fractions[seed_value]) * 100.0
		check(pct >= 5.0 and pct <= 20.0,
			"seed %d: %.1f%% of 1000 sampled columns are below the level (target 5-20%%)" % [seed_value, pct])

	# --- AC-2: the spawn radius stays dry ---
	var spawn_points := _sample_columns(SPAWN_SAMPLES, SPAWN_RADIUS, SAMPLE_SEED + 1)
	for seed_value in [SEED_A, SEED_C]:
		var s := StubGround.new()
		s.configure(seed_value)
		var wet := 0
		var min_h := 1e9
		for co in spawn_points:
			var h: float = s.base_height_at(co.x, co.y)
			min_h = minf(min_h, h)
			if h < level:
				wet += 1
		check(wet == 0, "spawn radius %.0f m dry on seed %d: 0/%d points below level (min height %.2f m)" \
			% [SPAWN_RADIUS, seed_value, spawn_points.size(), min_h])
		s.free()

	host.free()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)


## Fixed deterministic sample points in a disc of the given radius.
func _sample_columns(count: int, radius: float, rng_seed: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	var out: Array = []
	for i in range(count):
		var a := rng.randf() * TAU
		var r := radius * sqrt(rng.randf())
		out.append(Vector2(cos(a) * r, sin(a) * r))
	return out


func _find_column(stub: StubGround, level: float, want_wet: bool) -> Vector2:
	var columns := _sample_columns(SAMPLE_COUNT, SAMPLE_RADIUS, SAMPLE_SEED)
	for co in columns:
		var h: float = stub.base_height_at(co.x, co.y)
		if want_wet == (h < level):
			return co
	return Vector2.INF