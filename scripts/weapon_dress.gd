class_name WeaponDress
extends RefCounted
## Textured surfaces for weapon models (assets/models/weapon_*.glb).
##
## Usage (one line after a weapon scene is instanced, filled or rebuilt):
##   WeaponDress.dress_weapon(root)
##
## Picks the surface by its material name prefix, all through the shared Materials library:
##   steel*                    -> Materials "iron" light/normal maps, retinted to the surface's
##                                own grey colour with a subtle desaturated grey detail (no
##                                rust hue, no >1 albedo gain), a brighter ground-edge rim and
##                                very subtle hammer/fold marks from a noise detail layer
##   bronze* / gold*           -> Materials "bronze" light/normal maps, retinted to the surface's
##                                own dark aged brown-gold colour + subtle grey detail
##   jade*                     -> Materials "jade"
##   lacquer*                  -> Materials "wood"
##   silk*                     -> by the rest of the name: leather -> "leather", cord / charred
##                                / oilcloth -> "cloth", anything else (silk tassels) -> "silk"
##   spirit*                   -> a cached copy of its own material, emission kept
##
## Every surface's own albedo colour is kept as the tint (mean colour preserved in linear
## space). Weapon-sized detail tiles: 0.4 m for metals (smooth worn metal, not speckled), 0.12 m
## for wood, jade and cloth/leather/silk. Materials are cached and shared: two copies of a
## weapon get the same material instances. Calling dress_weapon twice changes nothing (the
## dressed material carries the META mark and is skipped). Reads mesh materials, surface
## overrides and material_override; the mesh resource is never mutated (surface overrides are
## written instead).

const META := "weapon_dressed"
const DETAIL_TILE_M := 0.12
const METAL_TILE_M := 0.4
const METAL_KINDS := {"steel": "iron", "bronze": "bronze", "gold": "bronze"}
const METAL_NORMAL_SCALE := 0.25
const METAL_DETAIL_LEVEL := 0.9
const METAL_DETAIL_MIX := 0.22
const RUST_ROOT := "res://assets/polyhaven/textures/rusty_metal_02/rusty_metal_02_%s_1k.%s"
const GREY_SIZE := 256
const STEEL_RIM := 0.25
const STEEL_RIM_TINT := 0.3

static var _cache: Dictionary = {}
static var _steel_ready := false
static var _steel_marks_cache: Dictionary = {}
static var _metal_ready := false
static var _metal_detail_cache: Dictionary = {}

## Dresses every MeshInstance3D under root (and root itself when it is one). Unknown material
## prefixes are left untouched.
static func dress_weapon(root: Node3D) -> void:
	if root == null:
		return
	var meshes: Array[MeshInstance3D] = []
	if root is MeshInstance3D:
		meshes.append(root as MeshInstance3D)
	for raw in root.find_children("*", "MeshInstance3D", true, false):
		meshes.append(raw as MeshInstance3D)
	for mi in meshes:
		_dress_mesh(mi)

