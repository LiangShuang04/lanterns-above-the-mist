class_name AmbientLife
extends Node3D
## Ambient life and wonder: waterfalls pouring off the floating peaks into mid-air mist,
## flocks of white spirit birds circling slowly between the karst peaks, drifting bamboo
## leaves near the groves and the player, jade fireflies at night and petals by day, a
## low cloud sea ring around the far peak bases, and the air itself: one shared wind with
## gusts that pushes every drifting particle, low dust lifted by the gusts, and warm
## embers rising from the sect lanterns at night. Built from fixed seeds; the only per-frame
## work is a few transforms, the flock rotations, the shared wind and a refresh every 0.25 s.
##
## Frozen-team interface: static build(world) -> Node3D (child "AmbientLife").

const SEED := 9100
const CLOUD_Y := -6.0
const CLOUD_INNER := 108.0
const CLOUD_OUTER := 720.0
const CLOUD_SHELLS := 6
const CLOUD_SEGS := 72
const LEAF_GROVE_MAX := 8
const NIGHT_REFRESH_SEC := 0.25
const EMBER_AMOUNT := 6
const EMBER_LIFETIME := 3.4
const EMBER_RANGE := 26.0
const EMBER_CHAMBER_Y := 1.45
const DUST_AMOUNT := 26
const WIND_BASE := 0.55
const WIND_GUST := 1.1
const WIND_STORM_MUL := 2.2
const WIND_BASE_YAW := deg_to_rad(35.0)

## Flock orbits between the karst rings (outside the walls, between the near and mid peaks).
const FLOCKS := [
	{"center": Vector3(-90.0, 46.0, -150.0), "radius": 46.0, "speed": 0.075, "count": 9, "phase": 0.4},
	{"center": Vector3(110.0, 58.0, -120.0), "radius": 52.0, "speed": 0.065, "count": 8, "phase": 2.1},
	{"center": Vector3(25.0, 50.0, 155.0), "radius": 60.0, "speed": 0.070, "count": 8, "phase": 4.0},
	{"center": Vector3(-155.0, 44.0, 60.0), "radius": 44.0, "speed": 0.080, "count": 7, "phase": 5.2},
]

var _flocks: Array = []       # [flock node, angular speed, base y, bob phase]
var _waterfalls: Array = []   # [waterfall node, floating peak node]
var _player: Node3D
var _day_night: Node
var _weather: Node
var _night := -1.0
var _storm := 0.0
var _light_t := 0.0
var _clock := 0.0
var _water_mat: ShaderMaterial
var _bird_mat: ShaderMaterial
var _cloud_mat: ShaderMaterial
var _motes: GPUParticles3D
var _petals: GPUParticles3D
var _player_leaves: GPUParticles3D
var _dust: GPUParticles3D
var _wind_clock := 0.0
var _wind_dir := Vector3(1.0, 0.0, 0.0)
var _base := WIND_BASE
var _wind_speed := WIND_BASE
var _gust := 0.0
var _wind_targets: Array = []  # [ParticleProcessMaterial, wind weight, gust lift weight, still-air gravity]
var _embers: Array = []        # [GPUParticles3D, Vector3 lantern ground position]

static func build(world: Node3D) -> Node3D:
	var old := world.get_node_or_null("AmbientLife")
	if old:
		world.remove_child(old)
		old.queue_free()
	var a := AmbientLife.new()
	a.name = "AmbientLife"
	world.add_child(a)
	a._build(world)
	return a

func _build(world: Node3D) -> void:
	_player = world.get_node_or_null("Player") as Node3D
	_day_night = _find_day_night()
	_weather = world.get_node_or_null("Weather")
	_build_waterfalls(world)
	_build_birds()
	_build_leaves(world)
	_build_wind_dust()
	_build_embers(world)
	_build_cloud_sea()
	refresh(true)

