class_name RailScarecrowFx
extends RefCounted
## VFX for the Cliff Scarecrow (data/enemy_types/rail_scarecrow.json, death_fx "rail_scarecrow").
## Static, allocation-light effects: one-shot straw bursts and world-space ground markers
## that free themselves through SceneTreeTimers. The theme is dry straw, weathered wood and
## amber talisman paper: plank shards, streaming straw tufts and a reeling crossbeam, unlike
## the borrowed heron FX's swelling sac, coiling neck and crimson/gold motes.
## The scarecrow uses the heron rig (fronts -Z in Godot).
## Attack names: straw_gale (cone), stake_drop (circle), crossbeam_reel (arc).

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const STRAW := Color(0.93, 0.85, 0.58)
const WOOD := Color(0.44, 0.34, 0.24)
const AMBER := Color(0.95, 0.52, 0.14)
const MARKER_LIFT := 0.09
const GALE_CONE_DEG := 40.0
const GALE_LANES := 3
const GALE_SPREAD_RAD := 0.34
const GALE_RANGE := 7.0
const GALE_WIDTH := 0.6
const STAKE_RADIUS := 1.9
const STAKE_COUNT := 4
const REEL_ARC_DEG := 130.0
const REEL_RADIUS := 3.2
const SFX := {"straw_gale": "gust", "stake_drop": "construct_whir", "crossbeam_reel": "swing_heavy"}
const GROUND_SHADER := preload("res://scripts/enemies/vfx/telegraph_ground.gdshader")
static var _ground_noise: NoiseTexture2D

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "RailScarecrowTelegraph"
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
		Game.sfx(str(SFX.get(attack, "gust")), origin)
	match attack:
		"straw_gale":
			root.set_meta("ground_shape", "cone")
			_gale_mark(root, terrain, origin, dir, duration)
			_gale_tufts(root, terrain, origin, dir, duration)
			_add_light(root, origin + dir * 1.6 + Vector3.UP * 0.7, 3.6, STRAW, duration)
		"stake_drop":
			root.set_meta("ground_shape", "circle")
			var drop_at := _drop_point(model)
			_stake_circle_mark(root, terrain, drop_at, duration)
			_stakes(root, terrain, drop_at, duration)
			_add_light(root, drop_at + Vector3.UP * 0.6, 4.0, AMBER, duration)
		"crossbeam_reel":
			root.set_meta("ground_shape", "arc")
			_reel_mark(root, terrain, origin, dir, duration)
			_reel_beam(root, origin, dir, duration)
			_add_light(root, origin + dir * 1.2 + Vector3.UP * 0.5, 3.6, AMBER, duration)
		_:
			root.set_meta("ground_shape", "none")
			_add_light(root, origin + Vector3.UP * 1.2, 2.6, STRAW, duration)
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
		light.light_color = AMBER
		light.omni_range = 3.2
		light.shadow_enabled = false
		part.add_child(light)
	var target := 2.6 if exposed else 0.5
	light.visible = true
	if light.is_inside_tree():
		light.create_tween().tween_property(light, "light_energy", target, 0.25)
	else:
		light.light_energy = target

