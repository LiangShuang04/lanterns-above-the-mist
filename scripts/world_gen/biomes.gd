class_name WorldBiomes
extends RefCounted
## Story 014 - the seeded biome field of the endless world: pure logic (RefCounted),
## no scene tree, no autoloads, no nodes. Built once per world seed from
## data/world_gen/biomes.json; every query is pure math.
##
## Units: x/z are logical world metres with the spawn at the origin; height is metres;
## slope is rise/run (0 = flat, 1 = 45 degrees), the same measure story_sites.gd uses.
##
## Public API (callable from the main thread or a worker thread; FastNoiseLite.
## get_noise_2d does not mutate, so a built instance is safe to read from several
## threads as long as no thread writes to it):
##   WorldBiomes.new(seed)                      build the field for one world seed
##   .loaded                                    bool, true when the config parsed
##   .biome_ids() -> Array[String]              ordered biome ids from the config
##   .info(biome_id) -> Dictionary              ground_slug, tree_density, rock_density,
##                                              fog_tint, ... (a copy of the config entry)
##   .weights(x, z, height, slope) -> Dictionary
##                                              biome id -> affinity 0..1. The values are
##                                              independent affinities, NOT normalised
##                                              probabilities; consumers may sum them.
##   .dominant(x, z, height, slope) -> String   highest affinity; ties go to config order
##
## Continuity: the noise masks are sampled on a GRID_M lattice and combined with
## smoothstep interpolation, so every weight moves at most ~1.5/GRID_M per metre
## (plus at most 1.5/blend_m per metre near the spawn): under the 0.1-per-metre
## budget with margin, whatever the noise frequencies. Height/slope gates are smooth
## windows, so weights stay continuous while the terrain inputs vary smoothly.
## Determinism: everything derives from the seed through FastNoiseLite; the same seed
## gives bit-identical weights, a different seed a different field.
## Cost: one query is 4 lattice corners x N_biomes noise samples plus a few gates
## (measured ~0.005 ms for 6 biomes); call it per column/chunk, not per frame point.

const CONFIG_PATH := "res://data/world_gen/biomes.json"
const GRID_M := 32.0
const FALLBACK_SPAWN_RADIUS := 150.0
const FALLBACK_SPAWN_BLEND := 80.0
const SLOPE_FADE := 0.12
const UNBOUNDED := 1.0e9

var seed_value: int = 0
var loaded: bool = false

var _ids: Array[String] = []
var _entries: Array[Dictionary] = []
var _noises: Array[FastNoiseLite] = []
var _spawn_index: int = -1
var _spawn_radius: float = FALLBACK_SPAWN_RADIUS
var _spawn_blend: float = FALLBACK_SPAWN_BLEND


func _init(p_seed: int = 0, config_path: String = CONFIG_PATH) -> void:
	seed_value = p_seed
	_load(config_path)


func biome_ids() -> Array[String]:
	return _ids.duplicate()


## Copy of the config entry for biome_id (ground_slug, tree_density, rock_density,
## fog_tint, fog_density, weight); {} for an unknown id.
func info(biome_id: String) -> Dictionary:
	for i in _ids.size():
		if _ids[i] == biome_id:
			return _entries[i].duplicate(true)
	return {}


## Affinities 0..1 at logical (x, z) for terrain height/slope (metres, rise/run).
## Inside the spawn radius only the spawn biome survives (weight 1.0 at the origin);
## outside it the field fades in over spawn blend_m.
func weights(x: float, z: float, height: float, slope: float) -> Dictionary:
	var out := {}
	if not loaded:
		return out
	var gx := x / GRID_M
	var gz := z / GRID_M
	var i0 := int(floor(gx))
	var j0 := int(floor(gz))
	var tx := _smooth01(gx - float(i0))
	var tz := _smooth01(gz - float(j0))
	var x0 := float(i0) * GRID_M
	var z0 := float(j0) * GRID_M
	var x1 := x0 + GRID_M
	var z1 := z0 + GRID_M
	for b in _ids.size():
		var n: FastNoiseLite = _noises[b]
		var m00 := _mask(b, n, x0, z0)
		var m10 := _mask(b, n, x1, z0)
		var m01 := _mask(b, n, x0, z1)
		var m11 := _mask(b, n, x1, z1)
		var mask := lerpf(lerpf(m00, m10, tx), lerpf(m01, m11, tx), tz)
		out[_ids[b]] = mask * _gate(b, height, slope)
	var d := sqrt(x * x + z * z)
	var t := _smooth01((d - _spawn_radius) / _spawn_blend)
	for b in _ids.size():
		var id := _ids[b]
		if b == _spawn_index:
			out[id] = maxf(float(out[id]), 1.0 - t)
		else:
			out[id] = float(out[id]) * t
	return out


