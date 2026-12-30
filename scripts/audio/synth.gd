class_name SfxSynth
## Sound recipes to samples. A recipe (data/sounds.json) is a few layers, each an
## oscillator or noise source through a swept state-variable filter, shaped by an
## attack / decay envelope and summed. Everything runs on preallocated
## PackedFloat32Arrays in tight typed loops; nothing is allocated per sample.
## Recipe layer: {wave sine|square|saw|triangle|noise|brown, freq [start, end],
## filter {type lowpass|highpass|bandpass, hz [start, end], q}, attack, decay, gain,
## delay, pitch_jitter}. Sweeps are exponential over the layer's attack + decay.

const RATE := 22050
const VERSION := 4  # bump when the synthesis changes: it is part of every cache key
const BLOCK := 16   # filter coefficients are recomputed every BLOCK samples
const WAVES := ["sine", "square", "saw", "triangle", "noise", "brown"]

## One variant of an event as float samples in [-1, 1], exactly duration * RATE long.
## loop = a seamless loop instead of a one-shot (see is_loop): steady layers hold at full
## level, sweep start -> end -> start and are cross-faded across the seam; short layers
## (attack + decay under half the duration) repeat at random times, wrapping round.
static func render(recipe: Dictionary, variant := 0, seed := 0, loop := false) -> PackedFloat32Array:
	var dur := float(recipe.get("duration", 0.2))
	var n := maxi(1, roundi(dur * RATE))
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed * 7919 + variant * 104729 + 17
	var fade := mini(int(0.25 * RATE), n / 4)  # loop seam cross-fade
	for layer in recipe.get("layers", []):
		var life := float(layer.get("attack", 0.005)) + float(layer.get("decay", 0.1))
		if not loop:
			var start := clampi(roundi(float(layer.get("delay", 0.0)) * RATE), 0, n - 1)
			var buf := PackedFloat32Array()
			buf.resize(n)
			_layer(layer, rng, buf, start, n - start, 0)
			for i in n:
				out[i] += buf[i]
		elif life < dur * 0.5:
			# grains: pops, crackles, ticks, each with its own pitch and level
			var len := maxi(2, roundi(life * RATE))
			var count := maxi(1, roundi(dur / (life * 6.0)))  # sparse: a grain per 6 lifetimes
			var buf := PackedFloat32Array()
			buf.resize(len)
			for c in count:
				buf.fill(0.0)
				_layer(layer, rng, buf, 0, len, 0)
				var at := rng.randi_range(0, n - 1)
				var amp := rng.randf_range(0.3, 1.0)
				for j in len:
					out[(at + j) % n] += buf[j] * amp
		else:
			var buf := PackedFloat32Array()
			buf.resize(n + fade)
			_layer(layer, rng, buf, 0, n + fade, n)
			# equal-power cross-fade of the tail onto the head (the layers are noisy or
			# detuned, so their two ends are uncorrelated)
			for i in n:
				var v := buf[i]
				if i < fade:
					var k := float(i) / fade
					v = v * sqrt(k) + buf[n + i] * sqrt(1.0 - k)
				out[i] += v
	var g := float(recipe.get("gain", 0.5))
	# 4 ms fade at both ends of a one-shot so nothing clicks, then a ceiling under 0.95
	var edge := 0 if loop else mini(int(0.004 * RATE), n / 4)
	var peak := 0.0
	for i in n:
		var v := out[i] * g
		if i < edge:
			v *= float(i) / edge
		elif i >= n - edge:
			v *= float(n - 1 - i) / edge
		out[i] = v
		peak = maxf(peak, absf(v))
	if peak > 0.95:
		var k := 0.95 / peak
		for i in n:
			out[i] *= k
	return out

## Events that loop: an explicit "loop": true in the recipe, or a name ending in _loop,
## _hum, _crackle or _static (burning_loop, irradiated_hum, campfire_crackle, radio_static).
static func is_loop(event: String, recipe: Dictionary) -> bool:
	if recipe.has("loop"):
		return bool(recipe.loop)
	for suffix in ["_loop", "_hum", "_crackle", "_static"]:
		if event.ends_with(suffix):
			return true
	return false

