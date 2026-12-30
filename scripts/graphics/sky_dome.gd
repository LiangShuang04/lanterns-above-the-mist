class_name SkyDome
## Builds and installs the original cultivation (xianxia) procedural sky.
## gfx-daynight drives the uniforms; this class only provides the material and a CPU tint.

const SHADER_PATH := "res://shaders/sky_cultivation.gdshader"

const DAY_HORIZON := Vector3(0.86, 0.77, 0.56)
const NIGHT_HORIZON := Vector3(0.030, 0.060, 0.088)
const GOLD_BAND := Vector3(0.98, 0.80, 0.46)
const STORM_HAZE := Vector3(0.10, 0.075, 0.16)

## Builds the sky. Returns a ShaderMaterial using res://shaders/sky_cultivation.gdshader with every uniform at its default.
static func create() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(SHADER_PATH)
	mat.set_shader_parameter("cloud_noise", _cloud_noise())
	return mat

## Convenience: puts a new Sky with that material on env (BG_SKY, incremental radiance at 256).
static func install(env: Environment) -> ShaderMaterial:
	var mat := create()
	var sky := Sky.new()
	sky.sky_material = mat
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	return mat

## Average horizon colour for the given state (CPU approximation of the shader, for fog/ambient).
static func horizon_color(sun_dir: Vector3, storm: float = 0.0) -> Color:
	var d := sun_dir.normalized() if sun_dir.length_squared() > 0.000001 else Vector3(0.0, -1.0, 0.0)
	var night := clampf(inverse_lerp(0.12, -0.12, d.y), 0.0, 1.0)
	var day := 1.0 - night
	var c := NIGHT_HORIZON * night + DAY_HORIZON * day
	# soft gold twilight band low on the horizon
	var low := exp(-d.y * d.y * 10.0)
	c += GOLD_BAND * low * 0.5 * (1.0 - 0.95 * night)
	# storm pulls it into a violet-black tribulation haze
	var haze := STORM_HAZE * (0.22 + 0.78 * day) * 0.8
	c = c.lerp(haze, smoothstep(0.0, 1.0, clampf(storm, 0.0, 1.0)) * 0.94)
	return Color(maxf(c.x, 0.0), maxf(c.y, 0.0), maxf(c.z, 0.0))

static func _cloud_noise() -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.seed = 4242
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.012
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.seamless_blend_skirt = 0.1
	tex.generate_mipmaps = true
	tex.noise = noise
	return tex
