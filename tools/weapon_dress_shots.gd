extends SceneTree
## Before/after sheet for WeaponDress (run WINDOWED, not --headless):
##   godot --path . --script res://tools/weapon_dress_shots.gd [-- <out_dir>]
## Saves into <out_dir> (default ./shots_out):
##   weapon_dress_sheet.png           labelled sheet: 4 weapons (sword, axe, hammer, spear) x
##                                    [held by the hero at 3 m | ground pickup | icon framing]
##                                    x [before | after]
##   <weapon>_<view>_before.png and _after.png   the individual cells
## The hero stands at the origin facing -Z; the held camera sits 3.0 m in front of the
## weapon hand. "Before" is today's flat-colour material (with the held rim highlight);
## "after" is WeaponDress.dress_weapon() applied on top of it.

const SHEET_NAME := "weapon_dress_sheet.png"
const CELL := Vector2i(480, 360)
const ICON_SIZE := 256
const SHEET_CELL := Vector2(320.0, 240.0)
const HERO_DISTANCE := 3.0
const VIEW_DIR := Vector3(0.65, 0.55, 1.0)
const WEAPONS := [
	{"id": "rusty_rapier", "role": "sword"},
	{"id": "radiator_axe", "role": "axe"},
	{"id": "improvised_hammer", "role": "hammer"},
	{"id": "glass_shard_spear", "role": "spear"},
]
const VIEWS := ["held", "pickup", "icon"]

var held_vp: SubViewport
var held_camera: Camera3D
var held_hand: Node3D
var held_weapon: Node3D
var pickup_vp: SubViewport
var pickup_camera: Camera3D
var pickup_stage: Node3D
var pickup_node: Node3D
var icon_vp: SubViewport
var icon_camera: Camera3D
var icon_stage: Node3D
var icon_node: Node3D
var out_dir := ""
var failed := false
var cells: Dictionary = {}

func _initialize() -> void:
	call_deferred("_run")
	create_timer(240.0).timeout.connect(func():
		push_error("weapon_dress_shots timed out")
		quit(1)
	)

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("weapon_dress_shots: run windowed (godot --path . --script res://tools/weapon_dress_shots.gd)")
		quit(1)
		return
	out_dir = "shots_out"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if not out_dir.begins_with("/") and not out_dir.begins_with("user://") and not out_dir.begins_with("res://"):
		out_dir = ProjectSettings.globalize_path("res://").path_join(out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)

	var ok_held := await _setup_held()
	var ok_pickup := await _setup_pickup()
	var ok_icon := await _setup_icon()
	if not ok_held or not ok_pickup or not ok_icon:
		push_error("weapon_dress_shots: could not build the shot stages")
		quit(1)
		return

	for entry in WEAPONS:
		var id := str(entry["id"])
		var role := str(entry["role"])
		await _shoot_weapon(id, role)

	await _write_cells()
	var sheet := await _compose_sheet()
	if sheet != null:
		var path := out_dir.path_join(SHEET_NAME)
		sheet.save_png(path)
		print("weapon_dress_shots: sheet -> %s (%dx%d)" % [path, sheet.get_width(), sheet.get_height()])
	else:
		failed = true
	print("weapon_dress_shots: hero held camera at %.2f m from the weapon hand" % HERO_DISTANCE)
	quit(1 if failed else 0)

# ---- stages -------------------------------------------------------------------

func _make_viewport(size: Vector2i, transparent: bool) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = size
	vp.transparent_bg = transparent
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_2X
	root.add_child(vp)
	return vp

func _add_env(vp: SubViewport, bg: Color, ambient: Color, energy: float, clear: bool) -> WorldEnvironment:
	var env := Environment.new()
	if clear:
		env.background_mode = Environment.BG_CLEAR_COLOR
		env.background_energy_multiplier = 0.0
	else:
		env.background_mode = Environment.BG_COLOR
		env.background_color = bg
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = ambient
	env.ambient_light_energy = energy
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)
	return we

func _add_sun(vp: SubViewport, color: Color, energy: float, shadow: bool, from: Vector3, look: Vector3) -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.light_color = color
	light.light_energy = energy
	light.shadow_enabled = shadow
	vp.add_child(light)
	light.look_at_from_position(from, look, Vector3.UP)
	return light

