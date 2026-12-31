extends SceneTree
## Rebuilds the ink HUD 9-slice art from the Crisp Quest frames (story 013). The source
## PNGs are only read for their silhouette (9-slice geometry and alpha): wood grain,
## bevel shading and studs are flattened away. On top of that the tool draws, with
## Image operations and FastNoiseLite:
##  - a faint, soft, irregular ink-wash edge and a thin muted-gold line on the panels;
##  - one small original lantern mark in the panel's top-left corner, inside the 9-slice
##    corner margin so it never stretches;
##  - a panel interior about 70 % opaque so the world shows through;
##  - a neutral light bar fill shaped like a brush stroke that tapers inside the fixed
##    right 9-slice slice (so it holds from 120 to 420 px wide);
##  - a soft warm lantern glow inside the selected slot's border, thin line still 2 px.
## Deterministic; originals are only read.
## Run: godot --headless --path . --script res://tools/recolor_hud_textures.gd

const SRC_DIR := "res://assets/ui/third_party/crisp_quest/"
const OUT_DIR := "res://assets/ui/hud/"

const INK := Color(0.045, 0.060, 0.055)
const GOLD := Color(0.60, 0.52, 0.34)
const GOLD_DIM := Color(0.42, 0.37, 0.27)
const GOLD_BRIGHT := Color(0.80, 0.69, 0.42)

const TRIM_PX := 2.0
const SHADOW_PX := 2.0
const ALPHA_FLOOR := 0.02

# 9-slice safe zones; these must match UiTheme's HUD margins.
const PANEL_MARGIN := 20
const SLOT_MARGIN := 16
const BAR_FILL_MARGIN_X := 8
const BAR_FILL_MARGIN_Y := 6

const PANEL_OPACITY := 0.70
const WASH_RIM_ALPHA := 0.92
const WASH_START := 5.0
const WASH_WIDTH := 8.0
const WASH_NOISE_PX := 2.2
const NOISE_SEED := 1307

var _noise: FastNoiseLite

func _initialize() -> void:
	_noise = FastNoiseLite.new()
	_noise.seed = NOISE_SEED
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.08
	_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise.fractal_octaves = 2
	_noise.fractal_gain = 0.5
	var out_path := ProjectSettings.globalize_path(OUT_DIR)
	DirAccess.make_dir_recursive_absolute(out_path)
	var ok := true
	# panels: soft ink-wash edge, thin muted-gold line; the main panel gets the lantern mark
	ok = _recolor("panel.png", "panel.png", INK, GOLD, TRIM_PX, {"wash": true, "interior_alpha": PANEL_OPACITY, "motif": true}) and ok
	ok = _recolor("tooltip.png", "tooltip.png", INK, GOLD, TRIM_PX, {"wash": true}) and ok
	ok = _recolor("ribbon.png", "ribbon.png", INK, GOLD, TRIM_PX, {"wash": true}) and ok
	ok = _recolor("quest_entry.png", "quest_entry.png", Color(0.052, 0.067, 0.062), GOLD, TRIM_PX, {"wash": true}) and ok
	ok = _recolor("bar_frame.png", "bar_frame.png", Color(0.034, 0.046, 0.042), GOLD, TRIM_PX) and ok
	# slot states: empty and filled stay quiet, selected gets a soft warm lantern glow
	ok = _recolor("slot.png", "slot_empty.png", Color(0.050, 0.063, 0.059), GOLD_DIM, TRIM_PX) and ok
	ok = _recolor("slot_hover.png", "slot_filled.png", Color(0.058, 0.073, 0.068), GOLD, TRIM_PX) and ok
	ok = _recolor("slot_selected.png", "slot_selected.png", Color(0.070, 0.087, 0.081), GOLD_BRIGHT, TRIM_PX, {"glow": true}) and ok
	# neutral light bar fill: a brush stroke that tapers in its fixed right slice
	ok = _brush_bar_fill("bar_fill_health.png", "bar_fill.png") and ok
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

func _keep_visible(a: float, factor: float) -> float:
	# Multiply alpha but never push a source pixel below the opaque-count threshold.
	return clampf(maxf(a * factor, minf(a, 0.05)), 0.0, 1.0)

func _wash_factor(d: float, x: int, y: int, interior_alpha: float) -> float:
	var t0 := clampf((d - WASH_START) / WASH_WIDTH, 0.0, 1.0)
	var n := _noise.get_noise_2d(float(x), float(y))
	var t := clampf(t0 + n * WASH_NOISE_PX * (1.0 - t0) / WASH_WIDTH, 0.0, 1.0)
	return lerpf(WASH_RIM_ALPHA, interior_alpha, t * t * (3.0 - 2.0 * t))

func _rim_factor(d: float, x: int, y: int) -> float:
	var n := _noise.get_noise_2d(float(x), float(y))
	return clampf(lerpf(0.30, 0.85, clampf(d, 0.0, 1.0)) + n * 0.10, 0.12, 0.92)

