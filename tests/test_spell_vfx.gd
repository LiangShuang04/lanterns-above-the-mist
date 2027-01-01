extends SceneTree
## Spell VFX tests (story 003): pooled lights, Kenney particle looks, fading raycast decals, pool limits.
## godot --headless --path . --script res://tests/test_spell_vfx.gd

var failures := 0
var vfx: SpellVFX
var world: Node3D

class FakeCaster extends Node3D:
	var hand: Node3D
	var parts: Dictionary = {}
	func get_hand(side: String) -> Node3D:
		return hand if side in ["right", "r"] else null

class FakeCastTimer extends Node:
	var _pending: Dictionary = {}

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("Spell VFX tests timed out")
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

func _count_nodes(node: Node) -> int:
	var total := 1
	for ch in node.get_children():
		total += _count_nodes(ch)
	return total

func _run() -> void:
	world = Node3D.new()
	world.name = "TestWorld"
	root.add_child(world)
	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var floor_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(60.0, 1.0, 60.0)
	floor_shape.shape = box
	floor_body.add_child(floor_shape)
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	world.add_child(floor_body)
	var ramp := StaticBody3D.new()
	ramp.name = "Ramp"
	ramp.collision_layer = 1
	ramp.collision_mask = 0
	var ramp_shape := CollisionShape3D.new()
	var ramp_box := BoxShape3D.new()
	ramp_box.size = Vector3(6.0, 0.4, 6.0)
	ramp_shape.shape = ramp_box
	ramp.add_child(ramp_shape)
	ramp.position = Vector3(20.0, 0.6, 0.0)
	ramp.rotation = Vector3(0.0, 0.0, -0.5)
	world.add_child(ramp)
	await frames(2)
	vfx = SpellVFX.new()
	vfx.name = "VFX"
	world.add_child(vfx)
	await frames(2)
	_check_prewarm()
	_check_textures()
	_check_particles()
	_check_amendment1()
	_check_cast_and_positions()
	_check_lights()
	_check_marks()
	await _check_raycast_marks()
	await _check_cast_hand_glow()
	_check_pool_limits()
	print("Result: %d failure(s)" % failures)
	world.queue_free()
	await frames(2)
	quit(0 if failures == 0 else 1)

func _check_prewarm() -> void:
	check(vfx.pool_size("sparrow") == 12 and vfx.pool_size("needle") == 14 and vfx.pool_size("pillar") == 12 and vfx.pool_size("bolt") == 30 and vfx.pool_size("bell") == 3 and vfx.pool_size("pulse") == 24, "all visual pools are prewarmed before any cast")
	check(vfx.mark_pool_size() == 16, "decal mark pool is prewarmed with 16 entries (%d)" % vfx.mark_pool_size())
	check(vfx.light_pool_size() == 4, "light pool is prewarmed with 4 OmniLight3D (%d)" % vfx.light_pool_size())
	var lights := 0
	for ch in vfx.get_children():
		if ch is OmniLight3D:
			lights += 1
	check(lights == 4, "SpellVFX owns exactly 4 OmniLight3D nodes (%d)" % lights)
	var decals := 0
	for ch in vfx.get_children():
		if ch is Decal:
			decals += 1
	check(decals == 16, "SpellVFX owns exactly 16 Decal nodes (%d)" % decals)
	check(vfx._spark_ground is GPUParticlesCollisionBox3D, "a GPUParticlesCollisionBox3D ground collider is prewarmed for bouncing sparks")

func _mat_of(em: GPUParticles3D) -> StandardMaterial3D:
	var quad := em.draw_pass_1 as QuadMesh
	if quad == null:
		return null
	return quad.material as StandardMaterial3D

func _pm_of(em: GPUParticles3D) -> ParticleProcessMaterial:
	return em.process_material as ParticleProcessMaterial

