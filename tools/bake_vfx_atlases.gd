extends SceneTree
## Bakes the spell VFX alpha atlases (two-frame particle flipbooks) and the impact decal
## mark textures into assets/vfx/baked/*.png so SpellVFX loads PNGs instead of running
## per-pixel GDScript loops at game load.
##   godot --headless --path . --import
##   godot --headless --path . --script res://tools/bake_vfx_atlases.gd

const KENNEY_DIR := "res://assets/vfx/kenney/"
const OUT_DIR := "res://assets/vfx/baked/"
const KENNEY_SETS := {
	"flame": ["flame_05.png", "fire_01.png"],
	"spark": ["spark_01.png", "spark_04.png"],
	"smoke": ["smoke_04.png", "smoke_07.png"],
	"mist": ["smoke_01.png", "smoke_04.png"],
	"star": ["star_04.png", "circle_05.png"],
	"dirt": ["dirt_01.png", "dirt_02.png"],
	"spray": ["slash_02.png", "circle_05.png"],
	"drop": ["circle_05.png", "light_01.png"],
}
const PROCEDURAL_SETS := ["streak", "spark_streak"]
const MARK_SETS := [
	"mark_crack_albedo", "mark_crack_emission", "mark_crack_violet",
	"mark_scorch", "mark_frost", "mark_wet_ring",
]

var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var out_abs := ProjectSettings.globalize_path(OUT_DIR)
	if DirAccess.make_dir_recursive_absolute(out_abs) != OK:
		push_error("cannot create %s" % out_abs)
		quit(1)
		return
	for key in KENNEY_SETS:
		var pair: Array = KENNEY_SETS[key]
		var atlas := _make_atlas(KENNEY_DIR + str(pair[0]), KENNEY_DIR + str(pair[1]))
		if atlas == null:
			push_error("could not build atlas_%s from %s" % [key, str(pair)])
			failures += 1
			continue
		_save(atlas, "atlas_%s" % key)
	for key in PROCEDURAL_SETS:
		var atlas := _make_streak_atlas(key)
		_save(atlas, "atlas_%s" % key)
	_save(_make_flame_bird_atlas(), "atlas_flame_bird")
	_save(_make_crack_image(), "mark_crack_albedo")
	_save(_make_crack_emission_image(), "mark_crack_emission")
	_save(_make_crack_image(), "mark_crack_violet")
	_save(_make_scorch_image(), "mark_scorch")
	_save(_make_frost_image(), "mark_frost")
	_save(_make_wet_ring_image(), "mark_wet_ring")
	print("baked %d pngs into %s (%d failure(s))" % [KENNEY_SETS.size() + PROCEDURAL_SETS.size() + MARK_SETS.size() + 1, OUT_DIR, failures])
	quit(0 if failures == 0 else 1)


func _save(img: Image, name: String) -> void:
	var path := OUT_DIR + name + ".png"
	if img == null or img.save_png(ProjectSettings.globalize_path(path)) != OK:
		push_error("could not write %s" % path)
		failures += 1
		return
	print("wrote %s (%dx%d)" % [path, img.get_width(), img.get_height()])


# --- Kenney atlases (white keyed shape with luminance-derived alpha) --------------

func _image_of(path: String) -> Image:
	if not ResourceLoader.exists(path):
		return null
	var res = load(path)
	if not (res is Texture2D):
		return null
	var img: Image = (res as Texture2D).get_image()
	if img == null:
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	if img.get_width() > 128 or img.get_height() > 128:
		img.resize(128, 128, Image.INTERPOLATE_BILINEAR)
	_key_alpha(img)
	return img


func _key_alpha(img: Image) -> void:
	var data := img.get_data()
	var has_alpha := false
	for i in range(3, data.size(), 4):
		if data[i] < 250:
			has_alpha = true
			break
	if has_alpha:
		return
	var count := img.get_width() * img.get_height()
	for p in count:
		var o := p * 4
		var lum := maxi(data[o], maxi(data[o + 1], data[o + 2]))
		var a := clampi(int((float(lum) - 6.0) * 1.08), 0, 255)
		data[o] = 255
		data[o + 1] = 255
		data[o + 2] = 255
		data[o + 3] = a
	img.set_data(img.get_width(), img.get_height(), false, Image.FORMAT_RGBA8, data)


