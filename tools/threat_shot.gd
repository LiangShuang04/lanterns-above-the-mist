extends SceneTree
## Windowed threat pose capture: a side view at 3 m of every story NPC calm and guarded.
##   godot --path . --script res://tools/threat_shot.gd -- <out_dir>
## Saves <out_dir>/threat_<npc_id>_calm.png, _guarded.png and _calm_after.png and prints
## the guarded weight, the foot height offset and the image brightness.

const MAIN_SCENE := "res://scenes/main.tscn"
const CAM_DISTANCE := 3.0
const CAM_HEIGHT := 1.1
const TARGET_HEIGHT := 0.9
const MAX_LOADING_FRAMES := 300
const MAX_GUARD_FRAMES := 120
const SETTLE_FRAMES := 12

class EnemyStub extends Node3D:
	var health := 10.0
	var state := "chase"

func _initialize() -> void:
	call_deferred("_run")
	create_timer(240.0).timeout.connect(func():
		push_error("threat_shot timed out")
		quit(1)
	)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _steps(n: int) -> void:
	for i in n:
		await physics_frame
		await process_frame

func _all_calm(npcs: Array[Npc]) -> bool:
	for npc in npcs:
		if npc.threat == null:
			continue
		if npc.threat.is_guarded() or npc.threat.guarded_weight > 0.001:
			return false
	return true

func _settle_all(npcs: Array[Npc]) -> void:
	for npc in npcs:
		if npc.threat != null:
			npc.threat.calm_after = 0.3
	for i in 120:
		if _all_calm(npcs):
			break
		await physics_frame
	for npc in npcs:
		if npc.threat != null:
			npc.threat.calm_after = NpcThreat.CALM_AFTER
	await _steps(4)

func _mean_lum(img: Image) -> float:
	if img == null:
		return 0.0
	var w := img.get_width()
	var h := img.get_height()
	if w == 0 or h == 0:
		return 0.0
	var total := 0.0
	var n := 0
	for y in range(0, h, 8):
		for x in range(0, w, 8):
			var c := img.get_pixel(x, y)
			total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			n += 1
	return total / maxf(1.0, float(n))

func _pose_pixels(cam: Camera3D, npc: Npc) -> Dictionary:
	var out := {}
	for key in ["head", "pelvis", "foot_l", "foot_r"]:
		var node := npc.threat.parts.get(key) as Node3D
		if node != null:
			out[key] = cam.unproject_position(node.global_position)
	return out

func _diff_in(a: Image, b: Image, rect: Rect2i) -> float:
	var changed := 0
	var total := 0
	for y in range(rect.position.y, rect.end.y, 2):
		for x in range(rect.position.x, rect.end.x, 2):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			var d := absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b)
			if d > 0.09:
				changed += 1
			total += 1
	return float(changed) / maxf(1.0, float(total))

func _capture(cam: Camera3D, out_dir: String, file_name: String, npc: Npc, label: String) -> Dictionary:
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	var path := "%s/%s.png" % [out_dir, file_name]
	img.save_png(path)
	var th: NpcThreat = npc.threat
	var foot_y := 0.0
	if th != null and th._legs.has("l"):
		var leg: Dictionary = th._legs["l"]
		var foot := leg.get("foot") as Node3D
		if foot != null:
			foot_y = foot.global_position.y - npc.global_position.y
	var px := _pose_pixels(cam, npc)
	var head_y := (px.get("head", Vector2.ZERO) as Vector2).y
	var foot_px := (px.get("foot_l", Vector2.ZERO) as Vector2).y
	print("threat_shot: %s  %dx%d mean=%.3f  npc=%s  %s  weight=%.2f  foot_y=%.3f  head_px=%.1f  foot_px=%.1f" % [path, img.get_width(), img.get_height(), _mean_lum(img), npc.npc_id, label, th.guarded_weight if th != null else -1.0, foot_y, head_y, foot_px])
	return {"img": img, "head_y": head_y, "foot_y": foot_y, "px": px}

