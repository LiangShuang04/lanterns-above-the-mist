class_name SpellVFX
extends Node3D
## Pooled, shader + particle driven spell visuals. Every material, mesh, Kenney-texture
## particle emitter, light, impact decal and GPUParticles3D burst slot is built once in
## prewarm(); casting only moves, restarts and re-tints pooled nodes (no node creation at
## cast time). Additive HDR shaders for the spell body, alpha-blended physically moving
## smoke/dust/droplets, four pooled OmniLight3D flashes and sixteen pooled Decals that
## fade over 6-10 s on the surface found by a downward raycast.

const SHADER_FLAME := preload("res://scripts/combat/spell_flame.gdshader")
const SHADER_ICE := preload("res://scripts/combat/spell_ice.gdshader")
const SHADER_ROCK := preload("res://scripts/combat/spell_rock.gdshader")
const SHADER_LIGHTNING := preload("res://scripts/combat/spell_lightning.gdshader")
const SHADER_WATER := preload("res://scripts/combat/spell_water.gdshader")
const SHADER_RIPPLE := preload("res://scripts/combat/spell_ripple.gdshader")

const KENNEY_DIR := "res://assets/vfx/kenney/"

const ELEMENT_COLORS := {
	"fire": Color(1.0, 0.45, 0.12),
	"ice": Color(0.55, 0.88, 1.0),
	"earth": Color(0.95, 0.65, 0.25),
	"lightning": Color(0.78, 0.68, 1.0),
	"water": Color(0.3, 0.9, 0.82),
}
const ELEMENT_KINDS := {
	"fire": ["ember", "smoke"],
	"ice": ["frost", "mist"],
	"earth": ["rock", "dust"],
	"lightning": ["spark"],
	"water": ["spray", "drop", "foam"],
}
const CAST_KINDS := {
	"fire": "cast_ember",
	"ice": "cast_frost",
	"earth": "cast_rock",
	"lightning": "cast_spark",
	"water": "cast_spray",
}
const POOL_SIZES := {
	"sparrow": 12, "needle": 14, "pillar": 12, "bolt": 30, "bell": 3, "pulse": 24,
}
const BURST_POOL := 6
const CAST_POOL := 2
const LIGHT_POOL := 4
const MARK_POOL := 16
const MARK_LIFETIME := {
	"fire": 7.0, "ice": 8.5, "earth": 9.0, "lightning": 6.5, "water": 8.0,
}
const MARK_ALPHA := {
	"fire": 0.95, "ice": 0.9, "earth": 0.95, "lightning": 0.95, "water": 0.85,
}
const MARK_SIZE := {
	"fire": 3.4, "ice": 3.8, "earth": 3.2, "lightning": 3.6, "water": 4.0,
}
const MARK_EMISSION := {
	"fire": 2.2, "ice": 0.8, "earth": 0.5, "lightning": 2.2, "water": 0.0,
}
const LIGHT_LIFE_CAST := 0.3
const LIGHT_LIFE_IMPACT := 0.42
const LIGHT_ENERGY_CAST := 2.2
const LIGHT_ENERGY_IMPACT := 5.5
const LIGHT_RANGE_CAST := 4.5
const LIGHT_RANGE_IMPACT := 8.0
const CUTOFF_DIST := 55.0
const BOLT_WIDTH := 0.26
const BELL_MAX_RADIUS := 3.5
const BELL_MAX_ALPHA := 0.35

var _pools: Dictionary = {}
var _free: Dictionary = {}
var _effects: Array = []
var _rng := RandomNumberGenerator.new()
var _mark_rng := RandomNumberGenerator.new()
var _soft_tex: GradientTexture2D
var _crack_albedo: ImageTexture
var _crack_emission: ImageTexture
var _crack_violet: ImageTexture
var _mark_tex: Dictionary = {}
var _mark_emit_tex: Dictionary = {}
var _tex: Dictionary = {}
var _tex_frames: Dictionary = {}
var _specs: Dictionary = {}
var _burst_slots: Dictionary = {}
var _burst_cursor: Dictionary = {}
var _cast_slots: Dictionary = {}
var _cast_cursor: Dictionary = {}
var _lights: Array[OmniLight3D] = []
var _light_left: Array[float] = []
var _light_life: Array[float] = []
var _light_base: Array[float] = []
var _marks: Array[Decal] = []
var _mark_left: Array[float] = []
var _mark_life: Array[float] = []
var _mark_alpha: Array[float] = []
var _mark_emit: Array[float] = []
var _spark_ground: GPUParticlesCollisionBox3D
var _ray := PhysicsRayQueryParameters3D.new()
var _flame_mat: ShaderMaterial
var _ice_mat: ShaderMaterial
var _rock_mat: ShaderMaterial
var _bolt_mat: ShaderMaterial
var _bird_mesh: ArrayMesh
var _needle_mesh: ArrayMesh
var _rock_mesh: ArrayMesh
var _bolt_mesh: ArrayMesh
var _bell_mesh: ArrayMesh
var _ring_mesh: ArrayMesh
var _flare_quad: QuadMesh
var _grad_fire: Gradient
var _grad_ice: Gradient

func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	_rng.seed = 4242
	_mark_rng.seed = 7331
	_soft_tex = _make_soft_texture()
	_crack_albedo = _make_crack_texture(true)
	_crack_emission = _make_crack_texture(false)
	_crack_violet = _make_crack_texture(false, Color(0.72, 0.58, 1.0, 0.95))
	_build_textures()
	_build_mark_textures()
	_build_materials()
	_build_meshes()
	prewarm()

func _build_materials() -> void:
	_flame_mat = ShaderMaterial.new()
	_flame_mat.shader = SHADER_FLAME
	_ice_mat = ShaderMaterial.new()
	_ice_mat.shader = SHADER_ICE
	_rock_mat = ShaderMaterial.new()
	_rock_mat.shader = SHADER_ROCK
	_bolt_mat = ShaderMaterial.new()
	_bolt_mat.shader = SHADER_LIGHTNING
	_grad_fire = _gradient(Color(1.0, 0.58, 0.16, 0.85), Color(1.0, 0.25, 0.05, 0.0))
	_grad_ice = _gradient(Color(0.7, 0.94, 1.0, 0.75), Color(0.35, 0.75, 1.0, 0.0))

func _build_meshes() -> void:
	_bird_mesh = _make_bird_mesh()
	_needle_mesh = _make_needle_mesh()
	_rock_mesh = _make_rock_mesh()
	_bolt_mesh = _make_bolt_mesh()
	_bell_mesh = _make_bell_mesh()
	_ring_mesh = _make_ring_mesh()
	_flare_quad = QuadMesh.new()
	_flare_quad.size = Vector2(1.0, 1.0)

# --- Kenney particle atlases (two-frame flipbooks) -----------------------------

func _build_textures() -> void:
	var sets := {
		"flame": ["flame_05.png", "fire_01.png"],
		"spark": ["spark_01.png", "spark_04.png"],
		"smoke": ["smoke_04.png", "smoke_07.png"],
		"mist": ["smoke_01.png", "smoke_04.png"],
		"star": ["star_04.png", "circle_05.png"],
		"dirt": ["dirt_01.png", "dirt_02.png"],
		"spray": ["slash_02.png", "circle_05.png"],
		"drop": ["circle_05.png", "light_01.png"],
	}
	for key in sets:
		var pair: Array = sets[key]
		var atlas := _make_atlas(KENNEY_DIR + str(pair[0]), KENNEY_DIR + str(pair[1]))
		if atlas != null:
			_tex[key] = atlas
			_tex_frames[key] = 2
		else:
			_tex[key] = _soft_tex
			_tex_frames[key] = 1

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
	return img

## The CC0 Kenney sheets are colour on an opaque black background. Two-frame atlases need a
## real alpha falloff, so when the source carries no transparency derive alpha from luminance
## (white shape keeps the particle colour tint, black background becomes fully transparent).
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

func _make_atlas(path_a: String, path_b: String) -> ImageTexture:
	var ia := _image_of(path_a)
	var ib := _image_of(path_b)
	if ia == null or ib == null:
		return null
	var w := maxi(ia.get_width(), 1)
	var h := maxi(ia.get_height(), 1)
	if ia.get_width() != w or ia.get_height() != h:
		ia.resize(w, h, Image.INTERPOLATE_BILINEAR)
	if ib.get_width() != w or ib.get_height() != h:
		ib.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var out := Image.create(w * 2, h, false, Image.FORMAT_RGBA8)
	out.blit_rect(ia, Rect2i(0, 0, w, h), Vector2i(0, 0))
	out.blit_rect(ib, Rect2i(0, 0, w, h), Vector2i(w, 0))
	return ImageTexture.create_from_image(out)

# --- prewarm ------------------------------------------------------------------

