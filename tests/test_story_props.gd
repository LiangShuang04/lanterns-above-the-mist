extends SceneTree
## Story 012 - quest outcome props: assets/models/story_<kind>.{sculta,glb}
## Headless test:  godot --headless --path . --script res://tests/test_story_props.gd
## Close-up shots (windowed only, after the tests):
##   godot --path . --script res://tests/test_story_props.gd -- --shots docs/screenshots/story_props
## Checks every prop loads, sits on its base at the origin, is real-world sized, stays within
## the 4000-triangle budget, names its materials for Materials.dress() (no tread-plate
## bronze_/iron_ kinds), and that Materials.dress really dresses every surface.

const KINDS: Array[String] = ["beast_cairn", "weir_lamp", "mint_basket", "mint_patch", "wick_lit", "wick_rest", "rival_spared", "rival_token"]
const GLB_PATH := "res://assets/models/story_%s.glb"
const SCULTA_PATH := "res://assets/models/story_%s.sculta"
const MAX_TRIS := 4000
const MIN_TRIS := 100
const MAX_HEIGHT := 2.6
const MIN_HEIGHT := 0.3
const MAX_FOOTPRINT := 1.6
const MIN_FOOTPRINT := 0.25
const BASE_TOL := 0.02
const CENTER_TOL := 0.45
## Props that must carry at least one emissive spirit_glow material
const GLOW_KINDS: Array[String] = ["beast_cairn", "weir_lamp", "mint_patch", "wick_lit"]

