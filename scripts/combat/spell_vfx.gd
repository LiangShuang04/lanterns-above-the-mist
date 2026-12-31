class_name SpellVFX
extends Node3D
## Pooled, shader-driven spell visuals. Every shader material, mesh, soft particle texture
## and GPUParticles3D emitter is built once in prewarm(); casting only moves and re-colours
## pooled nodes (no node creation at cast time). Additive, soft-edged and HDR-emissive so
## each spell reads clearly from 10 m while never flooding the screen.

const SHADER_FLAME := preload("res://scripts/combat/spell_flame.gdshader")
const SHADER_ICE := preload("res://scripts/combat/spell_ice.gdshader")
const SHADER_ROCK := preload("res://scripts/combat/spell_rock.gdshader")
const SHADER_LIGHTNING := preload("res://scripts/combat/spell_lightning.gdshader")
const SHADER_WATER := preload("res://scripts/combat/spell_water.gdshader")
const SHADER_RIPPLE := preload("res://scripts/combat/spell_ripple.gdshader")

const ELEMENT_COLORS := {
	"fire": Color(1.0, 0.45, 0.12),
	"ice": Color(0.55, 0.88, 1.0),
	"earth": Color(0.95, 0.65, 0.25),
	"lightning": Color(0.78, 0.68, 1.0),
	"water": Color(0.3, 0.9, 0.82),
}
const POOL_SIZES := {
	"sparrow": 12, "needle": 14, "pillar": 12, "bolt": 30, "bell": 3, "pulse": 24, "decal": 6,
}
const BOLT_WIDTH := 0.26
const BELL_MAX_RADIUS := 3.5
const BELL_MAX_ALPHA := 0.35

var _pools: Dictionary = {}
var _free: Dictionary = {}
var _effects: Array = []
var _rng := RandomNumberGenerator.new()
var _soft_tex: GradientTexture2D
var _crack_albedo: ImageTexture
var _crack_emission: ImageTexture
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
	_soft_tex = _make_soft_texture()
	_crack_albedo = _make_crack_texture(true)
	_crack_emission = _make_crack_texture(false)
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
				"decal": item = _make_decal()
				_: item = _make_pulse()
			item.name = "%s%02d" % [str(kind).capitalize(), i]
			item.visible = false
			item.set_meta("pool_kind", str(kind))
			add_child(item)
			_pools[kind].append(item)
			_free[kind].append(item)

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
	var trail = node.get_meta("trail") if node.has_meta("trail") else null
	if trail:
		trail.emitting = false
	if node.has_meta("emitter"):
		var em: GPUParticles3D = node.get_meta("emitter")
		if em:
			em.emitting = false
	var free: Array = _free.get(kind, [])
	if free != null and not free.has(node):
		free.append(node)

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
	if node.has_meta("emitter"):
		var em: GPUParticles3D = node.get_meta("emitter")
		if em:
			em.restart()
			em.emitting = true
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
	var node := _take("pulse")
	if node == null:
		return
	var color: Color = ELEMENT_COLORS.get(element, Color.WHITE)
	var mat: StandardMaterial3D = node.get_meta("mat")
	var light: OmniLight3D = node.get_meta("light")
	var emitter: GPUParticles3D = node.get_meta("emitter")
	if mat:
		mat.albedo_color = Color(minf(color.r * 2.0, 2.6), minf(color.g * 2.0, 2.6), minf(color.b * 2.0, 2.6), 1.0)
	if light:
		light.light_color = color
		light.light_energy = 1.8
	if emitter:
		var pm: ParticleProcessMaterial = emitter.process_material
		pm.color = Color(minf(color.r * 2.1, 3.0), minf(color.g * 2.1, 3.0), minf(color.b * 2.1, 3.0), 1.0)
		emitter.restart()
		emitter.emitting = true
	node.scale = Vector3.ONE * 0.3
	node.position = pos
	node.visible = true
	_effects.append({"pool": "pulse", "anim": "pulse", "node": node, "t": 0.0, "life": 0.3, "mat": mat, "light": light})

func play_stonewake(ground: Vector3, dir: Vector3, length: float, _element: String) -> void:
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
		var em: GPUParticles3D = node.get_meta("emitter") if node.has_meta("emitter") else null
		if em:
			em.emitting = false
		_effects.append({"pool": "pillar", "anim": "pillar", "node": node, "t": 0.0, "delay": float(i) * 0.045, "hold": 0.36, "wide": wide, "started": false})
	var angle := atan2(flat.x, flat.z)
	for k in 3:
		var decal: Node3D = _take("decal")
		if decal == null:
			break
		var dt := 0.25 + 0.28 * float(k)
		var dpos := ground + flat * (length * dt)
		decal.position = Vector3(dpos.x, ground.y + 1.1, dpos.z)
		decal.rotation = Vector3(0.0, angle + _rng.randf_range(-0.25, 0.25), 0.0)
		decal.visible = true
		if decal is Decal:
			(decal as Decal).modulate = Color(1, 1, 1, 1)
		_effects.append({"pool": "decal", "anim": "decal", "node": decal, "t": 0.0, "life": 1.7})

