extends SceneTree
## Bakes the dress textures that WeaponDress and ItemArt used to build pixel by pixel at
## first use, into small PNG files under assets/items/baked/ plus meta.json (linear means).
## Run once in a windowless shell:
##   godot --headless --path . --script res://tools/bake_dress_textures.gd
## Outputs (assets/items/baked/):
##   metal_detail.png          256x256  shared grey metal detail from rusty_metal_02 (or fine noise)
##   noise_metal.png/.normal   128x128  noise fallback for the metal detail and its normal map
##   steel_marks.png/.normal   128x128  subtle steel hammer/fold marks (detail albedo + normal)
##   rust_albedo.png           512x512  greyscale rusty_metal_02 albedo (own bronze/iron tint base)
##   fine_noise.png            128x128  fine grey noise fallback
##   disc_lum.png              256x256  luminance-only grain for the temple dais bronze disc
##   stone_tablet_grey.png     512x512  desaturated pale grey carved stone albedo for note tablets
##   meta.json                          linear means used by the tint maths

const OUT_DIR := "res://assets/items/baked/"
const RUST_ROOT := "res://assets/polyhaven/textures/rusty_metal_02/rusty_metal_02_%s_1k.%s"
const GREY_SIZE := 256
const METAL_DETAIL_LEVEL := 0.9
const METAL_DETAIL_MIX := 0.22

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("bake_dress_textures timed out")
		quit(1)
	)

func _run() -> void:
	var dir := ProjectSettings.globalize_path(OUT_DIR)
	DirAccess.make_dir_recursive_absolute(dir)
	var meta: Dictionary = {}
	# --- shared grey metal detail (scan when present, else fine noise)
	var detail := _metal_detail()
	_save(OUT_DIR + "metal_detail.png", detail["img"] as Image)
	meta["metal_detail_mean"] = float(detail["mean"])
	var noise := _noise_metal()
	_save(OUT_DIR + "noise_metal.png", noise["albedo"] as Image)
	_save(OUT_DIR + "noise_metal_normal.png", noise["normal"] as Image)
	meta["noise_metal_mean"] = float(noise["mean"])
	# --- steel hammer/fold marks
	var marks := _steel_marks()
	_save(OUT_DIR + "steel_marks.png", marks["albedo"] as Image)
	_save(OUT_DIR + "steel_marks_normal.png", marks["normal"] as Image)
	# --- greyscale rust scan albedo for own bronze/iron
	var rust := _rust_albedo()
	if not (rust as Dictionary).is_empty():
		_save(OUT_DIR + "rust_albedo.png", rust["img"] as Image)
		meta["rust_albedo_mean"] = float(rust["mean"])
	_save(OUT_DIR + "fine_noise.png", _fine_noise())
	var disc_lum := _disc_lum()
	if disc_lum != null:
		_save(OUT_DIR + "disc_lum.png", disc_lum)
	var tablet_grey := _tablet_grey()
	if tablet_grey != null:
		_save(OUT_DIR + "stone_tablet_grey.png", tablet_grey)
	var f := FileAccess.open(OUT_DIR + "meta.json", FileAccess.WRITE)
	if f == null:
		push_error("bake_dress_textures: cannot write meta.json")
		quit(1)
		return
	f.store_string(JSON.stringify(meta, "  ") + "\n")
	f.close()
	print("bake_dress_textures: wrote %s %s" % [OUT_DIR, str(meta)])
	quit(0)

func _save(path: String, img: Image) -> void:
	if img == null:
		push_error("bake_dress_textures: nothing to save for %s" % path)
		quit(1)
		return
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGB8)
	var err := img.save_png(path)
	if err != OK:
		push_error("bake_dress_textures: save_png failed for %s (%d)" % [path, err])
		quit(1)

## Subtle desaturated grey metal detail built from the Poly Haven rusty_metal_02 scan (or fine
## seamless noise when the scan is not downloaded). Returns {"img": Image, "mean": linear mean}.
func _metal_detail() -> Dictionary:
	var diff: Texture2D = null
	var diff_path := RUST_ROOT % ["diff", "jpg"]
	if ResourceLoader.exists(diff_path):
		diff = load(diff_path) as Texture2D
	if diff != null:
		var img := diff.get_image()
		if img != null and not img.is_empty():
			if img.is_compressed():
				img.decompress()
			var w := img.get_width()
			var h := img.get_height()
			if w > GREY_SIZE or h > GREY_SIZE:
				var k := float(GREY_SIZE) / float(maxi(w, h))
				w = maxi(1, int(w * k))
				h = maxi(1, int(h * k))
				img.resize(w, h, Image.INTERPOLATE_BILINEAR)
			var sum := 0.0
			for y in range(h):
				for x in range(w):
					sum += _luma(img.get_pixel(x, y).srgb_to_linear())
			var m := sum / float(w * h)
			var data := PackedByteArray()
			data.resize(w * h * 3)
			var mean_sum := 0.0
			var idx := 0
			for y in range(h):
				for x in range(w):
					var l := _luma(img.get_pixel(x, y).srgb_to_linear())
					var rel := l / maxf(m, 0.0001)
					var v := clampf(METAL_DETAIL_LEVEL * (1.0 + (rel - 1.0) * METAL_DETAIL_MIX), 0.0, 1.0)
					mean_sum += v
					var b := clampi(roundi(_to_srgb(v) * 255.0), 0, 255)
					data[idx] = b
					data[idx + 1] = b
					data[idx + 2] = b
					idx += 3
			var out := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, data)
			return {"img": out, "mean": mean_sum / float(w * h)}
	var noise := _noise_metal()
	return {"img": noise["albedo"], "mean": noise["mean"]}