func _make_atlas(path_a: String, path_b: String) -> Image:
	var ia := _image_of(path_a)
	var ib := _image_of(path_b)
	if ia == null or ib == null:
		return null
	return _combine(ia, ib)


func _combine(ia: Image, ib: Image) -> Image:
	var w := maxi(ia.get_width(), 1)
	var h := maxi(ia.get_height(), 1)
	if ia.get_width() != w or ia.get_height() != h:
		ia.resize(w, h, Image.INTERPOLATE_BILINEAR)
	if ib.get_width() != w or ib.get_height() != h:
		ib.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var out := Image.create(w * 2, h, false, Image.FORMAT_RGBA8)
	out.blit_rect(ia, Rect2i(0, 0, w, h), Vector2i(0, 0))
	out.blit_rect(ib, Rect2i(0, 0, w, h), Vector2i(w, 0))
	return out


# --- stretched ember / spark streaks (hot white core, soft halo, tapered ends) -----

func _streak_frame(variant: int) -> Image:
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1, 0))
	var long_shape := variant == 0
	var base_w := 0.095 if long_shape else 0.055
	for y in size:
		var v := (float(y) + 0.5) / float(size) * 2.0 - 1.0
		var along := clampf((v + 1.0) * 0.5, 0.0, 1.0)
		var taper := pow(sin(PI * along), 0.62 if long_shape else 1.05)
		var bend := (0.09 * sin(v * 5.2 + 0.8)) if long_shape else (0.025 * sin(v * 3.1 + 0.3))
		var half_w := base_w * (0.32 + 0.68 * taper)
		for x in size:
			var u := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var d := (u - bend) / maxf(half_w, 0.01)
			var core := exp(-d * d * 3.4)
			var halo := exp(-d * d * 0.85) * 0.34
			var a := clampf((core * 0.96 + halo) * taper, 0.0, 1.0)
			if a > 0.002:
				img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return img


func _make_streak_atlas(key: String) -> Image:
	var variant := 0 if key == "streak" else 1
	var a := _streak_frame(variant)
	var b := _streak_frame(1 - variant if key == "streak" else variant)
	return _combine(a, b)


# --- Cinder Sparrow flame-bird atlas (two frames: wings up / wings down) ------------

func _make_flame_bird_atlas() -> Image:
	var size := 128
	var out := Image.create(size * 2, size, false, Image.FORMAT_RGBA8)
	for beat in 2:
		var frame := _make_bird_frame(size, beat)
		out.blit_rect(frame, Rect2i(0, 0, size, size), Vector2i(beat * size, 0))
	return out


