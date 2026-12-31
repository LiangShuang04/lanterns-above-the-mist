extends SceneTree
## Bakes a tangent-space OpenGL normal map (2048x2048 default) for hero_src/low_uv.glb
## from the hero_src/hero_high.glb sculpt. Per-texel cage raycast against the high mesh
## (chunked TriangleMeshes, C++ intersect_segment), smooth normals interpolated from the
## hit triangle, island edges dilated, uncovered texels left flat.
## Run: godot --headless --path . --script res://tools/hero/bake_normal.gd -- <low_uv.glb> <hero_high.glb> <out.png> [--cage F] [--dilate N] [--size N]
## Deterministic; bad input gives a clear message and exit 1. Pure GDScript + Godot built-ins.

const TARGET_SIZE := 2048
const DEFAULT_CAGE := 0.03
const DEFAULT_DILATE := 4
const TRIS_PER_CELL := 1500
const MAX_LEN_MULT := 2.5
const WORLD_HEIGHT := 1.80

func _initialize() -> void:
	var cfg := parse_args(OS.get_cmdline_user_args())
	if cfg.has("error"):
		push_error("bake_normal: " + str(cfg.error))
		print("usage: bake_normal.gd -- <low_uv.glb> <hero_high.glb> <out.png> [--cage F] [--dilate N] [--size N]")
		quit(1)
		return
	_run(cfg)

func _run(cfg: Dictionary) -> void:
	var high := load_glb(str(cfg.high))
	if high.has("error"):
		push_error("bake_normal: high mesh: " + str(high.error))
		quit(1)
		return
	var low_mesh := load_glb(str(cfg.low))
	if low_mesh.has("error"):
		push_error("bake_normal: low mesh: " + str(low_mesh.error))
		quit(1)
		return
	print("bake_normal: read %s (%d bytes, %d verts, %d tris)" % [cfg.high, high.bytes, high.verts.size(), high.indices.size() / 3])
	print("bake_normal: read %s (%d bytes, %d verts, %d tris)" % [cfg.low, low_mesh.bytes, low_mesh.verts.size(), low_mesh.indices.size() / 3])
	var xf := world_transform_high(high.verts)
	var hv := PackedVector3Array()
	hv.resize(high.verts.size())
	for i in high.verts.size():
		hv[i] = xf * high.verts[i]
	var cn := corner_normals(hv, high.indices, high.normals, bool(high.normals_complete))
	var chunks := build_chunks(hv, cn, TRIS_PER_CELL)
	if chunks.has("error"):
		push_error("bake_normal: " + str(chunks.error))
		quit(1)
		return
	print("bake_normal: high world transform scale=%.4f, %d raycast chunks (cell %.4f m)" % [xf.basis.get_scale().x, chunks.chunks.size(), chunks.cell])
	var low := prepare_low(low_mesh)
	if low.has("error"):
		push_error("bake_normal: low mesh: " + str(low.error))
		quit(1)
		return
	var size := int(cfg.size)
	var t0 := Time.get_ticks_msec()
	var res := bake(low, chunks, size, size, float(cfg.cage), int(cfg.dilate))
	if res.has("error"):
		push_error("bake_normal: " + str(res.error))
		quit(1)
		return
	var out_path := str(cfg.out)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_path.get_base_dir()))
	var err: Error = res.image.save_png(ProjectSettings.globalize_path(out_path))
	if err != OK:
		push_error("bake_normal: cannot write %s (err %d)" % [out_path, err])
		quit(1)
		return
	var written := FileAccess.get_size(ProjectSettings.globalize_path(out_path))
	var bad := int(res.missed) + int(res.flipped)
	var pct := 100.0 * float(bad) / maxf(1.0, float(res.covered))
	print("bake_normal: covered=%d baked=%d missed=%d flipped=%d dilated=%d skipped(uncovered)=%d" % [res.covered, res.baked, res.missed, res.flipped, res.dilated, size * size - int(res.covered)])
	print("bake_normal: missed+flipped = %.3f%% of covered texels, %.1f s" % [pct, (Time.get_ticks_msec() - t0) / 1000.0])
	print("bake_normal: wrote %s (%dx%d RGBA, %d bytes)" % [out_path, size, size, written])
	quit(0)

