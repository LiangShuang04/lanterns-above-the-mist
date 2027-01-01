extends SceneTree
## Story 014/015 attack strips (windowed):
##   godot --path . --script res://tools/attack_strips.gd -- <out_dir> <label> [weapon_id]
## Saves 8 side-on, 8 over-the-shoulder and 8 front-on frames per attack (light, heavy).
## Uses the player's attack_motion hook when player.gd has one; otherwise it
## drives AttackMotion itself on the real Player and WeaponVisuals nodes.
## Do not run it headless: the capture needs the windowed viewport texture.

const AttackMotion = preload("res://scripts/weapons/attack_motion.gd")
const MAIN_SCENE := "res://scenes/main.tscn"
const SHOTS := 8
const FRAME_DT := 1.0 / 60.0
const ATTACK_RECOVER := 0.36
const LIGHT_CONTACT := 0.28
const HEAVY_CONTACT := 0.52
const TIMEOUT_S := 180.0
const MAX_IDLE_FRAMES := 240
const SETTLE_FRAMES := 14
const HIP_HEIGHT := 1.15
const SIDE_FOV := 50.0
const OTS_FOV := 55.0
const FRONT_FOV := 50.0
const SIDE_LOCAL := Vector3(3.6, 1.15, -0.45)
const SIDE_TARGET := Vector3(0.0, 1.15, -0.45)
const OTS_LOCAL := Vector3(0.55, 1.65, 2.0)
const OTS_TARGET := Vector3(0.05, 1.25, -1.2)
const FRONT_LOCAL := Vector3(0.0, 1.2, -3.4)
const FRONT_TARGET := Vector3(0.0, 1.15, -0.45)
const LABEL_CHARS := "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"
const SPEAR_IDS := ["salvaged_spear", "glass_shard_spear", "rebar_trident"]

class TickCounter extends Node:
	var ticks := 0
	func _physics_process(_delta: float) -> void:
		ticks += 1

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT_S).timeout.connect(func():
		push_error("attack_strips timed out")
		quit(1)
	)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run() -> void:
	var out_dir := "shots_out"
	var label := "attack"
	var weapon_id := "salvaged_spear"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if args.size() > 1 and str(args[1]) != "":
		label = str(args[1])
	if args.size() > 2 and str(args[2]) in SPEAR_IDS:
		weapon_id = str(args[2])
	for c in label:
		if not (c in LABEL_CHARS):
			push_error("attack_strips: label '%s' may only contain letters, digits, '.', '_' and '-'" % label)
			quit(1)
			return
	if not out_dir.begins_with("/") and not out_dir.begins_with("user://") and not out_dir.begins_with("res://"):
		out_dir = ProjectSettings.globalize_path("res://").path_join(out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)

	var main := load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(4)

	var dn := main.get_node_or_null("DayNight")
	if dn and dn.has_method("set_hour"):
		dn.set("paused", true)
		dn.call("set_hour", 16.5)
	var weather := main.get_node_or_null("Weather")
	if weather and weather.has_method("force"):
		weather.call("force", 0.0)
	var gs := root.get_node_or_null("GameState")
	if gs:
		gs.set("autosave_enabled", false)
		gs.set("save_dir", "user://attack_strips_tmp_saves")
		if gs.has_method("reset_progress"):
			gs.call("reset_progress")
	Game.vitals().reset()

	for i in MAX_IDLE_FRAMES:
		var loading := main.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await process_frame
	await _frames(20)

	for layer in root.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	for group in ["enemy", "npc"]:
		for actor in get_nodes_in_group(group):
			if actor.has_method("set_physics_process"):
				actor.set_physics_process(false)
				actor.set_process(false)

	var player := main.get_node("Player") as CharacterBody3D
	var visuals := player.get_node_or_null("WeaponVisuals") as WeaponVisuals
	if visuals == null:
		push_error("attack_strips: no WeaponVisuals on the player")
		quit(1)
		return
	var inv := Game.inventory()
	var rig := player.get_node_or_null("CameraRig")
	if rig:
		rig.set_process(false)
		rig.set_physics_process(false)
	var inter := player.get_node_or_null("Interactor")
	if inter:
		inter.set_physics_process(false)
		if inter.get("prompt") is Label:
			(inter.get("prompt") as Label).visible = false
	player.get_node("Model").rotation.y = 0.0
	player.velocity = Vector3.ZERO
	await _frames(10)
	inv.clear()
	if inv.add(weapon_id, 1) <= 0:
		push_error("attack_strips: could not add %s" % weapon_id)
		quit(1)
		return
	var slot: int = inv.slots.find_custom(func(s): return s.get("id") == weapon_id)
	if slot < 0 or not inv.equip(slot):
		push_error("attack_strips: could not equip %s" % weapon_id)
		quit(1)
		return
	await _frames(12)

	var side_cam := Camera3D.new()
	side_cam.name = "AttackStripSideCamera"
	side_cam.fov = SIDE_FOV
	main.add_child(side_cam)
	var ots_cam := Camera3D.new()
	ots_cam.name = "AttackStripOtsCamera"
	ots_cam.fov = OTS_FOV
	main.add_child(ots_cam)
	var front_cam := Camera3D.new()
	front_cam.name = "AttackStripFrontCamera"
	front_cam.fov = FRONT_FOV
	main.add_child(front_cam)
	_place_camera(side_cam, player, SIDE_LOCAL, SIDE_TARGET, SIDE_FOV)
	_place_camera(ots_cam, player, OTS_LOCAL, OTS_TARGET, OTS_FOV)
	_place_camera(front_cam, player, FRONT_LOCAL, FRONT_TARGET, FRONT_FOV)
	await _frames(6)

	var counter := TickCounter.new()
	counter.name = "AttackStripTicker"
	main.add_child(counter)
	var hooked: bool = FileAccess.file_exists("res://scripts/player.gd") and FileAccess.get_file_as_string("res://scripts/player.gd").contains("attack_motion.gd")
	print("attack_strips: %s into %s (hook=%s)" % [weapon_id, out_dir, str(hooked)])
	var saved := 0
	for action in ["light", "heavy"]:
		var contact := LIGHT_CONTACT if action == "light" else HEAVY_CONTACT
		var times := _sample_times(contact)
		if hooked:
			saved += await _capture_hooked(main, player, counter, action, contact, times, side_cam, ots_cam, front_cam, out_dir, label, weapon_id)
		else:
			saved += await _capture_driven(main, player, visuals, action, contact, times, side_cam, ots_cam, front_cam, out_dir, label, weapon_id)
	print("attack_strips: saved %d frames to %s" % [saved, out_dir])
	quit(0)

