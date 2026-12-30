class_name Ambience
extends Node
## The air of the place, made in code (upgrades 94, 97): a wind bed that swells and never
## repeats the same gap twice, a rare sheet-metal creak from a random side, and sand
## footsteps that the player triggers at each foot contact. Wind, gusts and creaks play on
## the Ambience bus; the player's footstep voices are moved to SFX (the Sfx autoload).

const RATE := 22050
const CACHE := "user://audio_cache_v1/%s.res"  # bump v1 when the synthesis changes
static var steps: Array[AudioStreamWAV] = []

var wind := AudioStreamPlayer.new()
var gust := AudioStreamPlayer.new()
var creak := AudioStreamPlayer3D.new()
var rng := RandomNumberGenerator.new()
var next_creak := 12.0
var next_gust := 20.0
var t := 0.0

func _ready() -> void:
	rng.seed = 11
	# the master level now lives in default_bus_layout.tres (and the settings), not here
	wind.stream = cached("wind", func(): return _wind_loop(8.0, 7))
	wind.volume_db = -14.0
	gust.stream = cached("gust", func(): return _wind_loop(11.0, 8, 0.6))
	gust.volume_db = -30.0
	gust.pitch_scale = 1.35
	creak.stream = cached("creak", func(): return _creak())
	creak.unit_size = 25.0
	creak.volume_db = -8.0
	for p in [wind, gust, creak]:
		p.bus = &"Ambience" if AudioServer.get_bus_index("Ambience") >= 0 else &"Master"
		add_child(p)
	wind.play()
	gust.play()
	if steps.is_empty():
		for k in 5:
			steps.append(cached("step%d" % k, func(): return _step(k)))

func _process(delta: float) -> void:
	t += delta
	# gusts: slow, irregular swell of a second, higher layer
	var swell := 0.5 + 0.3 * sin(t * 0.21) + 0.2 * sin(t * 0.083 + 2.0)
	gust.volume_db = lerpf(-34.0, -18.0, clampf(swell, 0, 1))
	next_creak -= delta
	if next_creak <= 0.0:
		next_creak = rng.randf_range(15.0, 40.0)
		var cam := get_viewport().get_camera_3d()
		if cam:
			var a := rng.randf() * TAU
			creak.global_position = cam.global_position + Vector3(cos(a), 0.3, sin(a)) * rng.randf_range(15, 35)
			creak.pitch_scale = rng.randf_range(0.8, 1.15)
			creak.play()
	# now and then a gust event sweeps past from one side (Sfx "gust", 3D)
	next_gust -= delta
	if next_gust <= 0.0:
		next_gust = rng.randf_range(18.0, 45.0)
		var cam := get_viewport().get_camera_3d()
		if cam:
			var a := rng.randf() * TAU
			Game.sfx("gust", cam.global_position + Vector3(cos(a), 1.0, sin(a)) * 12.0)

## Sounds are synthesised once, then loaded from the user cache on later starts.
static func cached(name: String, make: Callable) -> AudioStreamWAV:
	var path := CACHE % name
	if ResourceLoader.exists(path):
		var s := ResourceLoader.load(path) as AudioStreamWAV
		if s:
			return s
	var w: AudioStreamWAV = make.call()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	ResourceSaver.save(w, path)
	return w

static func _wav(data: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(data.size() * 2)
	for i in data.size():
		bytes.encode_s16(i * 2, int(clampf(data[i], -1.0, 1.0) * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_end = data.size()
	return w

## Brown-ish noise through two moving low-passes; the ends are cross-faded so it loops.
static func _wind_loop(seconds: float, seed: int, bright := 0.3) -> AudioStreamWAV:
	var r := RandomNumberGenerator.new()
	r.seed = seed
	var n := int(seconds * RATE)
	var fade := RATE
	var raw := PackedFloat32Array()
	raw.resize(n + fade)
	var a := 0.0
	var b := 0.0
	for i in raw.size():
		var s := float(i) / RATE
		var cut := 0.012 + 0.02 * bright * (0.5 + 0.5 * sin(s * 0.9 + sin(s * 0.37) * 2.0))
		a += (r.randf_range(-1, 1) - a) * cut
		b += (a - b) * cut * 2.0
		raw[i] = b * (0.6 + 0.4 * sin(s * TAU / seconds * 2.0 + 1.0)) * 9.0
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = raw[i]
		if i < fade:
			var k := float(i) / fade
			out[i] = raw[i] * k + raw[n + i] * (1.0 - k)
	return _wav(out, true)

## A footstep in dry sand: a soft thump and a crunch of 5 to 9 grains.
static func _step(seed: int) -> AudioStreamWAV:
	var r := RandomNumberGenerator.new()
	r.seed = 300 + seed
	var n := int(0.16 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	for i in n:
		var s := float(i) / RATE
		lp += (r.randf_range(-1, 1) - lp) * 0.08
		out[i] = lp * exp(-s * 35.0) * 1.6 + sin(s * TAU * 90.0) * exp(-s * 60.0) * 0.25
	for g in r.randi_range(5, 9):
		var at := int(r.randf_range(0.0, 0.11) * RATE)
		var amp := r.randf_range(0.08, 0.22)
		for k in int(0.004 * RATE):
			if at + k < n:
				out[at + k] += r.randf_range(-1, 1) * amp * exp(-k / 25.0)
	return _wav(out, false)

## Sheet metal far away, moved by the wind: two detuned falling tones with a scrape.
static func _creak() -> AudioStreamWAV:
	var r := RandomNumberGenerator.new()
	r.seed = 9
	var n := int(1.4 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph1 := 0.0
	var ph2 := 0.0
	for i in n:
		var s := float(i) / RATE
		var env := smoothstep(0.0, 0.15, s) * exp(-s * 2.2)
		var f := 260.0 - 70.0 * s + 12.0 * sin(s * 31.0)
		ph1 += f / RATE
		ph2 += f * 1.53 / RATE
		var scrape := r.randf_range(-1, 1) * 0.15 * (0.5 + 0.5 * sin(s * 47.0))
		out[i] = (sin(ph1 * TAU) * 0.35 + sin(ph2 * TAU) * 0.2 + scrape) * env * 0.6
	return _wav(out, false)