## The material a surface name resolves to, or null when it is untouched (already dressed or
## not a weapon surface).
static func _dressed_for(src: Material) -> Material:
	if src == null or src.has_meta(META):
		return null
	var surface_name := str(src.resource_name).strip_edges()
	if surface_name == "":
		return null
	var lower := surface_name.to_lower()
	var cut := lower.find("_")
	var prefix := lower if cut < 0 else lower.substr(0, cut)
	var rest := "" if cut < 0 else lower.substr(cut + 1)
	var tint := Color(1, 1, 1)
	var rough := -1.0
	var metal := -1.0
	var has_rim := false
	var rim := 0.0
	var rim_tint := 0.5
	if src is BaseMaterial3D:
		var bm := src as BaseMaterial3D
		tint = bm.albedo_color
		rough = bm.roughness
		metal = bm.metallic
		has_rim = bm.rim_enabled
		rim = bm.rim
		rim_tint = bm.rim_tint
	var is_metal := METAL_KINDS.has(prefix)
	if not is_metal and not (prefix in ["jade", "lacquer", "silk", "spirit"]):
		return null
	if is_metal:
		var kind_metal := str(METAL_KINDS[prefix])
		var r := clampf(rough, 0.2, 0.7) if rough >= 0.0 else 0.45
		var m := clampf(metal, 0.5, 1.0) if metal >= 0.0 else 0.9
		var key_metal := "metal|%s|%s|%.4f,%.4f,%.4f,%.4f|%.3f|%.3f|%s|%.3f|%.3f" % [
			prefix, surface_name, tint.r, tint.g, tint.b, tint.a, r, m, has_rim, rim, rim_tint]
		var mat_metal := _cache.get(key_metal) as BaseMaterial3D
		if mat_metal == null:
			mat_metal = _make_metal(prefix, kind_metal, tint, r, m, has_rim, rim, rim_tint)
			if mat_metal != null:
				_stamp(mat_metal, surface_name, prefix)
				_cache[key_metal] = mat_metal
		return mat_metal
	var kind := ""
	match prefix:
		"jade":
			kind = "jade"
		"lacquer":
			kind = "wood"
		"silk":
			kind = _silk_kind(rest)
		_:
			kind = "spirit"
	var key := "%s|%s|%s|%.4f,%.4f,%.4f,%.4f|%s|%.3f|%.3f" % [
		prefix, kind, surface_name, tint.r, tint.g, tint.b, tint.a, has_rim, rim, rim_tint]
	var mat := _cache.get(key) as BaseMaterial3D
	if mat == null:
		if prefix == "spirit":
			mat = _make_spirit(src)
		else:
			mat = _make_detail(kind, tint, has_rim, rim, rim_tint, DETAIL_TILE_M)
		if mat != null:
			_stamp(mat, surface_name, prefix)
			_cache[key] = mat
	return mat

static func _dress_mesh(mi: MeshInstance3D) -> void:
	if mi.mesh == null:
		return
	if mi.material_override != null:
		var src := mi.material_override
		if src.has_meta(META):
			return
		var dressed := _dressed_for(src)
		if dressed != null:
			mi.material_override = dressed
		return
	for i in range(mi.mesh.get_surface_count()):
		var src := mi.get_active_material(i)
		if src == null or src.has_meta(META):
			continue
		var dressed := _dressed_for(src)
		if dressed != null:
			mi.set_surface_override_material(i, dressed)

static func _stamp(mat: BaseMaterial3D, surface_name: String, prefix: String) -> void:
	if mat == null:
		return
	mat.resource_name = surface_name
	mat.set_meta(META, prefix)

static func _silk_kind(rest: String) -> String:
	if rest.find("leather") >= 0:
		return "leather"
	if rest.find("cord") >= 0 or rest.find("charred") >= 0 or rest.find("oilcloth") >= 0:
		return "cloth"
	return "silk"

## A Materials library material for the weapon, copied once into our cache so stamping its
## meta/resource_name never mutates the shared library instance. `tile_target` is the effective
## pattern repeat in metres. Its rim (held highlight) follows the source when present.
static func _make_detail(kind: String, tint: Color, has_rim: bool, rim: float, rim_tint: float, tile_target: float) -> BaseMaterial3D:
	var tile := 0.5
	if Materials.KINDS.has(kind):
		tile = float((Materials.KINDS[kind] as Dictionary).get("tile", 0.5))
	var scale := tile / maxf(tile_target, 0.01)
	var base := Materials.get_material(kind, tint, false, scale) as BaseMaterial3D
	if base == null:
		return null
	var mat := base.duplicate() as BaseMaterial3D
	if mat == null:
		return null
	# ORMMaterial3D.duplicate() resets the scalar roughness/metallic to 1/0; copy the PBR
	# scalars back so the copy matches the library material.
	mat.roughness = base.roughness
	mat.metallic = base.metallic
	mat.metallic_specular = base.metallic_specular
	if has_rim:
		mat.rim_enabled = true
		mat.rim = rim
		mat.rim_tint = rim_tint
	return mat

