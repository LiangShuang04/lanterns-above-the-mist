extends SceneTree
## Attack capture tool (run it windowed, never with --headless):
##   godot --path . --script res://tools/spell_shots.gd -- <out_dir> <label> [day|night] [id]
##
## Loads main.tscn, gives the player unlimited qi and all five spells from
## data/spells.json, then captures every attack against a dummy 8 m ahead
## (1.1 m for the light and heavy sword swings), with a rock on the far side of
## the dummy from the shot camera and behind the impact. Per attack it saves four PNG
## frames, <label>_<id>_<n>.png (cast, flight, impact, 1 s after impact), times
## the rendered frames of the attack window, and writes <label>_report.txt with
## the average and worst frame time (ms) and the dummy's damage per attack, then quits.
## Projectile spells that deal no damage fail the run (exit non-zero).
##
## All HUD CanvasLayers are hidden. The game's own third-person camera stays current and is
## aimed from behind the player at the dummy (so spells cast through the active camera hit
## it); frames are rendered by a SubViewport sharing the same 3D world (own_world_3d = false)
## with its own shot camera: well to the side of the path for spells (4 m sideways and 1.5 m up
## from a point 5.5 m ahead of the player, looking back at that point, so the player, flight
## path and dummy are all visible without overlapping; 2.4:1 frame so the whole side view and
## the dummy fit), a close side view for melee. The
## shot camera is placed once per attack and never moves afterwards (no screen shake, no
## camera movement of any kind). Bad input prints a clear message and exits non-zero.
## Nothing is written inside res://.

const MAIN_SCENE := "res://scenes/main.tscn"
const MoveKit = preload("res://scripts/character/move_kit.gd")
const SPELLS_PATH := "res://data/spells.json"
const ARTS_PATH := "res://data/sword_arts.json"
const TIMEOUT_S := 300.0
const MELEE_DIST := 1.1
const RANGED_DIST := 8.0
const PHYS_HZ := 60.0
const WEAPON_ID := "rusty_rapier"
const FRAME_NAMES := ["cast", "flight", "impact", "after"]
const LABEL_CHARS := "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"

const DUMMY_SOURCE := """extends CharacterBody3D
var health := 100000.0
var max_health := 100000.0
var damage_taken := 0.0
var hits := 0
var hit_pause := 0.0
var state := "idle"
var enemy_id := "capture_dummy"
var faction := "neutral"
var home := Vector3.ZERO

func take_hit(damage: float, _from: Vector3, _impulse := Vector3.ZERO, _point := Vector3.ZERO) -> void:
	health = maxf(0.0, health - damage)
	damage_taken += damage
	hits += 1
"""

const SHOT_W := 1728
const SHOT_H := 720
const RANGED_FOV := 70.0
const MELEE_FOV := 55.0
const ROCK_BACK := 1.3
const ROCK_SIDE := 1.9
const SHOT_AHEAD := 5.5
const SHOT_SIDE := 4.0
const SHOT_UP := 1.5

var failures := 0
var written := 0
var main: Node3D
var player: CharacterBody3D
var terrain: Terrain3D
var combat: Node
var caster: Node
var arts: Node
var shot_vp: SubViewport
var shot_cam: Camera3D
var game_cam: Camera3D
var dummy: CharacterBody3D
var rock: StaticBody3D
var out_dir := ""
var label := ""
var hour_of_day := "day"
var only_id := ""
var forward := Vector3.FORWARD
var side := Vector3.RIGHT
var attacks: Array[Dictionary] = []
var report_lines: PackedStringArray = []
var _watching := false
var _watch_last_us := 0
var _watch_ms: Array[float] = []


