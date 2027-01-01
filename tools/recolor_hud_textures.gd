extends SceneTree
## Rebuilds the ink HUD 9-slice art (stories 013 + 015). The Crisp Quest source PNGs
## are only read for their 9-slice footprint and geometry; wood grain, bevel shading,
## studs and outlines are thrown away. On top of that footprint the tool draws, with
## Image operations and FastNoiseLite:
##  - torn ink-wash frames for panel, tooltip, ribbon, quest_entry and the three slot
##    states: an irregular torn silhouette with a soft, uneven alpha edge, no outline,
##    no gold line, interior about 70 % opaque;
##  - ragged tears only inside the fixed 9-slice corner margins, while the middle edge
##    strips vary only at low frequency, so stretching to 260..600 px neither repeats
##    nor turns tears into wide blobs;
##  - one small original lantern mark in the panel's top-left corner, inside the 9-slice
##    corner margin so it never stretches;
##  - quiet ink slots; only the selected slot gets a soft warm lantern glow inside its
##    torn edge;
##  - a faint ink brush stroke for bar_frame (no box, no line, no gold) and a neutral
##    light bar fill shaped like a single brush stroke with a dry tail inside the fixed
##    right 9-slice slice;
##  - one original ink-wash brush stroke smear (ink_stroke.png, story 019): neutral white
##    so each caller tints it with ink, dry-brush uneven edges and bristle grooves in the
##    fixed 36 px end slices, wash lighter in the middle, about half as dark as the old
##    radial smear. Dims 192x48, 9-slice margins 36 x 16.
## Deterministic; originals are only read.
## Run: godot --headless --path . --script res://tools/recolor_hud_textures.gd

const SRC_DIR := "res://assets/ui/third_party/crisp_quest/"
const OUT_DIR := "res://assets/ui/hud/"

const INK := Color(0.045, 0.060, 0.055)
const ENTRY_INK := Color(0.052, 0.067, 0.062)
const SLOT_EMPTY_INK := Color(0.050, 0.063, 0.059)
const SLOT_FILLED_INK := Color(0.058, 0.073, 0.068)
const SLOT_SELECTED_INK := Color(0.070, 0.087, 0.081)
const BAR_FRAME_INK := Color(0.034, 0.046, 0.042)
const LAMP_GOLD := Color(0.60, 0.52, 0.34)
const GLOW := Color(0.95, 0.62, 0.25)

const ALPHA_FLOOR := 0.02
const PANEL_OPACITY := 0.70
const SLOT_OPACITY := 0.70

# Torn ink-wash edge: tear depth in source pixels, then a soft feather ramp inward.
const FEATHER_PX := 7.0
const TEAR_BASE := 0.8
const TEAR_LOW := 1.6
const TEAR_HIGH := 1.9
const TEAR_CORNER := 0.9
const TEAR_MAX := 6.5
const GLOW_W := 10.0

const NOISE_SEED := 1515
const LOW_SCALE := 0.20
const HIGH_SCALE := 1.0

# 9-slice safe zones; these must match UiTheme's HUD margins.
const PANEL_MARGIN := 20
const ENTRY_MARGIN := 16
const SLOT_MARGIN := 16
const BAR_FRAME_MARGIN_X := 8
const BAR_FRAME_MARGIN_Y := 8
const BAR_FILL_MARGIN_X := 8
const BAR_FILL_MARGIN_Y := 6

const BAR_FRAME_ALPHA := 0.30

# Story 019 ink-wash brush stroke smear; the 9-slice margins must match UiTheme's.
const STROKE_W := 192
const STROKE_H := 48
const STROKE_MARGIN_X := 36
const STROKE_MARGIN_Y := 16
const STROKE_CORE := 0.56

var _noise: FastNoiseLite

