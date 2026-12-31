extends SceneTree
## Story 015: the hit flash is a brief fresnel rim tint that always restores.
##   godot --headless --path . --script res://tests/test_enemies_hit_flash.gd
##   godot --path . --script res://tests/test_enemies_hit_flash.gd -- shots .godot/shots

const STEP := 1.0 / 60.0

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60).timeout.connect(func():
		push_error("Hit flash tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func rframes(count: int) -> void:
	for i in count:
		await process_frame

func has_user_flag(name: String) -> bool:
	for arg in OS.get_cmdline_user_args():
		if str(arg).trim_prefix("--") == name:
			return true
	return false

func shots_dir() -> String:
	for arg in OS.get_cmdline_user_args():
		var value := str(arg)
		if value.begins_with("-") or value == "shots":
			continue
		if value.begins_with("/"):
			return value.rstrip("/")
		return ProjectSettings.globalize_path("res://" + value.trim_prefix("./"))
	return ProjectSettings.globalize_path("res://.godot/shots")

func spawn_actor(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, entry: Dictionary, uid: String) -> WastelandEnemy:
	var script := Spawner.enemy_script(str(entry.get("id", "")))
	var actor := script.new() as WastelandEnemy
	actor.configure(entry.duplicate(true), uid, player, nav)
	main.get_node("Enemies").add_child(actor)
	actor.set_physics_process(false)
	return actor

func overlay_on(actor: WastelandEnemy) -> bool:
	if actor.visuals.is_empty():
		return false
	for visual in actor.visuals:
		if visual.material_overlay == null:
			return false
	return true

func restored(actor: WastelandEnemy) -> bool:
	for visual in actor.visuals:
		if visual.material_overlay != null:
			return false
	for material in actor.materials:
		if material and float(material.get_shader_parameter("hit_flash")) > 0.0:
			return false
	return true

func ticks_until_clear(actor: WastelandEnemy, limit := 30) -> int:
	var ticks := 0
	while actor.flash_time > 0.0 and ticks < limit:
		actor._physics_process(STEP)
		ticks += 1
	return ticks

func _run() -> void:
	if Game.state():
		Game.state().set_physics_process(false)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(6)
	var player := main.get_node("Player") as CharacterBody3D
	var nav := main.get_node("Enemies").get_node("Navigation") as EnemyNavigation
	var terrain := main.get_node("Terrain") as Terrain3D
	var shader_src := FileAccess.get_file_as_string("res://scripts/enemies/hit_flash.gdshader")
	check(shader_src.contains("NORMAL") and shader_src.contains("VIEW") and shader_src.contains("pow("), "hit_flash.gdshader is a fresnel rim tint")
	var def: Dictionary = (Spawner.definitions()[0] as Dictionary).duplicate(true)
	def["health"] = 500.0
	var spot := Vector3(3.0, 0.0, 0.0)
	spot.y = terrain.data.get_height(spot) + 0.05
	var actor := spawn_actor(main, player, nav, def, "flash_probe#0")
	actor.global_position = spot
	Game.vitals().reset()
	actor.take_hit(1.0, Vector3.ZERO)
	check(actor.flash_time > 0.0 and actor.flash_time < 0.08, "a hit starts a flash under 0.08 s (flash_time %.3f)" % actor.flash_time)
	check(overlay_on(actor), "the flash overlay is on for every visual during the flash")
	var ticks := ticks_until_clear(actor)
	check(ticks >= 1 and ticks * STEP < 0.08, "the flash clears after %.3f s of game time (< 0.08)" % (ticks * STEP))
	check(restored(actor), "the flash restores: no overlay, shader parameters back to 0")
	actor.hit_pause = 1.0
	actor.take_hit(1.0, Vector3.ZERO)
	ticks = ticks_until_clear(actor)
	check(actor.hit_pause > 0.0, "the hit-pause was still running during the flash")
	check(ticks * STEP < 0.08 and restored(actor), "the flash clears in %.3f s during hit-pause and restores" % (ticks * STEP))
	actor.take_hit(1.0, Vector3.ZERO)
	actor.take_hit(1.0, Vector3.ZERO)
	actor.take_hit(1.0, Vector3.ZERO)
	check(actor.flash_time <= WastelandEnemy.FLASH_SECONDS + 0.0001, "a burst of hits resets the flash instead of stacking it (flash_time %.3f)" % actor.flash_time)
	ticks = ticks_until_clear(actor)
	check(ticks * STEP < 0.08 and restored(actor), "the flash clears in %.3f s after a burst of hits and restores" % (ticks * STEP))
	actor.take_hit(1.0, Vector3.ZERO)
	actor.take_hit(99999.0, Vector3.ZERO)
	check(actor.health <= 0.0, "the killing blow lands while the flash is on")
	ticks = ticks_until_clear(actor)
	check(restored(actor), "a killing blow during the flash still restores the surfaces")
	actor.free()
	Game.vitals().reset()
	if has_user_flag("shots"):
		await shot_run(main, player, nav, terrain)
	main.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func shot_run(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, terrain: Terrain3D) -> void:
	var out := shots_dir()
	DirAccess.make_dir_recursive_absolute(out)
	var dn: Node = main.get_node_or_null("DayNight")
	if dn and dn.has_method("set_hour"):
		dn.paused = true
		dn.set_hour(16.5)
	var rig: Node3D = player.get_node("CameraRig")
	rig.yaw = 0.0
	rig.pitch = deg_to_rad(12.0)
	var def: Dictionary = (Spawner.definitions()[0] as Dictionary).duplicate(true)
	def["health"] = 500.0
	var actor := spawn_actor(main, player, nav, def, "flash_shot#0")
	var forward := Vector3(-sin(rig.yaw), 0.0, -cos(rig.yaw))
	var right := forward.cross(Vector3.UP)
	var spot := player.global_position + forward * 2.6 + right * 2.0
	spot.y = terrain.data.get_height(spot) + 0.05
	actor.global_position = spot
	await frames(120)
	var cam := root.get_viewport().get_camera_3d()
	if cam:
		var head := actor.global_position + Vector3.UP * 0.9
		print("enemy on screen: %s  dist %.2f  screen %s" % [
			not cam.is_position_behind(head), cam.global_position.distance_to(head), str(cam.unproject_position(head))])
	Engine.time_scale = 0.0
	var before := root.get_viewport().get_texture().get_image()
	before.save_png(out.path_join("hit_flash_before.png"))
	print("before: %dx%d mean %.3f" % [before.get_width(), before.get_height(), _img_mean(before)])
	actor.take_hit(1.0, player.global_position)
	actor._physics_process(STEP)
	actor._physics_process(STEP)
	await rframes(2)
	var mid := root.get_viewport().get_texture().get_image()
	mid.save_png(out.path_join("hit_flash_mid.png"))
	actor._physics_process(STEP)
	actor._physics_process(STEP)
	await rframes(2)
	var after := root.get_viewport().get_texture().get_image()
	after.save_png(out.path_join("hit_flash_after.png"))
	await rframes(2)
	var after2 := root.get_viewport().get_texture().get_image()
	Engine.time_scale = 1.0
	print("world frozen (after vs after2): %s" % _img_diff(after, after2))
	print("flash on enemy (mid vs after): %s" % _img_diff(mid, after))
	print("hit flash shots saved to %s (before, mid, after)" % out)
	actor.free()

func _img_mean(img: Image) -> float:
	var total := 0.0
	var n := 0
	for y in range(0, img.get_height(), 4):
		for x in range(0, img.get_width(), 4):
			var c := img.get_pixel(x, y)
			total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			n += 1
	return total / maxf(1.0, float(n))

func _img_diff(a: Image, b: Image) -> String:
	if a.get_width() != b.get_width() or a.get_height() != b.get_height():
		return "size mismatch"
	var changed := 0
	var maxd := 0.0
	var w := a.get_width()
	var h := a.get_height()
	for y in range(0, h, 2):
		for x in range(0, w, 2):
			var pa := a.get_pixel(x, y)
			var pb := b.get_pixel(x, y)
			var d := absf(pa.r - pb.r) + absf(pa.g - pb.g) + absf(pa.b - pb.b)
			if d > 0.02:
				changed += 1
			maxd = maxf(maxd, d)
	return "%d changed px (sampled), max diff %.3f" % [changed, maxd]