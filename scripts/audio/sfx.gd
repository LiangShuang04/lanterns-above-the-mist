extends Node
## Sfx autoload: every sound event of the game, synthesised from data/sounds.json by
## SfxSynth, cached to user://, and played through a fixed pool of 24 voices (16 placed
## in the world, 8 flat). It also owns the buses, the procedural score (Score) and the
## hooks that make the player's own body speak (hurt, death, eat, equip).
## Reach it through Game.sfx(event, at); bare `Sfx` fails --check-only like the others.

const CACHE_DIR := "user://sfx_cache_v1"
const RECIPES := "res://data/sounds.json"
const BUSES := ["SFX", "Ambience", "Music", "UI"]
const VOICES_3D := 16
const VOICES_FLAT := 8
const MAX_VOICES := VOICES_3D + VOICES_FLAT
const REPEAT_MS := 40  # the same event twice within this is one sound (double hooks, spam)
const MAX_LOOPS := 8  # held loops (fire, hum, static), on their own voices outside the pool
const LOW_HEALTH := 25.0  # below this the player hears their own heart (heartbeat_low)
## How far an event carries, as the AudioStreamPlayer3D unit_size (metres at full level).
const REACH := {"step": 3.0, "land": 4.0, "jump": 3.0, "swing": 5.0, "hit": 7.0, "enemy": 9.0,
		"beast": 14.0, "construct": 12.0, "gust": 20.0}

var recipes := {}
var banks := {}  # event -> Array[AudioStreamWAV], one per variant (one-shot)
var loops := {}  # loop event -> the same variants as looping streams
var last_build := {}  # {ms, hits, misses} of the last build()
var boot_ms := 0.0  # the whole _ready: events, voices and score
var score: Score
var acoustics: Acoustics
var voices_3d: Array[AudioStreamPlayer3D] = []
var voices_flat: Array[AudioStreamPlayer] = []
var _started := {}  # voice -> ticks when it started, to steal the oldest
var _last := {}  # event -> ticks of its last play
var _rng := RandomNumberGenerator.new()
var _held := {}  # loop id -> its player
var _next_loop := 1
var _beat_wait := 0.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	ensure_buses()
	var t := Time.get_ticks_usec()
	recipes = load_recipes()
	build()
	for i in VOICES_3D:
		var v := AudioStreamPlayer3D.new()
		v.bus = &"SFX"
		v.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		v.max_distance = Acoustics.MAX_DISTANCE
		v.attenuation_filter_cutoff_hz = Acoustics.FILTER_CUTOFF_HZ  # far sounds lose their top
		v.attenuation_filter_db = Acoustics.FILTER_DB
		v.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		voices_3d.append(v)
		add_child(v)
	acoustics = Acoustics.new()
	acoustics.name = "Acoustics"
	add_child(acoustics)
	for i in VOICES_FLAT:
		var v := AudioStreamPlayer.new()
		v.bus = &"SFX"
		voices_flat.append(v)
		add_child(v)
	score = Score.new()
	score.name = "Score"
	add_child(score)
	boot_ms = (Time.get_ticks_usec() - t) / 1000.0
	print("Sfx: %d events in %.1f ms (%d cached, %d synthesised), score %.1f ms, boot %.1f ms" % [banks.size(), last_build.ms, last_build.hits, last_build.misses, score.build_ms, boot_ms])
	get_tree().node_added.connect(_on_node_added)
	_hook_body.call_deferred()

## ---------------------------------------------------------------- the public API

