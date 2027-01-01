extends SceneTree
## Windowed outcome prop captures (run with a window, not --headless):
##   godot --path . --script res://tools/outcome_shot.gd -- <out_dir>
## Sets each outcome flag / rival outcome in the real world, places the camera 3 m from
## the prop and saves <out_dir>/<kind>.png (six outcome kinds + rival_spared + rival_token).
## Writes only to out_dir.

const MAIN_SCENE := "res://scenes/main.tscn"
const OUTCOME_FLAGS := [
	["outcome_weir_beasts", "beast_cairn"],
	["outcome_weir_cleared", "weir_lamp"],
	["outcome_mint_harvest", "mint_basket"],
	["outcome_mint_spare", "mint_patch"],
	["outcome_wicks_lit", "wick_lit"],
	["outcome_wicks_rest", "wick_rest"],
]
const RIVAL_FLAGS := [
	["pei_hanlu_spared", "rival_spared"],
	["pei_hanlu_token_taken", "rival_token"],
]
const CAM_DISTANCE := 3.0
const CAM_ELEVATIONS := [0.35, 0.6, 0.9, 1.2]
const CAM_CLEARANCE := 0.35
const CAM_SIDES := 24
const CAM_RADIUS := 0.25
const PLAYER_BEHIND := 2.5
const MAX_LOADING_FRAMES := 300

class PeiStub extends Node3D:
	signal duel_started(enemy)
	signal duel_yielded(enemy)
	var enemy_id := "pei_hanlu"
	var spawn_uid := "planned_pei_hanlu#0"
	func _ready() -> void:
		if not is_in_group("enemy"):
			add_to_group("enemy")
	func is_waiting() -> bool:
		return false
	func is_fighting() -> bool:
		return false
	func is_yielded() -> bool:
		return true
	func challenge_radius() -> float:
		return 4.5
	func start_duel() -> void:
		pass

var failures := 0
var main: Node3D

func _initialize() -> void:
	call_deferred("_run")
	create_timer(300.0).timeout.connect(func():
		push_error("outcome_shot timed out")
		quit(1)
	)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _ground_at(terrain: Terrain3D, x: float, z: float) -> float:
	if terrain != null and terrain.data != null:
		var h: float = terrain.data.get_height(Vector3(x, 0.0, z))
		if is_finite(h):
			return h
	return 0.0

func _place_player(terrain: Terrain3D, player: Node3D, at: Vector3, face: Vector3) -> void:
	if player == null:
		return
	var p := Vector3(at.x, _ground_at(terrain, at.x, at.z) + 0.1, at.z)
	player.set("velocity", Vector3.ZERO)
	player.global_position = p
	if face.length_squared() > 0.001 and player.has_method("look_at"):
		var f := Vector3(face.x, 0.0, face.z)
		if f.length_squared() > 0.001:
			var target := Vector3(p.x, p.y, p.z) - f.normalized()
			player.look_at(target, Vector3.UP)

func _clear_flag(gs: Node, outcomes: QuestOutcomes, flag: String) -> void:
	var q: Variant = gs.get("quests") if gs != null else null
	if q != null and q.get("read_notes") is Array:
		(q.get("read_notes") as Array).erase(flag)
	if outcomes != null:
		outcomes.refresh()

func _clear_rival_outcome(rival: Rival, flag: String) -> void:
	if rival == null:
		return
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

func _find_pei() -> Node3D:
	for n in get_nodes_in_group("enemy"):
		if not n is Node3D:
			continue
		if str(n.get("enemy_id")) == "pei_hanlu" or str(n.get("spawn_uid")) == "planned_pei_hanlu#0":
			return n as Node3D
	return null

func _target_points(box: AABB) -> Array[Vector3]:
	var c := box.get_center()
	var out: Array[Vector3] = [c]
	out.append(Vector3(c.x, box.end.y - 0.05, c.z))
	out.append(Vector3(c.x - box.size.x * 0.3, maxf(box.position.y + 0.15, c.y), c.z - box.size.z * 0.3))
	return out