func _initialize() -> void:
	_noise = FastNoiseLite.new()
	_noise.seed = NOISE_SEED
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.08
	_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	var out_path := ProjectSettings.globalize_path(OUT_DIR)
	DirAccess.make_dir_recursive_absolute(out_path)
	var ok := true
	# panels: torn ink-wash silhouette, soft uneven edge, no outline; main panel gets the mark
	ok = _ink_frame("panel.png", "panel.png", INK, PANEL_MARGIN, PANEL_MARGIN, {"interior_alpha": PANEL_OPACITY, "motif": true}) and ok
	ok = _ink_frame("tooltip.png", "tooltip.png", INK, PANEL_MARGIN, PANEL_MARGIN, {"interior_alpha": PANEL_OPACITY}) and ok
	ok = _ink_frame("ribbon.png", "ribbon.png", INK, PANEL_MARGIN, PANEL_MARGIN, {"interior_alpha": PANEL_OPACITY, "rect": true}) and ok
	ok = _ink_frame("quest_entry.png", "quest_entry.png", ENTRY_INK, ENTRY_MARGIN, ENTRY_MARGIN, {"interior_alpha": PANEL_OPACITY}) and ok
	# slots: quiet ink, no gold line; only the selected slot gets a soft warm lantern glow
	ok = _ink_frame("slot.png", "slot_empty.png", SLOT_EMPTY_INK, SLOT_MARGIN, SLOT_MARGIN, {"interior_alpha": SLOT_OPACITY}) and ok
	ok = _ink_frame("slot_hover.png", "slot_filled.png", SLOT_FILLED_INK, SLOT_MARGIN, SLOT_MARGIN, {"interior_alpha": SLOT_OPACITY}) and ok
	ok = _ink_frame("slot_selected.png", "slot_selected.png", SLOT_SELECTED_INK, SLOT_MARGIN, SLOT_MARGIN, {"interior_alpha": SLOT_OPACITY, "glow": true}) and ok
	# faint ink stroke under the bar fill (no box, no line)
	ok = _stroke_frame("bar_frame.png", "bar_frame.png") and ok
	# neutral light bar fill: a single brush stroke with a dry tail in its fixed right slice
	ok = _brush_bar_fill("bar_fill_health.png", "bar_fill.png") and ok
	# original ink-wash brush stroke smear behind compass, banner, tracker and equipment
	ok = _ink_stroke("ink_stroke.png") and ok
	# denser wash of the same brush stroke behind the vitals block and the equipment panel
	ok = _ink_stroke_dense("ink_stroke_dense.png") and ok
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

func _ink_frame(src_name: String, out_name: String, ink: Color, margin_x: int, margin_y: int, opts: Dictionary = {}) -> bool:
	var src := _load_src(src_name)
	if src == null:
		return false
	var w := src.get_width()
	var h := src.get_height()
	var footprint := src
	if bool(opts.get("rect", false)):
		# The ribbon source has deep folded notches that would stretch in a 9-slice;
		# start from a plain inset strip and let the torn ink edge shape it.
		footprint = Image.create(w, h, false, Image.FORMAT_RGBA8)
		for y in range(4, h - 4):
			for x in range(4, w - 4):
				footprint.set_pixel(x, y, Color(1, 1, 1, 1))
	var dist := _edge_distance(footprint)
	var motif: bool = bool(opts.get("motif", false))
	var glow: bool = bool(opts.get("glow", false))
	var interior_alpha: float = float(opts.get("interior_alpha", PANEL_OPACITY))
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var dev_count := 0
	for y in h:
		for x in w:
			var d := dist[y * w + x]
			if d <= 0.0:
				out.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
				continue
			var near_x := x < margin_x or x >= w - margin_x
			var near_y := y < margin_y or y >= h - margin_y
			var corner := 1.0 if near_x and near_y else 0.0
			# High-frequency detail only in the fixed corners; edge strips get the low
			# frequency part only, so 9-slice stretching never widens a tear into a blob.
			var n_lo := _noise.get_noise_2d(float(x) * LOW_SCALE, float(y) * LOW_SCALE)
			var n_hi := _noise.get_noise_2d(float(x) * HIGH_SCALE + 71.0, float(y) * HIGH_SCALE + 29.0)
			var tear := TEAR_BASE + TEAR_LOW * (0.5 + 0.5 * n_lo) + corner * (TEAR_CORNER + TEAR_HIGH * n_hi)
			tear = clampf(tear, 0.2, TEAR_MAX)
			var e := d - tear
			if e <= 0.0:
				out.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
				continue
			var f_lo := _noise.get_noise_2d(float(x) * LOW_SCALE + 53.0, float(y) * LOW_SCALE + 17.0)
			var f_hi := _noise.get_noise_2d(float(x) * HIGH_SCALE + 11.0, float(y) * HIGH_SCALE + 97.0)
			var fp := clampf(e / FEATHER_PX + (0.5 * f_lo + corner * 0.5 * f_hi) * 0.30, 0.0, 1.0)
			var s := fp * fp * (3.0 - 2.0 * fp)
			var a := interior_alpha * s
			var col := ink
			if glow:
				var gd := clampf((GLOW_W - e) / GLOW_W, 0.0, 1.0)
				var g := gd * gd * (3.0 - 2.0 * gd)
				col = ink.lerp(GLOW, g * 0.88)
			if a <= ALPHA_FLOOR:
				out.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
				continue
			out.set_pixel(x, y, Color(col.r, col.g, col.b, clampf(a, 0.0, 1.0)))
			if a < interior_alpha - 0.01:
				dev_count += 1
	if motif:
		_draw_lantern(out)
	var dest := ProjectSettings.globalize_path(OUT_DIR + out_name)
	var err := out.save_png(dest)
	if err != OK:
		push_error("could not save %s (error %d)" % [dest, err])
		return false
	print("  %s -> %s %dx%d torn ink (soft edge px %d)" % [src_name, out_name, w, h, dev_count])
	return true

