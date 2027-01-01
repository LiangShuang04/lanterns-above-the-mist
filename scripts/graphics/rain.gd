class_name RainFX
extends Node
## Rain and its aftermath for Weather: ripple rings on the ground around the camera,
## dark wet ground and slick ruin stone (terrain colour map darkening + low roughness),
## seeded puddles draped over the terrain with a dark reflective water shader and drop
## rings that fade out after the rain, ripple rings on the spirit spring, an overcast grey
## sky with a soft dim sun while raining, a much darker violet storm with lightning for
## tribulation, and wet darkening. Nothing here runs on its own: Weather.tick() calls
## update() and all work is quantised so dry weather costs nothing.

const RIPPLE_SHADER := "res://shaders/rain_ripple.gdshader"
const PUDDLE_SHADER := "res://shaders/rain_puddle.gdshader"
const RAIN_SKY_SHADER := "res://shaders/rain_sky.gdshader"
const PUDDLE_COUNT := 38
const PUDDLE_SEED := 20261231
const WET_STEPS := 8
const WET_DARKEN := 0.32
const WET_ROUGH := 0.42
const WET_COLOR_ALPHA := 0.07
const WET_COLOR_DARK := 0.82
const WET_GRASS_ALBEDO := 0.84
const WET_GRASS_DARK := 0.95
const WET_GRASS_ROUGH_DROP := 0.15
const WET_GLOSS_MAX := 1.15
const MASK_RES := 96
const MASK_HALF := 50.0
const CM_MIN := -64
const CM_SIZE := 128
const CM_TOTAL := CM_SIZE * CM_SIZE
const CM_FRAME_BUDGET := 6000.0
const CM_MIN_BUDGET := 64
const CM_MAX_BUDGET := 4096
const CM_FLUSH_TICKS := 8
const PROP_WET_DARKEN := 0.72
const PROP_WET_ROUGH := 0.22
const PROP_WET_SPECULAR := 0.82
const PROP_MAT_LIMIT := 96
const LIGHTNING_PERIOD := 6.5
const LIGHTNING_ENERGY := 0.85
const HM_SIZE := 96
const HM_HALF := 50.0
const PUDDLE_Y := 0.025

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
var _sky_rain_mat: ShaderMaterial
var _sky_is_rain := false
var _overcast_on := false
var _sky_synced := {}
var _sun: DirectionalLight3D
var _moon: DirectionalLight3D
var _terrain_tex: Array = []  # [asset, original albedo_color, original roughness, index]
var _prop_mats: Array = []  # [StandardMaterial3D, original albedo_color, original roughness, original metallic_specular]
var _prop_wet := -1.0
var _hm: Dictionary = {}
var _cm_orig: PackedColorArray
var _cm_orig_rough: PackedFloat32Array
var _cm_patch: PackedFloat32Array
var _cm_gloss: PackedFloat32Array
var _cm_dark: PackedFloat32Array
var _cm_ready: PackedByteArray
var _wet_mask_tex: ImageTexture
var _cm_noise: FastNoiseLite
var _cm_cursor := 0
var _cm_target := 0.0
var _cm_done := true
var _cm_dirty := false
var _cm_flush_tick := 0
var _wet_step := -1
var _built := false
var _applied_wet := -1.0
var _applied_rain := -1.0
var _applied_light := -1.0
var _applied_sky := -1.0
var _light_clock := 0.0
var _lightning_was_on := false

