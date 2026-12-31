extends SceneTree
## Tests for tools/hero/bake_normal.gd (story 004d-hero-normal).
## Synthetic fixtures with known answers: cube and sphere-cap self-bakes must be flat
## (128,128,255); a plane+pyramid fixture has an analytically known slope normal; a
## shifted sphere-cap fixture checks sensitivity and island-edge dilation. Runs in-process
## (no subprocesses). Writes only under user://. Skips the real hero_src bake when
## hero_src/low_uv.glb is absent.

const TOOL_PATH := "res://tools/hero/bake_normal.gd"
const FLAT := Color(128.0 / 255.0, 128.0 / 255.0, 1.0, 1.0)
const TRIS_PER_CELL := 1500

var failures := 0
var tool: GDScript

func _initialize() -> void:
	call_deferred("_run")
	create_timer(900.0).timeout.connect(func():
		push_error("test_hero_normal timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _run() -> void:
	tool = load(TOOL_PATH)
	check(tool != null, "bake_normal.gd loads")
	if tool == null:
		_finish()
		return
	_test_parse_args()
	_test_world_transform()
	_test_cube_self_bake()
	_test_pyramid()
	_test_sphere_self_bake()
	_test_sphere_shifted()
	_test_determinism()
	_test_errors()
	_test_hero_src()
	_finish()

func _finish() -> void:
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _test_parse_args() -> void:
	check(tool.parse_args(PackedStringArray()).has("error"), "parse_args: no arguments is an error")
	check(tool.parse_args(PackedStringArray(["a", "b", "c", "--cage"])).has("error"), "parse_args: --cage without value is an error")
	check(tool.parse_args(PackedStringArray(["a", "b", "c", "--cage", "0"])).has("error"), "parse_args: cage <= 0 is an error")
	check(tool.parse_args(PackedStringArray(["a", "b", "c", "--size", "32"])).has("error"), "parse_args: size 32 is an error")
	check(tool.parse_args(PackedStringArray(["a", "b", "a", "--size", "256"])).has("error"), "parse_args: output == input is refused")
	check(tool.parse_args(PackedStringArray(["a", "b", "c", "--nope"])).has("error"), "parse_args: unknown option is an error")
	var ok: Dictionary = tool.parse_args(PackedStringArray(["low.glb", "high.glb", "out.png", "--size", "512", "--cage", "0.05", "--dilate", "6"]))
	check(not ok.has("error") and int(ok.size) == 512 and float(ok.cage) == 0.05 and int(ok.dilate) == 6, "parse_args: valid args parse (size=%d cage=%s dilate=%d)" % [ok.get("size"), ok.get("cage"), ok.get("dilate")])

func _test_world_transform() -> void:
	var verts := PackedVector3Array()
	verts.push_back(Vector3(0.3, 0.1, -0.2))
	verts.push_back(Vector3(0.7, 1.05, 0.4))
	verts.push_back(Vector3(-0.1, 0.5, 0.1))
	var xf: Transform3D = tool.world_transform_high(verts)
	var s := xf.basis.get_scale().x
	check(is_equal_approx(s, 1.80 / 0.95), "world_transform_high: scale = 1.80/height (%.4f)" % s)
	var pts := PackedVector3Array()
	for v in verts:
		pts.push_back(xf * v)
	var mn := Vector3(INF, INF, INF)
	var mx := Vector3(-INF, -INF, -INF)
	for v in pts:
		mn = mn.min(v)
		mx = mx.max(v)
	check(absf(mn.y) < 1e-5, "world_transform_high: min y = 0 (%.6f)" % mn.y)
	check(absf((mn.x + mx.x) * 0.5) < 1e-5 and absf((mn.z + mx.z) * 0.5) < 1e-5, "world_transform_high: AABB centre x = z = 0")

func _mesh_dict(verts: PackedVector3Array, indices: PackedInt32Array, normals: PackedVector3Array, uvs: PackedVector2Array, nc: bool, uc: bool) -> Dictionary:
	return {"verts": verts, "indices": indices, "normals": normals, "uvs": uvs, "normals_complete": nc, "uvs_complete": uc}

func _cube_fixture() -> Array:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var faces := [
		[Vector3(0, 1, 0), [Vector3(-0.5, 1.8, -0.5), Vector3(-0.5, 1.8, 0.5), Vector3(0.5, 1.8, 0.5), Vector3(0.5, 1.8, -0.5)]],
		[Vector3(0, -1, 0), [Vector3(-0.5, 0, -0.5), Vector3(0.5, 0, -0.5), Vector3(0.5, 0, 0.5), Vector3(-0.5, 0, 0.5)]],
		[Vector3(1, 0, 0), [Vector3(0.5, 0, -0.5), Vector3(0.5, 1.8, -0.5), Vector3(0.5, 1.8, 0.5), Vector3(0.5, 0, 0.5)]],
		[Vector3(-1, 0, 0), [Vector3(-0.5, 0, -0.5), Vector3(-0.5, 0, 0.5), Vector3(-0.5, 1.8, 0.5), Vector3(-0.5, 1.8, -0.5)]],
		[Vector3(0, 0, 1), [Vector3(-0.5, 0, 0.5), Vector3(0.5, 0, 0.5), Vector3(0.5, 1.8, 0.5), Vector3(-0.5, 1.8, 0.5)]],
		[Vector3(0, 0, -1), [Vector3(-0.5, 0, -0.5), Vector3(-0.5, 1.8, -0.5), Vector3(0.5, 1.8, -0.5), Vector3(0.5, 0, -0.5)]],
	]
	for f in faces.size():
		var n: Vector3 = faces[f][0]
		var corners: Array = faces[f][1]
		var col := f % 3
		var row := f / 3
		var u0 := 0.02 + col * 0.33
		var v0 := 0.02 + row * 0.5
		var quad := [Vector2(u0, v0 + 0.46), Vector2(u0, v0), Vector2(u0 + 0.29, v0), Vector2(u0 + 0.29, v0 + 0.46)]
		var base := verts.size()
		for k in 4:
			verts.push_back(corners[k])
			norms.push_back(n)
			uvs.push_back(quad[k])
		idx.push_back(base)
		idx.push_back(base + 1)
		idx.push_back(base + 2)
		idx.push_back(base)
		idx.push_back(base + 2)
		idx.push_back(base + 3)
	return [_mesh_dict(verts, idx, norms, uvs, true, true), _mesh_dict(verts, idx, norms, uvs, true, true)]

func _bake_fixture(high: Dictionary, low: Dictionary, size: int, cage: float, dilate: int) -> Dictionary:
	var xf: Transform3D = tool.world_transform_high(high.verts)
	var hv := PackedVector3Array()
	for v in high.verts.size():
		hv.push_back(xf * high.verts[v])
	var cn: PackedVector3Array = tool.corner_normals(hv, high.indices, high.normals, bool(high.normals_complete))
	var grid: Dictionary = tool.build_chunks(hv, cn, TRIS_PER_CELL)
	if grid.has("error"):
		return grid
	var low_mesh := low.duplicate(true)
	var lv := PackedVector3Array()
	for v in low.verts.size():
		lv.push_back(xf * low.verts[v])
	low_mesh.verts = lv
	var low_data: Dictionary = tool.prepare_low(low_mesh)
	if low_data.has("error"):
		return low_data
	return tool.bake(low_data, grid, size, size, cage, dilate)

func _px_dev(img: Image, x: int, y: int) -> int:
	var c: Color = img.get_pixel(x, y)
	return int(roundf(maxf(absf(c.r * 255.0 - 128.0), maxf(absf(c.g * 255.0 - 128.0), absf(c.b * 255.0 - 255.0)))))

func _test_cube_self_bake() -> void:
	var pair := _cube_fixture()
	var res := _bake_fixture(pair[0], pair[1], 128, 0.5, 2)
	check(not res.has("error"), "cube: bake succeeds (%s)" % str(res.get("error", "")))
	if res.has("error"):
		return
	var mask: PackedByteArray = res.mask
	var img: Image = res.image
	var worst := 0
	for y in 128:
		for x in 128:
			worst = maxi(worst, _px_dev(img, x, y))
	check(int(res.covered) > 5000, "cube: island covers a good part of the atlas (covered=%d, baked=%d)" % [res.covered, res.baked])
	check(int(res.missed) == 0, "cube: no missed texels (missed=%d)" % res.missed)
	check(int(res.flipped) == 0, "cube: no flipped texels")
	check(worst <= 1, "cube: self-bake is flat (128,128,255) everywhere, worst deviation %d/255" % worst)

func _pyramid_fixture() -> Array:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var apex := Vector3(0, 1.8, 0)
	var sides := [
		[Vector3(1, 0, -1), Vector3(1, 0, 1), Vector3(1.8, 1, 0)],
		[Vector3(-1, 0, 1), Vector3(-1, 0, -1), Vector3(-1.8, 1, 0)],
		[Vector3(1, 0, 1), Vector3(-1, 0, 1), Vector3(0, 1, 1.8)],
		[Vector3(-1, 0, 1), Vector3(1, 0, 1), Vector3(0, 1, -1.8)],
	]
	var base := verts.size()
	verts.push_back(Vector3(-2, 0, -2))
	verts.push_back(Vector3(-2, 0, 2))
	verts.push_back(Vector3(2, 0, 2))
	verts.push_back(Vector3(-2, 0, -2))
	verts.push_back(Vector3(2, 0, 2))
	verts.push_back(Vector3(2, 0, -2))
	for k in 6:
		norms.push_back(Vector3.UP)
		idx.push_back(base + k)
	for s in sides.size():
		var b0: Vector3 = sides[s][0]
		var b1: Vector3 = sides[s][1]
		var n: Vector3 = sides[s][2].normalized()
		var sb := verts.size()
		verts.push_back(apex)
		verts.push_back(b0)
		verts.push_back(b1)
		for k in 3:
			norms.push_back(n)
		idx.push_back(sb)
		idx.push_back(sb + 1)
		idx.push_back(sb + 2)
	var high := _mesh_dict(verts, idx, norms, PackedVector2Array(), true, false)
	var lverts := PackedVector3Array()
	var lnorms := PackedVector3Array()
	var luvs := PackedVector2Array()
	var lidx := PackedInt32Array()
	var lcorners := [Vector3(-2, 0, -2), Vector3(-2, 0, 2), Vector3(2, 0, 2), Vector3(2, 0, -2)]
	var luvcorners := [Vector2(0.15, 0.15), Vector2(0.15, 0.85), Vector2(0.85, 0.85), Vector2(0.85, 0.15)]
	for k in 4:
		lverts.push_back(lcorners[k])
		lnorms.push_back(Vector3.UP)
		luvs.push_back(luvcorners[k])
	lidx.push_back(0)
	lidx.push_back(1)
	lidx.push_back(2)
	lidx.push_back(0)
	lidx.push_back(2)
	lidx.push_back(3)
	var low := _mesh_dict(lverts, lidx, lnorms, luvs, true, true)
	return [high, low]

func _test_pyramid() -> void:
	var pair := _pyramid_fixture()
	var res := _bake_fixture(pair[0], pair[1], 256, 2.0, 4)
	check(not res.has("error"), "pyramid: bake succeeds (%s)" % str(res.get("error", "")))
	if res.has("error"):
		return
	var img: Image = res.image
	var mask: PackedByteArray = res.mask
	check(int(res.covered) > 30000, "pyramid: island covers ~0.7^2 of 256^2 (covered=%d)" % res.covered)
	check(int(res.flipped) == 0, "pyramid: no flipped texels")
	var slope_texel := Vector2i(154, 136)
	var c: Color = img.get_pixel(slope_texel.x, slope_texel.y)
	check(mask[slope_texel.y * 256 + slope_texel.x] != 0, "pyramid: slope texel is baked")
	var nt := Vector3(c.r * 2.0 - 1.0, c.g * 2.0 - 1.0, c.b * 2.0 - 1.0)
	var world := Vector3(nt.x, nt.z, -nt.y)
	var n_exp := Vector3(1.8, 1.0, 0.0).normalized()
	var err_deg := rad_to_deg(world.angle_to(n_exp))
	check(err_deg < 1.0, "pyramid: slope normal decodes to (1.8,1,0)/|.| within 1 deg (error %.3f)" % err_deg)
	check(absf(c.g * 255.0 - 128.0) <= 1.0, "pyramid: green channel stays 128 (OpenGL +Y, n.B = 0): g=%.1f" % (c.g * 255.0))
	var flat_c: Color = img.get_pixel(199, 199)
	check(absf(flat_c.r * 255.0 - 128.0) <= 1.0 and absf(flat_c.b * 255.0 - 255.0) <= 1.0, "pyramid: plane texel far from the bump is flat")
	check(img.get_pixel(220, 128) == img.get_pixel(217, 128), "pyramid: dilation fills 2px past the island edge with the edge value")
	var far := img.get_pixel(224, 128)
	check(absf(far.r - FLAT.r) < 1e-6 and absf(far.b - FLAT.b) < 1e-6, "pyramid: 7px past the island edge stays flat")
	check(int(res.dilated) > 0, "pyramid: dilation ran (dilated=%d)" % res.dilated)

func _sphere_cap(radius: float, center: Vector3, rings: int, segs: int, with_uvs: bool, theta_max_deg: float = 60.0) -> Dictionary:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for k in rings + 1:
		var theta := PI * (theta_max_deg / 180.0) * float(k) / float(rings)
		for s in segs:
			var phi := TAU * float(s) / float(segs)
			var dir := Vector3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
			verts.push_back(center + radius * dir)
			norms.push_back(dir)
			if with_uvs:
				uvs.push_back(Vector2(0.5 + 0.35 * sin(theta) * cos(phi), 0.5 - 0.35 * sin(theta) * sin(phi)))
	for k in rings:
		for s in segs:
			var s1 := (s + 1) % segs
			var i00 := k * segs + s
			var i01 := k * segs + s1
			var i10 := (k + 1) * segs + s
			var i11 := (k + 1) * segs + s1
			idx.push_back(i00)
			idx.push_back(i01)
			idx.push_back(i11)
			idx.push_back(i00)
			idx.push_back(i11)
			idx.push_back(i10)
	return _mesh_dict(verts, idx, norms, uvs if with_uvs else PackedVector2Array(), true, with_uvs)

func _test_sphere_self_bake() -> void:
	var high := _sphere_cap(3.5, Vector3.ZERO, 10, 24, false)
	var low := _sphere_cap(3.5, Vector3.ZERO, 10, 24, true)
	var res := _bake_fixture(high, low, 256, 0.55, 4)
	check(not res.has("error"), "sphere: bake succeeds (%s)" % str(res.get("error", "")))
	if res.has("error"):
		return
	var img: Image = res.image
	var worst := 0
	for y in 256:
		for x in 256:
			worst = maxi(worst, _px_dev(img, x, y))
	check(int(res.covered) > 15000, "sphere: cap covers a good part of the atlas (covered=%d)" % res.covered)
	check(int(res.missed) == 0, "sphere: no missed texels (missed=%d)" % res.missed)
	check(int(res.flipped) == 0, "sphere: no flipped texels")
	check(worst <= 1, "sphere: self-bake is flat everywhere, worst deviation %d/255" % worst)

func _test_sphere_shifted() -> void:
	var high := _sphere_cap(3.6, Vector3(0.11, 0.07, 0), 10, 24, false, 60.0)
	var low := _sphere_cap(3.5, Vector3.ZERO, 10, 24, true, 55.0)
	var res := _bake_fixture(high, low, 256, 0.55, 4)
	check(not res.has("error"), "sphere-shifted: bake succeeds (%s)" % str(res.get("error", "")))
	if res.has("error"):
		return
	var img: Image = res.image
	var mask: PackedByteArray = res.mask
	var pct := 100.0 * float(int(res.missed) + int(res.flipped)) / maxf(1.0, float(res.covered))
	check(pct < 1.0, "sphere-shifted: missed+flipped < 1%% (%.3f%%, missed=%d flipped=%d)" % [pct, res.missed, res.flipped])
	var texel := Vector2i(172, 128)
	if mask[texel.y * 256 + texel.x] == 0:
		check(false, "sphere-shifted: texel (172,128) baked")
		return
	var c: Color = img.get_pixel(texel.x, texel.y)
	var nt := Vector3(c.r * 2.0 - 1.0, c.g * 2.0 - 1.0, c.b * 2.0 - 1.0)
	check(absf(nt.length() - 1.0) < 0.02, "sphere-shifted: decoded normal is unit length (%.4f)" % nt.length())
	var u := (float(texel.x) + 0.5) / 256.0
	var v := (float(texel.y) + 0.5) / 256.0
	var du := u - 0.5
	var dv := 0.5 - v
	var sin_theta := clampf(sqrt(du * du + dv * dv) / 0.35, -1.0, 1.0)
	var theta := asin(sin_theta)
	var phi := atan2(dv, du)
	var n_low := Vector3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
	var p_nom := 3.5 * n_low
	var o := p_nom + 0.55 * n_low
	var d := -n_low
	var c0 := Vector3(0.11, 0.07, 0)
	var oc := o - c0
	var bq := oc.dot(d)
	var cq := oc.length_squared() - 3.6 * 3.6
	var disc := bq * bq - cq
	check(disc > 0.0, "sphere-shifted: expected ray hits the high sphere (disc=%.4f)" % disc)
	if disc <= 0.0:
		return
	var t := -bq - sqrt(disc)
	var q := o + d * t
	var n_hit_exp := (q - c0).normalized()
	var dev_decoded := rad_to_deg(Vector3(0, 0, 1).angle_to(nt))
	var dev_expected := rad_to_deg(n_low.angle_to(n_hit_exp))
	check(absf(dev_decoded - dev_expected) < 1.0, "sphere-shifted: deviation from flat matches the analytic ray-sphere answer (decoded %.3f deg, expected %.3f deg)" % [dev_decoded, dev_expected])
	check(dev_expected > 0.5, "sphere-shifted: the shifted cap actually deviates from flat (%.3f deg)" % dev_expected)
	var ye := -1
	for y in 256:
		if mask[y * 256 + 128] != 0:
			ye = y
			break
	check(ye > 0, "sphere-shifted: column 128 has baked pixels (top row %d)" % ye)
	if ye > 2:
		check(img.get_pixel(128, ye - 2) == img.get_pixel(128, ye - 1), "sphere-shifted: dilation chains 2px past the island edge")
		check(_px_dev(img, 128, ye) > 2, "sphere-shifted: rim texel is non-flat (dev %d/255), dilation is meaningful" % _px_dev(img, 128, ye))
	if ye > 6:
		var far_c: Color = img.get_pixel(128, ye - 6)
		check(absf(far_c.r - FLAT.r) < 1e-6 and absf(far_c.b - FLAT.b) < 1e-6, "sphere-shifted: 6px past the island edge stays flat")
	check(int(res.dilated) > 0, "sphere-shifted: dilation ran (dilated=%d)" % res.dilated)

func _test_determinism() -> void:
	var pair := _pyramid_fixture()
	var a := _bake_fixture(pair[0], pair[1], 128, 2.0, 3)
	var b := _bake_fixture(pair[0], pair[1], 128, 2.0, 3)
	check(not a.has("error") and not b.has("error"), "determinism: both bakes succeed")
	if a.has("error") or b.has("error"):
		return
	var same_stats := int(a.covered) == int(b.covered) and int(a.baked) == int(b.baked) and int(a.missed) == int(b.missed) and int(a.flipped) == int(b.flipped) and int(a.dilated) == int(b.dilated)
	check(same_stats, "determinism: identical stats (covered=%d/%d baked=%d/%d missed=%d/%d)" % [a.covered, b.covered, a.baked, b.baked, a.missed, b.missed])
	var img_a: Image = a.image
	var img_b: Image = b.image
	var same_pixels := true
	for y in 128:
		for x in 128:
			if img_a.get_pixel(x, y) != img_b.get_pixel(x, y):
				same_pixels = false
				break
		if not same_pixels:
			break
	check(same_pixels, "determinism: identical pixels on both runs")

func _test_errors() -> void:
	check(tool.load_glb("res://tools/hero/__does_not_exist__.glb").has("error"), "load_glb: missing file is an error")
	var garbage := "user://hero_normal_garbage.glb"
	var f := FileAccess.open(garbage, FileAccess.WRITE)
	f.store_string("this is definitely not a glb file")
	f.close()
	check(tool.load_glb(garbage).has("error"), "load_glb: garbage file is a clear parse error")
	var no_uvs := _sphere_cap(1.0, Vector3.ZERO, 4, 8, false)
	check(tool.prepare_low(no_uvs).has("error"), "prepare_low: mesh without UVs is an error")
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	verts.push_back(Vector3(0, 0, 0))
	verts.push_back(Vector3(1, 0, 0))
	verts.push_back(Vector3(0, 0, 1))
	for k in 3:
		norms.push_back(Vector3.UP)
		uvs.push_back(Vector2(0.5, 0.5))
	idx.push_back(0)
	idx.push_back(1)
	idx.push_back(2)
	var degenerate := _mesh_dict(verts, idx, norms, uvs, true, true)
	var low: Dictionary = tool.prepare_low(degenerate)
	check(not low.has("error"), "prepare_low: degenerate-UV mesh prepares (rasterizer skips it)")
	if not low.has("error"):
		var grid: Dictionary = tool.build_chunks(verts, norms, TRIS_PER_CELL)
		var res: Dictionary = tool.bake(low, grid, 64, 64, 0.5, 0)
		check(res.has("error"), "bake: zero covered texels is an error (%s)" % str(res.get("error", "")))
	var bad_uv := _mesh_dict(verts, idx, norms, PackedVector2Array([Vector2(0.5, 0.5), Vector2(1.5, 0.5), Vector2(0.5, 0.5)]), true, true)
	check(tool.prepare_low(bad_uv).has("error"), "prepare_low: UV outside [0,1] is an error")

func _test_hero_src() -> void:
	var high_path := "res://hero_src/hero_high.glb"
	var low_path := "res://hero_src/low_uv.glb"
	if not FileAccess.file_exists(ProjectSettings.globalize_path(high_path)) or not FileAccess.file_exists(ProjectSettings.globalize_path(low_path)):
		print("SKIP: hero_src/low_uv.glb or hero_src/hero_high.glb not present; synthetic fixtures only")
		return
	var high: Dictionary = tool.load_glb(high_path)
	check(not high.has("error"), "hero_src: hero_high.glb loads")
	var low: Dictionary = tool.load_glb(low_path)
	check(not low.has("error"), "hero_src: low_uv.glb loads")
	if high.has("error") or low.has("error"):
		return
	var res := _bake_fixture(high, low, 256, 0.03, 4)
	if res.has("error"):
		check(false, "hero_src: bake fails: %s" % str(res.error))
		return
	var pct := 100.0 * float(int(res.missed) + int(res.flipped)) / maxf(1.0, float(res.covered))
	check(pct < 1.0, "hero_src: missed+flipped < 1%% of covered texels (%.3f%%, covered=%d baked=%d missed=%d flipped=%d dilated=%d)" % [pct, res.covered, res.baked, res.missed, res.flipped, res.dilated])
	var err: Error = res.image.save_png("user://hero_normal_smoke.png")
	check(err == OK, "hero_src: smoke png written to user:// (%d)" % err)