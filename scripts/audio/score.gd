class_name Score
extends Node
## The wasteland score, made in code: a low drone that never quite settles, sparse
## wind-harp tones playing motifs from data/music.json, and a heartbeat and scrap-metal
## percussion that come in as the fight heats up (set_intensity). Loops and the harp note
## are synthesised once and cached to user:// like the sound events.

const MUSIC := "res://data/music.json"
const SCORE_VERSION := 2  # bump when a loop or the harp note changes
const CACHE_DIR := "user://sfx_cache_v1"
const DRONE_RATE := 11025  # nothing in the drone is above 2 kHz
const DRONE_SECONDS := 20.0
const HARP_A3 := 220.0
const STEP := 0.1875  # a 16th at 80 bpm; the percussion loop is 16 of them = 3 s
const RISE := 1.2  # intensity per second going up (a fight starts at once)
const FALL := 0.1  # and coming down (the music lingers after it)

var intensity := 0.0
var target := 0.0
var gains := {"drone": 0.0, "harp": 0.0, "heart": 0.0, "drums": 0.0}
var build_ms := 0.0
var motifs := {"calm": [], "uneasy": [], "tense": []}
var rests := {"calm": [6.0, 16.0], "uneasy": [4.0, 9.0], "tense": [1.0, 4.0]}

var drone := AudioStreamPlayer.new()
var heart := AudioStreamPlayer.new()
var drums := AudioStreamPlayer.new()
var harps: Array[AudioStreamPlayer] = []
var _harp_next := 0
var _queue: Array = []  # [seconds until, semitones, velocity] of the motif being played
var _wait := 3.0
var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.seed = 23
	var t := Time.get_ticks_usec()
	_load_motifs()
	drone.stream = cached("drone", DRONE_RATE, true, _drone)
	heart.stream = cached("heart", SfxSynth.RATE, true, _heart)
	drums.stream = cached("drums", SfxSynth.RATE, true, _drums)
	var note := cached("harp", SfxSynth.RATE, false, _harp)
	for p in [drone, heart, drums]:
		p.bus = &"Music"
		add_child(p)
	for i in 4:
		var h := AudioStreamPlayer.new()
		h.bus = &"Music"
		h.stream = note
		harps.append(h)
		add_child(h)
	build_ms = (Time.get_ticks_usec() - t) / 1000.0
	advance(0.0)
	for p in [drone, heart, drums]:
		p.play()

func _process(delta: float) -> void:
	advance(delta)

func set_intensity(v: float) -> void:
	target = clampf(v, 0.0, 1.0)

## Linear gain of each layer right now.
func layer_gains() -> Dictionary:
	return gains.duplicate()

## Moves the music on by dt seconds: intensity eases toward the target, the layer gains
## follow it, and the harp plays its next note when one is due.
func advance(dt: float) -> void:
	intensity = move_toward(intensity, target, dt * (RISE if target > intensity else FALL))
	var i := intensity
	gains.drone = lerpf(0.5, 0.75, i)
	gains.harp = lerpf(0.55, 0.25, i)
	gains.heart = smoothstep(0.08, 0.55, i) * 0.9
	gains.drums = smoothstep(0.45, 0.95, i) * 0.7
	drone.volume_db = linear_to_db(maxf(gains.drone, 1e-4))
	heart.volume_db = linear_to_db(maxf(gains.heart, 1e-4))
	drums.volume_db = linear_to_db(maxf(gains.drums, 1e-4))
	heart.pitch_scale = 1.0 + 0.55 * i  # 60 bpm calm, 93 bpm in the thick of it
	_wait -= dt
	while _wait <= 0.0:
		if _queue.is_empty():
			_next_motif()
		else:
			var n: Array = _queue.pop_front()
			_pluck(n[0], n[1])
			_wait += float(_queue[0][2]) if not _queue.is_empty() else _rest()

func _mood() -> String:
	return "calm" if intensity < 0.3 else ("uneasy" if intensity < 0.65 else "tense")

func _rest() -> float:
	var r: Array = rests[_mood()]
	return _rng.randf_range(r[0], r[1])

func _next_motif() -> void:
	var list: Array = motifs[_mood()]
	if list.is_empty():
		_wait += 8.0
		return
	var m: Dictionary = list[_rng.randi() % list.size()]
	for k in m.notes.size():
		_queue.append([float(m.notes[k]), float(m.velocity[k]), float(m.gaps[k])])
	_wait += float(_queue[0][2])