func prewarm() -> void:
	for kind in POOL_SIZES:
		_pools[kind] = []
		_free[kind] = []
		for i in int(POOL_SIZES[kind]):
			var item: Node3D
			match str(kind):
				"sparrow": item = _make_sparrow()
				"needle": item = _make_needle()
				"pillar": item = _make_pillar()
				"bolt": item = _make_bolt()
				"bell": item = _make_bell()
				_: item = _make_pulse()
			item.name = "%s%02d" % [str(kind).capitalize(), i]
			item.visible = false
			item.set_meta("pool_kind", str(kind))
			add_child(item)
			_pools[kind].append(item)
			_free[kind].append(item)
	for element in ELEMENT_KINDS:
		var slots: Array = []
		for i in BURST_POOL:
			var root := Node3D.new()
			root.name = "Burst_%s_%02d" % [str(element), i]
			root.set_meta("element", str(element))
			add_child(root)
			var ems: Array = []
			for kind in ELEMENT_KINDS[element]:
				ems.append(_add_emitter(root, str(kind)))
			root.set_meta("emitters", ems)
			slots.append({"root": root, "emitters": ems})
		_burst_slots[element] = slots
		_burst_cursor[element] = 0
	for element in CAST_KINDS:
		var cast_slots: Array = []
		for i in CAST_POOL:
			var croot := Node3D.new()
			croot.name = "Cast_%s_%02d" % [str(element), i]
			croot.set_meta("element", str(element))
			add_child(croot)
			var cems: Array = [_add_emitter(croot, str(CAST_KINDS[element]))]
			croot.set_meta("emitters", cems)
			cast_slots.append({"root": croot, "emitters": cems})
		_cast_slots[element] = cast_slots
		_cast_cursor[element] = 0
	for i in LIGHT_POOL:
		var light := OmniLight3D.new()
		light.name = "SpellLight%02d" % i
		light.light_color = Color.WHITE
		light.light_energy = 0.0
		light.omni_range = 4.0
		light.shadow_enabled = false
		light.visible = false
		add_child(light)
		_lights.append(light)
		_light_left.append(0.0)
		_light_life.append(0.3)
		_light_base.append(0.0)
	_spark_ground = GPUParticlesCollisionBox3D.new()
	_spark_ground.name = "SparkGround"
	_spark_ground.size = Vector3(14.0, 0.2, 14.0)
	_spark_ground.position = Vector3(0.0, -100.0, 0.0)
	add_child(_spark_ground)
	_build_marks()

func _build_marks() -> void:
	for i in MARK_POOL:
		var d := Decal.new()
		d.name = "Mark%02d" % i
		d.size = Vector3(2.0, 1.0, 2.0)
		d.albedo_mix = 1.0
		d.normal_fade = 0.5
		d.upper_fade = 0.3
		d.lower_fade = 0.3
		d.texture_albedo = _mark_tex["fire"]
		d.texture_emission = _mark_emit_tex["fire"]
		d.emission_energy = 0.0
		d.modulate = Color(1, 1, 1, 0)
		d.visible = false
		d.set_meta("mark_element", "")
		add_child(d)
		_marks.append(d)
		_mark_left.append(0.0)
		_mark_life.append(1.0)
		_mark_alpha.append(1.0)
		_mark_emit.append(0.0)

# --- particle specs -----------------------------------------------------------

