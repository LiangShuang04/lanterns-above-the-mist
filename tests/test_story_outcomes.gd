extends SceneTree
## Story 017 tests: real outcome models, terrain seating, distance-faded name labels,
## dialogue invulnerability and rival outcome marks.
##   godot --headless --path . --script res://tests/test_story_outcomes.gd

const MAIN_SCENE := "res://scenes/main.tscn"
const TEST_DIALOGUE := "res://data/dialogue_test.json"
const OUTCOME_FLAGS := {
	"outcome_weir_beasts": "beast_cairn",
	"outcome_weir_cleared": "weir_lamp",
	"outcome_mint_harvest": "mint_basket",
	"outcome_mint_spare": "mint_patch",
	"outcome_wicks_lit": "wick_lit",
	"outcome_wicks_rest": "wick_rest",
}
const RIVAL_MARKS := {
	"pei_hanlu_spared": "rival_spared",
	"pei_hanlu_token_taken": "rival_token",
}
const FLAG_SPARED := "pei_hanlu_spared"
const FLAG_TOKEN := "pei_hanlu_token_taken"
const SEAT_LIMIT := 0.03
const LABEL_NEAR := 3.0
const LABEL_MID := 3.6
const LABEL_FAR := 4.6

class StubPei extends Node3D:
	signal duel_started(enemy)
	signal duel_yielded(enemy)
	var enemy_id := "pei_hanlu"
	var spawn_uid := "planned_pei_hanlu#0"
	var duel_state := "yielded"
	func _ready() -> void:
		if not is_in_group("enemy"):
			add_to_group("enemy")
	func is_waiting() -> bool:
		return duel_state == "waiting"
	func is_fighting() -> bool:
		return duel_state == "fighting"
	func is_yielded() -> bool:
		return duel_state == "yielded"
	func challenge_radius() -> float:
		return 4.5
	func start_duel() -> void:
		duel_state = "fighting"
		duel_started.emit(self)

var failures := 0
var main: Node3D
var story: Story
var rival: Rival
var ui: DialogueUI
var player: CharacterBody3D
var terrain: Terrain3D
var outcomes: QuestOutcomes
var gs: Node
var qs: Variant

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _initialize() -> void:
	call_deferred("_run")
	create_timer(300.0).timeout.connect(func():
		push_error("story outcomes test suite timed out")
		quit(1)
	)

func _sample_slope(x: float, z: float) -> float:
	return 0.35 * x - 0.22 * z + 3.0

func _clear_flag(flag: String) -> void:
	if qs != null and qs.get("read_notes") is Array:
		var rn: Array = qs.get("read_notes")
		rn.erase(flag)
	if outcomes != null:
		outcomes.refresh()

func _set_flag(flag: String) -> void:
	if gs != null and gs.has_method("read_note"):
		gs.call("read_note", flag)
	if outcomes != null:
		outcomes.refresh()

func _mesh_override_count(root: Node) -> int:
	var n := 0
	for raw in root.find_children("*", "MeshInstance3D", true, false):
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			if mi.get_surface_override_material(s) != null:
				n += 1
	return n

func _flame_ok(root: Node) -> bool:
	var found := false
	for raw in root.find_children("*", "MeshInstance3D", true, false):
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if src == null or src.resource_name.to_lower().find("flame") < 0:
				continue
			found = true
			var over := mi.get_surface_override_material(s) as BaseMaterial3D
			if over == null:
				return false
			if over.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
				return false
			if over.albedo_color.a >= 0.95:
				return false
	return found

func _run() -> void:
	main = load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(60)
	gs = Game.state()
	qs = gs.get("quests") if gs != null else null
	story = main.get_node_or_null("Story") as Story
	rival = main.get_node_or_null("Story/Rival") as Rival
	ui = get_first_node_in_group("dialogue_ui") as DialogueUI
	player = main.get_node_or_null("Player") as CharacterBody3D
	terrain = main.get_node_or_null("Terrain") as Terrain3D
	outcomes = main.get_node_or_null("Story/QuestOutcomes") as QuestOutcomes
	check(story != null and rival != null and ui != null and player != null and terrain != null and outcomes != null and qs != null,
		"world has Story, Rival, QuestOutcomes, DialogueUI, Player, Terrain and quest log")
	if story == null or rival == null or ui == null or player == null or terrain == null or outcomes == null or qs == null:
		_finish()
		return
	if gs.has_method("reset_progress"):
		gs.call("reset_progress")
	Game.vitals().reset()
	await frames(4)

	await _test_models_ac1()
	await frames(2)
	_test_seating_ac2()
	await _test_labels_ac3()
	await _test_label_player_cache_ac1()
	await _test_rival_marks_ac1()
	await _test_clear_placement_ac1()
	await _test_dialogue_invulnerable_ac4()
	_finish()