func _initialize() -> void:
	create_timer(TIMEOUT_S).timeout.connect(func() -> void:
		push_error("spell_shots timed out after %.0f s" % TIMEOUT_S)
		quit(1))
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		_fail("usage: godot --path . --script res://tools/spell_shots.gd -- <out_dir> <label> [day|night] [id]")
		return
	out_dir = args[0]
	label = args[1]
	if label.is_empty():
		_fail("label must not be empty")
		return
	for c in label:
		if not (c in LABEL_CHARS):
			_fail("label '%s' may only contain letters, digits, '.', '_' and '-'" % label)
			return
	hour_of_day = str(args[2]) if args.size() > 2 else "day"
	if hour_of_day != "day" and hour_of_day != "night":
		_fail("time of day must be 'day' or 'night', got '%s'" % hour_of_day)
		return
	only_id = str(args[3]) if args.size() > 3 else ""
	if DisplayServer.get_name() == "headless":
		_fail("this tool needs a real window: drop --headless and run 'godot --path . --script res://tools/spell_shots.gd -- <out_dir> <label>'")
		return
	if DirAccess.make_dir_recursive_absolute(out_dir) != OK:
		_fail("cannot create output directory '%s'" % out_dir)
		return

	print("reading %s ..." % MAIN_SCENE)
	main = load(MAIN_SCENE).instantiate() as Node3D
	if main == null:
		_fail("could not instantiate main.tscn")
		return
	root.add_child(main)
	await _frames(150)
	_hide_ui()

	player = main.get_node_or_null("Player") as CharacterBody3D
	terrain = main.get_node_or_null("Terrain") as Terrain3D
	combat = main.get_node_or_null("Player/PlayerCombat")
	caster = main.get_node_or_null("Player/SpellCaster")
	arts = main.get_node_or_null("Player/SwordArts")
	if player == null or terrain == null or combat == null or caster == null or arts == null:
		_fail("world is missing Player, Terrain, PlayerCombat, SpellCaster or SwordArts")
		return

	var hour := 16.5
	var dn: Node = main.get_node_or_null("DayNight")
	if dn and dn.has_method("set_hour"):
		hour = 23.5 if hour_of_day == "night" else 16.5
		dn.paused = true
		dn.call("set_hour", hour)
	var weather: Node = main.get_node_or_null("Weather")
	if weather and weather.has_method("force"):
		weather.call("force", 0.0)
	print("time of day: %s (hour %.1f, DayNight paused)" % [hour_of_day, hour])

	var spells_node := Game.spells()
	if spells_node == null:
		_fail("the Spells autoload is missing")
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SPELLS_PATH))
	if not (parsed is Array):
		_fail("data/spells.json did not parse as an array")
		return
	print("read  %s (%d spells)" % [SPELLS_PATH, (parsed as Array).size()])
	for entry in parsed:
		if entry is Dictionary and str(entry.get("id", "")) != "":
			var id := str(entry.get("id"))
			if spells_node.call("learn", id):
				print("learned spell '%s'" % id)
			elif not (spells_node.get("known") as Array).has(id):
				_fail("could not learn spell '%s'" % id)
				return

	var arts_parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ARTS_PATH))
	if not (arts_parsed is Dictionary):
		_fail("data/sword_arts.json did not parse as a dictionary")
		return
	print("read  %s (crescent, flying_sword)" % ARTS_PATH)

	var inv := Game.inventory()
	inv.add(WEAPON_ID, 1)
	var widx := -1
	for i in inv.slots.size():
		if str(inv.slots[i].get("id", "")) == WEAPON_ID:
			widx = i
			break
	var weapon_id := "fists"
	if widx >= 0 and inv.equip(widx):
		weapon_id = WEAPON_ID
	else:
		print("note: could not equip '%s', capturing bare-fist swings" % WEAPON_ID)
	var moveset: Dictionary = PlayerCombat.moveset_for(weapon_id)
	print("read  res://data/movesets.json (weapon '%s', reach %s)" % [weapon_id, str(moveset.get("reach", "?"))])

	var slot_of := {}
	var slots: Array = spells_node.get("slots")
	for i in slots.size():
		var sid := str(slots[i])
		if sid != "":
			slot_of[sid] = i
	attacks.clear()
	for entry in parsed:
		var eid := str(entry.get("id", ""))
		var spell_dist := RANGED_DIST
		if str(entry.get("shape", "")) == "nova":
			spell_dist = minf(float(entry.get("range", 6.5)) * 0.55, RANGED_DIST)
		attacks.append({"id": eid, "kind": "spell", "def": entry, "dist": spell_dist, "slot": int(slot_of.get(eid, -1))})
	attacks.append({"id": "crescent", "kind": "art", "def": arts_parsed.get("crescent", {}), "dist": RANGED_DIST})
	attacks.append({"id": "flying_sword", "kind": "art", "def": arts_parsed.get("flying_sword", {}), "dist": RANGED_DIST})
	attacks.append({"id": "light", "kind": "melee", "def": {}, "dist": MELEE_DIST, "moveset": moveset})
	attacks.append({"id": "heavy", "kind": "melee", "def": {}, "dist": MELEE_DIST, "moveset": moveset})

	var known_ids: Array[String] = []
	for a in attacks:
		known_ids.append(str(a.id))
	if only_id != "" and only_id not in known_ids:
		_fail("unknown attack id '%s'; known ids: %s" % [only_id, ", ".join(known_ids)])
		return

	forward = _pick_forward()
	side = forward.cross(Vector3.UP).normalized()
	_make_dummy()
	if dummy == null:
		_fail("could not build the capture dummy")
		return
	_make_rock()
	_make_camera()

	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED  # PlayerCombat only swings with the mouse captured
	for a in attacks:
		await _run_attack(a)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	print("wrote %d png frame(s), %d attack(s) captured, %d failure(s)" % [written, attacks.size() - _skipped_count(), failures])
	_write_report()
	quit(0 if failures == 0 else 1)