func _process(delta: float) -> void:
	_clock += delta
	_update_wind(delta)
	_apply_wind()
	for f in _flocks:
		var flock: Node3D = f[0]
		if is_instance_valid(flock):
			flock.rotation.y += float(f[1]) * delta
			flock.position.y = float(f[2]) + sin(_clock * 0.17 + float(f[3])) * 2.2
	for w in _waterfalls:
		if not is_instance_valid(w[0]):
			continue
		var node: Node3D = w[0]
		if not is_instance_valid(w[1]):
			w[1] = _find_peak(int(w[2]))
		if is_instance_valid(w[1]):
			var peak: Node3D = w[1]
			node.position.y = peak.position.y - 0.4
	if _player != null and is_instance_valid(_player):
		var p := _player.global_position
		if _player_leaves != null:
			_player_leaves.global_position = p + Vector3(0.0, 4.0, 0.0)
		if _motes != null:
			_motes.global_position = p + Vector3(0.0, 2.2, 0.0)
		if _petals != null:
			_petals.global_position = p + Vector3(0.0, 4.2, 0.0)
		if _dust != null:
			_dust.global_position = p + Vector3(0.0, 0.9, 0.0)
	_light_t += delta
	if _light_t >= NIGHT_REFRESH_SEC:
		_light_t = 0.0
		refresh()

## Looks up the current floating peak at index idx (Scenery may have been rebuilt since build()).
func _find_peak(idx: int) -> Node3D:
	var parent := get_parent()
	if parent == null:
		return null
	var floats := parent.get_node_or_null("Scenery/FloatingPeaks")
	if floats == null or idx < 0 or idx >= floats.get_child_count():
		return null
	var peak := floats.get_child(idx) as Node3D
	if peak == null or peak.is_queued_for_deletion():
		return null
	return peak

func _find_day_night() -> Node:
	var parent := get_parent()
	if parent != null:
		var dn := parent.get_node_or_null("DayNight")
		if dn != null:
			return dn
	if is_inside_tree():
		for n in get_tree().get_nodes_in_group("DayNight"):
			return n
	return null

## Reads DayNight's light_level() and updates the night-dependent shaders and emitters.
func refresh(force := false) -> void:
	if _day_night == null or not is_instance_valid(_day_night):
		_day_night = _find_day_night()
	var light := 1.0
	if _day_night != null and _day_night.has_method("light_level"):
		light = clampf(float(_day_night.call("light_level")), 0.0, 1.0)
	var night := 1.0 - light
	if not force and absf(night - _night) < 0.015:
		_refresh_air()
		return
	_night = night
	if _water_mat != null:
		_water_mat.set_shader_parameter("night", night)
	if _bird_mat != null:
		_bird_mat.set_shader_parameter("night", night)
	if _cloud_mat != null:
		_cloud_mat.set_shader_parameter("night", night)
	var motes_on := night > 0.35
	var petals_on := night < 0.65
	if _motes != null:
		_motes.emitting = motes_on
		_motes.visible = motes_on
		_motes.amount_ratio = clampf((night - 0.25) / 0.5, 0.0, 1.0) if motes_on else 0.0
	if _petals != null:
		_petals.emitting = petals_on
		_petals.visible = petals_on
		_petals.amount_ratio = clampf((0.8 - night) / 0.5, 0.0, 1.0) if petals_on else 0.0
	_refresh_air()

# ---------------------------------------------------------------- wind, dust, embers

## One shared wind for every drifting particle: a slowly wandering direction, a calm base
## speed, gusts that swell and fade on two beating sines, and a storm multiplier read from
## the Weather node. Everything wind-driven reads _wind_dir/_wind_speed/_gust, so petals,
## leaves, dust and embers always move with the same air.
func _update_wind(delta: float) -> void:
	_wind_clock += delta
	var t := _wind_clock
	var yaw := WIND_BASE_YAW + 0.45 * sin(t * 0.041) + 0.28 * sin(t * 0.017 + 1.7)
	_wind_dir = Vector3(cos(yaw), 0.0, sin(yaw))
	var calm := WIND_BASE + 0.3 * (0.5 + 0.5 * sin(t * 0.083 + 2.1))
	# two beating sines: gusts swell and fade every few seconds, never a steady push
	var g := 0.5 + 0.5 * sin(t * 1.7) * sin(t * 0.55 + 1.3)
	_gust = smoothstep(0.6, 0.95, g) * WIND_GUST * (1.0 + 1.6 * _storm)
	_base = calm
	_wind_speed = calm * (1.0 + WIND_STORM_MUL * _storm) + _gust