static func hit_spark(parent: Node3D, point: Vector3, on_weak_point: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "RailScarecrowHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := AMBER if on_weak_point else STRAW
	_burst(root, Vector3.ZERO, 22 if on_weak_point else 12, 0.45, _straw_process(5.6 if on_weak_point else 3.8, tint), _straw_draw(tint))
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
	root.name = "RailScarecrowDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	var core_at := Vector3(0, 1.3, 0)
	var base_at := Vector3.ZERO
	# The straw cloak bursts into fluttering strands, the frame splinters into planks.
	_burst(root, core_at, 30, 1.3, _straw_process(5.2, STRAW), _straw_draw(STRAW))
	_burst(root, core_at, 18, 1.15, _straw_process(4.0, AMBER), _straw_draw(AMBER))
	_burst(root, base_at + Vector3(0, 0.3, 0), 22, 1.5, _plank_process(2.8, WOOD), _plank_draw(WOOD))
	var light := OmniLight3D.new()
	light.light_color = AMBER
	light.omni_range = 6.0
	light.light_energy = 2.6
	light.shadow_enabled = false
	root.add_child(light)
	light.position = core_at
	var tree := root.get_tree()
	if tree == null:
		return root
	root.create_tween().tween_property(light, "light_energy", 0.0, 1.4).set_ease(Tween.EASE_OUT)
	_scatter_debris(root, parent, base_at)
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

static func _gale_mark(root: Node3D, terrain: Terrain3D, origin: Vector3, dir: Vector3, duration: float) -> void:
	_add_mesh(root, "StrawGaleFill", _sector_mesh(terrain, origin, dir, 0.35, GALE_RANGE, GALE_CONE_DEG, 0.0), STRAW, 0.20, 2, origin, dir, GALE_RANGE, deg_to_rad(GALE_CONE_DEG) * 0.5, true, duration)
	for i in GALE_LANES:
		var angle := (float(i) - float(GALE_LANES - 1) * 0.5) * GALE_SPREAD_RAD
		var lane_dir := dir.rotated(Vector3.UP, angle)
		_add_mesh(root, "StrawGaleLane%d" % i, _ribbon_mesh(terrain, origin, lane_dir, 0.0, GALE_WIDTH * 0.5, 0.35, GALE_RANGE, 0.015), AMBER, 0.5)
	_add_mesh(root, "StrawGaleRim", _sector_mesh(terrain, origin, dir, GALE_RANGE * 0.965, GALE_RANGE, GALE_CONE_DEG, 0.02), AMBER, 0.95)
	_pulse_alpha(root, 0.20, 0.42, duration)

static func _gale_tufts(root: Node3D, terrain: Terrain3D, origin: Vector3, dir: Vector3, duration: float) -> void:
	if not root.is_inside_tree():
		return
	var span := maxf(duration * 0.6, 0.25)
	var cycles := maxi(int(duration / span), 1)
	for i in 6:
		var tuft := MeshInstance3D.new()
		tuft.name = "StrawGaleTuft%d" % i
		tuft.mesh = _plank_mesh(STRAW)
		tuft.scale = Vector3(0.035, 0.035, 0.34)
		tuft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(tuft)
		var lane := float(i % GALE_LANES)
		var angle := (lane - float(GALE_LANES - 1) * 0.5) * GALE_SPREAD_RAD
		var lane_dir := dir.rotated(Vector3.UP, angle)
		var side := Vector3(-lane_dir.z, 0.0, lane_dir.x)
		var start := origin + lane_dir * 0.6 + side * (0.12 * float(i / GALE_LANES) - 0.06)
		start.y = _ground_y(terrain, start, origin.y - 0.05) + MARKER_LIFT + 0.16
		var end := start + lane_dir * (GALE_RANGE * 0.8)
		tuft.global_position = start
		tuft.rotation.y = atan2(lane_dir.x, lane_dir.z)
		var tw := tuft.create_tween()
		tw.set_loops(cycles)
		tw.tween_interval(0.12 * float(i))
		tw.tween_property(tuft, "global_position", end, span).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.parallel().tween_property(tuft, "rotation:y", tuft.rotation.y + 2.4, span).set_trans(Tween.TRANS_SINE)

static func _stake_circle_mark(root: Node3D, terrain: Terrain3D, center: Vector3, duration: float) -> void:
	_add_mesh(root, "StakeDropCircleFill", _disc_mesh(terrain, center, 0.0, STAKE_RADIUS, 0.0), STRAW, 0.24, 3, center, Vector3.FORWARD, STAKE_RADIUS, STAKE_RADIUS, true, duration)
	_add_mesh(root, "StakeDropCircleRim", _disc_mesh(terrain, center, STAKE_RADIUS * 0.92, STAKE_RADIUS, 0.02), AMBER, 0.95)
	_add_mesh(root, "StakeDropCircleCore", _disc_mesh(terrain, center, 0.0, STAKE_RADIUS * 0.14, 0.015), AMBER, 0.8)
	_pulse_alpha(root, 0.24, 0.46, duration)

static func _stakes(root: Node3D, terrain: Terrain3D, center: Vector3, duration: float) -> void:
	if not root.is_inside_tree():
		return
	var span := maxf(duration * 0.55, 0.2)
	for i in STAKE_COUNT:
		var angle := TAU * float(i) / float(STAKE_COUNT) + 0.4
		var mark_dir := Vector3(cos(angle), 0.0, sin(angle))
		var base := center + mark_dir * (STAKE_RADIUS * 0.86)
		base.y = _ground_y(terrain, base, center.y - 0.05) + MARKER_LIFT
		var height := 0.52 + 0.08 * float(i % 2)
		var plank := MeshInstance3D.new()
		plank.name = "StakeDropStake%d" % i
		plank.mesh = _plank_mesh(WOOD)
		plank.scale = Vector3(0.09, height * 0.05, 0.09)
		plank.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(plank)
		plank.position = base + Vector3(0, height * 0.025, 0)
		plank.rotation.y = angle
		plank.rotation.z = 0.12 * float(i % 2) - 0.06
		var tip := MeshInstance3D.new()
		tip.name = "StakeDropStakeTip%d" % i
		tip.mesh = _plank_mesh(AMBER)
		tip.scale = Vector3(0.55, 0.12 / height, 0.55)
		tip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		plank.add_child(tip)
		tip.position = Vector3(0, 0.55, 0)
		var tw := plank.create_tween()
		tw.tween_interval(duration * 0.45 * float(i) / float(STAKE_COUNT))
		tw.tween_property(plank, "scale:y", height, span).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(plank, "position:y", base.y + height * 0.5, span).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

static func _reel_mark(root: Node3D, terrain: Terrain3D, origin: Vector3, dir: Vector3, duration: float) -> void:
	_add_mesh(root, "CrossbeamReelArcFill", _sector_mesh(terrain, origin, dir, 0.3, REEL_RADIUS, REEL_ARC_DEG, 0.0), STRAW, 0.22, 2, origin, dir, REEL_RADIUS, deg_to_rad(REEL_ARC_DEG) * 0.5, true, duration)
	_add_mesh(root, "CrossbeamReelArcRim", _sector_mesh(terrain, origin, dir, REEL_RADIUS * 0.93, REEL_RADIUS, REEL_ARC_DEG, 0.02), AMBER, 0.95)
	var half := deg_to_rad(REEL_ARC_DEG) * 0.5
	for side in [-1.0, 1.0]:
		var edge_dir := dir.rotated(Vector3.UP, half * side)
		_add_mesh(root, "CrossbeamReelArcEdge%s" % ("L" if side < 0.0 else "R"), _ribbon_mesh(terrain, origin, edge_dir, 0.0, 0.06, 0.3, REEL_RADIUS - 0.3, 0.02), AMBER, 0.85)
	_pulse_alpha(root, 0.22, 0.44, duration)

static func _reel_beam(root: Node3D, origin: Vector3, dir: Vector3, duration: float) -> void:
	if not root.is_inside_tree():
		return
	var pivot := Node3D.new()
	pivot.name = "CrossbeamReelPivot"
	root.add_child(pivot)
	pivot.global_position = origin + Vector3.UP * 0.55
	var thickness := 0.14
	var beam := MeshInstance3D.new()
	beam.name = "CrossbeamReelBeam"
	beam.mesh = _wooden_beam_mesh(REEL_RADIUS, thickness)
	beam.rotation = Vector3(-PI * 0.5, 0.0, 0.0)
	beam.position = Vector3(0, 0, -REEL_RADIUS * 0.5)
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pivot.add_child(beam)
	for side in [-1.0, 1.0]:
		for k in 2:
			var rope := MeshInstance3D.new()
			rope.name = "CrossbeamReelRope%d%s" % [k, "A" if side < 0.0 else "B"]
			var torus := TorusMesh.new()
			torus.inner_radius = thickness * 0.40
			torus.outer_radius = thickness * 0.60
			torus.rings = 14
			torus.ring_segments = 5
			torus.material = _rope_material()
			rope.mesh = torus
			rope.position = Vector3(0.0, side * (REEL_RADIUS * 0.5 - 0.18 - 0.065 * float(k)), 0.0)
			rope.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			beam.add_child(rope)
	var talisman := MeshInstance3D.new()
	talisman.name = "CrossbeamReelTalisman"
	var paper := BoxMesh.new()
	paper.size = Vector3(0.06, 0.2, 0.014)
	paper.material = _talisman_material()
	talisman.mesh = paper
	talisman.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.add_child(talisman)
	talisman.position = Vector3(0.0, -0.25, thickness * 0.5 + 0.012)
	var half := deg_to_rad(REEL_ARC_DEG) * 0.5
	var facing := atan2(-dir.x, -dir.z)
	pivot.rotation.y = facing - half
	var cycles := maxi(int(duration / 0.45), 1)
	var tw := pivot.create_tween()
	tw.set_loops(cycles)
	tw.tween_property(pivot, "rotation:y", facing + half, 0.45).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(pivot, "rotation:y", facing - half, 0.45).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

# ---- weathered crossbeam (shaded wood, grain along its length, end caps, rope) ----

static func _wood_material(tint: Color, scale := 1.0) -> Material:
	var mat: Material = null
	if ResourceLoader.exists("res://scripts/graphics/materials.gd"):
		mat = Materials.get_material("wood", tint, false, scale)
	if mat != null:
		return mat
	var fallback := StandardMaterial3D.new()
	fallback.albedo_color = tint
	fallback.roughness = 0.86
	return fallback

static func _rope_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.64, 0.54, 0.38)
	mat.roughness = 1.0
	mat.metallic = 0.0
	return mat

