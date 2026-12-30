extends SceneTree
## Audio team checks: the Sfx autoload, its synth, cache, voice pool, buses and score.

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("Audio tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var sfx := root.get_node_or_null("Sfx")
	check(sfx != null, "Sfx autoload exists")
	if sfx == null:
		_finish()
		return

	# every event in the contract has a recipe, renders non-silent, under 0.99, at its length
	var contract: Array = Array("step_sand step_concrete step_metal jump land_soft land_hard pickup drop equip ui_open ui_close ui_click ui_error use_item swing_light swing_heavy hit_flesh hit_metal hit_block player_hurt player_death enemy_alert enemy_attack enemy_hurt enemy_death beast_growl construct_whir gust craft_start craft_done quest_start quest_step quest_done note_open note_close elite_spawn burning_loop irradiated_hum shield_hit explosion regen_tick dodge_whoosh stamina_empty heartbeat_low caps_coin radio_static workbench_hammer campfire_crackle".split(" "))
	var missing: Array = contract.filter(func(e): return not sfx.has_event(e))
	check(missing.is_empty(), "all %d events exist (missing: %s)" % [contract.size(), missing])
	var bad: Array[String] = []
	var quietest := INF
	var loudest := 0.0
	for ev in sfx.recipes:
		var r: Dictionary = sfx.recipes[ev]
		for v in int(r.variants):
			var a := SfxSynth.analyse(SfxSynth.render(r, v, hash(ev), SfxSynth.is_loop(ev, r)))
			var stream: AudioStreamWAV = sfx.banks[ev][v]
			var len_ok: bool = absf(a.length - r.duration) <= r.duration * 0.1 and absf(stream.get_length() - r.duration) <= r.duration * 0.1
			quietest = minf(quietest, a.rms)
			loudest = maxf(loudest, a.peak)
			if a.rms < 0.01 or a.peak >= 0.99 or not len_ok:
				bad.append("%s#%d rms %.3f peak %.2f len %.3f/%.3f" % [ev, v, a.rms, a.peak, a.length, r.duration])
	check(bad.is_empty(), "every variant of %d events non-silent, peak < 0.99, length within 10%% (quietest rms %.3f, loudest peak %.2f) %s" % [sfx.recipes.size(), quietest, loudest, bad])

	# loops join without a click: the step across the seam is like any other step, the
	# level at both ends matches, and the stream really loops
	var seams: Array[String] = []
	var loop_events: Array = sfx.loops.keys()
	for ev in loop_events:
		var r: Dictionary = sfx.recipes[ev]
		for v in int(r.variants):
			var d := SfxSynth.render(r, v, hash(ev), true)
			var steps := PackedFloat32Array()
			for i in range(1, d.size(), 7):
				steps.append(absf(d[i] - d[i - 1]))
			steps.sort()
			var median := steps[steps.size() / 2]
			var jump := absf(d[0] - d[d.size() - 1])
			var w := int(0.1 * SfxSynth.RATE)
			var head: float = SfxSynth.analyse(d.slice(0, w)).rms
			var tail: float = SfxSynth.analyse(d.slice(d.size() - w)).rms
			var stream: AudioStreamWAV = sfx.loops[ev][v]
			var looping := stream.loop_mode == AudioStreamWAV.LOOP_FORWARD and stream.loop_end == d.size()
			if jump > median * 4.0 + 1e-4 or absf(linear_to_db(tail / head)) > 3.0 or not looping:
				seams.append("%s#%d jump %.4f (median %.4f) ends %.1f dB looping %s" % [ev, v, jump, median, linear_to_db(tail / head), looping])
	loop_events.sort()
	check(loop_events == ["burning_loop", "campfire_crackle", "irradiated_hum", "radio_static"] and seams.is_empty(), "loops %s join cleanly %s" % [loop_events, seams])

	# cold build vs warm build from a private cache dir
	var dir := "user://sfx_test_cache"
	_wipe(dir)
	var cold: Dictionary = sfx.build(dir)
	var warm: Dictionary = sfx.build(dir)
	check(cold.misses == sfx.recipes.size() and warm.hits == sfx.recipes.size() and warm.misses == 0, "second build comes from the cache (cold: %d synthesised, warm: %d cached)" % [cold.misses, warm.hits])
	check(warm.ms < cold.ms, "cached build is faster: %.1f ms vs %.1f ms cold" % [warm.ms, cold.ms])
	var t := Time.get_ticks_usec()
	for n in ["drone", "heart", "drums", "harp"]:
		Score.cached(n, 11025, false, func(): return PackedFloat32Array([0.0]))
	var score_ms := (Time.get_ticks_usec() - t) / 1000.0
	check(warm.ms + score_ms < 100.0, "warm build under 100 ms: events %.1f ms + score %.1f ms (boot here %.1f ms)" % [warm.ms, score_ms, sfx.boot_ms])
	_wipe(dir)
	sfx.build()

	# buses
	var buses_ok := true
	for b in ["Master", "SFX", "Ambience", "Music", "UI"]:
		var i := AudioServer.get_bus_index(b)
		buses_ok = buses_ok and i >= 0 and (b == "Master" or AudioServer.get_bus_send(i) == &"Master")
	check(buses_ok, "buses Master, SFX, Ambience, Music, UI exist and feed Master")
	check(sfx.bus_for("ui_click") == &"UI" and sfx.bus_for("hit_flesh") == &"SFX" and sfx.bus_for("gust") == &"Ambience", "events route to UI / SFX / Ambience")
	var amb := main.find_children("*", "Ambience", true, false)
	var amb_ok: bool = not amb.is_empty() and amb[0].wind.bus == &"Ambience" and amb[0].gust.bus == &"Ambience" and amb[0].creak.bus == &"Ambience"
	check(amb_ok, "Ambience wind, gust and creak play on the Ambience bus")
	var player := main.get_node("Player")
	var steps = player.get("steps")
	var steps_ok: bool = steps is Node and steps.get_children().all(func(v): return v.bus == &"SFX")
	check(steps_ok and Ambience.steps.size() == 5, "player footsteps routed to SFX, Ambience.steps has 5 variants")

	# the voice pool under spam
	var most := 0
	var rng := RandomNumberGenerator.new()
	for f in 12:
		for k in 40:
			var ev: String = contract[rng.randi() % contract.size()]
			sfx._last.erase(ev)  # defeat the repeat guard: this is real spam
			var at := Vector3(rng.randf_range(-20, 20), 1, rng.randf_range(-20, 20)) if k % 3 else Vector3.INF
			sfx.play(ev, at)
			most = maxi(most, sfx.active_voices())
		await process_frame
		most = maxi(most, sfx.active_voices())
	var count: int = sfx.voices_3d.size() + sfx.voices_flat.size()
	check(most <= 24 and most >= 20 and count == 24, "voice pool: at most %d of %d voices playing under 480 plays" % [most, count])
	var before: int = sfx.active_voices()
	sfx.play("nonexistent_event")
	check(sfx.active_voices() == before, "unknown events are ignored")
	var v3: AudioStreamPlayer3D = sfx.voices_3d[0]
	check(v3.attenuation_model == AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE and v3.max_distance > 0 and v3.attenuation_filter_db < 0, "3D voices attenuate with distance and lose highs far away")
	for v in sfx.voices_3d + sfx.voices_flat:
		v.stop()

	# the score follows set_intensity
	var score: Score = sfx.score
	sfx.set_intensity(0.0)
	score.advance(30.0)
	var calm := score.layer_gains()
	sfx.set_intensity(1.0)
	score.advance(2.0)
	var fight := score.layer_gains()
	check(fight.heart > calm.heart + 0.5 and fight.drums > calm.drums + 0.4 and fight.harp < calm.harp and fight.drone > calm.drone, "set_intensity raises heart %.2f->%.2f, drums %.2f->%.2f, drone %.2f->%.2f, lowers harp %.2f->%.2f" % [calm.heart, fight.heart, calm.drums, fight.drums, calm.drone, fight.drone, calm.harp, fight.harp])
	check(score.heart.playing and score.drone.playing and score.drone.bus == &"Music" and score.heart.pitch_scale > 1.3, "score layers play on the Music bus, the heartbeat quickens (pitch %.2f)" % score.heart.pitch_scale)
	sfx.set_intensity(0.0)
	score.advance(1.0)
	check(score.layer_gains().heart > 0.5, "the music lingers after a fight (heart %.2f one second later)" % score.layer_gains().heart)
	var plucked := 0
	score.set_intensity(0.0)
	score.advance(30.0)
	for i in 120:
		score.advance(0.5)
		plucked = maxi(plucked, score.harps.filter(func(h): return h.playing).size())
	check(plucked > 0, "wind-harp tones play over a minute of calm")

	# held loops: start, follow a node, stop, cap
	var fire := Node3D.new()
	main.add_child(fire)
	var id: int = sfx.start_loop("campfire_crackle", Vector3.INF, fire)
	var held: Node = sfx._held.get(id)
	var follows: bool = held is AudioStreamPlayer3D and held.get_parent() == fire and held.playing and held.stream.loop_mode == AudioStreamWAV.LOOP_FORWARD
	var ids: Array = []
	for k in 12:
		ids.append(sfx.start_loop("radio_static", Vector3(k, 0, 0)))
	var capped: int = sfx.held_loops()
	for k in ids:
		sfx.stop_loop(k)
	sfx.stop_loop(id)
	await process_frame
	check(id > 0 and follows and capped == sfx.MAX_LOOPS and sfx.held_loops() == 0 and fire.get_child_count() == 0, "start_loop follows its node and loops, at most %d held (had %d), stop_loop frees them" % [sfx.MAX_LOOPS, capped])
	fire.free()

	# the body hooks
	sfx._last.clear()
	var vitals := root.get_node("Vitals")
	var flat_before: int = sfx.voices_flat.filter(func(v): return v.playing).size()
	vitals.hurt.emit(5.0, Vector3.ZERO)
	check(sfx.voices_flat.filter(func(v): return v.playing).size() == flat_before + 1, "Vitals.hurt plays player_hurt")
	# low health: the heart, and faster near death
	var beats := [0, 0, 0]
	var heart_low: Array = sfx.banks["heartbeat_low"]
	for k in 3:
		for v in sfx.voices_flat:
			v.stop()
		vitals.health = [60.0, 20.0, 5.0][k]
		sfx._beat_wait = 0.0
		for f in 240:  # 4 s at 60 Hz
			sfx._last.clear()  # the repeat guard runs on wall-clock time; this is simulated
			sfx._process(1.0 / 60.0)
			for v in sfx.voices_flat:
				if v.playing and v.stream in heart_low:  # counted, then stopped: each is new
					beats[k] += 1
					v.stop()
	vitals.health = 100.0
	check(beats[0] == 0 and beats[1] >= 3 and beats[2] > beats[1], "heartbeat_low: %d beats in 4 s at 60 health, %d at 20, %d at 5" % beats)
	_finish()

func _wipe(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + "/" + f)

func _finish() -> void:
	print("Result: %d failure(s)" % failures)
	if current_scene:
		current_scene.free()
	# the mixer thread lets go of a stream's playback a little later
	await create_timer(0.2).timeout
	quit(0 if failures == 0 else 1)
