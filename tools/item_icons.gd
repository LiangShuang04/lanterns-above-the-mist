extends SceneTree
## Renders item and spell icons into assets/items/icons/.
## Needs a real renderer (run with a window, not --headless):
##   godot --headless --path . --import          (import models/icons first!)
##   godot --path . --script res://tools/item_icons.gd [-- id ...]
## Every item icon comes from the same ground-pickup node the world uses (weapons from
## WeaponVisuals), 128x128, transparent background, one fixed 3/4 orthographic camera
## framed by the rendered silhouette (~85%, tighter for thin items), warm key + cool
## fill lights. Spell icons are a dark ink disc, a thin ring in the spell colour and a
## large bright element glyph from assets/items/fx/ tinted with data/spells.json.

const SIZE := 128
const BASE_FILL := 0.86
const THIN_FILL := 0.88
const MAX_FILL := 0.905
const MARGIN := 6.0
const THIN_ASPECT := 2.6
const VIEW_DIR := Vector3(0.65, 0.55, 1.0)
const GLYPHS := {"fire": "flame_05", "ice": "star_07", "earth": "dirt_03", "lightning": "spark_05", "water": "twirl_02"}

var viewport: SubViewport
var camera: Camera3D
var stage: Node3D
var out_dir := ""
var failed := false

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var args := OS.get_cmdline_user_args()
	out_dir = ProjectSettings.globalize_path("res://assets/items/icons")
	DirAccess.make_dir_recursive_absolute(out_dir)
	var art = JSON.parse_string(FileAccess.get_file_as_string("res://data/item_art.json"))
	var items: Dictionary = art.get("items", {}) if art is Dictionary else {}
	var spells: Dictionary = art.get("spells", {}) if art is Dictionary else {}
	var all_items: Array = Game.items().all_items()
	var only := {}
	for a in args:
		only[str(a)] = true
	# Preflight: a model declared in item_art.json must actually load (import first).
	for item in all_items:
		var id := str(item.id)
		if not items.has(id):
			continue
		if not only.is_empty() and not only.has(id):
			continue
		var e: Dictionary = items[id]
		if _has_model(e) and ItemArt.node_for(item) == null:
			push_error("item_icons: %s has a model in item_art.json but ItemArt.node_for returned null — run `godot --headless --path . --import` first" % id)
			failed = true
	if failed:
		quit(1)
		return
	_setup_viewport()
	var item_count := 0
	for item in all_items:
		var id := str(item.id)
		if not items.has(id):
			continue
		if not only.is_empty() and not only.has(id):
			continue
		if await _render_item(id, item):
			item_count += 1
	var spell_count := 0
	var spell_list: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/spells.json"))
	for sp in spell_list:
		var sid := str(sp.id)
		if not only.is_empty() and not only.has(sid) and not only.has("spell_" + sid):
			continue
		if _render_spell(sp):
			spell_count += 1
	print("item_icons: rendered %d item icon(s), %d spell icon(s) into %s" % [item_count, spell_count, out_dir])
	quit(1 if failed else 0)

func _has_model(e: Dictionary) -> bool:
	var m: Variant = e.get("model", "")
	if m is Array:
		return not (m as Array).is_empty()
	return str(m) != ""

func _setup_viewport() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(SIZE, SIZE)
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_2X
	root.add_child(viewport)
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.background_energy_multiplier = 0.0
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.52, 0.46)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	viewport.add_child(we)
	var key := DirectionalLight3D.new()
	key.light_color = Color(1.0, 0.86, 0.66)
	key.light_energy = 1.65
	key.shadow_enabled = true
	viewport.add_child(key)
	key.look_at_from_position(Vector3(1.7, 2.1, 1.9), Vector3.ZERO, Vector3.UP)
	var fill := DirectionalLight3D.new()
	fill.light_color = Color(0.55, 0.68, 0.96)
	fill.light_energy = 0.75
	viewport.add_child(fill)
	fill.look_at_from_position(Vector3(-2.0, 1.2, -1.1), Vector3.ZERO, Vector3.UP)
	var rim := DirectionalLight3D.new()
	rim.light_color = Color(0.80, 0.74, 0.60)
	rim.light_energy = 0.45
	viewport.add_child(rim)
	rim.look_at_from_position(Vector3(-0.4, 1.6, 2.2), Vector3.ZERO, Vector3.UP)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.near = 0.01
	camera.far = 100.0
	camera.current = true
	viewport.add_child(camera)

