class_name FxPuffs
extends RefCounted
## Shared soft smoke/dust puffs, thin stretched sparks, textured debris and soft mist rings
## for enemy VFX. Sprites are CC0 Kenney particle-pack glyphs already in the repo
## (assets/items/fx, listed in CREDITS.md); an assets/vfx/kenney file is preferred if present.

const PUFF_TEX_CANDIDATES := [
	"res://assets/vfx/kenney/smoke.png",
	"res://assets/vfx/kenney/smoke_04.png",
	"res://assets/items/fx/dirt_03.png",
	"res://assets/items/fx/circle_03.png",
]
const SPARK_TEX_CANDIDATES := [
	"res://assets/vfx/kenney/spark.png",
	"res://assets/vfx/kenney/star_07.png",
	"res://assets/items/fx/spark_05.png",
	"res://assets/items/fx/light_01.png",
]
const SHADER_PATH := "res://scripts/enemies/vfx/fx_puff.gdshader"
const PUFF_SIZE := 0.42
const SPARK_SIZE := Vector2(0.032, 0.10)
const DEBRIS_SIZE := Vector2(0.22, 0.18)
static var _shader: Shader
static var _tex_cache := {}
static var _mat_cache := {}
static var _chip_cache := {}

static func _pick_texture(candidates: Array) -> Texture2D:
	var key: String = str(candidates[0])
	if _tex_cache.has(key):
		return _tex_cache[key] as Texture2D
	var found: Texture2D = null
	for candidate in candidates:
		var path := str(candidate)
		if ResourceLoader.exists(path):
			found = load(path) as Texture2D
			if found != null:
				break
	_tex_cache[key] = found
	return found

static func _material(tint: Color, kind: String, size: Vector2 = Vector2(PUFF_SIZE, PUFF_SIZE)) -> ShaderMaterial:
	var key := "%s|%.4f,%.4f,%.4f,%.4f|%.3f,%.3f" % [kind, tint.r, tint.g, tint.b, tint.a, size.x, size.y]
	if _mat_cache.has(key):
		return _mat_cache[key] as ShaderMaterial
	if _shader == null:
		_shader = load(SHADER_PATH) as Shader
	var mat := ShaderMaterial.new()
	mat.shader = _shader
	mat.set_shader_parameter("tint", tint)
	var is_spark := kind == "spark"
	mat.set_shader_parameter("sprite_tex", _pick_texture(SPARK_TEX_CANDIDATES if is_spark else PUFF_TEX_CANDIDATES))
	mat.set_shader_parameter("spark", 1.0 if is_spark else 0.0)
	mat.set_shader_parameter("debris", 1.0 if kind == "debris" else 0.0)
	mat.set_shader_parameter("sprite_half", Vector2(size.x * 0.5, size.y * 0.5))
	mat.set_shader_parameter("grow", -0.25 if is_spark else (0.1 if kind == "debris" else 0.35))
	mat.set_shader_parameter("proximity_fade", 0.4)
	mat.set_shader_parameter("brightness", 1.15 if is_spark else 1.35)
	_mat_cache[key] = mat
	return mat

## Soft smoke/dust puff sprite. sphere=true keeps the SphereMesh draw pass for legacy tests;
## the shared shader billboards and softens it identically.
static func puff_mesh(tint: Color, sphere := false) -> Mesh:
	var mat := _material(tint, "puff")
	if sphere:
		var mesh := SphereMesh.new()
		mesh.radius = PUFF_SIZE * 0.5
		mesh.height = PUFF_SIZE
		mesh.radial_segments = 6
		mesh.rings = 3
		mesh.material = mat
		return mesh
	var quad := QuadMesh.new()
	quad.size = Vector2(PUFF_SIZE, PUFF_SIZE)
	quad.material = mat
	return quad

## Thin stretched spark sprite (emissive tint, elongated billboard quad).
static func spark_mesh(tint: Color) -> Mesh:
	var quad := QuadMesh.new()
	quad.size = SPARK_SIZE
	quad.material = _material(tint, "spark", SPARK_SIZE)
	return quad

