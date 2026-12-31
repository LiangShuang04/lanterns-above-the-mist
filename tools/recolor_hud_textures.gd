extends SceneTree
## Recolours the Crisp Quest 9-slice art into flat dark ink lacquer with thin muted-gold
## lines. Uses the source PNGs only for their silhouette (9-slice geometry) and alpha:
## wood grain, bevel shading and studs are flattened away. Deterministic; originals are
## only read. Run: godot --headless --path . --script res://tools/recolor_hud_textures.gd

const SRC_DIR := "res://assets/ui/third_party/crisp_quest/"
const OUT_DIR := "res://assets/ui/hud/"

const INK := Color(0.045, 0.060, 0.055)
const GOLD := Color(0.60, 0.52, 0.34)
const GOLD_DIM := Color(0.42, 0.37, 0.27)
const GOLD_BRIGHT := Color(0.80, 0.69, 0.42)

const TRIM_PX := 2.0
const SHADOW_PX := 2.0
const ALPHA_FLOOR := 0.02

func _initialize() -> void:
	var out_path := ProjectSettings.globalize_path(OUT_DIR)
	DirAccess.make_dir_recursive_absolute(out_path)
	var ok := true
	# dark flat panels: quiet ink body, thin muted-gold outline
	ok = _recolor("panel.png", "panel.png", INK, GOLD, TRIM_PX) and ok
	ok = _recolor("tooltip.png", "tooltip.png", INK, GOLD, TRIM_PX) and ok
	ok = _recolor("ribbon.png", "ribbon.png", INK, GOLD, TRIM_PX) and ok
	ok = _recolor("quest_entry.png", "quest_entry.png", Color(0.052, 0.067, 0.062), GOLD, TRIM_PX) and ok
	ok = _recolor("bar_frame.png", "bar_frame.png", Color(0.034, 0.046, 0.042), GOLD, TRIM_PX) and ok
	# slot states: empty is a quiet frame, filled a clear one, selected a brighter gold line
	ok = _recolor("slot.png", "slot_empty.png", Color(0.050, 0.063, 0.059), GOLD_DIM, TRIM_PX) and ok
	ok = _recolor("slot_hover.png", "slot_filled.png", Color(0.058, 0.073, 0.068), GOLD, TRIM_PX) and ok
	ok = _recolor("slot_selected.png", "slot_selected.png", Color(0.070, 0.087, 0.081), GOLD_BRIGHT, 3.0) and ok
	# neutral light bar fill, tinted by the caller
	ok = _neutral_bar_fill("bar_fill_health.png", "bar_fill.png") and ok
	if ok:
		print("RECOLOR OK: 9 textures written to ", OUT_DIR)
		quit(0)
	else:
		push_error("RECOLOR FAILED")
		quit(1)

func _load_src(name: String) -> Image:
	var path := ProjectSettings.globalize_path(SRC_DIR + name)
	var img := Image.load_from_file(path)
	if img == null:
		push_error("missing source texture: " + name)
		return null
	img.convert(Image.FORMAT_RGBA8)
	return img

func _edge_distance(src: Image) -> PackedFloat32Array:
	var w := src.get_width()
	var h := src.get_height()
	var dist := PackedFloat32Array()
	dist.resize(w * h)
	for y in h:
		for x in w:
			dist[y * w + x] = 1000.0 if src.get_pixel(x, y).a > ALPHA_FLOOR else 0.0
	const D1 := 1.0
	const D2 := 1.41421356
	for y in h:
		for x in w:
			var i := y * w + x
			var d := dist[i]
			if d <= 0.0:
				continue
			if x == 0 or y == 0:
				d = minf(d, D1)
			if x > 0:
				d = minf(d, dist[i - 1] + D1)
			if y > 0:
				d = minf(d, dist[i - w] + D1)
				if x > 0:
					d = minf(d, dist[i - w - 1] + D2)
				if x < w - 1:
					d = minf(d, dist[i - w + 1] + D2)
			dist[i] = d
	for y in range(h - 1, -1, -1):
		for x in range(w - 1, -1, -1):
			var i := y * w + x
			var d := dist[i]
			if d <= 0.0:
				continue
			if x == w - 1 or y == h - 1:
				d = minf(d, D1)
			if x < w - 1:
				d = minf(d, dist[i + 1] + D1)
			if y < h - 1:
				d = minf(d, dist[i + w] + D1)
				if x < w - 1:
					d = minf(d, dist[i + w + 1] + D2)
				if x > 0:
					d = minf(d, dist[i + w - 1] + D2)
			dist[i] = d
	return dist

func _recolor(src_name: String, out_name: String, ink: Color, trim: Color, trim_px: float) -> bool:
	var src := _load_src(src_name)
	if src == null:
		return false
	var w := src.get_width()
	var h := src.get_height()
	var dist := _edge_distance(src)
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var shadow := Color(ink.r * 0.62, ink.g * 0.62, ink.b * 0.62)
	var trim_count := 0
	var body_count := 0
	for y in h:
		for x in w:
			var a := src.get_pixel(x, y).a
			if a <= 0.0:
				out.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
				continue
			var d := dist[y * w + x]
			var col: Color
			if d <= trim_px + 0.5:
				col = trim
				trim_count += 1
			elif d <= trim_px + SHADOW_PX + 0.5:
				col = shadow
			else:
				col = ink
				body_count += 1
			out.set_pixel(x, y, Color(col.r, col.g, col.b, a))
	var dest := ProjectSettings.globalize_path(OUT_DIR + out_name)
	var err := out.save_png(dest)
	if err != OK:
		push_error("could not save %s (error %d)" % [dest, err])
		return false
	print("  %s -> %s %dx%d (trim %d px, flat body %d px)" % [src_name, out_name, w, h, trim_count, body_count])
	return true

func _neutral_bar_fill(src_name: String, out_name: String) -> bool:
	var src := _load_src(src_name)
	if src == null:
		return false
	var crop := src.get_used_rect()
	var w := crop.size.x
	var h := crop.size.y
	var lum_min := 1.0
	var lum_max := 0.0
	for y in h:
		for x in w:
			var c := src.get_pixel(crop.position.x + x, crop.position.y + y)
			if c.a > ALPHA_FLOOR:
				var l := c.get_luminance()
				lum_min = minf(lum_min, l)
				lum_max = maxf(lum_max, l)
	var span := maxf(lum_max - lum_min, 0.0001)
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var body := 0
	for y in h:
		for x in w:
			var c := src.get_pixel(crop.position.x + x, crop.position.y + y)
			if c.a <= 0.0:
				out.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
				continue
			var t := clampf((c.get_luminance() - lum_min) / span, 0.0, 1.0)
			var v := lerpf(0.78, 1.0, t)
			out.set_pixel(x, y, Color(v, v, v, c.a))
			body += 1
	var dest := ProjectSettings.globalize_path(OUT_DIR + out_name)
	var err := out.save_png(dest)
	if err != OK:
		push_error("could not save %s (error %d)" % [dest, err])
		return false
	print("  %s -> %s %dx%d neutral light (%d px, cropped to opaque pill)" % [src_name, out_name, w, h, body])
	return true
