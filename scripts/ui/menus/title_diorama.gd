class_name TitleDiorama
extends Node3D
## The title key art, built in-engine: misty ink-blue mountains and jagged floating islands
## behind an old sect gate with a tiled, upturned roof, worn stone steps and a carved
## balustrade, dense swaying bamboo, nine warm lanterns (one lit brightest), spirit-energy
## motes and drifting fog. A robed figure stands with their back to the camera below the gate.

const CAM_BASE := Vector3(3.2, 2.35, 11.2)
const CAM_LOOK := Vector3(-5.6, 4.4, -8.0)
const DRIFT := 0.9
const STEPS_COUNT := 11
const RISE := 0.2
const DEPTH := 0.82
const TERRACE_Y := 2.2

var camera: Camera3D
var _t := 0.0
var _floating: Array = []
var _bamboo_groups: Array = []
var _lamp: OmniLight3D
var _lamp_step: OmniLight3D
var _mats := {}

func _ready() -> void:
	_make_materials()
	_ground()
	_mountains()
	_floating_peaks()
	_steps_and_gate()
	_bamboo()
	_figure()
	_motes()
	_mist()
	_camera()

func _process(delta: float) -> void:
	_t += delta
	if camera:
		var o := Vector3(sin(_t * 0.055) * DRIFT, sin(_t * 0.04 + 0.7) * 0.18, cos(_t * 0.05) * DRIFT * 0.45)
		camera.position = CAM_BASE + o
		var look := CAM_LOOK + Vector3(sin(_t * 0.035) * 0.45, sin(_t * 0.03) * 0.12, 0.0)
		camera.look_at(look, Vector3.UP)
	for f in _floating:
		var n: Node3D = f[0]
		n.position.y = float(f[1]) + sin(_t * 0.16 + float(f[2])) * 0.28
		n.rotation.y = sin(_t * 0.05 + float(f[2])) * 0.04
	for b in _bamboo_groups:
		var cl: Node3D = b[0]
		var ph: float = b[1]
		cl.rotation.z = sin(_t * 0.42 + ph) * 0.022
		cl.rotation.x = sin(_t * 0.31 + ph * 1.4) * 0.016
	if _lamp:
		_lamp.light_energy = 3.1 + 0.16 * sin(_t * 0.9) + 0.05 * sin(_t * 1.7)
	if _lamp_step:
		_lamp_step.light_energy = 1.15 + 0.08 * sin(_t * 0.8 + 1.2)

func _camera() -> void:
	camera = Camera3D.new()
	camera.name = "DioramaCamera"
	camera.fov = 44.0
	# moved by _process each frame; physics interpolation would warn and double-interpolate it
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.near = 0.05
	camera.far = 4000.0
	camera.position = CAM_BASE
	add_child(camera)
	camera.look_at(CAM_LOOK, Vector3.UP)
	camera.current = true