static func spark_draw(tint: Color) -> Mesh:
	return spark_mesh(tint)

## Textured irregular debris sprite (wood chips, feathers, petals, leaves).
static func debris_mesh(tint: Color, size: Vector2 = DEBRIS_SIZE) -> Mesh:
	var quad := QuadMesh.new()
	quad.size = size
	quad.material = _material(tint, "debris", size)
	return quad

## Camouflaged soft cloud quad used for single-MeshInstance wisps (HookTrail etc.).
static func soft_quad_mesh(tint: Color, size: Vector2 = Vector2(2.2, 1.0), kind := "puff") -> Mesh:
	var quad := QuadMesh.new()
	quad.size = size
	quad.material = _material(tint, kind, size)
	return quad

## Irregular chipped, textured solid debris chunk (shaded via the materials library).
static func chipped_mesh(tint: Color, seed: int, size: Vector3, kind := "stone") -> ArrayMesh:
	var key := "%s|%d|%.3f,%.3f,%.3f|%.2f,%.2f,%.2f" % [kind, seed, size.x, size.y, size.z, tint.r, tint.g, tint.b]
	if _chip_cache.has(key):
		return _chip_cache[key] as ArrayMesh
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.5
	cyl.bottom_radius = 0.5
	cyl.height = 1.0
	cyl.radial_segments = 7
	cyl.rings = 3
	var arrays: Array = cyl.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var noise_map := {}
	var chip := 0.16
	for i in verts.size():
		var v := verts[i]
		var gkey := Vector3i(roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0))
		if not noise_map.has(gkey):
			var r := RandomNumberGenerator.new()
			r.seed = seed * 7919 + gkey.x * 31 + gkey.y * 17 + gkey.z * 13
			noise_map[gkey] = Vector3(r.randf_range(-1.0, 1.0), r.randf_range(-1.0, 1.0), r.randf_range(-1.0, 1.0))
		var n: Vector3 = noise_map[gkey]
		var radial := (v.x * v.x + v.z * v.z) / 0.25
		var scale_radial := 1.0 + n.x * chip * (0.35 + radial)
		var edge := absf(v.y) * 1.2
		scale_radial -= edge * chip * 0.7 * absf(n.z)
		verts[i] = Vector3(v.x * scale_radial, v.y * (1.0 + n.y * chip * 0.4), v.z * scale_radial) * size
	arrays[Mesh.ARRAY_VERTEX] = verts
	var st := SurfaceTool.new()
	st.create_from_arrays(arrays)
	st.generate_normals()
	var mesh := st.commit()
	var mat: Material = null
	if ResourceLoader.exists("res://scripts/graphics/materials.gd"):
		mat = Materials.get_material(kind, tint, false, 1.0)
	if mat == null:
		var fallback := StandardMaterial3D.new()
		fallback.albedo_color = tint
		fallback.roughness = 0.95
		mat = fallback
	mesh.surface_set_material(0, mat)
	_chip_cache[key] = mesh
	return mesh

## Soft expanding ring of mist/dust puffs (replaces solid torus death rings).
static func soft_ring(parent: Node3D, pos: Vector3, radius: float, tint: Color, amount := 28, lifetime := 1.5) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = maxi(amount, 4)
	p.lifetime = lifetime
	p.one_shot = true
	p.explosiveness = 0.8
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	m.emission_ring_axis = Vector3.UP
	m.emission_ring_radius = maxf(radius, 0.1)
	m.emission_ring_inner_radius = maxf(radius * 0.65, 0.05)
	m.emission_ring_height = 0.28
	m.emission_ring_cone_angle = 12.0
	m.direction = Vector3(0, 1, 0)
	m.spread = 60.0
	m.initial_velocity_min = 0.1
	m.initial_velocity_max = 0.45
	m.gravity = Vector3(0, 0.12, 0)
	m.damping_min = 0.5
	m.damping_max = 1.2
	m.scale_min = 0.9
	m.scale_max = 1.5
	p.process_material = m
	p.draw_pass_1 = puff_mesh(tint)
	p.position = pos
	parent.add_child(p)
	p.emitting = true
	return p