func _finish() -> void:
	if main != null and is_instance_valid(main):
		main.queue_free()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

# ---------------------------------------------------------------- AC-1: real models

func _test_models_ac1() -> void:
	var probe := Node3D.new()
	check(not QuestOutcomes.attach_model(probe, "no_such_kind"), "attach_model returns false for a missing model (primitive fallback path)")
	probe.free()
	for flag in OUTCOME_FLAGS.keys():
		var kind: String = OUTCOME_FLAGS[flag]
		var glb := "res://assets/models/story_%s.glb" % kind
		check(ResourceLoader.exists(glb), "%s model file exists (%s)" % [kind, glb])
		_set_flag(str(flag))
		var prop := outcomes.active_prop(str(flag))
		check(prop != null, "setting %s spawns its outcome prop" % flag)
		if prop == null:
			continue
		var model := prop.get_node_or_null("Model") as Node3D
		check(model != null and model.scene_file_path == glb, "%s uses its delivered glb model (%s)" % [kind, model.scene_file_path if model != null else "missing"])
		if model != null:
			var meshes := model.find_children("*", "MeshInstance3D", true, false)
			check(not meshes.is_empty(), "%s model has visible meshes (%d)" % [kind, meshes.size()])
			var dressed := _mesh_override_count(model)
			check(dressed > 0, "%s model is dressed with Materials.dress (%d surfaces)" % [kind, dressed])
			if kind == "wick_lit":
				check(_flame_ok(model), "wick_lit keeps its translucent additive flame material")
		_clear_flag(str(flag))
		await frames(1)
		check(not outcomes.has_prop(str(flag)), "%s prop is removed once the flag is cleared" % flag)

# ---------------------------------------------------------------- AC-2: seated on terrain

func _test_seating_ac2() -> void:
	# Pure analytic slope: a tilted base must touch everywhere and not float.
	var box := AABB(Vector3(-0.5, 0.0, -0.4), Vector3(1.0, 1.0, 0.8))
	var xf := QuestOutcomes.seated_transform(2.0, -1.0, 0.3, box, _sample_slope)
	var max_gap := -INF
	var min_gap := INF
	for u in [-0.5, 0.0, 0.5]:
		for v in [-0.4, 0.0, 0.4]:
			var p: Vector3 = xf * Vector3(float(u), box.position.y, float(v))
			var gap := p.y - _sample_slope(p.x, p.z)
			max_gap = maxf(max_gap, gap)
			min_gap = minf(min_gap, gap)
	var tilt_deg := rad_to_deg(xf.basis.y.angle_to(Vector3.UP))
	check(max_gap <= SEAT_LIMIT, "on a slope no base edge floats more than 3 cm (max gap %.4f m)" % max_gap)
	check(tilt_deg > 5.0 and min_gap > -0.1, "on a slope the base tilts onto the ground (tilt %.1f deg, deepest %.4f m)" % [tilt_deg, min_gap])

	# Real terrain: every outcome prop, plus a prop seated at the steepest nearby spot.
	var sample := QuestOutcomes.terrain_sampler(terrain)
	var worst := -INF
	var checked := 0
	for flag in OUTCOME_FLAGS.keys():
		_set_flag(str(flag))
		var prop := outcomes.active_prop(str(flag))
		if prop == null:
			continue
		var gaps := QuestOutcomes.base_gaps(prop, sample)
		for g in gaps:
			worst = maxf(worst, g)
		checked += 1
		_clear_flag(str(flag))
	check(checked == OUTCOME_FLAGS.size() and worst <= SEAT_LIMIT, "all %d outcome props sit on the terrain (worst base gap %.4f m)" % [checked, worst])

	var spot := _steepest_spot()
	var slope := _slope_at(spot)
	var root3 := Node3D.new()
	root.add_child(root3)
	root3.global_position = Vector3(spot.x, terrain.data.get_height(Vector3(spot.x, 0.0, spot.y)), spot.y)
	outcomes._build_kind(root3, "beast_cairn")
	QuestOutcomes.seat_on_terrain(root3, terrain)
	var slope_gaps := QuestOutcomes.base_gaps(root3, sample)
	var slope_worst := -INF
	for g in slope_gaps:
		slope_worst = maxf(slope_worst, g)
	check(slope > 0.08 and slope_worst <= SEAT_LIMIT,
		"a prop seated on a real slope (%.2f rise/run) has no edge floating over 3 cm (worst %.4f m)" % [slope, slope_worst])
	root3.queue_free()