static func _talisman_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = AMBER
	mat.roughness = 0.85
	mat.emission_enabled = true
	mat.emission = AMBER
	mat.emission_energy_multiplier = 0.55
	return mat

static func _wooden_beam_mesh(length: float, thickness: float) -> ArrayMesh:
	# Octagonal weathered beam along local Y (so the wood material's grain stretches along it):
	# slightly tapered and bent, with separate cut end-cap surfaces.
	var radial := 10
	var rings := 7
	var half_x := thickness * 0.5
	var half_z := thickness * 0.42
	var ring_verts: Array = []
	for r in rings + 1:
		var t := float(r) / float(rings)
		var y := lerpf(-length * 0.5, length * 0.5, t)
		var taper := 1.0 - 0.16 * pow(absf(t * 2.0 - 1.0), 2.2)
		var bend_x := 0.014 * sin(t * 2.6)
		var bend_z := 0.008 * sin(t * 4.1)
		var ring: Array[Vector3] = []
		for s in radial:
			var angle := TAU * float(s) / float(radial)
			var chip := 1.0 + 0.06 * sin(float(s) * 2.3 + t * 5.0)
			var p := Vector3(cos(angle) * half_x * taper * chip + bend_x, y, sin(angle) * half_z * taper * chip + bend_z)
			ring.append(p)
		ring_verts.append(ring)
	var body := SurfaceTool.new()
	body.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r in rings:
		var a: Array[Vector3] = ring_verts[r]
		var b: Array[Vector3] = ring_verts[r + 1]
		for s in radial:
			var s1 := (s + 1) % radial
			body.add_vertex(a[s])
			body.add_vertex(b[s])
			body.add_vertex(b[s1])
			body.add_vertex(a[s])
			body.add_vertex(b[s1])
			body.add_vertex(a[s1])
	body.generate_normals()
	var caps := SurfaceTool.new()
	caps.begin(Mesh.PRIMITIVE_TRIANGLES)
	for end in [0, rings]:
		var ring: Array[Vector3] = ring_verts[end]
		var center := Vector3.ZERO
		for p in ring:
			center += p
		center /= float(radial)
		for s in radial:
			var s1 := (s + 1) % radial
			if end == 0:
				caps.add_vertex(center)
				caps.add_vertex(ring[s])
				caps.add_vertex(ring[s1])
			else:
				caps.add_vertex(center)
				caps.add_vertex(ring[s1])
				caps.add_vertex(ring[s])
	caps.generate_normals()
	var mesh := ArrayMesh.new()
	body.commit(mesh)
	caps.commit(mesh)
	mesh.surface_set_material(0, _wood_material(Color(0.60, 0.50, 0.38), 1.0))
	mesh.surface_set_material(1, _wood_material(Color(0.74, 0.62, 0.46), 1.35))
	return mesh