func play_bell(center: Vector3, radius: float, element: String) -> void:
	var node := _take("bell")
	if node == null:
		return
	var vis_radius := minf(radius, BELL_MAX_RADIUS)
	var color: Color = ELEMENT_COLORS.get(element, Color(0.3, 0.9, 0.82))
	var mat: ShaderMaterial = node.get_meta("mat")
	var ring_mat: ShaderMaterial = node.get_meta("ring_mat")
	var shell: MeshInstance3D = node.get_meta("shell")
	var ring: MeshInstance3D = node.get_meta("ring")
	var light: OmniLight3D = node.get_meta("light")
	var emitter: GPUParticles3D = node.get_meta("emitter")
	if mat:
		mat.set_shader_parameter("tint", color)
		mat.set_shader_parameter("max_alpha", BELL_MAX_ALPHA)
		mat.set_shader_parameter("fade", 1.0)
	if ring_mat:
		ring_mat.set_shader_parameter("tint", color)
		ring_mat.set_shader_parameter("fade", 1.0)
	if shell:
		shell.scale = Vector3(vis_radius * 0.26, vis_radius * 0.26 * 0.62, vis_radius * 0.26)
	if ring:
		ring.scale = Vector3(vis_radius * 0.3, 1.0, vis_radius * 0.3)
	if light:
		light.light_color = color
		light.light_energy = 1.5
		light.omni_range = minf(vis_radius * 1.4, 5.0)
	if emitter:
		var pm: ParticleProcessMaterial = emitter.process_material
		pm.color = Color(minf(color.r * 1.9, 2.5), minf(color.g * 1.9, 2.5), minf(color.b * 1.9, 2.5), 1.0)
		emitter.restart()
		emitter.emitting = true
	node.position = center
	node.scale = Vector3.ONE
	node.visible = true
	_effects.append({
		"pool": "bell", "anim": "bell", "node": node, "t": 0.0, "life": 0.95,
		"radius": vis_radius, "mat": mat, "ring_mat": ring_mat, "shell": shell,
		"ring": ring, "light": light,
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
			"decal": done = _anim_decal(e, node)
			_: done = true
		if done:
			_release_node(str(e.pool), node)
			_effects.remove_at(i)
		i -= 1

func _anim_pillar(e: Dictionary, node: Node3D) -> bool:
	var t: float = e.t
	var delay: float = e.delay
	if t < delay:
		node.visible = false
		return false
	if not e.get("started", false):
		e.started = true
		node.visible = true
		if node.has_meta("emitter"):
			var em: GPUParticles3D = node.get_meta("emitter")
			if em:
				em.restart()
				em.emitting = true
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
		var rr := lerpf(radius * 0.3, radius, k)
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
	var light: OmniLight3D = e.get("light")
	if light:
		light.light_energy = 1.5 * fade
	return t >= life

func _anim_pulse(e: Dictionary, node: Node3D) -> bool:
	var t: float = e.t
	var life: float = e.life
	var k := clampf(t / life, 0.0, 1.0)
	var sc := lerpf(0.3, 1.3, sqrt(k))
	node.scale = Vector3.ONE * sc
	var mat: StandardMaterial3D = e.get("mat")
	if mat:
		var c := mat.albedo_color
		c.a = clampf(1.0 - k, 0.0, 1.0)
		mat.albedo_color = c
	var light: OmniLight3D = e.get("light")
	if light:
		light.light_energy = 1.8 * (1.0 - k)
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

func _anim_decal(e: Dictionary, node: Node3D) -> bool:
	var t: float = e.t
	var life: float = e.life
	var k := clampf(t / life, 0.0, 1.0)
	var a := 1.0 - smoothstep(0.55, 1.0, k)
	if node is Decal:
		(node as Decal).modulate = Color(1, 1, 1, a)
	return t >= life

# --- shaders / materials helpers ---------------------------------------------

func _emissive(color: Color, energy: float, alpha := 1.0, additive := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(color.r, color.g, color.b, alpha)
	m.roughness = 0.35
	m.metallic = 0.0
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	if alpha < 0.999 or additive:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if additive:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.disable_receive_shadows = true
	return m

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

func _make_crack_texture(albedo: bool) -> ImageTexture:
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
	var col_line := Color(0.06, 0.05, 0.035, 0.95) if albedo else Color(1.0, 0.48, 0.14, 0.9)
	for seg in lines:
		var a: Vector2 = seg[0]
		var b: Vector2 = seg[1]
		var steps := int(a.distance_to(b) * 1.5) + 1
		for i in steps:
			var p := a.lerp(b, float(i) / float(maxi(steps - 1, 1)))
			for off in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)]:
				var q: Vector2 = p + off
				var x := clampi(int(round(q.x)), 0, size - 1)
				var y := clampi(int(round(q.y)), 0, size - 1)
				var c := col_line
				if not albedo:
					var dist := Vector2(x, y).distance_to(center) / (size * 0.46)
					c = Color(1.0, 0.5, 0.16, clampf(1.0 - dist, 0.0, 1.0) * 0.9)
				img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)