# tracked base values so DayNight's refreshes and our overcast overrides never fight
var _base_sun_col := Color.WHITE
var _wrote_sun_col := Color(-1, -1, -1)
var _base_sun_ang := 0.0
var _wrote_sun_ang := -999.0
var _base_sun_blur := 1.0
var _wrote_sun_blur := -999.0
var _base_sun_shad := 1.0
var _wrote_sun_shad := -999.0
var _base_sun_shadow_en := true
var _sun_shadow_off := false
var _base_moon_e := 0.0
var _wrote_moon_e := -999.0
var _base_amb_col := Color.BLACK
var _wrote_amb_col := Color(-1, -1, -1)
var _base_amb_e := 0.0
var _wrote_amb_e := -999.0
var _base_expo := 1.0
var _wrote_expo := -999.0
var _base_fog_col := Color.BLACK
var _wrote_fog_col := Color(-1, -1, -1)
var _base_fog_e := 0.0
var _wrote_fog_e := -999.0
var _base_fog_den := 0.0
var _wrote_fog_den := -999.0
var _base_vfog_den := 0.0
var _wrote_vfog_den := -999.0
var _base_vfog_alb := Color.BLACK
var _wrote_vfog_alb := Color(-1, -1, -1)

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
	_ripples.amount = 140
	_ripples.lifetime = 1.0
	_ripples.preprocess = 0.4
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
	pm.scale_min = 0.7
	pm.scale_max = 1.4
	_ripples.process_material = pm
	var q := PlaneMesh.new()
	q.size = Vector2(0.08, 0.08)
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

func _make_rain_sky_material() -> void:
	_sky_rain_mat = ShaderMaterial.new()
	_sky_rain_mat.shader = load(RAIN_SKY_SHADER)
	var cloud_tex: Variant = null
	if _sky_mat != null:
		cloud_tex = _sky_mat.get_shader_parameter("cloud_noise")
	if cloud_tex == null:
		cloud_tex = _make_cloud_noise()
	_sky_rain_mat.set_shader_parameter("cloud_noise", cloud_tex)
	_sky_rain_mat.set_shader_parameter("rain", 0.0)
	_sky_rain_mat.set_shader_parameter("tribulation", 0.0)
	_sky_rain_mat.set_shader_parameter("lightning", 0.0)

func _make_cloud_noise() -> NoiseTexture2D:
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
	if _terrain != null and _terrain.data != null:
		_cm_orig.resize(CM_TOTAL)
		_cm_orig_rough.resize(CM_TOTAL)
		_cm_patch.resize(CM_TOTAL)
		_cm_gloss.resize(CM_TOTAL)
		_cm_dark.resize(CM_TOTAL)
		_cm_ready.resize(CM_TOTAL)
		_cm_ready.fill(0)
		_cm_noise = FastNoiseLite.new()
		_cm_noise.seed = 77
		_cm_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_cm_noise.frequency = 0.075
		_cm_noise.fractal_octaves = 2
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
	_collect_wet_materials()
	_sun = _world.get_node_or_null("Sun") as DirectionalLight3D
	if _sun != null:
		_base_sun_shadow_en = _sun.shadow_enabled
	_moon = _world.get_node_or_null("MoonLight") as DirectionalLight3D
	_make_rain_sky_material()
	_prepare_heightmap()
	_build_puddles()

## StandardMaterial3D stone, rubble and wood props around the ruins, plus the terrain
## colour-map wetness: the built-in Terrain3D wetness lives in the colour map alpha
## (0.5 neutral, lower = glossier and reflecting the sky), so rain drives that too.
func _collect_wet_materials() -> void:
	if _world == null:
		return
	var seen := {}
	for path in ["Props", "Ruins", "Scenery/Boulders"]:
		var root := _world.get_node_or_null(path)
		if root == null:
			continue
		for n in root.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			if mi == null:
				continue
			_add_wet_material(mi.material_override, seen)
			if mi.mesh != null:
				for s in mi.mesh.get_surface_count():
					_add_wet_material(mi.mesh.surface_get_material(s), seen)
					_add_wet_material(mi.get_surface_override_material(s), seen)
		for n in root.find_children("*", "MultiMeshInstance3D", true, false):
			var mmi := n as MultiMeshInstance3D
			if mmi == null:
				continue
			_add_wet_material(mmi.material_override, seen)
			if mmi.multimesh != null and mmi.multimesh.mesh != null:
				var mesh := mmi.multimesh.mesh
				for s in mesh.get_surface_count():
					_add_wet_material(mesh.surface_get_material(s), seen)

