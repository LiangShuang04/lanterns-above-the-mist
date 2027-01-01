extends SceneTree
## Windowed swing screenshots for story 010:
##   godot --path . --script res://tools/swing_shots.gd -- <out_dir> <label>
## Loads main.tscn (no autosave, like tools/hold_shots.gd), hides every
## CanvasLayer, equips rusty_rapier and saves 6 evenly spaced fixed side-on
## frames each of a light swing, a heavy swing and one spell cast as
## <label>_<light|heavy|cast>_<1..6>.png. Uses only APIs that exist on main too.
## Do not run it headless: the capture needs the windowed viewport texture.

const MAIN_SCENE := "res://scenes/main.tscn"
const MoveKit = preload("res://scripts/character/move_kit.gd")
const WEAPON_ID := "rusty_rapier"
const HIP_HEIGHT := 1.05
const SHOT_DISTANCE := 2.5
const SHOT_FOV := 50.0
const SHOTS := 6
const TIMEOUT_S := 150.0
const ATTACK_RECOVER := 0.36
const CAST_FALLBACK_KIND := "bolt"
const ACTIONS := ["light", "heavy", "cast"]
const MAX_IDLE_FRAMES := 240
const SETTLE_FRAMES := 14
const LABEL_CHARS := "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"

class TickCounter extends Node:
	var ticks := 0
	func _physics_process(_delta: float) -> void:
		ticks += 1

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT_S).timeout.connect(func():
		push_error("swing_shots timed out")
		quit(1)
	)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run() -> void:
	var out_dir := "shots_out"
	var label := "swing"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if args.size() > 1 and str(args[1]) != "":
		label = str(args[1])
	for c in label:
		if not (c in LABEL_CHARS):
			push_error("swing_shots: label '%s' may only contain letters, digits, '.', '_' and '-'" % label)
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
		gs.set("save_dir", "user://swing_shots_tmp_saves")
		if gs.has_method("reset_progress"):
			gs.call("reset_progress")
	Game.vitals().reset()

	# Wait for the loading overlay to finish and fade away.
	for i in MAX_IDLE_FRAMES:
		var loading := main.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await process_frame
	await _frames(20)

	# Hide every overlay (HUD, pack screen, toasts, hints) and freeze the world's
	# spawned enemies and NPCs so nothing wanders into or attacks during a shot.
	for layer in root.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	for group in ["enemy", "npc"]:
		for actor in get_nodes_in_group(group):
			if actor.has_method("set_physics_process"):
				actor.set_physics_process(false)
				actor.set_process(false)

	var player := main.get_node("Player") as CharacterBody3D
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
	if inv.add(WEAPON_ID, 1) <= 0:
		push_warning("swing_shots: could not add %s" % WEAPON_ID)
	var slot: int = inv.slots.find_custom(func(s): return s.get("id") == WEAPON_ID)
	if slot < 0 or not inv.equip(slot):
		push_warning("swing_shots: could not equip %s" % WEAPON_ID)
	await _frames(12)

	# A dedicated fixed side-on shot camera; never moved after this.
	var cam := Camera3D.new()
	cam.name = "SwingShotCamera"
	cam.fov = SHOT_FOV
	main.add_child(cam)
	var focus := player.global_position + Vector3.UP * HIP_HEIGHT
	cam.look_at_from_position(player.global_position + Vector3.UP * HIP_HEIGHT + Vector3(SHOT_DISTANCE, 0.0, 0.0), focus, Vector3.UP)
	cam.make_current()
	await _frames(6)

	var counter := TickCounter.new()
	counter.name = "SwingShotTicker"
	main.add_child(counter)
	var hz := float(Engine.physics_ticks_per_second)
	print("swing_shots: %s into %s" % [WEAPON_ID, out_dir])
	for action in ACTIONS:
		await _capture_action(main, player, counter, action, hz, out_dir, label)
	print("swing_shots: saved %d %s to %s" % [SHOTS * ACTIONS.size(), label, out_dir])
	quit(0)