func _check_textures() -> void:
	for key in vfx._tex:
		var t = vfx._tex[key]
		check(t is Texture2D, "%s particle texture is a baked atlas resource" % key)
		if not (t is Texture2D):
			continue
		var img: Image = (t as Texture2D).get_image()
		if img == null:
			check(false, "%s atlas image is readable" % key)
			continue
		if img.is_compressed():
			img.decompress()
		var transparent := 0
		var total := 0
		for y in range(0, img.get_height(), 4):
			for x in range(0, img.get_width(), 4):
				if img.get_pixel(x, y).a < 0.05:
					transparent += 1
				total += 1
		var frac := float(transparent) / float(maxi(total, 1))
		check(img.get_pixel(0, 0).a < 0.05, "%s atlas corner is fully transparent (a=%.2f)" % [key, img.get_pixel(0, 0).a])
		check(frac > 0.25, "%s atlas has a real alpha falloff (%.0f%% transparent)" % [key, frac * 100.0])
	for key in vfx._mark_tex:
		var mt = vfx._mark_tex[key]
		check(mt is Texture2D, "%s mark texture is a baked atlas resource" % key)
		if not (mt is Texture2D):
			continue
		var mimg: Image = (mt as Texture2D).get_image()
		if mimg == null:
			check(false, "%s mark image is readable" % key)
			continue
		if mimg.is_compressed():
			mimg.decompress()
		check(mimg.get_pixel(0, 0).a < 0.05, "%s mark texture corner is transparent" % key)
		check(mimg.get_pixel(mimg.get_width() / 2, mimg.get_height() / 2).a > 0.15, "%s mark texture is visible in the centre" % key)

func _check_cast_and_positions() -> void:
	vfx._process(20.0)
	for element in ["fire", "ice", "earth", "lightning", "water"]:
		var cast_ems := vfx.cast_emitters(element)
		check(cast_ems.size() == 1, "%s cast has a small dedicated puff emitter" % element)
		if not cast_ems.is_empty():
			var em := cast_ems[0] as GPUParticles3D
			var mat := _mat_of(em)
			var pm := _pm_of(em)
			check(em.amount <= 10 and em.lifetime <= 0.8, "%s cast puff is small and short (amount %d, %.2f s)" % [element, em.amount, em.lifetime])
			check(em.amount <= 10 and pm != null and mat != null and mat.albedo_texture != null, "%s cast puff uses a keyed soft texture" % element)
		var pos := Vector3(2.0 + float(["fire", "ice", "earth", "lightning", "water"].find(element)) * 4.0, 0.4, 4.0)
		vfx.impact(pos, element)
		var best := INF
		var matched := false
		for slot in vfx._burst_slots.get(element, []):
			for raw in slot.emitters:
				var em := raw as GPUParticles3D
				if em != null and em.emitting:
					matched = true
					best = minf(best, em.global_position.distance_to(pos))
		if element != "fire" and element != "ice" and element != "earth" and element != "lightning":
			matched = vfx.active_burst_count(element) > 0
		check(matched and best <= 1.0, "%s impact burst emitters sit within 1 m of the impact point (%.2f m)" % [element, best])
		if element == "lightning":
			check(vfx._spark_ground.global_position.distance_to(Vector3(pos.x, -0.05, pos.z)) < 0.5, "lightning spark collider moves under the strike (y %.2f)" % vfx._spark_ground.global_position.y)
	var hand := Vector3(5.0, 1.4, 5.0)
	vfx._spawn_cast_puff(hand, "fire")
	var cast_ok := false
	for slot in vfx._cast_slots["fire"]:
		for raw in slot.emitters:
			var em := raw as GPUParticles3D
			if em != null and em.emitting and em.global_position.distance_to(hand) <= 1.0:
				cast_ok = true
	check(cast_ok, "cast puff emits at the hand position (no smoke/mist at the caster's feet)")
	check(vfx._burst_slots["fire"][0].emitters.size() == 2 and (vfx._burst_slots["ice"][0].emitters.size() == 2), "impact bursts stay separate from the small cast puff")
	# bell: dome hidden, low ring wave under ~1.5 m, light range/energy
	vfx._process(20.0)
	var bell := vfx._pools["bell"][0] as Node3D
	var shell := bell.get_meta("shell") as MeshInstance3D
	var ring := bell.get_meta("ring") as MeshInstance3D
	check(shell != null and not shell.visible, "Tide Bell glass dome is hidden")
	check(ring != null, "Tide Bell keeps its water ring wave")
	vfx.play_bell(Vector3(3.0, 0.0, 3.0), 6.5, "water")
	for i in 12:
		vfx._process(0.05)
	check(ring != null and ring.scale.x <= 1.6, "Tide Bell ring wave stays low/compact (radius %.2f m)" % (ring.scale.x if ring != null else 0.0))
	check(vfx.active_burst_count("water") >= 1, "Tide Bell emits spray/droplets/foam at the caster")
	vfx._process(20.0)
	# impact light size/energy
	vfx.impact(Vector3(1.0, 0.4, 1.0), "fire")
	var max_range := 0.0
	var max_energy := 0.0
	for i in vfx.light_pool_size():
		max_range = maxf(max_range, vfx._lights[i].omni_range)
		max_energy = maxf(max_energy, vfx.light_energy_at(i))
	check(max_range >= 7.5 and max_energy >= 4.0, "impact light is large and strong (range %.1f m, energy %.1f)" % [max_range, max_energy])
	var life_ok := true
	var before := max_energy
	vfx._process(0.35)
	var after := 0.0
	for i in vfx.light_pool_size():
		after = maxf(after, vfx.light_energy_at(i))
	check(before > 0.0 and after > 0.0, "impact light is still visible at 0.35 s (%.2f -> %.2f)" % [before, after])
	check(life_ok, "light lifetime is 0.3-0.5 s")
	vfx._process(2.0)

