class_name GroundMark
extends RefCounted
## One shared helper for enemy telegraph ground marks: one NoiseTexture2D (FastNoiseLite)
## shared by every mark, lit cracked-earth material, broken-crack rims, advancing fill/front
## and progress tween to the hit.

const SHADER := preload("res://scripts/enemies/vfx/telegraph_ground.gdshader")
static var _noise_tex: NoiseTexture2D

static func noise_texture() -> NoiseTexture2D:
	if _noise_tex == null:
		var n := FastNoiseLite.new()
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.frequency = 0.045
		n.fractal_type = FastNoiseLite.FRACTAL_FBM
		n.fractal_octaves = 3
		var tex := NoiseTexture2D.new()
		tex.width = 256
		tex.height = 256
		tex.seamless = true
		tex.noise = n
		_noise_tex = tex
	return _noise_tex

static func material(tint: Color, alpha: float, shape := 0, origin := Vector3.ZERO, dir := Vector3.FORWARD, extent := 1.0, half_extent := 1.0, is_fill := false, root: Node3D = null, duration := 0.0, frost := false) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("tint", tint)
	mat.set_shader_parameter("base_alpha", alpha)
	mat.set_shader_parameter("progress", 0.0)
	mat.set_shader_parameter("shape", shape)
	mat.set_shader_parameter("origin_xz", Vector2(origin.x, origin.z))
	var axis := Vector2(dir.x, dir.z)
	mat.set_shader_parameter("axis_xz", axis.normalized() if axis.length_squared() > 0.0001 else Vector2(0.0, -1.0))
	mat.set_shader_parameter("extent", maxf(extent, 0.01))
	mat.set_shader_parameter("half_extent", maxf(half_extent, 0.01))
	mat.set_shader_parameter("is_fill", 1.0 if is_fill else 0.0)
	mat.set_shader_parameter("frost", 1.0 if frost else 0.0)
	mat.set_shader_parameter("noise_tex", noise_texture())
	if root != null and root.is_inside_tree() and duration > 0.0:
		var tw := root.create_tween()
		tw.tween_property(mat, "shader_parameter/progress", 1.0, duration).set_trans(Tween.TRANS_LINEAR)
	return mat