func _make_spec(kind: String) -> Dictionary:
	var s := {}
	match kind:
		"ember":
			s = {
				"tex": "flame", "additive": true, "color": Color(2.4, 0.95, 0.3, 1.0),
				"amount": 44, "lifetime": 1.2, "one_shot": true, "explosiveness": 0.88,
				"shape": "sphere", "radius": 0.35, "dir": Vector3.UP, "spread": 65.0,
				"vel_min": 0.6, "vel_max": 2.6, "gravity": Vector3(0.0, 1.1, 0.0),
				"scale_min": 0.08, "scale_max": 0.2, "damp_min": 0.4, "damp_max": 0.9,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -90.0, "angvel_max": 90.0,
				"turb": 1.8, "turb_scale": 1.1, "ramp": "fade_out", "collision": false, "bounce": 0.0,
			}
		"smoke":
			s = {
				"tex": "smoke", "additive": false, "color": Color(0.38, 0.33, 0.28, 0.3),
				"amount": 20, "lifetime": 1.7, "one_shot": true, "explosiveness": 0.8,
				"shape": "sphere", "radius": 0.3, "dir": Vector3.UP, "spread": 35.0,
				"vel_min": 0.5, "vel_max": 1.3, "gravity": Vector3(0.0, 0.4, 0.0),
				"scale_min": 0.5, "scale_max": 1.05, "damp_min": 0.4, "damp_max": 0.8,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -18.0, "angvel_max": 18.0,
				"turb": 0.6, "turb_scale": 1.0, "ramp": "fade_in_out", "collision": false, "bounce": 0.0,
				"grow": true,
			}
		"frost":
			s = {
				"tex": "star", "additive": true, "color": Color(0.85, 1.0, 1.0, 1.0),
				"amount": 48, "lifetime": 1.3, "one_shot": true, "explosiveness": 0.88,
				"shape": "sphere", "radius": 0.38, "dir": Vector3.UP, "spread": 80.0,
				"vel_min": 0.8, "vel_max": 2.4, "gravity": Vector3(0.0, -3.6, 0.0),
				"scale_min": 0.06, "scale_max": 0.16, "damp_min": 0.1, "damp_max": 0.3,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -110.0, "angvel_max": 110.0,
				"turb": 0.9, "turb_scale": 1.4, "ramp": "fade_out", "collision": false, "bounce": 0.0,
			}
		"mist":
			s = {
				"tex": "mist", "additive": false, "color": Color(0.62, 0.86, 1.0, 0.34),
				"amount": 18, "lifetime": 1.8, "one_shot": true, "explosiveness": 0.7,
				"shape": "box", "box": Vector3(0.7, 0.06, 0.7), "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 0.15, "vel_max": 0.55, "gravity": Vector3(0.0, -0.05, 0.0),
				"scale_min": 0.7, "scale_max": 1.4, "damp_min": 0.8, "damp_max": 1.2,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -12.0, "angvel_max": 12.0,
				"turb": 0.25, "turb_scale": 1.6, "ramp": "fade_in_out", "collision": false, "bounce": 0.0,
				"grow": true,
			}
		"rock":
			s = {
				"tex": "dirt", "additive": false, "color": Color(0.46, 0.36, 0.24, 1.0),
				"amount": 36, "lifetime": 1.0, "one_shot": true, "explosiveness": 0.88,
				"shape": "sphere", "radius": 0.35, "dir": Vector3.UP, "spread": 55.0,
				"vel_min": 2.2, "vel_max": 4.8, "gravity": Vector3(0.0, -9.8, 0.0),
				"scale_min": 0.1, "scale_max": 0.26, "damp_min": 0.1, "damp_max": 0.2,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -420.0, "angvel_max": 420.0,
				"turb": 0.3, "turb_scale": 1.0, "ramp": "fade_slow", "collision": true, "bounce": 0.3,
			}
		"dust":
			s = {
				"tex": "smoke", "additive": false, "color": Color(0.52, 0.44, 0.33, 0.42),
				"amount": 22, "lifetime": 1.9, "one_shot": true, "explosiveness": 0.7,
				"shape": "sphere", "radius": 0.45, "dir": Vector3.UP, "spread": 70.0,
				"vel_min": 0.5, "vel_max": 1.3, "gravity": Vector3(0.0, -0.15, 0.0),
				"scale_min": 0.55, "scale_max": 1.1, "damp_min": 0.9, "damp_max": 1.4,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -15.0, "angvel_max": 15.0,
				"turb": 0.35, "turb_scale": 1.2, "ramp": "fade_in_out", "collision": false, "bounce": 0.0,
				"grow": true,
			}
		"spark":
			s = {
				"tex": "spark", "additive": true, "color": Color(2.6, 2.0, 3.4, 1.0),
				"amount": 48, "lifetime": 1.1, "one_shot": true, "explosiveness": 0.92,
				"shape": "sphere", "radius": 0.3, "dir": Vector3.UP, "spread": 75.0,
				"vel_min": 2.6, "vel_max": 6.2, "gravity": Vector3(0.0, -9.8, 0.0),
				"scale_min": 0.07, "scale_max": 0.18, "damp_min": 0.05, "damp_max": 0.15,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -140.0, "angvel_max": 140.0,
				"turb": 0.6, "turb_scale": 1.5, "ramp": "fade_out", "collision": true, "bounce": 0.55,
			}
		"spray":
			s = {
				"tex": "spray", "additive": true, "color": Color(0.7, 1.8, 1.8, 1.0),
				"amount": 36, "lifetime": 1.0, "one_shot": true, "explosiveness": 0.88,
				"shape": "sphere", "radius": 0.45, "dir": Vector3.UP, "spread": 80.0,
				"vel_min": 1.6, "vel_max": 3.6, "gravity": Vector3(0.0, -5.5, 0.0),
				"scale_min": 0.09, "scale_max": 0.22, "damp_min": 0.4, "damp_max": 0.7,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -70.0, "angvel_max": 70.0,
				"turb": 0.4, "turb_scale": 1.2, "ramp": "fade_out", "collision": false, "bounce": 0.0,
			}
		"drop":
			s = {
				"tex": "drop", "additive": false, "color": Color(0.62, 0.93, 0.98, 0.9),
				"amount": 30, "lifetime": 1.2, "one_shot": true, "explosiveness": 0.85,
				"shape": "sphere", "radius": 0.45, "dir": Vector3.UP, "spread": 60.0,
				"vel_min": 0.8, "vel_max": 2.4, "gravity": Vector3(0.0, -9.8, 0.0),
				"scale_min": 0.05, "scale_max": 0.11, "damp_min": 0.0, "damp_max": 0.1,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -20.0, "angvel_max": 20.0,
				"turb": 0.0, "turb_scale": 1.0, "ramp": "fade_slow", "collision": false, "bounce": 0.0,
			}
		"foam":
			s = {
				"tex": "mist", "additive": false, "color": Color(0.85, 0.98, 1.0, 0.34),
				"amount": 16, "lifetime": 1.4, "one_shot": true, "explosiveness": 0.65,
				"shape": "box", "box": Vector3(1.0, 0.05, 1.0), "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 0.3, "vel_max": 1.0, "gravity": Vector3(0.0, -0.1, 0.0),
				"scale_min": 0.5, "scale_max": 1.0, "damp_min": 0.9, "damp_max": 1.3,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -10.0, "angvel_max": 10.0,
				"turb": 0.2, "turb_scale": 1.6, "ramp": "fade_in_out", "collision": false, "bounce": 0.0,
				"grow": true,
			}
		"cast_ember":
			s = {
				"tex": "flame", "additive": true, "color": Color(2.0, 0.8, 0.28, 1.0),
				"amount": 6, "lifetime": 0.6, "one_shot": true, "explosiveness": 0.9,
				"shape": "sphere", "radius": 0.1, "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 0.2, "vel_max": 0.9, "gravity": Vector3(0.0, 0.5, 0.0),
				"scale_min": 0.04, "scale_max": 0.09, "damp_min": 0.3, "damp_max": 0.6,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -90.0, "angvel_max": 90.0,
				"turb": 0.6, "turb_scale": 1.3, "ramp": "fade_out", "collision": false, "bounce": 0.0,
			}
		"cast_frost":
			s = {
				"tex": "star", "additive": true, "color": Color(0.75, 0.95, 1.0, 0.9),
				"amount": 7, "lifetime": 0.7, "one_shot": true, "explosiveness": 0.9,
				"shape": "sphere", "radius": 0.1, "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 0.2, "vel_max": 0.8, "gravity": Vector3(0.0, -1.0, 0.0),
				"scale_min": 0.04, "scale_max": 0.09, "damp_min": 0.2, "damp_max": 0.4,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -80.0, "angvel_max": 80.0,
				"turb": 0.4, "turb_scale": 1.4, "ramp": "fade_out", "collision": false, "bounce": 0.0,
			}
		"cast_rock":
			s = {
				"tex": "dirt", "additive": false, "color": Color(0.5, 0.4, 0.28, 0.95),
				"amount": 6, "lifetime": 0.7, "one_shot": true, "explosiveness": 0.9,
				"shape": "sphere", "radius": 0.1, "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 0.8, "vel_max": 1.8, "gravity": Vector3(0.0, -6.0, 0.0),
				"scale_min": 0.06, "scale_max": 0.14, "damp_min": 0.1, "damp_max": 0.2,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -300.0, "angvel_max": 300.0,
				"turb": 0.0, "turb_scale": 1.0, "ramp": "fade_slow", "collision": false, "bounce": 0.0,
			}
		"cast_spark":
			s = {
				"tex": "spark", "additive": true, "color": Color(1.9, 1.5, 2.6, 1.0),
				"amount": 8, "lifetime": 0.45, "one_shot": true, "explosiveness": 0.9,
				"shape": "sphere", "radius": 0.1, "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 0.8, "vel_max": 2.2, "gravity": Vector3(0.0, -4.0, 0.0),
				"scale_min": 0.04, "scale_max": 0.1, "damp_min": 0.2, "damp_max": 0.5,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -120.0, "angvel_max": 120.0,
				"turb": 0.4, "turb_scale": 1.5, "ramp": "fade_out", "collision": false, "bounce": 0.0,
			}
		"cast_spray":
			s = {
				"tex": "spray", "additive": true, "color": Color(0.6, 1.6, 1.6, 0.95),
				"amount": 7, "lifetime": 0.55, "one_shot": true, "explosiveness": 0.9,
				"shape": "sphere", "radius": 0.1, "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 0.4, "vel_max": 1.2, "gravity": Vector3(0.0, -3.0, 0.0),
				"scale_min": 0.05, "scale_max": 0.11, "damp_min": 0.3, "damp_max": 0.6,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -60.0, "angvel_max": 60.0,
				"turb": 0.2, "turb_scale": 1.2, "ramp": "fade_out", "collision": false, "bounce": 0.0,
			}
		"ember_trail":
			s = {
				"tex": "flame", "additive": true, "color": Color(2.0, 0.78, 0.26, 1.0),
				"amount": 14, "lifetime": 0.55, "one_shot": false, "explosiveness": 0.0,
				"shape": "sphere", "radius": 0.06, "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 0.2, "vel_max": 0.9, "gravity": Vector3(0.0, 0.7, 0.0),
				"scale_min": 0.04, "scale_max": 0.1, "damp_min": 0.3, "damp_max": 0.7,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -90.0, "angvel_max": 90.0,
				"turb": 1.2, "turb_scale": 1.2, "ramp": "fade_out", "collision": false, "bounce": 0.0,
			}
		"smoke_trail":
			s = {
				"tex": "smoke", "additive": false, "color": Color(0.35, 0.31, 0.27, 0.26),
				"amount": 8, "lifetime": 0.9, "one_shot": false, "explosiveness": 0.2,
				"shape": "sphere", "radius": 0.05, "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 0.1, "vel_max": 0.4, "gravity": Vector3(0.0, 0.35, 0.0),
				"scale_min": 0.18, "scale_max": 0.36, "damp_min": 0.3, "damp_max": 0.6,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -15.0, "angvel_max": 15.0,
				"turb": 0.3, "turb_scale": 1.0, "ramp": "fade_in_out", "collision": false, "bounce": 0.0,
				"grow": true,
			}
		"frost_trail":
			s = {
				"tex": "star", "additive": true, "color": Color(0.72, 0.94, 1.0, 0.9),
				"amount": 16, "lifetime": 0.5, "one_shot": false, "explosiveness": 0.0,
				"shape": "sphere", "radius": 0.07, "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 0.1, "vel_max": 0.5, "gravity": Vector3(0.0, -1.2, 0.0),
				"scale_min": 0.03, "scale_max": 0.08, "damp_min": 0.2, "damp_max": 0.5,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -80.0, "angvel_max": 80.0,
				"turb": 0.5, "turb_scale": 1.3, "ramp": "fade_out", "collision": false, "bounce": 0.0,
			}
		"mist_trail":
			s = {
				"tex": "mist", "additive": false, "color": Color(0.55, 0.8, 0.95, 0.35),
				"amount": 8, "lifetime": 0.8, "one_shot": false, "explosiveness": 0.1,
				"shape": "sphere", "radius": 0.07, "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 0.1, "vel_max": 0.4, "gravity": Vector3(0.0, -0.1, 0.0),
				"scale_min": 0.12, "scale_max": 0.28, "damp_min": 0.6, "damp_max": 1.0,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -12.0, "angvel_max": 12.0,
				"turb": 0.2, "turb_scale": 1.4, "ramp": "fade_in_out", "collision": false, "bounce": 0.0,
				"grow": true,
			}
		_:
			s = {
				"tex": "spark", "additive": true, "color": Color(1.5, 1.2, 0.9, 1.0),
				"amount": 12, "lifetime": 0.5, "one_shot": true, "explosiveness": 0.9,
				"shape": "sphere", "radius": 0.2, "dir": Vector3.UP, "spread": 180.0,
				"vel_min": 1.0, "vel_max": 3.0, "gravity": Vector3(0.0, -4.0, 0.0),
				"scale_min": 0.05, "scale_max": 0.13, "damp_min": 0.3, "damp_max": 0.8,
				"angle_min": 0.0, "angle_max": 360.0, "angvel_min": -60.0, "angvel_max": 60.0,
				"turb": 0.0, "turb_scale": 1.0, "ramp": "fade_out", "collision": false, "bounce": 0.0,
			}
	var tex_key := str(s.get("tex", "spark"))
	var tex: Texture2D = _tex.get(tex_key, _soft_tex)
	var hframes := int(_tex_frames.get(tex_key, 1))
	if tex == null:
		tex = _soft_tex
		hframes = 1
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if bool(s.get("additive", true)) else BaseMaterial3D.BLEND_MODE_MIX
	mat.albedo_texture = tex
	mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
	mat.vertex_color_use_as_albedo = true
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.disable_receive_shadows = true
	mat.particles_anim_h_frames = hframes
	mat.particles_anim_v_frames = 1
	mat.particles_anim_loop = true
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.material = mat
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX if str(s.get("shape", "sphere")) == "box" else ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	if pm.emission_shape == ParticleProcessMaterial.EMISSION_SHAPE_BOX:
		pm.emission_box_extents = s.get("box", Vector3(0.4, 0.05, 0.4))
	else:
		pm.emission_sphere_radius = float(s.get("radius", 0.2))
	pm.direction = s.get("dir", Vector3.UP)
	pm.spread = float(s.get("spread", 60.0))
	pm.initial_velocity_min = float(s.get("vel_min", 0.5))
	pm.initial_velocity_max = float(s.get("vel_max", 1.5))
	pm.gravity = s.get("gravity", Vector3.ZERO)
	pm.scale_min = float(s.get("scale_min", 0.05))
	pm.scale_max = float(s.get("scale_max", 0.12))
	pm.damping_min = float(s.get("damp_min", 0.3))
	pm.damping_max = float(s.get("damp_max", 0.8))
	pm.angle_min = float(s.get("angle_min", 0.0))
	pm.angle_max = float(s.get("angle_max", 360.0))
	pm.angular_velocity_min = float(s.get("angvel_min", -40.0))
	pm.angular_velocity_max = float(s.get("angvel_max", 40.0))
	pm.color = s.get("color", Color.WHITE)
	pm.color_ramp = _ramp_texture(str(s.get("ramp", "fade_out")))
	if bool(s.get("grow", false)):
		pm.scale_curve = _curve_texture([Vector2(0.0, 0.55), Vector2(1.0, 1.45)])
	var turb := float(s.get("turb", 0.0))
	if turb > 0.0:
		pm.turbulence_enabled = true
		pm.turbulence_noise_strength = turb
		pm.turbulence_noise_scale = float(s.get("turb_scale", 1.0))
		pm.turbulence_influence_min = 0.2
		pm.turbulence_influence_max = 1.0
	pm.set("anim_offset_min", 0.0)
	pm.set("anim_offset_max", float(maxi(hframes - 1, 0)))
	pm.set("anim_speed_min", 1.0 if hframes > 1 else 0.0)
	pm.set("anim_speed_max", 3.0 if hframes > 1 else 0.0)
	if bool(s.get("collision", false)):
		pm.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
		pm.collision_bounce = float(s.get("bounce", 0.4))
		pm.collision_friction = 0.3
	return {
		"process": pm, "quad": quad, "amount": int(s.get("amount", 12)),
		"lifetime": float(s.get("lifetime", 0.6)), "one_shot": bool(s.get("one_shot", true)),
		"explosiveness": float(s.get("explosiveness", 0.9)),
		"collision": bool(s.get("collision", false)), "kind": kind,
	}

