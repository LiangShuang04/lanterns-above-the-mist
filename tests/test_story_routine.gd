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
		await _perf_test()
		_cleanup_temp()
		day_night.set_hour(hour0)
		weather.force_state("clear")
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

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