func _pluck(semitones: float, velocity: float) -> void:
	var h := harps[_harp_next]
	_harp_next = (_harp_next + 1) % harps.size()
	h.pitch_scale = pow(2.0, semitones / 12.0)
	h.volume_db = linear_to_db(maxf(gains.harp * velocity, 1e-4))
	h.play()

func _load_motifs() -> void:
	var d = JSON.parse_string(FileAccess.get_file_as_string(MUSIC)) if FileAccess.file_exists(MUSIC) else null
	if not d is Dictionary:
		motifs.calm = [{"notes": [0, 7, 12], "gaps": [2.0, 2.5, 3.0], "velocity": [0.5, 0.6, 0.5]}]
		return
	for m in d.get("motifs", []):
		if motifs.has(m.get("mood")):
			motifs[m.mood].append(m)
	for k in rests:
		if d.get("rest", {}).has(k):
			rests[k] = d.rest[k]

## ---------------------------------------------------------------- synthesis

static func cached(name: String, rate: int, loop: bool, make: Callable) -> AudioStreamWAV:
	var path := "%s/music_%s_v%d.%d.bin" % [CACHE_DIR, name, SfxSynth.VERSION, SCORE_VERSION]
	var f := FileAccess.open(path, FileAccess.READ)
	if f:
		var bytes = f.get_var()
		if bytes is PackedByteArray and not bytes.is_empty():
			return SfxSynth.from_bytes(bytes, rate, loop)
	var w := SfxSynth.to_wav(make.call(), rate, loop)
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	f = FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_var(w.data)
	return w

## A1 and its fifth on detuned saws through a slowly wandering low-pass. No sub: below
## ~60 Hz nothing carries on small speakers and it only eats headroom.
## Every modulation runs a whole number of cycles in the loop, so it joins seamlessly.
static func _drone() -> PackedFloat32Array:
	var r := DRONE_RATE
	var n := int(DRONE_SECONDS * r)
	var out := PackedFloat32Array()
	out.resize(n)
	var freqs := [55.0, 55.0 + 0.25, 82.5, 110.0 + 0.1]  # cycles per loop must be whole:
	var amps := [0.45, 0.4, 0.3, 0.22]                   # 20 s * f, so f in steps of 0.05
	var ph := [0.0, 0.3, 0.6, 0.1]
	var lp1 := 0.0
	var lp2 := 0.0
	var w := TAU / DRONE_SECONDS
	for i in n:
		var s := float(i) / r
		var x := 0.0
		for k in 4:
			var p: float = ph[k] + freqs[k] / r
			p -= floorf(p)
			ph[k] = p
			x += (2.0 * p - 1.0) * amps[k] * (0.75 + 0.25 * sin(w * (k + 1) * s + k))
		x += sin(TAU * 165.0 * s) * 0.05 * (0.5 + 0.5 * sin(w * 2.0 * s))  # a faint high fifth
		var cut := 0.09 + 0.06 * (0.5 + 0.5 * sin(w * s)) + 0.02 * sin(w * 3.0 * s + 1.0)
		lp1 += (x - lp1) * cut
		lp2 += (lp1 - lp2) * cut
		out[i] = lp2 * (0.8 + 0.2 * sin(w * 2.0 * s + 0.5)) * 0.42
	return out

## One wind-harp tone on A3: a soft bowed onset, slightly stretched partials that die at
## different rates, a slow flutter as if the wind moved the wire, and a breath of noise.
static func _harp() -> PackedFloat32Array:
	var r := SfxSynth.RATE
	var n := int(5.0 * r)
	var out := PackedFloat32Array()
	out.resize(n)
	var parts := [[1.0, 1.0, 0.7], [2.003, 0.45, 1.1], [3.01, 0.22, 1.6], [4.22, 0.1, 2.4], [5.4, 0.05, 3.5]]
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var noise := 0.0
	for i in n:
		var s := float(i) / r
		var onset := smoothstep(0.0, 0.35, s)
		var flutter := 1.0 + 0.12 * sin(TAU * 4.7 * s) * exp(-s * 0.6)
		var x := 0.0
		for p in parts:
			x += sin(TAU * HARP_A3 * p[0] * s) * p[1] * exp(-s * p[2])
		noise += (rng.randf_range(-1, 1) - noise) * 0.2
		x += noise * 0.08 * exp(-s * 4.0)
		var tail := 1.0 - smoothstep(4.3, 5.0, s)
		out[i] = x * onset * flutter * tail * 0.32
	return out