func _render_item(id: String, item: Dictionary) -> bool:
	for attempt in 3:
		if await _render_item_once(id, item):
			return true
		if failed:
			return false
	push_error("item_icons: could not frame %s cleanly" % id)
	failed = true
	return false

func _render_item_once(id: String, item: Dictionary) -> bool:
	stage = Node3D.new()
	viewport.add_child(stage)
	var pickup := Pickup.create(id, 1)
	pickup.icon_view = true
	stage.add_child(pickup)
	await process_frame
	if pickup._meshes.is_empty():
		push_error("item_icons: %s has a model in item_art.json but the Pickup built no meshes — import the project first" % id)
		failed = true
		_cleanup()
		return false
	var box := _bounds(stage)
	if box.size == Vector3.ZERO:
		push_error("item_icons: %s has no mesh bounds" % id)
		failed = true
		_cleanup()
		return false
	var mn := minf(box.size.x, minf(box.size.y, box.size.z))
	var mx := maxf(box.size.x, maxf(box.size.y, box.size.z))
	var thin := mn > 0.0 and mx / mn > THIN_ASPECT
	var long_axis := 0
	if box.size.y > box.size.x: long_axis = 1
	if box.size.z > box.size[long_axis]: long_axis = 2
	var roll := Basis.IDENTITY
	if thin:
		roll = Basis(VIEW_DIR.normalized(), deg_to_rad(42.0))
	stage.transform = Transform3D(roll, Vector3.ZERO)
	box = _bounds(stage)
	_frame(box)
	var img := await _shoot()
	var fill := THIN_FILL if thin else BASE_FILL
	img = await _fit_frame(img, fill)
	if _coverage(img) < 0.082:
		img = await _fit_frame(img, MAX_FILL)
	var scale_vec := Vector3.ONE
	for attempt in 3:
		var cov := _coverage(img)
		if cov >= 0.095:
			break
		var factor := clampf(0.115 / maxf(cov, 0.02), 1.1, 3.5)
		for i in 3:
			if i != long_axis:
				scale_vec[i] *= factor
		stage.transform = Transform3D(roll * Basis.from_scale(scale_vec), Vector3.ZERO)
		box = _bounds(stage)
		_frame(box)
		img = await _shoot()
		img = await _fit_frame(img, THIN_FILL if thin else BASE_FILL)
	img = await _fit_border(img, MARGIN)
	if _border_alpha(img) > 0.25 or _coverage(img) < 0.08:
		_cleanup()
		return false
	img.save_png(out_dir.path_join(id + ".png"))
	_cleanup()
	return true

func _border_alpha(img: Image) -> float:
	var m := 0.0
	for y in SIZE:
		for x in SIZE:
			if x < 3 or x >= SIZE - 3 or y < 3 or y >= SIZE - 3:
				m = maxf(m, img.get_pixel(x, y).a)
	return m

func _fit_frame(img: Image, fill: float) -> Image:
	img = await _refit(img, fill)
	return await _fit_border(img, MARGIN)

## Zoom out and recentre until every visible pixel (alpha > 0.02) is at least
## `margin` pixels inside the square, so no icon is cut off on the border.
func _fit_border(img: Image, margin: float) -> Image:
	for attempt in 4:
		var bb := _alpha_bbox(img)
		if bb.size == Vector2i.ZERO:
			return img
		var lo := bb.position
		var hi := bb.position + bb.size
		if lo.x >= margin and lo.y >= margin and hi.x <= SIZE - margin and hi.y <= SIZE - margin:
			return img
		var max_dim := maxf(bb.size.x, bb.size.y)
		var allowed := SIZE - 2.0 * margin
		var factor := maxf(1.0, max_dim / allowed)
		var old_unit := camera.size / SIZE
		camera.size *= factor
		var dx := (lo.x + hi.x) * 0.5 - SIZE * 0.5
		var dy := (lo.y + hi.y) * 0.5 - SIZE * 0.5
		var b := camera.global_transform.basis
		camera.position += b.x * dx * old_unit - b.y * dy * old_unit
		img = await _shoot()
	return img