func _run_attack(a: Dictionary) -> void:
	var id := str(a.id)
	var dist := float(a.dist)
	_hide_ui()
	if only_id != "" and id != only_id:
		print("skipped %s (id filter '%s')" % [id, only_id])
		report_lines.append("%s\tskipped (id filter)" % id)
		return
	var is_melee := str(a.kind) == "melee"
	var dp := player.global_position + forward * dist
	dp.y = _ground_height(dp.x, dp.z)
	dummy.global_position = dp
	dummy.set("health", 100000.0)
	dummy.set("damage_taken", 0.0)
	dummy.set("hits", 0)
	var rp := dp - side * ROCK_SIDE + forward * ROCK_BACK
	rp.y = _ground_height(rp.x, rp.z)
	rock.global_position = rp
	var model := player.get_node_or_null("Model") as Node3D
	if model != null:
		model.rotation.y = atan2(-forward.x, -forward.z)
	_aim_camera_at(dp)
	var cam_pos: Vector3
	var look_pt: Vector3
	if is_melee:
		cam_pos = player.global_position - forward * 2.2 + side * 1.6 + Vector3.UP * 1.6
		look_pt = player.global_position + forward * 0.6 + Vector3.UP * 1.0
		shot_cam.fov = MELEE_FOV
	else:
		var point := player.global_position + forward * SHOT_AHEAD + Vector3.UP * 1.0
		cam_pos = point + side * SHOT_SIDE + Vector3.UP * SHOT_UP
		var cam_ground := _ground_height(cam_pos.x, cam_pos.z)
		cam_pos.y = maxf(cam_pos.y, cam_ground + 1.05)
		look_pt = point
		shot_cam.fov = RANGED_FOV
	shot_cam.global_position = cam_pos
	shot_cam.global_basis = _look_basis((look_pt - cam_pos).normalized())
	await _frames(2)
	var v := Game.vitals()
	v.qi = v.max_qi
	var sn := Game.spells()
	if sn != null:
		sn.call("clear_cooldowns")
	await _frames(2)
	_watch_start()
	if not _trigger(a):
		await _watch_stop()
		failures += 1
		print("FAIL %s: the game refused the attack (qi, cooldown or player state?)" % id)
		report_lines.append("%s\tFAILED to trigger" % id)
		return
	var times := _attack_times(a, dist)
	var prev_nf := 0
	for i in range(times.size()):
		var nf := maxi(int(round(times[i] * PHYS_HZ)), prev_nf + 1)
		await _wait_physics(nf - prev_nf)
		prev_nf = nf
		await _save_frame(id, i, times[i])
	var samples := await _watch_stop()
	var avg := 0.0
	var worst := 0.0
	for t in samples:
		avg += t
		worst = maxf(worst, t)
	avg /= maxf(1, samples.size())
	var damage := float(dummy.get("damage_taken"))
	var hits := int(dummy.get("hits"))
	report_lines.append("%s\t%.2f\t%.2f\t4\t%.2f\t%.2f\t%.2f\t%.2f\t%.1f\t%d" % [id, avg, worst, times[0], times[1], times[2], times[3], damage, hits])
	print("%s: avg %.2f ms, worst %.2f ms over %d frame sample(s); dummy took %.1f damage (%d hit(s))" % [id, avg, worst, samples.size(), damage, hits])
	if _needs_hit(a) and damage <= 0.0:
		failures += 1
		print("FAIL %s: the dummy took no damage (spell missed)" % id)
		report_lines[report_lines.size() - 1] += "\tMISSED"