func _make_bird_frame(size: int, beat: int) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var v_tip := 0.22 if beat == 0 else 0.62
	for y in size:
		var v := (float(y) + 0.5) / float(size)
		for x in size:
			var u := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var au := absf(u)
			var noise := _vn(u * 7.0 + float(beat) * 3.1, v * 7.0 + 4.0)
			# body, head, beak
			var f_body := 1.0 - sqrt((u / 0.115) * (u / 0.115) + ((v - 0.40) / 0.20) * ((v - 0.40) / 0.20))
			var f_head := 1.0 - sqrt((u / 0.062) * (u / 0.062) + ((v - 0.19) / 0.075) * ((v - 0.19) / 0.075))
			var f_beak := -1.0
			if v > 0.055 and v < 0.165:
				var bt := (v - 0.055) / 0.11
				var half := 0.036 * bt
				f_beak = clampf((half - au) / 0.012, -1.0, 1.0) * clampf(bt * 6.0, 0.0, 1.0)
			# wings: swept forward (raised) in frame 0, swept back (down) in frame 1
			var f_wing := -1.0
			if au > 0.10 and au < 0.94:
				var t := (au - 0.10) / 0.84
				var v_c := lerpf(0.40, v_tip, pow(t, 1.15))
				var chord_scale := 0.25 + 0.75 * sqrt(maxf(0.0, 1.0 - t * t))
				var c_lead := lerpf(0.12, 0.03, t) * chord_scale
				var c_trail := lerpf(0.15, 0.045, t) * chord_scale
				var feather := absf(sin(t * PI * 5.0))
				var trail_limit := v_c + c_trail * (0.7 + 0.6 * feather)
				var lead_limit := v_c - c_lead * (0.85 + 0.15 * sin(t * PI))
				if v >= lead_limit and v <= trail_limit:
					f_wing = clampf(minf(v - lead_limit, trail_limit - v) / 0.02, 0.0, 1.0)
			# tail fan with feather tips
			var f_tail := -1.0
			if v > 0.55 and v < 0.96:
				var tt := (v - 0.55) / 0.41
				var half_w := lerpf(0.055, 0.17, tt)
				var feather := absf(sin(u * 26.0))
				var tip_v := 0.82 + 0.13 * feather
				if v <= tip_v and au <= half_w:
					f_tail = clampf(minf(tip_v - v, half_w - au) / 0.02, 0.0, 1.0)
			var f_body_a := clampf(f_body * 6.0, 0.0, 1.0)
			var f_head_a := clampf(f_head * 8.0, 0.0, 1.0)
			var f_beak_a := clampf(f_beak, 0.0, 1.0)
			var half_mask := smoothstep(0.0, 0.35, f_wing)
			var tail_mask := smoothstep(0.0, 0.35, f_tail)
			var alpha := maxf(maxf(f_body_a, f_head_a), maxf(f_beak_a, maxf(half_mask, tail_mask)))
			if alpha <= 0.004:
				continue
			# heat: white-yellow core in head/body, orange wing interior, red-orange feather tips
			var core := 0.0
			core = maxf(core, f_body_a * 0.95)
			core = maxf(core, f_head_a)
			core = maxf(core, half_mask * 0.72)
			core = maxf(core, tail_mask * 0.6)
			var col := Color(1.0, 0.30, 0.05).lerp(Color(1.0, 0.60, 0.18), smoothstep(0.15, 0.55, core))
			col = col.lerp(Color(1.0, 0.93, 0.72), smoothstep(0.55, 0.95, core))
			var far := clampf((au - 0.32) / 0.6, 0.0, 1.0)
			col = col.lerp(Color(1.0, 0.22, 0.03), far * 0.65)
			col = col * (0.85 + 0.3 * noise)
			alpha = clampf(alpha * (0.82 + 0.18 * noise), 0.0, 1.0)
			img.set_pixel(x, y, Color(col.r, col.g, col.b, alpha))
	return img


# --- impact mark textures (moved out of spell_vfx.gd) ----------------------------

func _h2(x: float, y: float) -> float:
	var v: float = sin(x * 127.1 + y * 311.7) * 43758.5453
	return v - floorf(v)


func _vn(x: float, y: float) -> float:
	var ix: float = floorf(x)
	var iy: float = floorf(y)
	var fx: float = x - ix
	var fy: float = y - iy
	fx = fx * fx * (3.0 - 2.0 * fx)
	fy = fy * fy * (3.0 - 2.0 * fy)
	var a: float = _h2(ix, iy)
	var b: float = _h2(ix + 1.0, iy)
	var c: float = _h2(ix, iy + 1.0)
	var d: float = _h2(ix + 1.0, iy + 1.0)
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fy)


func _patch_edge(ang: float, seed_f: float, noise: float) -> float:
	return 0.68 + 0.09 * sin(ang * 3.0 + seed_f) + 0.07 * sin(ang * 5.0 - seed_f * 1.7) + 0.05 * sin(ang * 8.0 + 1.3 + seed_f) + (noise - 0.5) * 0.16


func _patch_body(edge: float, r: float, feather: float) -> float:
	var b := clampf((edge - r) / maxf(feather, 0.01), 0.0, 1.0)
	return b * b * (3.0 - 2.0 * b)


