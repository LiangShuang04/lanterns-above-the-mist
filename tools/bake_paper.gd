extends SceneTree
## Bakes the aged paper textures for the note models from the CC0 ambientCG scans
## (Paper003 colour mottling, Paper001 fibre colour/normal) in ./paper_src/.
## Run once (headless, no renderer needed):
##   godot --headless --path . --script res://tools/bake_paper.gd
## Outputs (both 512 px, committed):
##   assets/items/paper/paper_aged_albedo.png   aged tan paper, mottling + fibre
##   assets/items/paper/paper_fibre_normal.png  Paper001 fibre normal (GL)
## Sources: ambientCG Paper001, Paper003 (CC0).

const SRC_MOTTLE := "res://paper_src/Paper003_1K-JPG_Color.jpg"
const SRC_FIBRE_COLOR := "res://paper_src/Paper001_1K-JPG_Color.jpg"
const SRC_FIBRE_NORMAL := "res://paper_src/Paper001_1K-JPG_NormalGL.jpg"
const OUT_DIR := "res://assets/items/paper/"
const OUT_ALBEDO := "paper_aged_albedo.png"
const OUT_NORMAL := "paper_fibre_normal.png"
const SIZE := 512
## Aged tan (sRGB, mean of the baked albedo before the scan variation).
const TAN := Color(0.69, 0.565, 0.385)
const MOTTLE_GAIN := 8.0
const FIBRE_GAIN := 5.0
const MIN_V := 0.50
const MAX_V := 1.45

func _initialize() -> void:
	var ok := _run()
	quit(0 if ok else 1)

func _load(path: String) -> Image:
	var abs_path := ProjectSettings.globalize_path(path)
	var img := Image.new()
	var err := img.load(abs_path)
	if err != OK or img.is_empty():
		push_error("bake_paper: cannot load %s (%s)" % [abs_path, error_string(err)])
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGB8)
	if img.get_width() != SIZE or img.get_height() != SIZE:
		img.resize(SIZE, SIZE, Image.INTERPOLATE_LANCZOS)
	return img

func _luma_stats(img: Image) -> Array:
	var sum := 0.0
	var sum2 := 0.0
	var n := img.get_width() * img.get_height()
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			sum += l
			sum2 += l * l
	var mean := sum / float(n)
	var variance := maxf(0.0, sum2 / float(n) - mean * mean)
	return [mean, sqrt(variance)]

func _run() -> bool:
	var mottle := _load(SRC_MOTTLE)
	var fibre := _load(SRC_FIBRE_COLOR)
	var normal := _load(SRC_FIBRE_NORMAL)
	if mottle == null or fibre == null or normal == null:
		return false
	var m_stats := _luma_stats(mottle)
	var f_stats := _luma_stats(fibre)
	var m_mean: float = m_stats[0]
	var f_mean: float = f_stats[0]
	print("bake_paper: source Paper003 mottle luma mean=%.3f std=%.3f" % [m_mean, m_stats[1]])
	print("bake_paper: source Paper001 fibre  luma mean=%.3f std=%.3f" % [f_mean, f_stats[1]])
	var t_lin := TAN.srgb_to_linear()
	var out := Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)
	var lo := 1e9
	var hi := -1e9
	var sum := 0.0
	var sum2 := 0.0
	var n := SIZE * SIZE
	for y in SIZE:
		for x in SIZE:
			var mc := mottle.get_pixel(x, y)
			var fc := fibre.get_pixel(x, y)
			var ml := (mc.r * 0.2126 + mc.g * 0.7152 + mc.b * 0.0722) / maxf(m_mean, 0.001)
			var fl := (fc.r * 0.2126 + fc.g * 0.7152 + fc.b * 0.0722) / maxf(f_mean, 0.001)
			var km := 1.0 + (ml - 1.0) * MOTTLE_GAIN
			var kf := 1.0 + (fl - 1.0) * FIBRE_GAIN
			var v := clampf(km * kf, MIN_V, MAX_V)
			var lin := Color(t_lin.r * v, t_lin.g * v, t_lin.b * v * (1.0 + (v - 1.0) * 0.25))
			var c := lin.linear_to_srgb()
			c.r = clampf(c.r, 0.0, 1.0)
			c.g = clampf(c.g, 0.0, 1.0)
			c.b = clampf(c.b, 0.0, 1.0)
			out.set_pixel(x, y, Color(c.r, c.g, c.b))
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			lo = minf(lo, l)
			hi = maxf(hi, l)
			sum += l
			sum2 += l * l
	var mean := sum / float(n)
	var std := sqrt(maxf(0.0, sum2 / float(n) - mean * mean))
	var out_dir := ProjectSettings.globalize_path(OUT_DIR)
	var mk := DirAccess.make_dir_recursive_absolute(out_dir)
	if mk != OK and mk != ERR_ALREADY_EXISTS:
		push_error("bake_paper: cannot create %s (%s)" % [out_dir, error_string(mk)])
		return false
	var err := out.save_png(out_dir.path_join(OUT_ALBEDO))
	if err != OK:
		push_error("bake_paper: cannot save albedo (%s)" % error_string(err))
		return false
	var nerr := normal.save_png(out_dir.path_join(OUT_NORMAL))
	if nerr != OK:
		push_error("bake_paper: cannot save normal (%s)" % error_string(nerr))
		return false
	print("bake_paper: albedo %dx%d luma mean=%.3f std=%.3f min=%.3f max=%.3f" % [SIZE, SIZE, mean, std, lo, hi])
	print("bake_paper: wrote %s%s (%d bytes), %s%s (%d bytes)" % [OUT_DIR, OUT_ALBEDO, FileAccess.get_file_as_bytes(ProjectSettings.globalize_path(OUT_DIR + OUT_ALBEDO)).size(), OUT_DIR, OUT_NORMAL, FileAccess.get_file_as_bytes(ProjectSettings.globalize_path(OUT_DIR + OUT_NORMAL)).size()])
	return true
