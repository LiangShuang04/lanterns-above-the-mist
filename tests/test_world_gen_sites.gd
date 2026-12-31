extends SceneTree
## Story 009 - deterministic story-site anchors, no terrain loaded.
##   AC-1: sites(seed) -> Array[{id, kind, pos, radius}] from data/world_gen/story_sites.json
##         (distance bands from spawn, max slope, min spacing), migration.md section 5.
##   AC-2: same seed identical, different seeds differ; spacing and slope rules hold for
##         50 seeds.
##   AC-3: nearest(pos, kind) and flatten_weight(x, z) in 0..1.
## Stub grounds only (duck-typed base_height_at/base_normal_at/height_at): gentle hills
## (slope filter accepts everything), rolling ground (slopes cross the band caps), a
## uniform 64.7-degree plane (every candidate must be rejected). Slope re-checks are
## computed independently here, not through the module.
## Exit codes: 0 pass, 1 fail, 2 blocked (rules file missing).

const TIMEOUT := 300.0
const SEEDS := 50
const SEED_A := 1337
const SEED_B := 4242
const SPAWN_FLAT_OUTER := 95.0

var failures := 0


class GentleGround extends RefCounted:
	## Gentle analytic hills, max slope ~1.5 degrees: the slope filter accepts everything.
	func base_height_at(x: float, z: float) -> float:
		return 1.5 * sin(x * 0.01) + 1.5 * cos(z * 0.013)

	func base_normal_at(x: float, z: float) -> Vector3:
		const E := 0.5
		var dx := (base_height_at(x + E, z) - base_height_at(x - E, z)) / (2.0 * E)
		var dz := (base_height_at(x, z + E) - base_height_at(x, z - E)) / (2.0 * E)
		return Vector3(-dx, 1.0, -dz).normalized()

	func height_at(x: float, z: float) -> float:
		return base_height_at(x, z)


class RollingGround extends RefCounted:
	## Rolling ground whose slopes reach ~33 degrees, above the 20-26 degree band caps:
	## candidates on the steepest spots must be rejected, sites still land on the
	## gentler spots within the attempt cap.
	func base_height_at(x: float, z: float) -> float:
		return 10.0 * sin(x * 0.05) * cos(z * 0.04)

	func base_normal_at(x: float, z: float) -> Vector3:
		const E := 0.5
		var dx := (base_height_at(x + E, z) - base_height_at(x - E, z)) / (2.0 * E)
		var dz := (base_height_at(x, z + E) - base_height_at(x, z - E)) / (2.0 * E)
		return Vector3(-dx, 1.0, -dz).normalized()

	func height_at(x: float, z: float) -> float:
		return base_height_at(x, z)


class CliffGround extends RefCounted:
	## Uniform plane at atan(1.5 * sqrt(2)) = 64.76 degrees: every candidate must be
	## rejected, so the table is empty.
	func base_height_at(x: float, z: float) -> float:
		return 1.5 * (x + z)

	func base_normal_at(_x: float, _z: float) -> Vector3:
		return Vector3(-1.5, 1.0, -1.5).normalized()

	func height_at(x: float, z: float) -> float:
		return base_height_at(x, z)


func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("Story sites tests timed out")
		quit(1)
	)


func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1