func _tex_mat(slug: String, tint: Color, tile_m: float, rough: float, metallic := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.roughness = rough
	m.metallic = metallic
	var diff := "res://assets/polyhaven/textures/%s/%s_diff_1k.jpg" % [slug, slug]
	var nor := "res://assets/polyhaven/textures/%s/%s_nor_gl_1k.jpg" % [slug, slug]
	if ResourceLoader.exists(diff):
		m.albedo_texture = load(diff)
	if ResourceLoader.exists(nor):
		m.normal_enabled = true
		m.normal_texture = load(nor)
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE / maxf(0.05, tile_m)
	return m

func _plain(color: Color, rough := 0.9, metallic := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metallic
	return m

func _peak_mat(tint: Color, tile_m: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.96
	m.metallic = 0.0
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	var diff := "res://assets/polyhaven/textures/rocky_terrain_02/rocky_terrain_02_diff_1k.jpg"
	if ResourceLoader.exists(diff):
		m.albedo_texture = load(diff)
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE / tile_m
	return m

func _make_materials() -> void:
	_mats.ground = _tex_mat("rocky_terrain_02", Color(0.34, 0.48, 0.42), 4.0, 1.0)
	_mats.stone = _tex_mat("concrete_wall_008", Color(0.60, 0.66, 0.62), 2.0, 0.92)
	_mats.stone_dark = _tex_mat("concrete_wall_008", Color(0.26, 0.34, 0.34), 2.0, 0.9)
	_mats.roof = _plain(Color(0.09, 0.15, 0.19), 0.42, 0.28)
	_mats.tile = _plain(Color(0.08, 0.14, 0.18), 0.38, 0.32)
	_mats.pine = _plain(Color(0.10, 0.24, 0.22), 0.9)
	_mats.trunk = _plain(Color(0.13, 0.10, 0.07), 0.9)
	_mats.bamboo = _plain(Color(0.22, 0.40, 0.26), 0.7)
	_mats.node = _plain(Color(0.13, 0.25, 0.16), 0.8)
	var leaf := _plain(Color(0.18, 0.40, 0.25), 0.88)
	leaf.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mats.leaf = leaf
	_mats.robe = _plain(Color(0.10, 0.15, 0.17), 0.92)
	_mats.sash = _plain(Color(0.85, 0.70, 0.36), 0.72)
	_mats.hair = _plain(Color(0.04, 0.05, 0.06), 0.8)
	_mats.sheath = _plain(Color(0.15, 0.11, 0.08), 0.85)
	_mats.peak_near = _peak_mat(Color(0.50, 0.74, 0.80), 5.0)
	_mats.peak_mid = _peak_mat(Color(0.64, 0.84, 0.90), 6.0)
	_mats.peak_far = _peak_mat(Color(0.82, 0.94, 1.0), 8.0)
	_mats.island_rock = _peak_mat(Color(0.42, 0.60, 0.64), 3.2)
	_mats.island_top = _peak_mat(Color(0.52, 0.80, 0.58), 2.6)
	var lamp := StandardMaterial3D.new()
	lamp.albedo_color = Color(1.0, 0.72, 0.36)
	lamp.emission_enabled = true
	lamp.emission = Color(1.0, 0.58, 0.24)
	lamp.emission_energy_multiplier = 3.2
	lamp.roughness = 0.6
	_mats.lamp = lamp
	var lamp_bright := StandardMaterial3D.new()
	lamp_bright.albedo_color = Color(1.0, 0.86, 0.52)
	lamp_bright.emission_enabled = true
	lamp_bright.emission = Color(1.0, 0.74, 0.34)
	lamp_bright.emission_energy_multiplier = 8.5
	lamp_bright.roughness = 0.5
	_mats.lamp_bright = lamp_bright

func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func _cyl(parent: Node3D, top_r: float, bot_r: float, height: float, pos: Vector3, mat: Material, rot := Vector3.ZERO, segs := 14) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = top_r
	mesh.bottom_radius = bot_r
	mesh.height = height
	mesh.radial_segments = segs
	mesh.rings = 1
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi

func _sphere(parent: Node3D, radius: float, pos: Vector3, mat: Material, scale := Vector3.ONE) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 16
	mesh.rings = 8
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.scale = scale
	parent.add_child(mi)
	return mi

func _ground() -> void:
	var mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(280, 280)
	mi.mesh = plane
	mi.material_override = _mats.ground
	mi.position = Vector3(0, -0.02, -55.0)
	add_child(mi)

func _peak_mesh(radius: float, height: float, seed: int, segs: int, rings: int) -> ArrayMesh:
	var noise := FastNoiseLite.new()
	noise.seed = seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 1.0
	noise.fractal_octaves = 4
	noise.fractal_gain = 0.55
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var grid := []
	for j in rings + 1:
		var t := float(j) / rings
		var prof := pow(1.0 - t, 1.28)
		var row := []
		for i in segs + 1:
			var a := TAU * float(i) / segs
			var ca := cos(a)
			var sa := sin(a)
			var nx := ca * radius * prof
			var nz := sa * radius * prof
			var ridge := noise.get_noise_3d(nx * 0.045, height * t * 0.03, nz * 0.045)
			var fine := noise.get_noise_3d(nx * 0.14 + 37.0, height * t * 0.11, nz * 0.14)
			var disp := 1.0 + (ridge * 0.62 + fine * 0.24) * (1.0 - t * 0.3)
			var p := Vector3(nx * disp, height * t - 3.0 + ridge * height * 0.04 * (1.0 - t), nz * disp)
			var n := Vector3(ca * (0.55 + 0.45 * (1.0 - t)) + ridge * 0.35, 0.32 + 0.68 * t + ridge * 0.4, sa * (0.55 + 0.45 * (1.0 - t)) + fine * 0.25).normalized()
			var shade := clampf(0.58 + 0.5 * t + ridge * 0.14, 0.35, 1.15)
			row.append([p, n, Color(shade, shade, shade, 1.0)])
		grid.append(row)
	for j in rings:
		for i in segs:
			var a: Array = grid[j][i]
			var b: Array = grid[j + 1][i]
			var c: Array = grid[j + 1][i + 1]
			var d: Array = grid[j][i + 1]
			for v in [a, b, c, a, c, d]:
				st.set_normal(v[1])
				st.set_color(v[2])
				st.set_uv(Vector2(v[0].x, v[0].z) * 0.05)
				st.add_vertex(v[0])
	return st.commit()

func _add_peak(x: float, z: float, radius: float, height: float, mat: Material, seed: int, segs: int, rings: int) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _peak_mesh(radius, height, seed, segs, rings)
	mi.material_override = mat
	mi.position = Vector3(x, 0.0, z)
	add_child(mi)

func _mountains() -> void:
	var near := [[-28, -27, 8.5, 16.0], [26, -26, 8.0, 15.0], [-13, -36, 7.0, 18.0], [15, -42, 8.0, 21.0], [-43, -42, 9.5, 20.0]]
	var mid := [[-44, -60, 12.0, 31.0], [42, -62, 12.0, 33.0], [-10, -74, 13.0, 38.0], [21, -88, 14.0, 43.0], [-31, -90, 13.0, 36.0]]
	var far := [[-62, -122, 19.0, 58.0], [56, -132, 20.0, 63.0], [0, -148, 22.0, 72.0], [-34, -154, 19.0, 55.0], [36, -156, 20.0, 57.0]]
	var idx := 0
	for p in near:
		_add_peak(p[0], p[1], p[2], p[3], _mats.peak_near, 400 + idx * 17, 22, 9)
		idx += 1
	for p in mid:
		_add_peak(p[0], p[1], p[2], p[3], _mats.peak_mid, 400 + idx * 17, 18, 8)
		idx += 1
	for p in far:
		_add_peak(p[0], p[1], p[2], p[3], _mats.peak_far, 400 + idx * 17, 14, 7)
		idx += 1

func _island_meshes(radius: float, depth: float, seed: int) -> Array:
	var noise := FastNoiseLite.new()
	noise.seed = seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 1.0
	noise.fractal_octaves = 3
	var segs := 28
	var rings := 9
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var grid := []
	for j in rings + 1:
		var t := float(j) / rings
		var prof := pow(1.0 - t, 0.72)
		var row := []
		for i in segs + 1:
			var a := TAU * float(i) / segs
			var ca := cos(a)
			var sa := sin(a)
			var edge := noise.get_noise_2d(ca * 1.7 + 11.0, sa * 1.7 + 5.0)
			var jag := noise.get_noise_3d(ca * 2.4, -depth * t * 0.25, sa * 2.4)
			var rr := radius * prof * (1.0 + edge * 0.26) * (1.0 + jag * 0.32 * (0.3 + t))
			rr = maxf(rr, 0.05)
			var y := -depth * pow(t, 0.88) + jag * depth * 0.1 * (1.0 - t * 0.4) + edge * 0.32 * (1.0 - t)
			var p := Vector3(ca * rr, y, sa * rr)
			var n := Vector3(ca * depth * 0.55 + jag * 0.4, -radius * 0.95 - (1.0 - t) * 0.35, sa * depth * 0.55 + edge * 0.4).normalized()
			var shade := clampf(0.42 + 0.5 * (1.0 - t) + jag * 0.12, 0.25, 1.05)
			row.append([p, n, Color(shade, shade, shade, 1.0)])
		grid.append(row)
	for j in rings:
		for i in segs:
			var a: Array = grid[j][i]
			var b: Array = grid[j + 1][i]
			var c: Array = grid[j + 1][i + 1]
			var d: Array = grid[j][i + 1]
			for v in [a, b, c, a, c, d]:
				st.set_normal(v[1])
				st.set_color(v[2])
				st.set_uv(Vector2(v[0].x, v[0].z) * 0.08)
				st.add_vertex(v[0])
	var rock := st.commit()
	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := []
	var top_rings := 4
	for j in top_rings + 1:
		var t := float(j) / top_rings
		var row := []
		for i in segs + 1:
			var a := TAU * float(i) / segs
			var ca := cos(a)
			var sa := sin(a)
			var edge := noise.get_noise_2d(ca * 1.7 + 11.0, sa * 1.7 + 5.0)
			var rr := radius * 0.96 * t * (1.0 + edge * 0.16)
			var bump := noise.get_noise_2d(ca * rr * 0.9 + 20.0, sa * rr * 0.9)
			var y := 0.26 + bump * 0.22 * t - edge * 0.06
			row.append([Vector3(ca * rr, y, sa * rr), Vector3(ca * bump * 0.4, 1.0, sa * bump * 0.4).normalized(), Color(0.9 + bump * 0.15, 0.95, 0.9, 1.0)])
		top.append(row)
	for j in top_rings:
		for i in segs:
			var a: Array = top[j][i]
			var b: Array = top[j + 1][i]
			var c: Array = top[j + 1][i + 1]
			var d: Array = top[j][i + 1]
			for v in [a, b, c, a, c, d]:
				st2.set_normal(v[1])
				st2.set_color(v[2])
				st2.set_uv(Vector2(v[0].x, v[0].z) * 0.08)
				st2.add_vertex(v[0])
	return [rock, st2.commit()]

func _pine(parent: Node3D, pos: Vector3, h: float, rng: RandomNumberGenerator) -> void:
	var t := Node3D.new()
	t.position = pos
	t.rotation.y = rng.randf() * TAU
	t.rotation.z = rng.randf_range(-0.07, 0.07)
	parent.add_child(t)
	_cyl(t, 0.035 * h, 0.055 * h, 0.46 * h, Vector3(0, 0.23 * h, 0), _mats.trunk, Vector3.ZERO, 6)
	for tier in [[0.44, 0.48, 0.32], [0.35, 0.42, 0.62], [0.23, 0.38, 0.88]]:
		_cyl(t, 0.004, float(tier[0]) * h, float(tier[1]) * h, Vector3(0, float(tier[2]) * h, 0), _mats.pine, Vector3.ZERO, 7)

func _streak_texture() -> ImageTexture:
	var w := 16
	var h := 48
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		var fy := float(y) / (h - 1)
		var vy := 0.35 + 0.65 * sin(PI * fy)
		for x in w:
			var fx := absf((x + 0.5) / w - 0.5) * 2.0
			var a := clampf(1.0 - fx, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a * a * vy))
	return ImageTexture.create_from_image(img)

func _floating_peaks() -> void:
	var spots := [[-13.5, 11.5, -20.0, 1.05, 0.0], [14.5, 15.5, -27.0, 1.35, 1.7], [-2.5, 19.0, -42.0, 1.55, 3.1], [21.0, 9.2, -38.0, 1.1, 4.4]]
	var rng := RandomNumberGenerator.new()
	rng.seed = 515
	var streak := _streak_texture()
	for idx in spots.size():
		var s: Array = spots[idx]
		var n := Node3D.new()
		n.name = "FloatingIsland%d" % (idx + 1)
		n.position = Vector3(s[0], s[1], s[2])
		n.scale = Vector3.ONE * float(s[3])
		add_child(n)
		var radius := 2.9
		var depth := 5.2
		var meshes := _island_meshes(radius, depth, 600 + idx * 13)
		var rock := MeshInstance3D.new()
		rock.mesh = meshes[0]
		rock.material_override = _mats.island_rock
		n.add_child(rock)
		var top := MeshInstance3D.new()
		top.mesh = meshes[1]
		top.material_override = _mats.island_top
		n.add_child(top)
		for k in 5:
			var ang := rng.randf() * TAU
			var rad := rng.randf_range(0.25, 1.75)
			_pine(n, Vector3(cos(ang) * rad, 0.26, sin(ang) * rad), rng.randf_range(1.3, 2.6), rng)
		var wf := GPUParticles3D.new()
		wf.name = "Waterfall%d" % (idx + 1)
		wf.amount = 80
		wf.lifetime = 2.2
		wf.preprocess = 2.2
		wf.local_coords = false
		wf.visibility_aabb = AABB(Vector3(-2.0, -depth - 10.0, -2.0), Vector3(4.0, depth + 13.0, 4.0))
		var pm := ParticleProcessMaterial.new()
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		pm.emission_box_extents = Vector3(0.14, 0.08, 0.10)
		pm.direction = Vector3(0, -1, 0)
		pm.spread = 2.5
		pm.initial_velocity_min = 0.9
		pm.initial_velocity_max = 1.7
		pm.gravity = Vector3(0, -4.2, 0)
		pm.scale_min = 0.7
		pm.scale_max = 1.25
		pm.color = Color(0.78, 0.92, 0.98, 0.8)
		var curve := Curve.new()
		curve.add_point(Vector2(0, 0))
		curve.add_point(Vector2(0.12, 1))
		curve.add_point(Vector2(0.7, 0.85))
		curve.add_point(Vector2(1, 0))
		var ct := CurveTexture.new()
		ct.curve = curve
		pm.alpha_curve = ct
		wf.process_material = pm
		var q := QuadMesh.new()
		q.size = Vector2(0.09, 0.5)
		var mm := StandardMaterial3D.new()
		mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mm.vertex_color_use_as_albedo = true
		mm.albedo_color = Color(1, 1, 1, 1)
		mm.albedo_texture = streak
		q.material = mm
		wf.draw_pass_1 = q
		wf.position = Vector3(-radius * 0.35, 0.15, radius * 0.6)
		n.add_child(wf)
		_floating.append([n, s[1], s[4]])

func _lantern(parent: Node3D, pos: Vector3, radius: float, bright: bool, lantern_name: String) -> MeshInstance3D:
	var holder := Node3D.new()
	holder.name = lantern_name
	holder.position = pos
	parent.add_child(holder)
	var body := _sphere(holder, radius, Vector3.ZERO, _mats.lamp_bright if bright else _mats.lamp, Vector3(1.0, 1.18, 1.0))
	body.name = "Glow"
	_cyl(holder, radius * 0.42, radius * 0.55, radius * 0.22, Vector3(0, radius * 1.16, 0), _mats.stone_dark, Vector3.ZERO, 8)
	_cyl(holder, radius * 0.5, radius * 0.38, radius * 0.2, Vector3(0, -radius * 1.14, 0), _mats.stone_dark, Vector3.ZERO, 8)
	_box(holder, Vector3(radius * 0.12, radius * 1.15, radius * 0.12), Vector3(0, -radius * 1.8, 0), _mats.sash)
	return body

func _steps_and_gate() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 221
	var steps := Node3D.new()
	steps.name = "Steps"
	add_child(steps)
	for i in STEPS_COUNT:
		var top := (i + 1) * RISE
		var z := 4.4 - i * DEPTH
		var widths := [1.62, 1.55, 1.6]
		var x0 := -2.42
		for k in 3:
			var w: float = widths[k]
			var cx := x0 + w * 0.5
			x0 += w
			var jitter := rng.randf_range(-0.012, 0.012)
			var center_dip := -0.018 if k == 1 else 0.0
			var h := top + center_dip + jitter
			_box(steps, Vector3(w - 0.02, h, DEPTH - 0.015), Vector3(cx, h * 0.5, z + rng.randf_range(-0.012, 0.012)), _mats.stone, Vector3(rng.randf_range(-0.008, 0.008), 0, rng.randf_range(-0.006, 0.006)))
	_box(steps, Vector3(5.3, 0.36, 0.86), Vector3(0, 0.18, 5.3), _mats.stone)
	_box(steps, Vector3(17.0, TERRACE_Y, 10.4), Vector3(0, TERRACE_Y * 0.5, -9.45), _mats.stone)
	_box(steps, Vector3(17.2, 0.16, 0.5), Vector3(0, TERRACE_Y - 0.08, -4.5), _mats.stone_dark)
	var slope := RISE / DEPTH
	var tilt := atan(slope)
	var rail_mid_z := 0.45
	var rail_mid_y := 1.163
	var run := 8.6
	var lantern_idx := 4
	for side in [-1.0, 1.0]:
		var x: float = side * 2.66
		_box(steps, Vector3(0.3, 0.95, run), Vector3(x, rail_mid_y + 0.525, rail_mid_z), _mats.stone, Vector3(tilt, 0, 0))
		_box(steps, Vector3(0.48, 0.17, run + 0.22), Vector3(x, rail_mid_y + 1.15, rail_mid_z), _mats.stone_dark, Vector3(tilt, 0, 0))
		for z in [4.55, 2.6, 0.6, -1.4, -3.4]:
			var surf := clampf(0.2 + (4.4 - z) * slope, 0.2, TERRACE_Y)
			_box(steps, Vector3(0.44, 1.3, 0.44), Vector3(x, surf + 0.65, z), _mats.stone)
			_box(steps, Vector3(0.6, 0.14, 0.6), Vector3(x, surf + 1.37, z), _mats.stone_dark)
			var lit: bool = z in [2.6, 0.6, -1.4]
			if lit:
				_lantern(steps, Vector3(x, surf + 1.44 + 0.17, z), 0.17, false, "Lantern%02d" % lantern_idx)
				lantern_idx += 1
			else:
				_sphere(steps, 0.15, Vector3(x, surf + 1.53, z), _mats.stone_dark, Vector3(1, 0.82, 1))
		var tx: float = side * 3.02
		_box(steps, Vector3(0.3, 0.85, 10.1), Vector3(tx, TERRACE_Y + 0.475, -9.5), _mats.stone)
		_box(steps, Vector3(0.48, 0.17, 10.3), Vector3(tx, TERRACE_Y + 1.23, -9.5), _mats.stone_dark)
		for z in [-4.9, -7.0, -9.1, -11.2, -13.3, -14.5]:
			_box(steps, Vector3(0.44, 1.3, 0.44), Vector3(tx, TERRACE_Y + 0.65, z), _mats.stone)
			_box(steps, Vector3(0.6, 0.14, 0.6), Vector3(tx, TERRACE_Y + 1.37, z), _mats.stone_dark)
			_sphere(steps, 0.15, Vector3(tx, TERRACE_Y + 1.53, z), _mats.stone_dark, Vector3(1, 0.82, 1))
	_gate(steps)

func _gate(parent: Node3D) -> void:
	var gate := Node3D.new()
	gate.name = "SectGate"
	gate.position = Vector3(0, TERRACE_Y, -7.0)
	parent.add_child(gate)
	for side in [-1.0, 1.0]:
		var x: float = side * 2.2
		_box(gate, Vector3(1.55, 0.42, 1.55), Vector3(x, 0.21, 0), _mats.stone_dark)
		_box(gate, Vector3(1.18, 0.24, 1.18), Vector3(x, 0.54, 0), _mats.stone)
		_box(gate, Vector3(0.72, 5.2, 0.72), Vector3(x, 3.26, 0), _mats.stone)
		_box(gate, Vector3(0.95, 0.28, 0.95), Vector3(x, 5.95, 0), _mats.stone_dark)
		for d in [-1.0, 1.0]:
			_box(gate, Vector3(0.85, 0.22, 0.62), Vector3(x + d * 0.76, 0.11, 0), _mats.stone)
			_cyl(gate, 0.46, 0.46, 0.26, Vector3(x + d * 0.76, 0.72, 0), _mats.stone, Vector3(PI * 0.5, 0, 0), 16)
			_sphere(gate, 0.11, Vector3(x + d * 0.76, 0.72, 0.16), _mats.stone_dark)
		for k in 3:
			var by := 6.18 + k * 0.16
			_box(gate, Vector3(0.34, 0.16, 0.34), Vector3(x, by, 0), _mats.stone_dark)
			_box(gate, Vector3(0.7 + k * 0.35, 0.14, 0.3 + k * 0.08), Vector3(x, by, 0), _mats.stone_dark)
	_box(gate, Vector3(6.2, 0.52, 0.58), Vector3(0, 4.32, 0), _mats.roof)
	_box(gate, Vector3(7.0, 0.58, 0.64), Vector3(0, 5.38, 0), _mats.roof)
	_box(gate, Vector3(2.3, 0.96, 0.09), Vector3(0, 4.84, 0.26), _mats.sash)
	_box(gate, Vector3(2.05, 0.74, 0.12), Vector3(0, 4.84, 0.31), _mats.stone_dark)
	for x in [-0.9, 0.0, 0.9]:
		_box(gate, Vector3(0.42, 0.22, 0.36), Vector3(x, 5.86, 0), _mats.stone_dark)
		_box(gate, Vector3(0.25, 0.18, 0.55), Vector3(x, 6.0, 0), _mats.stone_dark)
	var roof := Node3D.new()
	roof.name = "Roof"
	gate.add_child(roof)
	for side in [-1.0, 1.0]:
		var s: float = side
		var strips := [[0.40, 7.02, 0.62, 0.64], [1.00, 6.78, 0.42, 0.64], [1.60, 6.60, 0.28, 0.68]]
		for st in strips:
			var cz: float = s * st[0]
			var cy: float = st[1]
			var ang: float = s * st[2]
			var dep: float = st[3]
			_box(roof, Vector3(8.6, 0.14, dep + 0.1), Vector3(0, cy, cz), _mats.roof, Vector3(ang, 0, 0))
			for rx in range(-8, 9):
				_cyl(roof, 0.055, 0.055, dep + 0.14, Vector3(rx * 0.5, cy + 0.09, cz), _mats.tile, Vector3(PI * 0.5 + ang, 0, 0), 6)
		_box(roof, Vector3(9.0, 0.14, 0.2), Vector3(0, 6.49, s * 1.92), _mats.tile)
		for end in [-1.0, 1.0]:
			_box(roof, Vector3(1.35, 0.14, 1.05), Vector3(end * 4.42, 6.64, s * 1.52), _mats.tile, Vector3(s * 0.3, 0, -end * 0.36))
			_box(roof, Vector3(0.72, 0.12, 0.6), Vector3(end * 4.95, 6.88, s * 1.66), _mats.tile, Vector3(s * 0.25, 0, -end * 0.62))
	_box(roof, Vector3(8.6, 0.28, 0.36), Vector3(0, 7.28, 0), _mats.roof)
	for end in [-1.0, 1.0]:
		_box(roof, Vector3(0.5, 0.32, 0.38), Vector3(end * 4.28, 7.42, 0), _mats.tile, Vector3(0, 0, end * 0.35))
		_sphere(roof, 0.17, Vector3(end * 4.45, 7.6, 0), _mats.tile, Vector3(1, 1.2, 1))
	_lantern(gate, Vector3(0, 4.5, 0.62), 0.3, true, "Lantern01")
	_lantern(gate, Vector3(-1.48, 4.62, 0.46), 0.21, false, "Lantern02")
	_lantern(gate, Vector3(1.48, 4.62, 0.46), 0.21, false, "Lantern03")
	for x in [-1.62, 1.62]:
		_box(gate, Vector3(0.04, 0.35, 0.04), Vector3(x, 4.95, 0.46), _mats.stone_dark)
	_box(gate, Vector3(0.05, 0.5, 0.05), Vector3(0, 5.05, 0.62), _mats.stone_dark)
	_lamp = OmniLight3D.new()
	_lamp.light_color = Color(1.0, 0.70, 0.36)
	_lamp.light_energy = 3.1
	_lamp.omni_range = 17.0
	_lamp.omni_attenuation = 1.35
	_lamp.position = Vector3(0, 4.5, 1.5)
	gate.add_child(_lamp)
	_lamp_step = OmniLight3D.new()
	_lamp_step.light_color = Color(1.0, 0.66, 0.32)
	_lamp_step.light_energy = 1.15
	_lamp_step.omni_range = 8.0
	_lamp_step.omni_attenuation = 1.6
	_lamp_step.position = Vector3(0, 2.6, 0.0)
	parent.add_child(_lamp_step)

func _bamboo() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 909
	var clusters := [[-5.0, 2.8, 6], [-6.6, -0.8, 7], [-5.4, -5.0, 6], [5.6, 2.2, 6], [6.8, -2.4, 7], [5.4, -5.6, 6], [-8.2, 5.8, 5], [8.8, 4.8, 5]]
	for i in clusters.size():
		var c: Array = clusters[i]
		var cl := Node3D.new()
		cl.name = "BambooCluster%d" % (i + 1)
		cl.position = Vector3(c[0], 0, c[1])
		add_child(cl)
		_bamboo_cluster(cl, c[2], rng)
		_bamboo_groups.append([cl, rng.randf() * TAU])

func _multimesh(parent: Node3D, mm_name: String, mesh: Mesh, mat: Material, xfs: Array) -> void:
	if xfs.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = mm_name
	mmi.multimesh = mm
	mmi.material_override = mat
	parent.add_child(mmi)

func _leaf_mesh() -> ArrayMesh:
	var segs := 4
	var length := 0.44
	var max_half := 0.036
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var grid := []
	for j in segs + 1:
		var t := float(j) / segs
		var w := 0.0 if j == segs else (0.004 if j == 0 else max_half * pow(sin(PI * t), 0.8))
		var y := (t - 0.5) * length
		var ridge := 0.022 * sin(PI * t)
		var row := []
		for k in 3:
			var fx := -1.0 + k
			var p := Vector3(fx * w, y, ridge if k == 1 else 0.0)
			var n := Vector3(fx * 0.55, 0.12, 1.0 if k == 1 else 0.6).normalized()
			row.append([p, n, Vector2(0.5 + fx * 0.5, t)])
		grid.append(row)
	for j in segs:
		for k in 2:
			var a: Array = grid[j][k]
			var b: Array = grid[j + 1][k]
			var c: Array = grid[j + 1][k + 1]
			var d: Array = grid[j][k + 1]
			for v in [a, b, c, a, c, d]:
				st.set_normal(v[1])
				st.set_uv(v[2])
				st.add_vertex(v[0])
	return st.commit()

func _bamboo_cluster(parent: Node3D, count: int, rng: RandomNumberGenerator) -> void:
	var seg_mesh := CylinderMesh.new()
	seg_mesh.top_radius = 1.0
	seg_mesh.bottom_radius = 1.0
	seg_mesh.height = 1.0
	seg_mesh.radial_segments = 6
	seg_mesh.rings = 1
	var ring_mesh := CylinderMesh.new()
	ring_mesh.top_radius = 1.0
	ring_mesh.bottom_radius = 1.0
	ring_mesh.height = 1.0
	ring_mesh.radial_segments = 7
	ring_mesh.rings = 1
	var leaf_mesh := _leaf_mesh()
	var segs := []
	var rings := []
	var leaves := []
	for s in count:
		var base := Vector3(rng.randf_range(-0.65, 0.65), 0.0, rng.randf_range(-0.65, 0.65))
		var h := rng.randf_range(3.2, 5.8)
		var lean := Basis.from_euler(Vector3(rng.randf_range(-0.11, 0.11), rng.randf() * TAU, rng.randf_range(-0.11, 0.11)))
		var parts := maxi(3, int(round(h / 1.45)))
		var seg_h := h / parts
		for i in parts:
			var r := 0.052 - 0.005 * i
			var y := seg_h * (i + 0.5)
			segs.append(Transform3D(lean * Basis().scaled(Vector3(r, seg_h, r)), base + lean * Vector3(0, y, 0)))
			rings.append(Transform3D(lean * Basis().scaled(Vector3(r + 0.016, 0.05, r + 0.016)), base + lean * Vector3(0, seg_h * (i + 1), 0)))
		for b in 4:
			var by := h - 0.15 - b * rng.randf_range(0.24, 0.44)
			var yaw := rng.randf() * TAU
			var out := Vector3(cos(yaw), 0, sin(yaw)) * rng.randf_range(0.08, 0.3)
			for l in 6:
				var ly := yaw + (l - 2.5) * 0.46 + rng.randf_range(-0.18, 0.18)
				var lsc := rng.randf_range(0.82, 1.24)
				var lb := Basis.from_euler(Vector3(rng.randf_range(0.6, 1.25), ly, rng.randf_range(-0.4, 0.4)))
				var lp := base + lean * (Vector3(0, by, 0) + out) + Vector3(cos(ly), 0.0, sin(ly)) * rng.randf_range(0.04, 0.28)
				leaves.append(Transform3D(lean * lb.scaled(Vector3(lsc, lsc * rng.randf_range(0.88, 1.22), lsc)), lp))
	_multimesh(parent, "Stalks", seg_mesh, _mats.bamboo, segs)
	_multimesh(parent, "Nodes", ring_mesh, _mats.node, rings)
	_multimesh(parent, "Leaves", leaf_mesh, _mats.leaf, leaves)

func _figure() -> void:
	var model := "res://assets/models/cultivator.glb"
	var at := Vector3(0.45, 1.0, 1.15)
	if ResourceLoader.exists(model):
		var scene := load(model) as PackedScene
		if scene:
			var n := scene.instantiate() as Node3D
			n.name = "Cultivator"
			n.position = at
			add_child(n)
			return
	var fig := Node3D.new()
	fig.name = "RobedFigure"
	fig.position = at
	add_child(fig)
	_cyl(fig, 0.24, 0.54, 1.08, Vector3(0, 0.54, 0), _mats.robe, Vector3.ZERO, 16)
	_cyl(fig, 0.20, 0.27, 0.6, Vector3(0, 1.28, 0), _mats.robe, Vector3.ZERO, 16)
	_sphere(fig, 0.29, Vector3(0, 1.54, 0), _mats.robe, Vector3(1.0, 0.55, 0.52))
	for side in [-1.0, 1.0]:
		_cyl(fig, 0.085, 0.18, 0.66, Vector3(side * 0.31, 1.22, 0.02), _mats.robe, Vector3(0, 0, side * 0.2), 10)
		_sphere(fig, 0.075, Vector3(side * 0.36, 0.91, 0.03), _mats.robe)
	_cyl(fig, 0.265, 0.278, 0.12, Vector3(0, 1.04, 0), _mats.sash, Vector3.ZERO, 16)
	_box(fig, Vector3(0.09, 0.5, 0.03), Vector3(-0.06, 0.77, 0.25), _mats.sash, Vector3(0.1, 0, 0.08))
	_box(fig, Vector3(0.08, 0.56, 0.03), Vector3(0.07, 0.74, 0.26), _mats.sash, Vector3(0.1, 0, -0.06))
	_sphere(fig, 0.14, Vector3(0, 1.73, 0), _mats.hair, Vector3(0.95, 1.05, 0.95))
	_sphere(fig, 0.075, Vector3(0, 1.9, -0.03), _mats.hair)
	_cyl(fig, 0.02, 0.02, 0.34, Vector3(0, 1.9, -0.03), _mats.sash, Vector3(0, 0, PI * 0.5), 6)
	_box(fig, Vector3(0.065, 1.0, 0.05), Vector3(0.10, 1.28, 0.27), _mats.sheath, Vector3(0, 0, 0.42))
	_box(fig, Vector3(0.085, 0.12, 0.07), Vector3(0.30, 1.72, 0.27), _mats.sash, Vector3(0, 0, 0.42))

func _motes() -> void:
	var motes := GPUParticles3D.new()
	motes.name = "SpiritMotes"
	motes.amount = 220
	motes.lifetime = 12.0
	motes.preprocess = 12.0
	motes.local_coords = false
	motes.visibility_aabb = AABB(Vector3(-26, -13, -26), Vector3(52, 28, 52))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(11, 5.5, 9)
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 34.0
	pm.initial_velocity_min = 0.10
	pm.initial_velocity_max = 0.4
	pm.gravity = Vector3(0, 0.015, 0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.38
	pm.turbulence_noise_scale = 3.0
	pm.scale_min = 0.45
	pm.scale_max = 1.35
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.18, 0.75, 1.0])
	grad.colors = PackedColorArray([Color(0.55, 1.0, 0.85, 0.0), Color(0.62, 1.0, 0.86, 0.9), Color(1.0, 0.84, 0.5, 0.9), Color(1.0, 0.82, 0.46, 0.0)])
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	motes.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.095, 0.095)
	var mm := StandardMaterial3D.new()
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.vertex_color_use_as_albedo = true
	mm.albedo_color = Color(1, 1, 1, 0.95)
	mm.albedo_texture = Dressing._soft_dot()
	mm.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mm.distance_fade_min_distance = 0.5
	mm.distance_fade_max_distance = 2.0
	q.material = mm
	motes.draw_pass_1 = q
	motes.position = Vector3(0.0, 6.5, -9.0)
	add_child(motes)