## Plays a sound event. `at` finite = placed in the world, otherwise flat (the player's
## own sounds and the UI). Unknown events are ignored.
func play(event: String, at := Vector3.INF) -> void:
	var bank: Array = banks.get(event, [])
	if bank.is_empty():
		return
	var now := Time.get_ticks_msec()
	if now - int(_last.get(event, -100000)) < REPEAT_MS:
		return
	_last[event] = now
	var stream: AudioStreamWAV = bank[_rng.randi() % bank.size()]
	var pitch := _rng.randf_range(0.96, 1.04)
	var base := bus_for(event)
	if at.is_finite():
		var v := _take(voices_3d) as AudioStreamPlayer3D
		v.stream = stream
		v.bus = base
		v.volume_db = 0.0
		v.unit_size = Acoustics.effective_unit_size(float(REACH.get(event.get_slice("_", 0), 6.0)))
		v.max_distance = Acoustics.MAX_DISTANCE
		v.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		v.attenuation_filter_cutoff_hz = Acoustics.FILTER_CUTOFF_HZ
		v.attenuation_filter_db = Acoustics.FILTER_DB
		v.global_position = at
		v.pitch_scale = pitch
		if acoustics != null:
			acoustics.apply_occlusion(v, base)
		v.play()
	else:
		var v := _take(voices_flat) as AudioStreamPlayer
		v.stream = stream
		v.bus = base
		v.pitch_scale = pitch
		v.play()

func has_event(event: String) -> bool:
	return banks.has(event)

## Starts a looping event (burning_loop, irradiated_hum, campfire_crackle, radio_static, or
## any event; one-shots then repeat) and returns an id for stop_loop. With `follow` the
## sound is parented to that node and moves with it (and dies with it); otherwise it sits
## at `at`, or is flat when `at` is not finite. At most MAX_LOOPS at once: the oldest goes.
func start_loop(event: String, at := Vector3.INF, follow: Node3D = null) -> int:
	var bank: Array = loops.get(event, banks.get(event, []))
	if bank.is_empty():
		return 0
	if _held.size() >= MAX_LOOPS:
		stop_loop(_held.keys().min())
	var stream: AudioStreamWAV = bank[_rng.randi() % bank.size()]
	if not loops.has(event):
		stream = SfxSynth.from_bytes(stream.data, stream.mix_rate, true)
	var base := bus_for(event)
	var v: Node
	if follow or at.is_finite():
		var p := AudioStreamPlayer3D.new()
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.unit_size = Acoustics.effective_unit_size(float(REACH.get(event.get_slice("_", 0), 5.0)))
		p.max_distance = Acoustics.MAX_DISTANCE
		p.attenuation_filter_cutoff_hz = Acoustics.FILTER_CUTOFF_HZ
		p.attenuation_filter_db = Acoustics.FILTER_DB
		p.bus = base
		v = p
		if follow:
			follow.add_child(p)
		else:
			add_child(p)
			p.global_position = at
		if acoustics != null:
			acoustics.apply_occlusion(p, base)
	else:
		var f := AudioStreamPlayer.new()
		f.bus = base
		v = f
		add_child(v)
	v.stream = stream
	v.play(_rng.randf() * stream.get_length())  # two fires never pulse together
	var id := _next_loop
	_next_loop += 1
	_held[id] = v
	if v is AudioStreamPlayer3D and acoustics != null:
		acoustics.watch_loop(id, v as AudioStreamPlayer3D, base)
	return id

func stop_loop(id: int) -> void:
	var v = _held.get(id)
	_held.erase(id)
	if acoustics != null:
		acoustics.unwatch_loop(id)
	if is_instance_valid(v):
		v.queue_free()

func held_loops() -> int:
	for id in _held.keys():
		if not is_instance_valid(_held[id]):
			_held.erase(id)
	return _held.size()

## 0 = calm, 1 = fighting several. The score follows it smoothly.
func set_intensity(v: float) -> void:
	if score:
		score.set_intensity(v)

func active_voices() -> int:
	var n := 0
	for v in voices_3d:
		n += int(v.playing)
	for v in voices_flat:
		n += int(v.playing)
	return n

static func bus_for(event: String) -> StringName:
	if event.begins_with("ui_"):
		return &"UI"
	if event in ["gust", "campfire_crackle", "burning_loop", "irradiated_hum", "radio_static"]:
		return &"Ambience"
	if event.begins_with("quest_") or event.begins_with("note_") or event.begins_with("craft_"):
		return &"UI"
	return &"SFX"

