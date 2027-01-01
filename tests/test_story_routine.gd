extends SceneTree
## Story 006 NPC day routines tests: data/npc_routines.json schema + walking behaviour
## (periods, storm, talk-range/dialogue freeze, unsafe-spot fallback, collision stop).
##   godot --headless --path . --script res://tests/test_story_routine.gd

const DATA_PATH := "res://data/npc_routines.json"
const MAIN_SCENE := "res://scenes/main.tscn"
const NPC_IDS := ["elder_mu", "herbalist_lin", "rival_shu", "trader_an"]
const SPOT_KEYS := ["dawn", "day", "dusk", "night", "storm"]
const HOURS := {"dawn": 6.0, "day": 12.0, "dusk": 18.0, "night": 0.0}
const MAX_OFFSET := 6.0
const SPEED_EXPECT := 1.2
const PHYS_DT := 1.0 / 60.0
const PERF_BUDGET_MS := 0.3

var failures := 0
var main: Node3D
var routine: NpcRoutine
var player: CharacterBody3D
var terrain: Terrain3D
var day_night: DayNight
var weather: Weather
var ui: DialogueUI
var npc_by_id := {}
var temp_bodies: Array[Node] = []
var hour0 := 12.0

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
		await process_frame

func _initialize() -> void:
	call_deferred("_run")
	create_timer(300.0).timeout.connect(func():
		push_error("story routine test suite timed out")
		quit(1)
	)