static func parse_args(args: PackedStringArray) -> Dictionary:
	var positional: PackedStringArray = PackedStringArray()
	var cage := DEFAULT_CAGE
	var dilate := DEFAULT_DILATE
	var size := TARGET_SIZE
	var i := 0
	while i < args.size():
		var a := str(args[i])
		match a:
			"--cage":
				i += 1
				if i >= args.size():
					return {"error": "--cage needs a value"}
				cage = float(args[i])
			"--dilate":
				i += 1
				if i >= args.size():
					return {"error": "--dilate needs a value"}
				dilate = int(float(args[i]))
			"--size":
				i += 1
				if i >= args.size():
					return {"error": "--size needs a value"}
				size = int(float(args[i]))
			_:
				if a.begins_with("--"):
					return {"error": "unknown option " + a}
				positional.push_back(a)
		i += 1
	if positional.size() != 3:
		return {"error": "expected 3 arguments (low_uv.glb, hero_high.glb, out.png), got %d" % positional.size()}
	if cage <= 0.0:
		return {"error": "--cage must be > 0"}
	if dilate < 0 or dilate > 64:
		return {"error": "--dilate must be 0..64"}
	if size < 64 or size > 4096:
		return {"error": "--size must be 64..4096"}
	var low := ProjectSettings.globalize_path(str(positional[0]))
	var high := ProjectSettings.globalize_path(str(positional[1]))
	var out := ProjectSettings.globalize_path(str(positional[2]))
	if out == low or out == high:
		return {"error": "output must not be an input file"}
	return {"low": str(positional[0]), "high": str(positional[1]), "out": str(positional[2]), "cage": cage, "dilate": dilate, "size": size}

static func load_glb(path: String) -> Dictionary:
	var gpath := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(gpath):
		return {"error": "file not found: " + path}
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(gpath, state)
	if err != OK:
		return {"error": "cannot parse %s (GLTF err %d)" % [path, err]}
	var scene := doc.generate_scene(state)
	if scene == null:
		return {"error": "cannot build scene from " + path}
	var acc := _collect_meshes(scene)
	scene.free()
	if acc.has("error"):
		return acc
	acc["file"] = path
	acc["bytes"] = FileAccess.get_size(gpath)
	return acc

static func _collect_meshes(root: Node) -> Dictionary:
	var verts := PackedVector3Array()
	var indices := PackedInt32Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var normals_complete := true
	var uvs_complete := true
	var mesh_count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			var mesh := mi.mesh
			if mesh is ArrayMesh:
				mesh_count += 1
				var xf := mi.global_transform
				var am := mesh as ArrayMesh
				for s in am.get_surface_count():
					var a: Array = am.surface_get_arrays(s)
					var sv: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
					var si = a[Mesh.ARRAY_INDEX]
					var sn = a[Mesh.ARRAY_NORMAL]
					var su = a[Mesh.ARRAY_TEX_UV]
					var base := verts.size()
					for v in sv.size():
						verts.push_back(xf * sv[v])
					if si != null and si.size() > 0:
						for k in si.size():
							indices.push_back(base + si[k])
					else:
						for k in sv.size():
							indices.push_back(base + k)
					if sn != null and sn.size() == sv.size():
						for v in sv.size():
							normals.push_back((xf.basis * sn[v]).normalized())
					else:
						normals_complete = false
						for v in sv.size():
							normals.push_back(Vector3.ZERO)
					if su != null and su.size() == sv.size():
						for v in sv.size():
							uvs.push_back(su[v])
					else:
						uvs_complete = false
						for v in sv.size():
							uvs.push_back(Vector2.ZERO)
			elif mesh != null:
				return {"error": "unsupported mesh class %s on %s" % [mesh.get_class(), cur.name]}
		for c in cur.get_children():
			stack.push_back(c)
	if verts.is_empty():
		return {"error": "no meshes found"}
	return {"verts": verts, "indices": indices, "normals": normals, "uvs": uvs, "normals_complete": normals_complete, "uvs_complete": uvs_complete, "meshes": mesh_count}