func _cleanup() -> void:
	if is_instance_valid(stage):
		viewport.remove_child(stage)
		stage.free()
	stage = null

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

func _frame(box: AABB) -> void:
	var center := box.get_center()
	var dir := VIEW_DIR.normalized()
	var basis := Basis.looking_at(-dir, Vector3.UP)
	var half_w := 0.0
	var half_h := 0.0
	for i in 8:
		var p := box.get_endpoint(i) - center
		half_w = maxf(half_w, absf(p.dot(basis.x)))
		half_h = maxf(half_h, absf(p.dot(basis.y)))
	var extent := maxf(maxf(half_w * 2.0, half_h * 2.0), 0.001)
	var dist := maxf(3.0, extent * 3.0)
	camera.size = extent / 0.85
	camera.near = 0.01
	camera.far = dist + extent * 4.0 + 6.0
	camera.look_at_from_position(center + dir * dist, center, Vector3.UP)

func _shoot() -> Image:
	await process_frame
	await process_frame
	RenderingServer.force_draw(false)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()

func _alpha_bbox(img: Image) -> Rect2i:
	var min_x := SIZE
	var min_y := SIZE
	var max_x := -1
	var max_y := -1
	for y in SIZE:
		for x in SIZE:
			if img.get_pixel(x, y).a > 0.02:
				if x < min_x: min_x = x
				if x > max_x: max_x = x
				if y < min_y: min_y = y
				if y > max_y: max_y = y
	if max_x < min_x or max_y < min_y:
		return Rect2i()
	return Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)

func _refit(img: Image, fill: float) -> Image:
	var bb := _alpha_bbox(img)
	if bb.size == Vector2i.ZERO:
		return img
	var max_dim := maxf(bb.size.x, bb.size.y)
	var wanted := fill * SIZE
	var old_unit := camera.size / SIZE
	camera.size *= max_dim / wanted
	var dx := (bb.position.x + bb.size.x * 0.5) - SIZE * 0.5
	var dy := (bb.position.y + bb.size.y * 0.5) - SIZE * 0.5
	var b := camera.global_transform.basis
	camera.position += b.x * dx * old_unit - b.y * dy * old_unit
	return await _shoot()

func _coverage(img: Image) -> float:
	var opaque := 0
	for y in SIZE:
		for x in SIZE:
			if img.get_pixel(x, y).a > 0.5:
				opaque += 1
	return float(opaque) / float(SIZE * SIZE)

func _render_spell(sp: Dictionary) -> bool:
	var id := str(sp.get("id", ""))
	if id == "":
		return false
	var col := Color.html(str(sp.get("color", "#ffffff")))
	var element := str(sp.get("element", ""))
	var glyph_name: String = GLYPHS.get(element, "star_07")
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var center := Vector2(SIZE * 0.5, SIZE * 0.5)
	var disc_r := 60.0
	var ring_r := 53.0
	var ring_w := 3.4
	for y in SIZE:
		for x in SIZE:
			var d := (Vector2(x + 0.5, y + 0.5) - center).length()
			if d <= disc_r:
				var edge := clampf(disc_r - d, 0.0, 1.0)
				var shade := 0.048 + 0.055 * (1.0 - d / disc_r)
				img.set_pixel(x, y, Color(shade, shade * 1.12, shade * 1.06, 0.97 * edge))
			var rd := absf(d - ring_r)
			if rd <= ring_w * 0.5 + 1.0:
				var ra := clampf(ring_w * 0.5 + 0.5 - rd, 0.0, 1.0)
				if ra > 0.0:
					var rc := col.lightened(0.25)
					var px := img.get_pixel(x, y)
					var a := ra
					var out_a := a + px.a * (1.0 - a)
					if out_a > 0.0:
						img.set_pixel(x, y, Color(
							(rc.r * a + px.r * px.a * (1.0 - a)) / out_a,
							(rc.g * a + px.g * px.a * (1.0 - a)) / out_a,
							(rc.b * a + px.b * px.a * (1.0 - a)) / out_a,
							out_a))
	var ring_d := ring_r * 2.0
	var glyph_extent := int(round(ring_d * 0.70))
	var dense := element == "water"
	var glow := _glyph_image(glyph_name, int(round(glyph_extent * 1.12)), dense)
	if glow == null:
		push_error("item_icons: missing spell glyph %s for %s" % [glyph_name, id])
		failed = true
		return false
	_composite_tinted(img, glow, Vector2i((SIZE - glow.get_width()) / 2, (SIZE - glow.get_height()) / 2), col.lightened(0.22), 0.30, false)
	var glyph := _glyph_image(glyph_name, glyph_extent, dense)
	if glyph == null:
		push_error("item_icons: missing spell glyph %s for %s" % [glyph_name, id])
		failed = true
		return false
	var gpos := Vector2i((SIZE - glyph.get_width()) / 2, (SIZE - glyph.get_height()) / 2)
	_composite_tinted(img, glyph, gpos, col.lightened(0.38), 1.0, true)
	if element == "water":
		_composite_tinted(img, glyph, gpos, col.lightened(0.38), 1.0, true)
	img.save_png(out_dir.path_join("spell_%s.png" % id))
	return true