## Pushes every registered particle material with the shared wind. Godot 4.8's
## ParticleProcessMaterial.linear_accel is 2D here, so the wind rides on gravity, which
## takes the same constant acceleration: gravity = still-air gravity + wind + gust lift.
func _apply_wind() -> void:
	for e in _wind_targets:
		var pm: ParticleProcessMaterial = e[0]
		var g: Vector3 = e[3]
		pm.gravity = g + _wind_dir * (_wind_speed * float(e[1])) + Vector3(0.0, _gust * float(e[2]), 0.0)

## Shared wind snapshot (for tests and other systems). The speed is always
## base * (1 + WIND_STORM_MUL * storm) + gust.
func wind_state() -> Dictionary:
	return {"dir": _wind_dir, "base": _base, "speed": _wind_speed, "gust": _gust, "storm": _storm}

## Low dust that hangs in the air round the player and is lifted when a gust passes; it
## thickens in storms (amount_ratio below).
func _build_wind_dust() -> void:
	var start := _player.global_position if _player != null else Vector3.ZERO
	_dust = GPUParticles3D.new()
	_dust.name = "WindDust"
	_dust.amount = DUST_AMOUNT
	_dust.lifetime = 5.0
	_dust.preprocess = 5.0
	_dust.local_coords = false
	_dust.position = start + Vector3(0.0, 0.9, 0.0)
	_dust.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_dust.visibility_aabb = AABB(Vector3(-14.0, -4.0, -14.0), Vector3(28.0, 12.0, 28.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(7.0, 0.8, 7.0)
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 45.0
	pm.initial_velocity_min = 0.05
	pm.initial_velocity_max = 0.3
	pm.gravity = Vector3(0.0, -0.02, 0.0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.5
	pm.turbulence_noise_scale = 3.0
	pm.scale_min = 0.5
	pm.scale_max = 1.5
	pm.color = Color(0.85, 0.80, 0.70, 0.4)
	pm.alpha_curve = _fade_curve()
	_dust.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.16, 0.16)
	var mm := StandardMaterial3D.new()
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mm.billboard_keep_scale = true
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mm.vertex_color_use_as_albedo = true
	mm.albedo_color = Color(0.62, 0.58, 0.50, 0.5)
	mm.albedo_texture = Dressing._soft_dot()
	mm.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mm.distance_fade_min_distance = 0.8
	mm.distance_fade_max_distance = 3.5
	q.material = mm
	_dust.draw_pass_1 = q
	add_child(_dust)
	_wind_targets.append([pm, 0.85, 1.2, Vector3(0.0, -0.02, 0.0)])

## Warm embers that rise from the glowing chambers of the sect's stone lanterns at night,
## within EMBER_RANGE of the player; a lantern the player walks away from stops emitting.
func _build_embers(world: Node3D) -> void:
	var holder := Node3D.new()
	holder.name = "Embers"
	add_child(holder)
	var lanterns := world.get_node_or_null("SectTemple/Lanterns")
	if lanterns == null:
		return
	for c in lanterns.get_children():
		var marker := c as Node3D
		if marker == null or not marker.has_meta("glow"):
			continue
		var pos := marker.global_position + Vector3(0.0, EMBER_CHAMBER_Y, 0.0)
		var e := _make_ember("Ember%02d" % holder.get_child_count(), pos)
		holder.add_child(e)
		_embers.append([e, marker.global_position])

func _make_ember(node_name: String, pos: Vector3) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = node_name
	p.amount = EMBER_AMOUNT
	p.lifetime = EMBER_LIFETIME
	p.preprocess = EMBER_LIFETIME
	p.local_coords = false
	p.position = pos
	p.emitting = false
	p.visible = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-2.5, -1.0, -2.5), Vector3(5.0, 7.0, 5.0))
	p.visibility_range_end = 42.0
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(0.12, 0.06, 0.12)
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 22.0
	pm.initial_velocity_min = 0.25
	pm.initial_velocity_max = 0.7
	pm.gravity = Vector3(0.0, 0.12, 0.0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.35
	pm.turbulence_noise_scale = 1.6
	pm.scale_min = 0.5
	pm.scale_max = 1.1
	pm.color = Color(1.0, 0.62, 0.25, 0.9)
	pm.alpha_curve = _fade_curve()
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.05, 0.05)
	var mm := StandardMaterial3D.new()
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mm.billboard_keep_scale = true
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mm.vertex_color_use_as_albedo = true
	mm.albedo_color = Color(1.0, 0.70, 0.35, 0.9)
	mm.albedo_texture = Dressing._soft_dot()
	mm.emission_enabled = true
	mm.emission = Color(1.0, 0.55, 0.20)
	mm.emission_energy_multiplier = 0.85
	mm.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mm.distance_fade_min_distance = 0.8
	mm.distance_fade_max_distance = 3.0
	q.material = mm
	p.draw_pass_1 = q
	_wind_targets.append([pm, 0.55, 0.15, Vector3(0.0, 0.12, 0.0)])
	return p