func _steepest_spot() -> Vector2:
	var best := Vector2.ZERO
	var best_slope := -1.0
	var x := -40.0
	while x <= 40.0:
		var z := -40.0
		while z <= 40.0:
			var s := _slope_at(Vector2(x, z))
			if s > best_slope:
				best_slope = s
				best = Vector2(x, z)
			z += 4.0
		x += 4.0
	return best

func _slope_at(p: Vector2) -> float:
	var e := 0.5
	var hx := terrain.data.get_height(Vector3(p.x + e, 0.0, p.y)) - terrain.data.get_height(Vector3(p.x - e, 0.0, p.y))
	var hz := terrain.data.get_height(Vector3(p.x, 0.0, p.y + e)) - terrain.data.get_height(Vector3(p.x, 0.0, p.y - e))
	return Vector2(hx, hz).length() / (2.0 * e)

# ---------------------------------------------------------------- AC-3: label fades in within 4 m

func _label_of(prop: Node3D) -> Label3D:
	for raw in prop.find_children("*", "Label3D", true, false):
		if raw is Label3D:
			return raw as Label3D
	return null

func _ground_at(x: float, z: float) -> float:
	if terrain != null and terrain.data != null:
		var h: float = terrain.data.get_height(Vector3(x, 0.0, z))
		if is_finite(h):
			return h
	return 0.0

const LABEL_SETTLE_FRAMES := 30

func _expected_alpha(prop: Node3D) -> float:
	var d := prop.global_position.distance_to(player.global_position)
	if d >= QuestOutcomes.LABEL_RANGE:
		return 0.0
	return clampf((QuestOutcomes.LABEL_RANGE - d) / QuestOutcomes.LABEL_FADE, 0.0, 1.0)

func _test_labels_ac3() -> void:
	var flag := "outcome_wicks_lit"
	_set_flag(flag)
	var prop := outcomes.active_prop(flag)
	check(prop != null, "label test prop exists")
	if prop == null:
		return
	var label := _label_of(prop)
	check(label != null, "outcome prop carries a Label3D name tag")
	if label == null:
		_clear_flag(flag)
		return
	var saved_mode := player.process_mode
	player.process_mode = Node.PROCESS_MODE_DISABLED
	var base := prop.global_position

	var far := _place_at_flat_distance(base, LABEL_FAR)
	await frames(LABEL_SETTLE_FRAMES)
	check(not label.visible and label.modulate.a <= 0.001, "name label is hidden at %.2f m (alpha %.2f)" % [far, label.modulate.a])

	var mid := _place_at_flat_distance(base, LABEL_MID)
	await frames(LABEL_SETTLE_FRAMES)
	var mid_expected := _expected_alpha(prop)
	check(label.visible and label.modulate.a > 0.01 and label.modulate.a < 0.99,
		"name label fades partway at %.2f m (alpha %.2f)" % [mid, label.modulate.a])
	check(absf(label.modulate.a - mid_expected) < 0.05,
		"name label keeps the same fade distances at %.2f m (alpha %.2f, expected %.2f)" % [mid, label.modulate.a, mid_expected])

	var near := _place_at_flat_distance(base, LABEL_NEAR)
	await frames(LABEL_SETTLE_FRAMES)
	check(label.visible and label.modulate.a > 0.99, "name label is fully shown at %.2f m (alpha %.2f)" % [near, label.modulate.a])

	# AC-2: moving far to near fades over several frames instead of snapping in one step.
	_place_at_flat_distance(base, LABEL_FAR)
	await frames(LABEL_SETTLE_FRAMES)
	check(label.modulate.a <= 0.001, "name label settled hidden before the smooth-fade check (alpha %.3f)" % label.modulate.a)
	_place_at_flat_distance(base, LABEL_NEAR)
	var prev := label.modulate.a
	var max_step := 0.0
	var intermediate := 0
	for i in 24:
		await process_frame
		var cur := label.modulate.a
		max_step = maxf(max_step, absf(cur - prev))
		if cur > 0.02 and cur < 0.98:
			intermediate += 1
		prev = cur
	check(intermediate >= 2, "name label fades smoothly through intermediate alphas (%d frames between 0.02 and 0.98)" % intermediate)
	check(max_step < 0.75, "name label alpha never jumps a whole step in one frame (max step %.3f)" % max_step)
	await frames(LABEL_SETTLE_FRAMES)
	check(label.visible and label.modulate.a > 0.99, "name label reaches full alpha after the fade (alpha %.3f)" % label.modulate.a)

	# AC-2: distance checks run about 10 times a second (fixed 0.01 s steps for 1 s).
	var samples0 := int(outcomes.get("_label_samples"))
	for i in 100:
		outcomes.call("_update_labels", 0.01)
	var samples := int(outcomes.get("_label_samples")) - samples0
	check(samples >= 9 and samples <= 11, "name label distance checks run about 10 times a second (%d checks in 1 s)" % samples)

	# AC-1: a cached player in the tree is never searched again.
	var searches0 := int(outcomes.get("_player_searches"))
	check(outcomes.get("_player") == player, "AC-1: the label update cached the real player node")
	for i in 12:
		outcomes.call("_update_labels", QuestOutcomes.LABEL_CHECK_EVERY)
	check(int(outcomes.get("_player_searches")) == searches0,
		"AC-1: repeated label checks do not search the tree again (%d -> %d)" % [searches0, int(outcomes.get("_player_searches"))])

	player.process_mode = saved_mode
	_clear_flag(flag)
	await frames(1)