func _add_emitter(parent: Node3D, kind: String) -> GPUParticles3D:
	if not _specs.has(kind):
		_specs[kind] = _make_spec(kind)
	var sp: Dictionary = _specs[kind]
	var p := GPUParticles3D.new()
	p.amount = int(sp.amount)
	p.lifetime = float(sp.lifetime)
	p.one_shot = bool(sp.one_shot)
	p.explosiveness = float(sp.explosiveness)
	p.randomness = 0.55
	p.local_coords = false
	p.emitting = false
	p.fixed_fps = 30
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_range_end = CUTOFF_DIST
	p.visibility_aabb = AABB(Vector3(-20, -12, -20), Vector3(40, 30, 40))
	p.process_material = sp.process
	p.draw_pass_1 = sp.quad
	if bool(sp.collision):
		p.collision_base_size = 0.05
	p.set_meta("emitter_kind", kind)
	parent.add_child(p)
	return p

func _add_kinds_emitters(parent: Node3D, kinds: Array) -> Array:
	var ems: Array = []
	for kind in kinds:
		ems.append(_add_emitter(parent, str(kind)))
	parent.set_meta("emitters", ems)
	return ems

func _ramp_texture(kind: String) -> GradientTexture1D:
	var g := Gradient.new()
	match kind:
		"fade_in_out":
			g.offsets = PackedFloat32Array([0.0, 0.2, 0.7, 1.0])
			g.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0.85), Color(1, 1, 1, 0)])
		"fade_slow":
			g.set_color(0, Color(1, 1, 1, 1))
			g.set_color(g.get_point_count() - 1, Color(1, 1, 1, 0))
			g.set_offset(g.get_point_count() - 1, 0.95)
		_:
			g.set_color(0, Color(1, 1, 1, 1))
			g.set_color(g.get_point_count() - 1, Color(1, 1, 1, 0))
			g.set_offset(g.get_point_count() - 1, 0.85)
	var t := GradientTexture1D.new()
	t.gradient = g
	return t

func _curve_texture(points: Array) -> CurveTexture:
	var curve := Curve.new()
	curve.min_value = 0.0
	curve.max_value = 1.0
	for p in points:
		curve.add_point(p)
	var tex := CurveTexture.new()
	tex.curve = curve
	return tex

# --- pooling -----------------------------------------------------------------

func _take(kind: String) -> Node3D:
	var free: Array = _free.get(kind, [])
	if not free.is_empty():
		var item: Node3D = free.pop_back()
		item.visible = true
		return item
	var pool: Array = _pools.get(kind, [])
	if pool.is_empty():
		return null
	var old: Node3D = pool[0]
	_drop_effects_of(old)
	old.visible = true
	return old

func _release_node(kind: String, node: Node3D) -> void:
	if node == null or not is_instance_valid(node):
		return
	node.visible = false
	if node.has_meta("trail"):
		var trail = node.get_meta("trail")
		if trail:
			trail.emitting = false
	_stop_emitters(node)
	var free: Array = _free.get(kind, [])
	if free != null and not free.has(node):
		free.append(node)

func _start_emitters(node: Node3D) -> void:
	if node == null or not node.has_meta("emitters"):
		return
	var ems = node.get_meta("emitters")
	if not (ems is Array):
		return
	for raw in ems:
		var em := raw as GPUParticles3D
		if em != null and is_instance_valid(em):
			em.restart()
			em.emitting = true

func _stop_emitters(node: Node3D) -> void:
	if node == null or not node.has_meta("emitters"):
		return
	var ems = node.get_meta("emitters")
	if not (ems is Array):
		return
	for raw in ems:
		var em := raw as GPUParticles3D
		if em != null and is_instance_valid(em):
			em.emitting = false

func _drop_effects_of(node: Node3D) -> void:
	for i in range(_effects.size() - 1, -1, -1):
		if _effects[i].node == node:
			_effects.remove_at(i)

func active_count(kind := "") -> int:
	var total := 0
	for e in _effects:
		if kind == "" or str(e.pool) == kind:
			total += 1
	return total

func pool_size(kind: String) -> int:
	var p: Array = _pools.get(kind, [])
	return p.size()

## Endpoints of the active lightning segments (for tests: kink/deviation checks).
func bolt_segments() -> Array:
	var out: Array = []
	for e in _effects:
		if str(e.anim) == "bolt":
			out.append([e.a, e.b])
	return out

# --- pooled lights (max 4 alive) ----------------------------------------------

func _flash_light(pos: Vector3, element: String, energy: float, range_m: float, life: float) -> void:
	if _lights.is_empty():
		return
	var idx := -1
	var oldest := INF
	for i in _lights.size():
		if _light_left[i] <= 0.0:
			idx = i
			break
		if _light_left[i] < oldest:
			oldest = _light_left[i]
			idx = i
	if idx < 0:
		return
	var color: Color = ELEMENT_COLORS.get(element, Color.WHITE)
	var light := _lights[idx]
	light.global_position = pos
	light.light_color = color
	light.omni_range = range_m
	light.light_energy = energy
	light.visible = true
	_light_left[idx] = maxf(life, 0.01)
	_light_life[idx] = maxf(life, 0.01)
	_light_base[idx] = energy

func active_light_count() -> int:
	var total := 0
	for i in _light_left.size():
		if _light_left[i] > 0.0 and _lights[i].visible and _lights[i].light_energy > 0.0:
			total += 1
	return total

func light_pool_size() -> int:
	return _lights.size()

func light_energy_at(index: int) -> float:
	if index < 0 or index >= _lights.size():
		return 0.0
	return _lights[index].light_energy

func _animate_lights(delta: float) -> void:
	for i in _lights.size():
		if _light_left[i] <= 0.0:
			continue
		_light_left[i] = maxf(0.0, _light_left[i] - delta)
		var light := _lights[i]
		if _light_left[i] <= 0.0:
			light.light_energy = 0.0
			light.visible = false
		else:
			var k := clampf(_light_left[i] / _light_life[i], 0.0, 1.0)
			light.light_energy = _light_base[i] * k * (1.5 - 0.5 * k)

# --- impact decals (pool of 16, fade 6-10 s, raycast-fitted) ------------------

func _surface_below(pos: Vector3) -> Dictionary:
	var result := {"pos": Vector3(pos.x, pos.y - 1.4, pos.z), "normal": Vector3.UP}
	if not is_inside_tree():
		return result
	var world := get_world_3d()
	if world == null:
		return result
	var exclude: Array[RID] = []
	for attempt in 2:
		_ray.from = pos + Vector3.UP * 0.8
		_ray.to = pos - Vector3.UP * 3.5
		_ray.collision_mask = 1
		_ray.exclude = exclude
		var hit := world.direct_space_state.intersect_ray(_ray)
		if hit.is_empty():
			break
		var collider = hit.get("collider")
		var skip := false
		if collider is Node:
			var cn := collider as Node
			skip = cn.is_in_group("enemy") or cn.is_in_group("player") or cn.is_in_group("pickup")
		if not skip:
			result.pos = hit.position
			result.normal = hit.normal
			return result
		if collider is CollisionObject3D:
			exclude.append((collider as CollisionObject3D).get_rid())
	return result

func _is_cast_at(pos: Vector3) -> bool:
	if not is_inside_tree():
		return false
	var parent := get_parent()
	if parent == null:
		return false
	var player := parent.get_node_or_null("Player")
	if player == null or not (player is Node3D):
		return false
	if player.has_method("get_hand"):
		var h = player.call("get_hand", "right")
		if h is Node3D and is_instance_valid(h):
			return pos.distance_to((h as Node3D).global_position) < 0.4
	return pos.distance_to((player as Node3D).global_position + Vector3.UP * 1.25) < 0.4