func _add_ground(vp: SubViewport, size: float, color: Color) -> MeshInstance3D:
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(size, size)
	ground.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.95
	ground.material_override = mat
	vp.add_child(ground)
	return ground

func _setup_held() -> bool:
	held_vp = _make_viewport(CELL, false)
	_add_env(held_vp, Color(0.30, 0.34, 0.36), Color(0.62, 0.66, 0.70), 0.55, false)
	_add_sun(held_vp, Color(1.0, 0.90, 0.76), 1.4, true, Vector3(2.6, 4.2, -2.2), Vector3(0, 1.0, 0))
	_add_sun(held_vp, Color(0.62, 0.74, 0.95), 0.5, false, Vector3(-3.0, 2.0, 1.5), Vector3(0, 1.0, 0))
	_add_ground(held_vp, 12.0, Color(0.30, 0.32, 0.29))
	var hero := HeroBody.create({}, true)
	held_vp.add_child(hero)
	await process_frame
	if not hero.built:
		push_error("weapon_dress_shots: HeroBody failed to build")
		return false
	hero.play("idle", 0.05)
	await process_frame
	held_hand = hero.get_hand("right")
	if held_hand == null:
		push_error("weapon_dress_shots: hero right hand not found")
		return false
	held_camera = Camera3D.new()
	held_camera.fov = 44.0
	held_camera.near = 0.05
	held_camera.far = 40.0
	held_vp.add_child(held_camera)
	# The hero faces -Z; the camera sits 3.0 m from the right hand, front-right and slightly high.
	var target := Vector3(0.18, 1.10, 0.0)
	var dir := Vector3(0.22, 0.16, -1.0).normalized()
	held_camera.look_at_from_position(target + dir * HERO_DISTANCE, target, Vector3.UP)
	held_camera.current = true
	return true

func _setup_pickup() -> bool:
	pickup_vp = _make_viewport(CELL, false)
	_add_env(pickup_vp, Color(0.24, 0.27, 0.28), Color(0.60, 0.64, 0.68), 0.55, false)
	_add_sun(pickup_vp, Color(1.0, 0.88, 0.72), 1.6, true, Vector3(1.6, 2.4, 1.8), Vector3.ZERO)
	_add_sun(pickup_vp, Color(0.58, 0.70, 0.94), 0.7, false, Vector3(-2.0, 1.4, -1.2), Vector3.ZERO)
	_add_ground(pickup_vp, 6.0, Color(0.31, 0.32, 0.29))
	pickup_stage = Node3D.new()
	pickup_vp.add_child(pickup_stage)
	pickup_camera = Camera3D.new()
	pickup_camera.fov = 40.0
	pickup_camera.near = 0.02
	pickup_camera.far = 30.0
	pickup_vp.add_child(pickup_camera)
	pickup_camera.current = true
	return true

func _setup_icon() -> bool:
	icon_vp = _make_viewport(Vector2i(ICON_SIZE, ICON_SIZE), true)
	_add_env(icon_vp, Color(0, 0, 0), Color(0.55, 0.52, 0.46), 0.55, true)
	_add_sun(icon_vp, Color(1.0, 0.86, 0.66), 1.65, true, Vector3(1.7, 2.1, 1.9), Vector3.ZERO)
	_add_sun(icon_vp, Color(0.55, 0.68, 0.96), 0.75, false, Vector3(-2.0, 1.2, -1.1), Vector3.ZERO)
	_add_sun(icon_vp, Color(0.80, 0.74, 0.60), 0.45, false, Vector3(-0.4, 1.6, 2.2), Vector3.ZERO)
	icon_stage = Node3D.new()
	icon_vp.add_child(icon_stage)
	icon_camera = Camera3D.new()
	icon_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	icon_camera.near = 0.01
	icon_camera.far = 100.0
	icon_camera.current = true
	icon_vp.add_child(icon_camera)
	return true

# ---- per weapon -----------------------------------------------------------------

