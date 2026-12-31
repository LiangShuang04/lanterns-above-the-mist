extends Node3D
## Lightweight one-shot procedural effects for the character: wall-run dust puffs,
## spirit-spring splashes and flat ripples under the feet. Built from GPUParticles3D
## and tiny unshaded quads; pooled materials, no textures loaded from disk.
## Public counters (dust_count, splash_count, ripples_spawned) let tests observe emission
## without wall-clock timing.

const DUST_COLOR := Color(0.80, 0.73, 0.62, 0.62)
const WATER_COLOR := Color(0.78, 0.92, 1.0, 0.85)
const RIPPLE_COLOR := Color(0.72, 0.90, 1.0, 0.55)
const RIPPLE_LIFE := 0.7
const MAX_RIPPLES := 10

var dust_count := 0
var splash_count := 0
var ripples_spawned := 0
var _dot: ImageTexture
var _ring: ImageTexture
var _dust_quad: QuadMesh
var _water_quad: QuadMesh
var _ripple_quad: QuadMesh
var _ripples: Array[Dictionary] = []

func _ready() -> void:
	_dot = _soft_dot()
	_ring = _ring_tex()
	_dust_quad = _quad(0.16, DUST_COLOR)
	_water_quad = _quad(0.07, WATER_COLOR)
	_ripple_quad = _quad(1.0, RIPPLE_COLOR)
	_ripple_quad.material = _ripple_material()

## A burst of soft dust pushed off a wall or the ground. `normal` is the surface normal.
func dust_puff(pos: Vector3, normal: Vector3 = Vector3.UP) -> void:
	dust_count += 1
	var dir := (normal * 0.55 + Vector3.UP * 0.45)
	if dir.length_squared() < 0.001:
		dir = Vector3.UP
	_emit(pos, dir.normalized(), 8, 0.5, 55.0, 0.35, 1.15, 2.2, 0.8, Vector3(0, -0.6, 0), _dust_quad, 1.0)

## Water droplets thrown up where a foot breaks the surface.
func splash(pos: Vector3, normal: Vector3 = Vector3.UP) -> void:
	splash_count += 1
	var dir := (Vector3.UP * 0.85 + normal * 0.25).normalized()
	_emit(pos + Vector3.UP * 0.02, dir, 10, 0.42, 48.0, 1.1, 2.6, 5.2, 0.6, Vector3(0, -9.0, 0), _water_quad, 1.0)

## Flat expanding ring lying on the water surface.
func ripple(pos: Vector3) -> void:
	if _ripple_quad == null:
		return
	if _ripples.size() >= MAX_RIPPLES:
		var old: Dictionary = _ripples.pop_front()
		var old_mesh: MeshInstance3D = old.mesh
		if is_instance_valid(old_mesh):
			old_mesh.queue_free()
	ripples_spawned += 1
	var mi := MeshInstance3D.new()
	mi.name = "Ripple"
	mi.mesh = _ripple_quad
	var mat: StandardMaterial3D = _ripple_quad.material.duplicate()
	mat.albedo_color = RIPPLE_COLOR
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos + Vector3.UP * 0.015
	mi.rotation = Vector3(-PI * 0.5, 0.0, 0.0)
	mi.scale = Vector3(0.25, 0.25, 0.25)
	_ripples.append({"mesh": mi, "mat": mat, "age": 0.0})

func _process(delta: float) -> void:
	if _ripples.is_empty():
		return
	var i := _ripples.size() - 1
	while i >= 0:
		var r: Dictionary = _ripples[i]
		r.age = float(r.age) + delta
		var u: float = float(r.age) / RIPPLE_LIFE
		var mi: MeshInstance3D = r.mesh
		if u >= 1.0 or not is_instance_valid(mi):
			if is_instance_valid(mi):
				mi.queue_free()
			_ripples.remove_at(i)
		else:
			var s := lerpf(0.25, 1.6, sqrt(u))
			mi.scale = Vector3(s, s, s)
			var mat: StandardMaterial3D = r.mat
			var c := RIPPLE_COLOR
			c.a = RIPPLE_COLOR.a * (1.0 - u)
			mat.albedo_color = c
		i -= 1

func _emit(pos: Vector3, dir: Vector3, amount: int, lifetime: float, spread: float, vmin: float, vmax: float, gravity: float, quad_scale: float, gravity_vec: Vector3, quad: QuadMesh, scale: float) -> void:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return
	var burst := GPUParticles3D.new()
	burst.name = "Puff"
	burst.one_shot = true
	burst.amount = amount
	burst.lifetime = lifetime
	burst.explosiveness = 0.92
	burst.local_coords = false
	burst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	burst.visibility_aabb = AABB(Vector3(-2.5, -2.0, -2.5), Vector3(5.0, 5.0, 5.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.12
	pm.direction = dir
	pm.spread = spread
	pm.initial_velocity_min = vmin
	pm.initial_velocity_max = vmax
	pm.gravity = gravity_vec
	pm.damping_min = 0.6
	pm.damping_max = 1.4
	pm.scale_min = 0.6 * scale
	pm.scale_max = 1.0 * scale
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.3, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.7), Color(1, 1, 1, 0)])
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	pm.color_ramp = ramp
	burst.process_material = pm
	burst.draw_pass_1 = quad
	tree.current_scene.add_child(burst)
	burst.global_position = pos
	burst.finished.connect(burst.queue_free)
	burst.emitting = true

func _quad(size: float, color: Color) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_texture = _dot
	mat.albedo_color = color
	q.material = mat
	return q

func _ripple_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_texture = _ring
	mat.albedo_color = RIPPLE_COLOR
	return mat

static func _soft_dot() -> ImageTexture:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	for y in 16:
		for x in 16:
			var d := Vector2(x - 7.5, y - 7.5).length() / 8.0
			img.set_pixel(x, y, Color(1, 1, 1, clampf(1.0 - d, 0.0, 1.0) ** 2))
	return ImageTexture.create_from_image(img)

static func _ring_tex() -> ImageTexture:
	var n := 32
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var c := Vector2((n - 1) * 0.5, (n - 1) * 0.5)
	for y in n:
		for x in n:
			var d := Vector2(x - c.x, y - c.y).length() / (n * 0.5)
			var ring := clampf(1.0 - absf(d - 0.78) / 0.16, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, ring * ring))
	return ImageTexture.create_from_image(img)
