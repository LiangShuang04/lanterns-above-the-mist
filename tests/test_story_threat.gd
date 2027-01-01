extends SceneTree
## Story 020 threat reaction tests: villagers stop, face, guard and bark when a living
## alerted/fighting enemy comes within 12 m, and relax after 6 s without a threat.
##   godot --headless --path . --script res://tests/test_story_threat.gd

const DATA_PATH := "res://data/npc_barks.json"
const MAIN_SCENE := "res://scenes/main.tscn"
const NPC_IDS := ["elder_mu", "rival_shu", "herbalist_lin", "trader_an"]

class EnemyStub extends Node3D:
	var health := 10.0
	var state := "chase"

var failures := 0
var main: Node3D
var barks: NpcBarks
var routine: NpcRoutine
var ui: DialogueUI
var player: CharacterBody3D
var terrain: Terrain3D
var npc_by_id := {}
var signal_log: Array = []

func _on_barked(npc_id: String, text: String) -> void:
	signal_log.append([npc_id, text])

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
	create_timer(150.0).timeout.connect(func():
		push_error("story threat test suite timed out")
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

func _run() -> void:
	_data_tests()
	main = load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(90)
	barks = main.get_node_or_null("Story/NpcBarks") as NpcBarks
	routine = main.get_node_or_null("Story/NpcRoutine") as NpcRoutine
	ui = get_first_node_in_group("dialogue_ui") as DialogueUI
	player = main.get_node_or_null("Player") as CharacterBody3D
	terrain = main.get_node_or_null("Terrain") as Terrain3D
	for n in get_nodes_in_group("npc"):
		var npc := n as Npc
		if npc != null:
			npc_by_id[npc.npc_id] = npc
	check(barks != null and routine != null and ui != null and player != null, "world: NpcBarks, NpcRoutine, DialogueUI and Player exist")
	check(npc_by_id.size() == 4, "world: all four story NPCs are present (%d)" % npc_by_id.size())
	var all_have_threat := true
	for id in NPC_IDS:
		var npc := npc_by_id.get(id, null) as Npc
		if npc == null or npc.threat == null or npc.threat.get_parent() != npc:
			all_have_threat = false
	check(all_have_threat, "world: every NPC has an NpcThreat child controller")
	if barks != null and routine != null and ui != null and player != null and npc_by_id.size() == 4 and all_have_threat:
		await _behaviour_tests()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _data_tests() -> void:
	check(is_equal_approx(NpcThreat.THREAT_REACH, 12.0), "threat reach is 12 m (%.1f)" % NpcThreat.THREAT_REACH)
	check(is_equal_approx(NpcThreat.CALM_AFTER, 6.0), "the calm period is 6 s (%.1f)" % NpcThreat.CALM_AFTER)
	var data: Variant = _parse(DATA_PATH)
	check(data is Dictionary, "npc_barks.json is an object")
	if not data is Dictionary:
		return
	var d: Dictionary = data
	check(float(d.get("threat_cooldown", 0.0)) > 0.0, "threat barks have a per-NPC cooldown")
	check(float(d.get("threat_min_gap", -1.0)) >= 0.0, "threat barks have a global min gap")
	var npcs_v: Variant = d.get("npcs", {})
	if not npcs_v is Dictionary:
		check(false, "npcs is an object")
		return
	var npcs: Dictionary = npcs_v
	var seen := {}
	var all_unique := true
	var text_ok := true
	for id in NPC_IDS:
		var entry: Variant = npcs.get(id, null)
		if not entry is Dictionary:
			check(false, "%s has a bark entry" % id)
			continue
		for cat in ["frightened", "relieved"]:
			var arr: Variant = (entry as Dictionary).get(cat, null)
			check(arr is Array and (arr as Array).size() >= 2, "%s.%s has 2+ variants (%d)" % [id, cat, (arr as Array).size() if arr is Array else -1])
			if not arr is Array:
				continue
			for line in (arr as Array):
				if not line is String:
					text_ok = false
					continue
				var s := str(line)
				if s.strip_edges() != s or s == "" or s.length() > 140 or s.find("\n") >= 0:
					text_ok = false
				if seen.has(s):
					all_unique = false
				seen[s] = true
	check(text_ok, "frightened/relieved lines are trimmed non-empty strings within 140 chars")
	check(all_unique, "no frightened/relieved line is repeated across NPCs (%d unique)" % seen.size())

func _teleport_far(npc: Node3D) -> void:
	var pos := npc.global_position + Vector3(25.0, 0.0, 0.0)
	if terrain != null and terrain.data != null:
		pos.y = terrain.data.get_height(Vector3(pos.x, 0.0, pos.z))
	player.global_position = pos
	player.velocity = Vector3.ZERO

func _mesh_low(mi: MeshInstance3D) -> float:
	var aabb := mi.mesh.get_aabb()
	var xf := mi.global_transform
	var low := INF
	for i in 8:
		var y: float = (xf * aabb.get_endpoint(i)).y
		if y < low:
			low = y
	return low

func _foot_low(foot: Node3D) -> float:
	var low := INF
	if foot is MeshInstance3D and (foot as MeshInstance3D).mesh != null:
		low = minf(low, _mesh_low(foot as MeshInstance3D))
	for n in foot.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi != null and mi.mesh != null:
			low = minf(low, _mesh_low(mi))
	return low

func _quat_eq(a: Quaternion, b: Quaternion) -> bool:
	return absf(a.x - b.x) < 0.00001 and absf(a.y - b.y) < 0.00001 and absf(a.z - b.z) < 0.00001 and absf(a.w - b.w) < 0.00001

func _bark_count(npc_id: String, category: String) -> int:
	var n := 0
	for entry in signal_log:
		if str(entry[0]) != npc_id:
			continue
		if str(entry[1]) in barks.lines_for(npc_id, category):
			n += 1
	return n

func _spawn_stub(at: Vector3, state_value: String, health_value := 10.0) -> EnemyStub:
	var stub := EnemyStub.new()
	stub.name = "ThreatTestEnemy"
	stub.state = state_value
	stub.health = health_value
	stub.add_to_group("enemy")
	main.add_child(stub)
	stub.global_position = at
	return stub

func _behaviour_tests() -> void:
	var lin := npc_by_id["herbalist_lin"] as Npc
	var shu := npc_by_id["rival_shu"] as Npc
	barks.auto_enabled = false
	barks.threat_cooldown = 60.0
	barks.reset_timers()
	barks.rng.seed = 20270101
	routine.auto_enabled = false
	_teleport_far(lin)
	for e in get_nodes_in_group("enemy"):
		e.queue_free()
	await frames(3)

	var slots := {}
	for id in NPC_IDS:
		var npc := npc_by_id[id] as Npc
		slots[npc.threat._check_t] = true
	check(slots.size() >= 2, "threat checks are staggered across NPCs (%d distinct offsets)" % slots.size())
	var scans_before := {}
	for id in NPC_IDS:
		scans_before[id] = (npc_by_id[id] as Npc).threat.scan_count
	await frames(60)
	var max_scans := 0
	for id in NPC_IDS:
		max_scans = maxi(max_scans, (npc_by_id[id] as Npc).threat.scan_count - int(scans_before[id]))
	check(max_scans <= 5, "each NPC scans for enemies about every 0.25 s, not every frame (%d scans/s)" % max_scans)
	var t0 := Time.get_ticks_usec()
	for i in 600:
		lin.threat._physics_process(1.0 / 60.0)
	var per_frame := float(Time.get_ticks_usec() - t0) / 600.0 / 1000.0
	check(per_frame <= 0.3, "threat update cost %.4f ms/frame (<= 0.3)" % per_frame)

	var at := lin.global_position + Vector3(7.0, 0.0, 0.0)
	var stub := _spawn_stub(at, "idle", 10.0)
	await frames(45)
	check(not lin.threat.is_guarded() and not lin.is_threatened(), "a calm (idle) enemy within 12 m does not threaten the NPC")

	stub.state = "patrol"
	await frames(45)
	check(not lin.threat.is_guarded(), "a patrolling enemy does not threaten the NPC")

	stub.health = 0.0
	stub.state = "chase"
	await frames(45)
	check(not lin.threat.is_guarded(), "a dead enemy does not threaten the NPC")

	stub.health = 10.0
	stub.state = "chase"
	signal_log.clear()
	barks.barked.connect(_on_barked)
	await frames(45)
	check(lin.threat.is_guarded() and lin.is_threatened(), "an alerted enemy within 12 m makes the NPC guarded")
	await frames(90)
	check(_bark_count("herbalist_lin", "frightened") == 1, "the NPC says one frightened line when threatened (%d)" % _bark_count("herbalist_lin", "frightened"))
	check(barks.last_bark("herbalist_lin") in barks.lines_for("herbalist_lin", "frightened"), "the frightened line comes from herbalist_lin's frightened pool")

	var to_enemy := stub.global_position - lin.global_position
	to_enemy.y = 0.0
	var forward := -lin.global_basis.z
	forward.y = 0.0
	var dot := forward.normalized().dot(to_enemy.normalized())
	check(dot > 0.9, "the NPC faces the threat (dot %.3f)" % dot)
	check(lin.threat.guarded_weight > 0.9, "the guarded pose blends in (weight %.2f)" % lin.threat.guarded_weight)
	check(lin.threat.visual.position.y < -0.05, "the NPC crouches (visual y %.3f)" % lin.threat.visual.position.y)
	var fore_r := lin.threat.parts.get("fore_r") as Node3D
	var fore_base: Vector3 = lin.threat.base_pose.get("fore_r", Vector3.ZERO)
	check(fore_r != null and fore_r.rotation.x > fore_base.x + 0.5, "the NPC raises its forearms in a guarded pose (fore x %.2f)" % (fore_r.rotation.x if fore_r != null else 0.0))
	check(lin.threat.visual.rotation.x > 0.03, "the NPC leans back from the threat (lean %.3f)" % lin.threat.visual.rotation.x)

	var t_guard := Time.get_ticks_usec()
	for i in 120:
		lin.threat._physics_process(1.0 / 60.0)
	var guard_ms := float(Time.get_ticks_usec() - t_guard) / 120.0 / 1000.0
	check(guard_ms <= 0.3, "guarded threat update with leg IK costs %.4f ms/frame (<= 0.3)" % guard_ms)

	var mover = routine._mover_of.get(lin.get_instance_id(), null)
	check(mover != null, "herbalist_lin has a routine mover")
	if mover != null:
		check(not routine._moving_allowed(mover), "the routine refuses to move a threatened NPC")
		mover.walking = true
		mover.target = lin.global_position + Vector3(2.0, 0.0, 0.0)
		var before := lin.global_position
		routine._step(0.1)
		check(lin.global_position.distance_to(before) < 0.001, "a routine step does not move a threatened NPC")
		mover.walking = false

	await frames(180)
	check(lin.threat.is_guarded(), "the NPC stays guarded while the enemy remains alerted")

	stub.state = "idle"
	await frames(330)
	check(lin.threat.is_guarded(), "the NPC stays wary before 6 s without a threat")
	await frames(50)
	check(not lin.threat.is_guarded() and not lin.is_threatened(), "the NPC relaxes after 6 s without a threat")
	check(lin.look != null and not lin.look.turn_locked, "the NPC's look controller is released after relaxing")
	check(_bark_count("herbalist_lin", "relieved") == 1, "the NPC says one relieved line after relaxing (%d)" % _bark_count("herbalist_lin", "relieved"))
	check(barks.last_bark("herbalist_lin") in barks.lines_for("herbalist_lin", "relieved"), "the relieved line comes from herbalist_lin's relieved pool")
	if mover != null:
		check(routine._moving_allowed(mover), "the routine can move the NPC again once it is safe")
	await frames(90)
	check(lin.threat.guarded_weight < 0.05, "the guarded pose eases out after relaxing (weight %.2f)" % lin.threat.guarded_weight)

	stub.state = "chase"
	await frames(45)
	check(lin.threat.is_guarded(), "the NPC guards again when danger returns")
	check(_bark_count("herbalist_lin", "frightened") == 1, "the frightened bark is rate-limited across episodes (%d)" % _bark_count("herbalist_lin", "frightened"))
	lin.threat.calm_after = 0.3
	await frames(2)
	stub.state = "idle"
	await frames(50)
	check(not lin.threat.is_guarded(), "a short calm period relaxes the NPC for the test")
	check(_bark_count("herbalist_lin", "relieved") == 1, "the relieved bark is rate-limited across episodes (%d)" % _bark_count("herbalist_lin", "relieved"))

	barks.barked.disconnect(_on_barked)
	stub.queue_free()
	await frames(3)

	# Every NPC: the guarded crouch bends hips/knees so both soles stay planted, and
	# relaxing restores the exact base pose.
	for id in NPC_IDS:
		var npc := npc_by_id[id] as Npc
		var th: NpcThreat = npc.threat
		th.calm_after = 0.3
		await frames(10)
		var rest_y := {}
		var rest_low := {}
		for side in ["l", "r"]:
			var leg: Dictionary = th._legs.get(side, {})
			var ankle: Vector3 = leg.get("ankle", Vector3.ZERO)
			rest_y[side] = (npc.global_transform * ankle).y
			var foot := leg.get("foot") as Node3D
			rest_low[side] = _foot_low(foot) if foot != null else 0.0
		var stub_n := _spawn_stub(npc.global_position + Vector3(6.0, 0.0, 0.0), "chase", 10.0)
		await frames(45)
		check(th.is_guarded(), "%s: guards when an enemy comes within 12 m" % id)
		check(th.guarded_weight > 0.95, "%s: guarded pose is fully blended (%.2f)" % [id, th.guarded_weight])
		var feet_ok := true
		var soles_ok := true
		var flat_ok := true
		var knees_ok := true
		var worst := 0.0
		var worst_sole := 0.0
		for side in ["l", "r"]:
			var leg: Dictionary = th._legs.get(side, {})
			var foot := leg.get("foot") as Node3D
			var thigh := leg.get("thigh") as Node3D
			if foot == null or thigh == null:
				feet_ok = false
				soles_ok = false
				knees_ok = false
				continue
			var dy: float = absf(foot.global_position.y - float(rest_y[side]))
			worst = maxf(worst, dy)
			if dy > 0.02:
				feet_ok = false
			var sole_dy: float = absf(_foot_low(foot) - float(rest_low[side]))
			worst_sole = maxf(worst_sole, sole_dy)
			if sole_dy > 0.02:
				soles_ok = false
			var rest_local: Basis = leg.get("rest_foot_basis", Basis.IDENTITY)
			var flat_q := (npc.global_basis * rest_local).get_rotation_quaternion()
			var tilt := 2.0 * acos(clampf(absf(foot.global_basis.get_rotation_quaternion().dot(flat_q)), 0.0, 1.0))
			if tilt > 0.05:
				flat_ok = false
			var rest_q: Quaternion = leg.get("rest_thigh", Quaternion.IDENTITY)
			var turn := 2.0 * acos(clampf(absf(thigh.quaternion.dot(rest_q)), 0.0, 1.0))
			if turn < 0.05:
				knees_ok = false
		check(feet_ok, "%s: both ankles stay at ground height while guarded (max offset %.3f m <= 0.02)" % [id, worst])
		check(soles_ok, "%s: both soles stay at ground height while guarded (max sole offset %.3f m <= 0.02)" % [id, worst_sole])
		check(flat_ok, "%s: both feet stay flat on the ground while crouching" % id)
		check(knees_ok, "%s: hips/knees bend to crouch (thighs moved from their rest pose)" % id)
		stub_n.state = "idle"
		await frames(35)
		check(not th.is_guarded(), "%s: relaxes after the calm period" % id)
		await frames(10)
		var exact := true
		for side in ["l", "r"]:
			var leg: Dictionary = th._legs.get(side, {})
			var thigh := leg.get("thigh") as Node3D
			var shin := leg.get("shin") as Node3D
			var foot := leg.get("foot") as Node3D
			if thigh == null or shin == null or foot == null:
				exact = false
				continue
			var rt: Quaternion = leg.get("rest_thigh", Quaternion.IDENTITY)
			var rs: Quaternion = leg.get("rest_shin", Quaternion.IDENTITY)
			var rf: Quaternion = leg.get("rest_foot", Quaternion.IDENTITY)
			if not _quat_eq(thigh.quaternion, rt):
				exact = false
			if not _quat_eq(shin.quaternion, rs):
				exact = false
			if not _quat_eq(foot.quaternion, rf):
				exact = false
		check(exact, "%s: leg joints return exactly to their rest quaternions" % id)
		var vis_ok := absf(th.visual.rotation.x) < 0.000001 and absf(th.visual.position.y - npc.look.idle_bob_y) < 0.0001
		check(vis_ok, "%s: no leftover lean or crouch after relaxing (lean %.6f, y offset %.6f)" % [id, th.visual.rotation.x, th.visual.position.y - npc.look.idle_bob_y])
		var arms_ok := true
		for key in ["arm_r", "arm_l", "fore_r", "fore_l"]:
			var node := th.parts.get(key) as Node3D
			var base: Vector3 = th.base_pose.get(key, Vector3.ZERO)
			if node == null or absf(node.rotation.x - base.x) > 0.06:
				arms_ok = false
		check(arms_ok, "%s: arms/forearms return to the idle base pose (breathing only)" % id)
		stub_n.queue_free()
		await frames(3)
	for id in NPC_IDS:
		(npc_by_id[id] as Npc).threat.calm_after = NpcThreat.CALM_AFTER

	barks.reset_timers()
	barks.rng.seed = 11
	var first := barks.threat_bark(shu, "frightened")
	var second := barks.threat_bark(lin, "frightened")
	check(first != "" and first in barks.lines_for("rival_shu", "frightened"), "threat_bark shows a frightened line for a chosen NPC")
	check(second == "", "the global threat min gap blocks a second danger bark right away")
	barks.reset_timers()
	await frames(3)

	ui.open(lin, lin.data)
	await frames(2)
	check(ui.is_open(), "talking is still possible when the NPC is safe")
	ui.close()
	await frames(2)
	check(not ui.is_open(), "dialogue closes again")