func _add_wet_material(m: Material, seen: Dictionary) -> void:
	if not (m is StandardMaterial3D) or _prop_mats.size() >= PROP_MAT_LIMIT:
		return
	var sm := m as StandardMaterial3D
	if sm == null:
		return
	var id := sm.get_instance_id()
	if seen.has(id):
		return
	seen[id] = true
	if sm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		return
	if sm.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		return
	if sm.emission_enabled:
		return
	if sm.billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED:
		return
	if sm.roughness < 0.35:
		return
	_prop_mats.append([sm, sm.albedo_color, sm.roughness, sm.metallic_specular])

func _apply_prop_wet(w: float) -> void:
	if absf(w - _prop_wet) < 0.0001:
		return
	_prop_wet = w
	for e in _prop_mats:
		var m: StandardMaterial3D = e[0]
		if m == null or not is_instance_valid(m):
			continue
		var oa: Color = e[1]
		var orough: float = e[2]
		var ospec: float = e[3]
		if w <= 0.0001:
			m.albedo_color = oa
			m.roughness = orough
			m.metallic_specular = ospec
		else:
			var d := lerpf(1.0, PROP_WET_DARKEN, w)
			m.albedo_color = Color(oa.r * d, oa.g * d, oa.b * d, oa.a)
			m.roughness = maxf(0.05, lerpf(orough, minf(orough, PROP_WET_ROUGH), w))
			m.metallic_specular = lerpf(ospec, maxf(ospec, PROP_WET_SPECULAR), w)

## Slices the terrain colour-map wet pass (alpha gloss + dark tint) to stay inside the
## frame budget: only a bounded number of vertices is written per update, spread over frames.
func _step_terrain_color(wet_q: float, delta: float) -> void:
	if _terrain == null or _terrain.data == null or _cm_ready.is_empty():
		return
	if absf(wet_q - _cm_target) > 0.0001:
		_cm_target = wet_q
		_cm_cursor = 0
		_cm_done = false
	if _cm_done:
		return
	var budget := clampi(int(delta * CM_FRAME_BUDGET), CM_MIN_BUDGET, CM_MAX_BUDGET)
	var data := _terrain.data
	var processed := 0
	while processed < budget and _cm_cursor < CM_TOTAL:
		var i := _cm_cursor
		_cm_cursor += 1
		processed += 1
		var wx := CM_MIN + (i % CM_SIZE)
		var wz := CM_MIN + (i / CM_SIZE)
		var p := Vector3(wx, 0.0, wz)
		if _cm_ready[i] == 0:
			_cm_ready[i] = 1
			_cm_orig[i] = data.get_color(p)
			_cm_orig_rough[i] = data.get_roughness(p)
			var n := _cm_noise.get_noise_2d(wx, wz) if _cm_noise != null else 0.0
			_cm_patch[i] = 0.55 + 0.45 * (n * 0.5 + 0.5)
			var gw := _layer_gloss_weight(p)
			_cm_gloss[i] = gw
			_cm_dark[i] = WET_GRASS_DARK if gw < 0.1 else WET_COLOR_DARK
		var o := _cm_orig[i]
		var wt := wet_q * _cm_patch[i]
		if wt > 0.0001:
			var dark := lerpf(1.0, _cm_dark[i], wt)
			data.set_color(p, Color(o.r * dark, o.g * dark, o.b * dark, o.a))
			# Effective roughness drop: none on grass/forest floor (it only darkens, keeps
			# its colour), light on mud, stronger on rock and paving. The terrain shader
			# adds the per-layer asset roughness offset, so the channel compensates for it.
			var drop := 0.0
			if _cm_gloss[i] < 0.1:
				drop = wet_q * WET_GRASS_ROUGH_DROP
			else:
				drop = clampf(wt * _cm_gloss[i], 0.0, WET_GLOSS_MAX)
			var channel := clampf(0.5 + 0.5 * (WET_ROUGH * wet_q - drop), 0.05, 0.95)
			data.set_roughness(p, channel)
		else:
			data.set_color(p, o)
			data.set_roughness(p, _cm_orig_rough[i])
		_cm_dirty = true
	if _cm_cursor >= CM_TOTAL:
		_cm_cursor = 0
		_cm_done = true
	if _cm_dirty:
		_cm_flush_tick += 1
		if _cm_flush_tick >= CM_FLUSH_TICKS or _cm_done:
			_cm_flush_tick = 0
			_cm_dirty = false
			data.update_maps(Terrain3DRegion.TYPE_COLOR)