func mark_lifetime(element: String) -> float:
	return float(MARK_LIFETIME.get(element, 7.0))

func mark_pool_size() -> int:
	return _marks.size()

func active_mark_count() -> int:
	var total := 0
	for i in _mark_left.size():
		if _mark_left[i] > 0.0:
			total += 1
	return total

func _spawn_mark(pos: Vector3, element: String, surface: Dictionary) -> Decal:
	if _marks.is_empty() or _too_far(pos):
		return null
	var idx := -1
	var oldest := INF
	for i in _marks.size():
		if _mark_left[i] <= 0.0:
			idx = i
			break
		if _mark_left[i] < oldest:
			oldest = _mark_left[i]
			idx = i
	if idx < 0:
		return null
	var up: Vector3 = surface.get("normal", Vector3.UP)
	up = up.normalized() if up.length_squared() > 0.0001 else Vector3.UP
	var point: Vector3 = surface.get("pos", pos)
	var ref := Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x_axis := ref.cross(up).normalized()
	var z_axis := x_axis.cross(up).normalized()
	var basis := Basis(x_axis, up, z_axis).rotated(up, _mark_rng.randf_range(0.0, TAU))
	var foot := float(MARK_SIZE.get(element, 2.2)) * _mark_rng.randf_range(0.9, 1.15)
	var d := _marks[idx]
	d.size = Vector3(foot, 1.0, foot)
	d.texture_albedo = _mark_tex.get(element, _mark_tex["fire"])
	d.texture_emission = _mark_emit_tex.get(element, null)
	d.albedo_mix = 1.0
	d.normal_fade = 0.5
	d.upper_fade = 0.3
	d.lower_fade = 0.3
	d.global_transform = Transform3D(basis, point + up * 0.25)
	var life := mark_lifetime(element)
	var alpha := float(MARK_ALPHA.get(element, 0.85))
	var emit := float(MARK_EMISSION.get(element, 0.0))
	d.emission_energy = emit
	d.modulate = Color(1, 1, 1, alpha)
	d.visible = true
	d.set_meta("mark_element", element)
	_mark_left[idx] = life
	_mark_life[idx] = life
	_mark_alpha[idx] = alpha
	_mark_emit[idx] = emit
	return d

func _animate_marks(delta: float) -> void:
	for i in _marks.size():
		if _mark_left[i] <= 0.0:
			continue
		_mark_left[i] = maxf(0.0, _mark_left[i] - delta)
		var d := _marks[i]
		if _mark_left[i] <= 0.0:
			d.visible = false
			d.modulate = Color(1, 1, 1, 0)
			d.emission_energy = 0.0
			d.set_meta("mark_element", "")
		else:
			var k := clampf(_mark_left[i] / maxf(_mark_life[i], 0.01), 0.0, 1.0)
			d.modulate = Color(1, 1, 1, _mark_alpha[i] * k)
			d.emission_energy = _mark_emit[i] * k

func _too_far(pos: Vector3) -> bool:
	if not is_inside_tree():
		return false
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	if cam == null:
		return false
	return cam.global_position.distance_to(pos) > CUTOFF_DIST

# --- element particle bursts (pooled slots per element) -----------------------

func _spawn_burst(pos: Vector3, element: String, ground: Dictionary) -> void:
	if _too_far(pos):
		return
	var slots: Array = _burst_slots.get(element, [])
	if slots.is_empty():
		return
	var pick := -1
	for i in slots.size():
		var ems: Array = slots[i].emitters
		if ems.is_empty() or not (ems[0] as GPUParticles3D).emitting:
			pick = i
			break
	if pick < 0:
		pick = int(_burst_cursor.get(element, 0)) % slots.size()
		_burst_cursor[element] = (pick + 1) % slots.size()
	var slot: Dictionary = slots[pick]
	var root: Node3D = slot.root
	root.global_position = pos
	for raw in slot.emitters:
		var em := raw as GPUParticles3D
		if em != null:
			em.restart()
			em.emitting = true
	if element == "lightning" and _spark_ground != null:
		var gp: Vector3 = ground.get("pos", pos - Vector3(0.0, 1.0, 0.0))
		_spark_ground.global_position = Vector3(pos.x, gp.y - 0.05, pos.z)

func _spawn_cast_puff(pos: Vector3, element: String) -> void:
	if _too_far(pos):
		return
	var slots: Array = _cast_slots.get(element, [])
	if slots.is_empty():
		return
	var pick := -1
	for i in slots.size():
		var ems: Array = slots[i].emitters
		if ems.is_empty() or not (ems[0] as GPUParticles3D).emitting:
			pick = i
			break
	if pick < 0:
		pick = int(_cast_cursor.get(element, 0)) % slots.size()
		_cast_cursor[element] = (pick + 1) % slots.size()
	var slot: Dictionary = slots[pick]
	var root: Node3D = slot.root
	root.global_position = pos
	for raw in slot.emitters:
		var em := raw as GPUParticles3D
		if em != null:
			em.restart()
			em.emitting = true

func cast_emitters(element: String) -> Array:
	var slots: Array = _cast_slots.get(element, [])
	if slots.is_empty():
		return []
	return slots[0].emitters

func active_burst_count(element := "") -> int:
	var total := 0
	var keys: Array = [element] if element != "" else _burst_slots.keys()
	for el in keys:
		var slots: Array = _burst_slots.get(el, [])
		for slot in slots:
			for raw in slot.emitters:
				var em := raw as GPUParticles3D
				if em != null and em.emitting:
					total += 1
					break
	return total

func burst_emitters(element: String) -> Array:
	var out: Array = []
	var slots: Array = _burst_slots.get(element, [])
	if not slots.is_empty():
		out = slots[0].emitters
	return out

# --- projectiles (moved by SpellCaster each frame) ----------------------------

func take_projectile(kind: String) -> Node3D:
	var node := _take(kind)
	if node == null:
		return null
	node.visible = true
	if node.has_meta("trail"):
		var trail = node.get_meta("trail")
		if trail:
			trail.emitting = true
	_start_emitters(node)
	return node

func place(node: Node3D, pos: Vector3, dir: Vector3) -> void:
	if node == null or not is_instance_valid(node):
		return
	var d := dir
	if d.length_squared() < 0.0001:
		d = Vector3.FORWARD
	d = d.normalized()
	var up := Vector3.UP if absf(d.y) < 0.98 else Vector3.RIGHT
	node.scale = Vector3.ONE
	node.look_at_from_position(pos, pos + d, up)

func release_projectile(node: Node3D) -> void:
	if node == null or not is_instance_valid(node):
		return
	_release_node(str(node.get_meta("pool_kind", "")), node)

# --- self-animating effects ---------------------------------------------------

func impact(pos: Vector3, element: String) -> void:
	var cast_flash := _is_cast_at(pos)
	var surface := {"pos": pos - Vector3.UP * 1.4, "normal": Vector3.UP}
	if not cast_flash:
		surface = _surface_below(pos)
	var node := _take("pulse")
	if node != null:
		var color: Color = ELEMENT_COLORS.get(element, Color.WHITE)
		var mat: StandardMaterial3D = node.get_meta("mat")
		if mat:
			if cast_flash:
				mat.albedo_color = Color(minf(color.r * 1.5, 2.0), minf(color.g * 1.5, 2.0), minf(color.b * 1.5, 2.0), 0.85)
			else:
				mat.albedo_color = Color(minf(color.r * 3.2, 4.2), minf(color.g * 3.2, 4.2), minf(color.b * 3.2, 4.2), 1.0)
		node.scale = Vector3.ONE * (0.22 if cast_flash else 0.35)
		node.position = pos
		node.visible = true
		_effects.append({
			"pool": "pulse", "anim": "pulse", "node": node, "t": 0.0,
			"life": 0.28 if cast_flash else 0.34, "mat": mat,
			"scale_max": 0.75 if cast_flash else 2.1,
		})
	if cast_flash:
		_flash_light(pos, element, LIGHT_ENERGY_CAST, LIGHT_RANGE_CAST, LIGHT_LIFE_CAST)
		_spawn_cast_puff(pos, element)
	else:
		_flash_light(pos, element, LIGHT_ENERGY_IMPACT, LIGHT_RANGE_IMPACT, LIGHT_LIFE_IMPACT)
		_spawn_burst(pos, element, surface)
		_spawn_mark(pos, element, surface)

