extends SceneTree
## tests/test_graphics_dresser.gd — ModelDresser: player/enemy/NPC material dressing,
## protected owner surfaces, deferred appearance, one-shot roots and cached materials.

var failures := 0
var _main: Node3D
var _dresser: Node

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("test_graphics_dresser timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await process_frame

func _quad_mesh(mat: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for v in [Vector3(-0.5, -0.5, 0), Vector3(0.5, -0.5, 0), Vector3(0.5, 0.5, 0),
			Vector3(-0.5, -0.5, 0), Vector3(0.5, 0.5, 0), Vector3(-0.5, 0.5, 0)]:
		st.add_vertex(v)
	var mesh := st.commit()
	mesh.surface_set_material(0, mat)
	return mesh

func _std(name: String, tint: Color, emission := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = name
	m.albedo_color = tint
	m.roughness = 0.85
	if emission:
		m.emission_enabled = true
		m.emission = tint
		m.emission_energy_multiplier = 2.0
	return m

func _part(root: Node3D, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _quad_mesh(mat)
	root.add_child(mi)
	return mi

func _run() -> void:
	_main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(_main)
	current_scene = _main
	await frames(40)

	_dresser = _main.get_node_or_null("ModelDresser")
	check(_dresser != null and _dresser is ModelDresser, "world installs a ModelDresser node")
	if _dresser == null:
		_finish()
		return
	check(ModelDresser.install(_main) == _dresser, "install() is idempotent per world")
	check(not _dresser.is_processing() and not _dresser.is_physics_processing(), "ModelDresser does no per-frame processing")

	# Player model is dressed and its library materials are cached.
	var player := _main.get_node_or_null("Player") as Node3D
	check(player != null and player.has_meta(ModelDresser.META_DONE), "player root is dressed")
	check(int(player.get_meta(ModelDresser.META_COUNT, 0)) > 0, "player had surfaces dressed (%d)" % int(player.get_meta(ModelDresser.META_COUNT, 0)))
	var player_surfaces := 0
	var player_dressed := 0
	var player_textured := 0
	for m in player.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in range(mi.mesh.get_surface_count()):
			player_surfaces += 1
			var ov := mi.get_surface_override_material(i)
			if ov is BaseMaterial3D:
				player_dressed += 1
				if (ov as BaseMaterial3D).albedo_texture != null:
					player_textured += 1
	check(player_surfaces > 0 and player_dressed == player_surfaces, "every player surface has an override material (%d/%d)" % [player_dressed, player_surfaces])
	check(player_textured == player_dressed, "every player override is a textured library material (%d/%d)" % [player_textured, player_dressed])
	var coat_ok := false
	for m in player.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in range(mi.mesh.get_surface_count()):
			var base := mi.mesh.surface_get_material(i)
			if base != null and String(base.resource_name) == "coat":
				var ov := mi.get_surface_override_material(i)
				if ov != null and String(ov.resource_name).begins_with("cloth_"):
					coat_ok = true
	check(coat_ok, "player 'coat' surface gets the cloth library material")
	var glow_ok := false
	for m in player.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in range(mi.mesh.get_surface_count()):
			var base := mi.mesh.surface_get_material(i)
			if base != null and String(base.resource_name) == "jade_glow":
				var ov := mi.get_surface_override_material(i) as BaseMaterial3D
				if ov != null and String(ov.resource_name).begins_with("spirit_glow_") and ov.emission_enabled:
					glow_ok = true
	check(glow_ok, "player 'jade_glow' keeps its emission as a spirit_glow library material")

	# Player lights: the camera-side fill light lights only the hero, and the lantern pool
	# near the player brightens at night (warm local pool on the ground, cool moon elsewhere).
	var fill := player.find_child(ModelDresser.FILL_NAME, true, false) as OmniLight3D
	check(fill != null and fill.light_cull_mask == ModelDresser.PLAYER_VISUAL_LAYER, "player has a camera-side fill light masked to the hero layer")
	var lantern := player.find_child(ModelDresser.LANTERN_NAME, true, false) as OmniLight3D
	var dn := _main.get_node_or_null("DayNight")
	check(lantern != null and dn != null and (lantern.light_cull_mask & 1) != 0, "player has a warm lantern light lighting the ground")
	if lantern != null and dn != null:
		dn.set_hour(13.0)
		var day_lantern: float = lantern.light_energy
		dn.set_hour(23.0)
		var night_lantern: float = lantern.light_energy
		check(night_lantern > day_lantern * 3.0 and night_lantern >= 1.0, "lantern pool brightens at night (day %.2f -> night %.2f)" % [day_lantern, night_lantern])
		dn.set_hour(16.5)

	# Spawned enemies dress their own surfaces with library materials; the dresser only
	# marks them visited and never replaces their owner overrides.
	var enemies := get_nodes_in_group("enemy")
	var enemy_done := 0
	var enemy_surfaces := 0
	var enemy_dressed := 0
	var enemy_override_bad := 0
	for e in enemies:
		if not _main.is_ancestor_of(e):
			continue
		if e.has_meta(ModelDresser.META_DONE):
			enemy_done += 1
		for m in e.find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi.material_override != null and not (mi.material_override is ShaderMaterial):
				enemy_override_bad += 1
			if mi.mesh == null:
				continue
			for i in range(mi.mesh.get_surface_count()):
				enemy_surfaces += 1
				var ov := mi.get_surface_override_material(i)
				if (ov is BaseMaterial3D and _looks_like_library(ov)) or (ov != null and ov.has_meta("beast_skin_slot")):
					enemy_dressed += 1
	check(enemies.size() > 0 and enemy_done == enemies.size(), "all %d world enemies visited once (%d marked)" % [enemies.size(), enemy_done])
	check(enemy_surfaces > 0 and enemy_dressed == enemy_surfaces, "real enemies keep their owner library or BeastSkin surface materials (%d/%d)" % [enemy_dressed, enemy_surfaces])
	check(enemy_override_bad == 0, "real enemy material_override shaders stay shaders (%d bad)" % enemy_override_bad)
	# No BeastSkin surface is replaced by the dresser: every surface carrying a
	# beast_skin_slot meta still holds a BeastSkin material, and the dresser reports
	# zero changed surfaces on every real enemy root.
	var beast_skin_surfaces := 0
	var beast_skin_replaced := 0
	var enemy_dresser_touched := 0
	for e in enemies:
		if not _main.is_ancestor_of(e):
			continue
		if int(e.get_meta(ModelDresser.META_COUNT, 0)) != 0:
			enemy_dresser_touched += 1
		for m in e.find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi.mesh == null:
				continue
			for i in range(mi.mesh.get_surface_count()):
				var ov := mi.get_surface_override_material(i)
				if ov != null and ov.has_meta("beast_skin_slot"):
					beast_skin_surfaces += 1
					if not String(ov.resource_name).begins_with("beastskin_") or _looks_like_library(ov):
						beast_skin_replaced += 1
	check(beast_skin_surfaces > 0 and beast_skin_replaced == 0, "no BeastSkin surface is replaced by the dresser (%d surfaces, %d replaced)" % [beast_skin_surfaces, beast_skin_replaced])
	check(enemy_dresser_touched == 0, "dresser changes no surfaces on real enemies (%d roots touched)" % enemy_dresser_touched)

	# An enemy with an owner material_override shader is visited but left untouched.
	var root_enemy := Node3D.new()
	root_enemy.name = "TestEnemyOverride"
	root_enemy.add_to_group("enemy")
	var owner_shader := ShaderMaterial.new()
	owner_shader.resource_name = "enemy_owner_shader"
	var enemy_ov_mi := _part(root_enemy, _std("iron_plate", Color(0.4, 0.4, 0.45)))
	enemy_ov_mi.material_override = owner_shader
	var owner_lib := Materials.get_material("iron", Color(0.35, 0.35, 0.38), false, 1.0)
	var enemy_lib_mi := _part(root_enemy, _std("iron_plate", Color(0.4, 0.4, 0.45)))
	enemy_lib_mi.set_surface_override_material(0, owner_lib)
	_main.add_child(root_enemy)
	await frames(3)
	check(root_enemy.has_meta(ModelDresser.META_DONE), "an enemy with a material_override is visited")
	check(enemy_ov_mi.material_override == owner_shader and enemy_ov_mi.get_surface_override_material(0) == null,
			"enemy material_override shaders are preserved (own case)")
	check(enemy_lib_mi.get_surface_override_material(0) == owner_lib,
			"enemy owner library surface overrides are not re-dressed")
	root_enemy.queue_free()
	await frames(2)

	# Story NPCs are dressed when they appear; their hats/props (material_override) stay.
	var npcs := get_nodes_in_group("npc")
	var npc_done := 0
	var npc_surfaces := 0
	var npc_dressed := 0
	var npc_override_count := 0
	for e in npcs:
		if not _main.is_ancestor_of(e):
			continue
		if e.has_meta(ModelDresser.META_DONE):
			npc_done += 1
		for m in e.find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mi.mesh == null:
				continue
			var every_surface_owned := mi.mesh != null and mi.mesh.get_surface_count() > 0
			for i in range(mi.mesh.get_surface_count() if mi.mesh != null else 0):
				var aov := mi.get_surface_override_material(i)
				if aov == null or not aov.has_meta("npc_accessory"):
					every_surface_owned = false
			if mi.material_override != null or every_surface_owned:
				npc_override_count += 1
				continue
			for i in range(mi.mesh.get_surface_count()):
				npc_surfaces += 1
				var ov := mi.get_surface_override_material(i)
				if ov is BaseMaterial3D and (ov as BaseMaterial3D).albedo_texture != null:
					npc_dressed += 1
	check(npcs.size() > 0 and npc_done == npcs.size(), "all %d story NPCs are dressed (%d marked)" % [npcs.size(), npc_done])
	check(npc_surfaces > 0 and npc_dressed == npc_surfaces, "every story NPC body surface has a textured library material (%d/%d)" % [npc_dressed, npc_surfaces])
	check(npc_override_count > 0, "story NPC hat/prop overrides are left to their owner (%d meshes)" % npc_override_count)

	var root1 := Node3D.new()
	root1.name = "TestNpc1"
	root1.add_to_group("npc")
	_part(root1, _std("coat", Color(0.3, 0.5, 0.8)))
	_main.add_child(root1)
	await frames(3)
	check(root1.has_meta(ModelDresser.META_DONE), "NPC added to the world is dressed")
	var npc_mi := root1.get_child(0) as MeshInstance3D
	var npc_ov := npc_mi.get_surface_override_material(0)
	var want := Materials.get_material("cloth", Color(0.3, 0.5, 0.8), false, 1.0)
	check(npc_ov == want, "NPC cloth uses the cached library material and keeps its tint")
	var before_count := int(root1.get_meta(ModelDresser.META_COUNT, -1))
	var late := _part(root1, _std("plate", Color(0.5, 0.5, 0.5)))
	await frames(3)
	check(int(root1.get_meta(ModelDresser.META_COUNT, -2)) == before_count and late.get_surface_override_material(0) == null,
			"a dressed root is never re-dressed when a child appears later")

	var root2 := Node3D.new()
	root2.name = "TestEnemyDeferred"
	root2.add_to_group("enemy")
	_main.add_child(root2)
	await frames(3)
	check(not root2.has_meta(ModelDresser.META_DONE), "a target without a model is not marked done yet")
	var deferred_mi := _part(root2, _std("iron_plate", Color(0.4, 0.4, 0.45)))
	await frames(3)
	check(root2.has_meta(ModelDresser.META_DONE), "a target is dressed once its model appears later")
	var deferred_ov := deferred_mi.get_surface_override_material(0)
	check(deferred_ov != null and String(deferred_ov.resource_name).begins_with("iron_"), "deferred enemy surface gets the iron library material")

	var root3 := Node3D.new()
	root3.name = "TestProtected"
	root3.add_to_group("npc")
	var a_override := _std("coat", Color(0.7, 0.3, 0.2))
	var a_mi := _part(root3, _std("coat", Color(0.7, 0.3, 0.2)))
	a_mi.material_override = a_override
	var b_ov := ShaderMaterial.new()
	b_ov.resource_name = "dissolve_owner"
	var b_mi := _part(root3, _std("plate", Color(0.5, 0.5, 0.5)))
	b_mi.set_surface_override_material(0, b_ov)
	var c_ov := _std("glow", Color(0.6, 0.3, 1.0), true)
	c_ov.set_meta("bell_warden_glow", true)
	var c_mi := _part(root3, _std("cloth", Color(0.5, 0.5, 0.5)))
	c_mi.set_surface_override_material(0, c_ov)
	var d_mi := _part(root3, _std("emit_violet", Color(0.6, 0.3, 1.0), true))
	var e_src := _std("cloth_overlay", Color(0.5, 0.5, 0.5))
	e_src.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	e_src.albedo_color.a = 0.4
	var e_mi := _part(root3, e_src)
	var f_mi := _part(root3, _std("jade_glow", Color(0.25, 0.95, 0.55), true))
	_main.add_child(root3)
	await frames(3)
	check(root3.has_meta(ModelDresser.META_DONE) and int(root3.get_meta(ModelDresser.META_COUNT, 0)) == 1,
			"protected mix: only the unprotected emissive surface is dressed (%d)" % int(root3.get_meta(ModelDresser.META_COUNT, 0)))
	check(a_mi.material_override == a_override and a_mi.get_surface_override_material(0) == null, "material_override meshes are skipped")
	check(b_mi.get_surface_override_material(0) == b_ov, "owner ShaderMaterial surface overrides are preserved")
	check(c_mi.get_surface_override_material(0) == c_ov, "meta-tagged animated glow overrides are preserved")
	check(d_mi.get_surface_override_material(0) == null, "emit_ telegraph surfaces are preserved")
	check(e_mi.get_surface_override_material(0) == null, "transparent overlay surfaces are preserved")
	var f_ov := f_mi.get_surface_override_material(0) as BaseMaterial3D
	check(f_ov != null and String(f_ov.resource_name).begins_with("spirit_glow_") and f_ov.emission_enabled,
			"unprotected emissive surface becomes an emissive spirit_glow library material")

	var root4 := Node3D.new()
	root4.name = "TestSkinned"
	root4.add_to_group("npc")
	var s1 := _part(root4, _std("skin", Color(0.58, 0.36, 0.24)))
	s1.skin = Skin.new()
	var s2 := _part(root4, _std("skin", Color(0.58, 0.36, 0.24)))
	s2.skin = Skin.new()
	var u1 := _part(root4, _std("skin", Color(0.58, 0.36, 0.24)))
	_main.add_child(root4)
	await frames(3)
	var base_skin := Materials.get_material("hide", Color(0.58, 0.36, 0.24), false, 1.0) as BaseMaterial3D
	var sk1 := s1.get_surface_override_material(0) as BaseMaterial3D
	var sk2 := s2.get_surface_override_material(0) as BaseMaterial3D
	var unsk := u1.get_surface_override_material(0)
	check(sk1 != null and sk1 != base_skin and String(sk1.resource_name).ends_with("_skinned") and sk1.normal_scale < base_skin.normal_scale,
			"skinned surfaces use a subtle-detail cached variant (normal_scale %.2f < %.2f)" % [sk1.normal_scale if sk1 else -1.0, base_skin.normal_scale])
	check(sk1 == sk2, "the skinned material variant is cached across surfaces")
	check(unsk == base_skin, "unskinned surfaces still use the shared base library material")

	for r in [root1, root2, root3, root4]:
		r.queue_free()
	await frames(2)
	_finish()

func _looks_like_library(mat: Material) -> bool:
	var n := String(mat.resource_name)
	for kind in Materials.KINDS:
		if n.begins_with(kind + "_"):
			return true
	return n.ends_with("_skinned")

func _finish() -> void:
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
