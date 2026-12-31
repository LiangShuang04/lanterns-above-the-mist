extends SceneTree
## tests/test_scan_decals.gd — the wall-streak decal module. Fixtures are generated at
## runtime in user:// with Image.save_png (the real scans under assets/polyhaven/decals are
## fetched by another task and are absent on a fresh clone); no repo asset is read.

const FIX_ROOT := "user://ms_decals_test"
const ID_A := "Leaking012A"
const ID_B := "Leaking016A"
const COL_A := Color(0.90, 0.20, 0.20, 1.0)
const COL_B := Color(0.20, 0.80, 0.30, 1.0)

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("test_scan_decals timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

# ------------------------------------------------------------------ helpers

func _rm_dir(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	for sub in d.get_directories():
		_rm_dir(path.path_join(sub))

func _mk(path: String) -> void:
	var d := DirAccess.open("user://")
	assert(d != null)
	assert(d.make_dir_recursive(path.trim_prefix("user://")) == OK)

func _png(path: String, color: Color, size := 32) -> void:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(color)
	assert(img.save_png(path) == OK)

## Fixture textures for one id: the colour file always, the normal map only when wanted.
func _fixture(id: String, with_normal: bool, col: Color) -> void:
	var dir := FIX_ROOT.path_join(id)
	_mk(dir)
	_png(dir.path_join("%s_1K-PNG_Color.png" % id), col)
	if with_normal:
		_png(dir.path_join("%s_1K-PNG_NormalGL.png" % id), Color(0.5, 0.5, 1.0, 1.0))

## True when the texture's corner pixel matches col within PNG 8-bit rounding.
func _is_col(tex: Texture2D, col: Color) -> bool:
	if tex == null:
		return false
	var img := tex.get_image()
	if img == null or img.is_empty():
		return false
	var p := img.get_pixel(0, 0)
	return absf(p.r - col.r) < 0.01 and absf(p.g - col.g) < 0.01 and absf(p.b - col.b) < 0.01

func _wall(origin: Vector3, yaw: float, size: Vector2) -> Dictionary:
	return {"transform": Transform3D(Basis(Vector3.UP, yaw), origin), "size": size}

func _decals(node: Node3D) -> Array[Decal]:
	var out: Array[Decal] = []
	for c in node.get_children():
		var d := c as Decal
		assert(d != null)
		out.append(d)
	return out

# ------------------------------------------------------------------ cases

func _missing() -> void:
	var parent := Node3D.new()
	root.add_child(parent)
	ScanDecals.set_root(FIX_ROOT.path_join("none"))
	var node := ScanDecals.wall_streaks(parent, [_wall(Vector3.ZERO, 0.0, Vector2(4, 3))], 7)
	check(node == null and parent.get_child_count() == 0, "missing scans: null returned, nothing added")
	root.remove_child(parent)
	parent.free()

func _success() -> void:
	var parent := Node3D.new()
	root.add_child(parent)
	ScanDecals.set_root(FIX_ROOT)
	var walls: Array = []
	for i in 6:
		walls.append(_wall(Vector3(float(i) * 3.0 - 7.0, 2.0, 0.0), 0.0, Vector2(4.0, 3.0)))
	var node := ScanDecals.wall_streaks(parent, walls, 11)
	check(node != null and node is Node3D and node.name == "ScanDecals", "success: a ScanDecals container is returned")
	if node == null:
		root.remove_child(parent)
		parent.free()
		return
	check(node == parent.get_child(0) and parent.get_child_count() == 1, "success: the container is the parent's only child")
	var decals := _decals(node)
	check(not decals.is_empty(), "success: streaks were placed (%d)" % decals.size())
	var n_a := 0
	var n_b := 0
	var shape_ok := true
	for d in decals:
		var is_a := _is_col(d.texture_albedo, COL_A)
		var is_b := _is_col(d.texture_albedo, COL_B)
		if not is_a and not is_b:
			shape_ok = false
		if is_a:
			n_a += 1
			if d.texture_normal == null:
				shape_ok = false  # ID_A has a normal map: it must be set
		if is_b:
			n_b += 1
			if d.texture_normal != null:
				shape_ok = false  # ID_B has no normal map: it must stay unset
		if absf(d.size.z - ScanDecals.DEPTH) > 0.0001:
			shape_ok = false
		if not d.distance_fade_enabled or d.distance_fade_begin != ScanDecals.FADE_BEGIN or d.distance_fade_length != ScanDecals.FADE_LENGTH:
			shape_ok = false
		if d.modulate.a <= 0.0 or d.modulate.a > 1.0:
			shape_ok = false
	check(shape_ok, "success: every streak carries a fixture texture, fades and a sane alpha")
	check(n_a > 0 and n_b > 0, "success: both fetched ids got used (A %d, B %d)" % [n_a, n_b])
	root.remove_child(parent)
	parent.free()

func _determinism() -> void:
	var pa := Node3D.new()
	var pb := Node3D.new()
	root.add_child(pa)
	root.add_child(pb)
	ScanDecals.set_root(FIX_ROOT)
	var walls: Array = []
	for i in 4:
		walls.append(_wall(Vector3(float(i) * 2.5, 1.5, -3.0), 0.7, Vector2(3.0, 2.5)))
	var na := ScanDecals.wall_streaks(pa, walls, 42)
	var nb := ScanDecals.wall_streaks(pb, walls, 42)
	check(na != null and nb != null and na.get_child_count() == nb.get_child_count(), "determinism: same seed, same count")
	var same := true
	if na != null and nb != null:
		for i in na.get_child_count():
			if (na.get_child(i) as Decal).transform != (nb.get_child(i) as Decal).transform:
				same = false
	check(same, "determinism: same seed, identical transforms")
	var nc := ScanDecals.wall_streaks(pb, walls, 43)
	var differs := nc != null and (nb == null or nc.get_child_count() != nb.get_child_count())
	if nc != null and nb != null and nc.get_child_count() == nb.get_child_count():
		for i in nc.get_child_count():
			if (nc.get_child(i) as Decal).transform != (nb.get_child(i) as Decal).transform:
				differs = true
	check(differs, "determinism: a different seed changes the streaks")
	root.remove_child(pa)
	root.remove_child(pb)
	pa.free()
	pb.free()

func _bounds() -> void:
	var parent := Node3D.new()
	root.add_child(parent)
	ScanDecals.set_root(FIX_ROOT)
	var xf := Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(3.0, 2.0, -4.0))
	var size := Vector2(5.0, 2.5)
	var node := ScanDecals.wall_streaks(parent, [{"transform": xf, "size": size}], 5)
	check(node != null, "bounds: a rotated wall accepts streaks")
	if node == null:
		return
	var eps := 0.02
	var inside := true
	var facing := true
	for d in _decals(node):
		var local := xf.affine_inverse() * d.transform
		if absf(local.origin.x) > size.x * 0.5 + eps or absf(local.origin.y) > size.y * 0.5 + eps or absf(local.origin.z) > eps:
			inside = false
		if d.transform.basis.z.dot(xf.basis.z) < 0.999:
			facing = false
		if d.size.x > size.x + eps or d.size.y > size.y + eps:
			inside = false
	check(inside, "bounds: every streak fits inside the wall face")
	check(facing, "bounds: every streak keeps the wall's outward normal")
	root.remove_child(parent)
	parent.free()

func _cap() -> void:
	var parent := Node3D.new()
	root.add_child(parent)
	ScanDecals.set_root(FIX_ROOT)
	var walls: Array = []
	for i in 30:
		walls.append(_wall(Vector3(float(i % 6) * 2.0, 1.0, float(i) / 6.0 * 2.0), 0.0, Vector2(2.0, 2.0)))
	var node := ScanDecals.wall_streaks(parent, walls, 9)
	check(node != null and node.get_child_count() <= 24, "cap: the default max_count of 24 holds (%d)" % (node.get_child_count() if node != null else -1))
	var small := ScanDecals.wall_streaks(parent, walls, 9, 3)
	check(small != null and small.get_child_count() <= 3, "cap: max_count 3 holds (%d)" % (small.get_child_count() if small != null else -1))
	var zero := ScanDecals.wall_streaks(parent, walls, 9, 0)
	check(zero == null and parent.get_child_count() == 0, "cap: max_count 0 adds nothing")
	root.remove_child(parent)
	parent.free()

func _validation() -> void:
	var parent := Node3D.new()
	root.add_child(parent)
	ScanDecals.set_root(FIX_ROOT)
	var junk: Array = [42, "x", {},
		{"transform": Transform3D.IDENTITY},
		{"transform": Transform3D.IDENTITY, "size": Vector2(0.1, 0.1)},
		{"transform": Transform3D.IDENTITY, "size": Vector2(-2.0, 3.0)}]
	check(ScanDecals.wall_streaks(parent, junk, 1) == null and parent.get_child_count() == 0, "validation: malformed walls add nothing")
	check(ScanDecals.wall_streaks(parent, [], 1) == null, "validation: an empty wall list adds nothing")
	var mixed: Array = [junk[0], _wall(Vector3.ZERO, 0.0, Vector2(3.0, 2.0)), junk[4]]
	var node := ScanDecals.wall_streaks(parent, mixed, 1)
	check(node != null, "validation: malformed entries are skipped, good walls still work")
	root.remove_child(parent)
	parent.free()

func _rebuild() -> void:
	var parent := Node3D.new()
	root.add_child(parent)
	ScanDecals.set_root(FIX_ROOT)
	var walls: Array = [_wall(Vector3.ZERO, 0.0, Vector2(4.0, 3.0))]
	var first := ScanDecals.wall_streaks(parent, walls, 2)
	check(first != null, "rebuild: first call places streaks")
	var second := ScanDecals.wall_streaks(parent, walls, 2)
	check(second != null and second != first and parent.get_child_count() == 1 and parent.get_child(0) == second, "rebuild: the second call replaces the container, no orphans")
	root.remove_child(parent)
	parent.free()

func _gate() -> void:
	var parent := Node3D.new()
	root.add_child(parent)
	ScanDecals.set_root(FIX_ROOT)
	var walls: Array = []
	for i in 3:
		walls.append(_wall(Vector3(float(i) * 2.0, 1.5, 0.0), 0.0, Vector2(3.0, 2.5)))
	var node := ScanDecals.wall_streaks(parent, walls, 6)
	check(node != null, "gate: streaks placed")
	if node == null:
		return
	check(ScanDecals.GATE > ScanDecals.FADE_END, "gate: the visibility gate sits past the end of the fade")
	node._gate_from(Vector3(0.0, 0.0, 0.0))
	var near_all := true
	for d in _decals(node):
		if not d.visible:
			near_all = false
	check(near_all, "gate: close streaks are visible")
	node._gate_from(Vector3(500.0, 0.0, 0.0))
	var far_none := true
	for d in _decals(node):
		if d.visible:
			far_none = false
	check(far_none, "gate: streaks past GATE metres are hidden (cost nothing)")
	node._gate_from(Vector3(0.0, 0.0, 0.0))
	var back := true
	for d in _decals(node):
		if not d.visible:
			back = false
	check(back, "gate: streaks visible again when the camera comes back")
	root.remove_child(parent)
	parent.free()

func _run() -> void:
	_missing()
	_fixture(ID_A, true, COL_A)
	_fixture(ID_B, false, COL_B)
	_success()
	_determinism()
	_bounds()
	_cap()
	_validation()
	_rebuild()
	_gate()
	ScanDecals.set_root(ScanDecals.DEFAULT_ROOT)
	_rm_dir(FIX_ROOT)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)