func _camera_point_clear(pos: Vector3, obstacles: Array[AABB]) -> bool:
	var r := CAM_RADIUS
	var body := AABB(pos - Vector3(r, r, r), Vector3(r * 2.0, r * 2.0, r * 2.0))
	for ob in obstacles:
		if QuestOutcomes.boxes_overlap(body, ob, 0.0):
			return false
	return true

## Picks the side around the prop with the clearest view: the camera stays above the
## ground and outside every obstacle box, and as many prop sample points as possible are
## visible along straight segments. Ties prefer the side facing the world centre.
func _choose_camera(origin: Vector3, box: AABB, terrain: Terrain3D, obstacles: Array[AABB], sampler: Callable) -> Dictionary:
	var targets := _target_points(box)
	var toward := Vector2(-origin.x, -origin.z)
	if toward.length() < 0.2:
		toward = Vector2(1.0, 0.0)
	toward = toward.normalized()
	var best_pos := Vector3.INF
	var best_dir := Vector3(1.0, 0.0, 1.25).normalized()
	var best_score := -1.0
	for k in CAM_SIDES:
		var ang := float(k) * TAU / float(CAM_SIDES)
		var dir_h := Vector2(cos(ang), sin(ang))
		var bias := dir_h.dot(toward)
		for el_v in CAM_ELEVATIONS:
			var dir := Vector3(dir_h.x, float(el_v), dir_h.y).normalized()
			var try_pos := origin + dir * CAM_DISTANCE
			var ground := _ground_at(terrain, try_pos.x, try_pos.z)
			if try_pos.y < ground + CAM_CLEARANCE:
				continue
			if not _camera_point_clear(try_pos, obstacles):
				continue
			var clear := 0
			for tp in targets:
				if QuestOutcomes.segment_clear(try_pos, tp, sampler, obstacles):
					clear += 1
			var score := float(clear) * 10.0 + bias
			if score > best_score:
				best_score = score
				best_pos = try_pos
				best_dir = dir
	if best_pos == Vector3.INF:
		best_pos = origin + Vector3.UP * CAM_DISTANCE
	return {"pos": best_pos, "dir": best_dir, "clear": best_score >= 10.0, "score": best_score}

func _quiet_world(main: Node3D, player: Node3D) -> void:
	for raw in main.find_children("*", "CanvasLayer", true, false):
		(raw as CanvasLayer).visible = false
	for group in ["npc", "enemy"]:
		for raw in get_nodes_in_group(group):
			if raw is Node3D:
				(raw as Node3D).visible = false
	var inter := player.get_node_or_null("Interactor")
	if inter != null:
		inter.set_physics_process(false)
		inter.set_process_unhandled_input(false)
		inter.set_process(false)
	var model := player.get_node_or_null("Model") as Node3D
	if model != null:
		model.visible = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _shoot(out_dir: String, shot_name: String, prop: Node3D, cam: Camera3D, terrain: Terrain3D, player: Node3D) -> bool:
	if prop == null or not is_instance_valid(prop):
		print("FAIL: %s prop is missing" % shot_name)
		failures += 1
		return false
	var origin := prop.global_position
	var box := QuestOutcomes.transformed_aabb(QuestOutcomes.local_aabb(prop), prop.global_transform)
	var obstacles := QuestOutcomes.obstacle_boxes(main, terrain, origin, CAM_DISTANCE + 6.0)
	var sampler := QuestOutcomes.terrain_sampler(terrain)
	var pick := _choose_camera(origin, box, terrain, obstacles, sampler)
	var cam_pos: Vector3 = pick["pos"]
	var dir: Vector3 = pick["dir"]
	var dir_h := Vector3(dir.x, 0.0, dir.z)
	if dir_h.length() < 0.01:
		dir_h = Vector3(1.0, 0.0, 1.25)
	dir_h = dir_h.normalized()
	_place_player(terrain, player, origin + dir_h * (CAM_DISTANCE + PLAYER_BEHIND), -dir_h)
	await _frames(3)
	cam.global_position = cam_pos
	cam.current = true
	var centre := box.get_center()
	centre.y = maxf(centre.y, _ground_at(terrain, origin.x, origin.z) + 0.35)
	cam.look_at(centre, Vector3.UP)
	for i in 4:
		cam.current = true
		await _frames(2)
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	if img == null:
		print("FAIL: no viewport image for %s" % shot_name)
		failures += 1
		return false
	var path := out_dir.path_join("%s.png" % shot_name)
	var err := img.save_png(path)
	if err != OK:
		print("FAIL: save_png %s error %d" % [path, err])
		failures += 1
		return false
	var report := QuestOutcomes.prop_clear_report(main, terrain, prop)
	var los_clear := bool(report.get("ok", false)) and bool(pick.get("clear", false))
	print("shot %s (camera %.2f m from prop, %dx%d, line of sight clear=%s, sight dirs %d, obstacles %d)" % [
		path, cam.global_position.distance_to(origin), img.get_width(), img.get_height(),
		"yes" if los_clear else "NO", int(report.get("sight_dirs", 0)), int(report.get("obstacles", 0))])
	if not los_clear:
		failures += 1
	return true

