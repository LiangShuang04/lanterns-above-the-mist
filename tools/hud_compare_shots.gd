extends SceneTree
## Before/after HUD capture for the HUD redesign (story 010). Run with a window, not --headless:
##   godot --path . --script res://tools/hud_compare_shots.gd -- <out_dir> <label>
## Saves six files, <label>_{calm,fight,night}_{1280x720,1920x1080}.png, and prints one line
## per saved file with its size:
##   calm   the opening view in the afternoon light, vitals full, nothing happening
##   fight  real enemies beside the player (Spawner.make_enemy), a real melee hit with a
##          damage number, damaged enemy and player bars, a hit arc from a side hit, a
##          spell on cooldown, a tracked quest and a toast
##   night  the calm view again at 23:30 (DayNight paused, hour set by hand)
## Only public APIs are used, so the same command runs unchanged after the redesign.
## Nothing is written to the real save or options: scripted runs disable the autosave
## (GameState._ready) and no GameOptions value is touched here.

const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1920, 1080)]
const TOAST_TEXT := "The mist thins and the ward-stones hum along the lantern path."

var _out := ""
var _label := ""
var _failures := 0
var _main: Node3D
var _hud: Hud
var _player: CharacterBody3D
var _rig: Node3D
var _dn: DamageNumbers
var _hd: HitDirection
var _uid := 0
var _def: Dictionary = {}
var _enemies: Array[Node3D] = []
var _arc_from := Vector3.ZERO

func _init() -> void:
	create_timer(150.0).timeout.connect(func():
		push_error("hud_compare_shots timed out")
		quit(1))
	call_deferred("_run")

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		_failures += 1

func _wait_until(cond: Callable, max_frames := 300) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await process_frame
	return false

func _flat(v: Vector3) -> Vector3:
	v.y = 0.0
	return v.normalized() if v.length_squared() > 0.000001 else Vector3.FORWARD

func _pick_def() -> Dictionary:
	for d in Spawner.definitions():
		if d is Dictionary and str((d as Dictionary).get("id", "")) == "dust_reaver":
			return (d as Dictionary).duplicate(true)
	for d in Spawner.definitions():
		if d is Dictionary and float((d as Dictionary).get("health", 0.0)) >= 60.0:
			return (d as Dictionary).duplicate(true)
	return {}

func _spawn_enemy(at: Vector3, face: Vector3) -> Node3D:
	_uid += 1
	var uid := "hud_compare_%d#%d" % [int(Time.get_ticks_usec()) % 1000000, _uid]
	var enemy: WastelandEnemy = Spawner.make_enemy(_def, uid, at, _main)
	if enemy == null:
		return null
	enemy.set_physics_process(false)
	enemy.set_process(false)
	enemy.global_position = at
	enemy.home = at
	var to := face - at
	to.y = 0.0
	if enemy.model != null and to.length_squared() > 0.001:
		enemy.model.rotation.y = atan2(-to.normalized().x, -to.normalized().z)
	return enemy

func _hide_map_banners() -> void:
	var data: Node = _main.get_node_or_null("MapData")
	if data == null:
		return
	for part_name in ["travel", "discoveries"]:
		var part: Object = data.get(part_name)
		if part is Node:
			(part as Node).set_process(false)
			var b: Variant = part.get("banner")
			if b is CanvasItem:
				(b as CanvasItem).visible = false
				(b as CanvasItem).modulate.a = 0.0

func _save(path: String, sz: Vector2i) -> void:
	await _frames(2)
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	var bytes := FileAccess.get_size(path) if err == OK else -1
	_check(err == OK and img.get_width() == sz.x and img.get_height() == sz.y,
		"saved %s  %dx%d  %d bytes" % [path, img.get_width(), img.get_height(), bytes])

func _capture_scene(scene: String) -> void:
	for sz in SIZES:
		root.size = sz
		await _frames(12)
		if scene == "fight":
			# a fresh arc, vignette and toast in front of every capture
			Game.vitals().health = 42.0
			Game.vitals().damage(9.0, _arc_from)
			_hud.toast(TOAST_TEXT)
			await _frames(4)
		var tag := "%dx%d" % [sz.x, sz.y]
		await _save("%s/%s_%s_%s.png" % [_out, _label, scene, tag], sz)