func _sample_times(contact: float) -> Array[float]:
	var total := contact + ATTACK_RECOVER
	return [
		0.0,
		contact * 0.35,
		contact * 0.70,
		contact,
		contact + 0.06,
		contact + 0.14,
		contact + 0.24,
		total - 0.01,
	]

func _place_camera(cam: Camera3D, player: CharacterBody3D, local_position: Vector3, local_target: Vector3, fov: float) -> void:
	var model := player.get_node("Model") as Node3D
	var xf := model.global_transform
	cam.fov = fov
	cam.look_at_from_position(xf * local_position, xf * local_target, Vector3.UP)

func _capture_driven(main: Node3D, player: CharacterBody3D, visuals: WeaponVisuals, action: String, contact: float, times: Array[float], side_cam: Camera3D, ots_cam: Camera3D, front_cam: Camera3D, out_dir: String, label: String, weapon_id: String) -> int:
	player.set_physics_process(false)
	player._set_state("idle")
	player.attack_clock = -1.0
	var base_body_y: float = player.body.position.y
	var started: float = float(player.play_attack(action))
	if started <= 0.0 or str(player.get("state")) != "attack":
		push_warning("attack_strips: could not start %s" % action)
		return 0
	var saved := 0
	for i in times.size():
		var t: float = times[i]
		player.attack_clock = t
		player.body.position.y = base_body_y
		var targets: Dictionary = {}
		for n in player.parts:
			targets[n] = Vector3.ZERO
		AttackMotion.pose(player, targets, FRAME_DT)
		_apply_targets(player, targets)
		player.call("_feet", FRAME_DT, 0.0, 1.0)
		AttackMotion.post_pose(player)
		visuals._physics_process(FRAME_DT)
		var side_path := out_dir.path_join("%s_%s_%s_side_%d.png" % [label, weapon_id, action, i + 1])
		var ots_path := out_dir.path_join("%s_%s_%s_ots_%d.png" % [label, weapon_id, action, i + 1])
		main.process_mode = Node.PROCESS_MODE_DISABLED
		await process_frame
		await process_frame
		side_cam.make_current()
		await RenderingServer.frame_post_draw
		if _save(root.get_viewport().get_texture().get_image(), side_path):
			saved += 1
		ots_cam.make_current()
		await RenderingServer.frame_post_draw
		if _save(root.get_viewport().get_texture().get_image(), ots_path):
			saved += 1
		var front_path := out_dir.path_join("%s_%s_%s_front_%d.png" % [label, weapon_id, action, i + 1])
		front_cam.make_current()
		await RenderingServer.frame_post_draw
		if _save(root.get_viewport().get_texture().get_image(), front_path):
			saved += 1
		main.process_mode = Node.PROCESS_MODE_INHERIT
	side_cam.make_current()
	player.body.position.y = base_body_y
	return saved