## A metal surface (steel -> Materials iron, bronze/gold -> Materials bronze).
## Uses the Materials normal map (low strength) and authored roughness/metallic, but replaces
## the albedo with a subtle desaturated grey detail of the same scan normalised to the undressed
## surface's own colour: mean linear albedo == tint, albedo_color <= 1, no rust hue or HDR gain.
## Steel gets the brighter ground-edge rim and faint hammer/fold marks; bronze/gold stay plain
## aged metal. The shared Materials instance is never mutated (we copy it).
static func _make_metal(prefix: String, kind: String, tint: Color, rough: float, metal: float, has_rim: bool, rim: float, rim_tint: float) -> BaseMaterial3D:
	var tile := 0.5
	if Materials.KINDS.has(kind):
		tile = float((Materials.KINDS[kind] as Dictionary).get("tile", 0.5))
	var scale := tile / maxf(METAL_TILE_M, 0.01)
	var base := Materials.get_material(kind, Color(1, 1, 1), false, scale) as BaseMaterial3D
	if base == null:
		return null
	# Build a StandardMaterial3D (same class as the undressed glb surfaces) from the Materials
	# metal's maps/settings, instead of keeping its ORMMaterial3D: ORM's scalar roughness /
	# metallic semantics (and duplicate()) do not match the flat StandardMaterial3D look, and
	# the rendered colour must stay within ~15 % of the undressed part.
	var mat := StandardMaterial3D.new()
	mat.roughness = rough
	mat.metallic = metal
	mat.metallic_specular = base.metallic_specular
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = false
	mat.uv1_triplanar_sharpness = base.uv1_triplanar_sharpness
	mat.uv1_scale = base.uv1_scale
	mat.texture_filter = base.texture_filter
	var detail := _metal_detail()
	mat.albedo_texture = detail["tex"] as Texture2D
	var tint_lin := tint.srgb_to_linear()
	var denom := maxf(float(detail["mean"]), 0.05)
	mat.albedo_color = Color(
		clampf(_to_srgb(tint_lin.r / denom), 0.0, 1.0),
		clampf(_to_srgb(tint_lin.g / denom), 0.0, 1.0),
		clampf(_to_srgb(tint_lin.b / denom), 0.0, 1.0),
		1.0)
	var normal_tex: Texture2D = base.normal_texture
	if normal_tex == null:
		normal_tex = detail.get("normal") as Texture2D
	if normal_tex != null:
		mat.normal_enabled = true
		mat.normal_texture = normal_tex
		mat.normal_scale = METAL_NORMAL_SCALE
	mat.detail_enabled = false
	if has_rim:
		mat.rim_enabled = true
		mat.rim = rim
		mat.rim_tint = rim_tint
	elif prefix == "steel":
		mat.rim_enabled = true
		mat.rim = STEEL_RIM
		mat.rim_tint = STEEL_RIM_TINT
	if prefix == "steel":
		var marks := _steel_marks()
		mat.detail_enabled = true
		mat.detail_albedo = marks["albedo"] as Texture2D
		mat.detail_normal = marks["normal"] as Texture2D
		mat.detail_blend_mode = BaseMaterial3D.BLEND_MODE_MUL
		mat.detail_uv_layer = BaseMaterial3D.DETAIL_UV_1
	return mat

## Subtle desaturated grey metal detail built from the Poly Haven rusty_metal_02 scan (or fine
## seamless noise when the scan is not downloaded). Contrast is kept at METAL_DETAIL_MIX (22 %)
## around a bright grey base (METAL_DETAIL_LEVEL in linear), so albedo_color never has to go
## above 1. Returns {"tex": Texture2D, "mean": linear mean, "normal": Texture2D fallback}.
static func _metal_detail() -> Dictionary:
	if _metal_ready:
		return _metal_detail_cache
	_metal_ready = true
	var tex: ImageTexture = null
	var mean_v := METAL_DETAIL_LEVEL
	var fallback_normal: ImageTexture = null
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
			out.generate_mipmaps()
			tex = ImageTexture.create_from_image(out)
			mean_v = mean_sum / float(w * h)
	if tex == null:
		var noise := _noise_metal()
		tex = noise["albedo"] as ImageTexture
		mean_v = float(noise["mean"])
		fallback_normal = noise["normal"] as ImageTexture
	_metal_detail_cache = {"tex": tex, "mean": mean_v, "normal": fallback_normal}
	return _metal_detail_cache