func _shoot_weapon(id: String, role: String) -> void:
	var row := {}
	row["held_before"] = await _shoot_held(id, false)
	row["held_after"] = await _shoot_held(id, true)
	row["pickup_before"] = await _shoot_pickup(id, false)
	row["pickup_after"] = await _shoot_pickup(id, true)
	var icon_pair := await _shoot_icon(id)
	row["icon_before"] = icon_pair[0]
	row["icon_after"] = icon_pair[1]
	cells[id] = row
	var row_ok := true
	for view in VIEWS:
		var before := row[view + "_before"] as Image
		var after := row[view + "_after"] as Image
		var stats := _diff_stats(before, after)
		var colour := _crop_colour(before, after, view)
		var verdict := "PASS" if bool(colour["ok"]) else "FAIL"
		print("weapon_dress_shots: %s (%s) %-6s before luma %.3f, after luma %.3f, changed %.1f%%, diff bbox %s | crop before (%.3f,%.3f,%.3f) after (%.3f,%.3f,%.3f) colour %+.1f%% chroma %.3f->%.3f %s" % [
			id, role, view, _mean_luma(before), _mean_luma(after), float(stats["changed"]) * 100.0, str(stats["bbox"]),
			(colour["before"] as Color).r, (colour["before"] as Color).g, (colour["before"] as Color).b,
			(colour["after"] as Color).r, (colour["after"] as Color).g, (colour["after"] as Color).b,
			float(colour["rel"]) * 100.0, float(colour["chroma_before"]), float(colour["chroma_after"]), verdict])
		if not bool(colour["ok"]):
			row_ok = false
			failed = true
			push_error("weapon_dress_shots: %s %s average colour drifted too far from before (%+.1f%%)" % [id, view, float(colour["rel"]) * 100.0])
		if before == null or after == null or before.is_empty() or after.is_empty():
			push_error("weapon_dress_shots: empty capture for %s %s" % [id, view])
			failed = true
		elif _mean_luma(after) < 0.01:
			push_error("weapon_dress_shots: black %s %s after" % [id, view])
			failed = true
		elif float(stats["changed"]) < 0.002:
			push_error("weapon_dress_shots: %s %s before/after look identical (weapon missing?)" % [id, view])
			failed = true
	print("weapon_dress_shots: row %s (%s) colour %s" % [id, role, "PASS" if row_ok else "FAIL"])

func _held_model(id: String, dressed: bool) -> Node3D:
	var model := WeaponVisuals.model(id)
	if model == null:
		push_error("weapon_dress_shots: missing weapon model %s" % id)
		failed = true
		return null
	_brighten_equipped(model)
	if dressed:
		WeaponDress.dress_weapon(model)
	var design := WeaponVisuals.get_design(id)
	held_hand.add_child(model)
	model.transform = WeaponVisuals._grip_transform(str(design.get("hold", "one_hand")) == "two_hand")
	model.scale = Vector3.ONE * WeaponVisuals.HELD_SCALE
	return model

func _shoot_held(id: String, dressed: bool) -> Image:
	if is_instance_valid(held_weapon):
		held_weapon.get_parent().remove_child(held_weapon)
		held_weapon.queue_free()
	held_weapon = _held_model(id, dressed)
	if held_weapon == null:
		return null
	held_camera.current = true
	return await _shoot(held_vp)

func _shoot_pickup(id: String, dressed: bool) -> Image:
	if is_instance_valid(pickup_node):
		pickup_stage.remove_child(pickup_node)
		pickup_node.queue_free()
	var pickup := Pickup.create(id, 1)
	pickup_stage.add_child(pickup)
	pickup_node = pickup
	if dressed:
		WeaponDress.dress_weapon(pickup)
	await process_frame
	var box := _bounds(pickup_stage)
	if box.size == Vector3.ZERO:
		push_error("weapon_dress_shots: %s pickup has no bounds" % id)
		failed = true
		return null
	var center := box.get_center()
	var extent := maxf(box.size.x, maxf(box.size.y, box.size.z))
	var dist := maxf(0.55, extent * 1.45)
	var dir := Vector3(0.55, 0.52, 0.85).normalized()
	pickup_camera.look_at_from_position(center + dir * dist, center, Vector3.UP)
	pickup_camera.current = true
	return await _shoot(pickup_vp)

func _new_icon_pickup(id: String, dressed: bool) -> Node3D:
	var pickup := Pickup.create(id, 1)
	pickup.icon_view = true
	icon_stage.add_child(pickup)
	if dressed:
		WeaponDress.dress_weapon(pickup)
	return pickup