## Reads the storm level from the Weather node and switches the air effects that depend on
## it and on the night: embers only near lit lanterns at night, dust thickens in gusts and
## storms. Runs on every 0.25 s refresh, even when the night level has not changed.
func _refresh_air() -> void:
	if _weather != null and is_instance_valid(_weather) and "storm" in _weather:
		_storm = clampf(float(_weather.get("storm")), 0.0, 1.0)
	var ember_on := _night > 0.35
	for e in _embers:
		var node: GPUParticles3D = e[0]
		if not is_instance_valid(node):
			continue
		var near := _player != null and is_instance_valid(_player) and node.global_position.distance_to(_player.global_position) < EMBER_RANGE
		var on := ember_on and near
		node.emitting = on
		node.visible = on
	if _dust != null:
		_dust.amount_ratio = clampf(0.45 + 0.4 * _storm + 0.35 * _gust, 0.4, 1.0)

# ------------------------------------------------------------------ waterfalls

func _build_waterfalls(world: Node3D) -> void:
	var holder := Node3D.new()
	holder.name = "Waterfalls"
	add_child(holder)
	var floats := world.get_node_or_null("Scenery/FloatingPeaks")
	if floats == null:
		return
	_water_mat = ShaderMaterial.new()
	_water_mat.shader = load("res://shaders/waterfall.gdshader")
	var spray_quad := QuadMesh.new()
	spray_quad.size = Vector2(1.4, 1.4)
	spray_quad.material = _spray_material(0.55)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 11
	var idx := 0
	for c in floats.get_children():
		var peak := c as MeshInstance3D
		if peak == null or peak.mesh == null:
			continue
		var aabb := peak.mesh.get_aabb()
		var rim_r := clampf(minf(aabb.size.x, aabb.size.z) * 0.33, 8.0, 20.0)
		var depth := clampf(-aabb.position.y * 0.78, 6.0, 24.0)
		var base_pos: Vector3 = peak.get_meta("base_position") if peak.has_meta("base_position") else peak.position
		var to_centre := Vector2(-base_pos.x, -base_pos.z)
		if to_centre.length() < 0.1:
			to_centre = Vector2(0.0, 1.0)
		to_centre = to_centre.normalized()
		var wf := Node3D.new()
		wf.name = "Waterfall%d" % idx
		wf.position = Vector3(base_pos.x + to_centre.x * rim_r, base_pos.y - 0.4, base_pos.z + to_centre.y * rim_r)
		wf.rotation.y = atan2(to_centre.x, to_centre.y)
		holder.add_child(wf)
		var ribbon := MeshInstance3D.new()
		ribbon.name = "Ribbon"
		ribbon.mesh = _ribbon_mesh(rng.randf_range(3.0, 4.2), depth, 14)
		ribbon.material_override = _water_mat
		ribbon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ribbon.extra_cull_margin = 2.0
		wf.add_child(ribbon)
		var spray := GPUParticles3D.new()
		spray.name = "Spray"
		spray.amount = 24
		spray.lifetime = 2.6
		spray.preprocess = 2.6
		spray.local_coords = false
		spray.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		spray.visibility_aabb = AABB(Vector3(-8.0, -10.0, -8.0), Vector3(16.0, 16.0, 16.0))
		spray.visibility_range_end = 650.0
		var pm := ParticleProcessMaterial.new()
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		pm.emission_box_extents = Vector3(1.6, 0.35, 0.5)
		pm.direction = Vector3(0.0, -0.55, 0.0)
		pm.spread = 62.0
		pm.initial_velocity_min = 0.5
		pm.initial_velocity_max = 1.5
		pm.gravity = Vector3(0.0, -1.3, 0.0)
		pm.scale_min = 0.7
		pm.scale_max = 1.7
		pm.color = Color(0.86, 0.94, 1.0, 0.6)
		pm.alpha_curve = _spray_curve()
		spray.process_material = pm
		spray.draw_pass_1 = spray_quad
		spray.position = Vector3(0.0, -depth * 0.8, -0.25)
		wf.add_child(spray)
		_waterfalls.append([wf, peak, idx])
		idx += 1

