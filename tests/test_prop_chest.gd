extends SceneTree
## Salvage cache prop tests (story 008): the five spirit chests use the shared CC0
## wooden chest model (Chest_Wood.gltf) sized like the old stacked-box cache, keep the
## seal pearl/light and lid behaviour, share mesh and materials, draw no more than the
## old boxes, and fall back to the box build when the model cannot load.
##   godot --headless --path . --script res://tests/test_prop_chest.gd

const MODEL_FRAGMENT := "Chest_Wood.gltf"
const OLD_DRAW_CALLS := 6
const MAX_DRAW_CALLS := 7  # old boxes + the bronze seal ring
const OLD_SIZE := Vector3(1.02, 0.74, 0.72)

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func() -> void:
		push_error("prop chest test timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _mesh_nodes(node: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for n in node.find_children("*", "MeshInstance3D", true, false):
		out.append(n as MeshInstance3D)
	return out

func _is_lamp_part(mi: MeshInstance3D) -> bool:
	return mi.name == "Lamp" or mi.name == "SealRing"

func _model_meshes(cache: SalvageCache) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for mi in _mesh_nodes(cache):
		if _is_lamp_part(mi):
			continue
		out.append(mi)
	return out

func _wait(seconds: float) -> void:
	await create_timer(seconds).timeout

func _surface_count(cache: SalvageCache) -> int:
	var total := 0
	for mi in _mesh_nodes(cache):
		if mi.mesh:
			total += mi.mesh.get_surface_count()
	return total

func _combined_aabb(cache: SalvageCache, skip_lamp: bool) -> AABB:
	var box := AABB()
	var have := false
	for mi in _mesh_nodes(cache):
		if skip_lamp and _is_lamp_part(mi):
			continue
		if mi.mesh == null:
			continue
		var b := mi.global_transform * mi.mesh.get_aabb()
		box = box.merge(b) if have else b
		have = true
	return box

func _lid_open(cache: SalvageCache) -> bool:
	var expected := Quaternion(Vector3.RIGHT, deg_to_rad(SalvageCache.OPEN_LID_DEG))
	var pivot_ok := cache.lid_pivot != null and absf(cache.lid_pivot.rotation.x - deg_to_rad(SalvageCache.OPEN_LID_DEG)) < 0.001
	if cache._lid_skeleton == null or cache._lid_bone < 0:
		return pivot_ok
	var q := cache._lid_skeleton.get_bone_pose_rotation(cache._lid_bone)
	return pivot_ok and absf(q.dot(expected)) > 0.999

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var world := Node3D.new()
	world.name = "ChestTestWorld"
	root.add_child(world)
	var holder := Node3D.new()
	holder.name = "ChestTest"
	world.add_child(holder)
	var caches: Array[SalvageCache] = []
	for i in 5:
		var c := SalvageCache.new()
		c.cache_id = "probe_%d" % i
		c.tier = 1
		c.rolls = 3
		holder.add_child(c)
		caches.append(c)
	await process_frame

	var probe_player := CharacterBody3D.new()
	probe_player.name = "ProbePlayer"
	world.add_child(probe_player)
	var hands := Interactor.new()
	hands.name = "Interactor"
	probe_player.add_child(hands)
	await physics_frame

	check(ResourceLoader.exists(SalvageCache.CHEST_MODEL_PATH), "AC-1: CC0 chest model %s is imported and loadable" % SalvageCache.CHEST_MODEL_PATH)

	var groups_ok := true
	var names_ok := true
	var collider_ok := true
	var lamp_ok := true
	var model_ok := true
	var draw_ok := true
	var mesh_shared := true
	var mat_shared := true
	var lamp_unique := true
	var ring_ok := true
	var ring_shared := true
	var first_ring_mat: StandardMaterial3D = null
	var first_meshes := _model_meshes(caches[0])
	var first_base_mat: Material = first_meshes[0].get_active_material(0) if first_meshes.size() > 0 and first_meshes[0].mesh.get_surface_count() > 0 else null
	var first_metal_mat: Material = first_meshes[0].get_active_material(1) if first_meshes.size() > 0 and first_meshes[0].mesh.get_surface_count() > 1 else null
	for c in caches:
		groups_ok = groups_ok and c.is_in_group("interactable") and c.is_in_group("salvage_cache") and c.is_in_group("sealed_chest")
		names_ok = names_ok and str(c.name) == "Chest_%s" % c.cache_id and c.get_node_or_null("LidPivot") != null and c.get_node_or_null("Lamp") != null and c.get_node_or_null("LampLight") != null
		var cs := c.get_node_or_null("CollisionShape3D") as CollisionShape3D
		collider_ok = collider_ok and cs != null and cs.shape is BoxShape3D and (cs.shape as BoxShape3D).size.is_equal_approx(Vector3(0.9, 0.6, 0.6)) and cs.position.is_equal_approx(Vector3(0, 0.3, 0))
		var lamp := c.get_node_or_null("Lamp") as MeshInstance3D
		var light := c.get_node_or_null("LampLight") as OmniLight3D
		var lamp_mesh: SphereMesh = (lamp.mesh as SphereMesh) if lamp != null and lamp.mesh != null else null
		var lamp_body_max := maxf(c.lamp_mat.albedo_color.r, maxf(c.lamp_mat.albedo_color.g, c.lamp_mat.albedo_color.b))
		lamp_ok = lamp_ok and lamp != null and lamp_mesh != null and absf(lamp_mesh.radius - 0.035) < 0.002 and absf(lamp_mesh.height - 0.07) < 0.004 and lamp_mesh.radial_segments >= 24 and lamp_mesh.rings >= 12 and lamp.position.z <= 0.295 and lamp.position.z >= 0.27 and lamp.material_override == c.lamp_mat and light != null and light.light_color.is_equal_approx(SalvageCache.LOCKED_COLOR) and c.lamp_mat.emission.is_equal_approx(SalvageCache.LOCKED_COLOR) and c.lamp_mat.emission_energy_multiplier <= 0.2 and c.lamp_mat.metallic_specular <= 0.05 and lamp_body_max <= 0.3 and light.light_energy <= 0.6 and light.omni_range <= 3.0
		var ring := c.get_node_or_null("SealRing") as MeshInstance3D
		var torus: TorusMesh = (ring.mesh as TorusMesh) if ring != null and ring.mesh != null else null
		var ring_mat := ring.material_override as StandardMaterial3D if ring != null else null
		ring_ok = ring_ok and ring != null and torus != null and absf(torus.inner_radius - SalvageCache.SEAL_RING_INNER) < 0.002 and absf(torus.outer_radius - SalvageCache.SEAL_RING_OUTER) < 0.002 and torus.rings >= 20 and ring.position.distance_to(lamp.position) < 0.02 and absf(absf(ring.rotation.x) - PI * 0.5) < 0.01 and ring_mat != null and ring_mat.metallic >= 0.7 and ring_mat.roughness >= 0.35 and ring_mat.roughness <= 0.7 and ring_mat.albedo_texture != null and ring_mat.albedo_texture.resource_path.contains("rusty_metal_02") and not ring_mat.albedo_texture.resource_path.contains("metal_plate") and ring_mat.normal_enabled and ring_mat.normal_scale <= 0.8 and ring_mat.albedo_color.r > ring_mat.albedo_color.b
		if c != caches[0]:
			ring_shared = ring_shared and ring_mat == first_ring_mat
		else:
			first_ring_mat = ring_mat
		var meshes := _model_meshes(c)
		var surfaces_ok := meshes.size() == 2
		for mi in meshes:
			surfaces_ok = surfaces_ok and mi.mesh != null and mi.mesh.resource_path.contains(MODEL_FRAGMENT) and mi.mesh.get_surface_count() == 2
		model_ok = model_ok and surfaces_ok
		draw_ok = draw_ok and _surface_count(c) <= MAX_DRAW_CALLS
		if meshes.size() == 2 and first_meshes.size() == 2:
			for i in 2:
				mesh_shared = mesh_shared and meshes[i].mesh == first_meshes[i].mesh
				mat_shared = mat_shared and meshes[i].get_active_material(0) == first_base_mat and meshes[i].get_active_material(1) == first_metal_mat
		else:
			mesh_shared = false
			mat_shared = false
		if c != caches[0]:
			lamp_unique = lamp_unique and c.lamp_mat != caches[0].lamp_mat
	check(groups_ok, "AC-1: all five caches keep groups interactable/salvage_cache/sealed_chest")
	check(names_ok, "AC-1: node names kept (Chest_<id>, LidPivot, Lamp, LampLight)")
	check(collider_ok, "AC-1: collider kept (BoxShape3D 0.9 x 0.6 x 0.6 at y 0.3)")
	check(lamp_ok, "AC-3: seal pearl is half-size (r %.3f) mostly embedded at the front lock plate, crimson with smaller glow (emission %.2f, light %.2f range %.1f)" % [0.035, SalvageCache.SEAL_LOCKED_GLOW, SalvageCache.SEAL_LOCKED_ENERGY, SalvageCache.LIGHT_RANGE])
	check(ring_ok and ring_shared, "AC-3: seal pearl is set in a bronze TorusMesh ring using its own rusty_metal_02 material (low normal strength, not the metal_plate library scan), shared across caches")
	var mat_look_ok := first_base_mat is StandardMaterial3D and first_metal_mat is StandardMaterial3D
	if mat_look_ok:
		var wood_mat := first_base_mat as StandardMaterial3D
		var iron_mat := first_metal_mat as StandardMaterial3D
		var iron_ok := iron_mat.albedo_color.r <= 0.45 and iron_mat.albedo_color.r >= 0.25 and iron_mat.roughness >= 0.6
		var wood_ok := wood_mat.albedo_color.r < 0.95 and wood_mat.albedo_color.r <= wood_mat.albedo_color.b + 0.02
		var protected_ok := not iron_mat.get_meta_list().is_empty() and not wood_mat.get_meta_list().is_empty()
		mat_look_ok = iron_ok and wood_ok and protected_ok
		check(mat_look_ok, "Amendment 1: shared iron is dark forged (albedo %.2f, roughness %.2f), wood is darker, less orange (albedo %.2f, %.2f, %.2f), both kit copies protected from ModelDresser" % [iron_mat.albedo_color.r, iron_mat.roughness, wood_mat.albedo_color.r, wood_mat.albedo_color.g, wood_mat.albedo_color.b])
	else:
		check(false, "Amendment 1: model surfaces use StandardMaterial3D overrides")
	check(model_ok, "AC-1: each cache shows Chest_Wood (2 skinned meshes, 2 surfaces each, wood + metal)")
	check(draw_ok, "AC-2: draw calls per cache (%d surfaces incl. seal ring) <= old boxes + ring (%d)" % [_surface_count(caches[0]), MAX_DRAW_CALLS])
	check(mesh_shared, "AC-2: model meshes are the same resource on all five caches")
	check(mat_shared, "AC-2: model wood and metal materials are shared across the five caches")
	check(lamp_unique, "AC-1: seal material stays per-cache so one chest's seal colour does not change another")

	var box := _combined_aabb(caches[0], true)
	var bottom_ok := absf(box.position.y) <= 0.03
	var size_ok := box.size.x >= 0.95 and box.size.x <= OLD_SIZE.x + 0.02 and box.size.y >= 0.5 and box.size.y <= OLD_SIZE.y + 0.02 and box.size.z >= 0.55 and box.size.z <= OLD_SIZE.z + 0.02
	check(bottom_ok and size_ok, "AC-1: chest sized like the old cache: %.2f x %.2f x %.2f (old %.2f x %.2f x %.2f), bottom at y %.3f" % [box.size.x, box.size.y, box.size.z, OLD_SIZE.x, OLD_SIZE.y, OLD_SIZE.z, box.position.y])

	var c0 := caches[0]
	var opened_count := [0]
	c0.opened.connect(func(_c): opened_count[0] += 1)
	check(not c0.is_interactable() and c0.prompt() == SalvageCache.PROMPT_LOCKED, "AC-1: locked chest is not interactable and prompts sealed")
	c0.unlock(false)
	check(c0.unlocked and not c0.is_open and c0.is_interactable() and c0.prompt() == SalvageCache.PROMPT_OPEN and c0.lamp_mat.emission.is_equal_approx(SalvageCache.OPEN_COLOR) and c0.light.light_color.is_equal_approx(SalvageCache.OPEN_COLOR) and is_equal_approx(c0.lamp_mat.emission_energy_multiplier, SalvageCache.SEAL_OPEN_GLOW) and is_equal_approx(c0.light.light_energy, SalvageCache.SEAL_OPEN_ENERGY), "AC-1: unlock turns the seal and light jade and makes the chest interactable")
	var opened_ok: bool = c0.open(null, null)
	var start_red := c0.lamp_mat.emission.is_equal_approx(SalvageCache.LOCKED_COLOR) and c0.lamp_mat.emission.r > c0.lamp_mat.emission.g
	var loot_now: Array = get_nodes_in_group("pickup")
	var loot_hidden := not loot_now.is_empty() and loot_now.all(func(p): return not (p as Node3D).visible)
	var lid_at_start := absf(c0.lid_pivot.rotation.x)
	check(opened_ok and c0.is_open and opened_count[0] == 1 and not c0.is_interactable() and c0.prompt() == "", "AC-2: opening marks the chest open, emits opened once and stops interaction")
	check(lid_at_start < 0.05 and loot_hidden and start_red, "AC-2: lid starts closed, seal starts red and rolled loot stays hidden while the lid opens (%d pickups)" % loot_now.size())
	await _wait(0.22)
	var mid_lid := absf(c0.lid_pivot.rotation.x)
	var mid_emission := c0.lamp_mat.emission
	var mid_moving := mid_lid > deg_to_rad(10.0) and mid_lid < deg_to_rad(-SalvageCache.OPEN_LID_DEG) + deg_to_rad(10.0)
	var mid_fading := mid_emission.g > SalvageCache.LOCKED_COLOR.g + 0.15 and mid_emission.g > mid_emission.r * 0.9
	var mid_hidden := loot_now.all(func(p): return not (p as Node3D).visible)
	check(mid_moving and absf(mid_lid - deg_to_rad(-SalvageCache.OPEN_LID_DEG)) > 0.05, "AC-2: lid eases open mid-way after 0.22 s (%.1f deg)" % rad_to_deg(mid_lid))
	check(mid_fading and mid_hidden, "AC-2: seal is fading from red toward jade mid-open (emission %.2f, %.2f, %.2f) and loot is not shown yet" % [mid_emission.r, mid_emission.g, mid_emission.b])
	var hidden_pick := loot_now[0] as Pickup
	var hidden_still_waiting := not loot_now.is_empty() and loot_now.all(func(p): return not (p as Node3D).visible and (p as Node3D).is_in_group("pickup"))
	var hidden_take: int = await hands.take(hidden_pick)
	var hidden_intact := is_instance_valid(hidden_pick) and not hidden_pick.is_queued_for_deletion() and hidden_pick.count > 0 and hidden_pick.is_in_group("pickup") and not hidden_pick.visible
	check(hidden_still_waiting and hands.target == null and hands.prompt.text == "" and hidden_take == 0 and hidden_intact, "Amendment 3: hidden loot is not targetable or pickable while the lid opens (no target, no prompt, take returns 0, loot intact)")
	var gs := Game.state()
	var snap: Dictionary = gs.snapshot() if gs != null else {}
	var dropped: Array = snap.get("dropped", [])
	var hidden_saved: bool = not loot_now.is_empty() and dropped.size() >= loot_now.size() and loot_now.all(func(p):
		var pk := p as Pickup
		return dropped.any(func(d): return str(d.get("id", "")) == pk.item_id and int(d.get("count", 0)) == pk.count))
	var snap_ok: bool = gs != null and gs.check_save(snap) == "" and hidden_saved
	check(snap_ok, "Amendment 3: saving during the opening keeps the hidden loot in the save data (%d hidden pickups in %d dropped entries)" % [loot_now.size(), dropped.size()])
	probe_player.global_position = Vector3(60.0, 0.0, 60.0)
	await _wait(0.8)
	var end_lid_ok := _lid_open(c0)
	var end_seal_ok := is_equal_approx(c0.lamp_mat.emission_energy_multiplier, SalvageCache.SEAL_DIM_GLOW) and is_equal_approx(c0.light.light_energy, SalvageCache.SEAL_DIM_ENERGY) and c0.lamp_mat.emission.is_equal_approx(SalvageCache.OPEN_COLOR) and c0.light.light_color.is_equal_approx(SalvageCache.OPEN_COLOR)
	var loot_shown := not loot_now.is_empty() and loot_now.all(func(p): return (p as Node3D).visible and (p as Node3D).scale.is_equal_approx(Vector3.ONE))
	check(end_lid_ok, "AC-2: after ~0.6 s the lid settles at %.0f deg (overshoot %.0f deg) on both LidPivot and the Chest_Top bone" % [SalvageCache.OPEN_LID_DEG, SalvageCache.LID_OVERSHOOT_DEG])
	check(end_seal_ok, "AC-2: seal finishes jade and dims (glow %.2f, light %.2f)" % [SalvageCache.SEAL_DIM_GLOW, SalvageCache.SEAL_DIM_ENERGY])
	check(loot_shown, "AC-2: loot appears (visible, full scale) only after the lid is open")
	check(loot_shown and Vector2(probe_player.global_position.x, probe_player.global_position.z).length() > 50.0, "Amendment 3: walking away during the opening loses nothing (loot still appears at the chest after the player left)")
	probe_player.global_position = hidden_pick.global_position + Vector3(0.0, 0.0, 0.35)
	await physics_frame
	await physics_frame
	var vis_target_ok: bool = hands.target == hidden_pick and hands.prompt.text.contains("Take")
	var vis_before := hidden_pick.count
	var taken: int = await hands.take(hidden_pick)
	var vis_picked: bool = taken >= 1 and (not is_instance_valid(hidden_pick) or hidden_pick.is_queued_for_deletion() or hidden_pick.count <= vis_before - taken)
	check(vis_target_ok and vis_picked, "Amendment 3: once shown, the same pickup is targetable with a Take prompt and E takes it (%d taken)" % taken)
	probe_player.global_position = Vector3(60.0, 0.0, 60.0)
	var again: bool = c0.open(null, null)
	check(not again and opened_count[0] == 1, "AC-1: an opened chest opens only once")

	var c1 := caches[1]
	c1.mark_open_empty()
	var c1_frozen := _lid_open(c1) and is_equal_approx(c1.lamp_mat.emission_energy_multiplier, SalvageCache.SEAL_DIM_GLOW) and is_equal_approx(c1.light.light_energy, SalvageCache.SEAL_DIM_ENERGY)
	await _wait(0.1)
	check(c1.unlocked and c1.is_open and c1_frozen and _lid_open(c1), "AC-2: mark_open_empty starts a restored chest open at once (open pose, lid swung, seal dimmed), no animation")

	# Fallback: hide the model scene and build a new chest; it must use the stacked boxes.
	SalvageCache._chest_scene = null
	SalvageCache._chest_scene_checked = true
	var fb := SalvageCache.new()
	fb.cache_id = "fallback"
	holder.add_child(fb)
	await process_frame
	SalvageCache._chest_scene = null
	SalvageCache._chest_scene_checked = false
	var fb_boxes := _model_meshes(fb)
	var fb_draw := _surface_count(fb)
	var fb_pivot := fb.get_node_or_null("LidPivot") as Node3D
	var fb_collider := fb.get_node_or_null("CollisionShape3D") as CollisionShape3D
	var fb_ring := fb.get_node_or_null("SealRing") as MeshInstance3D
	var fb_ok := fb.get_node_or_null("ChestModel") == null and fb_boxes.size() == 5 and fb_boxes.all(func(mi): return mi.mesh is BoxMesh) and fb_draw <= MAX_DRAW_CALLS
	fb_ok = fb_ok and fb_pivot != null and fb_pivot.get_child_count() == 1 and fb_collider != null and fb.get_node_or_null("Lamp") is MeshInstance3D and fb.get_node_or_null("LampLight") is OmniLight3D and fb_ring != null and fb_ring.mesh is TorusMesh
	fb.unlock(false)
	var fb_opened: bool = fb.open(null, null)
	await _wait(0.9)
	check(fb_ok and fb_opened and absf(fb_pivot.rotation.x - deg_to_rad(SalvageCache.OPEN_LID_DEG)) < 0.001 and fb.is_open, "AC-2: fallback box build works when the model cannot load (%d box meshes, %d surfaces), lid animates open" % [fb_boxes.size(), fb_draw])

	holder.free()
	world.free()
	var result := "%d failure(s)" % failures
	print("Result: %s" % result)
	quit(0 if failures == 0 else 1)
