class_name RainFX
extends Node
## Rain and its aftermath for Weather: ripple rings on the ground around the camera,
## dark wet ground and slick ruin stone (terrain colour map darkening + low roughness),
## seeded puddles with gloss and drop rings that fade out after the rain, ripple rings on
## the spirit spring, and a soft distant lightning flash only during tribulation storms.
## Nothing here runs on its own: Weather.tick() calls update() and all work is quantised
## so dry weather costs nothing and rain stays under the frame budget.

const RIPPLE_SHADER := "res://shaders/rain_ripple.gdshader"
const PUDDLE_SHADER := "res://shaders/rain_puddle.gdshader"
const PUDDLE_COUNT := 26
const PUDDLE_SEED := 20261231
const WET_STEPS := 8
const WET_DARKEN := 0.32
const WET_ROUGH := 0.42
const LIGHTNING_PERIOD := 6.5
const LIGHTNING_ENERGY := 0.85

var wetness := 0.0
var rain := 0.0
var lightning := 0.0
var lightning_active := false

var _world: Node3D
var _env: Environment
var _terrain: Terrain3D
var _ripples: GPUParticles3D
var _ripple_mat: ShaderMaterial
var _puddles: MultiMeshInstance3D
var _puddle_mat: ShaderMaterial
var _spring_mat: ShaderMaterial
var _ruin_mats: Array[ShaderMaterial] = []
var _lightning_light: DirectionalLight3D
var _sky_mat: ShaderMaterial
var _terrain_tex: Array = []  # [asset, original albedo_color, original roughness, index]
var _wet_step := -1
var _built := false
var _applied_wet := -1.0
var _applied_rain := -1.0
var _applied_light := -1.0
var _applied_sky := -1.0
var _light_clock := 0.0
var _lightning_was_on := false

func _ready() -> void:
	_make_ripples()
	_make_lightning()

func bind(world: Node3D, env: Environment) -> void:
	_world = world
	_env = env

func is_bound() -> bool:
	return _world != null and is_instance_valid(_world) and _env != null

# ------------------------------------------------------------------ building

func _make_ripples() -> void:
	_ripples = GPUParticles3D.new()
	_ripples.name = "Ripples"
	_ripples.amount = 120
	_ripples.lifetime = 0.9
	_ripples.emitting = false
	_ripples.local_coords = false
	_ripples.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ripples.visibility_aabb = AABB(Vector3(-16, -2, -16), Vector3(32, 7, 32))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(11, 0.02, 11)
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 0.0
	pm.initial_velocity_min = 0.0
	pm.initial_velocity_max = 0.0
	pm.gravity = Vector3.ZERO
	pm.scale_min = 0.65
	pm.scale_max = 1.35
	_ripples.process_material = pm
	var q := PlaneMesh.new()
	q.size = Vector2(0.85, 0.85)
	_ripple_mat = ShaderMaterial.new()
	_ripple_mat.shader = load(RIPPLE_SHADER)
	_ripple_mat.set_shader_parameter("rain", 0.0)
	q.material = _ripple_mat
	_ripples.draw_pass_1 = q
	add_child(_ripples)

func _make_lightning() -> void:
	_lightning_light = DirectionalLight3D.new()
	_lightning_light.name = "LightningLight"
	_lightning_light.light_color = Color(0.70, 0.78, 1.0)
	_lightning_light.light_energy = 0.0
	_lightning_light.shadow_enabled = false
	_lightning_light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	_lightning_light.visible = false
	_lightning_light.rotation_degrees = Vector3(-34.0, 152.0, 0.0)
	add_child(_lightning_light)

