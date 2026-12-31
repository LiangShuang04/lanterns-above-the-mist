class_name ScrapSlingerFx
extends RefCounted
## VFX for the Scrap Slinger (data/enemy_types/scrap_slinger.json, death_fx "scrap_slinger").
## Static, allocation-light effects: one-shot shard bursts and world-space ground markers
## that free themselves through SceneTreeTimers. The theme is cold violet crystal shards:
## angular four-sided crystals that grow, spin and shatter, unlike the Abacus Adept's soft
## orbiting beads, ledger ring and warm gold/amber accents.
## The slinger uses the abacus_adept rig (fronts -Z in Godot; weak_point at model-local
## (0, 1.13, -0.315), right hand at arm_r-local (0.033, -0.538, -0.008)).
## Attack names: splinter_fan (fan), lodestone_lob (circle), shard_ring (ring).

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const CRYSTAL := Color(0.56, 0.36, 0.95)
const FROST := Color(0.78, 0.95, 1.0)
const DEEP := Color(0.30, 0.18, 0.62)
const MARKER_LIFT := 0.09
const CORE_LOCAL := Vector3.ZERO
const HAND_LOCAL := Vector3(0.033, -0.538, -0.008)
const FAN_COUNT := 5
const FAN_SPREAD_RAD := 0.26
const FAN_ARC_DEG := 60.0
const FAN_RANGE := 10.0
const FAN_WIDTH := 0.55
const LOB_RADIUS := 2.2
const RING_START := 0.4
const RING_REACH := 2.6
const SFX := {"splinter_fan": "swing_light", "lodestone_lob": "gust", "shard_ring": "swing_heavy"}
const GROUND_SHADER := preload("res://scripts/enemies/vfx/telegraph_ground.gdshader")
static var _ground_noise: NoiseTexture2D

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "ScrapSlingerTelegraph"
	var host := _host_for(model)
	host.add_child(root)
	if root.is_inside_tree():
		root.global_transform = Transform3D.IDENTITY
	else:
		root.transform = Transform3D.IDENTITY
	var terrain := _terrain_for(model)
	var origin := _origin(model)
	var dir := _facing(model)
	var tree := root.get_tree()
	if tree:
		Game.sfx(str(SFX.get(attack, "swing_light")), origin)
	match attack:
		"splinter_fan":
			root.set_meta("ground_shape", "fan")
			_fan_mark(root, terrain, origin, dir, duration)
			_fan_spikes(root, terrain, origin, dir, duration)
			_hand_crystal(root, model, duration)
			_add_light(root, origin + dir * 1.8 + Vector3.UP * 0.6, 3.6, CRYSTAL, duration)
		"lodestone_lob":
			root.set_meta("ground_shape", "circle")
			var drop_at := _drop_point(model)
			_circle_mark(root, terrain, drop_at, LOB_RADIUS, duration)
			_lodestone(root, terrain, drop_at, duration)
			_add_light(root, drop_at + Vector3.UP * 0.6, 4.0, FROST, duration)
		"shard_ring":
			root.set_meta("ground_shape", "ring")
			_ring_mark(root, terrain, origin, duration)
			_ring_spikes(root, terrain, origin, duration)
			_add_light(root, origin + Vector3.UP * 0.5, 3.4, CRYSTAL, duration)
		_:
			root.set_meta("ground_shape", "none")
			_add_light(root, origin + Vector3.UP * 1.2, 2.6, CRYSTAL, duration)
	if tree:
		tree.create_timer(maxf(duration, 0.1) + 0.08).timeout.connect(root.queue_free)
	return root

static func weak_point_glow(model: Node3D, exposed: bool) -> void:
	var part := model.find_child("weak_point", true, false) as Node3D
	if part == null:
		return
	var light := part.find_child("WeakPointGlow", true, false) as OmniLight3D
	if light == null:
		light = OmniLight3D.new()
		light.name = "WeakPointGlow"
		light.light_color = FROST
		light.omni_range = 3.2
		light.shadow_enabled = false
		light.position = CORE_LOCAL
		part.add_child(light)
	var target := 2.6 if exposed else 0.5
	light.visible = true
	if light.is_inside_tree():
		light.create_tween().tween_property(light, "light_energy", target, 0.25)
	else:
		light.light_energy = target
	for mesh_instance in part.find_children("*", "MeshInstance3D", true, false):
		_glow_surfaces(mesh_instance as MeshInstance3D, exposed)