func _place_player_far(player: CharacterBody3D, npc: Npc, terrain: Terrain3D) -> void:
	if player == null:
		return
	var pos := npc.global_position + Vector3(25.0, 0.0, 0.0)
	if terrain != null and terrain.data != null:
		pos.y = terrain.data.get_height(Vector3(pos.x, 0.0, pos.z))
	player.velocity = Vector3.ZERO
	player.global_position = pos

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://threat_shots"
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)
	var gs := root.get_node_or_null("GameState")
	if gs != null:
		gs.set("continue_on_start", false)
		gs.set("autosave_enabled", false)
		gs.set("save_dir", "user://threat_shots_tmp_saves")
		if gs.has_method("reset_progress"):
			gs.call("reset_progress")
	var main := load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(20)
	for i in MAX_LOADING_FRAMES:
		var loading := main.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await process_frame
	await _frames(40)
	if gs != null and gs.has_method("reset_progress"):
		gs.call("reset_progress")

	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	var player := main.get_node_or_null("Player") as CharacterBody3D
	var barks := main.get_node_or_null("Story/NpcBarks") as NpcBarks
	if barks != null:
		barks.auto_enabled = false
		barks.threat_min_gap = 1000000.0
	var routine := main.get_node_or_null("Story/NpcRoutine") as NpcRoutine
	if routine != null:
		routine.auto_enabled = false
	for e in get_nodes_in_group("enemy"):
		e.queue_free()
	await _frames(3)

	var npcs: Array[Npc] = []
	for n in get_nodes_in_group("npc"):
		if n is Npc:
			npcs.append(n as Npc)
	npcs.sort_custom(func(a: Npc, b: Npc): return a.npc_id < b.npc_id)
	if npcs.is_empty():
		push_error("threat_shot: no story NPCs found")
		quit(1)
		return

	var cam := Camera3D.new()
	cam.name = "ThreatShotCam"
	cam.fov = 42.0
	cam.near = 0.05
	main.add_child(cam)
	cam.make_current()

	for npc in npcs:
		_place_player_far(player, npc, terrain)
		await _settle_all(npcs)
		var right := npc.global_transform.basis.x
		right.y = 0.0
		if right.length() < 0.01:
			right = Vector3(1.0, 0.0, 0.0)
		right = right.normalized()
		var eye := npc.global_position + right * CAM_DISTANCE + Vector3.UP * CAM_HEIGHT
		var target := npc.global_position + Vector3.UP * TARGET_HEIGHT
		if terrain != null and terrain.data != null:
			var gh: float = terrain.data.get_height(Vector3(eye.x, 0.0, eye.z))
			if is_finite(gh):
				eye.y = maxf(eye.y, gh + CAM_HEIGHT)
		cam.global_position = eye
		cam.look_at(target, Vector3.UP)
		await _steps(4)
		var calm_m := await _capture(cam, out_dir, "threat_%s_calm" % npc.npc_id, npc, "calm")

		var stub := EnemyStub.new()
		stub.name = "ThreatShotEnemy"
		stub.state = "chase"
		stub.health = 10.0
		stub.add_to_group("enemy")
		main.add_child(stub)
		var front := -npc.global_transform.basis.z
		front.y = 0.0
		front = front.normalized() if front.length() > 0.01 else Vector3(0.0, 0.0, -1.0)
		stub.global_position = npc.global_position + front * 6.0
		for i in MAX_GUARD_FRAMES:
			if npc.threat != null and npc.threat.is_guarded() and npc.threat.guarded_weight > 0.98:
				break
			await physics_frame
		await _steps(4)
		var guard_m := await _capture(cam, out_dir, "threat_%s_guarded" % npc.npc_id, npc, "guarded")
		var px_c: Dictionary = calm_m.get("px", {})
		var px_g: Dictionary = guard_m.get("px", {})
		var head_c := (px_c.get("head", Vector2.ZERO) as Vector2)
		var head_g := (px_g.get("head", Vector2.ZERO) as Vector2)
		var foot_c := (px_c.get("foot_l", Vector2.ZERO) as Vector2)
		var foot_g := (px_g.get("foot_l", Vector2.ZERO) as Vector2)
		var min_x := 99999.0
		var max_x := -99999.0
		var min_y := 99999.0
		var max_y := -99999.0
		for yv in [head_g.y, foot_g.y]:
			min_y = minf(min_y, float(yv) - 60.0)
			max_y = maxf(max_y, float(yv) + 40.0)
		min_x = minf(head_g.x, foot_g.x) - 140.0
		max_x = maxf(head_g.x, foot_g.x) + 140.0
		var rect := Rect2i(int(maxf(0.0, min_x)), int(maxf(0.0, min_y)), int(maxf(1.0, minf(1279.0, max_x) - maxf(0.0, min_x))), int(maxf(1.0, minf(719.0, max_y) - maxf(0.0, min_y))))
		var diff := _diff_in(calm_m.img as Image, guard_m.img as Image, rect)
		var head_drop := head_g.y - head_c.y
		var foot_shift := absf(foot_g.y - foot_c.y)
		print("threat_shot: %s  pose_check head_drop_px=%.1f  foot_shift_px=%.1f  changed=%.3f" % [npc.npc_id, head_drop, foot_shift, diff])
		var pose_ok := head_drop > 2.0 and foot_shift <= 4.0 and diff > 0.01
		if not pose_ok:
			push_warning("threat_shot: %s guarded pose looks wrong (head_drop=%.1f foot_shift=%.1f changed=%.3f)" % [npc.npc_id, head_drop, foot_shift, diff])

		var old_calm := npc.threat.calm_after
		npc.threat.calm_after = 0.4
		stub.state = "idle"
		for i in 120:
			if not npc.threat.is_guarded() and npc.threat.guarded_weight <= 0.001:
				break
			await physics_frame
		await _steps(4)
		await _capture(cam, out_dir, "threat_%s_calm_after" % npc.npc_id, npc, "calm_after")
		npc.threat.calm_after = old_calm
		stub.queue_free()
		await _steps(3)
	quit(0)
