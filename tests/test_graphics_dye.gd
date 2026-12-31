extends SceneTree
## tests/test_graphics_dye.gd — ModelDresser keeps robe dyes in both orders:
## dye-then-dress (the game's normal order) and dress-then-dye, plus idempotent
## re-dressing and untouched shared library materials.

var failures := 0
const TMP_CFG := "user://test_graphics_dye_tmp.cfg"

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("test_graphics_dye timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await process_frame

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
			if dyes_script.role_for_material(src.resource_name) == "":
				continue
			out.append({"mi": mi, "index": i, "name": src.resource_name})
	return out

## A dressed, dyed surface must keep a library material with maps and roughness and
## return the same albedos on every call.
func _snapshot(player: Node3D, dyes_script) -> Dictionary:
	var out := {}
	for s in _surfaces(player, dyes_script):
		var mi: MeshInstance3D = s.mi
		var mat := mi.get_active_material(s.index) as BaseMaterial3D
		var key := str(mi.get_instance_id()) + ":" + str(s.index)
		out[key] = {
			"albedo": mat.albedo_color if mat else Color.BLACK,
			"normal_enabled": mat.normal_enabled if mat else false,
			"normal_texture": mat.normal_texture if mat else null,
			"albedo_texture": mat.albedo_texture if mat else null,
			"roughness": mat.roughness if mat else 0.0,
		}
	return out

func _same_surface(a: Dictionary, b: Dictionary, tol := 0.001) -> bool:
	if a.is_empty() or b.is_empty():
		return false
	var ac: Color = a.albedo
	var bc: Color = b.albedo
	return absf(ac.r - bc.r) <= tol and absf(ac.g - bc.g) <= tol and absf(ac.b - bc.b) <= tol

func _same_snap(a: Dictionary, b: Dictionary, tol := 0.001) -> bool:
	if a.size() == 0 or a.size() != b.size():
		return false
	var ka := a.keys()
	var kb := b.keys()
	for i in ka.size():
		if not _same_surface(a[ka[i]], b[kb[i]], tol):
			return false
	return true

func _check_dyed_dressed(player: Node3D, dyes_script, label: String) -> Dictionary:
	var done := player.has_meta(ModelDresser.META_DONE)
	check(done, "%s: player is dressed by ModelDresser" % label)
	var snap := _snapshot(player, dyes_script)
	check(snap.size() > 0, "%s: dyed surfaces present (%d)" % [label, snap.size()])
	var maps_ok := true
	var albedo_ok := true
	var shared_ok := true
	var base_cache: Dictionary = player.get("_robe_base")
	for s in _surfaces(player, dyes_script):
		var mi: MeshInstance3D = s.mi
		var key := str(mi.get_instance_id()) + ":" + str(s.index)
		var e: Dictionary = snap[key]
		var mat := mi.get_active_material(s.index) as BaseMaterial3D
		var base := base_cache.get(key) as BaseMaterial3D
		if mat == null or not bool(e.normal_enabled) or e.normal_texture == null or e.albedo_texture == null:
			maps_ok = false
		if base == null or mat == base:
			albedo_ok = false
		elif base.albedo_texture == null or base.normal_texture == null or not base.normal_enabled:
			shared_ok = false
	check(maps_ok, "%s: dyed surfaces keep normal maps, albedo weave and roughness" % label)
	check(albedo_ok, "%s: dye is an override duplicate of a dressed base" % label)
	check(shared_ok, "%s: dressed base materials are library materials (never the raw mesh)" % label)
	return snap

func _run() -> void:
	var RobeDyes = load("res://scripts/character/robe_dyes.gd")
	RobeDyes.config_path = TMP_CFG
	if FileAccess.file_exists(TMP_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_CFG))
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(45)
	var dresser := main.get_node_or_null("ModelDresser")
	check(dresser != null, "world installs a ModelDresser")
	var player := main.get_node("Player") as Node3D
	var id0: String = player.robe_id()
	var ref := _check_dyed_dressed(player, RobeDyes, "game order (dye then dress)")

	# Order A: a player that dyes in _ready and is then dressed by ModelDresser.
	var a := load("res://scenes/player.tscn").instantiate() as Node3D
	a.name = "DyeOrderA"
	a.add_to_group("player")
	main.add_child(a)
	await frames(8)
	var a_snap := _check_dyed_dressed(a, RobeDyes, "dye then dress")
	check(_same_snap(a_snap, ref), "dye then dress: colours match the game's dressed player for %s" % id0)

	# Order B: undyed surfaces are dressed first, then the dye is re-applied.
	var b := load("res://scenes/player.tscn").instantiate() as Node3D
	b.name = "DyeOrderB"
	b.add_to_group("player")
	main.add_child(b)
	# Strip the _ready dye before the deferred dresser runs: no dyed overrides left.
	for s in _surfaces(b, RobeDyes):
		(s.mi as MeshInstance3D).set_surface_override_material(s.index, null)
	(b.get("_robe_base") as Dictionary).clear()
	await frames(8)
	var b_snap := _check_dyed_dressed(b, RobeDyes, "dress then dye")
	check(_same_snap(b_snap, a_snap), "dress then dye: re-applied dye matches the dye-then-dress colours")

	# Re-dressing is idempotent and never compounds or mutates the shared base.
	var base_before := {}
	var cache: Dictionary = b.get("_robe_base")
	for key in cache:
		var m := cache[key] as BaseMaterial3D
		if m != null:
			base_before[key] = m.albedo_color
	b.remove_meta(ModelDresser.META_DONE)
	dresser.call("_request", b)
	await frames(8)
	var again := _snapshot(b, RobeDyes)
	check(_same_snap(b_snap, again), "re-dressing keeps the dye and never compounds it")
	var base_untouched := true
	var cache_after: Dictionary = b.get("_robe_base")
	for key in base_before:
		var m2 := cache_after.get(key) as BaseMaterial3D
		if m2 == null or not m2.albedo_color.is_equal_approx(base_before[key]):
			base_untouched = false
	check(base_untouched, "re-dressing never mutates shared dressed material instances")

	# Switching dyes after dressing works and leaves the base materials alone.
	b.set_robe("moon")
	var moon := _snapshot(b, RobeDyes)
	var first_key: String = b_snap.keys()[0]
	check(not _same_surface(moon[first_key], b_snap[first_key]), "changing dye after dressing recolours the surfaces")
	b.set_robe(id0)
	var back := _snapshot(b, RobeDyes)
	check(_same_snap(b_snap, back), "switching back to %s restores the exact dressed dye" % id0)
	var base_still := true
	var cache_final: Dictionary = b.get("_robe_base")
	for key in base_before:
		var m3 := cache_final.get(key) as BaseMaterial3D
		if m3 == null or not m3.albedo_color.is_equal_approx(base_before[key]):
			base_still = false
	check(base_still, "dye switches never mutate the dressed base materials")

	for n in [a, b]:
		n.queue_free()
	await frames(3)
	if FileAccess.file_exists(TMP_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_CFG))
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