## Loads a white-with-alpha fx glyph, crops it to its alpha bbox, normalises its alpha
## to full strength, optionally densifies soft glyphs, and scales it so its longest
## side is `extent` pixels.
func _glyph_image(name: String, extent: int, dense := false) -> Image:
	var path := "res://assets/items/fx/%s.png" % name
	if not ResourceLoader.exists(path):
		push_warning("item_icons: missing fx glyph %s" % path)
		return null
	var tex := load(path) as Texture2D
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null:
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	var min_x := w
	var min_y := h
	var max_x := -1
	var max_y := -1
	for y in h:
		for x in w:
			if img.get_pixel(x, y).a > 0.02:
				if x < min_x: min_x = x
				if x > max_x: max_x = x
				if y < min_y: min_y = y
				if y > max_y: max_y = y
	if max_x < min_x or max_y < min_y:
		return null
	var bw := max_x - min_x + 1
	var bh := max_y - min_y + 1
	var crop := Image.create(bw, bh, false, Image.FORMAT_RGBA8)
	crop.blit_rect(img, Rect2i(min_x, min_y, bw, bh), Vector2i.ZERO)
	var max_a := 0.0
	for y in bh:
		for x in bw:
			max_a = maxf(max_a, crop.get_pixel(x, y).a)
	if max_a <= 0.001:
		return null
	for y in bh:
		for x in bw:
			var c := crop.get_pixel(x, y)
			var a := clampf(c.a / max_a, 0.0, 1.0)
			if dense:
				a = pow(a, 0.55)
			crop.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	var scale := float(extent) / float(maxi(bw, bh))
	var nw := maxi(1, int(round(bw * scale)))
	var nh := maxi(1, int(round(bh * scale)))
	crop.resize(nw, nh, Image.INTERPOLATE_BILINEAR)
	return crop

## Composites src tinted with tint by alpha. With max_alpha=true the source alpha is
## used as-is (glyphs are white with alpha); otherwise it is scaled by strength.
func _composite_tinted(dst: Image, src: Image, at: Vector2i, tint: Color, strength: float, max_alpha: bool) -> void:
	var w := src.get_width()
	var h := src.get_height()
	for y in h:
		for x in w:
			var sp := src.get_pixel(x, y)
			if sp.a <= 0.004:
				continue
			var a := clampf(sp.a * strength, 0.0, 1.0)
			var px := dst.get_pixel(at.x + x, at.y + y)
			var out_a := a + px.a * (1.0 - a)
			if out_a > 0.0:
				dst.set_pixel(at.x + x, at.y + y, Color(
					(tint.r * a + px.r * px.a * (1.0 - a)) / out_a,
					(tint.g * a + px.g * px.a * (1.0 - a)) / out_a,
					(tint.b * a + px.b * px.a * (1.0 - a)) / out_a,
					out_a))