## The biome with the highest affinity at (x, z, height, slope); ties go to config
## order. "" only when the config failed to load.
func dominant(x: float, z: float, height: float, slope: float) -> String:
	var wts := weights(x, z, height, slope)
	var best := ""
	var best_w := -1.0
	for id in _ids:
		var v := float(wts.get(id, 0.0))
		if v > best_w:
			best_w = v
			best = id
	return best


func _load(path: String) -> void:
	loaded = false
	_ids.clear()
	_entries.clear()
	_noises.clear()
	_spawn_index = -1
	if not FileAccess.file_exists(path):
		push_warning("WorldBiomes: no config at %s" % path)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		push_warning("WorldBiomes: %s is not a JSON object" % path)
		return
	var rules: Dictionary = parsed
	var entries_raw: Variant = rules.get("biomes", [])
	if not (entries_raw is Array):
		push_warning("WorldBiomes: %s has no biome list" % path)
		return
	for e_raw in entries_raw:
		if not (e_raw is Dictionary):
			continue
		var e: Dictionary = e_raw
		var id := String(e.get("id", ""))
		if id.is_empty() or _ids.has(id):
			continue
		_ids.append(id)
		_entries.append(e)
		_noises.append(_make_noise(e))
	if _ids.is_empty():
		return
	var spawn_raw: Variant = rules.get("spawn", {})
	if spawn_raw is Dictionary:
		var spawn: Dictionary = spawn_raw
		_spawn_radius = maxf(float(spawn.get("radius_m", FALLBACK_SPAWN_RADIUS)), 0.0)
		_spawn_blend = maxf(float(spawn.get("blend_m", FALLBACK_SPAWN_BLEND)), 1.0)
		_spawn_index = _ids.find(String(spawn.get("biome", "")))
	if _spawn_index < 0:
		_spawn_index = 0
	loaded = true


func _make_noise(entry: Dictionary) -> FastNoiseLite:
	var w: Dictionary = entry.get("weight", {})
	var n := FastNoiseLite.new()
	n.seed = seed_value + int(w.get("noise_seed_offset", 0))
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = float(w.get("noise_frequency", 0.005))
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = int(w.get("noise_octaves", 2))
	n.fractal_gain = float(w.get("noise_gain", 0.5))
	n.fractal_lacunarity = float(w.get("noise_lacunarity", 2.0))
	return n


## Smoothed noise mask 0..1 for one biome at a lattice point.
func _mask(b: int, n: FastNoiseLite, x: float, z: float) -> float:
	var w: Dictionary = _entries[b].get("weight", {})
	var base := float(w.get("base", 0.3))
	var amp := float(w.get("amp", 0.4))
	return clampf(base + amp * n.get_noise_2d(x, z), 0.0, 1.0)


## Smooth height/slope window 0..1: the biome's terrain affinity at (height, slope).
func _gate(b: int, height: float, slope: float) -> float:
	var w: Dictionary = _entries[b].get("weight", {})
	var h_band: Array = w.get("height", [0.0, UNBOUNDED])
	var s_band: Array = w.get("slope", [0.0, 1.0])
	var h_fade := float(w.get("height_fade_m", 8.0))
	return _window(height, float(h_band[0]), float(h_band[1]), h_fade) \
			* _window(slope, float(s_band[0]), float(s_band[1]), SLOPE_FADE)


static func _window(v: float, lo: float, hi: float, fade: float) -> float:
	var g := 1.0
	if fade > 0.0:
		if lo > -1.0e8:
			g *= _smooth01((v - (lo - fade)) / fade)
		if hi < 1.0e8:
			g *= 1.0 - _smooth01((v - hi) / fade)
	return g


static func _smooth01(u: float) -> float:
	var t := clampf(u, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)