func _test_label_player_cache_ac1() -> void:
	var flag := "outcome_wicks_lit"
	_set_flag(flag)
	await frames(8)
	var real_players: Array[Node] = []
	for raw in get_nodes_in_group("player"):
		var node := raw as Node
		if node != null and is_instance_valid(node):
			real_players.append(node)
			node.remove_from_group("player")
	await _test_label_player_cache_probe(real_players)
	_restore_player_group(real_players)

func _restore_player_group(nodes: Array[Node]) -> void:
	for raw in nodes:
		var node := raw as Node
		if node != null and is_instance_valid(node) and not node.is_in_group("player"):
			node.add_to_group("player")

func _test_label_player_cache_probe(real_players: Array[Node]) -> void:
	var flag := "outcome_wicks_lit"
	var probe := Node3D.new()
	probe.name = "PlayerCacheProbe"
	probe.add_to_group("player")
	root.add_child(probe)
	outcomes.set("_player", null)
	outcomes.set("_player_retry_t", 0.0)
	var found := outcomes.call("_player_node") as Node3D
	check(found == probe, "AC-1: a node in group \"player\" is found and cached")
	var s1 := int(outcomes.get("_player_searches"))
	for i in 5:
		outcomes.call("_update_labels", QuestOutcomes.LABEL_CHECK_EVERY)
	check(outcomes.get("_player") == probe and int(outcomes.get("_player_searches")) == s1,
		"AC-1: the cached probe in the tree is reused without new searches (%d -> %d)" % [s1, int(outcomes.get("_player_searches"))])
	root.remove_child(probe)
	probe.free()
	_restore_player_group(real_players)
	var s2 := int(outcomes.get("_player_searches"))
	outcomes.call("_update_labels", QuestOutcomes.LABEL_CHECK_EVERY)
	check(outcomes.get("_player") == player and int(outcomes.get("_player_searches")) == s2 + 1,
		"AC-1: once the cached node leaves the tree the player is searched once more (%d -> %d)" % [s2, int(outcomes.get("_player_searches"))])

	# While there is no player, lookups are throttled by the retry timer instead of every frame.
	outcomes.set("_player", null)
	outcomes.set("_player_retry_t", QuestOutcomes.PLAYER_RETRY_EVERY)
	var s3 := int(outcomes.get("_player_searches"))
	var none: Variant = outcomes.call("_player_node")
	check(none == null and int(outcomes.get("_player_searches")) == s3,
		"AC-1: inside the retry window no player lookup searches the tree (%d -> %d)" % [s3, int(outcomes.get("_player_searches"))])
	outcomes.set("_player_retry_t", 0.0)
	var again := outcomes.call("_player_node") as Node3D
	check(again == player and int(outcomes.get("_player_searches")) == s3 + 1,
		"AC-1: after the retry window the player lookup searches once and caches it (%d -> %d)" % [s3, int(outcomes.get("_player_searches"))])
	_clear_flag(flag)
	await frames(1)

func _place_at_flat_distance(base: Vector3, dist: float) -> float:
	var pos := Vector3(base.x + dist, 0.0, base.z)
	pos.y = _ground_at(pos.x, pos.z)
	player.velocity = Vector3.ZERO
	player.global_position = pos
	return Vector2(pos.x - base.x, pos.z - base.z).length()

# ---------------------------------------------------------------- AC-1: rival marks use models