## Fine seamless metal grain used when the Poly Haven scan is not downloaded: 10 % contrast
## around METAL_DETAIL_LEVEL in linear, with a gentle normal map.
func _noise_metal() -> Dictionary:
	const SIZE := 128
	var noise := FastNoiseLite.new()
	noise.seed = 9102
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 2.6
	noise.fractal_octaves = 3
	noise.fractal_gain = 0.5
	var heights := PackedFloat32Array()
	heights.resize(SIZE * SIZE)
	var data := PackedByteArray()
	data.resize(SIZE * SIZE * 3)
	var mean_sum := 0.0
	var torus_r := 0.42
	for y in range(SIZE):
		var v := float(y) / SIZE * TAU
		var cv := cos(v)
		var sv := sin(v)
		for x in range(SIZE):
			var u := float(x) / SIZE * TAU
			var f_rad := 1.0 + torus_r * cv
			var hval := clampf(noise.get_noise_3d(f_rad * cos(u), f_rad * sin(u), torus_r * sv) * 0.5 + 0.5, 0.0, 1.0)
			var i := y * SIZE + x
			heights[i] = hval
			var lin := clampf(METAL_DETAIL_LEVEL * (0.95 + 0.10 * hval), 0.0, 1.0)
			mean_sum += lin
			var b := clampi(roundi(_to_srgb(lin) * 255.0), 0, 255)
			data[i * 3] = b
			data[i * 3 + 1] = b
			data[i * 3 + 2] = b
	var albedo_img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGB8, data)
	return {
		"albedo": albedo_img,
		"normal": _height_normal(heights, SIZE, 1.5),
		"mean": mean_sum / float(SIZE * SIZE),
	}

## Very subtle steel hammer/fold marks: an anisotropic seamless noise height (folds stretched
## along the blade, small round dents from hammer blows), used as a detail albedo (3-7 % shading)
## and a low-strength detail normal.
func _steel_marks() -> Dictionary:
	const SIZE := 128
	var folds := FastNoiseLite.new()
	folds.seed = 4211
	folds.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	folds.frequency = 1.0
	folds.fractal_octaves = 2
	folds.fractal_gain = 0.45
	var dents := FastNoiseLite.new()
	dents.seed = 7331
	dents.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	dents.frequency = 1.0
	dents.fractal_octaves = 1
	var heights := PackedFloat32Array()
	heights.resize(SIZE * SIZE)
	var data := PackedByteArray()
	data.resize(SIZE * SIZE * 3)
	var torus_r := 0.42
	for y in range(SIZE):
		var v := float(y) / SIZE * TAU
		var cv := cos(v)
		var sv := sin(v)
		for x in range(SIZE):
			var u := float(x) / SIZE * TAU
			var fu := 3.0 * u
			var f_rad := 1.0 + torus_r * cv
			var fold := folds.get_noise_3d(f_rad * cos(fu), f_rad * sin(fu), torus_r * sv) * 0.5 + 0.5
			var dent := dents.get_noise_3d(f_rad * cos(u), f_rad * sin(u), torus_r * sv) * 0.5 + 0.5
			var hval := clampf(0.65 * fold + 0.35 * dent, 0.0, 1.0)
			var i := y * SIZE + x
			heights[i] = hval
			var g := 0.93 + 0.07 * hval
			var b := clampi(roundi(g * 255.0), 0, 255)
			data[i * 3] = b
			data[i * 3 + 1] = b
			data[i * 3 + 2] = b
	var albedo_img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGB8, data)
	return {
		"albedo": albedo_img,
		"normal": _height_normal(heights, SIZE, 1.1),
	}