func _parse(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		check(false, "%s exists" % path)
		return null
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null:
		check(false, "%s parses as JSON" % path)
	return parsed

func _data_tests() -> void:
	var parsed: Variant = _parse(DATA_PATH)
	check(parsed is Dictionary, "npc_routines.json is an object")
	if not parsed is Dictionary:
		return
	var d: Dictionary = parsed
	var speed := float(d.get("walk_speed", 0.0))
	check(speed >= 0.8 and speed <= 1.6, "walk_speed is about 1.2 m/s (%.2f)" % speed)
	var max_off := float(d.get("max_offset", 0.0))
	check(max_off > 0.0 and max_off <= MAX_OFFSET + 0.001, "max_offset is within 6 m (%.2f)" % max_off)
	var npcs_v: Variant = d.get("npcs", null)
	check(npcs_v is Dictionary, "npcs is an object")
	if not npcs_v is Dictionary:
		return
	var npcs: Dictionary = npcs_v
	check(npcs.size() == NPC_IDS.size(), "exactly the four story NPCs have routines (%d)" % npcs.size())
	for id in NPC_IDS:
		check(npcs.has(id), "%s has a routine entry" % id)
		if not npcs.has(id):
			continue
		var entry: Variant = npcs[id]
		check(entry is Dictionary, "%s entry is an object" % id)
		if not entry is Dictionary:
			continue
		var e: Dictionary = entry
		var any_moves := false
		for key in SPOT_KEYS:
			var off_v: Variant = e.get(key, null)
			var ok: bool = off_v is Array and (off_v as Array).size() == 2
			var length := -1.0
			if ok:
				var a: Array = off_v
				ok = (a[0] is float or a[0] is int) and (a[1] is float or a[1] is int)
				if ok:
					length = Vector2(float(a[0]), float(a[1])).length()
					ok = is_finite(length) and length <= MAX_OFFSET + 0.001
					if length > 0.01:
						any_moves = true
			check(ok, "%s.%s is an offset within %d m (length %.2f)" % [id, key, int(MAX_OFFSET), length])
		check(any_moves, "%s moves away from home in at least one period" % id)

func _run() -> void:
	_data_tests()
	await _ref_backoff_test()
	Game.inventory().clear()
	Game.vitals().reset()
	main = load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(90)
	var story := main.get_node_or_null("Story") as Story
	routine = main.get_node_or_null("Story/NpcRoutine") as NpcRoutine
	ui = get_first_node_in_group("dialogue_ui") as DialogueUI
	player = main.get_node_or_null("Player") as CharacterBody3D
	terrain = main.get_node_or_null("Terrain") as Terrain3D
	day_night = root.find_child("DayNight", true, false) as DayNight
	weather = root.find_child("Weather", true, false) as Weather
	for n in get_nodes_in_group("npc"):
		if n is Npc and str(n.get("npc_id")) in NPC_IDS:
			npc_by_id[str(n.get("npc_id"))] = n
	check(story != null and routine != null, "world: Story has an NpcRoutine child")
	check(ui != null and player != null and terrain != null and day_night != null and weather != null, "world: player, terrain, DayNight, Weather and DialogueUI exist")
	check(npc_by_id.size() == 4, "world: all four story NPCs are present (%d)" % npc_by_id.size())
	if routine != null and player != null and terrain != null and day_night != null and weather != null and ui != null and npc_by_id.size() == 4:
		hour0 = day_night.hour
		await _spot_tests()
		await _behaviour_tests()
		await _walk_tests()
		await _walk_perf_test()
		await _perf_test()
		_cleanup_temp()
		day_night.set_hour(hour0)
		weather.force_state("clear")
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _ref_backoff_test() -> void:
	var r := NpcRoutine.new()
	r.name = "RefBackoffRoutine"
	root.add_child(r)
	r.set_physics_process(false)
	var dt := PHYS_DT
	var total := 420
	var search_times: Array[float] = []
	var last_count := int(r.ref_searches)
	var start_count := last_count
	for i in total:
		r._physics_process(dt)
		if int(r.ref_searches) != last_count:
			last_count = int(r.ref_searches)
			search_times.append(float(i + 1) * dt)
	var searches := last_count - start_count
	check(start_count >= 1, "refs AC-3: a missing ref triggers a tree search on install (%d)" % start_count)
	check(search_times.size() >= 4, "refs AC-3: missing refs are retried (%d retries in 7 s)" % search_times.size())
	if search_times.size() >= 5:
		var first_gap: float = search_times[0]
		check(absf(first_gap - NpcRoutine.REF_SEARCH_START) <= 0.06, "refs AC-3: first missing-ref retry after ~0.25 s (%.3f s)" % first_gap)
		var gaps: Array[float] = []
		for i in range(1, search_times.size()):
			gaps.append(search_times[i] - search_times[i - 1])
		var max_gap: float = gaps.max()
		check(max_gap <= NpcRoutine.REF_SEARCH_MAX + 0.06 and max_gap >= 1.8, "refs AC-3: retry interval backs off to 2 s (max gap %.2f s)" % max_gap)
		check(gaps[-1] >= 1.8, "refs AC-3: retries settle at the 2 s cap (last gap %.2f s)" % gaps[-1])
	check(searches <= 9, "refs AC-3: missing refs do not search every 0.25 s forever (%d searches in 7 s, %d poll ticks)" % [searches, int(total * dt / NpcRoutine.POLL_EVERY)])
	r.queue_free()
	await frames(2)

func _body_rid(id: String) -> RID:
	var npc := npc_by_id.get(id) as Node3D
	if npc == null:
		return RID()
	var body := npc.get_node_or_null("Body") as CollisionObject3D
	return body.get_rid() if body != null else RID()

func _spot_tests() -> void:
	var homes_ok := true
	for id in NPC_IDS:
		var home := routine.home_position(id)
		var npc := npc_by_id.get(id) as Node3D
		check(home != Vector3.ZERO and absf(home.y - terrain.data.get_height(home)) < 0.25, "%s home sits on the terrain (y=%.2f)" % [id, home.y])
		if npc != null and home.distance_to(npc.global_position) > MAX_OFFSET + 0.5:
			homes_ok = false
		for key in SPOT_KEYS:
			var off := routine.offset_for(id, key)
			var spot := home + Vector3(off.x, 0.0, off.y)
			spot.y = terrain.data.get_height(spot)
			var spot_ok := routine.evaluate_spot(home, off, _body_rid(id))
			check(spot_ok, "%s.%s runtime spot is clear and on gentle ground (offset %.1f, %.1f)" % [id, key, off.x, off.y])
			if spot_ok:
				check(routine.evaluate_route(home, spot, _body_rid(id)) and routine.evaluate_route(spot, home, _body_rid(id)), "%s.%s route home<->spot is clear ahead" % [id, key])
	check(homes_ok, "every NPC stays within 6 m of its home spawn")
	# Unsafe spots are rejected: out of range, far outside the map, and without terrain.
	var mu_home := routine.home_position("elder_mu")
	check(not routine.evaluate_spot(mu_home, Vector2(MAX_OFFSET + 1.0, 0.0), _body_rid("elder_mu")), "an offset beyond 6 m is rejected")
	check(not routine.evaluate_spot(mu_home, Vector2(999.0, 0.0), _body_rid("elder_mu")), "an offset outside the map is rejected")
	var bare := NpcRoutine.new()
	check(not bare.evaluate_spot(mu_home, Vector2(1.0, 0.0)), "without terrain height data a spot is rejected (stay home)")
	bare.free()
	# A wall or prop on a spot or across the route makes it invalid.
	var night_off := routine.offset_for("herbalist_lin", "night")
	var lin_home := routine.home_position("herbalist_lin")
	var lin_spot := lin_home + Vector3(night_off.x, 0.0, night_off.y)
	var wall := _spawn_box(lin_spot + Vector3.UP * 1.0, Vector3(1.8, 2.0, 1.8))
	check(not routine.evaluate_spot(lin_home, night_off, _body_rid("herbalist_lin")), "a spot overlapping a wall/prop is rejected")
	check(not routine.evaluate_route(lin_home, lin_spot, _body_rid("herbalist_lin")), "a route through a wall/prop is rejected")
	_free_temp(wall)

func _spawn_box(at: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "RoutineTestBox"
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	body.position = at
	current_scene.add_child(body)
	temp_bodies.append(body)
	return body

func _free_temp(node: Node) -> void:
	if node != null and is_instance_valid(node):
		temp_bodies.erase(node)
		node.queue_free()

func _cleanup_temp() -> void:
	for b in temp_bodies:
		if is_instance_valid(b):
			b.queue_free()
	temp_bodies.clear()

func _put_player_far() -> void:
	var best := Vector2(-50.0, 50.0)
	var best_d := -1.0
	for c in [Vector2(-50.0, 50.0), Vector2(50.0, 50.0), Vector2(50.0, -50.0), Vector2(-50.0, -50.0), Vector2(0.0, 50.0), Vector2(0.0, -50.0)]:
		var min_d := 999.0
		for id in NPC_IDS:
			var h := routine.home_position(id)
			min_d = minf(min_d, Vector2(h.x, h.z).distance_to(c))
		if min_d > best_d:
			best_d = min_d
			best = c
	var gy := terrain.data.get_height(Vector3(best.x, 0.0, best.y))
	player.global_position = Vector3(best.x, gy + 0.15, best.y)
	if "velocity" in player:
		player.velocity = Vector3.ZERO

func _wait_target(id: String, key: String, max_frames := 40) -> bool:
	for i in max_frames:
		if routine.target_key(id) == key:
			return true
		await frames(1)
	return routine.target_key(id) == key

func _wait_arrived(id: String, key: String, max_frames := 800) -> bool:
	for i in max_frames:
		if not routine.is_walking(id) and routine.current_spot(id) == key:
			return true
		await frames(1)
	return not routine.is_walking(id) and routine.current_spot(id) == key

func _goto(id: String, key: String) -> bool:
	weather.force_state("clear")
	day_night.set_hour(float(HOURS[key]))
	if not await _wait_target(id, key):
		return false
	return await _wait_arrived(id, key)

func _behaviour_tests() -> void:
	_put_player_far()
	await frames(5)
	weather.force_state("clear")
	day_night.set_hour(float(HOURS["night"]))
	check(await _wait_target("elder_mu", "night"), "elder_mu targets its night spot when the period turns to night")
	# Walk from wherever it is to the night spot: steady speed, ground-hugging, facing travel.
	var mu := npc_by_id["elder_mu"] as Node3D
	var start := mu.global_position
	var target := routine.target_position("elder_mu")
	var home := routine.home_position("elder_mu")
	var night_off := routine.offset_for("elder_mu", "night")
	check(Vector2(target.x - home.x, target.z - home.z).distance_to(night_off) < 0.05, "elder_mu night target is home + its night offset")
	check(start.distance_to(target) > 0.5, "elder_mu has somewhere to walk to (%.2f m)" % start.distance_to(target))
	var prev := start
	var travelled := 0.0
	var max_step := 0.0
	var max_ground_err := 0.0
	var facing_dot := -2.0
	var used_frames := 0
	for i in 800:
		await frames(1)
		var pos := mu.global_position
		var step := pos.distance_to(prev)
		travelled += step
		max_step = maxf(max_step, step)
		max_ground_err = maxf(max_ground_err, absf(pos.y - terrain.data.get_height(pos)))
		prev = pos
		used_frames = i + 1
		if i == 20:
			var d := target - pos
			d.y = 0.0
			if d.length() > 0.05:
				var fwd := -mu.global_transform.basis.z
				fwd.y = 0.0
				facing_dot = fwd.normalized().dot(d.normalized())
		if not routine.is_walking("elder_mu") and routine.current_spot("elder_mu") == "night":
			break
	check(travelled > 0.5, "elder_mu walks to its night spot (travelled %.2f m)" % travelled)
	check(routine.current_spot("elder_mu") == "night" and not routine.is_walking("elder_mu"), "elder_mu arrives at the night spot")
	check(mu.global_position.distance_to(target) < 0.08, "elder_mu's arrived position matches the spot (%.3f m off)" % mu.global_position.distance_to(target))
	check(absf(mu.global_position.y - terrain.data.get_height(mu.global_position)) < 0.1, "elder_mu stays on the ground (y=%.2f)" % mu.global_position.y)
	check(max_ground_err < 0.12, "elder_mu follows the ground height while walking (max error %.3f m)" % max_ground_err)
	var avg_step := travelled / float(maxi(used_frames, 1))
	check(max_step <= 0.15, "elder_mu never teleports (max step %.3f m per awaited frame, target %.2f m away)" % [max_step, start.distance_to(target)])
	check(absf(avg_step - SPEED_EXPECT * PHYS_DT) <= SPEED_EXPECT * PHYS_DT * 0.35, "elder_mu walks at about 1.2 m/s (%.2f m/s)" % (avg_step / PHYS_DT))
	check(facing_dot > 0.85, "elder_mu faces the way it walks (dot %.2f)" % facing_dot)

	# Never move while the player is within talk range; resume after leaving.
	_put_player_far()
	await frames(3)
	var pos_at_entry := mu.global_position
	var near := Vector3(pos_at_entry.x + Npc.TALK_REACH * 0.5, terrain.data.get_height(pos_at_entry) + 0.3, pos_at_entry.z)
	player.global_position = near
	if "velocity" in player:
		player.velocity = Vector3.ZERO
	await frames(3)
	day_night.set_hour(float(HOURS["day"]))
	check(await _wait_target("elder_mu", "day"), "elder_mu re-targets its day spot")
	await frames(25)
	check(mu.global_position.distance_to(pos_at_entry) < 0.02, "elder_mu does not move while the player is in talk range (drift %.3f m)" % mu.global_position.distance_to(pos_at_entry))
	_put_player_far()
	var moved_after := false
	for i in 60:
		await frames(1)
		if mu.global_position.distance_to(pos_at_entry) > 0.05:
			moved_after = true
			break
	check(moved_after, "elder_mu walks on once the player leaves talk range")
	check(await _wait_arrived("elder_mu", "day"), "elder_mu arrives at the day spot")

	# Freeze during dialogue, resume after closing it.
	var shu := npc_by_id["rival_shu"] as Node3D
	_put_player_far()
	await frames(3)
	check(await _goto("rival_shu", "night"), "rival_shu reaches its night spot")
	day_night.set_hour(float(HOURS["day"]))
	check(await _wait_target("rival_shu", "day"), "rival_shu re-targets its day spot")
	var shu_moving := false
	for i in 40:
		await frames(1)
		if routine.is_walking("rival_shu"):
			shu_moving = true
			break
	check(shu_moving, "rival_shu starts walking toward the day spot")
	ui.open(shu, shu.data)
	check(ui.is_open(), "dialogue is open")
	var pos_dialogue := shu.global_position
	await frames(25)
	check(shu.global_position.distance_to(pos_dialogue) < 0.02, "rival_shu does not move while dialogue is open (drift %.3f m)" % shu.global_position.distance_to(pos_dialogue))
	ui.close()
	check(not ui.is_open(), "dialogue is closed")
	var moved_after_dialogue := false
	for i in 60:
		await frames(1)
		if shu.global_position.distance_to(pos_dialogue) > 0.05:
			moved_after_dialogue = true
			break
	check(moved_after_dialogue, "rival_shu walks on once dialogue closes")
	check(await _wait_arrived("rival_shu", "day"), "rival_shu arrives at the day spot")

	# Storm sends them under cover; clearing weather returns to the period spot.
	_put_player_far()
	await frames(3)
	day_night.set_hour(float(HOURS["day"]))
	weather.force_state("storm")
	await frames(3)
	check(await _wait_target("herbalist_lin", "storm"), "herbalist_lin seeks storm cover when a storm hits")
	check(await _wait_arrived("herbalist_lin", "storm"), "herbalist_lin reaches the storm spot")
	var lin := npc_by_id["herbalist_lin"] as Node3D
	var lin_home := routine.home_position("herbalist_lin")
	var storm_off := routine.offset_for("herbalist_lin", "storm")
	var storm_target := routine.target_position("herbalist_lin")
	check(Vector2(storm_target.x - lin_home.x, storm_target.z - lin_home.z).distance_to(storm_off) < 0.05, "storm target is home + the storm offset")
	check(lin.global_position.distance_to(storm_target) < 0.08, "herbalist_lin stands at the storm cover")
	weather.force_state("clear")
	await frames(3)
	check(await _wait_target("herbalist_lin", "day"), "herbalist_lin returns to its day spot when the storm clears")
	check(await _wait_arrived("herbalist_lin", "day"), "herbalist_lin reaches the day spot after the storm")

	# A spot blocked by a wall falls back to home (never inside or through it).
	_put_player_far()
	await frames(3)
	check(await _goto("trader_an", "day"), "trader_an reaches its day spot")
	var an := npc_by_id["trader_an"] as Node3D
	var an_home := routine.home_position("trader_an")
	var an_storm_off := routine.offset_for("trader_an", "storm")
	var an_storm_spot := an_home + Vector3(an_storm_off.x, terrain.data.get_height(Vector3(an_home.x + an_storm_off.x, 0.0, an_home.z + an_storm_off.y)), an_storm_off.y)
	var storm_wall := _spawn_box(an_storm_spot + Vector3.UP * 1.0, Vector3(1.8, 2.0, 1.8))
	await frames(2)
	weather.force_state("storm")
	await frames(3)
	check(await _wait_target("trader_an", "storm"), "trader_an targets storm cover when the storm hits")
	await frames(25)
	var an_target := routine.target_position("trader_an")
	check(Vector2(an_target.x - an_home.x, an_target.z - an_home.z).length() < 0.06, "a blocked storm spot falls back to home (target %.2f m from home)" % Vector2(an_target.x - an_home.x, an_target.z - an_home.z).length())
	check(await _wait_arrived("trader_an", "home"), "trader_an goes home when the storm spot is blocked")
	check(an.global_position.distance_to(an_home) < 0.08, "trader_an stands at home")
	check(not an_storm_wall_overlaps(an, storm_wall), "trader_an never overlaps the wall on the blocked spot")
	_free_temp(storm_wall)
	weather.force_state("clear")
	await frames(2)

	# An obstacle appearing mid-walk stops the NPC; it does not slide through it.
	day_night.set_hour(float(HOURS["night"]))
	check(await _wait_target("trader_an", "night"), "trader_an re-targets its night spot")
	var an_walking := false
	for i in 40:
		await frames(1)
		if routine.is_walking("trader_an"):
			an_walking = true
			break
	check(an_walking, "trader_an starts walking toward the night spot")
	for i in 60:
		await frames(1)
		if an.global_position.distance_to(an_home) > 0.25:
			break
	var ahead_dir := routine.target_position("trader_an") - an.global_position
	ahead_dir.y = 0.0
	if ahead_dir.length() > 0.1:
		ahead_dir = ahead_dir.normalized()
		var obstacle_at := an.global_position + ahead_dir * 1.3
		obstacle_at.y = terrain.data.get_height(obstacle_at) + 1.0
		var blocker := _spawn_box(obstacle_at, Vector3(1.8, 2.0, 1.8))
		var stopped_ok := false
		for i in 40:
			await frames(1)
			if not routine.is_walking("trader_an"):
				stopped_ok = true
				break
		check(stopped_ok, "trader_an stops when a collider blocks its path")
		var stopped_at := an.global_position
		await frames(25)
		check(an.global_position.distance_to(stopped_at) < 0.02, "trader_an does not slide into the new collider (drift %.3f m)" % an.global_position.distance_to(stopped_at))
		var xz_gap := Vector2(an.global_position.x - obstacle_at.x, an.global_position.z - obstacle_at.z).length()
		check(xz_gap >= 0.8 + 0.3, "trader_an keeps its body clear of the collider (gap %.2f m)" % (xz_gap - 0.9))
		_free_temp(blocker)
		await frames(2)
		day_night.set_hour(float(HOURS["day"]))
		check(await _wait_target("trader_an", "day"), "trader_an re-targets after the obstacle clears")
		var resumed := false
		for i in 60:
			await frames(1)
			if an.global_position.distance_to(stopped_at) > 0.05:
				resumed = true
				break
		check(resumed, "trader_an walks on after the obstacle is removed")
	else:
		check(false, "trader_an had a walk direction for the collision test")

func _sample_walk(npc: Npc, key: String, speed: float, settle: int) -> Dictionary:
	var out := {"ok": false}
	var walk_ctrl := npc.walk as NpcWalk
	if walk_ctrl == null:
		return out
	var id := npc.npc_id
	routine.walk_speed = speed
	weather.force_state("clear")
	day_night.set_hour(float(HOURS[key]))
	if not await _wait_target(id, key):
		return out
	var started := false
	for i in 40:
		await frames(1)
		if routine.is_walking(id):
			started = true
			break
	if not started:
		return out
	var feet := {"l": npc.find_child("foot_l", true, false) as Node3D, "r": npc.find_child("foot_r", true, false) as Node3D}
	var thigh_l := npc.find_child("thigh_l", true, false) as Node3D
	var arm_l := npc.find_child("arm_l", true, false) as Node3D
	var arm_r := npc.find_child("arm_r", true, false) as Node3D
	if feet["l"] == null or feet["r"] == null or thigh_l == null or arm_l == null or arm_r == null:
		return out
	var base_arm_l: Vector3 = walk_ctrl.base_pose.get("arm_l", Vector3.ZERO)
	var stance_start := {"l": Vector3.ZERO, "r": Vector3.ZERO}
	var was_stance := {"l": false, "r": false}
	var max_slide := {"l": 0.0, "r": 0.0}
	var stance_frames := {"l": 0, "r": 0}
	var step_entries := {"l": 0, "r": 0}
	var thigh_min := 99.0
	var thigh_max := -99.0
	var arm_l_min := 99.0
	var arm_l_max := -99.0
	var arm_r_min := 99.0
	var arm_r_max := -99.0
	var opposite_ok := 0
	var opposite_total := 0
	var prev_phase := walk_ctrl.phase
	var prev_pos := npc.global_position
	var dist_total := 0.0
	var cycles_total := 0.0
	var walk_frames := 0
	var samples := 0
	var max_frames := 900
	for i in max_frames:
		await frames(1)
		var pos := npc.global_position
		var moved := Vector2(pos.x - prev_pos.x, pos.z - prev_pos.z).length()
		prev_pos = pos
		if moved > 0.0001 and moved < 0.2:
			dist_total += moved
			cycles_total += fposmod(walk_ctrl.phase - prev_phase, 1.0)
			walk_frames += 1
		prev_phase = walk_ctrl.phase
		var still_walking := routine.is_walking(id)
		if not still_walking:
			break
		if i < settle:
			continue
		if walk_ctrl.weight < 0.999:
			continue
		samples += 1
		for side in ["l", "r"]:
			var foot: Node3D = feet[side]
			var fp := foot.global_position
			if walk_ctrl.is_stance(side):
				stance_frames[side] += 1
				if not was_stance[side]:
					stance_start[side] = fp
					step_entries[side] += 1
				else:
					var slide := Vector2(fp.x - stance_start[side].x, fp.z - stance_start[side].z).length()
					max_slide[side] = maxf(max_slide[side], slide)
			was_stance[side] = walk_ctrl.is_stance(side)
		var th := thigh_l.rotation.x
		thigh_min = minf(thigh_min, th)
		thigh_max = maxf(thigh_max, th)
		var la := arm_l.rotation.x
		var ra := arm_r.rotation.x
		arm_l_min = minf(arm_l_min, la)
		arm_l_max = maxf(arm_l_max, la)
		arm_r_min = minf(arm_r_min, ra)
		arm_r_max = maxf(arm_r_max, ra)
		if absf(float(walk_ctrl.forward_offset["l"])) > 0.2:
			opposite_total += 1
			var leg_forward: bool = float(walk_ctrl.forward_offset["l"]) > 0.0
			var arm_back: bool = la < base_arm_l.x
			if leg_forward == arm_back:
				opposite_ok += 1
	await _wait_arrived(id, key)
	out.ok = true
	out.samples = samples
	out.slide_l = float(max_slide["l"])
	out.slide_r = float(max_slide["r"])
	out.stance_l = int(stance_frames["l"])
	out.stance_r = int(stance_frames["r"])
	out.steps = int(step_entries["l"]) + int(step_entries["r"])
	out.thigh_range = thigh_max - thigh_min
	out.arm_l_range = arm_l_max - arm_l_min
	out.arm_r_range = arm_r_max - arm_r_min
	out.opposite_ok = opposite_ok
	out.opposite_total = opposite_total
	out.dist = dist_total
	out.cycles = cycles_total
	out.walk_frames = walk_frames
	out.mean_speed = dist_total / maxf(float(walk_frames) * PHYS_DT, 0.0001)
	out.cadence = cycles_total / maxf(float(walk_frames) * PHYS_DT, 0.0001)
	out.cycle_distance = dist_total / maxf(cycles_total, 0.0001)
	out.speed = speed
	return out

func _walk_tests() -> void:
	_put_player_far()
	await frames(3)
	weather.force_state("clear")
	var mu := npc_by_id["elder_mu"] as Npc
	var walk_ctrl := mu.walk as NpcWalk
	check(walk_ctrl != null, "walk: elder_mu has an NpcWalk controller")
	if walk_ctrl == null:
		return
	var old_speed := routine.walk_speed
	day_night.set_hour(float(HOURS["day"]))
	check(await _wait_target("elder_mu", "day"), "walk: elder_mu targets home for the day")
	check(await _wait_arrived("elder_mu", "day"), "walk: elder_mu stands at home before the walk test")
	await frames(20)
	var fast: Dictionary = await _sample_walk(mu, "night", SPEED_EXPECT, 25)
	check(bool(fast.get("ok", false)), "walk: elder_mu walks to its night spot")
	if not bool(fast.get("ok", false)):
		routine.walk_speed = old_speed
		return
	var fast_samples := int(fast.samples)
	check(fast_samples > 20, "walk AC-1: sampled %d fully-blended walking frames at %.1f m/s" % [fast_samples, SPEED_EXPECT])
	check(int(fast.stance_l) > 10 and int(fast.stance_r) > 10 and int(fast.steps) >= 2, "walk AC-1: both legs spend time planted and take steps (%d/%d frames, %d steps)" % [int(fast.stance_l), int(fast.stance_r), int(fast.steps)])
	check(float(fast.slide_l) <= 0.05 and float(fast.slide_r) <= 0.05, "walk AC-1: planted feet slide <= 5 cm per step at 1.2 m/s (L %.3f m, R %.3f m)" % [float(fast.slide_l), float(fast.slide_r)])
	check(float(fast.thigh_range) > 0.25, "walk AC-1: thighs swing while walking (range %.2f rad)" % float(fast.thigh_range))
	check(float(fast.arm_l_range) > 0.25 and float(fast.arm_r_range) > 0.25, "walk AC-1: arms swing while walking (L %.2f, R %.2f rad)" % [float(fast.arm_l_range), float(fast.arm_r_range)])
	check(int(fast.opposite_total) > 5 and int(fast.opposite_ok) * 10 >= int(fast.opposite_total) * 9, "walk AC-1: arms swing opposite the legs (%d/%d samples)" % [int(fast.opposite_ok), int(fast.opposite_total)])
	check(absf(float(fast.cycle_distance) - NpcWalk.CYCLE_DISTANCE) <= NpcWalk.CYCLE_DISTANCE * 0.05, "walk AC-1: stride/cadence follow the distance actually travelled (cycle %.2f m, stride %.2f m)" % [float(fast.cycle_distance), float(fast.cycle_distance) * 0.5])
	check(absf(float(fast.cycles) - float(fast.dist) / NpcWalk.CYCLE_DISTANCE) <= 0.08, "walk AC-1: phase advances at speed/stride (%.2f cycles over %.2f m at %.2f m/s)" % [float(fast.cycles), float(fast.dist), float(fast.mean_speed)])
	var slow_speed := SPEED_EXPECT * 0.5
	var slow: Dictionary = await _sample_walk(mu, "day", slow_speed, 25)
	check(bool(slow.get("ok", false)), "walk: elder_mu walks back to its day spot at half speed")
	if bool(slow.get("ok", false)):
		check(float(slow.slide_l) <= 0.05 and float(slow.slide_r) <= 0.05, "walk AC-1: planted feet still slide <= 5 cm at %.1f m/s (L %.3f m, R %.3f m)" % [slow_speed, float(slow.slide_l), float(slow.slide_r)])
		check(absf(float(slow.cycle_distance) - NpcWalk.CYCLE_DISTANCE) <= NpcWalk.CYCLE_DISTANCE * 0.05, "walk AC-1: stride and cadence stay matched to the slower speed (cycle %.2f m)" % float(slow.cycle_distance))
		var slow_mean := float(slow.dist) / maxf(float(slow.walk_frames) * PHYS_DT, 0.0001)
		var fast_mean := float(fast.dist) / maxf(float(fast.walk_frames) * PHYS_DT, 0.0001)
		check(slow_mean < fast_mean, "walk AC-1: half walk speed is slower than full speed (%.2f vs %.2f m/s)" % [slow_mean, fast_mean])
	routine.walk_speed = old_speed
	weather.force_state("clear")
	day_night.set_hour(float(HOURS["day"]))

func _walk_perf_test() -> void:
	var holder := Node3D.new()
	holder.name = "WalkPerfHolder"
	root.add_child(holder)
	var walkers: Array[Npc] = []
	for i in 4:
		var n := Npc.new()
		n.setup({"npc": "walk_perf_%d" % i, "name": "Walker"})
		holder.add_child(n)
		n.set_process(false)
		n.global_position = Vector3(-40.0 + float(i) * 2.5, 0.0, -40.0)
		walkers.append(n)
	await frames(2)
	var speed := 1.2
	for i in 60:
		for n in walkers:
			n.global_position += -n.global_basis.z * speed * PHYS_DT
			(n.walk as NpcWalk).update(PHYS_DT)
	var calls := 300
	var t0 := Time.get_ticks_usec()
	for i in calls:
		for n in walkers:
			n.global_position += -n.global_basis.z * speed * PHYS_DT
			(n.walk as NpcWalk).update(PHYS_DT)
	var us := float(Time.get_ticks_usec() - t0) / float(calls)
	var weight_ok := true
	for n in walkers:
		if (n.walk as NpcWalk).weight < 0.99:
			weight_ok = false
	check(weight_ok, "walk AC-4: all 4 perf walkers are fully blended")
	check(us / 1000.0 <= PERF_BUDGET_MS, "walk AC-4: 4 walkers cost %.3f ms/frame (budget +%.1f ms)" % [us / 1000.0, PERF_BUDGET_MS])
	holder.queue_free()
	await frames(2)

func an_storm_wall_overlaps(npc: Node3D, wall: Node3D) -> bool:
	if npc == null or wall == null:
		return false
	var d := npc.global_position - wall.global_position
	return Vector2(d.x, d.z).length() < 0.9

func _perf_test() -> void:
	_put_player_far()
	await frames(3)
	var old_speed := routine.walk_speed
	routine.walk_speed = 0.01
	weather.force_state("clear")
	day_night.set_hour(float(HOURS["night"]))
	await frames(20)
	var walking := 0
	for id in NPC_IDS:
		if routine.is_walking(id):
			walking += 1
	var calls := 300
	var t0 := Time.get_ticks_usec()
	for i in calls:
		routine._physics_process(PHYS_DT)
	var us := float(Time.get_ticks_usec() - t0) / float(calls)
	routine.walk_speed = old_speed
	check(us / 1000.0 < PERF_BUDGET_MS, "routine physics cost %.3f ms/frame with %d NPC(s) walking (budget +%.1f ms)" % [us / 1000.0, walking, PERF_BUDGET_MS])