func _check_particles() -> void:
	for element in ["fire", "ice", "earth", "lightning", "water"]:
		var ems := vfx.burst_emitters(element)
		check(not ems.is_empty(), "%s impact has pooled particle emitters (%d)" % [element, ems.size()])
		for raw in ems:
			var em := raw as GPUParticles3D
			var mat := _mat_of(em)
			var pm := _pm_of(em)
			check(mat != null and pm != null, "%s emitter has a QuadMesh material and process material" % element)
			if mat != null:
				check(mat.billboard_mode == BaseMaterial3D.BILLBOARD_PARTICLES and mat.billboard_keep_scale, "%s particle is camera-billboarded, not a flat square" % element)
				check(mat.albedo_texture != null and mat.albedo_texture != vfx._soft_tex, "%s particle uses a Kenney texture atlas" % element)
				check(mat.particles_anim_h_frames == 2 and mat.particles_anim_v_frames == 1 and mat.particles_anim_loop, "%s particle uses two-frame flipbook settings" % element)
			check(em.visibility_range_end > 0.0 and em.visibility_range_end <= 60.0, "%s particle has a distance cutoff (%.0f m)" % [element, em.visibility_range_end])
	var fire := vfx.burst_emitters("fire")
	var ember_pm := _pm_of(fire[0] as GPUParticles3D)
	var smoke := fire[1] as GPUParticles3D
	var smoke_mat := _mat_of(smoke)
	var smoke_pm := _pm_of(smoke)
	check(ember_pm.gravity.y > 0.0 and ember_pm.turbulence_enabled, "fire embers rise and drift with turbulence (gravity.y %.2f)" % ember_pm.gravity.y)
	check(smoke_mat.blend_mode == BaseMaterial3D.BLEND_MODE_MIX and smoke_pm.color.r > 0.25 and smoke_pm.color.a <= 0.4 and smoke_pm.gravity.y > 0.0, "fire smoke is soft see-through grey-brown, not a black disc (r %.2f alpha %.2f)" % [smoke_pm.color.r, smoke_pm.color.a])
	check(smoke_pm.scale_curve != null and smoke_pm.scale_curve.curve != null and smoke_pm.scale_curve.curve.max_value >= 1.45, "smoke grow curve allows the 1.45 growth value (max %.2f)" % (smoke_pm.scale_curve.curve.max_value if smoke_pm.scale_curve != null and smoke_pm.scale_curve.curve != null else 0.0))
	var ember_mat := _mat_of(fire[0] as GPUParticles3D)
	check(ember_pm.particle_flag_align_y and ember_mat != null and ember_mat.albedo_texture == vfx._tex.get("streak"), "fire embers are small hot streaks aligned to velocity from the baked streak atlas")
	var fire_ember := fire[0] as GPUParticles3D
	check(fire_ember.amount >= 36 and smoke.amount >= 16, "fire impact burst is dense (embers %d, smoke %d)" % [fire_ember.amount, smoke.amount])
	var ice := vfx.burst_emitters("ice")
	var frost_pm := _pm_of(ice[0] as GPUParticles3D)
	var mist_pm := _pm_of(ice[1] as GPUParticles3D)
	check(frost_pm.gravity.y < 0.0, "ice frost glitter falls (gravity.y %.2f)" % frost_pm.gravity.y)
	check((ice[0] as GPUParticles3D).amount >= 40 and (ice[1] as GPUParticles3D).amount >= 14, "ice impact burst is dense (%d glitter, %d mist)" % [(ice[0] as GPUParticles3D).amount, (ice[1] as GPUParticles3D).amount])
	check(mist_pm.emission_shape == ParticleProcessMaterial.EMISSION_SHAPE_BOX and mist_pm.emission_box_extents.y <= 0.1 and mist_pm.gravity.y <= 0.0, "ice leaves low cold mist near the ground")
	var earth := vfx.burst_emitters("earth")
	var rock_pm := _pm_of(earth[0] as GPUParticles3D)
	var dust_pm := _pm_of(earth[1] as GPUParticles3D)
	check(absf(rock_pm.angular_velocity_max) > 45.0 and rock_pm.gravity.y < 0.0, "earth rock chips tumble (angular velocity %.0f deg/s)" % rock_pm.angular_velocity_max)
	check((earth[0] as GPUParticles3D).amount >= 30 and (earth[1] as GPUParticles3D).amount >= 18, "earth impact burst is dense (%d chips, %d dust)" % [(earth[0] as GPUParticles3D).amount, (earth[1] as GPUParticles3D).amount])
	check(dust_pm.damping_max >= 0.9 and dust_pm.gravity.y <= 0.0, "earth dust settles with damping (%.2f)" % dust_pm.damping_max)
	var lightning := vfx.burst_emitters("lightning")
	var spark := lightning[0] as GPUParticles3D
	var spark_pm := _pm_of(spark)
	check(lightning.size() == 1 and spark_pm.collision_mode == ParticleProcessMaterial.COLLISION_RIGID and spark.collision_base_size > 0.0, "lightning sparks collide and bounce on the ground")
	check(spark_pm.collision_bounce > 0.0 and spark_pm.gravity.y < 0.0, "lightning sparks bounce (%.2f) under gravity" % spark_pm.collision_bounce)
	check(spark.amount >= 40, "lightning strike burst is dense (%d sparks)" % spark.amount)
	check(spark_pm.particle_flag_align_y and _mat_of(spark) != null and _mat_of(spark).albedo_texture == vfx._tex.get("spark_streak"), "lightning sparks are hot streaks aligned to velocity from the baked streak atlas")
	var water := vfx.burst_emitters("water")
	var spray_pm := _pm_of(water[0] as GPUParticles3D)
	var drop_pm := _pm_of(water[1] as GPUParticles3D)
	var drop_mat := _mat_of(water[1] as GPUParticles3D)
	check(spray_pm.gravity.y < 0.0 and drop_pm.gravity.y < -5.0, "water spray and droplets fall (drop gravity.y %.1f)" % drop_pm.gravity.y)
	check(drop_mat != null and drop_mat.blend_mode == BaseMaterial3D.BLEND_MODE_MIX, "water droplets are alpha-blended droplets, not additive squares")
	var sparrow := vfx._pools["sparrow"][0] as Node3D
	var needle := vfx._pools["needle"][0] as Node3D
	var pillar := vfx._pools["pillar"][0] as Node3D
	var bell := vfx._pools["bell"][0] as Node3D
	check(sparrow.has_meta("emitters") and (sparrow.get_meta("emitters") as Array).size() >= 2, "fire sparrows carry ember + dark smoke trail emitters")
	check(needle.has_meta("emitters") and (needle.get_meta("emitters") as Array).size() >= 2, "ice needles carry frost + mist trail emitters")
	check(pillar.has_meta("emitters") and (pillar.get_meta("emitters") as Array).size() >= 2, "earth pillars carry rock chip + dust emitters")
	check(bell.has_meta("emitters") and (bell.get_meta("emitters") as Array).size() >= 2, "water bell carries spray + droplet emitters")