func _capture_hooked(main: Node3D, player: CharacterBody3D, counter: TickCounter, action: String, contact: float, times: Array[float], side_cam: Camera3D, ots_cam: Camera3D, front_cam: Camera3D, out_dir: String, label: String, weapon_id: String) -> int:
	main.process_mode = Node.PROCESS_MODE_INHERIT
	player.set_physics_process(true)
	for i in MAX_IDLE_FRAMES:
		await process_frame
		if str(player.get("state")) == "idle" and player.is_on_floor():
			break
	await _frames(SETTLE_FRAMES)
	var started: float = float(player.play_attack(action))
	if started <= 0.0 or str(player.get("state")) != "attack":
		push_warning("attack_strips: could not start %s" % action)
		return 0
	var hz := float(Engine.physics_ticks_per_second)
	var start_tick := counter.ticks
	var saved := 0
	for i in times.size():
		var target_tick := start_tick + int(round(times[i] * hz))
		while counter.ticks < target_tick:
			await process_frame
		main.process_mode = Node.PROCESS_MODE_DISABLED
		await process_frame
		await process_frame
		await RenderingServer.frame_post_draw
		side_cam.make_current()
		await RenderingServer.frame_post_draw
		var side_path := out_dir.path_join("%s_%s_%s_side_%d.png" % [label, weapon_id, action, i + 1])
		if _save(root.get_viewport().get_texture().get_image(), side_path):
			saved += 1
		ots_cam.make_current()
		await RenderingServer.frame_post_draw
		var ots_path := out_dir.path_join("%s_%s_%s_ots_%d.png" % [label, weapon_id, action, i + 1])
		if _save(root.get_viewport().get_texture().get_image(), ots_path):
			saved += 1
		front_cam.make_current()
		await RenderingServer.frame_post_draw
		var front_path := out_dir.path_join("%s_%s_%s_front_%d.png" % [label, weapon_id, action, i + 1])
		if _save(root.get_viewport().get_texture().get_image(), front_path):
			saved += 1
		main.process_mode = Node.PROCESS_MODE_INHERIT
	side_cam.make_current()
	return saved

func _apply_targets(player: CharacterBody3D, targets: Dictionary) -> void:
	var parts: Dictionary = player.parts
	var rests: Dictionary = player.rests
	for n in targets:
		if not parts.has(n):
			continue
		var p: Node3D = parts[n]
		var rest: Transform3D = rests[n]
		var e: Vector3 = targets[n]
		var goal: Quaternion = rest.basis.get_rotation_quaternion() * Quaternion.from_euler(e)
		p.transform = Transform3D(Basis(goal), rest.origin)

func _save(img: Image, path: String) -> bool:
	if img == null:
		push_warning("attack_strips: null viewport image for %s" % path)
		return false
	if img.save_png(path) != OK:
		push_warning("attack_strips: could not write %s" % path)
		return false
	print("attack_strips: %s mean=%.3f" % [path, _mean_lum(img)])
	return true

func _mean_lum(img: Image) -> float:
	var total := 0.0
	var n := 0
	for y in range(0, img.get_height(), 8):
		for x in range(0, img.get_width(), 8):
			var c := img.get_pixel(x, y)
			total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			n += 1
	return total / maxf(1.0, float(n))