func _paint(out: Image, x: int, y: int, col: Color, alpha: float) -> void:
	if x < 0 or y < 0 or x >= out.get_width() or y >= out.get_height():
		return
	var keep := maxf(alpha, out.get_pixel(x, y).a)
	out.set_pixel(x, y, Color(col.r, col.g, col.b, clampf(keep, 0.0, 1.0)))

func _draw_lantern(out: Image) -> void:
	# Original hanging lantern mark, 7x11 px, kept inside the 20 px top-left 9-slice
	# corner so the 9-slice never stretches it. Same muted gold as before.
	var cx := 10
	_paint(out, cx, 5, LAMP_GOLD, 1.0)
	_paint(out, cx, 6, LAMP_GOLD, 1.0)
	for x in range(cx - 2, cx + 3):
		_paint(out, x, 7, LAMP_GOLD, 1.0)
	for y in range(8, 13):
		for x in range(cx - 3, cx + 4):
			var edge := x == cx - 3 or x == cx + 3 or y == 8 or y == 12
			if edge:
				_paint(out, x, y, LAMP_GOLD, 1.0)
			else:
				_paint(out, x, y, LAMP_GOLD, 0.52)
	_paint(out, cx, 10, LAMP_GOLD, 0.95)
	for x in range(cx - 1, cx + 2):
		_paint(out, x, 13, LAMP_GOLD, 1.0)
	_paint(out, cx, 14, LAMP_GOLD, 1.0)
	_paint(out, cx, 15, LAMP_GOLD, 1.0)

func _end_taper(x: int, y: int, w: int) -> float:
	# Ragged dry ends inside the fixed left/right 8 px margins; 1 in the stretch middle.
	if x < BAR_FRAME_MARGIN_X:
		var u := float(x + 1) / float(BAR_FRAME_MARGIN_X)
		var n := _noise.get_noise_2d(float(x) * 1.3, float(y) * 1.1)
		return (0.35 + 0.65 * u) * clampf(0.75 + 0.35 * n, 0.45, 1.0)
	if x >= w - BAR_FRAME_MARGIN_X:
		var u := float(w - x) / float(BAR_FRAME_MARGIN_X)
		var n := _noise.get_noise_2d(float(x) * 1.3 + 40.0, float(y) * 1.1)
		return (0.35 + 0.65 * u) * clampf(0.75 + 0.35 * n, 0.45, 1.0)
	return 1.0

func _stroke_frame(src_name: String, out_name: String) -> bool:
	var src := _load_src(src_name)
	if src == null:
		return false
	var w := src.get_width()
	var h := src.get_height()
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var soft_count := 0
	var max_a := 0.0
	for y in h:
		var ny := absf((float(y) - float(h - 1) * 0.5) / (float(h - 1) * 0.5))
		var vy := clampf((1.0 - ny) / 0.45, 0.0, 1.0)
		vy = vy * vy * (3.0 - 2.0 * vy)
		# vertical wash profile depends on y only: stretch-safe, soft, uneven
		var core := BAR_FRAME_ALPHA * (0.78 + 0.22 * _noise.get_noise_2d(7.0, float(y) * 0.35))
		for x in w:
			var tail := _end_taper(x, y, w)
			var a := clampf(vy * core * tail, 0.0, 1.0)
			max_a = maxf(max_a, a)
			if a <= ALPHA_FLOOR:
				out.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
				continue
			soft_count += 1
			out.set_pixel(x, y, Color(BAR_FRAME_INK.r, BAR_FRAME_INK.g, BAR_FRAME_INK.b, a))
	var dest := ProjectSettings.globalize_path(OUT_DIR + out_name)
	var err := out.save_png(dest)
	if err != OK:
		push_error("could not save %s (error %d)" % [dest, err])
		return false
	print("  %s -> %s %dx%d faint ink stroke (max alpha %.2f, %d px)" % [src_name, out_name, w, h, max_a, soft_count])
	return true

func _stroke_half_height(x: int) -> float:
	# Ragged top/bottom brush edges in the fixed end slices; constant in the stretch middle
	# so the 9-slice body never stretches a tear.
	var half := float(STROKE_H - 1) * 0.5 - 1.0
	if x < STROKE_MARGIN_X:
		var n := _noise.get_noise_2d(float(x) * 0.42 + 21.0, 3.3)
		return half * (0.86 + 0.14 * n)
	if x >= STROKE_W - STROKE_MARGIN_X:
		var n2 := _noise.get_noise_2d(float(x) * 0.38 + 87.0, 9.1)
		return half * (0.80 + 0.20 * n2)
	return half