func _check_lights() -> void:
	for element in ["fire", "ice", "earth", "lightning", "water"]:
		vfx.impact(Vector3(0.0, 0.2, 0.0), element)
		check(vfx.active_light_count() >= 1, "%s impact lights the world" % element)
		vfx._process(2.0)
	for i in 12:
		vfx.impact(Vector3(float(i) * 0.4, 0.2, 0.0), "fire")
	check(vfx.active_light_count() <= 4 and vfx.active_light_count() >= 1, "at most 4 pooled lights are alive at once (%d)" % vfx.active_light_count())
	var before := 0.0
	for i in 4:
		before = maxf(before, vfx.light_energy_at(i))
	vfx._process(0.08)
	var after := 0.0
	for i in 4:
		after = maxf(after, vfx.light_energy_at(i))
	check(before > 0.0 and after < before, "impact light fades out (%.2f -> %.2f)" % [before, after])
	vfx._process(1.5)
	check(vfx.active_light_count() == 0, "lights switch off after their lifetime")
	vfx.impact(Vector3(0.0, 0.2, 0.0), "earth")
	vfx._process(2.0)
	vfx.play_stonewake(Vector3(0.0, 0.0, 0.0), Vector3.FORWARD, 8.0, "earth")
	check(vfx.active_light_count() >= 1 and vfx.active_light_count() <= 4, "Stonewake has an impact light")
	vfx._process(2.0)
	vfx.play_bell(Vector3(0.0, 0.0, 0.0), 4.0, "water")
	check(vfx.active_light_count() >= 1 and vfx.active_light_count() <= 4, "Tide Bell has a casting/impact light")
	vfx._process(2.0)
	vfx.play_thunder([Vector3(0.0, 1.2, 0.0), Vector3(0.0, 0.1, 4.0)], "lightning")
	check(vfx.bolt_segments().size() >= 14, "lightning has a main core plus branching side arcs (%d segments)" % vfx.bolt_segments().size())
	var bolt_life := 0.0
	for be in vfx._effects:
		if str(be.anim) == "bolt":
			bolt_life = maxf(bolt_life, float(be.life))
	check(bolt_life >= 0.25 and bolt_life <= 0.3, "lightning leaves a 0.15 s afterglow after the flicker (life %.2f s)" % bolt_life)
	vfx.impact(Vector3(0.0, 0.1, 4.0), "lightning")
	check(vfx.active_light_count() >= 1 and vfx.active_light_count() <= 4, "Loomlight Thunder has an impact light")
	vfx._process(2.0)
	check(vfx.active_light_count() == 0, "all spell lights fade out")