static func world_transform_high(verts: PackedVector3Array) -> Transform3D:
	if verts.is_empty():
		return Transform3D.IDENTITY
	var mn := Vector3(INF, INF, INF)
	var mx := Vector3(-INF, -INF, -INF)
	for v in verts:
		mn = mn.min(v)
		mx = mx.max(v)
	var height := mx.y - mn.y
	if height <= 0.0:
		return Transform3D.IDENTITY
	var s := WORLD_HEIGHT / height
	var origin := Vector3((mn.x + mx.x) * 0.5, mn.y, (mn.z + mx.z) * 0.5)
	return Transform3D(Basis.from_scale(Vector3(s, s, s)), -s * origin)

static func smooth_normals_merged(verts: PackedVector3Array, indices: PackedInt32Array) -> PackedVector3Array:
	var acc := {}
	for t in indices.size() / 3:
		var i0: int = indices[t * 3]
		var i1: int = indices[t * 3 + 1]
		var i2: int = indices[t * 3 + 2]
		var fn := (verts[i1] - verts[i0]).cross(verts[i2] - verts[i0])
		if fn.length_squared() < 1e-24:
			continue
		for idx in [i0, i1, i2]:
			var key := _vkey(verts[idx])
			acc[key] = acc.get(key, Vector3.ZERO) + fn
	var out := PackedVector3Array()
	out.resize(verts.size())
	for i in verts.size():
		var fn2: Vector3 = acc.get(_vkey(verts[i]), Vector3.ZERO)
		out[i] = fn2.normalized() if fn2.length_squared() > 1e-24 else Vector3.UP
	return out

static func _vkey(v: Vector3) -> int:
	var q := Vector3i(roundi(v.x * 1e4), roundi(v.y * 1e4), roundi(v.z * 1e4))
	return (q.x * 73856093) ^ (q.y * 19349663) ^ (q.z * 83492791)

static func corner_normals(verts: PackedVector3Array, indices: PackedInt32Array, file_normals: PackedVector3Array, complete: bool) -> PackedVector3Array:
	var vn: PackedVector3Array
	if complete and file_normals.size() == verts.size():
		vn = file_normals
	else:
		vn = smooth_normals_merged(verts, indices)
	var cn := PackedVector3Array()
	cn.resize(indices.size())
	for t in indices.size() / 3:
		for k in 3:
			cn[t * 3 + k] = vn[indices[t * 3 + k]]
	return cn