func _test_rival_marks_ac1() -> void:
	var stub := StubPei.new()
	stub.name = "TestPeiStub"
	var spot := _find_open_spot()
	stub.position = spot
	main.add_child(stub)
	await frames(6)
	check(rival._find_enemy() == stub, "rival finds the stub Pei Hanlu for its outcome marks")
	var sample := QuestOutcomes.terrain_sampler(terrain)
	for flag in RIVAL_MARKS.keys():
		_set_flag(str(flag))
		rival._apply_outcome(str(flag))
		await frames(2)
		var mark := rival.marker_for(str(flag))
		check(mark != null, "setting %s builds its rival mark" % flag)
		if mark != null:
			var kind: String = RIVAL_MARKS[flag]
			var glb := "res://assets/models/story_%s.glb" % kind
			var model := mark.get_node_or_null("Model") as Node3D
			check(model != null and model.scene_file_path == glb, "%s mark uses its glb model (%s)" % [kind, model.scene_file_path if model != null else "missing"])
			if model != null:
				check(_mesh_override_count(model) > 0, "%s mark is dressed with Materials.dress" % kind)
			var gaps := QuestOutcomes.base_gaps(mark, sample)
			var worst := -INF
			for g in gaps:
				worst = maxf(worst, g)
			check(worst <= SEAT_LIMIT, "%s mark sits on the terrain (worst base gap %.4f m)" % [kind, worst])
			rival.get("_marks").erase(str(flag))
			mark.queue_free()
		_clear_flag(str(flag))
		await frames(1)

func _find_open_spot() -> Vector3:
	var base := Story.site_base(main, "The Lantern Stair")
	var p := base + Vector2(6.0, 6.0)
	p.x = clampf(p.x, -50.0, 50.0)
	p.y = clampf(p.y, -50.0, 50.0)
	return Vector3(p.x, _ground_at(p.x, p.y), p.y)

# ---------------------------------------------------------------- AC-1: clear spots

func _prop_world_box(prop: Node3D) -> AABB:
	return QuestOutcomes.transformed_aabb(QuestOutcomes.local_aabb(prop), prop.global_transform)

func _static_overlaps(prop: Node3D) -> int:
	var box := _prop_world_box(prop)
	var w3d := prop.get_world_3d()
	if w3d == null:
		return 0
	var space := w3d.direct_space_state
	if space == null:
		return 0
	var shape := BoxShape3D.new()
	shape.size = Vector3(maxf(box.size.x - 0.02, 0.05), maxf(box.size.y - 0.02, 0.05), maxf(box.size.z - 0.02, 0.05))
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis.IDENTITY, box.get_center())
	q.collision_mask = 0xFFFFFFFF
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var n := 0
	for hit in space.intersect_shape(q, 64):
		var col: Variant = hit.get("collider")
		if col is StaticBody3D and not QuestOutcomes._is_terrain_body(main, col as Node):
			n += 1
	return n

func _scan_mesh_overlaps(node: Node, box: AABB) -> int:
	var n := 0
	if node is Node3D and str(node.name) in QuestOutcomes.SKIP_MESH_ROOTS:
		return 0
	if node is MultiMeshInstance3D:
		var mmi := node as MultiMeshInstance3D
		if not QuestOutcomes._is_foliage(mmi.name) and mmi.multimesh != null and mmi.multimesh.mesh != null:
			var mm := mmi.multimesh
			var mb: AABB = mm.mesh.get_aabb()
			var pad := mb.size.length()
			for i in mm.instance_count:
				var xf: Transform3D = mmi.global_transform * mm.get_instance_transform(i)
				if absf(xf.origin.x - box.get_center().x) > box.size.x * 0.5 + pad:
					continue
				if absf(xf.origin.z - box.get_center().z) > box.size.z * 0.5 + pad:
					continue
				if QuestOutcomes.boxes_overlap(QuestOutcomes.transformed_aabb(mb, xf), box, 0.0):
					n += 1
	elif node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null and QuestOutcomes.boxes_overlap(QuestOutcomes.transformed_aabb(mi.mesh.get_aabb(), mi.global_transform), box, 0.0):
			n += 1
	for c in node.get_children():
		n += _scan_mesh_overlaps(c, box)
	return n

func _visual_overlaps(prop: Node3D) -> int:
	var box := _prop_world_box(prop)
	var n := 0
	for root_name in QuestOutcomes.OBSTACLE_ROOTS:
		var r := main.get_node_or_null(str(root_name))
		if r != null:
			n += _scan_mesh_overlaps(r, box)
	return n

