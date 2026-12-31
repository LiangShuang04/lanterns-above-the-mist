class_name StorySites
extends RefCounted
## Story 009 - deterministic story-site anchors for the endless world
## (data/world_gen/migration.md section 5). The site table derives from the world
## seed alone, before any terrain is loaded: each site gets its own RandomNumberGenerator
## seeded world_seed + site_salt + global index, samples a polar point (azimuth, radius
## band) from data/world_gen/story_sites.json, and is rejected/resampled with an attempt
## cap when its slope exceeds the band's max_slope_deg or it lands closer than
## min_spacing to an already-placed site. Same seed -> identical table; ids
## "site_<kind>_<i>" are stable across runs and saves, so quest state can key on them.
##
## ground is duck-typed (scripts/world_gen/ground.gd or any stub with base_height_at /
## base_normal_at / height_at): with a ground, slopes are validated against the analytic
## base surface and pos.y is the base height there; with ground == null the slope filter
## is skipped and pos.y stays 0.0. Pure static functions, no state, no autoloads.

const RULES_PATH := "res://data/world_gen/story_sites.json"
const SITE_SALT_DEFAULT := 811
const ATTEMPTS_DEFAULT := 120
const MIN_SPACING_DEFAULT := 45.0
const MAX_SLOPE_DEFAULT := 30.0
const SLOPE_RING_DEFAULT := 0.75
const FLATTEN_BLEND_DEFAULT := 26.0
const SLOPE_EPS := 0.5