func _trigger(a: Dictionary) -> bool:
	match str(a.kind):
		"spell":
			var slot := int(a.get("slot", -1))
			if slot < 0:
				return false
			Game.spells().call("select", slot)
			return bool(caster.call("cast", slot, false))
		"art":
			if str(a.id) == "crescent":
				var origin := player.global_position + Vector3.UP * 1.2
				var dir := ((dummy.global_position + Vector3.UP * 0.8) - origin).normalized()
				return bool(arts.call("release_crescent", dir))
			return bool(arts.call("launch_flying_sword"))
		"melee":
			return bool(combat.call("begin_attack", str(a.id)))
	return false


func _needs_hit(a: Dictionary) -> bool:
	if str(a.kind) != "spell":
		return false
	var shape := str(a.get("def", {}).get("shape", ""))
	return shape in ["projectile", "fan", "chain", "line", "nova"]


func _aim_camera_at(dp: Vector3) -> void:
	var to := dp + Vector3.UP * 0.9
	var from := player.global_position + Vector3.UP * 1.25
	var dir := to - from
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		dir = forward
	dir = dir.normalized()
	var rig := player.get_node_or_null("CameraRig")
	var pcam := player.get_node_or_null("CameraRig/SpringArm3D/Camera3D") as Camera3D
	if rig != null and pcam != null:
		rig.set("yaw", atan2(-dir.x, -dir.z))
		rig.set("pitch", deg_to_rad(8.0))
		if rig.has_method("_update_rotation"):
			rig.call("_update_rotation")
		game_cam = pcam
		pcam.make_current()
		return
	if game_cam == null or not is_instance_valid(game_cam):
		game_cam = Camera3D.new()
		game_cam.name = "AimCamera"
		main.add_child(game_cam)
	game_cam.global_position = player.global_position - dir * 3.0 + Vector3.UP * 2.0
	game_cam.global_basis = _look_basis((to - game_cam.global_position).normalized())
	game_cam.make_current()