func _shoot_icon(id: String) -> Array:
	if is_instance_valid(icon_node):
		icon_stage.remove_child(icon_node)
		icon_node.queue_free()
		icon_node = null
	icon_stage.transform = Transform3D.IDENTITY
	icon_node = _new_icon_pickup(id, false)
	await process_frame
	var box := _bounds(icon_stage)
	if box.size == Vector3.ZERO:
		push_error("weapon_dress_shots: %s icon has no bounds" % id)
		failed = true
		return [null, null]
	var mn := minf(box.size.x, minf(box.size.y, box.size.z))
	var mx := maxf(box.size.x, maxf(box.size.y, box.size.z))
	var roll := Basis.IDENTITY
	if mn > 0.0 and mx / mn > 2.6:
		roll = Basis(VIEW_DIR.normalized(), deg_to_rad(42.0))
	icon_stage.transform = Transform3D(roll, Vector3.ZERO)
	box = _bounds(icon_stage)
	_frame_icon(box)
	var before := await _shoot(icon_vp)
	# refit to the silhouette and keep that camera for the dressed copy (same geometry)
	for attempt in 4:
		var bb := _alpha_bbox(before)
		if bb.size == Vector2i.ZERO:
			break
		var lo := bb.position
		var hi := bb.position + bb.size
		if lo.x >= 6 and lo.y >= 6 and hi.x <= ICON_SIZE - 6 and hi.y <= ICON_SIZE - 6 and attempt > 0:
			break
		_refit_icon(bb, 0.86 if attempt == 0 else 0.88)
		before = await _shoot(icon_vp)
	# dressed copy, same camera and stage roll
	icon_stage.remove_child(icon_node)
	icon_node.queue_free()
	icon_node = _new_icon_pickup(id, true)
	await process_frame
	var after := await _shoot(icon_vp)
	return [before, after]

func _brighten_equipped(held: Node3D) -> void:
	# Mirror of WeaponVisuals._brighten_equipped: the current held look before dressing.
	var meshes: Array = held.find_children("*", "MeshInstance3D", true, false)
	if held is MeshInstance3D:
		meshes.append(held)
	for raw in meshes:
		var mi := raw as MeshInstance3D
		if mi.material_override is StandardMaterial3D:
			var dup := (mi.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
			dup.rim_enabled = true
			dup.rim = 0.55
			dup.rim_tint = 0.55
			dup.albedo_color = dup.albedo_color.lightened(0.08)
			mi.material_override = dup
		elif mi.mesh:
			for i in range(mi.mesh.get_surface_count()):
				var mat := mi.mesh.surface_get_material(i) as StandardMaterial3D
				if mat:
					var dup2 := mat.duplicate() as StandardMaterial3D
					dup2.rim_enabled = true
					dup2.rim = 0.55
					dup2.rim_tint = 0.55
					dup2.albedo_color = dup2.albedo_color.lightened(0.08)
					mi.set_surface_override_material(i, dup2)

# ---- icon framing ----------------------------------------------------------------

func _bounds(node: Node) -> AABB:
	var result := AABB()
	var have := false
	for raw in node.find_children("*", "MeshInstance3D", true, false):
		var mi := raw as MeshInstance3D
		if mi.mesh == null:
			continue
		var own: AABB = mi.global_transform * mi.mesh.get_aabb()
		result = result.merge(own) if have else own
		have = true
	return result

func _frame_icon(box: AABB) -> void:
	var center := box.get_center()
	var dir := VIEW_DIR.normalized()
	var basis := Basis.looking_at(-dir, Vector3.UP)
	var half_w := 0.0
	var half_h := 0.0
	for i in range(8):
		var p := box.get_endpoint(i) - center
		half_w = maxf(half_w, absf(p.dot(basis.x)))
		half_h = maxf(half_h, absf(p.dot(basis.y)))
	var extent := maxf(maxf(half_w * 2.0, half_h * 2.0), 0.001)
	var dist := maxf(3.0, extent * 3.0)
	icon_camera.size = extent / 0.85
	icon_camera.near = 0.01
	icon_camera.far = dist + extent * 4.0 + 6.0
	icon_camera.look_at_from_position(center + dir * dist, center, Vector3.UP)

func _refit_icon(bb: Rect2i, fill: float) -> void:
	var max_dim := float(maxi(bb.size.x, bb.size.y))
	var wanted := fill * float(ICON_SIZE)
	var old_unit := icon_camera.size / float(ICON_SIZE)
	icon_camera.size *= max_dim / maxf(wanted, 1.0)
	var dx := float(bb.position.x) + float(bb.size.x) * 0.5 - float(ICON_SIZE) * 0.5
	var dy := float(bb.position.y) + float(bb.size.y) * 0.5 - float(ICON_SIZE) * 0.5
	var b := icon_camera.global_transform.basis
	icon_camera.position += b.x * dx * old_unit - b.y * dy * old_unit

func _alpha_bbox(img: Image) -> Rect2i:
	if img == null or img.is_empty():
		return Rect2i()
	var min_x := ICON_SIZE
	var min_y := ICON_SIZE
	var max_x := -1
	var max_y := -1
	for y in range(ICON_SIZE):
		for x in range(ICON_SIZE):
			if img.get_pixel(x, y).a > 0.02:
				min_x = mini(min_x, x)
				max_x = maxi(max_x, x)
				min_y = mini(min_y, y)
				max_y = maxi(max_y, y)
	if max_x < min_x or max_y < min_y:
		return Rect2i()
	return Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)