static func build_chunks(verts: PackedVector3Array, cn: PackedVector3Array, target_per_cell: int) -> Dictionary:
	var tris := verts.size() / 3
	if tris == 0:
		return {"error": "high mesh has no triangles"}
	var mn := Vector3(INF, INF, INF)
	var mx := Vector3(-INF, -INF, -INF)
	for v in verts:
		mn = mn.min(v)
		mx = mx.max(v)
	var extent := mx - mn
	var max_dim := maxf(extent.x, maxf(extent.y, extent.z))
	if max_dim <= 0.0:
		return {"error": "high mesh is degenerate"}
	var vol := extent.x * extent.y * extent.z
	var cell := 0.02
	if vol > 0.0:
		cell = pow(vol * 0.25 * float(target_per_cell) / float(tris), 1.0 / 3.0)
	cell = clampf(cell, max_dim / 128.0, max_dim / 2.0)
	var gx := maxi(1, int(ceil(extent.x / cell)))
	var gy := maxi(1, int(ceil(extent.y / cell)))
	var gz := maxi(1, int(ceil(extent.z / cell)))
	var buckets := {}
	var kept := 0
	for t in tris:
		var a: Vector3 = verts[t * 3]
		var b: Vector3 = verts[t * 3 + 1]
		var c: Vector3 = verts[t * 3 + 2]
		if (b - a).cross(c - a).length_squared() < 1e-24:
			continue
		var tmin := a.min(b).min(c)
		var tmax := a.max(b).max(c)
		var ix0 := clampi(int(floor((tmin.x - mn.x) / cell)), 0, gx - 1)
		var ix1 := clampi(int(floor((tmax.x - mn.x) / cell)), 0, gx - 1)
		var iy0 := clampi(int(floor((tmin.y - mn.y) / cell)), 0, gy - 1)
		var iy1 := clampi(int(floor((tmax.y - mn.y) / cell)), 0, gy - 1)
		var iz0 := clampi(int(floor((tmin.z - mn.z) / cell)), 0, gz - 1)
		var iz1 := clampi(int(floor((tmax.z - mn.z) / cell)), 0, gz - 1)
		for iy in range(iy0, iy1 + 1):
			for iz in range(iz0, iz1 + 1):
				for ix in range(ix0, ix1 + 1):
					var key := (ix * gy + iy) * gz + iz
					if not buckets.has(key):
						buckets[key] = {"faces": PackedVector3Array(), "cn": PackedVector3Array()}
					var bk: Dictionary = buckets[key]
					bk.faces.push_back(a)
					bk.faces.push_back(b)
					bk.faces.push_back(c)
					bk.cn.push_back(cn[t * 3])
					bk.cn.push_back(cn[t * 3 + 1])
					bk.cn.push_back(cn[t * 3 + 2])
		kept += 1
	if kept == 0:
		return {"error": "high mesh has no usable triangles"}
	var chunks := {}
	for key in buckets:
		var bk: Dictionary = buckets[key]
		var tm := TriangleMesh.new()
		tm.create_from_faces(bk.faces)
		chunks[key] = {"mesh": tm, "faces": bk.faces, "cn": bk.cn}
	return {"chunks": chunks, "ox": mn.x, "oy": mn.y, "oz": mn.z, "cell": cell, "gx": gx, "gy": gy, "gz": gz}

static func prepare_low(mesh: Dictionary) -> Dictionary:
	var verts: PackedVector3Array = mesh.verts
	var indices: PackedInt32Array = mesh.indices
	var uvs: PackedVector2Array = mesh.uvs
	if not bool(mesh.uvs_complete) or uvs.is_empty():
		return {"error": "low mesh has no UVs (TEXCOORD_0)"}
	if uvs.size() != verts.size():
		return {"error": "low mesh UV count %d != vertex count %d" % [uvs.size(), verts.size()]}
	var tris := indices.size() / 3
	if tris == 0:
		return {"error": "low mesh has no triangles"}
	for i in uvs.size():
		var uv: Vector2 = uvs[i]
		if uv.x < -0.001 or uv.x > 1.001 or uv.y < -0.001 or uv.y > 1.001:
			return {"error": "low mesh UV out of [0,1] at vertex %d: %s" % [i, uv]}
	var vn: PackedVector3Array
	if bool(mesh.normals_complete) and mesh.normals.size() == verts.size():
		vn = mesh.normals
	else:
		vn = smooth_normals_merged(verts, indices)
	var p := PackedVector3Array()
	var n := PackedVector3Array()
	var uv_flat := PackedVector2Array()
	var tan := PackedVector3Array()
	var bit := PackedVector3Array()
	p.resize(tris * 3)
	n.resize(tris * 3)
	uv_flat.resize(tris * 3)
	tan.resize(tris)
	bit.resize(tris)
	for t in tris:
		var i0: int = indices[t * 3]
		var i1: int = indices[t * 3 + 1]
		var i2: int = indices[t * 3 + 2]
		var p0: Vector3 = verts[i0]
		var p1: Vector3 = verts[i1]
		var p2: Vector3 = verts[i2]
		var n0: Vector3 = vn[i0]
		var n1: Vector3 = vn[i1]
		var n2: Vector3 = vn[i2]
		p[t * 3] = p0
		p[t * 3 + 1] = p1
		p[t * 3 + 2] = p2
		n[t * 3] = n0
		n[t * 3 + 1] = n1
		n[t * 3 + 2] = n2
		uv_flat[t * 3] = uvs[i0]
		uv_flat[t * 3 + 1] = uvs[i1]
		uv_flat[t * 3 + 2] = uvs[i2]
		var nn := (n0 + n1 + n2).normalized()
		if nn.length_squared() < 0.5:
			nn = Vector3.UP
		var e1 := p1 - p0
		var e2 := p2 - p0
		var du1: Vector2 = uvs[i1] - uvs[i0]
		var du2: Vector2 = uvs[i2] - uvs[i0]
		var det := du1.x * du2.y - du2.x * du1.y
		var tt := Vector3.ZERO
		if absf(det) > 1e-12:
			tt = (e1 * du2.y - e2 * du1.y) / det
		tt = tt - nn * tt.dot(nn)
		if tt.length_squared() < 1e-12:
			tt = nn.cross(Vector3.RIGHT)
			if tt.length_squared() < 1e-12:
				tt = nn.cross(Vector3.UP)
			if tt.length_squared() < 1e-12:
				tt = nn.cross(Vector3.FORWARD)
		tt = tt.normalized()
		var bb := nn.cross(tt).normalized()
		tan[t] = tt
		bit[t] = bb
	return {"p": p, "n": n, "uv": uv_flat, "tan": tan, "bit": bit, "count": tris}