func _run() -> void:
	var rules: Dictionary = StorySites.load_rules()
	var bands_raw: Variant = rules.get("bands", [])
	if rules.is_empty() or not (bands_raw is Array) or (bands_raw as Array).is_empty():
		print("Result: 0 failure(s), blocked (exit 2)")
		quit(2)
		return
	var bands: Array = bands_raw
	var min_spacing := float(rules.get("min_spacing", 45.0))
	var total := 0
	var kind_band: Dictionary = {}
	for b_raw in bands:
		var b: Dictionary = b_raw
		total += int(b.get("count", 0))
		kind_band[String(b.get("kind", ""))] = b
	print("rules: %d bands, %d sites requested, min_spacing %.1f m" % [bands.size(), total, min_spacing])

	print("== rules shape ==")
	var bands_ok := true
	var bands_spawn_ok := true
	for b_raw in bands:
		var b: Dictionary = b_raw
		if String(b.get("kind", "")).is_empty() or int(b.get("count", 0)) < 0:
			bands_ok = false
		if float(b.get("radius", 0.0)) <= 0.0:
			bands_ok = false
		var slope := float(b.get("max_slope_deg", 0.0))
		if slope <= 0.0 or slope > 90.0:
			bands_ok = false
		if float(b.get("min_dist", 0.0)) >= float(b.get("max_dist", 0.0)):
			bands_ok = false
		if float(b.get("min_dist", 0.0)) < SPAWN_FLAT_OUTER:
			bands_spawn_ok = false
	check(bands_ok, "every band has kind, count >= 0, radius > 0, 0 < min_dist < max_dist, slope in (0, 90]")
	check(bands_spawn_ok, "every band starts at least %.0f m from spawn (outside the flat spawn basin)" % SPAWN_FLAT_OUTER)

	print("== AC-1: table shape (seed %d, gentle ground) ==" % SEED_A)
	var gentle := GentleGround.new()
	var table: Array = StorySites.sites(SEED_A, gentle, rules)
	var counts := {}
	for s_raw in table:
		counts[s_raw.kind] = int(counts.get(s_raw.kind, 0)) + 1
	check(table.size() == total, "all %d requested sites placed (got %d): %s" % [total, table.size(), counts])
	var shape_ok := true
	var per_kind := {}
	for s_raw in table:
		var s: Dictionary = s_raw
		if not (s.get("id") is String and s.get("kind") is String and s.get("pos") is Vector3 and s.get("radius") is float):
			shape_ok = false
			continue
		if per_kind.has(s.id):
			shape_ok = false
		per_kind[s.id] = true
		var kind := String(s.kind)
		var n := int(per_kind.get("#n_" + kind, 0))
		if String(s.id) != "site_%s_%d" % [kind, n]:
			shape_ok = false
		per_kind["#n_" + kind] = n + 1
		if not kind_band.has(kind):
			shape_ok = false
			continue
		var b: Dictionary = kind_band[kind]
		if float(s.radius) != float(b.radius):
			shape_ok = false
		if float(s.get("flatten_r", 0.0)) <= float(s.radius):
			shape_ok = false
	check(shape_ok, "entries are {id: site_<kind>_<i>, kind, pos: Vector3, radius} with unique ids and band radii")
	var place_ok := true
	for s_raw in table:
		var s: Dictionary = s_raw
		var p: Vector3 = s.pos
		var b: Dictionary = kind_band[s.kind]
		var d := Vector2(p.x, p.z).length()
		if d < float(b.min_dist) or d > float(b.max_dist):
			place_ok = false
		## Vector3 stores real_t (float32 in this build), so the stored y is the ground
		## height rounded to float32; compare with a 1 mm tolerance, not exactly.
		if absf(p.y - gentle.base_height_at(p.x, p.z)) > 0.001:
			place_ok = false
	check(place_ok, "every site is inside its distance band from spawn and pos.y is the ground height there (1 mm tolerance for float32 storage)")

	print("== AC-2: determinism ==")
	var table2: Array = StorySites.sites(SEED_A, gentle, rules)
	check(_tables_equal(table, table2), "same seed %d: two calls are bit-identical (ids, kinds, positions, radii)" % SEED_A)
	var table_b: Array = StorySites.sites(SEED_B, gentle, rules)
	check(not _tables_equal(table, table_b), "different seed %d: the table differs from seed %d" % [SEED_B, SEED_A])

	print("== AC-2: %d seeds on gentle ground (spacing, slope, distinctness) ==" % SEEDS)
	var spacing_ok := true
	var slope_ok := true
	var count_ok := true
	var distinct_ok := true
	var prev: Array = []
	var have_prev := false
	for seed_value in range(1, SEEDS + 1):
		var t: Array = StorySites.sites(seed_value, gentle, rules)
		if t.size() != total:
			count_ok = false
		for i in range(t.size()):
			var si: Dictionary = t[i]
			for j in range(i + 1, t.size()):
				var sj: Dictionary = t[j]
				var pi: Vector3 = si.pos
				var pj: Vector3 = sj.pos
				if Vector2(pi.x - pj.x, pi.z - pj.z).length() < min_spacing:
					spacing_ok = false
			var slope := _slope_deg_of(gentle, si.pos.x, si.pos.z)
			if slope > float(kind_band[si.kind].max_slope_deg):
				slope_ok = false
		if have_prev and _tables_equal(prev, t):
			distinct_ok = false
		prev = t
		have_prev = true
	check(count_ok, "all %d seeds place all %d sites" % [SEEDS, total])
	check(spacing_ok, "min_spacing %.1f m holds for every pair of all %d seeds" % [min_spacing, SEEDS])
	check(slope_ok, "every accepted site is within its band slope cap (recomputed independently) for all %d seeds" % SEEDS)
	check(distinct_ok, "consecutive seeds produce different tables")

	print("== AC-2: slope rejection ==")
	var cliff_table: Array = StorySites.sites(SEED_A, CliffGround.new(), rules)
	check(cliff_table.is_empty(), "uniform 64.8-degree plane: every candidate rejected, empty table (got %d)" % cliff_table.size())
	var roll := RollingGround.new()
	var roll_table: Array = StorySites.sites(SEED_A, roll, rules)
	var roll_slope_ok := true
	for s_raw in roll_table:
		var s: Dictionary = s_raw
		if _slope_deg_of(roll, s.pos.x, s.pos.z) > float(kind_band[s.kind].max_slope_deg):
			roll_slope_ok = false
	check(roll_slope_ok, "rolling ground (~33 deg max): every accepted site is within its band slope cap")
	check(roll_table.size() > 0 and roll_table.size() <= total, "rolling ground: sites still land on the gentler spots (%d/%d placed)" % [roll_table.size(), total])

	print("== AC-3: nearest ==")
	var target: Dictionary = {}
	for s_raw in table:
		if String(s_raw.kind) == "ruins":
			target = s_raw
			break
	var near: Dictionary = StorySites.nearest(table, target.pos + Vector3(3.0, 0.0, -2.0), "ruins")
	check(near.get("id", "") == target.id, "nearest(pos, 'ruins') 3.6 m from a ruins site returns it (%s)" % near.get("id", "<none>"))
	var expect_any: Dictionary = {}
	var expect_d := INF
	for s_raw in table:
		var s: Dictionary = s_raw
		var p: Vector3 = s.pos
		var d := Vector2(p.x - 1000.0, p.z - 1000.0).length_squared()
		if d < expect_d:
			expect_d = d
			expect_any = s
	var any_near: Dictionary = StorySites.nearest(table, Vector3(1000.0, 0.0, 1000.0), "")
	check(any_near.get("id", "") == expect_any.id, "nearest(pos, '') returns the globally nearest site (%s)" % any_near.get("id", "<none>"))
	check(StorySites.nearest(table, Vector3.ZERO, "no_such_kind").is_empty(), "nearest with an unknown kind returns {}")
	check(StorySites.nearest([], Vector3.ZERO, "").is_empty(), "nearest on an empty table returns {}")

	print("== AC-3: flatten_weight ==")
	var fw_center := true
	for s_raw in table:
		var s: Dictionary = s_raw
		if StorySites.flatten_weight(table, s.pos.x, s.pos.z) != 1.0:
			fw_center = false
	check(fw_center, "flatten_weight == 1.0 at every site center")
	check(StorySites.flatten_weight(table, 0.0, 0.0) == 0.0, "flatten_weight == 0.0 at spawn (>= 120 m from every site)")
	var synth: Array = [{"id": "site_test_0", "kind": "test", "pos": Vector3(0.0, 0.0, 0.0), "radius": 10.0, "flatten_r": 36.0}]
	var mid := StorySites.flatten_weight(synth, 23.0, 0.0)
	check(StorySites.flatten_weight(synth, 10.0, 0.0) == 1.0 and mid > 0.49 and mid < 0.51, "synthetic site: weight 1.0 at the radius edge, %.4f at the halfway point" % mid)
	check(StorySites.flatten_weight(synth, 36.0, 0.0) == 0.0 and StorySites.flatten_weight(synth, 40.0, 0.0) == 0.0, "weight 0.0 at and beyond flatten_r")
	check(StorySites.flatten_weight([], 0.0, 0.0) == 0.0, "empty table -> 0.0")
	var mono := true
	var last := 1.0
	for d in range(0, 41):
		var w := StorySites.flatten_weight(synth, float(d), 0.0)
		if w > last + 0.000001 or w < 0.0 or w > 1.0:
			mono = false
		last = w
	check(mono, "weight decreases monotonically from the center outward, stays in 0..1")
	var synth2: Array = [
		{"id": "site_a", "kind": "test", "pos": Vector3(0.0, 0.0, 0.0), "radius": 10.0, "flatten_r": 36.0},
		{"id": "site_b", "kind": "test", "pos": Vector3(30.0, 0.0, 0.0), "radius": 10.0, "flatten_r": 36.0},
	]
	var w_overlap := StorySites.flatten_weight(synth2, 20.0, 0.0)
	check(w_overlap == 1.0 and w_overlap > StorySites.flatten_weight(synth, 20.0, 0.0), "overlapping sites take the max weight (point inside site_b weights 1.0, not the sum)")

	print("== sites(seed) without ground ==")
	var bare: Array = StorySites.sites(SEED_A, null, rules)
	var bare_ok := bare.size() == total
	var bare_ids_ok := true
	for i in range(bare.size()):
		var b: Dictionary = bare[i]
		if float(b.pos.y) != 0.0:
			bare_ok = false
		if i < table.size():
			var g: Dictionary = table[i]
			if String(b.id) != String(g.id) or float(b.pos.x) != float(g.pos.x) or float(b.pos.z) != float(g.pos.z):
				bare_ids_ok = false
	check(bare_ok, "sites(seed) with no ground: slope filter skipped, all sites placed, pos.y == 0.0")
	check(bare_ids_ok, "same sites and XZ positions as the grounded run (ground only affects slope and pos.y)")

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)


func _slope_deg_of(ground: Object, x: float, z: float) -> float:
	var n: Vector3 = ground.call(&"base_normal_at", x, z)
	return rad_to_deg(acos(clampf(n.normalized().y, -1.0, 1.0)))


func _tables_equal(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in range(a.size()):
		var sa: Dictionary = a[i]
		var sb: Dictionary = b[i]
		if String(sa.id) != String(sb.id) or String(sa.kind) != String(sb.kind):
			return false
		var pa: Vector3 = sa.pos
		var pb: Vector3 = sb.pos
		if pa.x != pb.x or pa.y != pb.y or pa.z != pb.z:
			return false
		if float(sa.radius) != float(sb.radius) or float(sa.get("flatten_r", 0.0)) != float(sb.get("flatten_r", 0.0)):
			return false
	return true