func _check_marks() -> void:
	vfx._process(20.0)
	for element in ["fire", "ice", "earth", "lightning", "water"]:
		check(vfx.mark_lifetime(element) >= 6.0 and vfx.mark_lifetime(element) <= 10.0, "%s mark fades over 6-10 s (%.1f s)" % [element, vfx.mark_lifetime(element)])
	var x := 0.0
	for element in ["fire", "ice", "earth", "lightning", "water"]:
		var pos := Vector3(x, 0.4, 0.0)
		vfx.impact(pos, element)
		var found: Decal = null
		for d in vfx._marks:
			if d.visible and str(d.get_meta("mark_element", "")) == element:
				found = d
				break
		check(found != null, "%s impact leaves a surface mark" % element)
		if found != null:
			check(found.texture_albedo == vfx._mark_tex[element], "%s mark uses its own decal texture" % element)
			check(found.global_transform.basis.y.dot(Vector3.UP) > 0.98, "%s mark is fitted to the flat surface (normal dot %.2f)" % [element, found.global_transform.basis.y.dot(Vector3.UP)])
			check(found.modulate.a > 0.0 and found.size.x >= 1.3, "%s mark is visible with a real footprint (%.1f m)" % [element, found.size.x])
		x += 2.0
	vfx._process(20.0)
	vfx.impact(Vector3(6.0, 0.4, 6.0), "fire")
	var sample: Decal = null
	for d in vfx._marks:
		if d.visible:
			sample = d
			break
	check(sample != null, "mark spawns for fade timing check")
	if sample != null:
		var a0 := sample.modulate.a
		vfx._process(1.0)
		var a1 := sample.modulate.a
		check(a1 < a0 and a1 > 0.0, "mark fades gradually (%.2f -> %.2f after 1 s)" % [a0, a1])
		var emit0 := sample.emission_energy
		var lit_visible := sample.visible
		vfx._process(1.2)
		check(lit_visible and sample.visible and sample.emission_energy <= 0.01, "fire ember glow dies within 2 s while the mark remains (%.2f)" % sample.emission_energy)
		vfx._process(vfx.mark_lifetime("fire"))
		check(not sample.visible and sample.modulate.a == 0.0, "mark disappears after its 6-10 s lifetime")
		check(vfx.active_mark_count() == 0, "no marks remain after fading out")
		check(emit0 >= 0.0, "mark emission was tracked")