func _make_particles(parent: Node3D, amount: int, lifetime: float, one_shot: bool, color: Color, size_min: float, size_max: float, vel_min: float, vel_max: float, gravity: Vector3, spread: float, radius: float, explosiveness := 0.0) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.one_shot = one_shot
	p.emitting = false
	p.explosiveness = explosiveness
	p.randomness = 0.6
	p.local_coords = false
	p.visibility_aabb = AABB(Vector3(-30, -15, -30), Vector3(60, 40, 60))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ParticleProcessMaterial.new()
	mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	mat.emission_sphere_radius = radius
	mat.direction = Vector3(0, 1, 0)
	mat.spread = spread
	mat.initial_velocity_min = vel_min
	mat.initial_velocity_max = vel_max
	mat.gravity = gravity
	mat.scale_min = size_min
	mat.scale_max = size_max
	mat.color = color
	mat.damping_min = 0.3
	mat.damping_max = 1.0
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1, 1, 1, 1))
	ramp.set_color(ramp.get_point_count() - 1, Color(1, 1, 1, 0))
	ramp.set_offset(ramp.get_point_count() - 1, 0.85)
	var rt := GradientTexture1D.new()
	rt.gradient = ramp
	mat.color_ramp = rt
	p.process_material = mat
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _soft_tex
	m.albedo_color = Color(1.5, 1.5, 1.5, 1.0)
	m.disable_receive_shadows = true
	quad.material = m
	p.draw_pass_1 = quad
	parent.add_child(p)
	return p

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

func _mesh(parent: Node3D, mesh: Mesh, mat: Material, pos := Vector3.ZERO, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

func _light(parent: Node3D, color: Color, energy: float, range_m: float) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.light_color = color
	light.light_energy = energy
	light.omni_range = range_m
	light.shadow_enabled = false
	parent.add_child(light)
	return light

# --- pooled item builders -----------------------------------------------------

func _make_sparrow() -> Node3D:
	var n := Node3D.new()
	_mesh(n, _bird_mesh, _flame_mat)
	_light(n, Color(1.0, 0.5, 0.15), 1.4, 3.0)
	n.set_meta("trail", _trail(n, 0.11, 0.22, _grad_fire))
	var embers := _make_particles(n, 14, 0.45, false, Color(2.1, 0.8, 0.25, 1.0), 0.04, 0.09, 0.4, 1.5, Vector3(0, 1.2, 0), 45.0, 0.07)
	n.set_meta("emitter", embers)
	return n

func _make_needle() -> Node3D:
	var n := Node3D.new()
	_mesh(n, _needle_mesh, _ice_mat)
	n.set_meta("trail", _trail(n, 0.13, 0.24, _grad_ice))
	var mist := _make_particles(n, 10, 0.4, false, Color(0.65, 0.9, 1.0, 0.85), 0.06, 0.17, 0.15, 0.7, Vector3(0, -0.25, 0), 180.0, 0.06)
	n.set_meta("emitter", mist)
	return n

func _make_pillar() -> Node3D:
	var n := Node3D.new()
	_mesh(n, _rock_mesh, _rock_mat)
	var dust := _make_particles(n, 10, 0.85, true, Color(0.5, 0.42, 0.32, 0.5), 0.22, 0.5, 0.6, 1.6, Vector3(0, 0.35, 0), 65.0, 0.35, 0.85)
	n.set_meta("emitter", dust)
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
	var ring := _mesh(n, _ring_mesh, ring_mat, Vector3(0, 0.05, 0))
	var light := _light(n, Color(0.3, 0.9, 0.82), 1.5, 5.0)
	var drops := _make_particles(n, 18, 0.7, true, Color(0.6, 1.7, 1.6, 1.0), 0.05, 0.12, 0.8, 2.2, Vector3(0, -5.5, 0), 80.0, 0.4, 0.9)
	n.set_meta("mat", mat)
	n.set_meta("ring_mat", ring_mat)
	n.set_meta("shell", shell)
	n.set_meta("ring", ring)
	n.set_meta("light", light)
	n.set_meta("emitter", drops)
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
	var light := _light(n, Color.WHITE, 1.8, 3.2)
	var sparks := _make_particles(n, 14, 0.4, true, Color(1.5, 1.2, 0.9, 1.0), 0.05, 0.13, 1.4, 4.2, Vector3(0, -4.0, 0), 180.0, 0.12, 0.95)
	n.set_meta("mat", mat)
	n.set_meta("light", light)
	n.set_meta("emitter", sparks)
	return n

func _make_decal() -> Node3D:
	var d := Decal.new()
	d.size = Vector3(2.6, 3.0, 4.2)
	d.texture_albedo = _crack_albedo
	d.texture_emission = _crack_emission
	d.emission_energy = 1.3
	d.albedo_mix = 1.0
	d.upper_fade = 0.3
	d.lower_fade = 0.3
	d.modulate = Color(1, 1, 1, 1)
	return d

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
