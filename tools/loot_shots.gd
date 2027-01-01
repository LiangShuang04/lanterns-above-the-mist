extends SceneTree
## Ground close-up screenshots of the five own loot models:
##   godot --path . --script res://tools/loot_shots.gd [-- <out_dir>]
## Saves <out_dir>/<item_id>.png (default ./shots_out) from the real game viewport:
## each item lies on the terrain in clear daylight, the hero is moved away and hidden,
## the HUD is hidden, and a dedicated camera looks at the item from 1.2 m at 40 degrees
## down with the FOV fitted so the item fills about a third of the picture.
## Never saves the player's game: the world runs in scripted mode (no autosave) and
## GameState's save folder points at a temporary user:// location.

const MAIN_SCENE := "res://scenes/main.tscn"
const ITEMS := [
	"scrap_helmet",
	"scrap_armplates",
	"pre_war_trauma_kit",
	"salvaged_saline_pouch",
	"bottle_cap_collection",
]
const CAM_DIST := 1.2
const CAM_ELEV_DEG := 40.0
const CAM_AZIM_DEG := 22.0
const TARGET_FILL := 0.34
const DAY_HOUR := 12.0
const ITEM_YAW_DEG := 24.0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("loot_shots timed out")
		quit(1)
	)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run() -> void:
	var out_dir := "shots_out"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if not out_dir.begins_with("/") and not out_dir.begins_with("user://") and not out_dir.begins_with("res://"):
		out_dir = ProjectSettings.globalize_path("res://").path_join(out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var ignore := out_dir.path_join(".gdignore")
	if not FileAccess.file_exists(ignore):
		var f := FileAccess.open(ignore, FileAccess.WRITE)
		if f != null:
			f.store_string("")
			f.close()
	root.size = Vector2i(1280, 720)

	var main := load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(4)

	# clear midday light
	var dn := main.get_node_or_null("DayNight")
	if dn and dn.has_method("set_hour"):
		dn.call("set_hour", DAY_HOUR)
		dn.set("paused", true)
	var weather := main.get_node_or_null("Weather")
	if weather and weather.has_method("force"):
		weather.call("force", 0.0)

	var gs := root.get_node_or_null("GameState")
	if gs:
		gs.set("autosave_enabled", false)
		gs.set("save_dir", "user://loot_shots_tmp_saves")
		if gs.has_method("reset_progress"):
			gs.call("reset_progress")
	Game.vitals().reset()

	# wait for the loading overlay to finish and fade away
	for i in 240:
		var loading := main.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await process_frame
	await _frames(20)

	var player := main.get_node("Player") as CharacterBody3D
	var terrain := main.get_node("Terrain") as Terrain3D
	var inter := player.get_node_or_null("Interactor")
	if inter:
		inter.set_physics_process(false)
		if inter.get("prompt") is Label:
			(inter.get("prompt") as Label).visible = false
		inter.set("target", null)
	# hide the HUD and every other overlay (all CanvasLayers under the world / root)
	for node in main.find_children("*", "CanvasLayer", true, false):
		(node as CanvasLayer).visible = false
	for child in root.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = false
	# the hero must not cover the item: take the ground spot first, then hide and move it
	var ground := player.global_position
	ground.y = terrain.data.get_height(Vector3(ground.x, 0.0, ground.z)) + 0.02
	player.set_physics_process(false)
	player.set_process(false)
	player.visible = false
	player.global_position += Vector3(32.0, 0.0, 32.0)

	var cam := Camera3D.new()
	cam.name = "LootShotCam"
	cam.near = 0.03
	cam.far = 600.0
	main.add_child(cam)
	cam.current = true

	var el := deg_to_rad(CAM_ELEV_DEG)
	var az := deg_to_rad(CAM_AZIM_DEG)
	var dir := Vector3(cos(el) * sin(az), sin(el), cos(el) * cos(az)).normalized()
	var holder := Node3D.new()
	holder.name = "LootShotsGround"
	main.add_child(holder)
	var view_size := root.get_viewport().get_visible_rect().size
	var aspect := view_size.x / maxf(view_size.y, 1.0)
	var saved := 0
	for id in ITEMS:
		var p := Pickup.create(id, 1)
		holder.add_child(p)
		p.global_position = ground
		p.rotation.y = deg_to_rad(ITEM_YAW_DEG)
		await _frames(4)
		var box := _bounds(p)
		if box.size == Vector3.ZERO:
			push_error("loot_shots: %s has no mesh bounds" % id)
			p.queue_free()
			continue
		var focus := box.get_center()
		cam.look_at_from_position(focus + dir * CAM_DIST, focus, Vector3.UP)
		var fill := _fit_fov(cam, box, aspect)
		await _frames(8)
		await RenderingServer.frame_post_draw
		var img := root.get_viewport().get_texture().get_image()
		img.save_png(out_dir.path_join(id + ".png"))
		var mats := _dressing(p)
		print("loot_shots: %s.png %dx%d mean=%.3f cam_dist=%.2fm elev=%.0f fov=%.1f fill=%.2f size=%s mats=%s" % [
			id, img.get_width(), img.get_height(), _mean_lum(img),
			(cam.global_position - focus).length(), CAM_ELEV_DEG, cam.fov, fill,
			str(box.size.snappedf(0.01)), str(mats)])
		saved += 1
		p.queue_free()
		await _frames(2)
	print("loot_shots: saved %d PNGs into %s" % [saved, out_dir])
	quit(0 if saved == ITEMS.size() else 1)

## Sets the vertical FOV so the item's projected bounding box fills about TARGET_FILL of
## the frame (largest of width/height). Returns the achieved fill fraction.
func _fit_fov(cam: Camera3D, box: AABB, aspect: float) -> float:
	var basis := cam.global_transform.basis
	var right := basis.x
	var up := basis.y
	var fwd := -basis.z
	var cam_pos := cam.global_position
	var need_h := 0.0
	var need_v := 0.0
	for i in 8:
		var rel := box.get_endpoint(i) - cam_pos
		var depth := rel.dot(fwd)
		if depth <= 0.01:
			continue
		need_h = maxf(need_h, absf(rel.dot(right)) / depth)
		need_v = maxf(need_v, absf(rel.dot(up)) / depth)
	var tan_half := maxf(0.001, maxf(need_v, need_h / aspect) / TARGET_FILL)
	cam.fov = clampf(rad_to_deg(2.0 * atan(tan_half)), 14.0, 85.0)
	var actual_tan := tan(deg_to_rad(cam.fov) * 0.5)
	return maxf(need_v, need_h / aspect) / maxf(actual_tan, 0.0001)

func _bounds(node: Node) -> AABB:
	var result := AABB()
	var have := false
	for raw in node.find_children("*", "MeshInstance3D", true, false):
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var own: AABB = mi.global_transform * mi.mesh.get_aabb()
		result = result.merge(own) if have else own
		have = true
	return result

func _dressing(p: Pickup) -> Array[String]:
	var names: Array[String] = []
	for m in p._meshes:
		if m == null:
			continue
		var mat := m.material_override as BaseMaterial3D
		if mat != null and not names.has(mat.resource_name):
			names.append(mat.resource_name)
	return names

func _mean_lum(img: Image) -> float:
	if img == null:
		return 0.0
	var total := 0.0
	var n := 0
	for y in range(0, img.get_height(), 8):
		for x in range(0, img.get_width(), 8):
			var c := img.get_pixel(x, y)
			total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			n += 1
	return total / maxf(1.0, float(n))