func _mist() -> void:
	var mist := GPUParticles3D.new()
	mist.name = "GroundMist"
	mist.amount = 30
	mist.lifetime = 16.0
	mist.preprocess = 16.0
	mist.local_coords = false
	mist.visibility_aabb = AABB(Vector3(-34, -4, -34), Vector3(68, 24, 68))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(16, 1.4, 11)
	pm.direction = Vector3(1, 0, 0.2)
	pm.spread = 14.0
	pm.initial_velocity_min = 0.22
	pm.initial_velocity_max = 0.55
	pm.gravity = Vector3.ZERO
	pm.scale_min = 0.7
	pm.scale_max = 1.5
	var curve := Curve.new()
	curve.add_point(Vector2(0, 0))
	curve.add_point(Vector2(0.3, 1))
	curve.add_point(Vector2(0.7, 1))
	curve.add_point(Vector2(1, 0))
	var ct := CurveTexture.new()
	ct.curve = curve
	pm.alpha_curve = ct
	mist.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(15, 4.2)
	q.center_offset = Vector3(0, 1.6, 0)
	var mm := StandardMaterial3D.new()
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	mm.billboard_keep_scale = true
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.vertex_color_use_as_albedo = true
	mm.albedo_color = Color(0.74, 0.86, 0.88, 0.085)
	mm.albedo_texture = Dressing._soft_dot()
	mm.proximity_fade_enabled = true
	mm.proximity_fade_distance = 1.2
	mm.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mm.distance_fade_min_distance = 2.0
	mm.distance_fade_max_distance = 10.0
	q.material = mm
	mist.draw_pass_1 = q
	mist.position = Vector3(0.0, 1.6, -7.0)
	add_child(mist)