func play_stonewake(ground: Vector3, dir: Vector3, length: float, element_in: String) -> void:
	var element := element_in if ELEMENT_KINDS.has(element_in) else "earth"
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length_squared() < 0.001:
		flat = Vector3.FORWARD
	flat = flat.normalized()
	var perp := flat.cross(Vector3.UP).normalized()
	var count := 8
	for i in count:
		var node := _take("pillar")
		if node == null:
			break
		var t := (float(i) + 0.4) / float(count)
		var pos := ground + flat * (length * t)
		pos.y = ground.y - 0.35
		if i % 2 == 1:
			var side := 0.55 if (i / 2) % 2 == 0 else -0.55
			pos += perp * side
		var wide := _rng.randf_range(0.85, 1.25)
		node.position = pos
		node.rotation = Vector3(_rng.randf_range(-0.16, 0.16), _rng.randf_range(-0.9, 0.9), _rng.randf_range(-0.16, 0.16))
		node.scale = Vector3(wide, 0.06, wide)
		node.visible = false
		_stop_emitters(node)
		_effects.append({"pool": "pillar", "anim": "pillar", "node": node, "t": 0.0, "delay": float(i) * 0.045, "hold": 0.36, "wide": wide, "started": false})
	for k in 3:
		var dt := 0.25 + 0.28 * float(k)
		var p := ground + flat * (length * dt)
		p.y = ground.y
		var surface := _surface_below(p + Vector3.UP * 0.2)
		_spawn_mark(p + Vector3.UP * 0.2, element, surface)
	_flash_light(ground + flat * (length * 0.5) + Vector3.UP * 0.3, element, 4.5, 8.0, 0.45)
	_spawn_burst(ground + flat * (length * 0.35), element, _surface_below(ground + flat * (length * 0.35)))

func play_bell(center: Vector3, radius: float, element_in: String) -> void:
	var node := _take("bell")
	if node == null:
		return
	var element := element_in if ELEMENT_KINDS.has(element_in) else "water"
	var vis_radius := minf(radius, BELL_MAX_RADIUS)
	var color: Color = ELEMENT_COLORS.get(element, Color(0.3, 0.9, 0.82))
	var mat: ShaderMaterial = node.get_meta("mat")
	var ring_mat: ShaderMaterial = node.get_meta("ring_mat")
	var shell: MeshInstance3D = node.get_meta("shell")
	var ring: MeshInstance3D = node.get_meta("ring")
	if mat:
		mat.set_shader_parameter("tint", color)
		mat.set_shader_parameter("max_alpha", BELL_MAX_ALPHA)
		mat.set_shader_parameter("fade", 1.0)
	if ring_mat:
		ring_mat.set_shader_parameter("tint", color)
		ring_mat.set_shader_parameter("fade", 1.0)
	var wave_radius := minf(vis_radius, 1.5)
	if shell:
		shell.scale = Vector3(vis_radius * 0.26, vis_radius * 0.26 * 0.62, vis_radius * 0.26)
	if ring:
		ring.scale = Vector3(wave_radius * 0.3, 1.0, wave_radius * 0.3)
	_start_emitters(node)
	node.position = center
	node.scale = Vector3.ONE
	node.visible = true
	_flash_light(center + Vector3.UP * 0.6, element, 4.5, 8.0, 0.5)
	_spawn_burst(center + Vector3.UP * 0.25, element, _surface_below(center))
	_effects.append({
		"pool": "bell", "anim": "bell", "node": node, "t": 0.0, "life": 0.95,
		"radius": vis_radius, "ring_radius": wave_radius,
		"mat": mat, "ring_mat": ring_mat, "shell": shell, "ring": ring,
	})

func play_thunder(points: Array, element: String) -> void:
	var color: Color = ELEMENT_COLORS.get(element, Color(0.78, 0.68, 1.0))
	if _bolt_mat:
		_bolt_mat.set_shader_parameter("tint", color)
	var links := points.size() - 1
	if links <= 0:
		return
	var main_segs := 10
	var branch_count := 3
	if links == 2:
		main_segs = 9
		branch_count = 2
	elif links == 3:
		main_segs = 6
		branch_count = 2
	elif links >= 4:
		main_segs = 5
		branch_count = 1
	var branch_segs := 2
	for i in links:
		var a: Vector3 = points[i]
		var b: Vector3 = points[i + 1]
		var dist := a.distance_to(b)
		if dist < 0.05:
			continue
		var dir := (b - a) / dist
		var side := dir.cross(Vector3.UP)
		if side.length_squared() < 0.001:
			side = Vector3.RIGHT
		side = side.normalized()
		var up := side.cross(dir).normalized()
		var pts: Array[Vector3] = [a]
		var amp := minf(dist * 0.16, 0.85)
		var sign_flip := 1.0 if _rng.randf() < 0.5 else -1.0
		for s in range(1, main_segs):
			var f := float(s) / float(main_segs)
			var env := sin(PI * f)
			sign_flip = -sign_flip
			var off := side * sign_flip * _rng.randf_range(0.45, 1.0) * amp * env + up * _rng.randf_range(-0.7, 0.7) * amp * env
			pts.append(a + (b - a) * f + off)
		pts.append(b)
		for s in range(pts.size() - 1):
			_spawn_bolt_effect(pts[s], pts[s + 1], 0.09)
		for br in branch_count:
			var idx := clampi(_rng.randi_range(2, maxi(2, pts.size() - 3)), 1, pts.size() - 2)
			var start_pt: Vector3 = pts[idx]
			var blen := clampf(dist * _rng.randf_range(0.18, 0.28), 0.8, 2.2)
			var bdir := (side * (1.0 if br % 2 == 0 else -1.0) * _rng.randf_range(0.6, 1.0) + up * _rng.randf_range(-0.35, 0.75) + dir * _rng.randf_range(-0.3, 0.5)).normalized()
			var bpts: Array[Vector3] = [start_pt]
			for s in range(1, branch_segs):
				var f := float(s) / float(branch_segs)
				var boff := side * _rng.randf_range(-0.25, 0.25) * blen + up * _rng.randf_range(-0.25, 0.25) * blen
				bpts.append(start_pt + bdir * blen * f + boff)
			bpts.append(start_pt + bdir * blen)
			for s in range(bpts.size() - 1):
				_spawn_bolt_effect(bpts[s], bpts[s + 1], 0.1)

func _spawn_bolt_effect(a: Vector3, b: Vector3, amp: float) -> void:
	var node := _take("bolt")
	if node == null:
		return
	node.visible = true
	node.transform = _bolt_xform(a, b, 0.0)
	_effects.append({
		"pool": "bolt", "anim": "bolt", "node": node, "t": 0.0,
		"life": _rng.randf_range(0.23, 0.27), "a": a, "b": b, "amp": amp, "rejit": 0.0,
	})

func _bolt_xform(a: Vector3, b: Vector3, amp: float) -> Transform3D:
	if amp > 0.0:
		var d0 := b - a
		var l0 := maxf(d0.length(), 0.01)
		var n0 := d0 / l0
		var sx := n0.cross(Vector3.UP)
		if sx.length_squared() < 0.0001:
			sx = n0.cross(Vector3.RIGHT)
		sx = sx.normalized()
		var ux := sx.cross(n0).normalized()
		var o := sx * _rng.randf_range(-amp, amp) + ux * _rng.randf_range(-amp, amp)
		a += o
		b += o * _rng.randf_range(-0.5, 0.5)
	var d := b - a
	var length := maxf(d.length(), 0.01)
	var y := d / length
	var x := y.cross(Vector3.UP)
	if x.length_squared() < 0.0001:
		x = y.cross(Vector3.RIGHT)
	x = x.normalized()
	var z := x.cross(y).normalized()
	return Transform3D(Basis(x * BOLT_WIDTH, y * length, z * BOLT_WIDTH), (a + b) * 0.5)

func _process(delta: float) -> void:
	var i := _effects.size() - 1
	while i >= 0:
		var e: Dictionary = _effects[i]
		var node: Node3D = e.node
		if not is_instance_valid(node):
			_effects.remove_at(i)
			i -= 1
			continue
		e.t = float(e.t) + delta
		var done := false
		match str(e.anim):
			"pillar": done = _anim_pillar(e, node)
			"bell": done = _anim_bell(e, node)
			"pulse": done = _anim_pulse(e, node)
			"bolt": done = _anim_bolt(e, node, delta)
			_: done = true
		if done:
			_release_node(str(e.pool), node)
			_effects.remove_at(i)
		i -= 1
	_animate_lights(delta)
	_animate_marks(delta)

func _anim_pillar(e: Dictionary, node: Node3D) -> bool:
	var t: float = e.t
	var delay: float = e.delay
	if t < delay:
		node.visible = false
		return false
	if not e.get("started", false):
		e.started = true
		node.visible = true
		_start_emitters(node)
	var age: float = t - delay
	var rise := 0.13
	var hold: float = e.hold
	var sink := 0.24
	var s := 1.0
	if age < rise:
		s = maxf(0.06, age / rise)
	elif age < rise + hold:
		s = 1.0
	elif age < rise + hold + sink:
		s = maxf(0.02, 1.0 - (age - rise - hold) / sink)
	else:
		return true
	var w: float = e.get("wide", 1.0)
	var widen := 1.0 - (1.0 - s) * 0.25
	node.scale = Vector3(w * widen, s, w * widen)
	return false

func _anim_bell(e: Dictionary, node: Node3D) -> bool:
	var t: float = e.t
	var grow := 0.42
	var k := clampf(t / grow, 0.0, 1.0)
	var radius: float = e.radius
	var sc := lerpf(radius * 0.26, radius, 1.0 - pow(1.0 - k, 2.0))
	var shell: MeshInstance3D = e.get("shell")
	if shell:
		shell.scale = Vector3(sc, sc * 0.62, sc)
	var ring: MeshInstance3D = e.get("ring")
	if ring:
		var ring_max: float = float(e.get("ring_radius", minf(radius, 1.5)))
		var rr := lerpf(ring_max * 0.3, ring_max, k)
		ring.scale = Vector3(rr, 1.0, rr)
		ring.position.y = 0.05 + 0.02 * k
	var life: float = e.life
	var fade := clampf(1.0 - maxf(0.0, (t - grow * 0.55) / maxf(0.01, life - grow * 0.55)), 0.0, 1.0)
	var mat: ShaderMaterial = e.get("mat")
	if mat:
		mat.set_shader_parameter("fade", fade)
	var ring_mat: ShaderMaterial = e.get("ring_mat")
	if ring_mat:
		ring_mat.set_shader_parameter("fade", fade)
	return t >= life