func _attack_times(a: Dictionary, dist: float) -> PackedFloat64Array:
	var cast_t := 0.05
	var out := PackedFloat64Array()
	match str(a.kind):
		"spell":
			var d: Dictionary = a.def
			var r := maxf(0.05, float(d.get("cast_time", 0.4)))
			match str(d.get("shape", "")):
				"projectile":
					var travel := dist / SpellCaster.SPARROW_SPEED
					out = PackedFloat64Array([cast_t, r + travel * 0.5, r + travel, r + travel + 1.0])
				"fan":
					var travel := dist / SpellCaster.NEEDLE_SPEED
					out = PackedFloat64Array([cast_t, r + travel * 0.5, r + travel, r + travel + 1.0])
				"line":
					out = PackedFloat64Array([cast_t, r + 0.15, r + 0.35, r + 1.35])
				"chain":
					var release := MoveKit.cast_time("bolt")
					out = PackedFloat64Array([cast_t, release + 0.05, release + 0.14, release + 1.14])
				_:
					out = PackedFloat64Array([cast_t, r + 0.20, r + 0.45, r + 1.45])
		"art":
			var speed := maxf(1.0, float(a.def.get("speed", 26.0)))
			var travel := dist / speed
			out = PackedFloat64Array([cast_t, travel * 0.5, travel, travel + 1.0])
		"melee":
			var mv: Dictionary = a.get("moveset", {})
			var m: Dictionary = mv.get(str(a.id), {})
			var wu := maxf(0.02, float(m.get("windup", 0.3)))
			var act := maxf(0.02, float(m.get("active", 0.1)))
			out = PackedFloat64Array([0.03, 0.03 + wu * 0.5, wu + act * 0.5 + 0.02, wu + act + 1.02])
	for i in range(1, out.size()):
		out[i] = maxf(out[i], out[i - 1] + 1.0 / PHYS_HZ)
	return out


func _save_frame(id: String, i: int, at_s: float) -> void:
	await RenderingServer.frame_post_draw
	var img := shot_vp.get_texture().get_image()
	if img == null:
		failures += 1
		print("FAIL %s: the shot viewport image is null" % id)
		return
	var path := "%s/%s_%s_%d.png" % [out_dir, label, id, i + 1]
	if img.save_png(path) != OK:
		failures += 1
		print("FAIL %s: could not write %s" % [id, path])
		return
	written += 1
	print("wrote %s (%s, %.2f s after trigger)" % [path, FRAME_NAMES[i], at_s])


func _watch_start() -> void:
	_watch_ms.clear()
	_watch_last_us = Time.get_ticks_usec()
	_watching = true
	_watch_loop()


func _watch_loop() -> void:
	while _watching:
		await process_frame
		var now := Time.get_ticks_usec()
		_watch_ms.append(float(now - _watch_last_us) / 1000.0)
		_watch_last_us = now


func _watch_stop() -> Array[float]:
	_watching = false
	await process_frame
	await process_frame
	return _watch_ms.duplicate()


func _make_dummy() -> void:
	var script := GDScript.new()
	script.source_code = DUMMY_SOURCE
	if script.reload() != OK:
		return
	dummy = CharacterBody3D.new()
	dummy.name = "CaptureDummy"
	dummy.set_script(script)
	dummy.add_to_group("enemy")
	main.add_child(dummy)
	var mi := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.34
	cap.height = 1.7
	mi.mesh = cap
	mi.position = Vector3(0, 0.9, 0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.42, 0.45, 0.5)
	mat.roughness = 0.85
	mi.material_override = mat
	dummy.add_child(mi)
	var shape := CollisionShape3D.new()
	var cs := CapsuleShape3D.new()
	cs.radius = 0.35
	cs.height = 1.8
	shape.shape = cs
	shape.position = Vector3(0, 0.9, 0)
	dummy.add_child(shape)


func _make_rock() -> void:
	rock = StaticBody3D.new()
	rock.name = "CaptureRock"
	rock.rotation.y = 0.7
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(1.4, 1.6, 1.1)
	mi.mesh = box
	mi.position = Vector3(0, 0.8, 0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.45, 0.41, 0.36)
	mat.roughness = 0.95
	mi.material_override = mat
	rock.add_child(mi)
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(1.4, 1.6, 1.1)
	shape.shape = bs
	shape.position = Vector3(0, 0.8, 0)
	rock.add_child(shape)
	main.add_child(rock)


