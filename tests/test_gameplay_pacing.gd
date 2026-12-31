extends SceneTree
## Pacing report (first 10 minutes):
## godot --headless --path . --script res://tests/test_gameplay_pacing.gd
##
## Builds the real world once, then walks a modelled path outward from the start using the
## actual placement of ruins, relays, encounters, random enemies, herbs and the kiln, and
## the actual numbers in data/progression.json, data/enemies.json, data/recipes.json and
## data/movesets.json. Time = straight travel at run speed (with a path factor) plus
## estimated kill time (enemy health / fist damage and swing timing) plus interaction and
## refining time. Prints the pacing table and checks the onboarding targets:
##   first enemies reachable and weak, first insight point <= 2 min, first pill <= 5 min,
##   first sealed chest <= 5 min, first realm breakthrough <= 10 min.
## Also checks the on-screen objective line (scripts/gameplay/objective_line.gd).

const RUN_SPEED := 8.0            # player.gd RUN_SPEED
const TRAVEL_FACTOR := 1.15       # walking around ruins/props instead of a straight line
const INTERACT := 0.6             # one pickup / beacon / chest interaction
const REFINE_OVERHEAD := 1.5      # open kiln, start, close
const FIST_DAMAGE := 5.0          # PlayerCombat bare fists
const BREAKTHROUGH_TAIL := 1.0    # last strike resolving, realm change
const TARGET_FIRST_ENEMY_M := 55.0
const TARGET_INSIGHT_S := 120.0
const TARGET_PILL_S := 300.0
const TARGET_CHEST_S := 300.0
const TARGET_BREAKTHROUGH_S := 600.0

var failures := 0
var _prog_data: Dictionary
var _enemy_defs: Dictionary
var _fist_cycle := 1.0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Pacing tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func _v2(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)

func _dist(a: Vector2, b: Vector2) -> float:
	return a.distance_to(b)

func _segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 <= 0.0001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)

func xp_for_tier(t: int) -> int:
	var curve: Dictionary = _prog_data.get("xp_curve", {})
	var base := float(curve.get("base", 100))
	var growth := float(curve.get("growth", 1.3))
	var total := 0
	for step in range(1, t):
		total += roundi(base * pow(growth, step - 1))
	return total

func kill_xp(tier: int, elite: bool) -> int:
	var cfg: Dictionary = _prog_data.get("xp", {})
	var tiers: Dictionary = cfg.get("kill_tier", {})
	var et := tier if tiers.has(str(tier)) else 1
	var amount := int(tiers.get(str(et), 20))
	if elite:
		amount = roundi(float(amount) * float(cfg.get("elite_mult", 2.5)))
	return amount

func _member_info(e: Node) -> Dictionary:
	var tier := 1
	var ed: Variant = e.get("data")
	if ed is Dictionary:
		tier = int((ed as Dictionary).get("tier", 1))
	var elite: Variant = e.get("elite")
	var is_elite := elite is Dictionary and not (elite as Dictionary).is_empty()
	var hp: Variant = e.get("max_health")
	var health := float(hp) if hp != null else 10.0
	if health <= 0.0 and ed is Dictionary:
		health = float((ed as Dictionary).get("health", 10.0))
	return {"tier": tier, "elite": is_elite, "health": health}

func _members_time(members: Array) -> float:
	var t := 0.0
	for m: Dictionary in members:
		var hits := int(ceil(float(m.health) / FIST_DAMAGE))
		t += float(hits) * _fist_cycle
	return t

func _members_xp(members: Array) -> int:
	var total := 0
	for m: Dictionary in members:
		total += kill_xp(int(m.tier), bool(m.elite))
	return total

