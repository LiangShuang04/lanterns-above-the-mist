class_name DustReaverFx
extends RefCounted
## VFX for the Crag Reaver (data/enemy_types/dust_reaver.json, death_fx "dust_reaver").
## Static, allocation-light effects: one-shot bursts and tweened ground markers that free
## themselves through SceneTreeTimers. Theme: rust-red grit and a hooked blade trail.
## Ground markers are built in world space with every vertex sampled onto the terrain, so
## the lane / hooked arc / circle sit above uneven ground for the whole windup even though
## the rig (abacus_adept build) fronts -Z.
## Attack names: scree_step (dash lane), ridgehook_reap (hooked arc), grit_veil (circle).

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const RUST := Color(0.78, 0.24, 0.10)
const EMBER := Color(1.0, 0.52, 0.20)
const GRIT := Color(0.88, 0.66, 0.42)
const ASH := Color(0.48, 0.28, 0.20)
const DASH_LENGTH := 4.2
const DASH_WIDTH := 1.2
const REAP_RADIUS := 2.9
const REAP_ARC := 110.0
const VEIL_RADIUS := 3.2
const MARKER_LIFT := 0.09
const SFX := {"scree_step": "swing_light", "ridgehook_reap": "swing_heavy", "grit_veil": "gust"}
const GROUND_SHADER := preload("res://scripts/enemies/vfx/telegraph_ground.gdshader")
static var _ground_noise: NoiseTexture2D

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "DustReaverTelegraph"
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
		"scree_step":
			root.set_meta("ground_shape", "lane")
			_lane_mark(root, terrain, origin, dir, DASH_LENGTH, DASH_WIDTH, duration)
			_add_light(root, origin + dir * 1.3 + Vector3.UP * 0.5, 3.4, RUST, duration)
		"ridgehook_reap":
			root.set_meta("ground_shape", "arc")
			_arc_mark(root, terrain, origin, dir, REAP_RADIUS, REAP_ARC, duration)
			_add_light(root, origin + dir * 1.4 + Vector3.UP * 0.5, 3.6, EMBER, duration)
		"grit_veil":
			root.set_meta("ground_shape", "circle")
			_circle_mark(root, terrain, origin, VEIL_RADIUS, duration)
			_add_light(root, origin + Vector3.UP * 0.6, 3.8, GRIT, duration)
		_:
			root.set_meta("ground_shape", "none")
			_add_light(root, origin + Vector3.UP * 1.2, 2.6, RUST, duration)
	if tree:
		tree.create_timer(maxf(duration, 0.1) + 0.08).timeout.connect(root.queue_free)
	return root

static func weak_point_glow(model: Node3D, exposed: bool) -> void:
	if model == null:
		return
	var part := model.find_child("weak_point", true, false) as Node3D
	if part == null:
		return
	var light := part.find_child("WeakPointGlow", true, false) as OmniLight3D
	if light == null:
		light = OmniLight3D.new()
		light.name = "WeakPointGlow"
		light.light_color = EMBER
		light.omni_range = 3.2
		light.shadow_enabled = false
		part.add_child(light)
	var target := 2.4 if exposed else 0.45
	light.visible = true
	if light.is_inside_tree():
		light.create_tween().tween_property(light, "light_energy", target, 0.25)
	else:
		light.light_energy = target

