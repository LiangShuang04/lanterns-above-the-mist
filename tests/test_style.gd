extends SceneTree
## Style tests (robe dyes and emotes): godot --headless --path . --script res://tests/test_style.gd

var failures := 0
const TMP_CFG := "user://test_style_tmp.cfg"

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Style test suite timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _remove_cfg() -> void:
	if FileAccess.file_exists(TMP_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_CFG))

func _close(a: Color, b: Color, tol := 0.02) -> bool:
	return absf(a.r - b.r) <= tol and absf(a.g - b.g) <= tol and absf(a.b - b.b) <= tol

func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	var up := e.duplicate() as InputEventKey
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()

func _surfaces(player: Node3D, dyes_script) -> Array:
	var out: Array = []
	var meshes: Array = player.model.find_children("*", "MeshInstance3D", true, false)
	if player.model is MeshInstance3D:
		meshes.append(player.model)
	for node in meshes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src == null:
				continue
			var role: String = dyes_script.role_for_material(src.resource_name)
			if role == "":
				continue
			out.append({"mi": mi, "index": i, "name": src.resource_name, "role": role, "orig": (src as BaseMaterial3D).albedo_color})
	return out

func _toast_text(player: Node3D) -> String:
	var hud := get_first_node_in_group("hud")
	if hud and hud.get("toast_label") != null:
		return str((hud.get("toast_label") as Label).text)
	var interactor := player.get_node_or_null("Interactor")
	if interactor and interactor.get("toast") != null:
		return str((interactor.get("toast") as Label).text)
	return ""

func _settle(player: CharacterBody3D, at := Vector3(100, 30.05, 100)) -> void:
	Input.action_release("move_forward")
	Input.action_release("move_left")
	Input.action_release("move_right")
	Input.action_release("jump")
	Input.action_release("dodge")
	Input.action_release("attack")
	Input.action_release("fly")
	player.global_position = at
	player.velocity = Vector3.ZERO
	await frames(25)