func _setup_fight() -> void:
	var cam := root.get_viewport().get_camera_3d()
	if cam == null:
		_check(false, "no camera to face the fight")
		return
	var fwd := _flat(-cam.global_basis.z)
	var right := _flat(fwd.cross(Vector3.UP))
	var base := _player.global_position
	var mfwd := fwd
	var model := _player.get_node_or_null("Model") as Node3D
	if model != null:
		mfwd = _flat(-model.global_basis.z)
	var melee := _spawn_enemy(base + mfwd * 0.82, base)
	_check(melee != null, "spawned a real enemy in melee reach")
	if melee != null:
		_enemies.append(melee)
	for off in [fwd * 3.0 - right * 1.9, fwd * 3.4]:
		var e := _spawn_enemy(base + off, base)
		_check(e != null, "spawned a real enemy for the bars")
		if e != null:
			_enemies.append(e)
	var side := _spawn_enemy(base + right * 4.0 + fwd * 0.4, base)
	_check(side != null, "spawned a real enemy at the side for the arc")
	if side != null:
		_arc_from = side.global_position
		_enemies.append(side)
	await _frames(2)
	var combat := _player.get_node_or_null("PlayerCombat") as PlayerCombat
	_check(combat != null, "player has PlayerCombat")
	if combat != null and melee != null:
		var hp := float(melee.get("health"))
		var started: bool = combat.begin_attack("light")
		_check(started, "player begins a real light attack")
		var landed := func() -> bool:
			return is_instance_valid(melee) and float(melee.get("health")) < hp and _dn.alive_count() > 0
		var hit := await _wait_until(landed, 240)
		_check(hit, "melee blow landed: health %.0f -> %.0f, a damage number is alive" % [hp, float(melee.get("health"))])
	_dn.set_process(false)
	var spells: Node = Game.spells()
	if spells != null:
		var raw: Variant = spells.call("hotbar_slots")
		if raw is Array:
			for i in (raw as Array).size():
				var d: Dictionary = (raw as Array)[i]
				if not d.is_empty() and float(d.get("cooldown", 0.0)) > 0.0:
					spells.call("start_cooldown", i, 60.0)
					_check(true, "spell on cooldown: slot %d %s" % [i, str(d.get("name", ""))])
					break
	var st := Game.state()
	var quest_id := ""
	if st != null:
		var q: Object = st.get("quests")
		if q != null and q.has_method("start"):
			for id in QuestLog.defs().keys():
				if bool(q.call("start", str(id))):
					quest_id = str(id)
					break
	_check(quest_id != "", "quest tracked: %s" % quest_id)
	_hud.toast(TOAST_TEXT)

func _finish_fight() -> void:
	for e in _enemies:
		if is_instance_valid(e):
			e.queue_free()
	_enemies.clear()
	_dn.set_process(true)
	_dn.clear()
	_hd.clear_all()

func _report() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	Game.vitals().reset()
	for scene in ["calm", "fight", "night"]:
		for sz in SIZES:
			var tag := "%dx%d" % [sz.x, sz.y]
			var path := "%s/%s_%s_%s.png" % [_out, _label, scene, tag]
			_check(FileAccess.file_exists(path), "expected file %s" % path)
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	await _frames(2)
	current_scene = null
	print("shots saved to %s  (%d failure(s))" % [_out, _failures])
	quit(0 if _failures == 0 else 1)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_out = args[0] if args.size() > 0 else "user://hud_compare_shots"
	_label = args[1] if args.size() > 1 else "hud"
	DirAccess.make_dir_recursive_absolute(_out)
	root.size = SIZES[0]
	_main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(_main)
	current_scene = _main
	await _frames(60)
	for i in 600:
		if _main.get_node_or_null("HUD") != null and _main.get_node_or_null("Enemies") != null:
			break
		await process_frame
	await _frames(40)
	await create_timer(0.4).timeout
	var loading := _main.get_node_or_null("Loading")
	if loading != null:
		loading.queue_free()
	await _frames(3)
	_hud = _main.get_node_or_null("HUD") as Hud
	_player = _main.get_node_or_null("Player") as CharacterBody3D
	_rig = _main.get_node_or_null("Player/CameraRig") as Node3D
	if _hud == null or _player == null or _rig == null:
		push_error("hud_compare_shots: HUD, player or camera rig missing")
		quit(1)
		return
	for c in _hud.root.get_children():
		if c is DamageNumbers:
			_dn = c as DamageNumbers
		elif c is HitDirection:
			_hd = c as HitDirection
	if _dn == null or _hd == null:
		push_error("hud_compare_shots: HUD is missing DamageNumbers or HitDirection")
		quit(1)
		return
	var st := Game.state()
	if st != null:
		st.set_physics_process(false)
		st.set_process(false)
	for e in get_nodes_in_group("enemy"):
		e.set_physics_process(false)
		e.set_process(false)
	_def = _pick_def()
	if _def.is_empty():
		push_error("hud_compare_shots: no enemy definition available")
		quit(1)
		return
	print("real enemy: %s (%s, %.0f hp)" % [str(_def.get("id", "")), str(_def.get("name", "")), float(_def.get("health", 0.0))])
	var weather: Node = _main.get_node_or_null("Weather")
	if weather != null and weather.has_method("force"):
		weather.call("force", 0.0)
	var dn: Node = _main.get_node_or_null("DayNight")
	if dn != null and dn.has_method("set_hour"):
		dn.set("paused", true)
		dn.call("set_hour", 16.5)
	_hide_map_banners()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	Game.vitals().reset()
	Game.spells().reset()
	_player.global_position = Vector3(0.0, 0.08, 0.0)
	_player.velocity = Vector3.ZERO
	_rig.set("yaw", 0.0)
	_rig.set("pitch", 0.0)
	var model := _player.get_node_or_null("Model") as Node3D
	if model != null:
		model.rotation.y = 0.0
	await _frames(12)
	await _capture_scene("calm")
	await _setup_fight()
	await _capture_scene("fight")
	await create_timer(2.2).timeout
	_finish_fight()
	Game.vitals().reset()
	var spells: Node = Game.spells()
	if spells != null and spells.has_method("clear_cooldowns"):
		spells.call("clear_cooldowns")
	if dn != null and dn.has_method("set_hour"):
		dn.call("set_hour", 23.5)
	await _frames(30)
	await create_timer(1.0).timeout   # let the zone banner reach full opacity in the night shot
	await _capture_scene("night")
	await _report()