func _run() -> void:
	var prog := root.get_node_or_null("Progression")
	var gs := root.get_node_or_null("GameState")
	var inv: Node = root.get_node_or_null("Inventory")
	var vitals: Node = root.get_node_or_null("Vitals")
	if prog == null or gs == null or inv == null or vitals == null:
		check(false, "autoloads present (Progression %s, GameState %s, Inventory %s, Vitals %s)" % [str(prog != null), str(gs != null), str(inv != null), str(vitals != null)])
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	gs.set_physics_process(false)
	inv.clear()
	vitals.reset()
	prog.reset()

	_prog_data = JSON.parse_string(FileAccess.get_file_as_string("res://data/progression.json"))
	_enemy_defs.clear()
	for d: Dictionary in Spawner.definitions():
		if d is Dictionary and d.get("id") is String:
			_enemy_defs[str(d.id)] = d
	var movesets: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/movesets.json"))
	var fist: Dictionary = movesets.get("fists", {})
	var light: Dictionary = fist.get("light", {})
	_fist_cycle = float(light.get("windup", 0.12)) + float(light.get("active", 0.08)) + float(light.get("recover", 0.8))
	if _fist_cycle <= 0.01:
		_fist_cycle = 1.0
	var recipes: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/recipes.json"))
	var dew_recipe: Dictionary = {}
	for r: Dictionary in recipes:
		if str(r.get("id", "")) == "r_refine_ninefold_dew":
			dew_recipe = r
			break
	var discover_xp := int((_prog_data.get("xp", {}) as Dictionary).get("discover_site", 40))
	var discover_radius := float(_prog_data.get("discover_radius", 9.0))
	var rare_xp := int((_prog_data.get("xp", {}) as Dictionary).get("rare_pickup", 15))

	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.size = Vector2i(1280, 720)
	root.add_child(main)
	current_scene = main
	await frames(30)

	var enc := main.get_node_or_null("Encounters") as Encounters
	var herbs_root := main.get_node_or_null("Herbs")

	# --- first enemies: actual spawned, visible enemies outside the safe start -----------
	var encounter_members := {}
	if enc:
		for rec_id in enc.records:
			var rec: Dictionary = enc.records[rec_id]
			for e in rec.get("enemies", []):
				if is_instance_valid(e):
					encounter_members[e.get_instance_id()] = true
	var nearest_enemy_dist := 1e9
	var nearest_enemy_name := ""
	var nearest_enemy_tier := 99
	var nearest_enemy_health := 0.0
	var nearest_enemy_time := 1e9
	var nearest_strong_dist := 1e9
	var nearest_strong_name := ""
	var nearest_strong_tier := 0
	var seen_enemies := 0
	for e in get_nodes_in_group("enemy"):
		if not is_instance_valid(e) or e.is_queued_for_deletion():
			continue
		if not bool(e.get("visible")) or e.process_mode == Node.PROCESS_MODE_DISABLED:
			continue
		var hp: Variant = e.get("health")
		if hp != null and float(hp) <= 0.0:
			continue
		seen_enemies += 1
		var d := _v2((e as Node3D).global_position).length()
		var e_info := _member_info(e)
		if int(e_info.tier) >= 2 and d < nearest_strong_dist:
			nearest_strong_dist = d
			nearest_strong_name = str(e.get("enemy_id"))
			nearest_strong_tier = int(e_info.tier)
		if d < nearest_enemy_dist:
			nearest_enemy_dist = d
			nearest_enemy_name = str(e.get("enemy_id"))
			nearest_enemy_tier = int(e_info.tier)
			nearest_enemy_health = float(e_info.health)
			nearest_enemy_time = (d * TRAVEL_FACTOR / RUN_SPEED) + float(int(ceil(nearest_enemy_health / FIST_DAMAGE))) * _fist_cycle
	check(seen_enemies > 0 and nearest_enemy_dist >= 20.0 and nearest_enemy_dist <= TARGET_FIRST_ENEMY_M,
		"pacing: nearest enemy %s is %.1f m from start (%d visible enemies; target 20..%.0f m)" % [nearest_enemy_name, nearest_enemy_dist, seen_enemies, TARGET_FIRST_ENEMY_M])
	check(nearest_enemy_tier <= 1 and nearest_enemy_time <= 25.0,
		"pacing: first enemy %s is tier %d, hp %.0f -> first kill ~%.1f s with fists (target tier <= 1, <= 25 s)" % [nearest_enemy_name, nearest_enemy_tier, nearest_enemy_health, nearest_enemy_time])
	print("  nearest tier>=2 enemy: %s tier %d at %.1f m" % [nearest_strong_name, nearest_strong_tier, nearest_strong_dist])
	# the nearest pack is the dedicated weak first patrol, standing beyond the start
	var early_pack_ok := false
	var early_pack_detail := "missing"
	if enc and enc.records.has("patrol_switchyard"):
		var early_rec: Dictionary = enc.records["patrol_switchyard"]
		var early_members: Array = early_rec.get("enemies", [])
		early_pack_ok = early_members.size() == 2
		early_pack_detail = "%d members" % early_members.size()
		for e in early_members:
			var info := _member_info(e)
			early_pack_ok = early_pack_ok and is_instance_valid(e) and int(info.tier) == 1 and float(info.health) <= 72.0
			early_pack_detail += " %s tier %d hp %.0f at %.1f m" % [str(e.get("enemy_id")), int(info.tier), float(info.health), _v2((e as Node3D).global_position).length()]
	check(early_pack_ok, "pacing: nearest pack is two weak tier-1 beasts (%s)" % early_pack_detail)

	# --- stations along the path outward from start -------------------------------------
	# {kind, pos: Vector2, cache_pos: Vector2, xp, members: Array, bonus: int, time: float}
	var stations: Array = []
	var ruins := main.get_node_or_null("Ruins")
	if ruins:
		for r in ruins.get_children():
			if r is Node3D:
				stations.append({
					"kind": "ruin", "name": str(r.name), "pos": _v2((r as Node3D).global_position),
					"xp": discover_xp, "members": [], "bonus": 0, "time": 0.0, "cache_pos": Vector2.INF,
				})
	if enc:
		for rec_id in enc.records:
			var rec: Dictionary = enc.records[rec_id]
			var kind := str(rec.get("kind", ""))
			if kind in ["camp", "dread"]:
				var members: Array = []
				for e in rec.get("enemies", []):
					if is_instance_valid(e):
						members.append(_member_info(e))
				var cache_v: Variant = rec.get("cache")
				var cache_pos := _v2(rec.center)
				if cache_v is Node3D and is_instance_valid(cache_v):
					cache_pos = _v2((cache_v as Node3D).global_position)
				stations.append({
					"kind": kind, "name": rec_id, "pos": _v2(rec.center), "cache_pos": cache_pos,
					"xp": 0, "members": members, "bonus": int(rec.get("xp_bonus", 0)), "time": 0.0,
				})
			elif kind == "ambush":
				var members: Array = []
				for e in rec.get("enemies", []):
					if is_instance_valid(e):
						members.append(_member_info(e))
				stations.append({
					"kind": kind, "name": rec_id, "pos": _v2(rec.center), "cache_pos": Vector2.INF,
					"xp": 0, "members": members, "bonus": 0, "time": 0.0,
				})
			elif kind == "patrol":
				var members: Array = []
				for e in rec.get("enemies", []):
					if is_instance_valid(e):
						members.append(_member_info(e))
				var route: Array = rec.get("route", [])
				var pos := _v2((route[0] as Vector3) if not route.is_empty() else rec.get("center", Vector3.ZERO))
				stations.append({
					"kind": kind, "name": rec_id, "pos": pos, "cache_pos": Vector2.INF,
					"xp": 0, "members": members, "bonus": 0, "time": 0.0,
				})
	if enc:
		for rid in enc.relays:
			var relay: RelayMast = enc.relays[rid]
			if is_instance_valid(relay):
				stations.append({
					"kind": "relay", "name": rid, "pos": _v2(relay.global_position), "cache_pos": Vector2.INF,
					"xp": relay.xp_bonus, "members": [], "bonus": 0, "time": INTERACT,
				})
	for e in get_nodes_in_group("enemy"):
		if not is_instance_valid(e) or e.is_queued_for_deletion():
			continue
		if encounter_members.has(e.get_instance_id()):
			continue
		if not bool(e.get("visible")) or e.process_mode == Node.PROCESS_MODE_DISABLED:
			continue
		stations.append({
			"kind": "enemy", "name": str(e.get("spawn_uid")), "pos": _v2((e as Node3D).global_position),
			"cache_pos": Vector2.INF, "xp": 0, "members": [_member_info(e)], "bonus": 0, "time": 0.0,
		})
	for st: Dictionary in stations:
		if st.kind != "ruin" and st.kind != "relay":
			st.time = _members_time(st.members) + INTERACT
			st.xp = _members_xp(st.members) + int(st.bonus)

	var ruin_stations: Array = []
	for si in stations.size():
		if str(stations[si].kind) == "ruin":
			ruin_stations.append({"idx": si, "pos": stations[si].pos, "xp": stations[si].xp})

	# --- the model -----------------------------------------------------------------------
	var state := {
		"pos": Vector2.ZERO, "t": 0.0, "xp": 0, "done": {},
		"insight_t": -1.0, "first_kill_t": -1.0,
		"sources": {"ruin": 0, "kill": 0, "relay": 0, "camp": 0},
		"at_insight": {},
	}
	var need_insight := xp_for_tier(2)

	var _gain := func(amount: int, source: String, at: float) -> void:
		if amount <= 0:
			return
		state.xp = int(state.xp) + amount
		if state.sources.has(source):
			state.sources[source] = int(state.sources[source]) + amount
		if float(state.insight_t) < 0.0 and int(state.xp) >= need_insight:
			state.insight_t = at
			state.at_insight = (state.sources as Dictionary).duplicate()

	var _travel := func(to: Vector2) -> void:
		var from: Vector2 = state.pos
		var d: float = from.distance_to(to)
		var dt := d * TRAVEL_FACTOR / RUN_SPEED
		state.t = float(state.t) + dt
		state.pos = to
		# walking past a ruin discovers it
		for ri in ruin_stations.size():
			var ridx := int(ruin_stations[ri].idx)
			if state.done.has(ridx):
				continue
			var rp: Vector2 = ruin_stations[ri].pos
			if _segment_distance(rp, from, to) <= discover_radius:
				state.done[ridx] = true
				_gain.call(int(ruin_stations[ri].xp), "ruin", float(state.t))

	var _take_station := func(idx: int) -> void:
		var st: Dictionary = stations[idx]
		_travel.call(st.pos)
		if str(st.kind) in ["camp", "dread"] and not(st.cache_pos == Vector2.INF):
			# cache sits a couple of metres from the fight centre
			var d: float = st.pos.distance_to(st.cache_pos)
			state.t = float(state.t) + d * TRAVEL_FACTOR / RUN_SPEED
			state.pos = st.cache_pos
		var st_time := float(st.time)
		state.t = float(state.t) + st_time
		if st.members.size() > 0 and float(state.first_kill_t) < 0.0:
			var first: Dictionary = st.members[0]
			state.first_kill_t = float(state.t) - st_time + float(int(ceil(float(first.health) / FIST_DAMAGE))) * _fist_cycle
		state.done[idx] = true
		if str(st.kind) == "ruin":
			pass # credited when the segment walked into its discovery radius
		elif str(st.kind) == "relay":
			_gain.call(int(st.xp), "relay", float(state.t))
		else:
			var kills := _members_xp(st.members)
			var bonus := int(st.bonus)
			_gain.call(kills, "kill", float(state.t))
			if bonus > 0:
				_gain.call(bonus, "camp", float(state.t))

	var _pick := func(pred: Callable) -> int:
		var best := -1
		var best_d := 1e9
		var p: Vector2 = state.pos
		for i in stations.size():
			if state.done.has(i):
				continue
			var st: Dictionary = stations[i]
			if not pred.call(st):
				continue
			var d: float = p.distance_to(st.pos)
			if d < best_d:
				best_d = d
				best = i
		return best

	# Phase 1: leave the start and earn the first insight point.
	while int(state.xp) < need_insight:
		var idx: int = _pick.call(func(s): return true)
		if idx < 0:
			break
		_take_station.call(idx)
	# Fallback: if the whole map did not reach the first insight, count the remaining ruins.
	if int(state.xp) < need_insight:
		for ri in ruin_stations.size():
			var ridx := int(ruin_stations[ri].idx)
			if state.done.has(ridx):
				continue
			state.done[ridx] = true
			_gain.call(int(ruin_stations[ri].xp), "ruin", float(state.t))
			if int(state.xp) >= need_insight:
				break
	var t_insight: float = state.insight_t

	# Phase 2: first pill — gather the Ninefold Dew herbs and refine at the kiln.
	var herb_nodes: Array = []
	for h in get_nodes_in_group("herb"):
		if not is_instance_valid(h) or h.is_queued_for_deletion():
			continue
		var hid := str(h.get("item_id"))
		herb_nodes.append({"id": hid, "pos": _v2((h as Node3D).global_position), "taken": false})
	var needs := {}
	for inp: Dictionary in dew_recipe.get("inputs", []):
		needs[str(inp.id)] = int(inp.count)
	for _round in 12:
		var want := ""
		for id in needs:
			if int(needs[id]) > 0:
				want = str(id)
				break
		if want == "":
			break
		var best_h := -1
		var best_d := 1e9
		var p: Vector2 = state.pos
		for hi in herb_nodes.size():
			if bool(herb_nodes[hi].taken) or str(herb_nodes[hi].id) != want:
				continue
			var d: float = p.distance_to(herb_nodes[hi].pos)
			if d < best_d:
				best_d = d
				best_h = hi
		if best_h < 0:
			break
		herb_nodes[best_h].taken = true
		needs[want] = int(needs[want]) - 1
		_travel.call(herb_nodes[best_h].pos)
		state.t = float(state.t) + INTERACT
		# a rare herb pickup gives rare_pickup xp only for rare items; herbs are common
		var _unused := rare_xp
	var kiln_pos := Vector2(7.5, 5.0)
	var kiln := herbs_root.get_node_or_null("Kiln") as Node3D if herbs_root else null
	if kiln:
		kiln_pos = _v2(kiln.global_position)
	_travel.call(kiln_pos)
	var refine_time := float(Alchemy.PHASE_TIME) * float(Alchemy.PHASES.size()) + REFINE_OVERHEAD
	state.t = float(state.t) + refine_time
	var t_pill: float = state.t

	# Phase 3: first sealed chest — clear the nearest camp and open its cache.
	var camp_candidates: Array = []
	for i in stations.size():
		if str(stations[i].kind) in ["camp", "dread"] and not(stations[i].cache_pos == Vector2.INF):
			camp_candidates.append(i)
	var best_camp := -1
	var best_camp_cost := 1e9
	for ci in camp_candidates:
		var st: Dictionary = stations[ci]
		var travel: float = state.pos.distance_to(st.pos) * TRAVEL_FACTOR / RUN_SPEED
		var kill: float = 0.0 if state.done.has(ci) else float(st.time)
		var cost: float = travel + kill
		if cost < best_camp_cost:
			best_camp_cost = cost
			best_camp = ci
	if best_camp >= 0:
		if state.done.has(best_camp):
			var st: Dictionary = stations[best_camp]
			_travel.call(st.cache_pos)
			state.t = float(state.t) + INTERACT
		else:
			_take_station.call(best_camp)
	var t_chest: float = state.t

	# Phase 4: first realm breakthrough — gather to the gate xp, then meditate through it.
	var need_break := xp_for_tier(4)
	while int(state.xp) < need_break:
		var idx: int = _pick.call(func(s): return str(s.kind) != "ruin")
		if idx < 0:
			idx = _pick.call(func(s): return true)
		if idx < 0:
			break
		_take_station.call(idx)
	var bt: Dictionary = _prog_data.get("breakthrough", {})
	var strikes := maxi(1, int(bt.get("strikes_base", 3)) + int(bt.get("strikes_per_realm", 1)) * 0)
	var bt_time := float(bt.get("meditate_seconds", 1.6)) + float(bt.get("telegraph_seconds", 1.25)) + float(maxi(0, strikes - 1)) * float(bt.get("strike_interval", 0.85)) + BREAKTHROUGH_TAIL
	var t_break: float = float(state.t) + bt_time if int(state.xp) >= need_break else -1.0

	var src: Dictionary = state.sources
	var ins: Dictionary = state.at_insight
	print("Pacing table (modelled, run speed %.1f m/s, fists %.1f dmg / %.2f s, discover site %d xp within %.1f m, %d xp to insight, %d xp to breakthrough):" % [RUN_SPEED, FIST_DAMAGE, _fist_cycle, discover_xp, discover_radius, need_insight, need_break])
	print("  nearest enemy : %s tier %d hp %.0f at %.1f m -> first kill ~%.1f s" % [nearest_enemy_name, nearest_enemy_tier, nearest_enemy_health, nearest_enemy_dist, nearest_enemy_time])
	print("  first insight : ~%.1f s (xp %d; sources ruin %d, kill %d, relay %d, camp %d)" % [t_insight, need_insight, int(ins.get("ruin", 0)), int(ins.get("kill", 0)), int(ins.get("relay", 0)), int(ins.get("camp", 0))])
	print("  first pill    : ~%.1f s (Ninefold Dew: %s, refine %.1f s)" % [t_pill, str(dew_recipe.get("inputs", [])), refine_time])
	print("  first chest   : ~%.1f s (%s)" % [t_chest, str(stations[best_camp].name) if best_camp >= 0 else "none"])
	print("  breakthrough  : ~%.1f s (xp gate %d, tribulation %.1f s; xp sources ruin %d, kill %d, relay %d, camp %d)" % [t_break, need_break, bt_time, int(src.ruin), int(src.kill), int(src.relay), int(src.camp)])
	print("  first kill in outward tour ~%.1f s" % state.first_kill_t)

	check(t_insight >= 0.0 and t_insight <= TARGET_INSIGHT_S, "pacing: first insight point ~%.1f s (target <= %.0f s)" % [t_insight, TARGET_INSIGHT_S])
	check(t_pill >= 0.0 and t_pill <= TARGET_PILL_S, "pacing: first pill ~%.1f s (target <= %.0f s)" % [t_pill, TARGET_PILL_S])
	check(t_chest >= 0.0 and t_chest <= TARGET_CHEST_S, "pacing: first sealed chest ~%.1f s (target <= %.0f s)" % [t_chest, TARGET_CHEST_S])
	check(int(state.xp) >= need_break and t_break >= 0.0 and t_break <= TARGET_BREAKTHROUGH_S, "pacing: first realm breakthrough ~%.1f s (target <= %.0f s)" % [t_break, TARGET_BREAKTHROUGH_S])
	check(int(state.xp) >= need_break, "pacing: enough cultivation along the outward path to reach the breakthrough gate (%d / %d xp)" % [int(state.xp), need_break])

	# --- objective line -------------------------------------------------------------------
	var line := main.get_node_or_null("ObjectiveLine")
	check(line != null, "ObjectiveLine is installed in the world")
	if line and line.has_method("current_text"):
		var ui_hud := main.get_node_or_null("HUD") as CanvasLayer
		var tracker: Control = ui_hud.get("tracker") as Control if ui_hud else null
		var line_label := line.get("label") as Label
		await frames(8)
		var start_ok: bool = bool(line.call("is_showing")) and int(line.call("current_step")) == 0 and str(line.call("current_text")) != ""
		check(start_ok, "objective line starts visible on its first step: '%s'" % str(line.call("current_text")))
		check(tracker != null and line_label != null and line_label.get_parent() == tracker.get_parent() \
			and is_equal_approx(line_label.offset_left, tracker.offset_left) and is_equal_approx(line_label.offset_right, tracker.offset_right),
			"objective line shares the HUD's top-right tracker column (same root, same anchors) without adding a second column")
		check(tracker != null and not tracker.visible and bool(line.call("is_showing")),
			"the HUD tracker stays hidden with no story job while the first steps show in the corner")
		if tracker != null and line_label != null:
			var lr := line_label.get_global_rect()
			check(lr.position.x >= 0.0 and lr.position.y >= 0.0 and lr.end.x <= 1280.5 and lr.end.y <= 720.5,
				"objective line fits on screen in the tracker corner (%s)" % str(lr))
		# when the story tracker shows, the first steps slide under it instead of duplicating it
		var title_lbl := ui_hud.get("tracker_title") as Label if ui_hud else null
		var step_lbl := ui_hud.get("tracker_step") as Label if ui_hud else null
		if tracker != null:
			if title_lbl and step_lbl:
				title_lbl.text = "◆  A story job"
				step_lbl.text = "Something to do"
			tracker.visible = true
		await frames(8)
		check(bool(line.call("is_showing")) and tracker != null and tracker.visible and line_label != null \
			and line_label.visible and line_label.offset_top > tracker.offset_top,
			"first steps slide under a story job in the same corner without replacing each other (line top %.1f, tracker top %.1f)" % [
				float(line_label.offset_top) if line_label else -1.0, float(tracker.offset_top) if tracker else -1.0])
		if tracker != null:
			tracker.visible = false
		if title_lbl and step_lbl:
			title_lbl.text = ""
			step_lbl.text = ""
		inv.clear()
		vitals.reset()
		prog.reset()
		gs.killed.clear()
		if enc:
			enc.opened_caches.clear()
		await frames(8)
		check(int(line.call("current_step")) == 0 and bool(line.call("is_showing")) and str(line.call("current_text")) != "",
			"fresh run shows step 0 again")
		# step 1: a weapon and a first kill (GameState.killed is what the game fills)
		inv.add("rebar_cudgel", 1)
		gs.killed.append("pacing_test#0")
		await frames(8)
		check(int(line.call("current_step")) >= 1, "objective line advances after first kill (step %d)" % int(line.call("current_step")))
		# step 2: first insight point at stage 2 (100 cultivation)
		prog.add_xp(100 - prog.xp, "test", Vector3.INF)
		await frames(8)
		check(int(line.call("current_step")) >= 2, "objective line advances after first insight point (step %d)" % int(line.call("current_step")))
		# step 3: first pill in the pack
		inv.add("ninefold_dew_pill_crude", 1)
		await frames(8)
		check(int(line.call("current_step")) >= 3, "objective line advances after first pill (step %d)" % int(line.call("current_step")))
		# step 4: first sealed chest opened
		if enc:
			enc.opened_caches.append("camp_ticket_yard")
		await frames(8)
		check(int(line.call("current_step")) >= 4, "objective line advances after first sealed chest (step %d)" % int(line.call("current_step")))
		# step 5: first realm breakthrough
		prog.add_xp(prog.xp_for_tier(4) - prog.xp + 10, "test", Vector3.INF)
		prog.complete_breakthrough()
		await frames(8)
		check(int(line.call("current_step")) >= 5 and not bool(line.call("is_showing")),
			"objective line hides when the first breakthrough is done (step %d, showing %s)" % [int(line.call("current_step")), str(line.call("is_showing"))])
		check(line_label != null and not line_label.visible and tracker != null and not tracker.visible,
			"the tracker corner is empty again once the first steps are done and no story job is active")
		# a reset run brings the line back
		prog.reset()
		inv.clear()
		if enc:
			enc.opened_caches.clear()
		gs.killed.clear()
		await frames(8)
		check(int(line.call("current_step")) == 0 and bool(line.call("is_showing")) and line_label != null and line_label.visible and tracker != null and not tracker.visible,
			"objective line returns on a fresh run")
		# wording: cultivation tone, no sci-fi/apocalypse jargon
		var banned := ["lattice", "signal", "trace", "tier", "reroute", "caps", "relay", "salvage", "camp", "mast"]
		var bad := []
		for t in ObjectiveLine.strings():
			var low := str(t).to_lower()
			for w in banned:
				if low.contains(str(w)):
					bad.append("%s in '%s'" % [w, str(t)])
		check(bad.is_empty(), "objective line wording stays in the cultivation tone %s" % str(bad))
		prog.reset()
		inv.clear()
		gs.killed.clear()

	prog.reset()
	inv.clear()
	vitals.reset()
	gs.killed.clear()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