func _recolor(src_name: String, out_name: String, ink: Color, trim: Color, trim_px: float, opts: Dictionary = {}) -> bool:
	var src := _load_src(src_name)
	if src == null:
		return false
	var w := src.get_width()
	var h := src.get_height()
	var dist := _edge_distance(src)
	var wash: bool = bool(opts.get("wash", false))
	var motif: bool = bool(opts.get("motif", false))
	var glow: bool = bool(opts.get("glow", false))
	var interior_alpha: float = float(opts.get("interior_alpha", 1.0))
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var shadow := Color(ink.r * 0.62, ink.g * 0.62, ink.b * 0.62)
	var gold_end := trim_px + 1.0
	var shadow_end := gold_end + SHADOW_PX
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
			var out_a := a
			if d <= 1.0 and wash:
				# soft ink-wash bleed outside the gold line
				col = ink
				out_a = _keep_visible(a, _rim_factor(d, x, y))
			elif d <= gold_end:
				col = trim
				trim_count += 1
			elif d <= shadow_end:
				col = shadow
			else:
				col = ink
				body_count += 1
				if wash:
					out_a = _keep_visible(a, _wash_factor(d, x, y, interior_alpha))
				if glow:
					var gd := clampf((float(SLOT_MARGIN) - 1.0 - d) / 10.0, 0.0, 1.0)
					if gd > 0.0:
						var g := gd * gd * (3.0 - 2.0 * gd)
						col = ink.lerp(GOLD_BRIGHT, g * 0.55)
			out.set_pixel(x, y, Color(col.r, col.g, col.b, clampf(out_a, 0.0, 1.0)))
	if motif:
		_draw_lantern(out)
	var dest := ProjectSettings.globalize_path(OUT_DIR + out_name)
	var err := out.save_png(dest)
	if err != OK:
		push_error("could not save %s (error %d)" % [dest, err])
		return false
	print("  %s -> %s %dx%d (trim %d px, body %d px)" % [src_name, out_name, w, h, trim_count, body_count])
	return true

func _paint(out: Image, x: int, y: int, col: Color, alpha: float) -> void:
	if x < 0 or y < 0 or x >= out.get_width() or y >= out.get_height():
		return
	if out.get_pixel(x, y).a <= ALPHA_FLOOR:
		return
	out.set_pixel(x, y, Color(col.r, col.g, col.b, clampf(alpha, 0.0, 1.0)))

func _draw_lantern(out: Image) -> void:
	# Original hanging lantern mark, 7x11 px, kept inside the 20 px top-left 9-slice
	# corner so the 9-slice never stretches it. Same muted gold as the trim line.
	var cx := 10
	# cord
	_paint(out, cx, 5, GOLD, 1.0)
	_paint(out, cx, 6, GOLD, 1.0)
	# top cap
	for x in range(cx - 2, cx + 3):
		_paint(out, x, 7, GOLD, 1.0)
	# body outline with a warm luminous paper core
	for y in range(8, 13):
		for x in range(cx - 3, cx + 4):
			var edge := x == cx - 3 or x == cx + 3 or y == 8 or y == 12
			if edge:
				_paint(out, x, y, GOLD, 1.0)
			else:
				_paint(out, x, y, GOLD, 0.52)
	# bright centre of the flame
	_paint(out, cx, 10, GOLD, 0.95)
	# base and tassel
	for x in range(cx - 1, cx + 2):
		_paint(out, x, 13, GOLD, 1.0)
	_paint(out, cx, 14, GOLD, 1.0)
	_paint(out, cx, 15, GOLD, 1.0)

func _brush_half_height(x: int, w: int, h: int) -> float:
	var mid := float(h - 1) * 0.5
	var full := mid - 2.5
	var start_end := BAR_FILL_MARGIN_X
	var body_end := w - BAR_FILL_MARGIN_X
	if x < start_end:
		var u := float(start_end - x) / float(start_end)
		return full * sqrt(maxf(1.0 - u * u * 0.75, 0.0))
	if x < body_end:
		return full
	var u := float(x - body_end + 1) / float(BAR_FILL_MARGIN_X)
	return full * pow(maxf(1.0 - u, 0.0), 0.85) + 0.4

func _brush_bar_fill(src_name: String, out_name: String) -> bool:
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
	var body_end := w - BAR_FILL_MARGIN_X
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var yc := float(h - 1) * 0.5
	var body := 0
	for y in h:
		for x in w:
			var c := src.get_pixel(crop.position.x + x, crop.position.y + y)
			var t_lum := 0.0
			if c.a > ALPHA_FLOOR:
				t_lum = clampf((c.get_luminance() - lum_min) / span, 0.0, 1.0)
			var half := _brush_half_height(x, w, h)
			var dy := absf(float(y) - yc)
			var a := clampf((half + 0.75 - dy) / 1.5, 0.0, 1.0)
			if x >= body_end and a > 0.0:
				# dry-brush tail: fade and slight bristle streaks, only in the fixed right slice
				var u := float(x - body_end + 1) / float(BAR_FILL_MARGIN_X)
				var bristle := 0.86 + 0.14 * absf(_noise.get_noise_2d(float(x) * 9.0, float(y) * 4.0))
				a *= lerpf(1.0, 0.62, u) * bristle
			a = clampf(a, 0.0, 1.0)
			var v := lerpf(0.84, 1.0, t_lum)
			if a <= ALPHA_FLOOR:
				out.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
				continue
			out.set_pixel(x, y, Color(v, v, v, a))
			body += 1
	var dest := ProjectSettings.globalize_path(OUT_DIR + out_name)
	var err := out.save_png(dest)
	if err != OK:
		push_error("could not save %s (error %d)" % [dest, err])
		return false
	print("  %s -> %s %dx%d brush stroke (%d px, tapered right 8 px slice)" % [src_name, out_name, w, h, body])
	return true