func _ensure_built() -> void:
	if _built or not is_bound():
		return
	_built = true
	_terrain = _world.get_node_or_null("Terrain") as Terrain3D
	if _terrain != null and _terrain.assets != null:
		for i in _terrain.assets.get_texture_count():
			var asset := _terrain.assets.get_texture_asset(i)
			if asset != null:
				_terrain_tex.append([asset, asset.albedo_color, asset.roughness, i])
	var scenery := _world.get_node_or_null("Scenery")
	if scenery != null:
		var sm: Variant = scenery.get("spring_water_mat")
		if sm is ShaderMaterial:
			_spring_mat = sm as ShaderMaterial
	for n in _world.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null:
			continue
		var m := mi.material_override
		if m is ShaderMaterial:
			var smat := m as ShaderMaterial
			if smat.shader != null and smat.shader.resource_path.ends_with("ruin.gdshader") and not _ruin_mats.has(smat):
				_ruin_mats.append(smat)
	if _env != null and _env.sky != null and _env.sky.sky_material is ShaderMaterial:
		_sky_mat = _env.sky.sky_material as ShaderMaterial
	_build_puddles()

func _flat_height(p: Vector2, radius: float) -> float:
	if _terrain == null or _terrain.data == null:
		return -999.0
	var d := _terrain.data
	var h0 := d.get_height(Vector3(p.x, 0.0, p.y))
	for off in [Vector2(radius, 0.0), Vector2(-radius, 0.0), Vector2(0.0, radius), Vector2(0.0, -radius)]:
		var h := d.get_height(Vector3(p.x + off.x, 0.0, p.y + off.y))
		if absf(h - h0) > 0.30:
			return -999.0
	return h0

func _near_spring(p: Vector2) -> bool:
	if _world == null:
		return false
	var scenery := _world.get_node_or_null("Scenery")
	if scenery == null:
		return false
	var sp: Variant = scenery.get("spring_position")
	if sp is Vector3:
		return Vector2((sp as Vector3).x, (sp as Vector3).z).distance_to(p) < 4.2
	return false

func _make_puddle_xform(p: Vector2, size: float, y_offset: float, rng: RandomNumberGenerator) -> Transform3D:
	var h := _flat_height(p, size * 0.42)
	if h <= -900.0 or _near_spring(p):
		return Transform3D()
	var sx := size * rng.randf_range(0.85, 1.25)
	var sz := size * rng.randf_range(0.8, 1.2)
	var b := Basis().scaled(Vector3(sx, 1.0, sz)).rotated(Vector3.UP, rng.randf() * TAU)
	return Transform3D(b, Vector3(p.x, h + y_offset, p.y))

func _build_puddles() -> void:
	if _terrain == null or _terrain.data == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = PUDDLE_SEED
	var xforms: Array[Transform3D] = []
	var near := [Vector2(-3.4, -7.6), Vector2(2.7, -6.2), Vector2(-1.3, -12.2), Vector2(5.6, -11.4), Vector2(-7.2, -14.5), Vector2(1.0, -17.5)]
	for p in near:
		var xf := _make_puddle_xform(p, rng.randf_range(1.7, 2.5), 0.05, rng)
		if xf != Transform3D():
			xforms.append(xf)
	var tries := 0
	while xforms.size() < PUDDLE_COUNT and tries < PUDDLE_COUNT * 10:
		tries += 1
		var p := Vector2(rng.randf_range(-46.0, 46.0), rng.randf_range(-46.0, 46.0))
		var xf := _make_puddle_xform(p, rng.randf_range(1.3, 2.8), 0.045, rng)
		if xf != Transform3D():
			xforms.append(xf)
	if xforms.is_empty():
		return
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(1.0, 1.0)
	_puddle_mat = ShaderMaterial.new()
	_puddle_mat.shader = load(PUDDLE_SHADER)
	_puddle_mat.set_shader_parameter("wet", 0.0)
	_puddle_mat.set_shader_parameter("rain", 0.0)
	mesh.material = _puddle_mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
	_puddles = MultiMeshInstance3D.new()
	_puddles.name = "Puddles"
	_puddles.multimesh = mm
	_puddles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_puddles.visible = false
	add_child(_puddles)

# ------------------------------------------------------------------ per tick

## Called by Weather.tick() once per frame. focus is the camera (or player) world position.
func update(delta: float, wet: float, rain_amt: float, tribulation: bool, focus: Vector3) -> void:
	_ensure_built()
	wetness = clampf(wet, 0.0, 1.0)
	rain = clampf(rain_amt, 0.0, 1.0)
	_update_lightning(delta, tribulation)
	_apply_wet(wetness, focus)
	_apply_rain(rain, focus)