func _physics_sight_dirs(prop: Node3D) -> int:
	var box := _prop_world_box(prop)
	var pos := prop.global_position
	var gy := _ground_at(pos.x, pos.z)
	var target := Vector3(box.get_center().x, maxf(box.get_center().y, gy + 0.35), box.get_center().z)
	var w3d := prop.get_world_3d()
	if w3d == null:
		return 0
	var space := w3d.direct_space_state
	if space == null:
		return 0
	var exclude: Array[RID] = []
	for group in ["player", "enemy", "npc", "pickup"]:
		for raw in get_nodes_in_group(group):
			if raw is CollisionObject3D:
				exclude.append((raw as CollisionObject3D).get_rid())
	var dirs := 0
	var sphere := SphereShape3D.new()
	sphere.radius = 0.35
	for k in 16:
		var ang := float(k) * TAU / 16.0
		var sx := pos.x + cos(ang) * 3.0
		var sz := pos.z + sin(ang) * 3.0
		if absf(sx) > 56.0 or absf(sz) > 56.0:
			continue
		var sy := _ground_at(sx, sz)
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = sphere
		q.transform = Transform3D(Basis.IDENTITY, Vector3(sx, sy + 0.95, sz))
		q.collision_mask = 0xFFFFFFFF
		q.collide_with_bodies = true
		q.collide_with_areas = false
		q.exclude = exclude
		var stand_hit := false
		for hit in space.intersect_shape(q, 16):
			var col: Variant = hit.get("collider")
			if col is StaticBody3D and not QuestOutcomes._is_terrain_body(main, col as Node):
				stand_hit = true
				break
		if stand_hit:
			continue
		var rq := PhysicsRayQueryParameters3D.create(Vector3(sx, sy + 1.6, sz), target)
		rq.collision_mask = 0xFFFFFFFF
		rq.collide_with_bodies = true
		rq.collide_with_areas = false
		rq.exclude = exclude
		var ray := space.intersect_ray(rq)
		if ray.is_empty():
			dirs += 1
	return dirs

func _clear_rival_outcome(flag: String) -> void:
	var mark := rival.marker_for(flag)
	if mark != null:
		var marks: Variant = rival.get("_marks")
		if marks is Dictionary:
			(marks as Dictionary).erase(flag)
		mark.queue_free()
	var nid := rival.outcome_note_id(flag)
	if nid != "":
		var note := rival.note_node(nid)
		if note != null:
			var notes: Variant = rival.get("_notes")
			if notes is Array:
				var arr := notes as Array
				for i in range(arr.size() - 1, -1, -1):
					var entry: Variant = arr[i]
					if entry is Dictionary and (entry as Dictionary).get("node") == note:
						arr.remove_at(i)
			note.queue_free()

func _find_pei_stub() -> Node3D:
	for n in get_nodes_in_group("enemy"):
		if n is Node3D and str(n.get("enemy_id")) == "pei_hanlu":
			return n as Node3D
	return null

func _find_blocked_spot_near(center: Vector2, box: AABB, sampler: Callable) -> Dictionary:
	var cy := _ground_at(center.x, center.y)
	var obstacles := QuestOutcomes.obstacle_boxes(main, terrain, Vector3(center.x, cy, center.y), 14.0)
	for r_v in [0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 4.0]:
		for k in 24:
			var ang := float(k) * TAU / 24.0
			var c := center + Vector2(cos(ang), sin(ang)) * float(r_v)
			var xf := QuestOutcomes.seated_transform(c.x, c.y, 0.0, box, sampler)
			var wb := QuestOutcomes.transformed_aabb(box, xf)
			for ob in obstacles:
				if QuestOutcomes.boxes_overlap(wb, ob, 0.0):
					return {"found": true, "spot": c}
	return {"found": false, "spot": Vector2.INF}