## Per-layer wetness gloss factor read from the terrain control map: grass and forest
## floor get none (they only darken), mud gets a little, rock and paving get the most.
func _layer_gloss_weight(p: Vector3) -> float:
	if _terrain == null or _terrain.data == null or _terrain.assets == null:
		return 0.0
	var d := _terrain.data
	var blend := clampf(d.get_control_blend(p), 0.0, 1.0)
	return _slot_gloss(d.get_control_base_id(p)) * (1.0 - blend) + _slot_gloss(d.get_control_overlay_id(p)) * blend

func _slot_gloss(slot: int) -> float:
	if slot < 0:
		return 0.0
	var t := _terrain.assets.get_texture_asset(slot)
	if t == null:
		return 0.0
	match String(t.name):
		"paving":
			return 0.9
		"rocky":
			return 0.5
		"mud":
			return 0.35
		_:
			return 0.0

## Ripple mask texture: 1 on paving (track, ruin aprons) and inside puddles, 0 elsewhere,
## so ground ripple rings only sparkle on puddles and paving, never on grass or bare soil.
func _build_wet_mask(xforms: Array[Transform3D]) -> void:
	var vals := PackedFloat32Array()
	vals.resize(MASK_RES * MASK_RES)
	vals.fill(0.0)
	var step := (2.0 * MASK_HALF) / float(MASK_RES)
	for gz in MASK_RES:
		var wz := -MASK_HALF + (float(gz) + 0.5) * step
		for gx in MASK_RES:
			var wx := -MASK_HALF + (float(gx) + 0.5) * step
			if _layer_gloss_weight(Vector3(wx, 0.0, wz)) > 0.6:
				vals[gz * MASK_RES + gx] = 1.0
	for xf in xforms:
		var o := xf.origin
		var bx := xf.basis.x
		var bz := xf.basis.z
		var bx2 := maxf(0.0001, bx.length_squared())
		var bz2 := maxf(0.0001, bz.length_squared())
		var rx := sqrt(bx2) * 0.5 + step
		var rz := sqrt(bz2) * 0.5 + step
		var x0 := clampi(int(floor((o.x - rx + MASK_HALF) / step)), 0, MASK_RES - 1)
		var x1 := clampi(int(ceil((o.x + rx + MASK_HALF) / step)), 0, MASK_RES - 1)
		var z0 := clampi(int(floor((o.z - rz + MASK_HALF) / step)), 0, MASK_RES - 1)
		var z1 := clampi(int(ceil((o.z + rz + MASK_HALF) / step)), 0, MASK_RES - 1)
		for gz in range(z0, z1 + 1):
			var wz := -MASK_HALF + (float(gz) + 0.5) * step
			for gx in range(x0, x1 + 1):
				var wx := -MASK_HALF + (float(gx) + 0.5) * step
				var rel := Vector3(wx - o.x, 0.0, wz - o.z)
				var lx := rel.dot(bx) / bx2
				var lz := rel.dot(bz) / bz2
				var rr := sqrt(lx * lx + lz * lz)
				var win := 1.0 - smoothstep(0.18, 0.36, rr)
				var idx := gz * MASK_RES + gx
				if win > vals[idx]:
					vals[idx] = win
	var img := Image.create(MASK_RES, MASK_RES, false, Image.FORMAT_RGBA8)
	for i in vals.size():
		var v := clampf(vals[i], 0.0, 1.0)
		img.set_pixel(i % MASK_RES, i / MASK_RES, Color(v, v, v, 1.0))
	_wet_mask_tex = ImageTexture.create_from_image(img)
	if _ripple_mat != null:
		_ripple_mat.set_shader_parameter("wet_mask", _wet_mask_tex)
		_ripple_mat.set_shader_parameter("mask_origin", Vector2(-MASK_HALF, -MASK_HALF))
		_ripple_mat.set_shader_parameter("mask_span", 2.0 * MASK_HALF)