func _height_normal(heights: PackedFloat32Array, size: int, strength: float) -> Image:
	var normal_data := PackedByteArray()
	normal_data.resize(size * size * 3)
	for y in range(size):
		var yu := (y + size - 1) % size
		var yd := (y + 1) % size
		for x in range(size):
			var xl := (x + size - 1) % size
			var xr := (x + 1) % size
			var dx := heights[y * size + xr] - heights[y * size + xl]
			var dy := heights[yd * size + x] - heights[yu * size + x]
			var n := Vector3(-dx * strength, -dy * strength, 1.0).normalized()
			var i := (y * size + x) * 3
			normal_data[i] = clampi(roundi((n.x * 0.5 + 0.5) * 255.0), 0, 255)
			normal_data[i + 1] = clampi(roundi((n.y * 0.5 + 0.5) * 255.0), 0, 255)
			normal_data[i + 2] = clampi(roundi((n.z * 0.5 + 0.5) * 255.0), 0, 255)
	return Image.create_from_data(size, size, false, Image.FORMAT_RGB8, normal_data)

## Desaturated greyscale copy of the rust scan albedo plus its linear mean luminance, so the
## tint's mean colour is kept when multiplied in. Returns {} when the scan is not downloaded.
func _rust_albedo() -> Dictionary:
	var path := RUST_ROOT % ["diff", "jpg"]
	if not ResourceLoader.exists(path):
		return {}
	var tex := load(path) as Texture2D
	if tex == null:
		return {}
	var img := tex.get_image()
	if img == null or img.is_empty():
		return {}
	if img.is_compressed():
		img.decompress()
	var w := img.get_width()
	var h := img.get_height()
	if w > 512 or h > 512:
		var k := 512.0 / float(maxi(w, h))
		w = maxi(1, int(w * k))
		h = maxi(1, int(h * k))
		img.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var data := PackedByteArray()
	data.resize(w * h * 3)
	var sum := 0.0
	var idx := 0
	for y in h:
		for x in w:
			var c := img.get_pixel(x, y).srgb_to_linear()
			var l := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
			sum += l
			var b := clampi(roundi(_to_srgb(l) * 255.0), 0, 255)
			data[idx] = b
			data[idx + 1] = b
			data[idx + 2] = b
			idx += 3
	var out := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, data)
	return {"img": out, "mean": sum / float(w * h)}

## Fine grey noise (mean 0.5) used when the rusty_metal_02 scan is not fetched.
func _fine_noise() -> Image:
	const N := 128
	var noise := FastNoiseLite.new()
	noise.seed = 4107
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.14
	noise.fractal_octaves = 3
	noise.fractal_gain = 0.55
	var img := Image.create(N, N, false, Image.FORMAT_RGB8)
	for y in N:
		for x in N:
			var v := clampf(0.5 + noise.get_noise_2d(float(x), float(y)) * 0.22, 0.2, 0.8)
			img.set_pixel(x, y, Color(v, v, v))
	return img

## Grayscale grain for the temple dais bronze disc (SectTemple._make_bronze_disc_material):
## the per-pixel luminance of the rusty_metal_02 diffuse scan around a neutral mean,
## resized to 256x256, so no orange/red hue reaches the disc's albedo. Deterministic.
func _disc_lum() -> Image:
	var diff_path := RUST_ROOT % ["diff", "jpg"]
	if not ResourceLoader.exists(diff_path):
		return null
	var tex := load(diff_path) as Texture2D
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGB8)
	img.resize(256, 256, Image.INTERPOLATE_BILINEAR)
	var w := img.get_width()
	var h := img.get_height()
	var lum := PackedFloat32Array()
	lum.resize(w * h)
	var mean := 0.0
	for y in h:
		for x in w:
			var c := img.get_pixel(x, y)
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			lum[y * w + x] = l
			mean += l
	mean /= float(w * h)
	for y in h:
		for x in w:
			var l := lum[y * w + x]
			var v := clampf(0.88 + (l - mean) * 1.6, 0.40, 1.0)
			img.set_pixel(x, y, Color(v, v, v))
	return img

const ROCK_ROOT := "res://assets/polyhaven/textures/rock_08/rock_08_%s_1k.%s"

## Desaturated pale grey engraved stone from the CC0 rock_08 carved_stone albedo (same scan the
## ruins' stone_carved material uses): luminance only, lifted into the pale granite range so
## the tablet icons stay grey even under the warm icon lights. Null if the scan is missing.
func _tablet_grey() -> Image:
	var diff_path := ROCK_ROOT % ["diff", "jpg"]
	if not ResourceLoader.exists(diff_path):
		return null
	var tex := load(diff_path) as Texture2D
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGB8)
	if img.get_width() > 512 or img.get_height() > 512:
		var k := 512.0 / float(maxi(img.get_width(), img.get_height()))
		img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)), Image.INTERPOLATE_BILINEAR)
	var w := img.get_width()
	var h := img.get_height()
	for y in h:
		for x in w:
			var c := img.get_pixel(x, y)
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			var v := clampf(0.38 + 0.56 * l, 0.0, 1.0)
			img.set_pixel(x, y, Color(v, v, v))
	return img

func _to_srgb(v: float) -> float:
	if v <= 0.0:
		return 0.0
	if v <= 0.0031308:
		return v * 12.92
	return 1.055 * pow(v, 1.0 / 2.4) - 0.055

func _luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