## ---------------------------------------------------------------- building

static func load_recipes() -> Dictionary:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(RECIPES))
	return parsed if parsed is Dictionary else {}

## Fills `banks` from the cache, synthesising (on worker threads) only the events whose
## recipe changed or that were never built. Each event's cache file is keyed by a hash of
## its recipe and the synth version, so tuning one recipe rebuilds only that one.
func build(dir := CACHE_DIR) -> Dictionary:
	var t := Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(dir)
	var missing: Array[String] = []
	var hits := 0
	banks.clear()
	loops.clear()
	for ev in recipes:
		var f := FileAccess.open(_cache_path(dir, ev), FileAccess.READ)
		var data = f.get_var() if f else null
		if data is Array and data.size() == int(recipes[ev].get("variants", 1)):
			for bytes in data:
				_add(ev, bytes)
			hits += 1
		else:
			missing.append(ev)
	if not missing.is_empty():
		var jobs: Array = []  # [event, variant]
		for ev in missing:
			for v in int(recipes[ev].get("variants", 1)):
				jobs.append([ev, v])
		var out: Array = []
		out.resize(jobs.size())
		var task := WorkerThreadPool.add_group_task(func(i: int):
			var ev: String = jobs[i][0]
			out[i] = SfxSynth.render(recipes[ev], jobs[i][1], hash(ev), SfxSynth.is_loop(ev, recipes[ev])), jobs.size())
		WorkerThreadPool.wait_for_group_task_completion(task)
		var raw := {}
		for i in jobs.size():
			var ev: String = jobs[i][0]
			var w := SfxSynth.to_wav(out[i])
			if not raw.has(ev):
				raw[ev] = []
			_add(ev, w.data)
			raw[ev].append(w.data)
		for ev in raw:
			var f := FileAccess.open(_cache_path(dir, ev), FileAccess.WRITE)
			if f:
				f.store_var(raw[ev])
	last_build = {"ms": (Time.get_ticks_usec() - t) / 1000.0, "hits": hits, "misses": missing.size()}
	return last_build

func _add(ev: String, bytes: PackedByteArray) -> void:
	if not banks.has(ev):
		banks[ev] = [] as Array[AudioStreamWAV]
	banks[ev].append(SfxSynth.from_bytes(bytes))
	if SfxSynth.is_loop(ev, recipes[ev]):
		if not loops.has(ev):
			loops[ev] = [] as Array[AudioStreamWAV]
		loops[ev].append(SfxSynth.from_bytes(bytes, SfxSynth.RATE, true))

func _cache_path(dir: String, ev: String) -> String:
	var key := hash(JSON.stringify(recipes[ev], "", true) + str(SfxSynth.VERSION) + str(SfxSynth.is_loop(ev, recipes[ev])))
	return "%s/%s_%08x.bin" % [dir, ev, key & 0xffffffff]

## Master, SFX, Ambience, Music, UI. default_bus_layout.tres has them; this makes sure
## they exist (and feed Master) even if the layout file is missing.
static func ensure_buses() -> void:
	for b in BUSES:
		if AudioServer.get_bus_index(b) < 0:
			AudioServer.add_bus()
			var i := AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, b)
			AudioServer.set_bus_send(i, &"Master")
	var occluded := AudioServer.get_bus_index(Acoustics.OCCLUSION_BUS)
	if occluded < 0:
		AudioServer.add_bus()
		occluded = AudioServer.bus_count - 1
		AudioServer.set_bus_name(occluded, Acoustics.OCCLUSION_BUS)
		AudioServer.set_bus_send(occluded, &"SFX")
		var lp := AudioEffectLowPassFilter.new()
		lp.cutoff_hz = Acoustics.OCCLUSION_CUTOFF_HZ
		lp.resonance = 0.5
		AudioServer.add_bus_effect(occluded, lp)
	var sfx_bus := AudioServer.get_bus_index("SFX")
	if sfx_bus >= 0:
		var has_reverb := false
		for i in AudioServer.get_bus_effect_count(sfx_bus):
			if AudioServer.get_bus_effect(sfx_bus, i) is AudioEffectReverb:
				has_reverb = true
		if not has_reverb:
			var rv := AudioEffectReverb.new()
			rv.resource_name = Acoustics.REVERB_EFFECT_NAME
			rv.wet = Acoustics.wet_for("open")
			rv.dry = 1.0
			rv.room_size = Acoustics.room_for("open")
			rv.damping = Acoustics.damping_for("open")
			AudioServer.add_bus_effect(sfx_bus, rv)