## A 1 s heartbeat at 60 bpm: lub, then a softer dub.
static func _heart() -> PackedFloat32Array:
	var beat := {"duration": 0.25, "variants": 1, "gain": 1.0, "layers": [
		{"wave": "sine", "freq": [62, 38], "filter": {"type": "lowpass", "hz": [180, 90], "q": 0.8}, "attack": 0.008, "decay": 0.2, "gain": 0.9, "delay": 0.0, "pitch_jitter": 0},
		{"wave": "brown", "freq": [0, 0], "filter": {"type": "lowpass", "hz": [240, 120], "q": 0.7}, "attack": 0.005, "decay": 0.12, "gain": 0.35, "delay": 0.0, "pitch_jitter": 0}]}
	var out := PackedFloat32Array()
	out.resize(SfxSynth.RATE)
	_mix(out, SfxSynth.render(beat, 0, 1), 0.0, 0.55)
	_mix(out, SfxSynth.render(beat, 1, 2), 0.28, 0.35)
	return out

## Scrap percussion, 3 s: a low tom, ticks on bent metal, and a clank on the 13th step.
static func _drums() -> PackedFloat32Array:
	var tom := {"duration": 0.3, "variants": 1, "gain": 1.0, "layers": [
		{"wave": "sine", "freq": [96, 58], "filter": {"type": "lowpass", "hz": [400, 160], "q": 0.9}, "attack": 0.002, "decay": 0.26, "gain": 0.9, "delay": 0.0, "pitch_jitter": 0.03},
		{"wave": "noise", "freq": [0, 0], "filter": {"type": "bandpass", "hz": [900, 400], "q": 1.0}, "attack": 0.001, "decay": 0.05, "gain": 0.3, "delay": 0.0, "pitch_jitter": 0}]}
	var tick := {"duration": 0.06, "variants": 1, "gain": 1.0, "layers": [
		{"wave": "noise", "freq": [0, 0], "filter": {"type": "bandpass", "hz": [4200, 3000], "q": 3.0}, "attack": 0.001, "decay": 0.04, "gain": 0.6, "delay": 0.0, "pitch_jitter": 0.1}]}
	var clank := {"duration": 0.6, "variants": 1, "gain": 1.0, "layers": [
		{"wave": "sine", "freq": [340, 332], "filter": {"type": "bandpass", "hz": [500, 400], "q": 4.0}, "attack": 0.001, "decay": 0.55, "gain": 0.5, "delay": 0.0, "pitch_jitter": 0},
		{"wave": "triangle", "freq": [517, 510], "filter": {"type": "bandpass", "hz": [700, 600], "q": 5.0}, "attack": 0.001, "decay": 0.4, "gain": 0.35, "delay": 0.0, "pitch_jitter": 0},
		{"wave": "noise", "freq": [0, 0], "filter": {"type": "highpass", "hz": [2000, 1500], "q": 1.0}, "attack": 0.001, "decay": 0.03, "gain": 0.3, "delay": 0.0, "pitch_jitter": 0}]}
	var out := PackedFloat32Array()
	out.resize(int(16 * STEP * SfxSynth.RATE))
	for k in 16:
		var at := k * STEP
		if k in [0, 6, 10]:
			_mix(out, SfxSynth.render(tom, k, 3), at, 0.75 if k == 0 else 0.55)
		if k % 2 == 1:
			_mix(out, SfxSynth.render(tick, k, 4), at, 0.25 if k % 4 == 3 else 0.15)
		if k == 12:
			_mix(out, SfxSynth.render(clank, 0, 5), at, 0.35)
	return out

## Adds a sound into a loop buffer at `at` seconds, wrapping around the end.
static func _mix(out: PackedFloat32Array, s: PackedFloat32Array, at: float, gain: float) -> void:
	var o := int(at * SfxSynth.RATE)
	var n := out.size()
	for i in s.size():
		var j := (o + i) % n
		out[j] += s[i] * gain