func _anim_pulse(e: Dictionary, node: Node3D) -> bool:
	var t: float = e.t
	var life: float = e.life
	var k := clampf(t / life, 0.0, 1.0)
	var scale_max: float = e.get("scale_max", 1.3)
	var sc := lerpf(0.3, scale_max, sqrt(k))
	node.scale = Vector3.ONE * sc
	var mat: StandardMaterial3D = e.get("mat")
	if mat:
		var c := mat.albedo_color
		c.a = clampf(1.0 - k, 0.0, 1.0)
		mat.albedo_color = c
	return t >= life

func _anim_bolt(e: Dictionary, node: Node3D, delta: float) -> bool:
	var t: float = e.t
	var life: float = e.life
	node.visible = _rng.randf() > 0.1 * (t / maxf(life, 0.01))
	e.rejit = float(e.rejit) - delta
	if float(e.rejit) <= 0.0:
		e.rejit = 0.045
		node.transform = _bolt_xform(e.a, e.b, float(e.amp))
	return t >= life

# --- shaders / materials helpers ---------------------------------------------

func _gradient(start: Color, end: Color) -> Gradient:
	var g := Gradient.new()
	g.set_color(0, start)
	g.set_color(g.get_point_count() - 1, end)
	return g

func _make_soft_texture() -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(g.get_point_count() - 1, Color(1, 1, 1, 0))
	g.set_offset(g.get_point_count() - 1, 0.55)
	var t := GradientTexture2D.new()
	t.width = 64
	t.height = 64
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.gradient = g
	return t

func _make_crack_texture(albedo: bool, line_color := Color(1.0, 0.48, 0.14, 0.9)) -> ImageTexture:
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 77123 if albedo else 77124
	var center := Vector2(size * 0.5, size * 0.5)
	var lines: Array = []
	for ray in 9:
		var ang := TAU * float(ray) / 9.0 + rng.randf_range(-0.25, 0.25)
		var p := center
		var dir := Vector2(cos(ang), sin(ang))
		var steps := 9 + rng.randi_range(0, 7)
		for s in steps:
			dir = dir.rotated(rng.randf_range(-0.35, 0.35))
			var nxt := p + dir * rng.randf_range(3.5, 6.5)
			if nxt.distance_to(center) > size * 0.46:
				break
			lines.append([p, nxt])
			if rng.randf() < 0.25:
				var bdir := dir.rotated(0.8 if rng.randf() < 0.5 else -0.8)
				var bp := nxt + bdir * rng.randf_range(4.0, 9.0)
				if bp.distance_to(center) <= size * 0.46:
					lines.append([nxt, bp])
			p = nxt
	var col_line := Color(0.03, 0.025, 0.018, 0.98) if albedo else line_color
	for seg in lines:
		var a: Vector2 = seg[0]
		var b: Vector2 = seg[1]
		var steps := int(a.distance_to(b) * 1.5) + 1
		for i in steps:
			var p := a.lerp(b, float(i) / float(maxi(steps - 1, 1)))
			for off in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1), Vector2(-1, 0), Vector2(0, -1)]:
				var q: Vector2 = p + off
				var x := clampi(int(round(q.x)), 0, size - 1)
				var y := clampi(int(round(q.y)), 0, size - 1)
				var c := col_line
				if not albedo:
					var dist := Vector2(x, y).distance_to(center) / (size * 0.46)
					c = Color(line_color.r, line_color.g, line_color.b, clampf(1.0 - dist, 0.0, 1.0) * 0.9)
				img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

func _build_mark_textures() -> void:
	_mark_tex["fire"] = _make_scorch_texture()
	_mark_emit_tex["fire"] = _crack_emission
	_mark_tex["ice"] = _make_frost_texture()
	_mark_emit_tex["ice"] = _mark_tex["ice"]
	_mark_tex["earth"] = _crack_albedo
	_mark_emit_tex["earth"] = _crack_emission
	_mark_tex["lightning"] = _crack_albedo
	_mark_emit_tex["lightning"] = _crack_violet
	_mark_tex["water"] = _make_wet_ring_texture()
	_mark_emit_tex["water"] = null

func _make_scorch_texture() -> ImageTexture:
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 55121
	for y in size:
		for x in size:
			var u := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(size) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var edge := 0.78 + 0.10 * sin(ang * 5.0 + 0.7) + 0.06 * sin(ang * 11.0 - 1.1) + rng.randf_range(-0.03, 0.03)
			var a := clampf((edge - r) / 0.22, 0.0, 1.0)
			var soot := 0.55 + 0.3 * sin(ang * 9.0 + r * 7.0)
			var col := Color(0.02, 0.018, 0.016, a * 0.96 * soot).lerp(Color(0.12, 0.07, 0.04, a * 0.8), clampf((r - 0.25) / 0.5, 0.0, 1.0))
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)

func _make_frost_texture() -> ImageTexture:
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var u := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(size) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var edge := 0.82 + 0.07 * sin(ang * 6.0 + 0.5) + 0.05 * sin(ang * 13.0)
			var fill := clampf((edge - r) / 0.18, 0.0, 1.0)
			var arm := pow(absf(cos(ang * 3.5 + r * 3.0)), 12.0) * clampf(1.0 - r / edge, 0.0, 1.0)
			var branch := pow(absf(cos(ang * 7.0 + r * 9.0)), 10.0) * smoothstep(0.15, 0.7, r) * clampf(1.0 - r / edge, 0.0, 1.0)
			var crystal := clampf(arm * 1.1 + branch * 0.8, 0.0, 1.0)
			var a := clampf((fill * 0.45 + crystal * fill) * (0.85 + 0.15 * sin(r * 23.0 + ang * 4.0)), 0.0, 1.0)
			img.set_pixel(x, y, Color(0.86, 0.96, 1.0, a * 0.95))
	return ImageTexture.create_from_image(img)

func _make_wet_ring_texture() -> ImageTexture:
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
	return ImageTexture.create_from_image(img)

func _mesh(parent: Node3D, mesh: Mesh, mat: Material, pos := Vector3.ZERO, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

# --- pooled item builders -----------------------------------------------------

func _make_sparrow() -> Node3D:
	var n := Node3D.new()
	_mesh(n, _bird_mesh, _flame_mat)
	n.set_meta("trail", _trail(n, 0.11, 0.22, _grad_fire))
	_add_kinds_emitters(n, ["ember_trail", "smoke_trail"])
	return n

func _make_needle() -> Node3D:
	var n := Node3D.new()
	_mesh(n, _needle_mesh, _ice_mat)
	n.set_meta("trail", _trail(n, 0.13, 0.24, _grad_ice))
	_add_kinds_emitters(n, ["frost_trail", "mist_trail"])
	return n

func _make_pillar() -> Node3D:
	var n := Node3D.new()
	_mesh(n, _rock_mesh, _rock_mat)
	var ems := _add_kinds_emitters(n, ["rock", "dust"])
	for raw in ems:
		var em := raw as GPUParticles3D
		if em != null:
			em.position = Vector3(0.0, 0.35, 0.0)
	return n

func _make_bolt() -> Node3D:
	var n := Node3D.new()
	_mesh(n, _bolt_mesh, _bolt_mat)
	return n

func _make_bell() -> Node3D:
	var n := Node3D.new()
	var mat := ShaderMaterial.new()
	mat.shader = SHADER_WATER
	mat.set_shader_parameter("max_alpha", BELL_MAX_ALPHA)
	var ring_mat := ShaderMaterial.new()
	ring_mat.shader = SHADER_RIPPLE
	var shell := _mesh(n, _bell_mesh, mat)
	shell.visible = false
	var ring := _mesh(n, _ring_mesh, ring_mat, Vector3(0, 0.05, 0))
	_add_kinds_emitters(n, ["spray", "drop", "foam"])
	n.set_meta("mat", mat)
	n.set_meta("ring_mat", ring_mat)
	n.set_meta("shell", shell)
	n.set_meta("ring", ring)
	return n

func _make_pulse() -> Node3D:
	var n := Node3D.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.albedo_texture = _soft_tex
	mat.albedo_color = Color(1.6, 1.4, 1.2, 1.0)
	mat.disable_receive_shadows = true
	var flare := _mesh(n, _flare_quad, mat)
	flare.name = "Flare"
	flare.visibility_range_end = CUTOFF_DIST
	n.set_meta("mat", mat)
	return n

func _trail(parent: Node3D, width: float, lifetime: float, gradient: Gradient) -> Trail3D:
	var t := Trail3D.new()
	t.lifetime = lifetime
	t.width = width
	t.min_section_length = 0.06
	t.limit_mode = Trail3D.LIMIT_MODE_LIFETIME
	t.mesh_alignment = 1
	t.material_mode = 1
	t.tiling_mode = 0
	t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	t.color_gradient = gradient
	t.emitting = false
	parent.add_child(t)
	return t

# --- mesh builders (once, at prewarm) ----------------------------------------

func _st_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ca: Color, cb: Color, cc: Color) -> void:
	st.set_color(ca)
	st.add_vertex(a)
	st.set_color(cb)
	st.add_vertex(b)
	st.set_color(cc)
	st.add_vertex(c)