func _find_open_spot(main: Node3D, terrain: Terrain3D) -> Vector3:
	var base := Story.site_base(main, "The Lantern Stair") + Vector2(6.0, 6.0)
	base.x = clampf(base.x, -50.0, 50.0)
	base.y = clampf(base.y, -50.0, 50.0)
	return Vector3(base.x, _ground_at(terrain, base.x, base.y), base.y)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://outcome_shots"
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)
	var gs := root.get_node_or_null("GameState")
	if gs != null:
		gs.set("continue_on_start", false)
		gs.set("autosave_enabled", false)
		if "save_dir" in gs:
			gs.set("save_dir", out_dir.path_join("_saves"))
		if gs.has_method("reset_progress"):
			gs.call("reset_progress")
	main = load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(20)
	for i in MAX_LOADING_FRAMES:
		var loading := main.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await _frames(1)
	await _frames(20)
	if gs != null and gs.has_method("reset_progress"):
		gs.call("reset_progress")
	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	var player := main.get_node_or_null("Player") as CharacterBody3D
	var outcomes := main.get_node_or_null("Story/QuestOutcomes") as QuestOutcomes
	var rival := main.get_node_or_null("Story/Rival") as Rival
	if terrain == null or player == null or outcomes == null or rival == null:
		push_error("outcome_shot: world is missing Terrain, Player, QuestOutcomes or Rival")
		quit(1)
		return
	var barks := main.get_node_or_null("Story/NpcBarks")
	if barks != null and "auto_enabled" in barks:
		barks.set("auto_enabled", false)
	if "invulnerable" in player:
		player.set("invulnerable", true)
	_quiet_world(main, player)
	outcomes.refresh()
	var cam := Camera3D.new()
	cam.name = "OutcomeShotCamera"
	cam.fov = 45.0
	cam.near = 0.05
	cam.far = 120.0
	main.add_child(cam)
	cam.current = true

	for entry in OUTCOME_FLAGS:
		var flag := str(entry[0])
		var kind := str(entry[1])
		if gs != null and gs.has_method("read_note"):
			gs.call("read_note", flag)
		outcomes.refresh()
		await _frames(3)
		var prop := outcomes.active_prop(flag)
		await _shoot(out_dir, kind, prop, cam, terrain, player)
		_clear_flag(gs, outcomes, flag)
		await _frames(2)

	var pei := _find_pei()
	if pei == null:
		var stub := PeiStub.new()
		stub.name = "OutcomeShotPeiStub"
		main.add_child(stub)
		stub.global_position = _find_open_spot(main, terrain)
		pei = stub
	await _frames(6)
	for entry in RIVAL_FLAGS:
		var flag := str(entry[0])
		var kind := str(entry[1])
		if gs != null and gs.has_method("read_note"):
			gs.call("read_note", flag)
		rival._apply_outcome(flag)
		await _frames(3)
		var mark := rival.marker_for(flag)
		await _shoot(out_dir, kind, mark, cam, terrain, player)
		_clear_rival_outcome(rival, flag)
		_clear_flag(gs, outcomes, flag)
		await _frames(2)

	var ok := failures == 0
	print("outcome_shot: %s (%d failure(s))" % ["OK" if ok else "FAILED", failures])
	quit(0 if ok else 1)
