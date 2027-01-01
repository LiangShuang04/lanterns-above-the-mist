extends SceneTree
## Acoustics checks: distance roll-off and dulling (AC-1), occlusion by walls and its
## raycast budget (AC-2), place reverb probes and smooth blending (AC-3), layered spell
## events (AC-4) and the per-frame cost (AC-5).

var failures := 0
var _sfx: Node
var _rig: Node3D

class CastActor extends Node3D:
	var state := "idle"

class DummyTarget extends Node3D:
	var health := 100.0
	var max_health := 100.0
	func take_hit(amount: float, _from: Vector3, _impulse := Vector3.ZERO) -> void:
		health -= amount

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("Acoustics tests timed out")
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

func _playing_3d() -> AudioStreamPlayer3D:
	for v in _sfx.voices_3d:
		if v.playing:
			return v
	return null

func _stop_all() -> void:
	for v in _sfx.voices_3d:
		v.stop()
	for v in _sfx.voices_flat:
		v.stop()

func _wall(pos: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "AcousticsWall"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = pos
	_rig.add_child(body)
	return body

func _body(kind: String, pos: Vector3, size: Vector3) -> PhysicsBody3D:
	var body: PhysicsBody3D
	if kind == "enemy":
		body = CharacterBody3D.new()
	elif kind == "rigid":
		var rb := RigidBody3D.new()
		rb.freeze = true
		body = rb
	else:
		body = StaticBody3D.new()
	body.name = "Acoustics" + kind
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = pos
	_rig.add_child(body)
	return body

func _settle(ac: Acoustics, seconds: float) -> void:
	var n := maxi(1, roundi(seconds * 60.0))
	for i in n:
		ac.step(1.0 / 60.0)

func _run() -> void:
	_rig = Node3D.new()
	_rig.name = "AcousticsRig"
	root.add_child(_rig)
	await frames(2)
	_sfx = root.get_node_or_null("Sfx")
	check(_sfx != null, "Sfx autoload exists")
	if _sfx == null:
		_finish()
		return
	var ac: Acoustics = _sfx.acoustics
	check(ac != null, "Acoustics node sits under Sfx")
	if ac == null:
		_finish()
		return
	ac.listener_point = Vector3(0, 50, 0)
	await frames(2)

	# --- AC-1: distance roll-off and dulling --------------------------------
	var min_drop := INF
	var filter_ok := true
	for prefix in _sfx.REACH:
		var u: float = Acoustics.effective_unit_size(float(_sfx.REACH[prefix]))
		var near: Dictionary = Acoustics.distance_response(4.0, u)
		var far: Dictionary = Acoustics.distance_response(40.0, u)
		min_drop = minf(min_drop, float(near.db) - float(far.db))
		filter_ok = filter_ok and float(far.cutoff) < float(near.cutoff)
	check(min_drop >= 12.0 and filter_ok, "AC-1 placed sounds at 40 m are %.1f dB quieter than at 4 m (>= 12) and lower-passed for every reach" % min_drop)
	_stop_all()
	_sfx._last.clear()
	_sfx.play("hit_flesh", Vector3(4, 50, 0))
	await process_frame
	var near_voice := _playing_3d()
	var voice_ok: bool = near_voice != null \
		and near_voice.attenuation_model == AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE \
		and near_voice.max_distance >= 40.0 \
		and near_voice.unit_size <= Acoustics.MAX_UNIT_SIZE \
		and near_voice.attenuation_filter_cutoff_hz <= Acoustics.FILTER_CUTOFF_HZ \
		and near_voice.attenuation_filter_db < 0.0
	check(voice_ok, "AC-1 placed voices use inverse-distance attenuation, carry past 40 m and have a distance low-pass")

	# --- AC-2: occlusion ----------------------------------------------------
	_stop_all()
	_sfx._last.clear()
	_sfx.play("hit_flesh", Vector3(10, 50, 0))
	await process_frame
	var open_voice := _playing_3d()
	var open_db: float = open_voice.volume_db if open_voice != null else 99.0
	var open_bus: StringName = open_voice.bus if open_voice != null else &""
	check(open_voice != null and is_equal_approx(open_db, 0.0) and open_bus == &"SFX", "AC-2 in the open a placed voice is full level on SFX (%.1f dB, %s)" % [open_db, open_bus])
	var wall := _wall(Vector3(5, 50, 0), Vector3(1, 4, 4))
	await frames(3)
	_stop_all()
	_sfx._last.clear()
	ac.raycasts_occlusion = 0
	_sfx.play("hit_flesh", Vector3(10, 50, 0))
	await process_frame
	var blocked_voice := _playing_3d()
	var blocked_db: float = blocked_voice.volume_db if blocked_voice != null else 0.0
	var blocked_bus: StringName = blocked_voice.bus if blocked_voice != null else &""
	var drop := open_db - blocked_db
	check(blocked_voice != null and absf(drop - -Acoustics.OCCLUSION_DB) < 0.5 and blocked_bus == Acoustics.OCCLUSION_BUS, "AC-2 a wall between lowers the voice by %.1f dB and routes it to the muffled bus" % drop)
	check(ac.raycasts_occlusion == 1, "AC-2 one-shot occlusion raycasts once when the sound starts (had %d)" % ac.raycasts_occlusion)
	for i in 20:
		await process_frame
	check(ac.raycasts_occlusion == 1, "AC-2 no occlusion raycasts while a one-shot plays (still %d)" % ac.raycasts_occlusion)
	var occl_idx := AudioServer.get_bus_index(Acoustics.OCCLUSION_BUS)
	var lp: AudioEffectLowPassFilter = null
	if occl_idx >= 0:
		for i in AudioServer.get_bus_effect_count(occl_idx):
			var fx := AudioServer.get_bus_effect(occl_idx, i)
			if fx is AudioEffectLowPassFilter:
				lp = fx as AudioEffectLowPassFilter
	check(occl_idx >= 0 and lp != null and lp.cutoff_hz < 1500.0 and AudioServer.get_bus_send(occl_idx) == &"SFX", "AC-2 the muffled bus cuts highs below 1.5 kHz and feeds SFX")

	# held loops re-raycast at most 4 times a second
	_stop_all()
	_sfx._last.clear()
	ac.raycasts_occlusion = 0
	var loop_id: int = _sfx.start_loop("campfire_crackle", Vector3(10, 50, 0))
	var at_start: int = ac.raycasts_occlusion
	ac.raycasts_occlusion = 0
	for i in 60:
		ac.step(1.0 / 60.0)
	var rechecks: int = ac.raycasts_occlusion
	check(at_start == 1 and rechecks >= 1 and rechecks <= 4, "AC-2 a held loop raycasts once at start and %d times in the next second (<= 4)" % rechecks)
	_sfx.stop_loop(loop_id)
	await frames(2)
	wall.queue_free()
	await frames(3)

	# --- AC-3: only static bodies and terrain block sound ---------------------
	ac.listener_point = Vector3(0, 500, 0)
	await frames(2)
	var enemy := _body("enemy", Vector3(5, 500, 0), Vector3(1, 4, 4))
	await frames(3)
	_stop_all()
	_sfx._last.clear()
	_sfx.play("hit_flesh", Vector3(10, 500, 0))
	await process_frame
	var enemy_voice := _playing_3d()
	var enemy_db: float = enemy_voice.volume_db if enemy_voice != null else -99.0
	var enemy_bus: StringName = enemy_voice.bus if enemy_voice != null else &""
	check(enemy_voice != null and is_equal_approx(enemy_db, 0.0) and enemy_bus == &"SFX", "AC-3 a character body between listener and source does not muffle (%.1f dB, %s)" % [enemy_db, enemy_bus])
	var rigid := _body("rigid", Vector3(5, 500, 2), Vector3(1, 4, 4))
	await frames(3)
	_stop_all()
	_sfx._last.clear()
	_sfx.play("hit_flesh", Vector3(10, 500, 2))
	await process_frame
	var rigid_voice := _playing_3d()
	var rigid_db: float = rigid_voice.volume_db if rigid_voice != null else -99.0
	check(rigid_voice != null and is_equal_approx(rigid_db, 0.0) and rigid_voice.bus == &"SFX", "AC-3 a rigid body between listener and source does not muffle (%.1f dB, %s)" % [rigid_db, rigid_voice.bus if rigid_voice != null else &""])
	# wall behind the enemy still muffles
	var wall_behind := _body("wall", Vector3(7, 500, 0), Vector3(1, 4, 4))
	await frames(3)
	_stop_all()
	_sfx._last.clear()
	_sfx.play("hit_flesh", Vector3(10, 500, 0))
	await process_frame
	var behind_voice := _playing_3d()
	var behind_db: float = behind_voice.volume_db if behind_voice != null else 0.0
	var behind_bus: StringName = behind_voice.bus if behind_voice != null else &""
	check(behind_voice != null and absf(behind_db - Acoustics.OCCLUSION_DB) < 0.5 and behind_bus == Acoustics.OCCLUSION_BUS, "AC-3 a wall behind an enemy still muffles (%.1f dB, %s)" % [behind_db, behind_bus])
	# a wall with only an enemy in front of it muffles too
	enemy.queue_free()
	rigid.queue_free()
	wall_behind.queue_free()
	await frames(3)
	var wall_solo := _body("wall", Vector3(5, 500, 0), Vector3(1, 4, 4))
	var enemy_front := _body("enemy", Vector3(3, 500, 0), Vector3(1, 4, 4))
	await frames(3)
	_stop_all()
	_sfx._last.clear()
	_sfx.play("hit_flesh", Vector3(10, 500, 0))
	await process_frame
	var front_voice := _playing_3d()
	var front_db: float = front_voice.volume_db if front_voice != null else 0.0
	check(front_voice != null and absf(front_db - Acoustics.OCCLUSION_DB) < 0.5 and front_voice.bus == Acoustics.OCCLUSION_BUS, "AC-3 a wall behind an enemy at the listener's side muffles (%.1f dB)" % front_db)
	# only static walls count as walls for the place reverb
	var mixed := Vector3(0, 600, 0)
	_body("wall", mixed + Vector3(-3, 0, 0), Vector3(1, 4, 4))
	_body("wall", mixed + Vector3(3, 0, 0), Vector3(1, 4, 4))
	_body("enemy", mixed + Vector3(0, 0, -5), Vector3(4, 4, 1))
	await frames(3)
	ac.listener_point = mixed
	ac.probe()
	check(ac.target_place == "open", "AC-3 an enemy standing in as the third wall does not count for place reverb (place %s)" % ac.target_place)
	wall_solo.queue_free()
	enemy_front.queue_free()
	await frames(3)

	# --- AC-3: place reverb -------------------------------------------------
	var enclosed := Vector3(0, 120, 0)
	_wall(enclosed + Vector3(-3, 0, 0), Vector3(1, 4, 4))
	_wall(enclosed + Vector3(3, 0, 0), Vector3(1, 4, 4))
	_wall(enclosed + Vector3(0, 0, -3), Vector3(4, 4, 1))
	var cave := Vector3(0, 200, 0)
	_wall(cave + Vector3(-3, 0, 0), Vector3(1, 5, 6))
	_wall(cave + Vector3(3, 0, 0), Vector3(1, 5, 6))
	_wall(cave + Vector3(0, 0, -3), Vector3(6, 5, 1))
	_wall(cave + Vector3(0, 0, 3), Vector3(6, 5, 1))
	_wall(cave + Vector3(0, 3, 0), Vector3(8, 1, 8))
	_wall(cave + Vector3(0, -2, 0), Vector3(8, 1, 8))
	await frames(3)

	ac.listener_point = Vector3(0, 80, 0)
	_settle(ac, 5.0)
	var open_wet: float = ac.wet
	check(ac.place == "open" and ac.wet < 0.06, "AC-3 open ground settles to low reverb (wet %.2f, place %s)" % [ac.wet, ac.place])

	ac.listener_point = enclosed
	ac.probe()
	ac.step(1.0 / 60.0)
	var after_one: float = ac.wet
	var enclosed_target: float = Acoustics.wet_for("enclosed")
	check(after_one > open_wet and after_one < enclosed_target - 0.05, "AC-3 reverb blends smoothly toward enclosed (one frame %.3f, target %.2f)" % [after_one, enclosed_target])
	_settle(ac, 5.0)
	var enclosed_wet: float = ac.wet
	check(ac.place == "enclosed" and absf(enclosed_wet - enclosed_target) < 0.03 and enclosed_wet > open_wet + 0.15, "AC-3 a walled place settles to enclosed reverb (wet %.2f, place %s)" % [enclosed_wet, ac.place])

	ac.listener_point = cave
	_settle(ac, 6.0)
	var cave_wet: float = ac.wet
	var cave_target: float = Acoustics.wet_for("cave")
	check(ac.place == "cave" and absf(cave_wet - cave_target) < 0.03 and cave_wet > enclosed_wet + 0.15, "AC-3 a cave-like place settles to the wettest reverb (wet %.2f, place %s)" % [cave_wet, ac.place])

	var sfx_bus := AudioServer.get_bus_index("SFX")
	var rv: AudioEffectReverb = null
	if sfx_bus >= 0:
		for i in AudioServer.get_bus_effect_count(sfx_bus):
			var fx := AudioServer.get_bus_effect(sfx_bus, i)
			if fx is AudioEffectReverb:
				rv = fx as AudioEffectReverb
	var bus_wet: float = rv.wet if rv != null else -1.0
	check(rv != null and absf(bus_wet - cave_wet) < 0.05, "AC-3 the SFX bus reverb follows the blended wet (bus %.2f, acoustics %.2f)" % [bus_wet, cave_wet])

	ac._probe_wait = Acoustics.PROBE_INTERVAL
	ac.probes = 0
	for i in 60:
		ac.step(1.0 / 60.0)
	check(ac.probes >= 1 and ac.probes <= 2, "AC-3 place probes run at most twice a second (%d in 1 s)" % ac.probes)

	# --- AC-1/AC-2: a player out of the tree is never returned ----------------
	var parked := Node3D.new()
	parked.name = "Player"
	root.add_child(parked)
	await process_frame
	ac._player = parked
	check(ac._player_node() == parked, "player lookup returns the cached player while it is in the tree")
	root.remove_child(parked)
	await process_frame
	check(ac._player_node() == null, "player lookup returns null for a cached player removed from the tree but not freed (no error)")
	root.add_child(parked)
	await process_frame
	check(ac._player_node() == parked, "player lookup returns the cached player again once it is re-added to the tree")
	root.remove_child(parked)
	await process_frame
	ac._player = null
	ac._player_retry_ms = 0
	root.add_child(parked)
	await process_frame
	check(ac._player_node() == parked, "player lookup finds the player again once it is re-added to the tree")
	parked.queue_free()
	ac._player = null
	await frames(2)

	# --- AC-5: cost per frame -----------------------------------------------
	ac.listener_point = cave
	ac._probe_wait = 0.0
	var t0 := Time.get_ticks_usec()
	for i in 600:
		ac.step(1.0 / 60.0)
	var us_per_frame := float(Time.get_ticks_usec() - t0) / 600.0
	check(us_per_frame < 200.0, "AC-5 acoustics step averages %.1f us per frame (< 200 us)" % us_per_frame)

	# --- AC-4: layered spell events and the lead's hit recipes ---------------
	var spell_ids := ["cinder_sparrows", "hoarfrost_needles", "stonewake", "loomlight_thunder", "tide_bell"]
	var missing: Array[String] = []
	var unlayered: Array[String] = []
	var clipping: Array[String] = []
	for sid in spell_ids:
		for suffix in ["cast", "travel", "impact"]:
			var ev := "%s_%s" % [sid, suffix]
			if not _sfx.has_event(ev):
				missing.append(ev)
				continue
			var r: Dictionary = _sfx.recipes[ev]
			var layers: Array = r.get("layers", [])
			if layers.size() < 2 or layers.size() > 3:
				unlayered.append("%s (%d)" % [ev, layers.size()])
			for v in int(r.get("variants", 1)):
				var a := SfxSynth.analyse(SfxSynth.render(r, v, hash(ev), false))
				if float(a.peak) > 0.951 or float(a.rms) < 0.01:
					clipping.append("%s#%d peak %.2f rms %.3f" % [ev, v, float(a.peak), float(a.rms)])
	check(missing.is_empty() and unlayered.is_empty() and clipping.is_empty(), "AC-4 every spell has 2-3 layer cast/travel/impact events that never clip (missing %s, bad %s)" % [missing, unlayered + clipping])
	var hit_missing: Array[String] = []
	for ev in ["hit_flesh", "hit_cloth", "hit_stone", "hit_metal", "hit_wood"]:
		if not _sfx.has_event(ev):
			hit_missing.append(ev)
	check(hit_missing.is_empty(), "lead note: hit_flesh, hit_cloth, hit_stone, hit_metal and hit_wood exist (missing %s)" % [hit_missing])

	# --- wiring: each spell asks for its own cast and impact event -----------
	_stop_all()
	var spells := Game.spells()
	spells.reset()
	for sid in ["hoarfrost_needles", "stonewake", "loomlight_thunder"]:
		spells.learn(sid)
	var actor := CastActor.new()
	actor.name = "AcousticsCastActor"
	actor.position = Vector3(0, 300, 0)
	_rig.add_child(actor)
	var caster: SpellCaster = SpellCaster.attach(actor) as SpellCaster
	await frames(2)
	var cast_missing: Array[String] = []
	var impact_missing: Array[String] = []
	for sid in spell_ids:
		var slot: int = spells.slots.find(sid)
		spells.clear_cooldowns()
		Game.vitals().reset()
		_sfx._last.clear()
		var started: bool = caster.cast(slot)
		if not started or not _sfx._last.has(sid + "_cast"):
			cast_missing.append(sid)
		caster._finish_cast()
		await process_frame
		_sfx._last.clear()
		var target := DummyTarget.new()
		target.name = "AcousticsSpellTarget"
		target.position = actor.position + Vector3(0, 0, -3)
		_rig.add_child(target)
		var hit: bool = caster._damage(target, 1.0, actor.global_position, Vector3.ZERO, sid, "fire")
		if not hit or not _sfx._last.has(sid + "_impact"):
			impact_missing.append(sid)
		target.queue_free()
		await process_frame
	check(cast_missing.is_empty() and impact_missing.is_empty(), "wiring: each spell asks for its own <id>_cast and <id>_impact event (missing casts %s, impacts %s)" % [cast_missing, impact_missing])

	# three quick hits on one target share one impact sound; another target gets its own
	_stop_all()
	spells.clear_cooldowns()
	Game.vitals().reset()
	var stacked := DummyTarget.new()
	stacked.name = "AcousticsStackTarget"
	stacked.position = actor.position + Vector3(0, 0, -3)
	_rig.add_child(stacked)
	await process_frame
	caster._impact_last.clear()
	_sfx._last.clear()
	caster._damage(stacked, 1.0, actor.global_position, Vector3.ZERO, "cinder_sparrows", "fire")
	var one_voice: int = _sfx.active_voices()
	for i in 3:
		_sfx._last.erase("cinder_sparrows_impact")  # defeat Sfx's own 40 ms guard: test the spell's 0.06 s gate
		caster._damage(stacked, 1.0, actor.global_position, Vector3.ZERO, "cinder_sparrows", "fire")
	var stacked_voices: int = _sfx.active_voices()
	var other := DummyTarget.new()
	other.name = "AcousticsOtherTarget"
	other.position = actor.position + Vector3(0, 0, -4)
	_rig.add_child(other)
	await process_frame
	_sfx._last.erase("cinder_sparrows_impact")
	caster._damage(other, 1.0, actor.global_position, Vector3.ZERO, "cinder_sparrows", "fire")
	var other_voices: int = _sfx.active_voices()
	check(one_voice == 1 and stacked_voices == 1, "impact sound plays once per target when three hits land inside 0.06 s (voices %d -> %d)" % [one_voice, stacked_voices])
	check(other_voices == stacked_voices + 1, "a different target hit in the same 0.06 s gets its own impact sound (voices %d -> %d)" % [stacked_voices, other_voices])
	_finish()

func _finish() -> void:
	print("Result: %d failure(s)" % failures)
	if _rig != null and is_instance_valid(_rig):
		_rig.queue_free()
	await create_timer(0.2).timeout
	quit(0 if failures == 0 else 1)