func _run() -> void:
	var RobeDyes = load("res://scripts/character/robe_dyes.gd")
	var Emotes = load("res://scripts/character/emotes.gd")
	RobeDyes.config_path = TMP_CFG
	_remove_cfg()
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	var platform := StaticBody3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(40, 1, 40)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	platform.add_child(collision)
	main.add_child(platform)
	platform.global_position = Vector3(100, 29.5, 100)
	await frames(40)
	var player := main.get_node("Player") as CharacterBody3D
	Game.vitals().reset()
	await _settle(player)

	await robe_checks(player, RobeDyes)
	await emote_checks(player, Emotes)

	_remove_cfg()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func robe_checks(player: CharacterBody3D, RobeDyes) -> void:
	var ids: Array = player.robe_list()
	check(ids.size() >= 5 and ids.size() <= 6, "robe_list has %d original colour sets" % ids.size())
	check(ids.has(player.robe_id()), "default robe_id %s is in robe_list" % player.robe_id())
	check(player.robe_id() == ids[0], "fresh user:// style.cfg loads the first set (%s)" % ids[0])
	var surfaces := _surfaces(player, RobeDyes)
	var seen := {}
	for s in surfaces:
		seen[s.role] = int(seen.get(s.role, 0)) + 1
	check(int(seen.get("robe", 0)) >= 1 and int(seen.get("sash", 0)) >= 1 and int(seen.get("collar", 0)) >= 1, "found dyed surfaces by material name: robe=%d sash=%d collar=%d" % [int(seen.get("robe", 0)), int(seen.get("sash", 0)), int(seen.get("collar", 0))])
	var before := {}
	var base_refs := {}
	for s in surfaces:
		var mi: MeshInstance3D = s.mi
		var active := mi.get_active_material(s.index) as BaseMaterial3D
		before[s.name + "@" + str(mi.get_instance_id()) + ":" + str(s.index)] = {
			"albedo": active.albedo_color if active else Color.BLACK,
			"normal_enabled": active.normal_enabled if active else false,
			"normal_texture": active.normal_texture if active else null,
			"albedo_texture": active.albedo_texture if active else null,
			"roughness": active.roughness if active else 0.0,
			"mat": active,
		}
		base_refs[s.name + "@" + str(mi.get_instance_id()) + ":" + str(s.index)] = active

	var all_ok := true
	var kept_ok := true
	var untouched_ok := true
	var albedos := {}
	var moon_colors: Array = []
	for id in ids:
		check(player.set_robe(id), "set_robe(%s) accepted" % id)
		check(player.robe_id() == id, "robe_id() returns %s" % id)
		albedos[id] = []
		for s in surfaces:
			var mi: MeshInstance3D = s.mi
			var key: String = str(s.name) + "@" + str(mi.get_instance_id()) + ":" + str(s.index)
			var b: Dictionary = before[key]
			var base_mat: BaseMaterial3D = base_refs[key]
			var active := mi.get_active_material(s.index) as BaseMaterial3D
			if active == null:
				all_ok = false
				continue
			(albedos[id] as Array).append(active.albedo_color)
			if id == "moon":
				moon_colors.append(active.albedo_color)
			if active == base_mat:
				kept_ok = false
			if active.normal_enabled != bool(b.normal_enabled) or active.normal_texture != b.normal_texture or active.albedo_texture != b.albedo_texture or absf(active.roughness - float(b.roughness)) > 0.001:
				kept_ok = false
			# Shared dressed material instances must never be mutated in place.
			if base_mat != null and not _close(base_mat.albedo_color, b.albedo as Color, 0.0001):
				untouched_ok = false
	check(kept_ok, "dye duplicates the dressed material: normal maps, albedo weave and roughness kept, base untouched")
	check(untouched_ok, "shared Materials.dress override instances are never mutated in place")

	# Independent colour check: the albedo ratio between any two dyes equals the ratio
	# of their target colours (materials.dress normalises the scan to the original tint).
	var base_id: String = ids[0]
	for id in ids:
		if id == base_id:
			continue
		var target_a: Dictionary = RobeDyes.colors(base_id)
		var target_b: Dictionary = RobeDyes.colors(id)
		for idx in surfaces.size():
			var s: Dictionary = surfaces[idx]
			var a_lin: Color = (albedos[base_id][idx] as Color).srgb_to_linear()
			var b_lin: Color = (albedos[id][idx] as Color).srgb_to_linear()
			var ta: Color = (target_a[s.role] as Color).srgb_to_linear()
			var tb: Color = (target_b[s.role] as Color).srgb_to_linear()
			var got := Color(
				b_lin.r / maxf(a_lin.r, 0.0005) * ta.r,
				b_lin.g / maxf(a_lin.g, 0.0005) * ta.g,
				b_lin.b / maxf(a_lin.b, 0.0005) * ta.b)
			if absf(got.r - tb.r) > 0.002 + tb.r * 0.01 or absf(got.g - tb.g) > 0.002 + tb.g * 0.01 or absf(got.b - tb.b) > 0.002 + tb.b * 0.01:
				all_ok = false
				print("  mismatch %s->%s mat=%s role=%s got=%s target=%s" % [base_id, id, s.name, s.role, got, tb])
	check(all_ok, "surface albedo follows each set's robe, sash and collar colours")

	# Repeated dye must not compound.
	player.set_robe("moon")
	var first_pass := {}
	for s in surfaces:
		var mi: MeshInstance3D = s.mi
		first_pass[s.name + "@" + str(mi.get_instance_id()) + ":" + str(s.index)] = (mi.get_active_material(s.index) as BaseMaterial3D).albedo_color
	player.set_robe("indigo")
	player.set_robe("moon")
	var stable := true
	for s in surfaces:
		var mi: MeshInstance3D = s.mi
		var key: String = str(s.name) + "@" + str(mi.get_instance_id()) + ":" + str(s.index)
		if not _close((mi.get_active_material(s.index) as BaseMaterial3D).albedo_color, first_pass[key], 0.001):
			stable = false
	check(stable, "re-applying a dye is idempotent")

	check(not player.set_robe("not_a_dye") and player.robe_id() == "moon", "invalid dye id is rejected and leaves the current robe")

	# Persistence in the temporary config file.
	var cfg := ConfigFile.new()
	check(cfg.load(TMP_CFG) == OK and str(cfg.get_value("style", "robe", "")) == "moon", "robe id saved to style.cfg")
	check(RobeDyes.load_id() == "moon", "load_id reads the saved robe")
	var second := load("res://scenes/player.tscn").instantiate() as CharacterBody3D
	root.add_child(second)
	second.global_position = Vector3(100, 30.05, 100)
	await frames(5)
	check(second.robe_id() == "moon", "a new player restores the saved robe (%s)" % second.robe_id())
	var dyed_surfaces := _surfaces(second, RobeDyes)
	var restored := dyed_surfaces.size() == surfaces.size() and dyed_surfaces.size() > 0 and dyed_surfaces.size() == moon_colors.size()
	for idx in dyed_surfaces.size():
		var s: Dictionary = dyed_surfaces[idx]
		var active := (s.mi as MeshInstance3D).get_active_material(s.index) as BaseMaterial3D
		if active == null or not _close(active.albedo_color, moon_colors[idx] as Color, 0.001):
			restored = false
	second.queue_free()
	await frames(2)
	check(restored, "restored player applies the saved dye to its surfaces")

	# Q key cycles the robe and toasts through the Interactor.
	var events: Array = InputMap.action_get_events("cycle_robe")
	var has_q := false
	for ev in events:
		if ev is InputEventKey and (ev.physical_keycode == KEY_Q or ev.keycode == KEY_Q):
			has_q = true
	check(has_q, "input action cycle_robe is bound to Q")
	var prev_id: String = player.robe_id()
	var expected_next: String = RobeDyes.next_id(prev_id as String)
	_key(KEY_Q)
	await frames(2)
	check(player.robe_id() == expected_next, "Q cycles the robe %s -> %s" % [prev_id, player.robe_id()])
	var toast_text := _toast_text(player)
	check(toast_text.contains(RobeDyes.display_name(expected_next)), "robe cycle shows a toast (%s)" % toast_text)
	check(RobeDyes.load_id() == expected_next, "key cycle persists the robe id")
	if cfg.load(TMP_CFG) == OK:
		check(str(cfg.get_value("style", "robe", "")) == expected_next, "key cycle writes style.cfg")
	player.set_robe("indigo")