func _ink_stroke(out_name: String) -> bool:
	return _ink_stroke_wash(out_name, STROKE_CORE, 0.70, 0.78, 0.88, 0.82, 0.62, 0.38, 1.8)

## Story 022: the same soft ink brush stroke with a dense wash (core 0.94) so HUD text
## sitting on it reaches 4.5:1 over sunlit grass. Same 192x48 size, neutral white colour
## and 36 x 16 9-slice margins as ink_stroke.png, so callers tint it dark ink the old way.
const STROKE_CORE_DENSE := 0.94

func _ink_stroke_dense(out_name: String) -> bool:
	return _ink_stroke_wash(out_name, STROKE_CORE_DENSE, 0.84, 0.90, 0.95, 0.92, 0.84, 0.60, 2.2)

func _ink_stroke_wash(out_name: String, core: float, lighter_lo: float, bristle_lo: float, wash_lo: float, groove_lo: float, groove2_lo: float, tail_lo: float, along_pow: float) -> bool:
	var w := STROKE_W
	var h := STROKE_H
	var mid_y := float(h - 1) * 0.5
	var tail_start := w - STROKE_MARGIN_X
	var tail_span := float(w - 1 - tail_start)
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var max_a := 0.0
	var alpha_sum := 0.0
	for y in h:
		# Bristle streaks run along x only: identical columns in the stretch middle.
		var b1 := 0.5 + 0.5 * _noise.get_noise_2d(41.0, float(y) * 1.05)
		var b2 := 0.5 + 0.5 * _noise.get_noise_2d(17.0, float(y) * 0.42 + 5.0)
		var bristle := bristle_lo + (1.0 - bristle_lo) * b1
		var wash := wash_lo + (1.0 - wash_lo) * b2
		var tail_end := tail_lo + (1.0 - tail_lo) * (0.5 + 0.5 * _noise.get_noise_2d(float(y) * 1.35 + 63.0, 12.7))
		var head_start := 2.0 + 5.0 * (0.5 + 0.5 * _noise.get_noise_2d(float(y) * 1.1 + 31.0, 4.2))
		for x in w:
			var half := _stroke_half_height(x)
			var u := absf(float(y) - mid_y) / maxf(half, 1.0)
			if u >= 1.0:
				out.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
				continue
			var outer := clampf((1.0 - u) / 0.25, 0.0, 1.0)
			outer = outer * outer * (3.0 - 2.0 * outer)
			# lighter (thinner wash) in the middle band, denser ink towards the edges
			var lighter := lighter_lo + (1.0 - lighter_lo) * smoothstep(0.15, 0.80, u)
			var a := core * lighter * outer * bristle * wash
			if x < STROKE_MARGIN_X:
				# dense rounded head: ragged start and dry bristle grooves
				var start_f := clampf((float(x) - head_start) / 5.0, 0.0, 1.0)
				var groove := groove_lo + (1.0 - groove_lo) * (0.5 + 0.5 * _noise.get_noise_2d(float(x) * 0.75 + 7.0, float(y) * 1.3))
				a *= start_f * groove
			elif x >= tail_start:
				# dry-brush tail: each bristle row fades out at its own end
				var t := float(x - tail_start) / tail_span
				var along := clampf((1.0 - t / tail_end) * along_pow, 0.0, 1.0)
				var groove2 := groove2_lo + (1.0 - groove2_lo) * (0.5 + 0.5 * _noise.get_noise_2d(float(x) * 1.1 + 53.0, float(y) * 1.9))
				a *= along * groove2
			a = clampf(a, 0.0, 1.0)
			if a <= ALPHA_FLOOR:
				out.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
				continue
			out.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
			max_a = maxf(max_a, a)
			alpha_sum += a
	var dest := ProjectSettings.globalize_path(OUT_DIR + out_name)
	var err := out.save_png(dest)
	if err != OK:
		push_error("could not save %s (error %d)" % [dest, err])
		return false
	print("  %s %dx%d ink-wash brush stroke (max alpha %.2f, mean %.3f, 9-slice margins %d x %d)" % [out_name, w, h, max_a, alpha_sum / float(w * h), STROKE_MARGIN_X, STROKE_MARGIN_Y])
	return true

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
	print("  %s -> %s %dx%d brush stroke (%d px, dry tail in right 8 px slice)" % [src_name, out_name, w, h, body])
	return true