func _make_bird_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings := [[-0.42, 0.008], [-0.30, 0.055], [-0.12, 0.085], [0.14, 0.075], [0.34, 0.03]]
	var sides := 6
	var zc := Color(0, 0, 0, 1)
	for r in range(rings.size() - 1):
		var z0: float = rings[r][0]
		var r0: float = rings[r][1]
		var z1: float = rings[r + 1][0]
		var r1: float = rings[r + 1][1]
		for s in sides:
			var a0 := TAU * float(s) / float(sides)
			var a1 := TAU * float(s + 1) / float(sides)
			var p00 := Vector3(cos(a0) * r0, sin(a0) * r0, z0)
			var p01 := Vector3(cos(a1) * r0, sin(a1) * r0, z0)
			var p10 := Vector3(cos(a0) * r1, sin(a0) * r1, z1)
			var p11 := Vector3(cos(a1) * r1, sin(a1) * r1, z1)
			_st_tri(st, p00, p10, p11, zc, zc, zc)
			_st_tri(st, p00, p11, p01, zc, zc, zc)
	for side in [-1.0, 1.0]:
		var root_f := Vector3(side * 0.04, 0.0, -0.12)
		var root_b := Vector3(side * 0.04, 0.0, 0.08)
		var mid_f := Vector3(side * 0.17, 0.0, -0.05)
		var tip := Vector3(side * 0.36, 0.0, 0.14)
		var c_rf := Color(0.08, 0.0, 0.0, 1)
		var c_rb := Color(0.06, 0.0, 0.0, 1)
		var c_mf := Color(0.42, 0.0, 0.0, 1)
		var c_tip := Color(1.0, 0.0, 0.0, 1)
		_st_tri(st, root_f, mid_f, tip, c_rf, c_mf, c_tip)
		_st_tri(st, root_f, tip, root_b, c_rf, c_tip, c_rb)
	var t_root := Vector3(0, 0, 0.3)
	var t_l := Vector3(-0.09, 0, 0.58)
	var t_r := Vector3(0.09, 0, 0.58)
	var t_mid := Vector3(0, 0, 0.5)
	_st_tri(st, t_root, t_l, t_mid, Color(0, 0, 0, 1), Color(0, 1, 0, 1), Color(0, 0.6, 0, 1))
	_st_tri(st, t_root, t_mid, t_r, Color(0, 0, 0, 1), Color(0, 0.6, 0, 1), Color(0, 1, 0, 1))
	return st.commit()

func _make_needle_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings := [[-0.34, 0.006], [-0.20, 0.03], [0.0, 0.04], [0.17, 0.022]]
	var sides := 6
	for r in range(rings.size() - 1):
		var z0: float = rings[r][0]
		var r0: float = rings[r][1]
		var z1: float = rings[r + 1][0]
		var r1: float = rings[r + 1][1]
		for s in sides:
			var a0 := TAU * float(s) / float(sides)
			var a1 := TAU * float(s + 1) / float(sides)
			var p00 := Vector3(cos(a0) * r0, sin(a0) * r0, z0)
			var p01 := Vector3(cos(a1) * r0, sin(a1) * r0, z0)
			var p10 := Vector3(cos(a0) * r1, sin(a0) * r1, z1)
			var p11 := Vector3(cos(a1) * r1, sin(a1) * r1, z1)
			st.add_vertex(p00)
			st.add_vertex(p10)
			st.add_vertex(p11)
			st.add_vertex(p00)
			st.add_vertex(p11)
			st.add_vertex(p01)
	var back := Vector3(0, 0, 0.26)
	var last_z: float = rings[rings.size() - 1][0]
	var last_r: float = rings[rings.size() - 1][1]
	for s in sides:
		var a0 := TAU * float(s) / float(sides)
		var a1 := TAU * float(s + 1) / float(sides)
		st.add_vertex(Vector3(cos(a0) * last_r, sin(a0) * last_r, last_z))
		st.add_vertex(Vector3(cos(a1) * last_r, sin(a1) * last_r, last_z))
		st.add_vertex(back)
	st.generate_normals()
	return st.commit()

func _make_rock_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 13379
	var rings := [[0.0, 0.58], [0.5, 0.52], [1.1, 0.4], [1.7, 0.28], [2.2, 0.16], [2.62, 0.05]]
	var sides := 7
	var offsets := []
	for r in rings.size():
		var ang := rng.randf_range(0.0, TAU)
		var off := rng.randf_range(0.0, 0.16) if r > 0 and r < rings.size() - 1 else 0.0
		offsets.append(Vector2(cos(ang) * off, sin(ang) * off))
	for r in range(rings.size() - 1):
		var y0: float = rings[r][0]
		var r0: float = rings[r][1]
		var y1: float = rings[r + 1][0]
		var r1: float = rings[r + 1][1]
		for s in sides:
			var a0 := TAU * float(s) / float(sides)
			var a1 := TAU * float(s + 1) / float(sides)
			var rad00 := r0 * rng.randf_range(0.82, 1.16)
			var rad01 := r0 * rng.randf_range(0.82, 1.16)
			var rad10 := r1 * rng.randf_range(0.82, 1.16)
			var rad11 := r1 * rng.randf_range(0.82, 1.16)
			var p00 := Vector3(offsets[r].x + cos(a0) * rad00, y0, offsets[r].y + sin(a0) * rad00)
			var p01 := Vector3(offsets[r].x + cos(a1) * rad01, y0, offsets[r].y + sin(a1) * rad01)
			var p10 := Vector3(offsets[r + 1].x + cos(a0) * rad10, y1, offsets[r + 1].y + sin(a0) * rad10)
			var p11 := Vector3(offsets[r + 1].x + cos(a1) * rad11, y1, offsets[r + 1].y + sin(a1) * rad11)
			st.add_vertex(p00)
			st.add_vertex(p10)
			st.add_vertex(p11)
			st.add_vertex(p00)
			st.add_vertex(p11)
			st.add_vertex(p01)
	st.generate_normals()
	return st.commit()

func _make_bolt_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var quads := [
		[Vector3(-0.5, -0.5, 0), Vector3(0.5, -0.5, 0), Vector3(0.5, 0.5, 0), Vector3(-0.5, 0.5, 0)],
		[Vector3(0, -0.5, -0.5), Vector3(0, -0.5, 0.5), Vector3(0, 0.5, 0.5), Vector3(0, 0.5, -0.5)],
	]
	var uvs := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
	for quad in quads:
		for idx in [0, 1, 2, 0, 2, 3]:
			st.set_uv(uvs[idx])
			st.add_vertex(quad[idx])
	return st.commit()

func _make_bell_mesh() -> ArrayMesh:
	var profile := [[0.06, 1.0], [0.2, 0.98], [0.45, 0.9], [0.75, 0.78], [1.05, 0.62], [1.3, 0.45], [1.48, 0.28], [1.58, 0.12], [1.61, 0.04]]
	var segs := 24
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in profile.size():
		var y: float = profile[i][0]
		var rad: float = profile[i][1]
		var pi := maxi(i - 1, 0)
		var ni := mini(i + 1, profile.size() - 1)
		var prev_r: float = profile[pi][1]
		var prev_y: float = profile[pi][0]
		var next_r: float = profile[ni][1]
		var next_y: float = profile[ni][0]
		var dr := (next_r - prev_r) / maxf(0.0001, next_y - prev_y)
		for s in segs:
			var th := TAU * float(s) / float(segs)
			var ct := cos(th)
			var st2 := sin(th)
			verts.append(Vector3(ct * rad, y, st2 * rad))
			norms.append(Vector3(ct, -dr, st2).normalized())
			uvs.append(Vector2(float(s) / float(segs), y / 1.7))
	for i in profile.size() - 1:
		for s in segs:
			var a := i * segs + s
			var b := i * segs + (s + 1) % segs
			var c := (i + 1) * segs + s
			var d := (i + 1) * segs + (s + 1) % segs
			idx.append(a)
			idx.append(b)
			idx.append(d)
			idx.append(a)
			idx.append(d)
			idx.append(c)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _make_ring_mesh() -> ArrayMesh:
	var segs := 48
	var inner := 0.72
	var outer := 1.0
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for s in segs + 1:
		var th := TAU * float(s) / float(segs)
		var ct := cos(th)
		var st2 := sin(th)
		verts.append(Vector3(ct * inner, 0, st2 * inner))
		norms.append(Vector3.UP)
		uvs.append(Vector2(0.0, float(s) / float(segs)))
		verts.append(Vector3(ct * outer, 0, st2 * outer))
		norms.append(Vector3.UP)
		uvs.append(Vector2(1.0, float(s) / float(segs)))
	for s in segs:
		var a := s * 2
		var b := a + 1
		var c := a + 2
		var d := a + 3
		idx.append(a)
		idx.append(b)
		idx.append(d)
		idx.append(a)
		idx.append(d)
		idx.append(c)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