func _test_clear_placement_ac1() -> void:
	var props_ok := 0
	for flag in OUTCOME_FLAGS.keys():
		var f := str(flag)
		_set_flag(f)
		await frames(2)
		var prop := outcomes.active_prop(f)
		if prop == null:
			check(false, "%s spawns for the clear-spot test" % f)
			continue
		var pos0 := prop.global_position
		var report := QuestOutcomes.prop_clear_report(main, terrain, prop)
		var coll := _static_overlaps(prop)
		var vis := _visual_overlaps(prop)
		var sight := _physics_sight_dirs(prop)
		check(int(report.overlaps) == 0 and coll == 0 and vis == 0,
			"%s stands clear of colliders and rock/ruin/prop meshes (box overlaps %d, colliders %d, meshes %d)" % [f, int(report.overlaps), coll, vis])
		check(int(report.sight_dirs) > 0 and sight > 0,
			"%s is reachable with clear line of sight from 3 m at eye height (sight dirs report %d, physics %d)" % [f, int(report.sight_dirs), sight])
		print("  %s at (%.2f, %.2f, %.2f) kind=%s" % [f, pos0.x, pos0.y, pos0.z, str(OUTCOME_FLAGS[flag])])
		_clear_flag(f)
		await frames(1)
		_set_flag(f)
		await frames(2)
		var prop2 := outcomes.active_prop(f)
		check(prop2 != null and prop2.global_position.distance_to(pos0) <= 0.001,
			"%s respawns at the same deterministic spot" % f)
		_clear_flag(f)
		await frames(1)
		if bool(report.ok) and coll == 0 and vis == 0 and sight > 0 and int(report.overlaps) == 0:
			props_ok += 1
	check(props_ok == OUTCOME_FLAGS.size(), "all %d outcome props stand in the open in the real world" % OUTCOME_FLAGS.size())

	var stub := _find_pei_stub()
	check(stub != null, "a Pei Hanlu stand-in is present for the rival mark test")
	var marks_ok := 0
	for flag in RIVAL_MARKS.keys():
		var f := str(flag)
		_set_flag(f)
		rival._apply_outcome(f)
		await frames(2)
		var mark := rival.marker_for(f)
		if mark == null:
			check(false, "%s spawns a rival mark for the clear-spot test" % f)
			_clear_flag(f)
			continue
		var pos0 := mark.global_position
		var report := QuestOutcomes.prop_clear_report(main, terrain, mark)
		var coll := _static_overlaps(mark)
		var vis := _visual_overlaps(mark)
		var sight := _physics_sight_dirs(mark)
		check(int(report.overlaps) == 0 and coll == 0 and vis == 0,
			"%s mark stands clear of colliders and rock/ruin/prop meshes (box overlaps %d, colliders %d, meshes %d)" % [f, int(report.overlaps), coll, vis])
		check(int(report.sight_dirs) > 0 and sight > 0,
			"%s mark is reachable with clear line of sight from 3 m at eye height (sight dirs report %d, physics %d)" % [f, int(report.sight_dirs), sight])
		print("  %s at (%.2f, %.2f, %.2f) kind=%s" % [f, pos0.x, pos0.y, pos0.z, str(RIVAL_MARKS[flag])])
		if stub != null:
			var dm := Vector2(pos0.x, pos0.z).distance_to(Vector2(stub.global_position.x, stub.global_position.z))
			check(dm <= 5.0, "%s mark stays at the duel site (%.1f m from Pei)" % [f, dm])
		_clear_rival_outcome(f)
		await frames(1)
		rival._apply_outcome(f)
		await frames(2)
		var mark2 := rival.marker_for(f)
		check(mark2 != null and mark2.global_position.distance_to(pos0) <= 0.001,
			"%s mark is rebuilt at the same deterministic spot" % f)
		_clear_rival_outcome(f)
		_clear_flag(f)
		await frames(1)
		if bool(report.ok) and coll == 0 and vis == 0 and sight > 0 and int(report.overlaps) == 0:
			marks_ok += 1
	check(marks_ok == RIVAL_MARKS.size(), "both rival marks stand in the open in the real world")

	# A blocked preferred spot near The Old Weirs must search nearby deterministically.
	var box := AABB(Vector3(-0.5, 0.0, -0.5), Vector3(1.0, 1.0, 1.0))
	var sampler := QuestOutcomes.terrain_sampler(terrain)
	var prefer := _find_blocked_spot_near(Story.site_base(main, "The Old Weirs"), box, sampler).get("spot", Vector2.INF) as Vector2
	check(prefer != Vector2.INF, "found a blocked preferred spot near The Old Weirs to test the search")
	if prefer != Vector2.INF:
		var xf1 := QuestOutcomes.place_transform(main, terrain, prefer, box, 0.0, QuestOutcomes.MAX_SEARCH_RADIUS, 0.0)
		var xf2 := QuestOutcomes.place_transform(main, terrain, prefer, box, 0.0, QuestOutcomes.MAX_SEARCH_RADIUS, 0.0)
		check(xf1.origin.distance_to(xf2.origin) <= 0.001, "a blocked preferred spot resolves to the same spot deterministically")
		var moved := Vector2(xf1.origin.x, xf1.origin.z).distance_to(prefer)
		var probe := Node3D.new()
		outcomes.add_child(probe)
		probe.global_transform = xf1
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(1.0, 1.0, 1.0)
		mi.mesh = bm
		mi.position = Vector3(0.0, 0.5, 0.0)
		probe.add_child(mi)
		var rep := QuestOutcomes.prop_clear_report(main, terrain, probe)
		check(moved > 0.05 and int(rep.overlaps) == 0 and int(rep.sight_dirs) > 0,
			"a blocked data spot searches nearby to an open spot (moved %.2f m, overlaps %d, sight dirs %d)" % [moved, int(rep.overlaps), int(rep.sight_dirs)])
		probe.queue_free()
		await frames(1)

# ---------------------------------------------------------------- dialogue damage safety (story 022)

func _fixture() -> Dictionary:
	return Dialogue.load_file(TEST_DIALOGUE)