## Renders one layer into buf[start .. start + length). period > 0 = sustained (loop
## mode): no envelope, and the sweeps go there and back once per period samples.
static func _layer(l: Dictionary, rng: RandomNumberGenerator, buf: PackedFloat32Array, start: int, length: int, period: int) -> void:
	var jitter := float(l.get("pitch_jitter", 0.0))
	var p := 1.0 + rng.randf_range(-jitter, jitter)
	var attack := maxf(float(l.get("attack", 0.005)), 0.0005) * RATE
	var decay := maxf(float(l.get("decay", 0.1)), 0.005) * RATE
	var sustain := period > 0
	var life := length if sustain else mini(int(attack + decay), length)
	if life <= 1:
		return
	var fr: Array = l.get("freq", [220, 220])
	var f0 := clampf(float(fr[0]) * p, 10.0, 10000.0) / RATE
	var f1 := clampf(float(fr[1] if fr.size() > 1 else fr[0]) * p, 10.0, 10000.0) / RATE
	var filt: Dictionary = l.get("filter", {})
	var hz: Array = filt.get("hz", [8000, 8000])
	var c0 := clampf(float(hz[0]) * p, 20.0, RATE * 0.45)
	var c1 := clampf(float(hz[1] if hz.size() > 1 else hz[0]) * p, 20.0, RATE * 0.45)
	var mode := ["lowpass", "highpass", "bandpass"].find(str(filt.get("type", "lowpass")))
	var k := 1.0 / clampf(float(filt.get("q", 0.707)), 0.3, 20.0)
	var wave := WAVES.find(str(l.get("wave", "sine")))
	var gain := float(l.get("gain", 0.5))
	# bandpass output peaks at 1/k... normalise it so q does not change loudness much
	var band_norm := 1.0 if mode != 2 else sqrt(k) * 1.4
	var fratio := f1 / f0
	var cratio := c1 / c0
	var inv_life := 1.0 / (period if sustain else life)
	var inv_att := 1.0 / attack
	var inv_dec := 1.0 / decay
	var phase := rng.randf()
	var brown := rng.randf_range(-0.5, 0.5)
	var ic1 := 0.0
	var ic2 := 0.0
	var a1 := 0.0
	var a2 := 0.0
	var a3 := 0.0
	for j in life:
		var u := j * inv_life
		if sustain:
			u = 1.0 - absf(2.0 * fmod(u, 1.0) - 1.0)
		if j % BLOCK == 0:
			# TPT state-variable filter (Zavalishin), cutoff swept exponentially
			var g := tan(PI * c0 * pow(cratio, u) / RATE)
			a1 = 1.0 / (1.0 + g * (g + k))
			a2 = g * a1
			a3 = g * a2
		var dt := f0 * pow(fratio, u) if wave < 4 else 0.0
		var x := 0.0
		match wave:
			0:
				x = sin(phase * TAU)
			1:
				x = 1.0 if phase < 0.5 else -1.0
				x += _blep(phase, dt) - _blep(fmod(phase + 0.5, 1.0), dt)
				x *= 0.7
			2:
				x = 2.0 * phase - 1.0 - _blep(phase, dt)
				x *= 0.7
			3:
				x = 4.0 * absf(phase - 0.5) - 1.0
			4:
				x = rng.randf_range(-1.0, 1.0)
			5:
				# leaky integrator: -6 dB/octave above ~70 Hz, settles within a few ms
				brown = (brown + rng.randf_range(-1.0, 1.0) * 0.12) * 0.98
				x = brown * 2.2
		phase += dt
		if phase >= 1.0:
			phase -= 1.0
		var v3 := x - ic2
		var v1 := a1 * ic1 + a2 * v3
		var v2 := ic2 + a2 * ic1 + a3 * v3
		ic1 = 2.0 * v1 - ic1
		ic2 = 2.0 * v2 - ic2
		var y := v2
		if mode == 1:
			y = x - k * v1 - v2
		elif mode == 2:
			y = v1 * band_norm
		# envelope: linear attack, then a decay that is punchy early and reaches 0 at the end
		var env := 1.0
		if sustain:
			pass
		elif j < attack:
			env = j * inv_att
		else:
			var d := (j - attack) * inv_dec
			env = (1.0 - d) * exp(-3.0 * d)
		buf[start + j] = y * env * gain

## PolyBLEP correction, removes most of the aliasing from the hard edges of saw/square.
static func _blep(t: float, dt: float) -> float:
	if t < dt:
		t /= dt
		return t + t - t * t - 1.0
	if t > 1.0 - dt:
		t = (t - 1.0) / dt
		return t * t + t + t + 1.0
	return 0.0

## Float samples to a 16-bit AudioStreamWAV. Goes through a float32 WAV buffer so the
## int16 conversion runs in the engine instead of a per-sample GDScript loop.
static func to_wav(data: PackedFloat32Array, rate := RATE, loop := false) -> AudioStreamWAV:
	var body := data.to_byte_array()
	var h := PackedByteArray()
	h.resize(44)
	h.encode_u32(0, 0x46464952)  # RIFF
	h.encode_u32(4, 36 + body.size())
	h.encode_u32(8, 0x45564157)  # WAVE
	h.encode_u32(12, 0x20746d66)  # "fmt "
	h.encode_u32(16, 16)
	h.encode_u16(20, 3)  # IEEE float
	h.encode_u16(22, 1)
	h.encode_u32(24, rate)
	h.encode_u32(28, rate * 4)
	h.encode_u16(32, 4)
	h.encode_u16(34, 32)
	h.encode_u32(36, 0x61746164)  # data
	h.encode_u32(40, body.size())
	h.append_array(body)
	var w := AudioStreamWAV.load_from_buffer(h)
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = data.size()
	return w

## A 16-bit stream from cached raw sample bytes.
static func from_bytes(bytes: PackedByteArray, rate := RATE, loop := false) -> AudioStreamWAV:
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_end = bytes.size() / 2
	return w

## Ear-proxy numbers for tuning: peak, RMS, a brightness figure (the RMS frequency, from
## the energy of the first difference: a cheap stand-in for the spectral centroid) and the
## length in seconds.
static func analyse(data: PackedFloat32Array) -> Dictionary:
	var peak := 0.0
	var sq := 0.0
	var dsq := 0.0
	var prev := 0.0
	for v in data:
		peak = maxf(peak, absf(v))
		sq += v * v
		dsq += (v - prev) * (v - prev)
		prev = v
	var n := maxi(data.size(), 1)
	# |1 - e^-iw|^2 = 4 sin^2(w/2): the difference/signal energy ratio gives w
	var centroid := 0.0
	if sq > 0.0:
		centroid = 2.0 * asin(minf(sqrt(dsq / sq) * 0.5, 1.0)) * RATE / TAU
	return {"peak": peak, "rms": sqrt(sq / n), "centroid": centroid, "length": float(data.size()) / RATE}