static func rasterize(low: Dictionary, w: int, h: int) -> PackedInt32Array:
	var covered := PackedInt32Array()
	covered.resize(w * h)
	covered.fill(-1)
	var uv: PackedVector2Array = low.uv
	for t in int(low.count):
		var u0: Vector2 = uv[t * 3]
		var u1: Vector2 = uv[t * 3 + 1]
		var u2: Vector2 = uv[t * 3 + 2]
		var det := (u1.y - u2.y) * (u0.x - u2.x) + (u2.x - u1.x) * (u0.y - u2.y)
		if absf(det) < 1e-12:
			continue
		var x0 := clampi(int(floor(minf(u0.x, minf(u1.x, u2.x)) * float(w))), 0, w - 1)
		var x1 := clampi(int(floor(maxf(u0.x, maxf(u1.x, u2.x)) * float(w))), 0, w - 1)
		var y0 := clampi(int(floor(minf(u0.y, minf(u1.y, u2.y)) * float(h))), 0, h - 1)
		var y1 := clampi(int(floor(maxf(u0.y, maxf(u1.y, u2.y)) * float(h))), 0, h - 1)
		for y in range(y0, y1 + 1):
			var py := (float(y) + 0.5) / float(h)
			for x in range(x0, x1 + 1):
				var px := (float(x) + 0.5) / float(w)
				var a := ((u1.y - u2.y) * (px - u2.x) + (u2.x - u1.x) * (py - u2.y)) / det
				var b := ((u2.y - u0.y) * (px - u2.x) + (u0.x - u2.x) * (py - u2.y)) / det
				var c := 1.0 - a - b
				if a >= -1e-6 and b >= -1e-6 and c >= -1e-6:
					covered[y * w + x] = t
	return covered