static func hit_spark(parent: Node3D, point: Vector3, on_weak_point: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "DustReaverHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := EMBER if on_weak_point else RUST
	_burst(root, Vector3.ZERO, 26 if on_weak_point else 12, 0.42, _spark_mat(6.4 if on_weak_point else 4.0, tint), _spark_mesh(tint))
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
	root.name = "DustReaverDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	_burst(root, Vector3(0, 1.0, 0), 34, 1.2, _spark_mat(5.0, RUST), _spark_mesh(RUST))
	_burst(root, Vector3(0, 0.8, 0), 18, 0.85, _spark_mat(3.6, EMBER), _spark_mesh(EMBER))
	_burst(root, Vector3(0, 0.35, 0), 24, 1.7, _grit_mat(1.0), _puff_mesh(ASH))
	_hook_trail_out(root)
	var light := OmniLight3D.new()
	light.light_color = EMBER
	light.omni_range = 6.0
	light.light_energy = 2.6
	light.shadow_enabled = false
	root.add_child(light)
	light.position = Vector3(0, 1.0, 0)
	var tree := root.get_tree()
	if tree == null:
		return root
	root.create_tween().tween_property(light, "light_energy", 0.0, 1.4).set_ease(Tween.EASE_OUT)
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
	var node: Node = enemy
	while node != null:
		var terrain := node.get_node_or_null("Terrain") as Terrain3D
		if terrain != null:
			return terrain
		node = node.get_parent()
	return null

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

static func _segment_mesh(terrain: Terrain3D, a: Vector3, b: Vector3, half_width: float, lift: float = 0.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var along := Vector3(b.x - a.x, 0.0, b.z - a.z)
	if along.length_squared() < 0.0001:
		return st.commit()
	var right := Vector3(-along.z, 0.0, along.x).normalized() * half_width
	var a0 := a - right
	var a1 := a + right
	var b1 := b + right
	var b0 := b - right
	var fallback := minf(a.y, b.y) - 0.05
	_append_tri(st, a0, a1, b1, terrain, fallback, lift)
	_append_tri(st, a0, b1, b0, terrain, fallback, lift)
	return st.commit()

static func _sector_mesh(terrain: Terrain3D, origin: Vector3, dir: Vector3, r_inner: float, r_outer: float, arc_deg: float, lift: float = 0.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := deg_to_rad(arc_deg) * 0.5
	var ang_segs := 30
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
	var ang_segs := 32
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

static func _hook_trail_mesh(terrain: Terrain3D, origin: Vector3, dir: Vector3, radius: float, base_angle: float, span: float, curl: float, lift: float = 0.02) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs := 20
	var prev_left := Vector3.ZERO
	var prev_right := Vector3.ZERO
	var prev_valid := false
	var fallback := origin.y - 0.05
	for i in segs + 1:
		var t := float(i) / float(segs)
		var angle := base_angle + span * t
		var bend := t * t * t
		var r := radius - curl * bend
		var center_dir := dir.rotated(Vector3.UP, angle)
		var side_dir := dir.rotated(Vector3.UP, angle + PI * 0.5)
		var center := origin + center_dir * r
		var half_w := lerpf(0.26, 0.04, t)
		var left := center - side_dir * half_w
		var right := center + side_dir * half_w
		if prev_valid:
			_append_tri(st, prev_left, prev_right, right, terrain, fallback, lift)
			_append_tri(st, prev_left, right, left, terrain, fallback, lift)
		prev_left = left
		prev_right = right
		prev_valid = true
	return st.commit()

static func _chevron_mesh(terrain: Terrain3D, origin: Vector3, dir: Vector3, offset_along: float, half_width: float, arm_length: float, thickness: float, lift: float = 0.02) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var right := Vector3(-dir.z, 0.0, dir.x)
	var tip := origin + dir * offset_along
	var back := origin + dir * (offset_along - arm_length)
	var fallback := origin.y - 0.05
	for side in [-1.0, 1.0]:
		var outer := back + right * (half_width * float(side))
		_add_quad(st, tip, outer, thickness, terrain, fallback, lift)
	return st.commit()

static func _add_quad(st: SurfaceTool, a: Vector3, b: Vector3, thickness: float, terrain: Terrain3D, fallback: float, lift: float) -> void:
	var along := Vector3(b.x - a.x, 0.0, b.z - a.z)
	if along.length_squared() < 0.0001:
		return
	var side := along.normalized()
	var offset := Vector3(-side.z, 0.0, side.x) * thickness
	st.add_vertex(_draped(a - offset, terrain, fallback, lift))
	st.add_vertex(_draped(a + offset, terrain, fallback, lift))
	st.add_vertex(_draped(b + offset, terrain, fallback, lift))
	st.add_vertex(_draped(a - offset, terrain, fallback, lift))
	st.add_vertex(_draped(b + offset, terrain, fallback, lift))
	st.add_vertex(_draped(b - offset, terrain, fallback, lift))

static func _draped(p: Vector3, terrain: Terrain3D, fallback: float, lift: float) -> Vector3:
	return Vector3(p.x, _ground_y(terrain, p, fallback) + MARKER_LIFT + lift, p.z)

static func _add_mesh(root: Node3D, node_name: String, mesh: Mesh, tint: Color, alpha: float, shape := 0, origin := Vector3.ZERO, dir := Vector3.FORWARD, extent := 1.0, half_extent := 1.0, is_fill := false, duration := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	var shader_mat := _marker_material(tint, alpha, shape, origin, dir, extent, half_extent, is_fill, root, duration)
	if is_fill:
		# The palette check reads a StandardMaterial3D on the fill; its base pass is
		# transparent and the shared ground shader renders through next_pass.
		var base := StandardMaterial3D.new()
		base.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		base.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		base.albedo_color = Color(tint.r, tint.g, tint.b, 0.0)
		base.set_meta("ground_fill", true)
		base.next_pass = shader_mat
		mi.material_override = base
	else:
		mi.material_override = shader_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
	return mi

static func _lane_mark(root: Node3D, terrain: Terrain3D, origin: Vector3, dir: Vector3, length: float, width: float, duration: float) -> void:
	var half := width * 0.5
	var right := Vector3(-dir.z, 0.0, dir.x)
	var fill := _add_mesh(root, "ScreeLaneFill", _ribbon_mesh(terrain, origin, dir, 0.0, half, 0.35, length, 0.0), RUST, 0.34, 1, origin + dir * 0.35, dir, length, half, true, duration)
	_add_mesh(root, "ScreeLaneRimL", _ribbon_mesh(terrain, origin, dir, -half, 0.07, 0.35, length, 0.02), EMBER, 0.95)
	_add_mesh(root, "ScreeLaneRimR", _ribbon_mesh(terrain, origin, dir, half, 0.07, 0.35, length, 0.02), EMBER, 0.95)
	var end_center := origin + dir * (0.35 + length)
	_add_mesh(root, "ScreeLaneEnd", _ribbon_mesh(terrain, end_center, right, 0.0, 0.09, -half, width + 0.18, 0.02), EMBER, 0.95)
	var chevrons: Array[StandardMaterial3D] = []
	var spacing := length / 4.0
	for i in 3:
		var along := 0.9 + spacing * float(i)
		var chev := _add_mesh(root, "ScreeChevron%d" % i, _chevron_mesh(terrain, origin, dir, along, half * 0.72, 0.42, 0.06), EMBER, 0.22)
		chevrons.append(chev.material_override as StandardMaterial3D)
	_pulse_alpha(root, fill.material_override as StandardMaterial3D, 0.34, 0.58, duration)
	_pulse_chevrons(root, chevrons, duration)
	_lane_grit(root, terrain, origin, dir, length, duration)

static func _arc_mark(root: Node3D, terrain: Terrain3D, origin: Vector3, dir: Vector3, radius: float, arc_deg: float, duration: float) -> void:
	var half := deg_to_rad(arc_deg) * 0.5
	var fill := _add_mesh(root, "RidgeArcFill", _sector_mesh(terrain, origin, dir, 0.3, radius, arc_deg, 0.0), RUST, 0.34, 2, origin, dir, radius, half, true, duration)
	_add_mesh(root, "RidgeArcRim", _sector_mesh(terrain, origin, dir, radius * 0.92, radius, arc_deg, 0.02), EMBER, 0.95)
	for side in [-1.0, 1.0]:
		var edge_dir := dir.rotated(Vector3.UP, half * float(side))
		_add_mesh(root, "RidgeArcEdge%s" % ("L" if side < 0.0 else "R"), _ribbon_mesh(terrain, origin, edge_dir, 0.0, 0.06, 0.3, radius - 0.3, 0.02), EMBER, 0.95)
	var trail := _add_mesh(root, "HookBladeTrail", _hook_trail_mesh(terrain, origin, dir, radius * 0.9, -half * 0.92, half * 1.84, 0.55, 0.03), EMBER, 0.88)
	var trail_mat := trail.material_override as StandardMaterial3D
	_pulse_alpha(root, fill.material_override as StandardMaterial3D, 0.34, 0.58, duration)
	_smoulder(root, trail_mat, duration)

static func _circle_mark(root: Node3D, terrain: Terrain3D, center: Vector3, radius: float, duration: float) -> void:
	var fill := _add_mesh(root, "GritVeilFill", _disc_mesh(terrain, center, 0.0, radius, 0.0), RUST, 0.34, 3, center, Vector3.FORWARD, radius, radius, true, duration)
	var rim := _add_mesh(root, "GritVeilRim", _disc_mesh(terrain, center, radius * 0.93, radius, 0.02), EMBER, 0.95)
	var inner := _add_mesh(root, "GritVeilInner", _disc_mesh(terrain, center, radius * 0.52, radius * 0.58, 0.02), EMBER, 0.72)
	_add_mesh(root, "GritVeilCore", _disc_mesh(terrain, center, radius * 0.10, radius * 0.18, 0.02), GRIT, 0.88)
	_pulse_alpha(root, fill.material_override as StandardMaterial3D, 0.34, 0.58, duration)
	_pulse_alpha(root, rim.material_override as StandardMaterial3D, 0.55, 0.98, duration * 0.5)
	_pulse_alpha(root, inner.material_override as StandardMaterial3D, 0.72, 0.28, duration * 0.5)
	_veil_grit(root, center, radius, duration)

static func _pulse_alpha(root: Node3D, mat: StandardMaterial3D, base_alpha: float, peak_alpha: float, duration: float) -> void:
	if mat == null or mat.has_meta("ground_fill") or not root.is_inside_tree():
		return
	var cycles := maxi(int(duration / 0.3), 1)
	var tw := root.create_tween()
	tw.set_loops(cycles)
	tw.tween_property(mat, "albedo_color:a", peak_alpha, 0.15).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "albedo_color:a", base_alpha, 0.15).set_ease(Tween.EASE_IN)

static func _pulse_chevrons(root: Node3D, chevrons: Array[StandardMaterial3D], duration: float) -> void:
	if not root.is_inside_tree() or chevrons.is_empty():
		return
	var span := maxf(duration, 0.3)
	var loops := maxi(int(ceil(span / 0.36)), 1)
	for i in chevrons.size():
		if chevrons[i] == null:
			continue
		var tw := root.create_tween()
		tw.set_loops(loops)
		tw.tween_interval(0.12 * float(i))
		tw.tween_property(chevrons[i], "albedo_color:a", 0.95, 0.10).set_ease(Tween.EASE_OUT)
		tw.tween_property(chevrons[i], "albedo_color:a", 0.20, 0.22).set_ease(Tween.EASE_IN)

static func _smoulder(root: Node3D, mat: StandardMaterial3D, duration: float) -> void:
	if mat == null or not root.is_inside_tree():
		return
	var cycles := maxi(int(duration / 0.32), 1)
	var tw := root.create_tween()
	tw.set_loops(cycles)
	tw.tween_property(mat, "emission_energy_multiplier", 3.0, 0.14).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "emission_energy_multiplier", 0.7, 0.18).set_ease(Tween.EASE_IN)

static func _lane_grit(root: Node3D, _terrain: Terrain3D, origin: Vector3, dir: Vector3, length: float, duration: float) -> void:
	var p := GPUParticles3D.new()
	p.name = "ScreeGrit"
	p.amount = 18
	p.lifetime = clampf(duration * 0.7, 0.25, 0.7)
	p.explosiveness = 0.0
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 35.0
	m.initial_velocity_min = 0.5
	m.initial_velocity_max = 1.4
	m.gravity = Vector3(0, -2.4, 0)
	m.scale_min = 0.5
	m.scale_max = 1.0
	m.color = GRIT
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	m.emission_box_extents = Vector3(0.35, 0.04, length * 0.42)
	p.process_material = m
	p.draw_pass_1 = _puff_mesh(Color(GRIT.r, GRIT.g, GRIT.b, 0.65))
	p.position = origin + dir * (length * 0.5 + 0.35) + Vector3.UP * 0.12
	p.rotation.y = atan2(-dir.x, -dir.z)
	root.add_child(p)
	p.emitting = true

static func _veil_grit(root: Node3D, center: Vector3, radius: float, duration: float) -> void:
	var p := GPUParticles3D.new()
	p.name = "GritVeilDust"
	p.amount = 28
	p.lifetime = clampf(duration * 0.8, 0.3, 0.9)
	p.explosiveness = 0.0
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 32.0
	m.initial_velocity_min = 0.45
	m.initial_velocity_max = 1.05
	m.gravity = Vector3(0, 1.1, 0)
	m.scale_min = 0.5
	m.scale_max = 1.2
	m.color = ASH.lerp(GRIT, 0.4)
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = radius * 0.68
	p.process_material = m
	p.draw_pass_1 = _puff_mesh(Color(ASH.r, ASH.g, ASH.b, 0.28))
	p.position = center + Vector3.UP * 0.15
	root.add_child(p)
	p.emitting = true

static func _hook_trail_out(root: Node3D) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs := 24
	var prev_left := Vector3.ZERO
	var prev_right := Vector3.ZERO
	var prev_valid := false
	for i in segs + 1:
		var t := float(i) / float(segs)
		var angle := -1.4 + 2.8 * t
		var r := 1.5 - 0.7 * t * t * t
		var d := Vector3(sin(angle), 0.0, cos(angle))
		var side := Vector3(d.z, 0.0, -d.x)
		var center := d * r + Vector3(0, 0.12 + 0.35 * (1.0 - t), 0)
		var half_w := lerpf(0.24, 0.04, t)
		var left := center - side * half_w
		var right := center + side * half_w
		if prev_valid:
			st.add_vertex(prev_left)
			st.add_vertex(prev_right)
			st.add_vertex(right)
			st.add_vertex(prev_left)
			st.add_vertex(right)
			st.add_vertex(left)
		prev_left = left
		prev_right = right
		prev_valid = true
	var mesh := st.commit()
	var trail := MeshInstance3D.new()
	trail.name = "HookTrail"
	trail.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(EMBER.r, EMBER.g, EMBER.b, 0.82)
	mat.emission_enabled = true
	mat.emission = EMBER
	mat.emission_energy_multiplier = 2.4
	trail.material_override = mat
	trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(trail)
	if not root.is_inside_tree():
		return
	var tw := root.create_tween()
	tw.set_parallel(true)
	tw.tween_property(trail, "rotation:y", TAU * 1.25, 1.0).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(trail, "scale", Vector3(0.4, 0.4, 0.4), 1.0).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(mat, "albedo_color:a", 0.0, 1.0).set_ease(Tween.EASE_IN)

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

static func _spark_mat(speed: float, tint: Color) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 78.0
	m.initial_velocity_min = speed * 0.6
	m.initial_velocity_max = speed
	m.gravity = Vector3(0, -9.0, 0)
	m.damping_min = 1.0
	m.damping_max = 2.5
	m.scale_min = 0.6
	m.scale_max = 1.0
	m.color = tint
	return m

static func _grit_mat(rise: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 44.0
	m.initial_velocity_min = 0.5 * rise
	m.initial_velocity_max = 1.6 * rise
	m.gravity = Vector3(0, 0.4 * rise, 0)
	m.scale_min = 0.6
	m.scale_max = 1.4
	m.color = Color(ASH.r, ASH.g, ASH.b, 0.55)
	return m

static func _puff_mesh(tint: Color) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 0.075
	mesh.height = 0.15
	mesh.radial_segments = 6
	mesh.rings = 3
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = tint
	mesh.material = mat
	return mesh

static func _spark_mesh(tint: Color) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 0.014
	mesh.height = 0.028
	mesh.radial_segments = 4
	mesh.rings = 2
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = tint.lightened(0.3)
	mesh.material = mat
	return mesh
