extends SceneTree
## Windowed real-fight capture for story 008 (run with a window, not --headless):
##   godot --path . --script res://tools/fight_shots.gd -- <out_dir>
## Loads main.tscn, teleports the player to open ground, spawns REAL enemies of the game
## beside the player through Spawner.make_enemy, has the player really hit them with
## PlayerCombat melee and a SpellCaster spell, has the player really take hits from a side
## and from behind through Game.vitals().damage(amount, attacker_position), and saves
## 1280x720 PNGs: hit.png, several_numbers.png, arc_side.png, arc_behind.png.
## No screen shake is added anywhere (the camera and HUD root transforms are checked).

var _main: Node3D
var _hud: Hud
var _player: CharacterBody3D
var _cam: Camera3D
var _rig: Node3D
var _dn: DamageNumbers
var _hd: HitDirection
var _out := ""
var _failures := 0
var _uid := 0
var _def: Dictionary = {}

func _init() -> void:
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

func _shot(path: String) -> Image:
	await _frames(2)
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	_check(err == OK and img.get_width() == 1280 and img.get_height() == 720, "shot %s  %dx%d" % [path, img.get_width(), img.get_height()])
	return img

func _damaged_count(crowd: Array[Node3D], before: Array[float]) -> int:
	var n := 0
	for i in crowd.size():
		if float(crowd[i].get("health")) < before[i]:
			n += 1
	return n

func _enemy_def(id: String) -> Dictionary:
	for d in Spawner.definitions():
		if d is Dictionary and str((d as Dictionary).get("id", "")) == id:
			return (d as Dictionary).duplicate(true)
	return {}

func _spawn_enemy(at: Vector3, face: Vector3) -> Node3D:
	_uid += 1
	var uid := "fight_shots_%d#%d" % [int(Time.get_ticks_usec()) % 1000000, _uid]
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