# ---- debris props ----

static func _plank_mesh(tint: Color) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.94)
	mat.emission_enabled = true
	mat.emission = tint
	mat.emission_energy_multiplier = 1.2
	mesh.material = mat
	return mesh

static func _scatter_debris(root: Node3D, parent: Node3D, base_at: Vector3) -> void:
	if not root.is_inside_tree():
		return
	var terrain: Terrain3D = null
	if parent != null and parent.get_parent() != null:
		terrain = parent.get_parent().get_node_or_null("Terrain") as Terrain3D
	var root_pos := root.global_position
	var rng := RandomNumberGenerator.new()
	rng.seed = 187
	for i in 12:
		var angle := TAU * float(i) / 12.0 + rng.randf_range(-0.2, 0.2)
		var radius := rng.randf_range(0.6, 1.7)
		var cx := root_pos.x + base_at.x + cos(angle) * radius
		var cz := root_pos.z + base_at.z + sin(angle) * radius
		var ground_y := _ground_y(terrain, Vector3(cx, 0.0, cz), root_pos.y + base_at.y)
		var base := Vector3(cx, ground_y + 0.04, cz)
		var is_plank := i % 3 != 1
		var mi := MeshInstance3D.new()
		mi.name = "RailScarecrowDebris%d" % i
		mi.mesh = _plank_mesh(WOOD if is_plank else STRAW)
		if is_plank:
			var height := rng.randf_range(0.5, 1.05)
			mi.scale = Vector3(rng.randf_range(0.07, 0.11), 0.07, height)
			mi.rotation = Vector3(rng.randf_range(-0.12, 0.12), rng.randf_range(0.0, TAU), rng.randf_range(-0.12, 0.12))
			mi.position = base + Vector3(0, 0.05, 0)
		else:
			mi.scale = Vector3(0.06, 0.06, rng.randf_range(0.24, 0.4))
			mi.rotation = Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(0.0, TAU), rng.randf_range(-0.2, 0.2))
			mi.position = base + Vector3(0, 0.04, 0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)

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

static func _straw_process(speed: float, tint: Color) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 85.0
	m.initial_velocity_min = speed * 0.45
	m.initial_velocity_max = speed
	m.gravity = Vector3(0, -6.5, 0)
	m.damping_min = 1.2
	m.damping_max = 2.6
	m.scale_min = 0.6
	m.scale_max = 1.2
	m.angular_velocity_min = -420.0
	m.angular_velocity_max = 420.0
	m.color = tint
	return m

static func _plank_process(speed: float, tint: Color) -> ParticleProcessMaterial:
	var m := _straw_process(speed, tint)
	m.gravity = Vector3(0, -9.0, 0)
	m.damping_min = 0.6
	m.damping_max = 1.6
	m.angular_velocity_min = -160.0
	m.angular_velocity_max = 160.0
	return m

static func _straw_draw(tint: Color) -> BoxMesh:
	var mesh := _plank_mesh(tint.lightened(0.2))
	mesh.size = Vector3(0.025, 0.025, 0.12)
	return mesh

static func _plank_draw(tint: Color) -> BoxMesh:
	var mesh := _plank_mesh(tint.lightened(0.15))
	mesh.size = Vector3(0.05, 0.05, 0.2)
	return mesh