static func _ribbon_mesh(width: float, length: float, segs: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in segs:
		var t0 := float(j) / float(segs)
		var t1 := float(j + 1) / float(segs)
		var w0 := width * (1.0 + 0.18 * t0)
		var w1 := width * (1.0 + 0.18 * t1)
		# slight outward arc so the fall reads as a ribbon away from the cliff
		var z0 := -0.9 * t0 * t0
		var z1 := -0.9 * t1 * t1
		var y0 := -length * t0
		var y1 := -length * t1
		var p00 := Vector3(-w0 * 0.5, y0, z0)
		var p01 := Vector3(w0 * 0.5, y0, z0)
		var p10 := Vector3(-w1 * 0.5, y1, z1)
		var p11 := Vector3(w1 * 0.5, y1, z1)
		var n := Vector3(0.0, 0.0, 1.0)
		_quad_uv(st, p00, Vector2(0.0, t0), p01, Vector2(1.0, t0), p11, Vector2(1.0, t1), p10, Vector2(0.0, t1), n)
	return st.commit()

static func _quad_uv(st: SurfaceTool, a: Vector3, ua: Vector2, b: Vector3, ub: Vector2, c: Vector3, uc: Vector2, d: Vector3, ud: Vector2, n: Vector3) -> void:
	st.set_normal(n)
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_normal(n)
	st.set_uv(ub)
	st.add_vertex(b)
	st.set_normal(n)
	st.set_uv(uc)
	st.add_vertex(c)
	st.set_normal(n)
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_normal(n)
	st.set_uv(uc)
	st.add_vertex(c)
	st.set_normal(n)
	st.set_uv(ud)
	st.add_vertex(d)

# ------------------------------------------------------------------ spirit birds

func _build_birds() -> void:
	var holder := Node3D.new()
	holder.name = "Birds"
	add_child(holder)
	_bird_mat = ShaderMaterial.new()
	_bird_mat.shader = load("res://shaders/spirit_bird.gdshader")
	var mesh := _bird_mesh()
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 31
	for fi in FLOCKS.size():
		var spec: Dictionary = FLOCKS[fi]
		var flock := Node3D.new()
		flock.name = "Flock%d" % fi
		var center: Vector3 = spec["center"]
		flock.position = center
		var yaw0 := float(spec["phase"]) + rng.randf_range(0.0, TAU)
		flock.rotation.y = yaw0
		holder.add_child(flock)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = mesh
		var count: int = int(spec["count"])
		mm.instance_count = count
		var orbit: float = spec["radius"]
		var lead := Vector3(orbit, 0.0, 0.0)
		for i in count:
			var side := 0
			if i > 0:
				side = -1 if i % 2 == 1 else 1
			var rank := (i + 1) / 2
			var lateral := side * rank * 2.0 + rng.randf_range(-0.4, 0.4)
			var behind := rank * 2.3 + rng.randf_range(-0.4, 0.4)
			var pos := lead + Vector3(lateral, rng.randf_range(-1.2, 1.2), behind)
			var bank := deg_to_rad(12.0) + rng.randf_range(-0.08, 0.08)
			var sc := rng.randf_range(0.82, 1.18)
			var basis := Basis.from_euler(Vector3(rng.randf_range(-0.07, 0.07), rng.randf_range(-0.12, 0.12), bank)).scaled(Vector3.ONE * sc)
			mm.set_instance_transform(i, Transform3D(basis, pos))
			mm.set_instance_custom_data(i, Color(rng.randf() * TAU, sc, 0.0, 0.0))
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Flock%dBirds" % fi
		mmi.multimesh = mm
		mmi.material_override = _bird_mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flock.add_child(mmi)
		_flocks.append([flock, float(spec["speed"]), center.y, float(spec["phase"])])

## Bird faces -Z, wings spread along +/-X; UV2.x is the wing weight (0 body .. 1 tip).
static func _bird_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var nose := Vector3(0.0, 0.0, -0.78)
	var tail := Vector3(0.0, 0.02, 0.55)
	var top := Vector3(0.0, 0.13, -0.05)
	var belly := Vector3(0.0, -0.09, -0.05)
	var left := Vector3(-0.13, 0.0, -0.05)
	var right := Vector3(0.13, 0.0, -0.05)
	for f in [[nose, top, left], [nose, left, belly], [nose, belly, right], [nose, right, top],
			[tail, left, top], [tail, belly, left], [tail, right, belly], [tail, top, right]]:
		_tri(st, f[0], 0.0, f[1], 0.0, f[2], 0.0, false)
	# trailing tail fan
	var t0 := Vector3(-0.09, 0.02, 0.45)
	var t1 := Vector3(0.09, 0.02, 0.45)
	var t2 := Vector3(0.05, 0.04, 1.25)
	var t3 := Vector3(-0.05, 0.04, 1.25)
	_tri(st, t0, 0.0, t1, 0.0, t2, 0.25, true)
	_tri(st, t0, 0.0, t2, 0.25, t3, 0.25, true)
	# wings: root -> mid -> tip, swept slightly back
	for side in [-1.0, 1.0]:
		var rf := Vector3(side * 0.11, 0.03, -0.35)
		var rb := Vector3(side * 0.11, 0.03, 0.30)
		var mf := Vector3(side * 0.88, 0.06, -0.28)
		var mb := Vector3(side * 0.88, 0.06, 0.34)
		var tf := Vector3(side * 1.68, 0.08, 0.02)
		var tb := Vector3(side * 1.68, 0.08, 0.24)
		_tri(st, rf, 0.0, rb, 0.0, mb, 0.55, true)
		_tri(st, rf, 0.0, mb, 0.55, mf, 0.55, true)
		_tri(st, mf, 0.55, mb, 0.55, tb, 1.0, true)
		_tri(st, mf, 0.55, tb, 1.0, tf, 1.0, true)
	st.generate_normals()
	return st.commit()

static func _tri(st: SurfaceTool, a: Vector3, wa: float, b: Vector3, wb: float, c: Vector3, wc: float, up_only: bool) -> void:
	var n := (b - a).cross(c - a)
	if n.length() < 0.00001:
		return
	n = n.normalized()
	if up_only and n.y < 0.0:
		n = -n
	st.set_normal(n)
	st.set_uv2(Vector2(wa, 0.0))
	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(a)
	st.set_normal(n)
	st.set_uv2(Vector2(wb, 0.0))
	st.set_uv(Vector2(0.5, 0.0))
	st.add_vertex(b)
	st.set_normal(n)
	st.set_uv2(Vector2(wc, 0.0))
	st.set_uv(Vector2(1.0, 0.0))
	st.add_vertex(c)

# ------------------------------------------------------------------ leaves, motes, petals

func _build_leaves(world: Node3D) -> void:
	var tex := _leaf_texture()
	var leaf_mat := _particle_leaf_material(tex, Color(0.74, 0.84, 0.38, 1.0))
	var petal_mat := _particle_leaf_material(tex, Color(0.99, 0.84, 0.88, 1.0))
	var grove_holder := Node3D.new()
	grove_holder.name = "BambooLeaves"
	add_child(grove_holder)
	var colliders := world.get_node_or_null("Scenery/Bamboo/Colliders")
	if colliders != null:
		var bodies := colliders.get_children()
		var n := bodies.size()
		if n > 0:
			var step := maxi(1, n / LEAF_GROVE_MAX)
			var made := 0
			for i in range(0, n, step):
				if made >= LEAF_GROVE_MAX:
					break
				var body := bodies[i] as Node3D
				if body == null:
					continue
				var gy := body.position.y - 2.5
				var e := _make_falling_emitter("GroveLeaves%02d" % made, 12, 7.5, Vector3(2.6, 1.4, 2.6), Vector3(0.85, -0.35, 0.35), 32.0, 0.45, 1.2, Vector3(0.0, -0.55, 0.0), Vector2(0.16, 0.09), leaf_mat, Vector3(body.position.x, gy + 4.4, body.position.z))
				e.visibility_range_end = 48.0
				grove_holder.add_child(e)
				made += 1
	# local emitters that follow the player
	var start := _player.global_position if _player != null else Vector3.ZERO
	_player_leaves = _make_falling_emitter("PlayerLeaves", 14, 8.0, Vector3(6.0, 2.4, 6.0), Vector3(0.85, -0.3, 0.35), 34.0, 0.45, 1.2, Vector3(0.0, -0.5, 0.0), Vector2(0.16, 0.09), leaf_mat, start + Vector3(0.0, 4.0, 0.0))
	add_child(_player_leaves)
	_petals = _make_falling_emitter("Petals", 20, 7.0, Vector3(7.0, 2.2, 7.0), Vector3(0.8, -0.35, 0.3), 38.0, 0.5, 1.2, Vector3(0.0, -0.35, 0.0), Vector2(0.14, 0.10), petal_mat, start + Vector3(0.0, 4.2, 0.0))
	add_child(_petals)
	_motes = _make_motes(start + Vector3(0.0, 2.2, 0.0))
	add_child(_motes)

func _make_falling_emitter(node_name: String, amount: int, lifetime: float, extents: Vector3, dir: Vector3, spread: float, vmin: float, vmax: float, gravity: Vector3, quad: Vector2, mat: Material, pos: Vector3) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = node_name
	p.amount = amount
	p.lifetime = lifetime
	p.preprocess = lifetime
	p.local_coords = false
	p.position = pos
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-extents.x - 15.0, -12.0, -extents.z - 15.0), Vector3((extents.x + 15.0) * 2.0, 16.0, (extents.z + 15.0) * 2.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = extents
	pm.direction = dir.normalized()
	pm.spread = spread
	pm.initial_velocity_min = vmin
	pm.initial_velocity_max = vmax
	pm.gravity = gravity
	pm.angular_velocity_min = -140.0
	pm.angular_velocity_max = 140.0
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.3
	pm.turbulence_noise_scale = 2.4
	pm.scale_min = 0.75
	pm.scale_max = 1.35
	pm.color = Color(1.0, 1.0, 1.0, 1.0)
	pm.alpha_curve = _fade_curve()
	p.process_material = pm
	_wind_targets.append([pm, 0.6, 0.0, gravity])
	var q := QuadMesh.new()
	q.size = quad
	q.material = mat
	p.draw_pass_1 = q
	return p

func _make_motes(pos: Vector3) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "Motes"
	p.amount = 26
	p.lifetime = 6.5
	p.preprocess = 6.5
	p.local_coords = false
	p.position = pos
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-13.0, -10.0, -13.0), Vector3(26.0, 20.0, 26.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(9.0, 1.6, 9.0)
	pm.direction = Vector3(0.05, 1.0, 0.02)
	pm.spread = 65.0
	pm.initial_velocity_min = 0.12
	pm.initial_velocity_max = 0.45
	pm.gravity = Vector3(0.0, 0.10, 0.0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.45
	pm.turbulence_noise_scale = 2.2
	pm.scale_min = 0.55
	pm.scale_max = 1.6
	pm.color = Color(0.62, 1.0, 0.84, 1.0)
	pm.alpha_curve = _fade_curve()
	p.process_material = pm
	_wind_targets.append([pm, 0.25, 0.05, Vector3(0.0, 0.10, 0.0)])
	var q := QuadMesh.new()
	q.size = Vector2(0.13, 0.13)
	var mm := StandardMaterial3D.new()
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mm.billboard_keep_scale = true
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mm.vertex_color_use_as_albedo = true
	mm.albedo_color = Color(0.55, 1.0, 0.80, 0.92)
	mm.albedo_texture = Dressing._soft_dot()
	mm.emission_enabled = true
	mm.emission = Color(0.45, 0.95, 0.72)
	mm.emission_energy_multiplier = 1.1
	mm.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mm.distance_fade_min_distance = 0.8
	mm.distance_fade_max_distance = 3.2
	q.material = mm
	p.draw_pass_1 = q
	return p

static func _particle_leaf_material(tex: ImageTexture, tint: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = tex
	m.albedo_color = tint
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	m.distance_fade_min_distance = 0.6
	m.distance_fade_max_distance = 2.6
	return m

static func _leaf_texture() -> ImageTexture:
	var w := 32
	var h := 16
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var u := (float(x) + 0.5) / float(w) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(h) * 2.0 - 1.0
			var profile := sin(clampf((u + 1.0) * 0.5, 0.0, 1.0) * PI)
			var half := maxf(0.08, profile * 0.92)
			var a := clampf((1.0 - absf(v) / half) * 3.0, 0.0, 1.0)
			var vein := 1.0 - 0.22 * clampf(1.0 - absf(v) * 6.0, 0.0, 1.0)
			var shade := clampf((0.82 + 0.18 * profile) * vein, 0.0, 1.0)
			img.set_pixel(x, y, Color(shade, shade, shade, a))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

static func _fade_curve() -> CurveTexture:
	var c := Curve.new()
	c.add_point(Vector2(0.0, 0.0))
	c.add_point(Vector2(0.10, 1.0))
	c.add_point(Vector2(0.80, 1.0))
	c.add_point(Vector2(1.0, 0.0))
	var t := CurveTexture.new()
	t.curve = c
	return t

static func _spray_curve() -> CurveTexture:
	var c := Curve.new()
	c.add_point(Vector2(0.0, 0.25))
	c.add_point(Vector2(0.14, 1.0))
	c.add_point(Vector2(0.55, 0.6))
	c.add_point(Vector2(1.0, 0.0))
	var t := CurveTexture.new()
	t.curve = c
	return t

static func _spray_material(alpha: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(0.85, 0.93, 1.0, alpha)
	m.albedo_texture = Dressing._soft_dot()
	return m

# ------------------------------------------------------------------ cloud sea

func _build_cloud_sea() -> void:
	var mi := MeshInstance3D.new()
	mi.name = "CloudSea"
	mi.mesh = _cloud_ring_mesh(CLOUD_INNER, CLOUD_OUTER, CLOUD_Y)
	_cloud_mat = ShaderMaterial.new()
	_cloud_mat.shader = load("res://shaders/cloud_sea.gdshader")
	_cloud_mat.set_shader_parameter("inner_radius", CLOUD_INNER)
	_cloud_mat.set_shader_parameter("outer_radius", CLOUD_OUTER)
	mi.material_override = _cloud_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

static func _cloud_ring_mesh(inner: float, outer: float, y: float) -> ArrayMesh:
	# Several concentric vertical mist shells of varying height, so the bank reads as a thick,
	# irregular volume rather than a flat line seen edge-on from eye height. UV.y = 0 at the
	# foot and 1 at the shell top (heights vary per shell and azimuth) for the vertical fades.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for s in CLOUD_SHELLS:
		var t := float(s) / float(CLOUD_SHELLS - 1)
		var r := lerpf(inner, outer, pow(t, 1.25))
		for i in CLOUD_SEGS:
			var a0 := TAU * float(i) / float(CLOUD_SEGS)
			var a1 := TAU * float(i + 1) / float(CLOUD_SEGS)
			var top0 := _cloud_top(a0, t)
			var top1 := _cloud_top(a1, t)
			var p00 := Vector3(cos(a0) * r, y, sin(a0) * r)
			var p01 := Vector3(cos(a1) * r, y, sin(a1) * r)
			var p10 := Vector3(cos(a0) * r, top0, sin(a0) * r)
			var p11 := Vector3(cos(a1) * r, top1, sin(a1) * r)
			var am := (a0 + a1) * 0.5
			var n := Vector3(-cos(am), 0.0, -sin(am))
			_quad_uv(st, p00, Vector2(0.0, 0.0), p01, Vector2(1.0, 0.0), p11, Vector2(1.0, 1.0), p10, Vector2(0.0, 1.0), n)
	return st.commit()

static func _cloud_top(a: float, t: float) -> float:
	return 13.0 + 5.0 * (1.0 - t) + 3.5 * sin(a * 3.0 + t * 5.0) + 2.0 * sin(a * 5.0 - t * 9.0 + 1.3) + 1.2 * sin(a * 9.0 + t * 17.0)