func _prepare_heightmap() -> void:
	if _hm.is_empty():
		_hm = _build_height_texture()
	if _hm.is_empty() or _ripple_mat == null:
		return
	_ripple_mat.set_shader_parameter("height_tex", _hm["tex"])
	_ripple_mat.set_shader_parameter("hm_origin", Vector2(-HM_HALF, -HM_HALF))
	_ripple_mat.set_shader_parameter("hm_size", 2.0 * HM_HALF)
	_ripple_mat.set_shader_parameter("height_range", _hm["range"])
	_ripple_mat.set_shader_parameter("y_offset", PUDDLE_Y + 0.01)
	_ripple_mat.set_shader_parameter("use_height", 1.0)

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
	# puddles collect on soil and stone (mud basins, paving, rocky ground), never on grass
	if _layer_gloss_weight(Vector3(p.x, 0.0, p.y)) < 0.2:
		return Transform3D()
	var h := _flat_height(p, size * 0.42)
	if h <= -900.0 or _near_spring(p):
		return Transform3D()
	var sx := size * rng.randf_range(0.85, 1.25)
	var sz := size * rng.randf_range(0.8, 1.2)
	var b := Basis().scaled(Vector3(sx, 1.0, sz)).rotated(Vector3.UP, rng.randf() * TAU)
	return Transform3D(b, Vector3(p.x, h + y_offset, p.y))

func _build_height_texture() -> Dictionary:
	if _terrain == null or _terrain.data == null:
		return {}
	var d := _terrain.data
	var hs := PackedFloat32Array()
	hs.resize(HM_SIZE * HM_SIZE)
	var hmin := 1e9
	var hmax := -1e9
	var step := (2.0 * HM_HALF) / float(HM_SIZE)
	for y in HM_SIZE:
		var wz := -HM_HALF + (float(y) + 0.5) * step
		for x in HM_SIZE:
			var wx := -HM_HALF + (float(x) + 0.5) * step
			var h := d.get_height(Vector3(wx, 0.0, wz))
			hs[y * HM_SIZE + x] = h
			if h < hmin:
				hmin = h
			if h > hmax:
				hmax = h
	var span := maxf(0.001, hmax - hmin)
	var img := Image.create(HM_SIZE, HM_SIZE, false, Image.FORMAT_RGBA8)
	for i in hs.size():
		var v := clampf((hs[i] - hmin) / span, 0.0, 1.0)
		var q := int(round(v * 65535.0))
		img.set_pixel(i % HM_SIZE, i / HM_SIZE, Color(float((q >> 8) & 255) / 255.0, float(q & 255) / 255.0, 0.0, 1.0))
	return {"tex": ImageTexture.create_from_image(img), "range": Vector2(hmin, hmax)}