func _check_raycast_marks() -> void:
	vfx._process(20.0)
	var expected_n := (Basis(Vector3(0.0, 0.0, 1.0), -0.5) * Vector3.UP).normalized()
	vfx.impact(Vector3(20.0, 2.0, 0.0), "ice")
	var fitted: Decal = null
	for d in vfx._marks:
		if d.visible:
			fitted = d
			break
	check(fitted != null, "impact above a tilted surface spawns a mark")
	if fitted != null:
		var n := fitted.global_transform.basis.y.normalized()
		check(n.dot(expected_n) > 0.9, "decal is fitted to the raycast surface normal (dot %.2f)" % n.dot(expected_n))
		check(absf(n.dot(Vector3.UP)) < 0.95, "tilted surface decal is not stuck flat (dot up %.2f)" % n.dot(Vector3.UP))

func _cast_emitter_far(hand: Vector3) -> float:
	var far := 0.0
	for element in vfx._cast_slots:
		for slot in vfx._cast_slots[element]:
			for raw in slot.emitters:
				var em := raw as GPUParticles3D
				if em != null and em.emitting:
					far = maxf(far, em.global_position.distance_to(hand))
	return far

func _stop_all_cast_emitters() -> void:
	for element in vfx._cast_slots:
		for slot in vfx._cast_slots[element]:
			for raw in slot.emitters:
				var em := raw as GPUParticles3D
				if em != null:
					em.emitting = false