func _flat(v: Vector3) -> Vector3:
	v.y = 0.0
	return v.normalized() if v.length_squared() > 0.000001 else Vector3.FORWARD

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_out = args[0] if args.size() > 0 else "user://fight_shots"
	DirAccess.make_dir_recursive_absolute(_out)
	root.size = Vector2i(1280, 720)
	var opts := GameOptions.instance()
	if opts != null:
		opts.set_option("damage_numbers", true, false)
		opts.set_option("colorblind_markers", false, false)

	_main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(_main)
	current_scene = _main
	await _frames(30)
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

	var st := Game.state()
	if st != null:
		st.set_physics_process(false)
		st.set_process(false)
	_hud = _main.get_node_or_null("HUD") as Hud
	_player = _main.get_node_or_null("Player") as CharacterBody3D
	_cam = root.get_viewport().get_camera_3d()
	_rig = _main.get_node_or_null("Player/CameraRig") as Node3D
	if _hud == null or _player == null or _cam == null:
		push_error("fight_shots: HUD, player or camera missing")
		quit(1)
		return
	for c in _hud.root.get_children():
		if c is DamageNumbers:
			_dn = c as DamageNumbers
		elif c is HitDirection:
			_hd = c as HitDirection
	if _dn == null or _hd == null:
		push_error("fight_shots: HUD is missing DamageNumbers or HitDirection (Hud._ready)")
		quit(1)
		return
	# Freeze the world's far spawned enemies so only the near, real enemies act in the shots.
	for e in get_nodes_in_group("enemy"):
		if e.has_method("set_physics_process"):
			e.set_physics_process(false)
			e.set_process(false)
	_def = _enemy_def("dust_reaver")
	if _def.is_empty():
		for d in Spawner.definitions():
			if d is Dictionary and float(d.get("health", 0.0)) >= 60.0:
				_def = (d as Dictionary).duplicate(true)
				break
	if _def.is_empty():
		push_error("fight_shots: no enemy definition available")
		quit(1)
		return
	print("real enemy: %s (%s, %.0f hp)" % [str(_def.get("id", "")), str(_def.get("name", "")), float(_def.get("health", 0.0))])

	# Open ground at the start: the player, camera and model face -Z, camera yaw 0.
	Game.vitals().reset()
	Game.spells().reset()
	_player.global_position = Vector3(0.0, 0.08, 0.0)
	_player.velocity = Vector3.ZERO
	if _rig != null:
		_rig.set("yaw", 0.0)
		_rig.set("pitch", 0.0)
		if _rig.has_method("_update_rotation"):
			_rig.call("_update_rotation")
	var model := _player.get_node_or_null("Model") as Node3D
	if model != null:
		model.rotation.y = 0.0
	await _frames(12)
	_cam = root.get_viewport().get_camera_3d()
	var fwd := _flat(-_cam.global_basis.z)
	var right := _flat(fwd.cross(Vector3.UP))
	var mfwd := fwd
	if model != null:
		mfwd = _flat(-model.global_basis.z)
	print("facing: camera %s, model %s" % [str(fwd), str(mfwd)])

	# --- 1. melee: PlayerCombat light attack really hits a real enemy next to the player ---
	_dn.clear()
	_hd.clear_all()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await _frames(3)
	_check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "mouse captured for real player combat")
	var combat := _player.get_node_or_null("PlayerCombat") as PlayerCombat
	_check(combat != null, "player has PlayerCombat")
	var melee := _spawn_enemy(_player.global_position + mfwd * 0.82, _player.global_position)
	_check(melee != null, "spawned a real enemy in melee reach")
	if combat == null or melee == null:
		_finish()
		return
	await _frames(2)
	var melee_hp := float(melee.get("health"))
	var started := combat.begin_attack("light")
	_check(started, "player begins a real light melee attack (PlayerCombat.begin_attack)")
	var melee_hit := await _wait_until(func(): return float(melee.get("health")) < melee_hp and _dn.alive_count() > 0, 240)
	_check(melee_hit, "melee blow landed: enemy health %.0f -> %.0f, damage numbers %d" % [melee_hp, float(melee.get("health")), _dn.alive_count()])
	var melee_slot: DamageNumbers.Number = null
	for n in _dn.numbers:
		if n.alive:
			melee_slot = n
			break
	print("hit.png: number=%s size=%.1f" % [str(melee_slot.shown) if melee_slot != null else "-", melee_slot.size if melee_slot != null else 0.0])
	await _shot("%s/hit.png" % _out)
	melee.queue_free()
	await create_timer(1.0).timeout
	_dn.clear()
	await _frames(2)

	# --- 2. spell: Tide Bell (SpellCaster slot 1) really hits several real enemies at once ---
	Game.vitals().reset()
	Game.spells().reset()
	if _rig != null:
		_rig.set("yaw", 0.0)
		_rig.set("pitch", 0.0)
		if _rig.has_method("_update_rotation"):
			_rig.call("_update_rotation")
	await _frames(3)
	var caster := _player.get_node_or_null("SpellCaster") as SpellCaster
	_check(caster != null, "player has SpellCaster")
	var crowd: Array[Node3D] = []
	for offset in [fwd * 3.0 - right * 1.9, fwd * 3.4, fwd * 3.0 + right * 1.9]:
		var e := _spawn_enemy(_player.global_position + offset, _player.global_position)
		_check(e != null, "spawned a real enemy for the spell (at %s)" % str(offset))
		if e != null:
			crowd.append(e)
	if caster == null or crowd.is_empty():
		_finish()
		return
	await _frames(2)
	var hp_before: Array[float] = []
	for e in crowd:
		hp_before.append(float(e.get("health")))
	var spell_started: bool = caster.cast(1)
	_check(spell_started, "player begins a real Tide Bell cast (SpellCaster.cast(1))")
	var spell_hit := await _wait_until(func(): return _damaged_count(crowd, hp_before) >= 1 and _dn.alive_count() >= 2, 360)
	var damaged := _damaged_count(crowd, hp_before)
	_check(spell_hit and damaged >= 2, "spell hit %d real enemies, damage numbers alive %d" % [damaged, _dn.alive_count()])
	for i in crowd.size():
		print("  %s health %.0f -> %.0f" % [str(_def.get("id", "")), hp_before[i], float(crowd[i].get("health"))])
	await _shot("%s/several_numbers.png" % _out)
	_dn.clear()
	await _frames(2)

	# --- 3. real hits from a side and from behind: enemy placed there, Vitals.damage(dmg, pos) ---
	_hd.clear_all()
	_hd.set_process(false)
	Game.vitals().reset()
	var side_enemy := _spawn_enemy(_player.global_position + right * 4.0 + fwd * 0.4, _player.global_position)
	_check(side_enemy != null, "real enemy stands to the player's side")
	if side_enemy == null:
		_finish()
		return
	await _frames(3)
	var cam_before := _cam.global_transform
	var hud_pos := _hud.root.position
	var hud_scale := _hud.root.scale
	Game.vitals().health = 100.0
	Game.vitals().damage(12.0, side_enemy.global_position)
	await _frames(2)
	_hd._process(0.05)
	var side_angle := _hd.arc_angle(_hd.active_count() - 1) if _hd.active_count() > 0 else 0.0
	_check(_hd.active_count() >= 1 and absf(side_angle - 90.0) <= 10.0, "hit from the side: arc at %.1f deg (expected 90)" % side_angle)
	_hd.set_process(false)
	await _shot("%s/arc_side.png" % _out)
	var cam_shift := _cam.global_transform.origin.distance_to(cam_before.origin)
	var cam_turn := _cam.global_transform.basis.get_rotation_quaternion().angle_to(cam_before.basis.get_rotation_quaternion())
	_check(_hud.root.position.is_equal_approx(hud_pos) and _hud.root.scale.is_equal_approx(hud_scale) and cam_shift < 0.05 and cam_turn < 0.02, "no screen shake: HUD root fixed, camera moved %.3f m / turned %.3f rad" % [cam_shift, cam_turn])

	_hd.clear_all()
	_hd.set_process(false)
	var behind_enemy := _spawn_enemy(_player.global_position - fwd * 4.0 + right * 0.4, _player.global_position)
	_check(behind_enemy != null, "real enemy stands behind the player")
	if behind_enemy == null:
		_finish()
		return
	await _frames(3)
	cam_before = _cam.global_transform
	Game.vitals().health = 100.0
	Game.vitals().damage(15.0, behind_enemy.global_position)
	await _frames(2)
	_hd._process(0.05)
	var back_angle := _hd.arc_angle(_hd.active_count() - 1) if _hd.active_count() > 0 else 0.0
	_check(_hd.active_count() >= 1 and absf(absf(back_angle) - 180.0) <= 10.0, "hit from behind: arc at %.1f deg (expected 180)" % back_angle)
	_hd.set_process(false)
	await _shot("%s/arc_behind.png" % _out)
	cam_shift = _cam.global_transform.origin.distance_to(cam_before.origin)
	cam_turn = _cam.global_transform.basis.get_rotation_quaternion().angle_to(cam_before.basis.get_rotation_quaternion())
	_check(_hud.root.position.is_equal_approx(hud_pos) and _hud.root.scale.is_equal_approx(hud_scale) and cam_shift < 0.05 and cam_turn < 0.02, "no screen shake: HUD root fixed, camera moved %.3f m / turned %.3f rad" % [cam_shift, cam_turn])

	_finish()

func _finish() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _hd != null and is_instance_valid(_hd):
		_hd.clear_all()
	if _dn != null and is_instance_valid(_dn):
		_dn.clear()
	Game.vitals().reset()
	await _frames(2)
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	await _frames(2)
	current_scene = null
	print("shots saved to %s  (%d failure(s))" % [_out, _failures])
	quit(0 if _failures == 0 else 1)