func _make_crack_image() -> Image:
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var u := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(size) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var n := _vn(u * 3.6 + 21.0, v * 3.6 + 7.0)
			var edge := _patch_edge(ang, 2.4, n)
			var body := _patch_body(edge, r, 0.3)
			var crack := pow(absf(sin(ang * 4.0 + r * 5.5 + 1.1 + 0.4 * sin(ang * 3.0))), 36.0)
			var line := crack * _patch_body(edge * 0.92, r, 0.2) * smoothstep(0.06, 0.5, r)
			var grit := 0.68 + 0.32 * _vn(u * 9.0 + 2.0, v * 9.0 + 5.0)
			var col := Color(0.045, 0.04, 0.036) * grit
			col = col.lerp(Color(0.015, 0.013, 0.012), clampf(line * 0.7, 0.0, 1.0))
			img.set_pixel(x, y, Color(col.r, col.g, col.b, clampf(body * 0.88, 0.0, 0.92)))
	return img


func _make_crack_emission_image() -> Image:
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var u := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(size) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var edge := 0.33 + 0.06 * sin(ang * 3.0 + 0.9) + 0.04 * sin(ang * 5.0 + 2.2)
			var mask := _patch_body(edge, r, 0.12) * smoothstep(0.02, 0.2, r)
			var crack := pow(absf(sin(ang * 5.0 + r * 8.0 + 0.7)), 38.0)
			var glow := clampf(crack * mask * 0.42, 0.0, 0.45)
			img.set_pixel(x, y, Color(glow, glow * 0.32, glow * 0.06, 1.0))
	return img


func _make_scorch_image() -> Image:
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var u := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(size) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var n := _vn(u * 3.2 + 11.0, v * 3.2 + 4.0)
			var edge := _patch_edge(ang, 0.7, n)
			var body := _patch_body(edge, r, 0.26)
			var mott := 0.7 + 0.3 * _vn(u * 7.0 + 3.0, v * 7.0 - 2.0)
			var crack := pow(absf(sin(ang * 5.0 + r * 4.5 + 0.6)), 30.0) * _patch_body(edge * 0.9, r, 0.2)
			var col := Color(0.015, 0.013, 0.011).lerp(Color(0.11, 0.075, 0.05), clampf(r / maxf(edge, 0.01) * 0.5 + crack * 0.35, 0.0, 1.0))
			var a := clampf(body * (0.8 + 0.14 * mott) - crack * body * 0.22, 0.0, 0.95)
			img.set_pixel(x, y, Color(col.r, col.g, col.b, a))
	return img


func _make_frost_image() -> Image:
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var u := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(size) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var n := _vn(u * 3.4 + 5.0, v * 3.4 + 13.0)
			var edge := _patch_edge(ang, 1.6, n)
			var body := _patch_body(edge, r, 0.34)
			var veins := pow(absf(sin(ang * 6.0 + r * 7.0 + 0.4 + 0.5 * sin(ang * 3.0))), 14.0)
			var crystal := veins * _patch_body(edge * 0.95, r, 0.22)
			var grain := 0.85 + 0.15 * _vn(u * 10.0 + 1.0, v * 10.0 + 8.0)
			var col := Color(0.78, 0.91, 1.0).lerp(Color(0.94, 0.99, 1.0), clampf(crystal * 0.8, 0.0, 1.0))
			var a := clampf(body * (0.5 + 0.34 * crystal) * grain, 0.0, 0.85)
			img.set_pixel(x, y, Color(col.r, col.g, col.b, a))
	return img


func _make_wet_ring_image() -> Image:
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var u := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(size) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var ring1 := exp(-pow((r - 0.72) / 0.06, 2.0))
			var ring2 := exp(-pow((r - 0.45) / 0.045, 2.0)) * 0.55
			var fill := clampf((0.92 - r) / 0.08, 0.0, 1.0) * 0.45
			var waves := 0.85 + 0.15 * sin(ang * 7.0 + r * 8.0)
			var a := clampf(ring1 * 0.9 + ring2 + fill, 0.0, 1.0) * waves
			var sheen := clampf(ring1 * 1.1 + ring2 * 0.8, 0.0, 1.0)
			var col := Color(0.16, 0.34, 0.4, a * 0.82).lerp(Color(0.78, 0.96, 1.0, a * 0.8), sheen)
			img.set_pixel(x, y, col)
	return img