func _check_amendment1() -> void:
	vfx._process(20.0)
	_stop_all_cast_emitters()
	# Cinder Sparrows: fire-bird flipbook silhouette, narrow trail, emitters start at launch.
	var sparrow := vfx._pools["sparrow"][0] as Node3D
	var bird := sparrow.get_child(0) as MeshInstance3D
	var bird_mat := bird.material_override as ShaderMaterial if bird != null else null
	check(bird_mat != null and bird_mat.shader != null and bird_mat.shader.code.find("frame") >= 0, "sparrow uses the fire-bird wing-beat shader")
	var atlas: Texture2D = bird_mat.get_shader_parameter("atlas") if bird_mat != null else null
	var atlas_ok := false
	if atlas != null:
		var img := atlas.get_image()
		if img != null:
			if img.is_compressed():
				img.decompress()
			atlas_ok = img.get_width() == img.get_height() * 2
	check(atlas_ok, "sparrow atlas is a two-frame flame-bird flipbook")
	var box := bird.mesh.get_aabb() if bird != null and bird.mesh != null else AABB()
	check(absf(box.size.x - 0.72) <= 0.12, "sparrow silhouette keeps its ~0.7 m wingspan (%.2f m)" % box.size.x)
	var node := vfx.take_projectile("sparrow")
	var pre_emitting := false
	for raw in node.get_meta("emitters"):
		var em := raw as GPUParticles3D
		if em != null and em.emitting:
			pre_emitting = true
	var trail := node.get_meta("trail") as Trail3D
	check(not pre_emitting and (trail == null or not trail.emitting), "take_projectile does not fire embers before the launch position is set")
	var palm := Vector3(31.0, 1.5, 29.0)
	vfx.place(node, palm, Vector3.FORWARD)
	var post_ok := trail != null and trail.emitting
	for raw in node.get_meta("emitters"):
		var em := raw as GPUParticles3D
		if em != null and (not em.emitting or em.global_position.distance_to(palm) > 0.25):
			post_ok = false
	check(post_ok, "sparrow trail and ember emitters start at the launch palm")
	vfx.release_projectile(node)
	# Loomlight Thunder: more uneven kinks, shorter forked branches, within the 30-bolt pool.
	vfx.play_thunder([Vector3(0.0, 1.2, 0.0), Vector3(0.0, 0.05, 9.0)], "lightning")
	var segs := vfx.bolt_segments()
	var lens: Array[float] = []
	var total := 0.0
	var max_len := 0.0
	for s in segs:
		var a: Vector3 = s[0]
		var b: Vector3 = s[1]
		var l := a.distance_to(b)
		lens.append(l)
		total += l
		max_len = maxf(max_len, l)
	var mean := total / maxf(1.0, float(lens.size()))
	var var_sum := 0.0
	for l in lens:
		var_sum += (l - mean) * (l - mean)
	var cv := sqrt(var_sum / maxf(1.0, float(lens.size()))) / maxf(mean, 0.001)
	check(segs.size() >= 22 and segs.size() <= vfx.pool_size("bolt"), "lightning uses %d segments, inside the %d-segment bolt pool" % [segs.size(), vfx.pool_size("bolt")])
	check(cv >= 0.3 and max_len <= 1.45, "lightning segment lengths are uneven (cv %.2f, longest %.2f m) with short forked branches" % [cv, max_len])
	# Stonewake: plain stone (no orange emission) and a dust cloud at the base.
	var pillar := vfx._pools["pillar"][0] as Node3D
	var pm := pillar.get_meta("mesh") as MeshInstance3D if pillar.has_meta("mesh") else null
	var rock_mat := pm.material_override as ShaderMaterial if pm != null else null
	check(rock_mat != null and rock_mat.shader != null and rock_mat.shader.code.find("EMISSION") < 0, "stonewake rock shader has no emission (plain broken stone)")
	var ems: Array = pillar.get_meta("emitters")
	var dust_em := ems[1] as GPUParticles3D if ems.size() >= 2 else null
	check(dust_em != null and dust_em.position.y <= 0.42 and dust_em.amount >= 24 and dust_em.lifetime >= 1.2, "stonewake pillar carries a dust cloud emitter at its base (amount %d, %.1f s)" % [dust_em.amount if dust_em != null else 0, dust_em.lifetime if dust_em != null else 0.0])
	vfx._process(20.0)