var failures := 0
var _rows: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func() -> void:
		push_error("test_story_props timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _run() -> void:
	var missing_files: Array[String] = []
	var bad_load: Array[String] = []
	var bad_tris: Array[String] = []
	var bad_origin: Array[String] = []
	var bad_size: Array[String] = []
	var bad_mats: Array[String] = []
	var bad_kinds: Array[String] = []
	var bad_dress: Array[String] = []
	var glow_ok: Array[String] = []

	for kind in KINDS:
		var sculta_path := SCULTA_PATH % kind
		var glb_path := GLB_PATH % kind
		if not FileAccess.file_exists(sculta_path) or not FileAccess.file_exists(glb_path):
			missing_files.append(kind)
			continue
		var src := FileAccess.get_file_as_string(sculta_path)
		if src.find("smooth(") < 0 or src.find(kind) < 0:
			bad_load.append("%s:sculta" % kind)
		if not ResourceLoader.exists(glb_path):
			bad_load.append("%s:glb-not-imported" % kind)
			continue
		var scene := load(glb_path) as PackedScene
		if scene == null:
			bad_load.append("%s:packedscene" % kind)
			continue
		var root := scene.instantiate() as Node3D
		if root == null:
			bad_load.append("%s:instance" % kind)
			continue
		root.name = "StoryProp_%s" % kind
		var tris := _tri_count(root)
		var box := _aabb(root)
		var surface_count := _surface_count(root)
		if surface_count <= 0:
			bad_load.append("%s:no-surfaces" % kind)
		if tris < MIN_TRIS or tris > MAX_TRIS:
			bad_tris.append("%s=%d" % [kind, tris])
		if absf(box.position.y) > BASE_TOL:
			bad_origin.append("%s:min_y=%.3f" % [kind, box.position.y])
		var center := box.get_center()
		if absf(center.x) > CENTER_TOL or absf(center.z) > CENTER_TOL:
			bad_origin.append("%s:center=(%.2f,%.2f)" % [kind, center.x, center.z])
		if box.size.y < MIN_HEIGHT or box.size.y > MAX_HEIGHT:
			bad_size.append("%s:height=%.2f" % [kind, box.size.y])
		var footprint := maxf(box.size.x, box.size.z)
		if footprint < MIN_FOOTPRINT or footprint > MAX_FOOTPRINT:
			bad_size.append("%s:footprint=%.2f" % [kind, footprint])
		var names := _material_names(root)
		var kinds_found: Array[String] = []
		if names.is_empty():
			bad_mats.append("%s:no-named-materials" % kind)
		for n in names:
			if Materials.is_unmatched(n):
				bad_mats.append("%s:%s(unmatched)" % [kind, n])
			var k := Materials.kind_for(n)
			if k == "bronze" or k == "iron":
				bad_kinds.append("%s:%s->%s" % [kind, n, k])
			kinds_found.append(k)
		if kind in GLOW_KINDS and not kinds_found.has("spirit_glow"):
			bad_mats.append("%s:no-spirit-glow" % kind)
		var dressed := Materials.dress(root)
		var all_dressed := dressed == surface_count
		var overrides := _override_count(root)
		if not all_dressed or overrides != surface_count:
			bad_dress.append("%s:%d/%d(o=%d)" % [kind, dressed, surface_count, overrides])
		if kind == "wick_lit" and not _has_translucent_flame(root):
			bad_dress.append("%s:flame-not-translucent" % kind)
		_rows.append("%-12s tris=%4d  h=%.2f  w=%.2f  surfaces=%2d  mats=%s" % [kind, tris, box.size.y, footprint, surface_count, ", ".join(names)])
		glow_ok.append(kind)
		root.free()

	print("")
	for r in _rows:
		print("  " + r)
	print("")
	check(missing_files.is_empty(), "all 8 story props have .sculta + .glb (missing: %s)" % str(missing_files))
	check(bad_load.is_empty(), "all 8 glb scenes load and carry surfaces (%s)" % str(bad_load))
	check(bad_tris.is_empty(), "each prop stays within %d..%d triangles (%s)" % [MIN_TRIS, MAX_TRIS, str(bad_tris)])
	check(bad_origin.is_empty(), "each prop's origin sits at the base centre (min_y ~ 0, xy centred) (%s)" % str(bad_origin))
	check(bad_size.is_empty(), "each prop is real-world sized (height %.2f..%.2f m, footprint %.2f..%.2f m) (%s)" % [MIN_HEIGHT, MAX_HEIGHT, MIN_FOOTPRINT, MAX_FOOTPRINT, str(bad_size)])
	check(bad_mats.is_empty(), "every material name resolves in Materials.kind_for (no bare/default names) and glow props carry spirit_glow (%s)" % str(bad_mats))
	check(bad_kinds.is_empty(), "no material names resolve to bronze/iron (shared metal_plate scan is diamond tread plate, AMENDMENTS warning) (%s)" % str(bad_kinds))
	check(bad_dress.is_empty(), "Materials.dress() dresses every surface of every prop and wick_lit keeps translucent flame layers (%s)" % str(bad_dress))
	check(glow_ok.size() == KINDS.size(), "all %d props were checked (%d)" % [KINDS.size(), glow_ok.size()])

	if _has_shots_arg() and DisplayServer.get_name() != "headless":
		await _take_shots()
	elif _has_shots_arg():
		print("PASS: shots skipped on headless display")

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

# ------------------------------------------------------------------ mesh helpers

func _mesh_nodes(node: Node, out: Array) -> void:
	if node is MeshInstance3D:
		out.append(node)
	for c in node.get_children():
		_mesh_nodes(c, out)

func _tri_count(root: Node) -> int:
	var list: Array = []
	_mesh_nodes(root, list)
	var total := 0
	for raw in list:
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var mesh := mi.mesh
		for s in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(s)
			if arr.is_empty():
				continue
			var idx: Variant = arr[Mesh.ARRAY_INDEX]
			if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
				total += int((idx as PackedInt32Array).size() / 3)
			elif arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
				total += int((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3)
	return total

func _surface_count(root: Node) -> int:
	var list: Array = []
	_mesh_nodes(root, list)
	var n := 0
	for raw in list:
		var mi := raw as MeshInstance3D
		if mi != null and mi.mesh != null:
			n += mi.mesh.get_surface_count()
	return n

func _aabb(root: Node, xf := Transform3D.IDENTITY) -> AABB:
	var t := xf
	if root is Node3D:
		t = xf * (root as Node3D).transform
	var box := AABB()
	var have := false
	if root is MeshInstance3D and (root as MeshInstance3D).mesh != null:
		var b: AABB = t * (root as MeshInstance3D).mesh.get_aabb()
		if b.size != Vector3.ZERO:
			box = b
			have = true
	for c in root.get_children():
		var cb := _aabb(c, t)
		if cb.size != Vector3.ZERO:
			if have:
				box = box.merge(cb)
			else:
				box = cb
				have = true
	return box

func _material_names(root: Node) -> Array[String]:
	var list: Array = []
	_mesh_nodes(root, list)
	var seen := {}
	for raw in list:
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(s)
			if m == null:
				m = mi.get_active_material(s)
			if m == null:
				continue
			var n := m.resource_name
			if n != "":
				seen[n] = true
	var out: Array[String] = []
	for k in seen.keys():
		out.append(str(k))
	out.sort()
	return out

## True when a model carries at least two translucent (alpha < 0.95) flame layers whose
## material names still resolve to the glowing spirit_glow kind.
func _has_translucent_flame(root: Node) -> bool:
	var list: Array = []
	_mesh_nodes(root, list)
	var translucent := 0
	var glowing := 0
	for raw in list:
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if m == null:
				continue
			var n := m.resource_name.to_lower()
			if n.find("flame") < 0:
				continue
			if Materials.kind_for(m.resource_name) == "spirit_glow":
				glowing += 1
			if m.albedo_color.a < 0.95:
				translucent += 1
	return translucent >= 2 and glowing >= 3

func _override_count(root: Node) -> int:
	var list: Array = []
	_mesh_nodes(root, list)
	var n := 0
	for raw in list:
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			if mi.get_surface_override_material(s) != null:
				n += 1
	return n

# ------------------------------------------------------------------ close-up shots

## The material library resets albedo alpha to 1 on dressed surfaces, so for the close-up
## shots the flame layers are put back to additive translucency (duplicated materials, so the
## shared library cache is never mutated).
func _flame_finish(root: Node) -> void:
	var list: Array = []
	_mesh_nodes(root, list)
	for raw in list:
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if src == null or src.resource_name.to_lower().find("flame") < 0:
				continue
			var over := mi.get_surface_override_material(s) as StandardMaterial3D
			if over == null:
				continue
			var mat := over.duplicate() as StandardMaterial3D
			var a := src.albedo_color.a
			var col := mat.albedo_color
			col.a = a
			mat.albedo_color = col
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			if a < 0.9:
				mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			mat.emission_enabled = true
			mat.emission = src.albedo_color
			mat.emission_energy_multiplier = 2.6
			mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			mi.set_surface_override_material(s, mat)

func _has_shots_arg() -> bool:
	return "--shots" in OS.get_cmdline_user_args()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _take_shots() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir := "docs/screenshots/story_props"
	var idx := args.find("--shots")
	if idx >= 0 and idx + 1 < args.size() and not str(args[idx + 1]).begins_with("--"):
		out_dir = str(args[idx + 1])
	out_dir = ProjectSettings.globalize_path(out_dir) if not out_dir.begins_with("/") else out_dir
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(900, 700)

	var stage := Node3D.new()
	stage.name = "StoryPropsStage"
	root.add_child(stage)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.62, 0.68, 0.74)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.56, 0.61, 0.66)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	stage.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-44.0, -32.0, 0.0)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	stage.add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(8.0, 8.0)
	ground.mesh = plane
	ground.material_override = Materials.get_material("stone", Color(0.48, 0.48, 0.43), true)
	ground.position = Vector3(0.0, -0.002, 0.0)
	stage.add_child(ground)
	var cam := Camera3D.new()
	cam.fov = 38.0
	cam.near = 0.02
	cam.far = 60.0
	stage.add_child(cam)
	cam.make_current()
	await _frames(3)

	var shots := 0
	for kind in KINDS:
		var glb_path := GLB_PATH % kind
		if not ResourceLoader.exists(glb_path):
			continue
		var scene := load(glb_path) as PackedScene
		if scene == null:
			continue
		var model := scene.instantiate() as Node3D
		if model == null:
			continue
		stage.add_child(model)
		Materials.dress(model)
		_flame_finish(model)
		await _frames(2)
		var box := _aabb(model)
		var height := box.size.y
		var center := Vector3(box.get_center().x, box.get_center().y * 0.92, box.get_center().z)
		var dist := clampf(maxf(height * 1.55, maxf(box.size.x, box.size.z) * 1.6), 1.35, 3.7)
		var dir := Vector3(0.52, 0.30, 0.92).normalized()
		cam.position = center + dir * dist
		cam.look_at(center, Vector3.UP)
		await _frames(5)
		await RenderingServer.frame_post_draw
		var img := root.get_viewport().get_texture().get_image()
		if img == null:
			print("FAIL: no viewport image for %s" % kind)
			failures += 1
			model.queue_free()
			continue
		var path := out_dir.path_join("story_%s.png" % kind)
		var err := img.save_png(path)
		if err != OK:
			print("FAIL: save_png %s error %d" % [path, err])
			failures += 1
		else:
			shots += 1
			print("  shot %s  (%dx%d, camera %.2f m away, model %.2f m tall)" % [path.get_file(), img.get_width(), img.get_height(), dist, height])
		model.queue_free()
		await _frames(1)
	print("PASS: saved %d close-up shots into %s" % [shots, out_dir])