func _build_puddles() -> void:
	if _terrain == null or _terrain.data == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = PUDDLE_SEED
	var xforms: Array[Transform3D] = []
	var near := [Vector2(-3.4, -7.6), Vector2(2.7, -6.2), Vector2(-1.3, -12.2), Vector2(5.6, -11.4), Vector2(-7.2, -14.5), Vector2(1.0, -17.5)]
	for p in near:
		var xf := _make_puddle_xform(p, rng.randf_range(1.7, 2.5), 0.0, rng)
		if xf != Transform3D():
			xforms.append(xf)
	# small scattered puddles near the start, so the rain reads as puddles even close up
	var small := [Vector2(-5.4, -9.3), Vector2(4.1, -8.2), Vector2(0.6, -5.6), Vector2(-2.6, -10.8), Vector2(7.2, -13.4), Vector2(-8.3, -9.2)]
	for p in small:
		var xf := _make_puddle_xform(p, rng.randf_range(0.65, 0.95), 0.0, rng)
		if xf != Transform3D():
			xforms.append(xf)
	# puddles along the old paving track in front of the start, so the first view reads wet
	for tx in [-9.0, -5.5, -2.0, 1.5, 5.0, 8.5]:
		var tp := Vector2(tx, Dressing.track_z(tx) + rng.randf_range(-0.5, 0.5))
		var xf := _make_puddle_xform(tp, rng.randf_range(0.8, 1.4), 0.0, rng)
		if xf != Transform3D():
			xforms.append(xf)
	var tries := 0
	while xforms.size() < PUDDLE_COUNT and tries < PUDDLE_COUNT * 12:
		tries += 1
		var p := Vector2(rng.randf_range(-46.0, 46.0), rng.randf_range(-46.0, 46.0))
		var xf := _make_puddle_xform(p, rng.randf_range(0.9, 2.6), 0.0, rng)
		if xf != Transform3D():
			xforms.append(xf)
	_build_wet_mask(xforms)
	if xforms.is_empty():
		return
	if _hm.is_empty():
		_hm = _build_height_texture()
	if _hm.is_empty():
		return
	var hm := _hm
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(1.0, 1.0)
	mesh.subdivide_width = 6
	mesh.subdivide_depth = 6
	_puddle_mat = ShaderMaterial.new()
	_puddle_mat.shader = load(PUDDLE_SHADER)
	_puddle_mat.set_shader_parameter("wet", 0.0)
	_puddle_mat.set_shader_parameter("rain", 0.0)
	_puddle_mat.set_shader_parameter("water_color", Color(0.008, 0.012, 0.016))
	_puddle_mat.set_shader_parameter("damp_color", Color(0.065, 0.055, 0.042))
	_puddle_mat.set_shader_parameter("water_roughness", 0.03)
	_puddle_mat.set_shader_parameter("height_tex", hm["tex"])
	_puddle_mat.set_shader_parameter("hm_origin", Vector2(-HM_HALF, -HM_HALF))
	_puddle_mat.set_shader_parameter("hm_size", 2.0 * HM_HALF)
	_puddle_mat.set_shader_parameter("height_range", hm["range"])
	_puddle_mat.set_shader_parameter("y_offset", PUDDLE_Y)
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
func update(delta: float, wet: float, rain_amt: float, tribulation: bool, focus: Vector3, storm: float = 0.0) -> void:
	_ensure_built()
	wetness = clampf(wet, 0.0, 1.0)
	rain = clampf(rain_amt, 0.0, 1.0)
	_update_lightning(delta, tribulation)
	var active := rain > 0.02 or tribulation
	if active or _overcast_on:
		_overcast_on = active
		_apply_atmosphere(wetness, rain, tribulation, storm)
		_apply_sky_rain(rain, tribulation)
	_apply_wet(wetness, focus, delta)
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
			_lightning_light.light_energy = energy * 0.45
			_lightning_light.visible = energy > 0.004
	if _sky_mat != null:
		var v := clampf(flash / maxf(0.001, LIGHTNING_ENERGY), 0.0, 1.0)
		if absf(v - _applied_sky) > 0.01 or (v == 0.0 and _applied_sky != 0.0):
			_applied_sky = v
			_sky_mat.set_shader_parameter("lightning", v)
			if _sky_rain_mat != null:
				_sky_rain_mat.set_shader_parameter("lightning", v)

func _apply_sky_rain(rain_amt: float, tribulation: bool) -> void:
	if _env == null or _env.sky == null:
		return
	var r := clampf(rain_amt, 0.0, 1.0)
	if r > 0.02 and _sky_rain_mat != null:
		if not _sky_is_rain:
			_sky_is_rain = true
			_env.sky.sky_material = _sky_rain_mat
		if _sky_mat != null:
			for key in ["sun_direction", "sun_color", "sun_energy", "night"]:
				var v: Variant = _sky_mat.get_shader_parameter(key)
				if v != null:
					_sky_synced_set(key, v)
		_sky_synced_set("rain", r)
		_sky_synced_set("tribulation", 1.0 if tribulation else 0.0)
	elif _sky_mat != null:
		if _sky_is_rain or _env.sky.sky_material != _sky_mat:
			_sky_is_rain = false
			_env.sky.sky_material = _sky_mat