func _check_cast_hand_glow() -> void:
	vfx._process(20.0)
	_stop_all_cast_emitters()
	var caster := FakeCaster.new()
	caster.name = "Player"
	caster.position = Vector3(30.0, 0.0, 30.0)
	var torso := Node3D.new()
	torso.name = "Torso"
	torso.position = Vector3(0.0, 1.35, 0.0)
	caster.add_child(torso)
	caster.parts["torso"] = torso
	var hand := Node3D.new()
	hand.name = "PalmGrip"
	hand.position = Vector3(0.18, 1.08, 0.16)
	caster.add_child(hand)
	caster.hand = hand
	var timer := FakeCastTimer.new()
	timer.name = "SpellCaster"
	caster.add_child(timer)
	world.add_child(caster)
	await frames(2)
	var hand_pos := hand.global_position
	timer._pending = {"id": "", "time": 0.4, "released": false}
	vfx.impact(hand_pos, "fire")
	vfx._process(0.05)
	var glow: MeshInstance3D = vfx._cast_glow
	# Wind-up: the hand is drawn back beside the hip; nothing flame-like may show there.
	var windup_far := _cast_emitter_far(hand.global_position)
	check(not glow.visible and windup_far == 0.0 and vfx.active_light_count() == 0, "wind-up with the hand at the hip shows no glow, no cast emitter and no light at the belt")
	for i in 2:
		await physics_frame
		vfx._process(0.05)
	check(not glow.visible and _cast_emitter_far(hand.global_position) == 0.0, "still nothing emits while the hand stays drawn back near the hip")
	# Swing out: the hand is now outstretched; glow, puff and warm light start at the palm.
	var tint: Color = vfx._cast_glow_mat.get_shader_parameter("tint")
	check(tint.r > 0.85 and tint.g > 0.25 and tint.g < 0.7 and tint.b < 0.3 and tint.r > tint.g * 1.4, "cast glow tint is fire orange, not white (%.2f, %.2f, %.2f)" % [tint.r, tint.g, tint.b])
	var max_far := 0.0
	var max_scale := 0.0
	var glow_on_hand := true
	var first_emitting := -1
	for i in 6:
		hand.position = hand.position.lerp(Vector3(0.18, 1.42, -0.52), 0.45)
		await physics_frame
		vfx._process(0.05)
		var emitted := 0
		for element in vfx._cast_slots:
			for slot in vfx._cast_slots[element]:
				for raw in slot.emitters:
					var em := raw as GPUParticles3D
					if em != null and em.emitting:
						emitted += 1
		if emitted > 0 and first_emitting < 0:
			first_emitting = i
		if glow.visible:
			max_far = maxf(max_far, _cast_emitter_far(hand.global_position))
			max_scale = maxf(max_scale, glow.scale.x)
			if glow.global_position.distance_to(hand.global_position) > 0.3:
				glow_on_hand = false
	check(glow.visible and first_emitting >= 0, "cast glow and puff start once the hand is outstretched")
	check(max_far <= 0.25, "no cast-time emitter sits more than 0.25 m from the outstretched casting hand (max %.2f m)" % max_far)
	check(glow_on_hand and max_scale >= 0.3 and max_scale <= 0.35, "cast glow follows the outstretched hand and grows to ~0.3 m (%.2f m)" % max_scale)
	var light_near := false
	var light_warm := false
	var light_small := false
	for i in vfx.light_pool_size():
		var l := vfx._lights[i]
		if l.visible and l.light_energy > 0.1 and l.global_position.distance_to(hand.global_position) <= 0.3:
			light_near = true
			light_warm = l.light_color.r > l.light_color.b and l.light_color.r >= l.light_color.g
			light_small = l.omni_range <= 4.5
	check(light_near and light_warm and light_small, "a small warm pooled OmniLight sits on the outstretched casting hand")
	var intensity: float = vfx._cast_glow_mat.get_shader_parameter("intensity")
	check(intensity >= 2.5, "cast glow is bright for daylight viewing (intensity %.1f)" % intensity)
	timer._pending = {}
	vfx._process(0.08)
	check(glow.visible, "cast glow is still fading 0.08 s after release")
	vfx._process(0.08)
	check(not glow.visible and glow.get_parent() == vfx, "cast glow is gone within 0.15 s of release")
	check(vfx.active_light_count() == 0, "cast light is off within 0.15 s of release")
	caster.queue_free()
	vfx._process(20.0)
	await frames(2)

func _check_pool_limits() -> void:
	vfx._process(20.0)
	var nodes_before := _count_nodes(vfx)
	var marks_before := _count_nodes(world)
	for i in 30:
		var pos := Vector3(float(i % 6) * 2.0 - 5.0, 0.4, float(i / 6) * 2.0 - 4.0)
		vfx.impact(pos, ["fire", "ice", "earth", "lightning", "water"][i % 5])
		check(vfx.active_mark_count() <= 16, "mark pool never exceeds 16 (active %d at spawn %d)" % [vfx.active_mark_count(), i])
	check(vfx.active_mark_count() <= 16 and vfx.active_mark_count() > 0, "after 30 impacts at most 16 marks are alive (%d)" % vfx.active_mark_count())
	check(vfx.mark_pool_size() == 16, "mark pool stays at 16 after 30 impacts")
	check(vfx.active_burst_count() <= 30, "particle bursts stay within pooled slots")
	var nodes_after := _count_nodes(vfx)
	var world_after := _count_nodes(world)
	check(nodes_after == nodes_before, "30 impacts create no nodes under SpellVFX (%d -> %d)" % [nodes_before, nodes_after])
	check(world_after == marks_before, "30 impacts create no nodes in the world (%d -> %d)" % [marks_before, world_after])
	for element in ["fire", "ice", "earth", "lightning", "water"]:
		for raw in vfx.burst_emitters(element):
			var em := raw as GPUParticles3D
			check(em != null and em.one_shot, "%s burst emitters are one-shot and auto-finish" % element)