func _hide_ui() -> void:
	if main == null:
		return
	for n in main.find_children("*", "CanvasLayer", true, false):
		if n is CanvasLayer:
			(n as CanvasLayer).visible = false


func _make_camera() -> void:
	game_cam = player.get_node_or_null("CameraRig/SpringArm3D/Camera3D") as Camera3D
	if game_cam != null:
		game_cam.make_current()
	shot_vp = SubViewport.new()
	shot_vp.name = "ShotViewport"
	shot_vp.own_world_3d = false
	shot_vp.size = Vector2i(SHOT_W, SHOT_H)
	shot_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	shot_vp.msaa_3d = Viewport.MSAA_2X
	main.add_child(shot_vp)
	shot_cam = Camera3D.new()
	shot_cam.name = "ShotCamera"
	shot_cam.near = 0.05
	shot_cam.far = 400.0
	shot_vp.add_child(shot_cam)
	shot_cam.current = true


func _look_basis(dir: Vector3) -> Basis:
	var z := -dir.normalized()
	var x := Vector3.UP.cross(z)
	if x.length_squared() < 0.0001:
		x = Vector3.RIGHT.cross(z)
	x = x.normalized()
	var y := z.cross(x)
	return Basis(x, y, z)


func _pick_forward() -> Vector3:
	var best := -player.global_basis.z
	best.y = 0.0
	if best.length_squared() < 0.001:
		best = Vector3.FORWARD
	best = best.normalized()
	var base := player.global_position
	var best_score := INF
	var best_dir := best
	for k in 32:
		var dir := Vector3.RIGHT.rotated(Vector3.UP, TAU * float(k) / 32.0)
		dir.y = 0.0
		dir = dir.normalized()
		var lo := INF
		var hi := -INF
		var blocked := 0
		for d in [2.0, 4.0, 6.0, 8.0, 10.0, 12.0]:
			var p := base + dir * float(d)
			if absf(p.x) > 55.0 or absf(p.z) > 55.0:
				blocked += 100
				continue
			var h := _ground_height(p.x, p.z)
			lo = minf(lo, h)
			hi = maxf(hi, h)
			if _ray_blocked(base + Vector3.UP, p + Vector3.UP):
				blocked += 1
		var score := (hi - lo) * 10.0 + float(blocked) * 40.0
		if score < best_score:
			best_score = score
			best_dir = dir
	print("picked a flat, open attack direction (spread score %.2f)" % best_score)
	return best_dir


func _ground_height(x: float, z: float) -> float:
	if terrain != null and terrain.data != null:
		return terrain.data.get_height(Vector3(x, 0.0, z))
	return player.global_position.y if player != null else 0.0


func _ray_blocked(a: Vector3, b: Vector3) -> bool:
	if player == null:
		return false
	var world := player.get_world_3d()
	if world == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(a, b)
	q.exclude = [player.get_rid()]
	var hit := world.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return false
	return hit.get("collider") != terrain


func _skipped_count() -> int:
	var n := 0
	if only_id != "":
		n = attacks.size() - 1
	return n


func _write_report() -> void:
	var path := "%s/%s_report.txt" % [out_dir, label]
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		failures += 1
		print("FAIL: cannot write %s (error %d)" % [path, FileAccess.get_open_error()])
		return
	f.store_line("# spell_shots report: label=%s time=%s id_filter=%s" % [label, hour_of_day, only_id if only_id != "" else "-"])
	f.store_line("# attack\tavg_frame_ms\tworst_frame_ms\tframes\tcast_s\tflight_s\timpact_s\tafter_s\tdummy_damage\thits")
	for line in report_lines:
		f.store_line(line)
	f.close()
	print("wrote %s" % path)


func _fail(message: String) -> void:
	push_error(message)
	print("FAIL: %s" % message)
	quit(1)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _wait_physics(n: int) -> void:
	for i in n:
		await physics_frame
	await process_frame