func _capture_action(main: Node3D, player: CharacterBody3D, counter: TickCounter, action: String, hz: float, out_dir: String, label: String) -> void:
	main.process_mode = Node.PROCESS_MODE_INHERIT
	for i in MAX_IDLE_FRAMES:
		await process_frame
		if str(player.get("state")) == "idle" and player.is_on_floor():
			break
	await _frames(SETTLE_FRAMES)
	var started := false
	var duration := 0.0
	var release := 0.0
	if action == "cast":
		started = _trigger_cast(player) and str(player.get("state")) == "cast"
		release = float(player.get("cast_release"))
		if release <= 0.0:
			release = MoveKit.cast_time(CAST_FALLBACK_KIND)
		duration = release + MoveKit.CAST_RECOVER
	else:
		var r: Variant = player.call("play_attack", action)
		var contact := 0.0
		if r is float or r is int:
			contact = float(r)
		started = contact > 0.0 and str(player.get("state")) == "attack"
		duration = contact + ATTACK_RECOVER
	if not started:
		push_warning("swing_shots: could not start %s" % action)
		return
	var start_tick := counter.ticks
	var ticks := _sample_cast_ticks(duration, release, hz) if action == "cast" else _sample_ticks(duration, hz)
	for i in ticks.size():
		var target: int = start_tick + ticks[i]
		while counter.ticks < target:
			await process_frame
		await _capture(main, out_dir.path_join("%s_%s_%d.png" % [label, action, i + 1]))

func _trigger_cast(player: CharacterBody3D) -> bool:
	Game.vitals().reset()
	var spells := Game.spells()
	if spells != null and spells.has_method("clear_cooldowns"):
		spells.call("clear_cooldowns")
	var caster := player.get_node_or_null("SpellCaster")
	if caster != null and caster.has_method("cast"):
		if bool(caster.call("cast", 0, false)) and str(player.get("state")) == "cast":
			return true
	if player.has_method("play_cast"):
		var r: Variant = player.call("play_cast", CAST_FALLBACK_KIND)
		if (r is float or r is int) and float(r) > 0.0:
			return true
	return false

func _sample_cast_ticks(duration: float, release: float, hz: float) -> Array[int]:
	# Six cast frames: two in the wind-up (hand drawn back, no flame at the belt), the
	# forward swing, the release itself (hand outstretched, glow/sparrows at the palm),
	# 0.08 s after release (glow fading, birds in flight) and the settle.
	var last := maxi(SHOTS, int(floor(duration * hz)))
	var times: Array[float] = [release * 0.12, release * 0.45, release * 0.78, release, release + 0.08, duration - 0.03]
	var out: Array[int] = []
	for t in times:
		var tick := clampi(int(round(t * hz)), 1, last)
		if not out.is_empty() and tick <= out[-1]:
			tick = out[-1] + 1
		out.append(tick)
	return out

func _sample_ticks(duration: float, hz: float) -> Array[int]:
	var total := int(floor(duration * hz))
	var first := 1
	var last := maxi(first + SHOTS - 1, total - 1)
	var out: Array[int] = []
	for i in SHOTS:
		var tick := int(round(lerpf(float(first), float(last), float(i) / float(SHOTS - 1))))
		if i > 0 and tick <= out[i - 1]:
			tick = out[i - 1] + 1
		out.append(tick)
	return out

func _capture(main: Node3D, path: String) -> void:
	main.process_mode = Node.PROCESS_MODE_DISABLED
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	main.process_mode = Node.PROCESS_MODE_INHERIT
	if img == null:
		push_warning("swing_shots: null viewport image for %s" % path)
		return
	if img.save_png(path) != OK:
		push_warning("swing_shots: could not write %s" % path)
		return
	print("swing_shots: %s %dx%d mean=%.3f" % [path, img.get_width(), img.get_height(), _mean_lum(img)])

func _mean_lum(img: Image) -> float:
	if img == null:
		return 0.0
	var total := 0.0
	var n := 0
	for y in range(0, img.get_height(), 8):
		for x in range(0, img.get_width(), 8):
			var c := img.get_pixel(x, y)
			total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			n += 1
	return total / maxf(1.0, float(n))