func _hurt_tries(count: int, damage: float) -> int:
	var landed := 0
	for i in count:
		if CombatDamage.hurt_player(player, damage, player.global_position + Vector3(0.0, 0.0, -1.0)):
			landed += 1
		await physics_frame
	return landed

func _wait_until(cond: Callable, max_frames := 60) -> bool:
	for i in max_frames:
		if bool(cond.call()):
			return true
		await physics_frame
	return bool(cond.call())

func _test_dialogue_invulnerable_ac4() -> void:
	var fixture := _fixture()
	check(not fixture.is_empty(), "dialogue_test fixture loads")
	# Leave a clean idle state on the floor.
	await frames(10)
	await _wait_until(func(): return str(player.state) != "dodge", 40)
	if player.get("invulnerable") != null:
		player.set("invulnerable", false)
	Game.vitals().reset()
	var health_before: float = Game.vitals().health
	var from := player.global_position + Vector3(0.0, 0.0, -1.0)

	# AC-1/AC-2: the dialogue leaves the dodge-owned invulnerable flag alone and blocks damage itself.
	ui.open(null, fixture)
	await frames(2)
	check(ui.is_open(), "dialogue opens for the invulnerability test")
	check(player.get("invulnerable") == false, "AC-1: opening a talk does not write player.invulnerable (stays false)")
	var landed := await _hurt_tries(12, 18.0)
	var health_after: float = Game.vitals().health
	check(landed == 0 and health_after >= health_before - 0.001 and not Game.vitals().dead,
		"AC-2: enemy damage during an open dialogue does nothing (hits landed %d, health %.2f -> %.2f)" % [landed, health_before, health_after])
	ui.close()
	await frames(2)
	check(not ui.is_open(), "dialogue closes after the damage test")
	check(player.get("invulnerable") == false, "AC-1: closing leaves player.invulnerable alone (stays false)")
	var after_close := CombatDamage.hurt_player(player, 10.0, from)
	check(after_close and float(Game.vitals().health) < health_before - 0.001,
		"AC-2: once the talk closes, damage lands again (health %.2f -> %.2f)" % [health_before, float(Game.vitals().health)])
	Game.vitals().reset()

	# AC-3: talk opened at dodge_clock 0.2, the dodge plays past 0.5 s while the talk stays open,
	# damage is still 0 (by the talk, not by the dodge flag), then after close damage hurts.
	await _wait_until(func(): return str(player.state) != "dodge", 40)
	Game.vitals().reset()
	player.dodge(Vector3(0.0, 0.0, -1.0))
	var reached := await _wait_until(func(): return float(player.get("dodge_clock")) >= 0.2, 40)
	check(reached and str(player.state) == "dodge" and float(player.get("dodge_clock")) < 0.40,
		"AC-3: dodge reaches clock 0.2 before the talk opens (clock %.3f)" % float(player.get("dodge_clock")))
	ui.open(null, fixture)
	await frames(1)
	var clock_at_open: float = float(player.get("dodge_clock"))
	check(ui.is_open() and bool(player.get("invulnerable")) == true,
		"AC-3: talk opens mid-dodge without touching the dodge's own invulnerable flag (true)")
	# The dialogue pauses the player; let the dodge run out while the talk stays open.
	player.process_mode = Node.PROCESS_MODE_INHERIT
	var finished := await _wait_until(func(): return str(player.state) != "dodge", 60)
	await frames(1)
	check(finished and float(player.get("dodge_clock")) < 0.0 and not bool(player.get("invulnerable")),
		"AC-3: dodge finishes past 0.5 s while the talk is open (clock %.3f -> %.2f, invulnerable false)" % [clock_at_open, float(player.get("dodge_clock"))])
	var health_mid: float = Game.vitals().health
	var mid_landed := CombatDamage.hurt_player(player, 18.0, from)
	check(not mid_landed and float(Game.vitals().health) >= health_mid - 0.001,
		"AC-3: damage during the open talk is 0 even after the dodge ended (health %.2f)" % health_mid)
	ui.close()
	await frames(1)
	check(not ui.is_open() and not bool(player.get("invulnerable")),
		"AC-1: closing the talk does not restore a stale invulnerable=true")
	var health_closed: float = Game.vitals().health
	var after_landed := CombatDamage.hurt_player(player, 18.0, from)
	check(after_landed and float(Game.vitals().health) < health_closed - 0.001,
		"AC-3: after closing, damage hurts (health %.2f -> %.2f)" % [health_closed, float(Game.vitals().health)])
	Game.vitals().reset()
	check(Game.vitals().died.is_connected(Callable(ui, "_on_player_died")),
		"AC-2: DialogueUI closes itself when the player dies")
	if player.get("invulnerable") != null:
		player.set("invulnerable", false)
