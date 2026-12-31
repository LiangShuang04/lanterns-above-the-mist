extends SceneTree
## Story 010: barks of two brawlers don't print over each other.
##   godot --headless --path . --script res://tests/test_enemies_barks.gd

const DT := 1.0 / 60.0
const WINDOW_MIN_S := 2.0
const WINDOW_MAX_S := 4.0
const BRACKET_SHORT_S := 2.5
const BRACKET_LONG_S := 3.35
const GAP_TOLERANCE_S := 0.05
const BARK_TARGET := 6
const LOG_FRAMES_MIN := 90
const LOG_FRAMES_CAP := 900

var failures := 0
var frame := 0
var entries: Array = []
var pair_frame := -1
var main: Node3D
var player: CharacterBody3D
var nav: EnemyNavigation
var manager: Infighting

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120).timeout.connect(func():
		push_error("Enemy bark tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func terrain_point(x: float, z: float) -> Vector3:
	var p := Vector3(x, 0.0, z)
	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	if terrain != null and terrain.data != null:
		p.y = terrain.data.get_height(p) + 0.05
	return p

func find_brawl_spot() -> Vector2:
	for radius in [49.0, 50.0, 51.0, 52.0, 53.0, 54.0, 55.0]:
		for k in 36:
			var angle := float(k) * TAU / 36.0
			var center: Vector2 = Vector2(cos(angle), sin(angle)) * radius
			if not Spawner.valid_location(center, main.ruin_rects, Vector2.ZERO):
				continue
			var tangent := Vector2(-sin(angle), cos(angle))
			var a: Vector2 = center - tangent * 2.0
			var b: Vector2 = center + tangent * 2.0
			var clear := true
			for sample in 9:
				if not Spawner.valid_location(a.lerp(b, float(sample) / 8.0), main.ruin_rects, Vector2.ZERO):
					clear = false
					break
			if clear and a.length() >= 45.0 and b.length() >= 45.0:
				return center
	return Vector2(49.0, 0.0)

func type_def(id: String) -> Dictionary:
	for entry in Spawner.definitions():
		if entry is Dictionary and str(entry.get("id", "")) == id:
			return (entry as Dictionary).duplicate(true)
	return {}

func spawn_actor(entry: Dictionary, uid: String, at: Vector2) -> WastelandEnemy:
	var script := Spawner.enemy_script(str(entry.get("id", "")))
	var actor := script.new() as WastelandEnemy
	actor.configure(entry.duplicate(true), uid, player, nav)
	main.get_node("Enemies").add_child(actor)
	actor.global_position = terrain_point(at.x, at.y)
	actor.home = actor.global_position
	return actor

func step_quiet(actor: WastelandEnemy, ticks: int) -> void:
	for i in ticks:
		actor.hit_pause = 0.02
		actor._physics_process(DT)

func barks_since(mark: int, who: int) -> int:
	var total := 0
	for i in range(mark, entries.size()):
		if int(entries[i][1]) == who:
			total += 1
	return total

func _data_tests() -> void:
	check(FileAccess.file_exists("res://data/infighting.json"), "data/infighting.json exists")
	if not FileAccess.file_exists("res://data/infighting.json"):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/infighting.json"))
	check(parsed is Dictionary, "data/infighting.json parses to an object")
	if not parsed is Dictionary:
		return
	var window := float((parsed as Dictionary).get("bark_suppress_seconds", -1.0))
	check(window >= WINDOW_MIN_S and window <= WINDOW_MAX_S, "bark_suppress_seconds is about 3 s (%.1f)" % window)
	Infighting.reload()
	check(is_equal_approx(float(Infighting.config().get("bark_suppress_seconds", 0.0)), window), "Infighting.config() serves the data file value")

func _run() -> void:
	physics_frame.connect(func(): frame += 1)
	_data_tests()
	if failures > 0:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	if Game.state():
		Game.state().set_physics_process(false)
	Game.inventory().clear()
	Game.vitals().reset()
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	player = main.get_node_or_null("Player") as CharacterBody3D
	var enemies_root := main.get_node_or_null("Enemies") as Node
	nav = enemies_root.get_node_or_null("Navigation") as EnemyNavigation if enemies_root != null else null
	manager = main.get_node_or_null("Enemies/Infighting") as Infighting
	check(manager != null, "world has an Infighting manager")
	check(player != null and nav != null, "world has Player and enemy Navigation")
	if manager == null or player == null or nav == null:
		await _finish()
		return
	var spot := find_brawl_spot()
	var tangent := Vector2(-spot.y, spot.x).normalized()
	var player_pos := spot + (-spot.normalized()) * 27.5
	player.global_position = terrain_point(player_pos.x, player_pos.y)
	Game.vitals().reset()
	var beast := spawn_actor(type_def("rust_hound"), "barks_beast#0", spot - tangent * 2.0)
	var reaver := spawn_actor(type_def("dust_reaver"), "barks_raider#0", spot + tangent * 2.0)
	await frames(2)
	beast.barked.connect(func(_e, text): entries.append([frame, 0, str(text)]))
	reaver.barked.connect(func(_e, text): entries.append([frame, 1, str(text)]))
	beast.bark_suppressed_until = -1.0
	reaver.bark_suppressed_until = -1.0
	var mark_pair := entries.size()
	beast.engage_rival(reaver)
	reaver.engage_rival(beast)
	pair_frame = frame
	check(beast.rival == reaver and reaver.rival == beast, "pairing makes the two enemies each other's rival")
	check(barks_since(mark_pair, 0) >= 1 and barks_since(mark_pair, 1) == 0, "at pairing only one of the two brawlers speaks (beast %d, raider %d)" % [barks_since(mark_pair, 0), barks_since(mark_pair, 1)])
	var mark_brawl := entries.size()
	while frame < pair_frame + LOG_FRAMES_CAP:
		await frames(1)
		if beast.health > 0.0:
			beast.health = beast.max_health
		if reaver.health > 0.0:
			reaver.health = reaver.max_health
		if beast.rival != reaver or reaver.rival != beast:
			break
		if entries.size() - mark_brawl >= BARK_TARGET and frame >= pair_frame + LOG_FRAMES_MIN:
			break
	check(entries.size() - mark_brawl >= 3, "the brawl produced barks to check (%d)" % (entries.size() - mark_brawl))
	check(beast.rival == reaver and reaver.rival == beast and beast.state != "dead" and reaver.state != "dead", "both brawlers stayed rivals and alive through the logged brawl")
	var window := float(Infighting.config().get("bark_suppress_seconds", 3.0))
	var gap_ok := true
	var gap_detail := ""
	var prev_who := -1
	var prev_frame := -1
	for e in entries:
		if int(e[0]) < pair_frame:
			continue
		if prev_who != -1 and int(e[1]) != prev_who:
			var gap := (int(e[0]) - prev_frame) * DT
			if gap < window - GAP_TOLERANCE_S:
				gap_ok = false
				gap_detail += " %d->%d %.2fs" % [prev_frame, int(e[0]), gap]
		prev_who = int(e[1])
		prev_frame = int(e[0])
	check(gap_ok, "logged brawl: consecutive barks from different brawlers stay %.1f s apart%s" % [window, gap_detail])
	await _controlled_tests(beast, reaver, window)

func _controlled_tests(beast: WastelandEnemy, reaver: WastelandEnemy, window: float) -> void:
	beast.set_physics_process(false)
	reaver.set_physics_process(false)
	beast.bark_suppressed_until = -1.0
	var mark := entries.size()
	beast.bark("attack")
	check(entries.size() == mark + 1 and int(entries[-1][1]) == 0, "brawler A barks in the brawl")
	mark = entries.size()
	reaver.bark("attack")
	reaver.bark("hurt")
	check(entries.size() == mark and reaver.bark_suppressed_until > reaver.bark_clock, "brawler B stays silent right after A's bark (suppressed for %.1f s)" % window)
	step_quiet(beast, 150)
	step_quiet(reaver, 150)
	mark = entries.size()
	reaver.bark("attack")
	check(entries.size() == mark, "brawler B still suppressed after %.2f s" % BRACKET_SHORT_S)
	step_quiet(beast, 50)
	step_quiet(reaver, 50)
	mark = entries.size()
	reaver.bark("attack")
	check(entries.size() == mark + 1 and int(entries[-1][1]) == 1, "brawler B speaks again after %.2f s" % BRACKET_LONG_S)
	mark = entries.size()
	beast.bark("hurt")
	check(entries.size() == mark and beast.bark_suppressed_until > beast.bark_clock, "brawler A is silenced by B's bark in turn")
	beast.health = beast.max_health
	reaver.health = reaver.max_health
	var vitals_before := Game.vitals().health
	beast.take_hit(1.0, player.global_position, Vector3.ZERO)
	check(beast.player_damaged and beast.rival == null and reaver.rival == null and Game.vitals().health == vitals_before, "a player hit breaks the brawl bond")
	mark = entries.size()
	reaver.bark("attack")
	check(entries.size() == mark + 1 and int(entries[-1][1]) == 1, "player-fight bark: B speaks immediately after the bond breaks")
	mark = entries.size()
	beast.bark("alert")
	check(entries.size() == mark + 1 and int(entries[-1][1]) == 0, "player-fight bark: A speaks immediately too (no suppression outside a brawl)")
	await _finish()

func _finish() -> void:
	if main != null:
		main.queue_free()
		await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