static func load_rules(path: String = RULES_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		return parsed
	return {}


## Site table for a seed: Array of {id: String, kind: String, pos: Vector3,
## radius: float, flatten_r: float}. Rules default to data/world_gen/story_sites.json;
## pass the same rules dict to every call to keep one world consistent. Sites whose band
## yields no valid spot within attempts_per_site are skipped (warning logged).
static func sites(seed: int, ground: Variant = null, rules: Dictionary = {}) -> Array:
	if rules.is_empty():
		rules = load_rules()
	var bands_raw: Variant = rules.get("bands", [])
	if not (bands_raw is Array) or (bands_raw as Array).is_empty():
		return []
	var salt: int = int(rules.get("site_salt", SITE_SALT_DEFAULT))
	var attempts: int = int(rules.get("attempts_per_site", ATTEMPTS_DEFAULT))
	var min_spacing: float = float(rules.get("min_spacing", MIN_SPACING_DEFAULT))
	var default_slope: float = float(rules.get("default_max_slope_deg", MAX_SLOPE_DEFAULT))
	var ring_frac: float = float(rules.get("slope_sample_radius", SLOPE_RING_DEFAULT))
	var flatten_blend: float = float(rules.get("flatten_blend", FLATTEN_BLEND_DEFAULT))
	var out: Array = []
	var global_index := 0
	for band_raw in bands_raw as Array:
		if not (band_raw is Dictionary):
			continue
		var band: Dictionary = band_raw
		var kind := String(band.get("kind", ""))
		if kind.is_empty():
			continue
		var min_dist := float(band.get("min_dist", 0.0))
		var max_dist := maxf(float(band.get("max_dist", min_dist)), min_dist)
		var radius := float(band.get("radius", 5.0))
		var max_slope := float(band.get("max_slope_deg", default_slope))
		for i in range(int(band.get("count", 0))):
			var rng := RandomNumberGenerator.new()
			rng.seed = seed + salt + global_index
			var placed := false
			for attempt in range(attempts):
				var azimuth := rng.randf() * TAU
				var dist := rng.randf_range(min_dist, max_dist)
				var pos2 := Vector2.RIGHT.rotated(azimuth) * dist
				if not _slope_ok(ground, pos2, radius, ring_frac, max_slope):
					continue
				if not _spacing_ok(pos2, out, min_spacing):
					continue
				out.append({
					"id": "site_%s_%d" % [kind, i],
					"kind": kind,
					"pos": Vector3(pos2.x, _ground_height(ground, pos2), pos2.y),
					"radius": radius,
					"flatten_r": radius + flatten_blend,
				})
				placed = true
				break
			if not placed:
				push_warning("StorySites: no valid spot for %s #%d on seed %d" % [kind, i, seed])
			global_index += 1
	return out


## Nearest site in table to pos (XZ distance); kind "" matches any kind. {} when the
## table is empty or holds no site of that kind.
static func nearest(table: Array, pos: Vector3, kind: String = "") -> Dictionary:
	var best: Dictionary = {}
	var best_d := INF
	for s_raw in table:
		var s: Dictionary = s_raw
		if not kind.is_empty() and String(s.get("kind", "")) != kind:
			continue
		var p: Vector3 = s.get("pos", Vector3.ZERO)
		var d := Vector2(p.x - pos.x, p.z - pos.z).length_squared()
		if d < best_d:
			best_d = d
			best = s
	return best


## 0..1 flattening weight at logical (x, z) for later terrain flattening
## (migration.md 5.3): 1.0 inside a site's radius, smoothstep down to 0.0 at its
## flatten_r; overlapping sites take the max. Pure function of the table.
static func flatten_weight(table: Array, x: float, z: float) -> float:
	var best := 0.0
	for s_raw in table:
		var s: Dictionary = s_raw
		var p: Vector3 = s.get("pos", Vector3.ZERO)
		var r := float(s.get("radius", 0.0))
		var outer := float(s.get("flatten_r", r))
		if outer <= r:
			outer = r + 0.001
		var d := Vector2(p.x - x, p.z - z).length()
		if d >= outer:
			continue
		var t := clampf((d - r) / (outer - r), 0.0, 1.0)
		best = maxf(best, 1.0 - t * t * (3.0 - 2.0 * t))
	return clampf(best, 0.0, 1.0)


static func _slope_ok(ground: Variant, pos2: Vector2, radius: float, ring_frac: float, max_slope: float) -> bool:
	if not (ground is Object):
		return true
	var ring := radius * ring_frac
	var offsets := [Vector2.ZERO, Vector2(ring, 0.0), Vector2(-ring, 0.0), Vector2(0.0, ring), Vector2(0.0, -ring)]
	for off_raw in offsets:
		var p: Vector2 = pos2 + off_raw
		if _slope_deg(ground, p.x, p.y) > max_slope:
			return false
	return true


static func _slope_deg(ground: Object, x: float, z: float) -> float:
	if ground.has_method("base_normal_at"):
		var n: Vector3 = ground.call(&"base_normal_at", x, z)
		if n.length_squared() > 0.0:
			return rad_to_deg(acos(clampf(n.normalized().y, -1.0, 1.0)))
	var method := StringName()
	if ground.has_method("base_height_at"):
		method = &"base_height_at"
	elif ground.has_method("height_at"):
		method = &"height_at"
	if method == StringName():
		return 0.0
	var dx := (float(ground.call(method, x + SLOPE_EPS, z)) - float(ground.call(method, x - SLOPE_EPS, z))) / (2.0 * SLOPE_EPS)
	var dz := (float(ground.call(method, x, z + SLOPE_EPS)) - float(ground.call(method, x, z - SLOPE_EPS))) / (2.0 * SLOPE_EPS)
	return rad_to_deg(atan(sqrt(dx * dx + dz * dz)))


static func _spacing_ok(pos2: Vector2, accepted: Array, min_spacing: float) -> bool:
	for s_raw in accepted:
		var p: Vector3 = (s_raw as Dictionary).get("pos", Vector3.ZERO)
		if Vector2(p.x, p.z).distance_to(pos2) < min_spacing:
			return false
	return true


static func _ground_height(ground: Variant, pos2: Vector2) -> float:
	if not (ground is Object):
		return 0.0
	if ground.has_method("base_height_at"):
		return float(ground.call(&"base_height_at", pos2.x, pos2.y))
	if ground.has_method("height_at"):
		return float(ground.call(&"height_at", pos2.x, pos2.y))
	return 0.0