## Fine seamless metal grain used when the Poly Haven scan is not downloaded: 10 % contrast
## around METAL_DETAIL_LEVEL in linear, with a gentle normal map.
static func _noise_metal() -> Dictionary:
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
	albedo_img.generate_mipmaps()
	var normal_data := PackedByteArray()
	normal_data.resize(SIZE * SIZE * 3)
	var strength := 1.5
	for y in range(SIZE):
		var yu := (y + SIZE - 1) % SIZE
		var yd := (y + 1) % SIZE
		for x in range(SIZE):
			var xl := (x + SIZE - 1) % SIZE
			var xr := (x + 1) % SIZE
			var dx := heights[y * SIZE + xr] - heights[y * SIZE + xl]
			var dy := heights[yd * SIZE + x] - heights[yu * SIZE + x]
			var n := Vector3(-dx * strength, -dy * strength, 1.0).normalized()
			var i := (y * SIZE + x) * 3
			normal_data[i] = clampi(roundi((n.x * 0.5 + 0.5) * 255.0), 0, 255)
			normal_data[i + 1] = clampi(roundi((n.y * 0.5 + 0.5) * 255.0), 0, 255)
			normal_data[i + 2] = clampi(roundi((n.z * 0.5 + 0.5) * 255.0), 0, 255)
	var normal_img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGB8, normal_data)
	normal_img.generate_mipmaps()
	return {
		"albedo": ImageTexture.create_from_image(albedo_img),
		"normal": ImageTexture.create_from_image(normal_img),
		"mean": mean_sum / float(SIZE * SIZE),
	}

## Very subtle steel hammer/fold marks: an anisotropic seamless noise height (folds stretched
## along the blade, small round dents from hammer blows), used as a detail albedo (3-7% shading)
## and a low-strength detail normal. Cached once for all steel surfaces.
static func _steel_marks() -> Dictionary:
	if _steel_ready:
		return _steel_marks_cache
	_steel_ready = true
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
			# folds: u runs three times per tile, v once -> elongated along Y, seamless.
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
	albedo_img.generate_mipmaps()
	var normal_data := PackedByteArray()
	normal_data.resize(SIZE * SIZE * 3)
	var strength := 1.1
	for y in range(SIZE):
		var yu := (y + SIZE - 1) % SIZE
		var yd := (y + 1) % SIZE
		for x in range(SIZE):
			var xl := (x + SIZE - 1) % SIZE
			var xr := (x + 1) % SIZE
			var dx := heights[y * SIZE + xr] - heights[y * SIZE + xl]
			var dy := heights[yd * SIZE + x] - heights[yu * SIZE + x]
			var n := Vector3(-dx * strength, -dy * strength, 1.0).normalized()
			var i := (y * SIZE + x) * 3
			normal_data[i] = clampi(roundi((n.x * 0.5 + 0.5) * 255.0), 0, 255)
			normal_data[i + 1] = clampi(roundi((n.y * 0.5 + 0.5) * 255.0), 0, 255)
			normal_data[i + 2] = clampi(roundi((n.z * 0.5 + 0.5) * 255.0), 0, 255)
	var normal_img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGB8, normal_data)
	normal_img.generate_mipmaps()
	_steel_marks_cache = {
		"albedo": ImageTexture.create_from_image(albedo_img),
		"normal": ImageTexture.create_from_image(normal_img),
	}
	return _steel_marks_cache

## A copy of the weapon's own spirit material (emission, roughness, texture all kept), cached
## so every copy of the weapon shares the one instance.
static func _make_spirit(src: Material) -> BaseMaterial3D:
	if not (src is BaseMaterial3D):
		return null
	return (src as BaseMaterial3D).duplicate() as BaseMaterial3D

static func _to_srgb(v: float) -> float:
	if v <= 0.0:
		return 0.0
	if v <= 0.0031308:
		return v * 12.92
	return 1.055 * pow(v, 1.0 / 2.4) - 0.055

static func _luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