func _update_lightning(delta: float, tribulation: bool) -> void:
	lightning_active = tribulation
	if tribulation and not _lightning_was_on:
		_light_clock = 0.0
	_lightning_was_on = tribulation
	if tribulation:
		_light_clock += delta
	var flash := 0.0
	if tribulation:
		var ph := fposmod(_light_clock, LIGHTNING_PERIOD)
		# one soft swell and fade per period, never a strobe
		var fl := smoothstep(0.52, 0.72, ph) * (1.0 - smoothstep(0.74, 1.12, ph))
		flash = fl * fl * LIGHTNING_ENERGY
	lightning = flash
	var energy := flash
	if absf(energy - _applied_light) > 0.01 or (energy == 0.0 and _applied_light != 0.0):
		_applied_light = energy
		if _lightning_light != null:
			_lightning_light.light_energy = energy
			_lightning_light.visible = energy > 0.004
	if _sky_mat != null:
		var v := clampf(flash / maxf(0.001, LIGHTNING_ENERGY), 0.0, 1.0)
		if absf(v - _applied_sky) > 0.01 or (v == 0.0 and _applied_sky != 0.0):
			_applied_sky = v
			_sky_mat.set_shader_parameter("lightning", v)

func _apply_wet(wet: float, focus: Vector3) -> void:
	var changed := absf(wet - _applied_wet) > 0.02 or (wet <= 0.001 and _applied_wet > 0.0)
	if changed:
		_applied_wet = wet
		if _puddle_mat != null:
			_puddle_mat.set_shader_parameter("wet", wet)
		if _puddles != null:
			_puddles.visible = wet > 0.02
		for mat in _ruin_mats:
			if mat != null:
				mat.set_shader_parameter("rain_wet", wet)
	if _terrain_tex.is_empty():
		return
	var step := int(round(wet * WET_STEPS))
	if step == _wet_step:
		return
	_wet_step = step
	_apply_terrain_wet(float(step) / float(WET_STEPS))

## Darken and gloss every terrain texture layer (uniform update, no map rebuild).
func _apply_terrain_wet(w: float) -> void:
	var dark := 1.0 - WET_DARKEN * w
	for e in _terrain_tex:
		var asset: Terrain3DTextureAsset = e[0]
		var orig: Color = e[1]
		var orig_rough: float = e[2]
		asset.albedo_color = Color(
			orig.r * dark * lerpf(1.0, 0.94, w),
			orig.g * dark,
			orig.b * dark * lerpf(1.0, 1.06, w),
			orig.a)
		asset.roughness = orig_rough - WET_ROUGH * w
		if _terrain != null and _terrain.assets != null:
			_terrain.assets.set_texture_asset(int(e[3]), asset)

func _apply_rain(rain_amt: float, focus: Vector3) -> void:
	var changed := absf(rain_amt - _applied_rain) > 0.02 or (rain_amt <= 0.02 and _applied_rain > 0.0)
	if changed:
		_applied_rain = rain_amt
		var r := clampf(rain_amt, 0.0, 1.0)
		if _ripple_mat != null:
			_ripple_mat.set_shader_parameter("rain", r)
		if _spring_mat != null:
			_spring_mat.set_shader_parameter("rain", r)
		if _puddle_mat != null:
			_puddle_mat.set_shader_parameter("rain", r)
		if _ripples != null:
			var active := r > 0.06
			_ripples.emitting = active
			if active:
				_ripples.amount_ratio = clampf(r, 0.05, 1.0)
	if _ripples != null and _ripples.emitting:
		var gy := focus.y
		if _terrain != null and _terrain.data != null:
			gy = _terrain.data.get_height(Vector3(focus.x, 0.0, focus.z))
		elif _world != null:
			var p := _world.get_node_or_null("Player") as Node3D
			if p != null:
				gy = p.global_position.y
		_ripples.global_position = Vector3(focus.x, gy + 0.06, focus.z)
