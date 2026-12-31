extends SceneTree
## Spirit spring cultivation tests (gp-springs): holding meditate at a spring from the map
## team's Discoveries list draws cultivation from a limited pool that refills later,
## beast cores (*_core) in the pack are absorbed one per interval for cultivation by
## grade, the feedback (GPUParticles3D + soft light + short HUD line) shows while drawing,
## a ready or active breakthrough takes priority, and the pools persist in the progression
## sidecar. Timing is stepped with a fixed delta through SpiritSprings.step().
##   godot --headless --path . --script res://tests/test_gameplay_springs.gd

const CORE_IDS := ["dim_fog_core", "cloudvein_core", "thunderheart_core", "mistfire_core", "sovereign_core"]

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Springs tests timed out")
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

func step_for(springs: Node, seconds: float, dt := 0.05) -> void:
	var t := 0.0
	while t < seconds - 0.00001:
		var d := minf(dt, seconds - t)
		springs.call("step", d)
		t += d

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(40)

	var springs := main.get_node_or_null("Springs")
	var disc := main.get_node_or_null("Discoveries")
	var player := main.get_node_or_null("Player") as Node3D
	var prog := root.get_node_or_null("Progression")
	var gs := root.get_node_or_null("GameState")
	var inv := root.get_node_or_null("Inventory")
	var vitals := root.get_node_or_null("Vitals")
	check(springs != null, "world has a Springs node (installed through Gameplay.install)")
	check(disc != null, "the map team's Discoveries node is in the world")
	if springs == null or disc == null or player == null or prog == null or gs == null or inv == null or vitals == null:
		check(false, "springs, Discoveries, player and autoloads present")
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	gs.set_physics_process(false)
	springs.set_physics_process(false)
	player.set_physics_process(false)
	if "invulnerable" in player:
		player.set("invulnerable", true)
	Input.action_release("meditate")
	prog.call("reset")
	inv.call("clear")
	vitals.call("reset")

	# --- springs come from the map team's public list -------------------------------------
	var ids: Array = springs.call("spring_ids")
	var disc_springs: Array = []
	var pois_v: Variant = disc.get("pois")
	if pois_v is Array:
		for p in pois_v:
			if p != null and p is Object and str((p as Object).get("kind")) == "spring":
				disc_springs.append(p)
	var all_found := disc_springs.size() > 0
	for p in disc_springs:
		if not ids.has(str((p as Object).get("id"))):
			all_found = false
	check(ids.size() >= 1 and all_found and ids.size() == disc_springs.size(),
		"Springs follows every spring in Discoveries.pois (%d ids: %s)" % [ids.size(), str(ids)])
	check(ids.has("rillmint_spring"), "the hand-placed Rill-mint Spring from data/map_poi.json is a spring site")

	var tuning_v: Variant = prog.call("spring_tuning")
	var tuning: Dictionary = tuning_v if tuning_v is Dictionary else {}
	var rate := float(tuning.get("xp_per_second", 0.0))
	var cap := float(tuning.get("gather_cap", 0.0))
	var refill := float(tuning.get("refill_per_second", 0.0))
	var interval := float(tuning.get("absorb_interval", 0.0))
	var core_xp_v: Variant = tuning.get("core_xp", {})
	var core_xp: Dictionary = core_xp_v if core_xp_v is Dictionary else {}
	var asc := true
	var last := 0.0
	for cid in CORE_IDS:
		if not core_xp.has(cid):
			asc = false
			continue
		var v := float(core_xp[cid])
		if v <= last:
			asc = false
		last = v
	check(rate > 0.0 and cap > 0.0 and refill > 0.0 and interval > 0.0 and asc,
		"progression.json springs tuning: %.1f xp/s, cap %.0f, refill %.2f/s, absorb every %.1f s, ascending core grades" % [rate, cap, refill, interval])

	var sid := str(ids[0])
	var spos: Vector3 = springs.call("spring_pos", sid)
	var sname := str(springs.call("spring_name", sid))
	check(spos.is_finite() and sname != "", "spring %s is named '%s' at %s" % [sid, sname, str(spos)])
	var ground_y: float = player.global_position.y
	player.global_position = Vector3(spos.x, ground_y, spos.z)

	# --- gathering: holding meditate draws cultivation from a limited pool ----------------
	prog.call("reset")
	inv.call("clear")
	vitals.call("reset")
	Input.action_press("meditate")
	var xp0 := int(prog.get("xp"))
	var pool0 := float(prog.call("spring_pool", sid, cap))
	step_for(springs, 1.0)
	var xp1 := int(prog.get("xp"))
	var pool1 := float(prog.call("spring_pool", sid, cap))
	var gained := xp1 - xp0
	var spent := pool0 - pool1
	check(absf(pool0 - cap) <= 0.001, "an untouched spring starts full (%.1f / %.0f)" % [pool0, cap])
	check(gained >= int(floor(rate)) and gained <= int(ceil(rate)) + 1,
		"holding meditate at %s for 1 s gathers ~%.0f cultivation (%d gained)" % [sname, rate, gained])
	check(absf(spent - rate) <= 0.35 and pool1 < pool0,
		"the spring's pool drains as it is drawn (%.1f -> %.1f of %.0f)" % [pool0, pool1, cap])
	check(str(springs.get("active_id")) == sid and bool(springs.get("gathering")),
		"the spring is marked active while drawing (%s)" % str(springs.get("active_id")))
	var line := str(springs.get("last_line"))
	var label := springs.call("hud_label") as Label
	check(line.contains(sname) and line.contains("drawing") and label != null and label.visible and label.text == line,
		"short HUD line shows the spring and its draw ('%s')" % line)
	var particles := springs.call("fx_particles") as GPUParticles3D
	var light := springs.call("fx_light") as OmniLight3D
	check(particles != null and particles.emitting and light != null and light.visible and light.light_energy > 0.1 and not light.shadow_enabled,
		"visible feedback: GPUParticles3D emitting and a soft shadowless OmniLight3D (%.2f energy)" % [light.light_energy if light != null else 0.0])

	var drain_time := cap / rate + 1.5
	step_for(springs, drain_time)
	var xp_drained := int(prog.get("xp"))
	var total_gain := xp_drained - xp0
	var pool_empty := float(prog.call("spring_pool", sid, cap))
	check(pool_empty <= 0.001, "the spring's pool empties after drawing its limit (%.2f left)" % pool_empty)
	check(total_gain <= int(round(cap)) + 1 and total_gain >= int(round(cap)) - 1,
		"one visit yields no more than the spring's cap (%d cultivation, cap %.0f)" % [total_gain, cap])
	step_for(springs, 1.0)
	check(int(prog.get("xp")) == xp_drained, "an emptied spring gives no more cultivation while you keep holding")
	var spent_line := str(springs.get("last_line"))
	check(spent_line.contains("spent") or spent_line.contains("refills"),
		"the HUD line says the spring is spent ('%s')" % spent_line)

	# --- refill later ---------------------------------------------------------------------
	Input.action_release("meditate")
	step_for(springs, 0.1)
	var pool_released := float(prog.call("spring_pool", sid, cap))
	step_for(springs, 20.0)
	var pool_refilled := float(prog.call("spring_pool", sid, cap))
	check(pool_refilled > pool_released + 1.0 and pool_refilled < cap,
		"the spring refills over time while not in use (%.2f -> %.2f)" % [pool_released, pool_refilled])
	step_for(springs, cap / refill + 2.0)
	var pool_full := float(prog.call("spring_pool", sid, cap))
	check(absf(pool_full - cap) <= 0.01, "the pool refills back to full (%.2f / %.0f)" % [pool_full, cap])
	Input.action_press("meditate")
	var xp_again := int(prog.get("xp"))
	step_for(springs, 0.5)
	check(int(prog.get("xp")) > xp_again, "a refilled spring can be drawn from again (+%d)" % (int(prog.get("xp")) - xp_again))
	Input.action_release("meditate")
	step_for(springs, 0.1)

	# --- feedback and HUD stop away from the spring ----------------------------------------
	player.global_position = Vector3(0.0, ground_y, 0.0)
	step_for(springs, 2.0)
	var label_off := springs.call("hud_label") as Label
	check(particles != null and not particles.emitting and (light == null or not light.visible or light.light_energy <= 0.05),
		"feedback stops after letting go (light %.2f, emitting %s)" % [light.light_energy if light != null else 0.0, str(particles.emitting) if particles != null else "none"])
	check(label_off != null and not label_off.visible, "the HUD line hides away from the spring")

	# --- beast cores absorbed at the spring, one per interval, by grade --------------------
	Input.action_release("meditate")
	prog.call("reset")
	inv.call("clear")
	vitals.call("reset")
	step_for(springs, 0.05)
	player.global_position = Vector3(spos.x, ground_y, spos.z)
	prog.call("set_spring_pool", sid, 0.0, cap)
	var added_a := int(inv.call("add", "dim_fog_core", 1))
	var added_b := int(inv.call("add", "thunderheart_core", 1))
	check(added_a == 1 and added_b == 1 and int(inv.call("count_of", "dim_fog_core")) == 1 and int(inv.call("count_of", "thunderheart_core")) == 1,
		"two beast cores sit in the pack")
	Input.action_press("meditate")
	step_for(springs, interval * 0.6)
	check(int(inv.call("count_of", "dim_fog_core")) == 1 and int(inv.call("count_of", "thunderheart_core")) == 1,
		"no core is absorbed before the interval elapses")
	step_for(springs, interval * 0.5)
	check(int(inv.call("count_of", "dim_fog_core")) == 0 and int(inv.call("count_of", "thunderheart_core")) == 1,
		"one core is absorbed per interval (dim_fog taken, thunderheart still in the pack)")
	var abs_line := str(springs.get("last_line"))
	check(abs_line.contains("Absorbed") and abs_line.contains("+"),
		"absorbing shows a short HUD line ('%s')" % abs_line)
	Input.action_release("meditate")
	step_for(springs, 0.1)

	var grades_ok := true
	var grade_detail := ""
	for cid in CORE_IDS:
		prog.call("reset")
		inv.call("clear")
		vitals.call("reset")
		step_for(springs, 0.05)
		prog.call("set_spring_pool", sid, 0.0, cap)
		inv.call("add", cid, 1)
		Input.action_press("meditate")
		step_for(springs, interval - 0.05)
		var before := int(prog.get("xp"))
		var still_there := int(inv.call("count_of", cid)) == 1
		step_for(springs, 0.1)
		var after := int(prog.get("xp"))
		var gone := int(inv.call("count_of", cid)) == 0
		var want := int(core_xp.get(cid, 0))
		var got := after - before
		grade_detail += " %s +%d/%d" % [cid, got, want]
		if not still_there or not gone or not is_equal_approx(float(after), float(before + want)):
			grades_ok = false
		Input.action_release("meditate")
		step_for(springs, 0.05)
	check(grades_ok, "cores give cultivation by grade, one per interval:%s" % grade_detail)

	# --- a ready breakthrough takes priority -----------------------------------------------
	prog.call("reset")
	inv.call("clear")
	vitals.call("reset")
	Input.action_release("meditate")
	step_for(springs, 0.05)
	prog.set("tier", 3)
	prog.set("xp", int(prog.call("xp_for_tier", 4)))
	check(bool(prog.call("ready_to_break")), "progression is ready to break at the first realm gate")
	var cap_before := float(prog.call("spring_pool", sid, cap))
	var xp_before := int(prog.get("xp"))
	player.global_position = Vector3(spos.x, ground_y, spos.z)
	Input.action_press("meditate")
	step_for(springs, 1.0)
	var cap_after := float(prog.call("spring_pool", sid, cap))
	check(is_equal_approx(cap_after, cap_before) and int(prog.get("xp")) == xp_before and str(springs.get("active_id")) == "",
		"a ready breakthrough takes priority: the spring stays untouched (pool %.1f -> %.1f)" % [cap_before, cap_after])
	Input.action_release("meditate")

	# --- an active breakthrough blocks the spring too -------------------------------------
	prog.call("reset")
	inv.call("clear")
	vitals.call("reset")
	step_for(springs, 0.05)
	var bt: Variant = prog.get("breakthrough")
	check(bt != null and is_instance_valid(bt), "the breakthrough node exists under the world")
	if bt != null and is_instance_valid(bt):
		(bt as Object).set("phase", "meditating")
		var pool_b := float(prog.call("spring_pool", sid, cap))
		Input.action_press("meditate")
		step_for(springs, 1.0)
		var pool_a := float(prog.call("spring_pool", sid, cap))
		check(is_equal_approx(pool_a, pool_b) and str(springs.get("active_id")) == "",
			"an active breakthrough blocks spring gathering (pool %.1f -> %.1f)" % [pool_b, pool_a])
		(bt as Object).set("phase", "idle")
	Input.action_release("meditate")
	step_for(springs, 0.1)
	Input.action_press("meditate")
	var pool_c := float(prog.call("spring_pool", sid, cap))
	step_for(springs, 0.5)
	var pool_d := float(prog.call("spring_pool", sid, cap))
	check(pool_d < pool_c, "once the breakthrough is not ready or active, the spring gathers again (%.1f -> %.1f)" % [pool_c, pool_d])
	Input.action_release("meditate")

	# --- saved in the progression sidecar --------------------------------------------------
	prog.call("reset")
	inv.call("clear")
	vitals.call("reset")
	step_for(springs, 0.05)
	prog.call("set_spring_pool", sid, 12.5, cap)
	var saved_v: Variant = prog.call("to_save")
	var saved: Dictionary = saved_v if saved_v is Dictionary else {}
	var saved_springs_v: Variant = saved.get("springs", {})
	var saved_springs: Dictionary = saved_springs_v if saved_springs_v is Dictionary else {}
	check(absf(float(saved_springs.get(sid, -1.0)) - 12.5) <= 0.001, "the progression sidecar payload carries spring pools")
	var round_trip: Variant = JSON.parse_string(JSON.stringify(saved))
	check(round_trip is Dictionary, "the spring sidecar payload survives JSON")
	prog.call("reset")
	check(absf(float(prog.call("spring_pool", sid, cap)) - cap) <= 0.001, "reset refills every spring to full")
	if round_trip is Dictionary:
		prog.call("from_save", round_trip)
		var restored := float(prog.call("spring_pool", sid, cap))
		check(absf(restored - 12.5) <= 0.001, "from_save restores the saved spring pool (%.2f)" % restored)
	prog.call("from_save", {"springs": {sid: -40.0, "huge": 9999.0, "bad": "oops"}})
	check(absf(float(prog.call("spring_pool", sid, cap))) <= 0.001, "negative saved pools are clamped to 0")
	check(absf(float(prog.call("spring_pool", "huge", cap)) - cap) <= 0.001, "oversized saved pools are clamped to the cap")
	var pools_v: Variant = prog.get("spring_pools")
	check(pools_v is Dictionary and not (pools_v as Dictionary).has("bad"), "non-numeric saved pools are dropped")

	Input.action_release("meditate")
	prog.call("reset")
	inv.call("clear")
	vitals.call("reset")
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
