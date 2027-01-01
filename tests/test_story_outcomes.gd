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
	await _test_rival_marks_ac1()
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
	await frames(2)
	check(not label.visible and label.modulate.a <= 0.001, "name label is hidden at %.2f m (alpha %.2f)" % [far, label.modulate.a])

	var mid := _place_at_flat_distance(base, LABEL_MID)
	await frames(2)
	check(label.visible and label.modulate.a > 0.01 and label.modulate.a < 0.99,
		"name label fades partway at %.2f m (alpha %.2f)" % [mid, label.modulate.a])

	var near := _place_at_flat_distance(base, LABEL_NEAR)
	await frames(2)
	check(label.visible and label.modulate.a > 0.99, "name label is fully shown at %.2f m (alpha %.2f)" % [near, label.modulate.a])

	player.process_mode = saved_mode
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

# ---------------------------------------------------------------- AC-4: dialogue freezes damage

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
	if player.get("invulnerable") != null:
		player.set("invulnerable", false)
	Game.vitals().reset()
	var health_before: float = Game.vitals().health
	ui.open(null, fixture)
	await frames(2)
	check(ui.is_open(), "dialogue opens for the invulnerability test")
	check(player.get("invulnerable") == true, "while a dialogue is open the player's invulnerable flag is set")
	var landed := await _hurt_tries(12, 18.0)
	var health_after: float = Game.vitals().health
	check(landed == 0 and health_after >= health_before - 0.001 and not Game.vitals().dead,
		"enemy damage during an open dialogue does nothing (hits landed %d, health %.2f -> %.2f)" % [landed, health_before, health_after])
	ui.close()
	await frames(2)
	check(not ui.is_open(), "dialogue closes after the damage test")
	check(player.get("invulnerable") == false, "closing restores the previous invulnerable state (false)")
	check(float(Game.vitals().health) >= health_before - 0.001, "health never dropped after closing")

	# Dodge in progress: i-frames are saved, frozen and restored.
	await _wait_until(func(): return str(player.state) != "dodge", 30)
	Game.vitals().reset()
	health_before = Game.vitals().health
	var dodge_dir := Vector3(0.0, 0.0, -1.0)
	player.dodge(dodge_dir)
	check(str(player.state) == "dodge", "player starts a dodge before the dialogue opens")
	var reached_iframe := await _wait_until(func(): return bool(player.get("invulnerable")), 20)
	check(reached_iframe and str(player.state) == "dodge", "dodge reaches its i-frames before the dialogue opens")
	var clock_frozen: float = float(player.get("dodge_clock"))
	ui.open(null, fixture)
	await frames(2)
	check(player.get("invulnerable") == true, "opening a dialogue during a dodge keeps the player invulnerable")
	check(str(player.state) == "dodge" and absf(float(player.get("dodge_clock")) - clock_frozen) < 0.001,
		"the dodge is frozen while the dialogue is open (clock %.3f -> %.3f)" % [clock_frozen, float(player.get("dodge_clock"))])
	var mid_dodge_landed := await _hurt_tries(10, 18.0)
	check(mid_dodge_landed == 0 and float(Game.vitals().health) >= health_before - 0.001,
		"no damage lands during the dialogue mid-dodge (hits landed %d)" % mid_dodge_landed)
	ui.close()
	await frames(1)
	check(player.get("invulnerable") == true, "closing mid-dodge restores invulnerable=true")
	await _wait_until(func(): return str(player.state) != "dodge", 40)
	check(player.get("invulnerable") == false, "invulnerable clears once the resumed dodge ends")

	# Dodge started just before i-frames: previous false is restored, then i-frames resume.
	await _wait_until(func(): return str(player.state) != "dodge", 30)
	Game.vitals().reset()
	health_before = Game.vitals().health
	player.dodge(dodge_dir)
	await physics_frame
	check(str(player.state) == "dodge" and not bool(player.get("invulnerable")), "early dodge is still before its i-frames")
	ui.open(null, fixture)
	await frames(2)
	check(player.get("invulnerable") == true, "dialogue protects the player even before the dodge i-frames")
	var early_landed := await _hurt_tries(6, 18.0)
	check(early_landed == 0 and float(Game.vitals().health) >= health_before - 0.001,
		"no damage lands during the early-dodge dialogue (hits landed %d)" % early_landed)
	ui.close()
	await frames(1)
	check(player.get("invulnerable") == false, "closing restores the pre-dialogue false state mid-dodge")
	var resumed := await _wait_until(func(): return bool(player.get("invulnerable")), 20)
	check(resumed, "the resumed dodge reaches its i-frames after the dialogue closes")
	await _wait_until(func(): return str(player.state) != "dodge", 40)
	if player.get("invulnerable") != null:
		player.set("invulnerable", false)