static func hit_spark(parent: Node3D, point: Vector3, on_weak_point: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "ScrapSlingerHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := FROST if on_weak_point else CRYSTAL
	_burst(root, Vector3.ZERO, 22 if on_weak_point else 12, 0.45, _shard_process(6.8 if on_weak_point else 4.4, tint, false), _shard_draw(tint))
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = 3.4 if on_weak_point else 2.2
	light.light_energy = 2.4 if on_weak_point else 1.3
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree:
		root.create_tween().tween_property(light, "light_energy", 0.0, 0.28).set_ease(Tween.EASE_OUT)
		tree.create_timer(FREE_SPARK).timeout.connect(root.queue_free)
	return root

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "ScrapSlingerDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	var core_at := Vector3(0, 1.15, -0.3)
	var base_at := Vector3.ZERO
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		var torso := parent.find_child("torso", true, false) as Node3D
		if weak_point:
			core_at = root.to_local(weak_point.global_position + CORE_LOCAL)
		if torso:
			base_at = root.to_local(torso.global_position + Vector3(0, -1.03, 0))
	# Shards burst out from the core and the ground, spin hard and drop.
	_burst(root, core_at, 34, 1.35, _shard_process(5.8, CRYSTAL, true), _shard_draw(CRYSTAL))
	_burst(root, core_at, 20, 0.95, _shard_process(4.2, FROST, true), _shard_draw(FROST))
	_burst(root, base_at + Vector3(0, 0.25, 0), 26, 1.5, _shard_process(2.6, DEEP, true), _shard_draw(DEEP))
	var light := OmniLight3D.new()
	light.light_color = CRYSTAL
	light.omni_range = 6.0
	light.light_energy = 2.6
	light.shadow_enabled = false
	root.add_child(light)
	light.position = core_at
	var tree := root.get_tree()
	if tree == null:
		return root
	root.create_tween().tween_property(light, "light_energy", 0.0, 1.4).set_ease(Tween.EASE_OUT)
	_crystal_ring(root, parent, base_at)
	_darken_core(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

# ---- anchors ----

static func _enemy_root(model: Node3D) -> Node3D:
	if model != null and model.get_parent() is Node3D:
		return model.get_parent() as Node3D
	return model

static func _host_for(model: Node3D) -> Node3D:
	var enemy := _enemy_root(model)
	if enemy != null and enemy.get_parent() is Node3D:
		return enemy.get_parent() as Node3D
	return enemy if enemy != null else model

static func _terrain_for(model: Node3D) -> Terrain3D:
	var enemy := _enemy_root(model)
	if enemy == null:
		return null
	var world := enemy.get_parent()
	if world == null:
		return null
	var terrain := world.get_node_or_null("Terrain") as Terrain3D
	if terrain == null and world.get_parent() != null:
		terrain = world.get_parent().get_node_or_null("Terrain") as Terrain3D
	return terrain

static func _origin(model: Node3D) -> Vector3:
	var enemy := _enemy_root(model)
	return enemy.global_position if enemy != null else model.global_position

static func _facing(model: Node3D) -> Vector3:
	var enemy := _enemy_root(model)
	var dir := Vector3.ZERO
	if enemy != null:
		var v: Variant = enemy.get("attack_direction")
		if v is Vector3:
			dir = v as Vector3
	dir.y = 0.0
	if dir.length_squared() < 0.001 and model != null:
		dir = -model.global_transform.basis.z
		dir.y = 0.0
	return dir.normalized() if dir.length_squared() > 0.001 else Vector3.FORWARD

static func _drop_point(model: Node3D) -> Vector3:
	var enemy := _enemy_root(model)
	var origin := _origin(model)
	var dir := _facing(model)
	if enemy != null:
		var tp: Variant = enemy.get("attack_target_point")
		if tp is Vector3:
			var p := tp as Vector3
			if p.distance_to(origin) > 0.6:
				p.y = origin.y
				return p
	return origin + dir * 2.4

static func _ground_y(terrain: Terrain3D, pos: Vector3, fallback: float) -> float:
	if terrain != null and terrain.data != null:
		var h := terrain.data.get_height(Vector3(pos.x, 0.0, pos.z))
		if is_finite(h):
			return h
	return fallback

# ---- ground shapes (world space, drape over terrain) ----

static func _ground_noise_tex() -> NoiseTexture2D:
	if _ground_noise == null:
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
		_ground_noise = tex
	return _ground_noise

static func _marker_material(tint: Color, alpha: float, shape := 0, origin := Vector3.ZERO, dir := Vector3.FORWARD, extent := 1.0, half_extent := 1.0, is_fill := false, root: Node3D = null, duration := 0.0) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = GROUND_SHADER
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
	mat.set_shader_parameter("noise_tex", _ground_noise_tex())
	if root != null and root.is_inside_tree() and duration > 0.0:
		var tw := root.create_tween()
		tw.tween_property(mat, "shader_parameter/progress", 1.0, duration).set_trans(Tween.TRANS_LINEAR)
	return mat

static func _append_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, terrain: Terrain3D, fallback: float, lift: float) -> void:
	for p in [a, b, c]:
		var v: Vector3 = p
		v.y = _ground_y(terrain, p, fallback) + MARKER_LIFT + lift
		st.add_vertex(v)

static func _ribbon_mesh(terrain: Terrain3D, origin: Vector3, dir: Vector3, lateral_offset: float, half_width: float, from_offset: float, length: float, lift: float = 0.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var right := Vector3(-dir.z, 0.0, dir.x)
	var segs := maxi(2, int(ceil(length / 0.45)))
	for i in segs:
		var t0 := float(i) / float(segs)
		var t1 := float(i + 1) / float(segs)
		var c0 := origin + dir * (from_offset + length * t0) + right * lateral_offset
		var c1 := origin + dir * (from_offset + length * t1) + right * lateral_offset
		var a := c0 - right * half_width
		var b := c0 + right * half_width
		var c := c1 + right * half_width
		var d := c1 - right * half_width
		_append_tri(st, a, b, c, terrain, origin.y - 0.05, lift)
		_append_tri(st, a, c, d, terrain, origin.y - 0.05, lift)
	return st.commit()

static func _sector_mesh(terrain: Terrain3D, origin: Vector3, dir: Vector3, r_inner: float, r_outer: float, arc_deg: float, lift: float = 0.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := deg_to_rad(arc_deg) * 0.5
	var ang_segs := 24
	var rad_segs := 6
	var fallback := origin.y - 0.05
	for ai in ang_segs:
		var a0 := -half + (2.0 * half) * float(ai) / float(ang_segs)
		var a1 := -half + (2.0 * half) * float(ai + 1) / float(ang_segs)
		var d0 := dir.rotated(Vector3.UP, a0)
		var d1 := dir.rotated(Vector3.UP, a1)
		for ri in rad_segs:
			var r0 := lerpf(r_inner, r_outer, float(ri) / float(rad_segs))
			var r1 := lerpf(r_inner, r_outer, float(ri + 1) / float(rad_segs))
			var p00 := origin + d0 * r0
			var p01 := origin + d0 * r1
			var p11 := origin + d1 * r1
			var p10 := origin + d1 * r0
			_append_tri(st, p00, p01, p11, terrain, fallback, lift)
			_append_tri(st, p00, p11, p10, terrain, fallback, lift)
	return st.commit()

static func _disc_mesh(terrain: Terrain3D, center: Vector3, r_inner: float, r_outer: float, lift: float = 0.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ang_segs := 28
	var rad_segs := 6
	var fallback := center.y - 0.05
	for ai in ang_segs:
		var a0 := TAU * float(ai) / float(ang_segs)
		var a1 := TAU * float(ai + 1) / float(ang_segs)
		var d0 := Vector3(cos(a0), 0.0, sin(a0))
		var d1 := Vector3(cos(a1), 0.0, sin(a1))
		for ri in rad_segs:
			var r0 := lerpf(r_inner, r_outer, float(ri) / float(rad_segs))
			var r1 := lerpf(r_inner, r_outer, float(ri + 1) / float(rad_segs))
			var p00 := center + d0 * r0
			var p01 := center + d0 * r1
			var p11 := center + d1 * r1
			var p10 := center + d1 * r0
			_append_tri(st, p00, p01, p11, terrain, fallback, lift)
			_append_tri(st, p00, p11, p10, terrain, fallback, lift)
	return st.commit()

static func _add_mesh(root: Node3D, node_name: String, mesh: Mesh, tint: Color, alpha: float, shape := 0, origin := Vector3.ZERO, dir := Vector3.FORWARD, extent := 1.0, half_extent := 1.0, is_fill := false, duration := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = _marker_material(tint, alpha, shape, origin, dir, extent, half_extent, is_fill, root, duration)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
	return mi

static func _pulse_alpha(root: Node3D, base_alpha: float, peak_alpha: float, duration: float) -> void:
	if not root.is_inside_tree():
		return
	var mat: StandardMaterial3D = null
	for child in root.get_children():
		if child is MeshInstance3D:
			var candidate := (child as MeshInstance3D).material_override as StandardMaterial3D
			if candidate != null and absf(candidate.albedo_color.a - base_alpha) < 0.02:
				mat = candidate
				break
	if mat == null:
		return
	var cycles := maxi(int(duration / 0.3), 1)
	var tw := root.create_tween()
	tw.set_loops(cycles)
	tw.tween_property(mat, "albedo_color:a", peak_alpha, 0.15).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "albedo_color:a", base_alpha, 0.15).set_ease(Tween.EASE_IN)

static func _add_light(root: Node3D, pos: Vector3, radius: float, tint: Color, duration: float) -> void:
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = radius
	light.light_energy = 0.4
	light.shadow_enabled = false
	root.add_child(light)
	light.position = pos
	if not root.is_inside_tree():
		light.light_energy = 1.6
		return
	var cycles := maxi(int(duration / 0.3), 1)
	var tw := root.create_tween()
	tw.set_loops(cycles)
	tw.tween_property(light, "light_energy", 1.8, 0.15).set_ease(Tween.EASE_IN)
	tw.tween_property(light, "light_energy", 0.4, 0.15).set_ease(Tween.EASE_OUT)

# ---- attack markers ----

static func _fan_mark(root: Node3D, terrain: Terrain3D, origin: Vector3, dir: Vector3, duration: float) -> void:
	_add_mesh(root, "SplinterFanFill", _sector_mesh(terrain, origin, dir, 0.35, FAN_RANGE, FAN_ARC_DEG, 0.0), CRYSTAL, 0.20, 2, origin, dir, FAN_RANGE, deg_to_rad(FAN_ARC_DEG) * 0.5, true, duration)
	for i in FAN_COUNT:
		var angle := (float(i) - float(FAN_COUNT - 1) * 0.5) * FAN_SPREAD_RAD
		var lane_dir := dir.rotated(Vector3.UP, angle)
		_add_mesh(root, "SplinterFanLane%d" % i, _ribbon_mesh(terrain, origin, lane_dir, 0.0, FAN_WIDTH * 0.5, 0.35, FAN_RANGE, 0.015), FROST, 0.55)
	_add_mesh(root, "SplinterFanRim", _sector_mesh(terrain, origin, dir, FAN_RANGE * 0.965, FAN_RANGE, FAN_ARC_DEG, 0.02), FROST, 0.95)
	_pulse_alpha(root, 0.20, 0.42, duration)

static func _circle_mark(root: Node3D, terrain: Terrain3D, center: Vector3, radius: float, duration: float) -> void:
	_add_mesh(root, "LodestoneCircleFill", _disc_mesh(terrain, center, 0.0, radius, 0.0), CRYSTAL, 0.24, 3, center, Vector3.FORWARD, radius, radius, true, duration)
	_add_mesh(root, "LodestoneCircleRim", _disc_mesh(terrain, center, radius * 0.92, radius, 0.02), FROST, 0.95)
	_add_mesh(root, "LodestoneCircleCore", _disc_mesh(terrain, center, 0.0, radius * 0.14, 0.015), FROST, 0.8)
	for i in 4:
		var angle := TAU * float(i) / 4.0
		var spoke_dir := Vector3(cos(angle), 0.0, sin(angle))
		_add_mesh(root, "LodestoneCircleSpoke%d" % i, _ribbon_mesh(terrain, center, spoke_dir, 0.0, 0.055, radius * 0.25, radius * 0.62, 0.015), FROST, 0.68)
	_pulse_alpha(root, 0.24, 0.46, duration)

static func _ring_mark(root: Node3D, terrain: Terrain3D, origin: Vector3, duration: float) -> void:
	_add_mesh(root, "ShardRingFill", _disc_mesh(terrain, origin, RING_START, RING_REACH, 0.0), CRYSTAL, 0.22, 3, origin, Vector3.FORWARD, RING_REACH, RING_REACH, true, duration)
	_add_mesh(root, "ShardRingRim", _disc_mesh(terrain, origin, RING_REACH - 0.16, RING_REACH, 0.02), FROST, 0.95)
	_add_mesh(root, "ShardRingInner", _disc_mesh(terrain, origin, RING_START, RING_START + 0.1, 0.02), FROST, 0.6)
	_add_mesh(root, "ShardRingHub", _disc_mesh(terrain, origin, 0.0, RING_START, 0.0), DEEP, 0.4)
	_pulse_alpha(root, 0.22, 0.44, duration)

# ---- crystal motion ----

static func _crystal_mat(tint: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.92)
	mat.emission_enabled = true
	mat.emission = tint
	mat.emission_energy_multiplier = 1.5
	return mat

static func _crystal_mesh(tint: Color) -> CylinderMesh:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.015
	mesh.bottom_radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 4
	mesh.rings = 1
	mesh.cap_top = true
	mesh.cap_bottom = true
	mesh.material = _crystal_mat(tint)
	return mesh

static func _spike(parent: Node3D, pos: Vector3, height: float, width: float, tint: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = "CrystalShard"
	mi.mesh = _crystal_mesh(tint)
	mi.scale = Vector3(width, height, width)
	mi.position = pos + Vector3(0, height * 0.5, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

static func _grow_spike(mi: MeshInstance3D, base_pos: Vector3, height: float, delay: float, span: float, spin := 0.0) -> void:
	if not mi.is_inside_tree():
		return
	mi.scale.y = height * 0.04
	mi.position.y = base_pos.y + height * 0.02
	var tw := mi.create_tween()
	if delay > 0.0:
		tw.tween_interval(delay)
	tw.tween_property(mi, "scale:y", height, span).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mi, "position:y", base_pos.y + height * 0.5, span).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if spin != 0.0:
		tw.parallel().tween_property(mi, "rotation:y", spin, span + 0.2).set_ease(Tween.EASE_OUT)

static func _fan_spikes(root: Node3D, terrain: Terrain3D, origin: Vector3, dir: Vector3, duration: float) -> void:
	var span := maxf(duration * 0.55, 0.2)
	for i in FAN_COUNT:
		var angle := (float(i) - float(FAN_COUNT - 1) * 0.5) * FAN_SPREAD_RAD
		var lane_dir := dir.rotated(Vector3.UP, angle)
		var base := origin + lane_dir * 1.45
		base.y = _ground_y(terrain, base, origin.y - 0.05) + MARKER_LIFT
		var height := 0.46 + 0.1 * float(i % 2)
		var tint := FROST if i % 2 == 0 else CRYSTAL
		var mi := _spike(root, base, height, 0.12, tint)
		mi.rotation.y = atan2(lane_dir.x, lane_dir.z) + 0.4
		_grow_spike(mi, base, height, float(i) * 0.04, span, lane_dir.cross(Vector3.UP).y * 1.8)

static func _hand_crystal(root: Node3D, model: Node3D, duration: float) -> void:
	if not root.is_inside_tree():
		return
	var arm_r := model.find_child("arm_r", true, false) as Node3D
	if arm_r == null or not arm_r.is_inside_tree():
		return
	var hand := arm_r.global_transform * HAND_LOCAL
	var offsets: Array[Vector3] = [Vector3(-0.07, 0.0, 0.02), Vector3(0.08, -0.02, -0.01), Vector3(0.0, 0.04, 0.05)]
	var heights: Array[float] = [0.34, 0.26, 0.2]
	var span := maxf(duration * 0.5, 0.2)
	for i in offsets.size():
		var base := hand + offsets[i]
		var tint := FROST if i == 0 else CRYSTAL
		var mi := _spike(root, base, heights[i], 0.09, tint)
		_grow_spike(mi, base, heights[i], float(i) * 0.05, span, TAU * (1.5 + 0.5 * float(i)))

static func _ring_spikes(root: Node3D, terrain: Terrain3D, origin: Vector3, duration: float) -> void:
	for i in 8:
		var angle := TAU * float(i) / 8.0
		var base := origin + Vector3(cos(angle), 0.0, sin(angle)) * RING_REACH * 0.86
		base.y = _ground_y(terrain, base, origin.y - 0.05) + MARKER_LIFT
		var height := 0.3 + 0.09 * float(i % 2)
		var tint := FROST if i % 2 == 0 else CRYSTAL
		var mi := _spike(root, base, height, 0.11, tint)
		mi.rotation.y = angle + 0.35
		_grow_spike(mi, base, height, duration * 0.5 * float(i) / 8.0, maxf(duration * 0.35, 0.15), 0.5)

static func _lodestone(root: Node3D, terrain: Terrain3D, drop_at: Vector3, duration: float) -> void:
	var pivot := Node3D.new()
	pivot.name = "Lodestone"
	root.add_child(pivot)
	var ground := _ground_y(terrain, drop_at, drop_at.y - 0.05)
	pivot.position = Vector3(drop_at.x, ground + 2.8, drop_at.z)
	var big := _spike(pivot, Vector3(0, -0.35, 0), 0.7, 0.34, FROST)
	var small := _spike(pivot, Vector3(0, -0.25, 0), 0.5, 0.24, DEEP)
	small.position = Vector3(0.1, -0.1, 0.05)
	small.rotation = Vector3(0.35, 0.6, 0.45)
	big.position = Vector3(0, 0, 0)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := pivot.create_tween()
	tw.tween_property(pivot, "position:y", ground + 0.85, span).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(pivot, "rotation:y", TAU * 2.5, span).set_trans(Tween.TRANS_LINEAR)
	tw.parallel().tween_property(big, "rotation:z", 0.5, span).set_trans(Tween.TRANS_SINE)

static func _crystal_ring(root: Node3D, parent: Node3D, base_at: Vector3) -> void:
	if not root.is_inside_tree():
		return
	var terrain: Terrain3D = null
	if parent != null and parent.get_parent() != null:
		terrain = parent.get_parent().get_node_or_null("Terrain") as Terrain3D
	var root_pos := root.global_position
	var rng := RandomNumberGenerator.new()
	rng.seed = 404
	for i in 10:
		var angle := TAU * float(i) / 10.0 + rng.randf_range(-0.14, 0.14)
		var radius := rng.randf_range(0.7, 1.5)
		var cx := root_pos.x + base_at.x + cos(angle) * radius
		var cz := root_pos.z + base_at.z + sin(angle) * radius
		var ground_y := _ground_y(terrain, Vector3(cx, 0.0, cz), root_pos.y + base_at.y)
		var base := Vector3(cx, ground_y + 0.04, cz)
		var height := rng.randf_range(0.32, 0.78)
		var width := rng.randf_range(0.1, 0.2)
		var tint := FROST if i % 3 == 0 else (CRYSTAL if i % 3 == 1 else DEEP)
		var mi := _spike(root, base, height, width, tint)
		mi.rotation = Vector3(rng.randf_range(-0.18, 0.18), rng.randf_range(0.0, TAU), rng.randf_range(-0.18, 0.18))
		_grow_spike(mi, base, height, 0.02 * float(i), 0.4, 0.9)

static func _darken_core(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	for mesh_instance in weak_point.find_children("*", "MeshInstance3D", true, false):
		var mi := mesh_instance as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for si in mi.mesh.get_surface_count():
			var base := mi.get_surface_override_material(si) as StandardMaterial3D
			if base == null:
				base = mi.mesh.surface_get_material(si) as StandardMaterial3D
			if base == null or not ("emit_violet" in String(base.resource_name)):
				continue
			var dark: StandardMaterial3D = base.duplicate()
			mi.set_surface_override_material(si, dark)
			var tw := root.create_tween()
			tw.tween_property(dark, "emission_energy_multiplier", 0.0, 1.1).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)

static func _glow_surfaces(mesh_instance: MeshInstance3D, exposed: bool) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var existing := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if existing and existing.has_meta("scrap_slinger_glow"):
			existing.emission_energy_multiplier = 3.0 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not ("emit_violet" in String(base.resource_name)):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("scrap_slinger_glow", true)
		dup.emission_enabled = true
		dup.emission = FROST
		dup.emission_energy_multiplier = 3.0 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)

# ---- particles ----

static func _burst(parent: Node3D, pos: Vector3, amount: int, lifetime: float, process: ParticleProcessMaterial, mesh: Mesh) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.one_shot = true
	p.explosiveness = 1.0
	p.process_material = process
	p.draw_pass_1 = mesh
	p.position = pos
	parent.add_child(p)
	p.emitting = true
	return p

static func _shard_process(speed: float, tint: Color, radial: bool) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 180.0 if radial else 70.0
	if radial:
		m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		m.emission_sphere_radius = 0.22
	m.initial_velocity_min = speed * 0.45
	m.initial_velocity_max = speed
	m.gravity = Vector3(0, -9.0, 0)
	m.damping_min = 0.8
	m.damping_max = 2.0
	m.scale_min = 0.6
	m.scale_max = 1.2
	m.angular_velocity_min = -320.0
	m.angular_velocity_max = 320.0
	m.color = tint
	return m

static func _shard_draw(tint: Color) -> CylinderMesh:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.006
	mesh.bottom_radius = 0.03
	mesh.height = 0.11
	mesh.radial_segments = 4
	mesh.rings = 1
	mesh.material = _crystal_mat(tint.lightened(0.25))
	return mesh