func _sky_synced_set(key: String, value: Variant) -> void:
	if _sky_synced.has(key) and _sky_synced[key] == value:
		return
	_sky_synced[key] = value
	_sky_rain_mat.set_shader_parameter(key, value)

## Overcast look: dim soft cool sun, soft faint shadows, grey-violet ambient and thick mist.
func _apply_atmosphere(wet: float, rain_amt: float, tribulation: bool, storm: float) -> void:
	if _env == null:
		return
	var r := clampf(rain_amt, 0.0, 1.0)
	var tb := 1.0 if tribulation else 0.0
	var cool := Color(0.64, 0.70, 0.80)
	var violet := Color(0.40, 0.34, 0.60)
	if _sun != null:
		# Sun energy is dimmed by DayNight's rain factor; RainFX only softens its colour
		# and shadows here so DayNight's periodic refresh and this override never fight.
		var ccur := _sun.light_color
		if _color_diff(ccur, _wrote_sun_col) > 0.003:
			_base_sun_col = ccur
		var scol := _base_sun_col.lerp(cool, r * 0.9).lerp(violet, tb * 0.7)
		if _color_diff(scol, _wrote_sun_col) > 0.003:
			_sun.light_color = scol
			_wrote_sun_col = scol
		var ang := _sun.light_angular_distance
		if absf(ang - _wrote_sun_ang) > 0.001:
			_base_sun_ang = ang
		var sang := _base_sun_ang + 4.0 * r + 1.5 * tb
		if absf(sang - _wrote_sun_ang) > 0.001:
			_sun.light_angular_distance = sang
			_wrote_sun_ang = sang
		var blur := _sun.shadow_blur
		if absf(blur - _wrote_sun_blur) > 0.001:
			_base_sun_blur = blur
		var sblur := _base_sun_blur + 3.5 * r + 1.0 * tb
		if absf(sblur - _wrote_sun_blur) > 0.001:
			_sun.shadow_blur = sblur
			_wrote_sun_blur = sblur
		var shad := _sun.shadow_opacity
		if absf(shad - _wrote_sun_shad) > 0.001:
			_base_sun_shad = shad
		var sshad := _base_sun_shad * lerpf(1.0, 0.22, r) * lerpf(1.0, 0.70, tb)
		if absf(sshad - _wrote_sun_shad) > 0.001:
			_sun.shadow_opacity = sshad
			_wrote_sun_shad = sshad
		# an overcast rain sky casts no directional shadows at all
		var want_shadow_off := r > 0.02 or tb > 0.0
		if want_shadow_off:
			if _sun.shadow_enabled:
				_sun.shadow_enabled = false
			_sun_shadow_off = true
		elif _sun_shadow_off:
			_sun.shadow_enabled = _base_sun_shadow_en
			_sun_shadow_off = false
	if _moon != null:
		var mcur := _moon.light_energy
		if absf(mcur - _wrote_moon_e) > 0.0005:
			_base_moon_e = mcur
		var mtarget := _base_moon_e * lerpf(1.0, 0.55, r)
		if absf(mtarget - _wrote_moon_e) > 0.0005:
			_moon.light_energy = mtarget
			_wrote_moon_e = mtarget
	# ambient
	var acur := _env.ambient_light_color
	if _color_diff(acur, _wrote_amb_col) > 0.003:
		_base_amb_col = acur
	var acol := _base_amb_col.lerp(Color(0.50, 0.55, 0.62), r * 0.85).lerp(Color(0.30, 0.24, 0.48), tb * 0.8)
	if _color_diff(acol, _wrote_amb_col) > 0.003:
		_env.ambient_light_color = acol
		_wrote_amb_col = acol
	var ae := _env.ambient_light_energy
	if absf(ae - _wrote_amb_e) > 0.0005:
		_base_amb_e = ae
	var atarget := _base_amb_e * lerpf(1.0, 1.70, r) * lerpf(1.0, 0.40, tb)
	if absf(atarget - _wrote_amb_e) > 0.0005:
		_env.ambient_light_energy = atarget
		_wrote_amb_e = atarget
	# exposure
	var ex := _env.tonemap_exposure
	if absf(ex - _wrote_expo) > 0.0005:
		_base_expo = ex
	var extarget := _base_expo * lerpf(1.0, 0.95, r) * lerpf(1.0, 0.52, tb)
	if absf(extarget - _wrote_expo) > 0.0005:
		_env.tonemap_exposure = extarget
		_wrote_expo = extarget
	# fog light
	var fcur := _env.fog_light_color
	if _color_diff(fcur, _wrote_fog_col) > 0.003:
		_base_fog_col = fcur
	var fcol := _base_fog_col.lerp(Color(0.48, 0.53, 0.60), r).lerp(Color(0.17, 0.13, 0.28), tb)
	if _color_diff(fcol, _wrote_fog_col) > 0.003:
		_env.fog_light_color = fcol
		_wrote_fog_col = fcol
	var fe := _env.fog_light_energy
	if absf(fe - _wrote_fog_e) > 0.0005:
		_base_fog_e = fe
	var fetarget := _base_fog_e * lerpf(1.0, 0.95, r)
	if absf(fetarget - _wrote_fog_e) > 0.0005:
		_env.fog_light_energy = fetarget
		_wrote_fog_e = fetarget
	# mist density: rain adds its own mist, less when a storm already thickened it
	var mist_extra := r * (1.0 - 0.82 * clampf(storm, 0.0, 1.0))
	var fd := _env.fog_density
	if absf(fd - _wrote_fog_den) > 1e-6:
		_base_fog_den = fd
	var fdtarget := _base_fog_den * lerpf(1.0, 2.0, mist_extra)
	if absf(fdtarget - _wrote_fog_den) > 1e-6:
		_env.fog_density = fdtarget
		_wrote_fog_den = fdtarget
	var vd := _env.volumetric_fog_density
	if absf(vd - _wrote_vfog_den) > 1e-6:
		_base_vfog_den = vd
	var vdtarget := _base_vfog_den * lerpf(1.0, 2.6, mist_extra)
	if absf(vdtarget - _wrote_vfog_den) > 1e-6:
		_env.volumetric_fog_density = vdtarget
		_wrote_vfog_den = vdtarget
	var va := _env.volumetric_fog_albedo
	if _color_diff(va, _wrote_vfog_alb) > 0.003:
		_base_vfog_alb = va
	var valb := _base_vfog_alb.lerp(Color(0.45, 0.49, 0.55), r).lerp(Color(0.13, 0.10, 0.22), tb)
	if _color_diff(valb, _wrote_vfog_alb) > 0.003:
		_env.volumetric_fog_albedo = valb
		_wrote_vfog_alb = valb

func _color_diff(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))

func _apply_wet(wet: float, focus: Vector3, delta := 0.0) -> void:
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
	var step := int(round(wet * WET_STEPS))
	var q := float(step) / float(WET_STEPS)
	if step != _wet_step:
		_wet_step = step
		_apply_prop_wet(q)
		if not _terrain_tex.is_empty():
			_apply_terrain_wet(q)
	_step_terrain_color(q, maxf(delta, 0.0))

## Darken and gloss every terrain texture layer (uniform update, no map rebuild).
func _apply_terrain_wet(w: float) -> void:
	for e in _terrain_tex:
		var asset: Terrain3DTextureAsset = e[0]
		var orig: Color = e[1]
		var orig_rough: float = e[2]
		var aname := String(asset.name)
		var is_grass := aname == "grass" or aname == "forest floor"
		# grass keeps its hue and only darkens to about x0.8; soil and stone go darker
		var dark := lerpf(1.0, WET_GRASS_ALBEDO, w) if is_grass else 1.0 - WET_DARKEN * w
		asset.albedo_color = Color(orig.r * dark, orig.g * dark, orig.b * dark, orig.a)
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