static func bake(low: Dictionary, grid: Dictionary, w: int, h: int, cage: float, dilate: int) -> Dictionary:
	var covered := rasterize(low, w, h)
	var covered_count := 0
	for i in covered.size():
		if covered[i] >= 0:
			covered_count += 1
	if covered_count == 0:
		return {"error": "no texels covered by low mesh UVs"}
	var p: PackedVector3Array = low.p
	var nn: PackedVector3Array = low.n
	var uv: PackedVector2Array = low.uv
	var tan: PackedVector3Array = low.tan
	var bit: PackedVector3Array = low.bit
	var chunks: Dictionary = grid.chunks
	var cell := float(grid.cell)
	var gx := int(grid.gx)
	var gy := int(grid.gy)
	var gz := int(grid.gz)
	var ox := float(grid.ox)
	var oy := float(grid.oy)
	var oz := float(grid.oz)
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(128.0 / 255.0, 128.0 / 255.0, 1.0, 1.0))
	var mask := PackedByteArray()
	mask.resize(w * h)
	var max_len := cage * MAX_LEN_MULT
	var baked := 0
	var missed := 0
	var flipped := 0
	var bx0 := w
	var bx1 := -1
	var by0 := h
	var by1 := -1
	var report_every := maxi(1, h / 8)
	var t_start := Time.get_ticks_msec()
	for y in h:
		if y % report_every == 0:
			print("bake_normal: row %d/%d baked=%d missed=%d flipped=%d t=%.1fs" % [y, h, baked, missed, flipped, (Time.get_ticks_msec() - t_start) / 1000.0])
		var row := y * w
		for x in w:
			var idx := row + x
			var ti := covered[idx]
			if ti < 0:
				continue
			var u0: Vector2 = uv[ti * 3]
			var u1: Vector2 = uv[ti * 3 + 1]
			var u2: Vector2 = uv[ti * 3 + 2]
			var det := (u1.y - u2.y) * (u0.x - u2.x) + (u2.x - u1.x) * (u0.y - u2.y)
			if absf(det) < 1e-12:
				missed += 1
				continue
			var px := (float(x) + 0.5) / float(w)
			var py := (float(y) + 0.5) / float(h)
			var wa := ((u1.y - u2.y) * (px - u2.x) + (u2.x - u1.x) * (py - u2.y)) / det
			var wb := ((u2.y - u0.y) * (px - u2.x) + (u0.x - u2.x) * (py - u2.y)) / det
			var wc := 1.0 - wa - wb
			wa = clampf(wa, 0.0, 1.0)
			wb = clampf(wb, 0.0, 1.0)
			wc = clampf(wc, 0.0, 1.0)
			var wsum := wa + wb + wc
			if wsum <= 0.0:
				missed += 1
				continue
			wa /= wsum
			wb /= wsum
			wc /= wsum
			var pos := p[ti * 3] * wa + p[ti * 3 + 1] * wb + p[ti * 3 + 2] * wc
			var nl := (nn[ti * 3] * wa + nn[ti * 3 + 1] * wb + nn[ti * 3 + 2] * wc).normalized()
			if nl.length_squared() < 0.5:
				missed += 1
				continue
			var tt: Vector3 = tan[ti]
			var bb: Vector3 = bit[ti]
			var origin := pos + nl * cage
			var endp := pos + nl * (cage - max_len)
			var ix0 := clampi(int(floor((minf(origin.x, endp.x) - ox) / cell)), 0, gx - 1)
			var ix1 := clampi(int(floor((maxf(origin.x, endp.x) - ox) / cell)), 0, gx - 1)
			var iy0 := clampi(int(floor((minf(origin.y, endp.y) - oy) / cell)), 0, gy - 1)
			var iy1 := clampi(int(floor((maxf(origin.y, endp.y) - oy) / cell)), 0, gy - 1)
			var iz0 := clampi(int(floor((minf(origin.z, endp.z) - oz) / cell)), 0, gz - 1)
			var iz1 := clampi(int(floor((maxf(origin.z, endp.z) - oz) / cell)), 0, gz - 1)
			var best: Dictionary = {}
			var best_ch: Dictionary = {}
			var best_d := INF
			for iy in range(iy0, iy1 + 1):
				for iz in range(iz0, iz1 + 1):
					for ix in range(ix0, ix1 + 1):
						var ch = chunks.get((ix * gy + iy) * gz + iz)
						if ch == null:
							continue
						var chd: Dictionary = ch
						var hit: Dictionary = chd.mesh.intersect_segment(origin, endp)
						if hit.is_empty():
							continue
						var hp: Vector3 = hit.position
						var dd := hp.distance_squared_to(origin)
						if dd < best_d:
							best_d = dd
							best = hit
							best_ch = chd
			if best.is_empty():
				missed += 1
				continue
			var fi: int = best.face_index
			var faces: PackedVector3Array = best_ch.faces
			var cns: PackedVector3Array = best_ch.cn
			var ha: Vector3 = faces[fi * 3]
			var hb: Vector3 = faces[fi * 3 + 1]
			var hc: Vector3 = faces[fi * 3 + 2]
			var hp2: Vector3 = best.position
			var v0 := hb - ha
			var v1 := hc - ha
			var v2 := hp2 - ha
			var d00 := v0.dot(v0)
			var d01 := v0.dot(v1)
			var d11 := v1.dot(v1)
			var d20 := v2.dot(v0)
			var d21 := v2.dot(v1)
			var den := d00 * d11 - d01 * d01
			var vb := 1.0 / 3.0
			var vc := 1.0 / 3.0
			if absf(den) > 1e-20:
				vb = (d11 * d20 - d01 * d21) / den
				vc = (d00 * d21 - d01 * d20) / den
			var va := 1.0 - vb - vc
			vb = maxf(vb, 0.0)
			vc = maxf(vc, 0.0)
			va = maxf(va, 0.0)
			var wsum2 := va + vb + vc
			if wsum2 <= 0.0:
				va = 1.0 / 3.0
				vb = 1.0 / 3.0
				vc = 1.0 / 3.0
			else:
				va /= wsum2
				vb /= wsum2
				vc /= wsum2
			var n_hit := (cns[fi * 3] * va + cns[fi * 3 + 1] * vb + cns[fi * 3 + 2] * vc).normalized()
			if n_hit.dot(nl) < 0.0:
				flipped += 1
				continue
			var tt2 := tt - nl * tt.dot(nl)
			if tt2.length_squared() < 1e-12:
				tt2 = bb
			tt2 = tt2.normalized()
			var bb2 := nl.cross(tt2).normalized()
			var nt := Vector3(n_hit.dot(tt2), n_hit.dot(bb2), n_hit.dot(nl))
			img.set_pixel(x, y, Color(_enc(nt.x), _enc(nt.y), _enc(nt.z), 1.0))
			mask[idx] = 1
			baked += 1
			if x < bx0:
				bx0 = x
			if x > bx1:
				bx1 = x
			if y < by0:
				by0 = y
			if y > by1:
				by1 = y
	var dilated := 0
	if dilate > 0 and bx1 >= bx0:
		dilated = _dilate(img, mask, w, h, bx0, bx1, by0, by1, dilate)
	return {"covered": covered_count, "baked": baked, "missed": missed, "flipped": flipped, "dilated": dilated, "image": img, "mask": mask}