func _shoot(vp: SubViewport) -> Image:
	await process_frame
	await process_frame
	RenderingServer.force_draw(false)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return vp.get_texture().get_image()

func _diff_stats(a: Image, b: Image) -> Dictionary:
	if a == null or b == null or a.is_empty() or b.is_empty() or a.get_size() != b.get_size():
		return {"changed": 0.0, "bbox": Rect2i()}
	var w := a.get_width()
	var h := a.get_height()
	var changed := 0
	var min_x := w
	var min_y := h
	var max_x := -1
	var max_y := -1
	for y in range(h):
		for x in range(w):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			var d := absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b) + absf(ca.a - cb.a)
			if d > 0.06:
				changed += 1
				min_x = mini(min_x, x)
				max_x = maxi(max_x, x)
				min_y = mini(min_y, y)
				max_y = maxi(max_y, y)
	var bbox := Rect2i()
	if max_x >= min_x and max_y >= min_y:
		bbox = Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)
	return {"changed": float(changed) / float(w * h), "bbox": bbox}

## Mean rendered sRGB colour of the weapon pixels in before and after, and whether the after
## stays within 15 % of the undressed one (and does not gain chroma). Icon crops use the opaque
## silhouette; held/pickup crops use the pixels that changed between before and after.
func _crop_colour(before: Image, after: Image, view: String) -> Dictionary:
	var none := {"ok": false, "rel": 0.0, "chroma_before": 0.0, "chroma_after": 0.0, "before": Color(0, 0, 0), "after": Color(0, 0, 0)}
	if before == null or after == null or before.is_empty() or after.is_empty() or before.get_size() != after.get_size():
		return none
	var w := before.get_width()
	var h := before.get_height()
	var sb := Vector3.ZERO
	var sa := Vector3.ZERO
	var count := 0
	for y in range(h):
		for x in range(w):
			var cb := before.get_pixel(x, y)
			var ca := after.get_pixel(x, y)
			var mask := false
			var alpha := 1.0
			if view == "icon":
				alpha = maxf(cb.a, ca.a)
				mask = alpha > 0.15
			else:
				mask = absf(cb.r - ca.r) + absf(cb.g - ca.g) + absf(cb.b - ca.b) > 0.03
			if not mask:
				continue
			sb += Vector3(cb.r, cb.g, cb.b) * alpha
			sa += Vector3(ca.r, ca.g, ca.b) * alpha
			count += 1
	if count == 0:
		return none
	var mean_b := sb / float(count)
	var mean_a := sa / float(count)
	var col_b := Color(mean_b.x, mean_b.y, mean_b.z)
	var col_a := Color(mean_a.x, mean_a.y, mean_a.z)
	var luma_b := 0.2126 * col_b.r + 0.7152 * col_b.g + 0.0722 * col_b.b
	var luma_a := 0.2126 * col_a.r + 0.7152 * col_a.g + 0.0722 * col_a.b
	var rel := absf(luma_a - luma_b) / maxf(luma_b, 0.02)
	var chroma_b := maxf(col_b.r, maxf(col_b.g, col_b.b)) - minf(col_b.r, minf(col_b.g, col_b.b))
	var chroma_a := maxf(col_a.r, maxf(col_a.g, col_a.b)) - minf(col_a.r, minf(col_a.g, col_a.b))
	var ok := rel <= 0.15 and chroma_a <= chroma_b + 0.08
	return {"ok": ok, "rel": rel, "chroma_before": chroma_b, "chroma_after": chroma_a, "before": col_b, "after": col_a}