func emote_checks(player: CharacterBody3D, Emotes) -> void:
	Game.vitals().reset()
	await _settle(player)
	var ids: Array = Emotes.ids()
	check(ids.size() >= 4, "emote list has %d poses (salute, bow, rest, flourish)" % ids.size())
	var idle_hand: Vector3 = player.parts.hand_r.global_position
	var idle_body_y: float = player.body.position.y
	var scarf_rest: Transform3D = player.rests["scarf"]
	var posed_ok := true
	var scarf_ok := true
	var durations_ok := true
	for id in ids:
		var d: float = player.play_emote(id)
		if d <= 0.0:
			durations_ok = false
		await frames(18)
		if player.state != "emote" or player.emote_id != id:
			posed_ok = false
		var hand: Vector3 = player.parts.hand_r.global_position
		if hand.distance_to(idle_hand) < 0.04:
			posed_ok = false
		if id == "rest" and player.body.position.y > idle_body_y - 0.25:
			posed_ok = false
		var scarf: Node3D = player.parts.scarf
		if scarf.basis.get_rotation_quaternion().angle_to(scarf_rest.basis.get_rotation_quaternion()) > 0.02 or scarf.position.distance_to(scarf_rest.origin) > 0.01:
			scarf_ok = false
		player.stop_emote()
		await frames(3)
	var scarf_targets := true
	for id in ids:
		var p: Dictionary = Emotes.pose(id, 0.5).get("pose", {})
		if p.has("scarf"):
			scarf_targets = false
	check(durations_ok, "play_emote returns a positive duration for every emote")
	check(posed_ok, "each emote enters state \"emote\", moves the body/hands and holds its pose")
	check(scarf_ok and scarf_targets, "parts[\"scarf\"] (inner collar) is never rotated by an emote")
	check(player.play_emote("nope") == 0.0 and player.state != "emote", "unknown emote id is rejected")

	# Z key cycles/plays emotes with a toast.
	var events: Array = InputMap.action_get_events("cycle_emote")
	var has_z := false
	for ev in events:
		if ev is InputEventKey and (ev.physical_keycode == KEY_Z or ev.keycode == KEY_Z):
			has_z = true
	check(has_z, "input action cycle_emote is bound to Z")
	_key(KEY_Z)
	await frames(3)
	var first_emote: String = player.emote_id
	check(player.state == "emote" and first_emote == ids[0], "Z starts the first emote (%s)" % first_emote)
	var toast_text := _toast_text(player)
	check(toast_text.contains(Emotes.display_name(first_emote)), "emote key shows a toast (%s)" % toast_text)
	_key(KEY_Z)
	await frames(3)
	check(player.state == "emote" and player.emote_id == ids[1], "Z cycles to the next emote (%s)" % player.emote_id)

	# Each cancel path ends the emote at once.
	await _settle(player)
	player.play_emote("salute")
	await frames(5)
	Input.action_press("move_forward")
	await frames(3)
	Input.action_release("move_forward")
	check(player.state != "emote" and Vector2(player.velocity.x, player.velocity.z).length() > 0.3, "movement ends the emote at once (state %s)" % player.state)
	await _settle(player)

	player.play_emote("salute")
	await frames(5)
	Input.action_press("jump")
	await frames(2)
	Input.action_release("jump")
	check(player.state != "emote" and (player.jump_pending or player.velocity.y > 0.0 or player.state in ["jump", "fall"]), "jump ends the emote at once (state %s)" % player.state)
	await _settle(player)

	player.play_emote("salute")
	await frames(5)
	Input.action_press("dodge")
	await frames(2)
	Input.action_release("dodge")
	check(player.state != "emote" and player.state == "dodge", "dodge ends the emote at once (state %s)" % player.state)
	await frames(45)
	await _settle(player)

	player.play_emote("salute")
	await frames(5)
	var atk: float = player.play_attack("light")
	check(atk > 0.0 and player.state == "attack", "attack ends the emote at once (state %s)" % player.state)
	await frames(50)
	await _settle(player)

	player.play_emote("rest")
	await frames(5)
	Input.action_press("attack")
	await frames(2)
	Input.action_release("attack")
	check(player.state != "emote", "attack action ends the emote at once (state %s)" % player.state)
	await _settle(player)

	player.play_emote("salute")
	await frames(5)
	player.hit_react(player.global_position + Vector3(1, 0, 0), 2.0)
	await frames(1)
	check(player.state != "emote", "hit_react ends the emote at once (state %s)" % player.state)
	await _settle(player)

	player.play_emote("bow")
	await frames(5)
	player.apply_hit(Vector3(0.2, 0, 0))
	await frames(1)
	check(player.state != "emote", "apply_hit ends the emote at once (state %s)" % player.state)
	await _settle(player)

	player.play_emote("salute")
	await frames(5)
	Input.action_press("fly")
	await frames(3)
	Input.action_release("fly")
	var flying: bool = player.flight != null and bool(player.flight.get("active"))
	check(player.state != "emote" and flying, "flight ends the emote at once (state %s)" % player.state)
	if flying:
		player.flight.dismount("toggle")
		await frames(20)
	await _settle(player)
	await frames(20)

	# Auto-return to idle after the full duration.
	player.play_emote("flourish")
	await frames(int(ceil(Emotes.duration("flourish") * 60.0)) + 25)
	check(player.state != "emote" and player.emote_id == "", "emote returns to idle after its duration (state %s)" % player.state)