static func _enc(v: float) -> float:
	return clampf(roundf((v * 0.5 + 0.5) * 255.0), 0.0, 255.0) / 255.0

static func _dilate(img: Image, mask: PackedByteArray, w: int, h: int, bx0: int, bx1: int, by0: int, by1: int, radius: int) -> int:
	var added := 0
	for it in radius:
		var snapshot := mask.duplicate()
		var changed := 0
		var y0 := maxi(0, by0 - it - 1)
		var y1 := mini(h - 1, by1 + it + 1)
		var x0 := maxi(0, bx0 - it - 1)
		var x1 := mini(w - 1, bx1 + it + 1)
		for y in range(y0, y1 + 1):
			for x in range(x0, x1 + 1):
				var idx := y * w + x
				if snapshot[idx] != 0:
					continue
				var src := -1
				if y > 0 and snapshot[idx - w] != 0:
					src = idx - w
				elif x > 0 and snapshot[idx - 1] != 0:
					src = idx - 1
				elif x < w - 1 and snapshot[idx + 1] != 0:
					src = idx + 1
				elif y < h - 1 and snapshot[idx + w] != 0:
					src = idx + w
				if src >= 0:
					img.set_pixel(x, y, img.get_pixel(src % w, src / w))
					mask[idx] = 1
					changed += 1
		added += changed
		if changed == 0:
			break
	return added