## ---------------------------------------------------------------- voices

## A free voice, or the one that has been playing longest.
func _take(pool: Array) -> Node:
	var oldest: Node = pool[0]
	var oldest_t := INF
	for v in pool:
		if not v.playing:
			oldest = v
			break
		var s: float = _started.get(v, 0)
		if s < oldest_t:
			oldest_t = s
			oldest = v
	oldest.stop()
	_started[oldest] = Time.get_ticks_usec()
	return oldest

## ---------------------------------------------------------------- hooks

## Under LOW_HEALTH the player hears their heart, faster the closer they are to death.
func _process(delta: float) -> void:
	var vitals := get_tree().root.get_node_or_null("Vitals")
	if vitals == null or vitals.dead or float(vitals.health) >= LOW_HEALTH:
		_beat_wait = 0.0
		return
	_beat_wait -= delta
	if _beat_wait <= 0.0:
		var h := clampf(float(vitals.health) / LOW_HEALTH, 0.0, 1.0)
		_beat_wait = lerpf(0.62, 1.0, h)  # 97 bpm near death, 60 bpm at the threshold
		play("heartbeat_low")

func _hook_body() -> void:
	var root := get_tree().root
	var vitals := root.get_node_or_null("Vitals")
	if vitals:
		vitals.hurt.connect(func(_amount, _from): play("player_hurt"))
		vitals.died.connect(func(): play("player_death"))
	var pack := root.get_node_or_null("Inventory")
	if pack:
		pack.used.connect(func(_item): play("use_item"))
		pack.equipped_changed.connect(func(): play("equip"))
	var state := root.get_node_or_null("GameState")
	if state and state.has_signal("settings_changed"):
		state.settings_changed.connect(_apply_settings)
		_apply_settings()
	for n in root.find_children("PlayerCombat", "", true, false):
		_on_node_added(n)

## The pack screen's sliders, through the backend's settings (0-1 per bus).
func _apply_settings(_a = null) -> void:
	var state := get_tree().root.get_node_or_null("GameState")
	var s = state.get("settings") if state else null
	if not s is Dictionary:
		return
	for pair in [["master", "Master"], ["sfx", "SFX"], ["music", "Music"], ["ambience", "Ambience"], ["ui", "UI"]]:
		if s.has(pair[0]):
			var i := AudioServer.get_bus_index(pair[1])
			var v := clampf(float(s[pair[0]]), 0.0, 1.0)
			AudioServer.set_bus_volume_db(i, linear_to_db(maxf(v, 0.0001)))
			AudioServer.set_bus_mute(i, v <= 0.001)

## Duck-typed links to nodes other teams add: the combat intensity drives the score, and
## any player that would play straight into Master is routed to SFX so the SFX slider
## covers it (a team that sets its own bus after adding the node still wins).
func _on_node_added(n: Node) -> void:
	if n is AudioStreamPlayer3D or n is AudioStreamPlayer:
		if n.bus == &"Master":
			n.bus = &"SFX"
	elif n.name == &"PlayerCombat" and n.has_signal("combat_intensity"):
		if not n.is_connected("combat_intensity", set_intensity):
			n.connect("combat_intensity", set_intensity)