func _mean_luma(img: Image) -> float:
	if img == null or img.is_empty():
		return 0.0
	var step_x := maxi(1, img.get_width() / 32)
	var step_y := maxi(1, img.get_height() / 32)
	var total := 0.0
	var weight := 0.0
	var y := 0
	while y < img.get_height():
		var x := 0
		while x < img.get_width():
			var c := img.get_pixel(x, y)
			total += (0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) * c.a
			weight += maxf(c.a, 0.05)
			x += step_x
		y += step_y
	return total / maxf(weight, 0.0001)

# ---- output -----------------------------------------------------------------------

func _write_cells() -> void:
	for entry in WEAPONS:
		var id := str(entry["id"])
		var row: Dictionary = cells.get(id, {})
		for view in VIEWS:
			for state in ["before", "after"]:
				var img := row.get(view + "_" + state) as Image
				if img == null or img.is_empty():
					continue
				var path := out_dir.path_join("%s_%s_%s.png" % [id, view, state])
				img.save_png(path)

func _label(text: String, size: Vector2, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = size
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", font_size)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return l

func _texture_rect(img: Image) -> TextureRect:
	var tr := TextureRect.new()
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.custom_minimum_size = SHEET_CELL
	if img != null and not img.is_empty():
		tr.texture = ImageTexture.create_from_image(img)
	return tr

func _compose_sheet() -> Image:
	var cols := 7
	var rows := WEAPONS.size() + 1
	var margin := 14.0
	var sep := 6.0
	var label_w := 190.0
	var header_h := 22.0
	var width := int(margin * 2.0 + label_w + SHEET_CELL.x * 6.0 + sep * float(cols - 1))
	var height := int(margin * 2.0 + header_h + SHEET_CELL.y * float(WEAPONS.size()) + sep * float(rows - 1))
	var vp := SubViewport.new()
	vp.size = Vector2i(width, height)
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var bg := ColorRect.new()
	bg.color = Color(0.07, 0.08, 0.09, 1.0)
	bg.size = Vector2(float(width), float(height))
	vp.add_child(bg)
	var box := MarginContainer.new()
	box.size = Vector2(float(width), float(height))
	box.add_theme_constant_override("margin_left", int(margin))
	box.add_theme_constant_override("margin_right", int(margin))
	box.add_theme_constant_override("margin_top", int(margin))
	box.add_theme_constant_override("margin_bottom", int(margin))
	vp.add_child(box)
	var grid := GridContainer.new()
	grid.columns = cols
	grid.add_theme_constant_override("h_separation", int(sep))
	grid.add_theme_constant_override("v_separation", int(sep))
	box.add_child(grid)
	var ink := Color(0.92, 0.89, 0.80)
	var dim := Color(0.72, 0.69, 0.61)
	grid.add_child(_label("", Vector2(label_w, header_h), 12, dim))
	var headers := [
		"HELD BY THE HERO @ 3 m — BEFORE",
		"HELD BY THE HERO @ 3 m — AFTER",
		"GROUND PICKUP — BEFORE",
		"GROUND PICKUP — AFTER",
		"ICON FRAMING — BEFORE",
		"ICON FRAMING — AFTER",
	]
	for h in headers:
		grid.add_child(_label(str(h), Vector2(SHEET_CELL.x, header_h), 12, ink))
	for entry in WEAPONS:
		var id := str(entry["id"])
		var role := str(entry["role"])
		var row: Dictionary = cells.get(id, {})
		grid.add_child(_label("%s\n(%s)" % [id, role], Vector2(label_w, SHEET_CELL.y), 13, ink))
		for view in VIEWS:
			grid.add_child(_texture_rect(row.get(view + "_before") as Image))
			grid.add_child(_texture_rect(row.get(view + "_after") as Image))
	await process_frame
	await process_frame
	RenderingServer.force_draw(false)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	vp.queue_free()
	return img
