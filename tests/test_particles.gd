extends SceneTree
## gfx-particles team test (story 015): petals, embers and dust that move with the wind.
## Checks the shared wind model (one direction, gusts, storm boost), tumbling petals,
## wind-borne dust, warm lantern embers at night with a distance cutoff, the low-preset
## particle cut and a small particle budget.

const WIND_STORM_MUL := 2.2

var failures := 0


func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Particles test timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await process_frame

func _wind(ambient: Node) -> Dictionary:
	return ambient.call("wind_state") as Dictionary

func _haccel(node: GPUParticles3D) -> Vector3:
	var pm := node.process_material as ParticleProcessMaterial
	if pm == null:
		return Vector3.ZERO
	var g: Vector3 = pm.gravity
	g.y = 0.0
	return g

func _run() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main := scene.instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(10)

	var lifes := main.get_children().filter(func(c): return c.name == "AmbientLife")
	check(lifes.size() == 1 and lifes[0] is AmbientLife, "one child node 'AmbientLife' under the world (%d found)" % lifes.size())
	var ambient := lifes[0] as Node
	await frames(2)
	var player := main.get_node_or_null("Player") as Node3D
	var weather := main.get_node_or_null("Weather")
	if weather != null and weather.has_method("force_state"):
		weather.call("force_state", "clear")

	# ---- the shared wind: one direction, evolving speed, gusts
	check(ambient.has_method("wind_state"), "AmbientLife exposes wind_state()")
	var w: Dictionary = _wind(ambient)
	check(w.has("dir") and w.has("base") and w.has("speed") and w.has("gust") and w.has("storm"), "wind_state carries dir, base, speed, gust and storm")
	var dir0: Vector3 = w.dir
	check(is_equal_approx(dir0.length(), 1.0) and float(w.speed) > 0.0 and float(w.gust) >= 0.0, "wind direction is a unit vector, speed positive, gust not negative")
	# gusts come and go: sample the wind for a few seconds
	var saw_gust := false
	for i in 28:
		await create_timer(0.25).timeout
		if float(_wind(ambient).gust) > 0.05:
			saw_gust = true
			break
	check(saw_gust, "gusts swell and fade over a few seconds")
	var petals := ambient.get_node_or_null("Petals") as GPUParticles3D
	check(petals != null, "petal emitter exists")
	await frames(2)
	var a_pet: Vector3 = _haccel(petals)
	check(a_pet.length() > 0.05, "petals are pushed by the wind (horizontal accel %.2f m/s^2)" % a_pet.length())
	if a_pet.length() > 0.05:
		var d0 := a_pet.normalized()
		var dh := Vector2(dir0.x, dir0.z)
		if dh.length() > 0.001:
			var dot := d0.dot(Vector3(dh.x, 0.0, dh.y).normalized())
			check(dot > 0.99, "petal wind matches the shared wind direction (dot %.3f)" % dot)

	# ---- every drifting emitter shares the one wind
	var dust := ambient.get_node_or_null("WindDust") as GPUParticles3D
	check(dust != null, "wind-borne dust emitter exists")
	var a_dust: Vector3 = _haccel(dust) if dust != null else Vector3.ZERO
	if a_dust.length() > 0.05 and a_pet.length() > 0.05:
		check(a_dust.normalized().dot(a_pet.normalized()) > 0.995, "dust and petals share the same wind direction (dot %.3f)" % a_dust.normalized().dot(a_pet.normalized()))
	check(dust != null and (dust.process_material as ParticleProcessMaterial) != null and (dust.process_material as ParticleProcessMaterial).turbulence_enabled, "dust churns with turbulence, lifted by gusts")
	check(petals != null and petals.process_material != null and (petals.process_material as ParticleProcessMaterial).turbulence_enabled and (petals.process_material as ParticleProcessMaterial).angular_velocity_min < 0.0 and (petals.process_material as ParticleProcessMaterial).angular_velocity_max > 0.0, "petals tumble: spin both ways with turbulent flutter")

	# ---- the wind equation holds and storms strengthen the same wind
	var w_calm: Dictionary = _wind(ambient)
	check(is_equal_approx(float(w_calm.speed), float(w_calm.base) * (1.0 + WIND_STORM_MUL * float(w_calm.storm)) + float(w_calm.gust)), "calm wind obeys speed = base + gust (%.3f = %.3f + %.3f)" % [float(w_calm.speed), float(w_calm.base), float(w_calm.gust)])

	# ---- storms strengthen the same wind
	if weather != null and weather.has_method("force_state"):
		weather.call("force_state", "storm")
		await create_timer(0.7).timeout
		var w_storm: Dictionary = _wind(ambient)
		check(float(w_storm.storm) > 0.95, "storm level read from the Weather node (%.2f)" % float(w_storm.storm))
		check(is_equal_approx(float(w_storm.speed), float(w_storm.base) * (1.0 + WIND_STORM_MUL * float(w_storm.storm)) + float(w_storm.gust)), "storm wind obeys the storm multiplier (%.3f = %.3f * %.1f + %.3f)" % [float(w_storm.speed), float(w_storm.base), 1.0 + WIND_STORM_MUL * float(w_storm.storm), float(w_storm.gust)])
		check(float(w_storm.base) * (1.0 + WIND_STORM_MUL * float(w_storm.storm)) > float(w_calm.base) + float(w_calm.gust) - 0.4, "storm pushes harder than the calm wind it replaced")
		weather.call("force_state", "clear")
		await create_timer(0.7).timeout

	# ---- embers rise from the lanterns at night, with a distance cutoff
	var ember_holder := ambient.get_node_or_null("Embers") as Node3D
	var embers: Array = ember_holder.get_children() if ember_holder != null else []
	var lanterns := main.get_node_or_null("SectTemple/Lanterns") as Node3D
	var lantern_nodes: Array = lanterns.get_children() if lanterns != null else []
	check(embers.size() >= 1 and embers.size() == lantern_nodes.size(), "one ember emitter per stone lantern (%d embers, %d lanterns)" % [embers.size(), lantern_nodes.size()])
	var ember_ok := true
	var warm := true
	for e in embers:
		var p := e as GPUParticles3D
		if p == null or p.process_material == null or p.draw_pass_1 == null:
			ember_ok = false
			continue
		var pm := p.process_material as ParticleProcessMaterial
		if not (pm.color.r > pm.color.b and pm.direction.y > 0.9):
			warm = false
		var mat := (p.draw_pass_1 as QuadMesh).material as StandardMaterial3D if p.draw_pass_1 is QuadMesh else null
		if mat == null or mat.blend_mode != BaseMaterial3D.BLEND_MODE_ADD or not mat.emission_enabled or mat.emission_energy_multiplier > 1.0:
			ember_ok = false
		# sits at a lantern chamber, not floating in the air
		var nearest := INF
		for ln in lantern_nodes:
			var lp: Vector3 = (ln as Node3D).global_position
			nearest = minf(nearest, Vector2(p.global_position.x - lp.x, p.global_position.z - lp.z).length())
		if nearest > 0.5:
			ember_ok = false
	check(ember_ok and warm, "embers: warm additive glow rising from each lantern chamber, no bloom blow-out")

	var dn := main.get_node_or_null("DayNight")
	var night_ok := false
	var far_ok := false
	if dn != null and dn.has_method("set_hour") and player != null and not embers.is_empty():
		dn.paused = true
		var home := player.global_position
		# stand next to the first lantern so at least one ember is in range
		player.global_position = (lantern_nodes[0] as Node3D).global_position + Vector3(2.0, 0.0, 0.0)
		dn.set_hour(23.5)
		await create_timer(0.7).timeout
		var near_lit := 0
		var lit := 0
		for e in embers:
			var p := e as GPUParticles3D
			if p.emitting and p.visible:
				lit += 1
			if p.global_position.distance_to(player.global_position) < 26.0:
				near_lit += 1
		night_ok = near_lit > 0 and lit == near_lit
		# walk away: every ember out of range must stop
		player.global_position = Vector3(-55.0, home.y, -55.0)
		await create_timer(0.7).timeout
		far_ok = true
		for e in embers:
			var p := e as GPUParticles3D
			if p.global_position.distance_to(player.global_position) > 26.0 and (p.emitting or p.visible):
				far_ok = false
		dn.set_hour(12.0)
		await create_timer(0.7).timeout
		var day_off := true
		for e in embers:
			var p := e as GPUParticles3D
			if p.emitting or p.visible:
				day_off = false
		check(day_off, "embers rest by day")
		player.global_position = home
	check(night_ok, "embers glow at the lanterns near the player at night (%d embers)" % embers.size())
	check(far_ok, "embers stop when the player walks out of range")

	# ---- dust follows the player like the other local emitters
	if player != null and dust != null:
		var before := dust.global_position
		player.global_position += Vector3(3.0, 0.0, -2.0)
		await frames(3)
		check(dust.global_position.distance_to(before) > 1.0 and dust.global_position.distance_to(player.global_position) < 6.0, "dust drifts low and follows the player")
		player.global_position -= Vector3(3.0, 0.0, -2.0)

	# ---- the low preset cuts the counts
	var go := main.get_node_or_null("GraphicsOptions")
	check(go != null and go.has_method("apply_preset"), "GraphicsOptions with apply_preset present")
	if go != null:
		go.call("apply_preset", "ultra", {})
		await frames(3)
		var total_ultra := _ambient_particles(ambient)
		var petals_ultra := petals.amount
		go.call("apply_preset", "low", {})
		await frames(3)
		var total_low := _ambient_particles(ambient)
		check(petals.amount < petals_ultra and total_low < total_ultra, "low preset cuts particle counts (petals %d -> %d, ambient total %d -> %d)" % [petals_ultra, petals.amount, total_ultra, total_low])
		go.call("apply_preset", "ultra", {})
		await frames(3)
		check(petals.amount == petals_ultra, "ultra restores the authored counts")

	# ---- budget
	var total := _ambient_particles(ambient)
	check(total > 80 and total <= 500, "ambient particle budget kept low: %d particles total" % total)

	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _ambient_particles(ambient: Node) -> int:
	var total := 0
	for p in ambient.find_children("*", "GPUParticles3D", true, false):
		total += (p as GPUParticles3D).amount
	return total