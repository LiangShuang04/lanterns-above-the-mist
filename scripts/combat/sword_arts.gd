class_name SwordArts
extends Node3D
## The two sword arts, layered on the melee combo. (a) The third light blow flings a crescent of
## sword-qi (release_crescent, called by PlayerCombat). (b) The `sword_art` key sends the wielded
## weapon out as a streak of light that cuts up to three nearby foes and returns (launch_flying_sword).
## Both spend qi through Game.vitals(); the flying sword also has a cooldown. Tuning lives in
## data/sword_arts.json. Visuals are pooled, glowing and soft-edged (additive emissive meshes,
## Trail3D, small lights built once in prewarm); nothing is allocated at cast time, the camera is
## never moved (no screen shake) and no effect fills the screen.

signal crescent_released(direction: Vector3)
signal flying_sword_launched(direction: Vector3)
signal sword_hit(target: Node, point: Vector3, art: String)

const ARTS_PATH := "res://data/sword_arts.json"
const CRESCENT_POOL := 6
const SWORD_POOL := 2
const ORIGIN_HEIGHT := 1.2

var player: Node3D
var _crescent_def: Dictionary = {}
var _flying_def: Dictionary = {}
var _fly_cooldown := 0.0
var _mat_qi: StandardMaterial3D
var _mat_blade: StandardMaterial3D
var _trail_grad: Gradient
var _crescent_pool: Array = []
var _crescent_free: Array = []
var _sword_pool: Array = []
var _sword_free: Array = []
var _pool_root: Node3D
var _crescents: Array = []
var _swords: Array = []

static func attach(actor: Node3D) -> Node:
	if actor == null:
		return null
	var existing := actor.get_node_or_null("SwordArts")
	if existing:
		return existing
	var node := SwordArts.new()
	node.name = "SwordArts"
	actor.add_child(node)
	return node

func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	player = get_parent() as Node3D
	_load_arts()
	_build_materials()
	# Pooled sword-art meshes live with the world, outside the player subtree, so graphics
	# systems that dress every player mesh (ModelDresser) do not see them.
	_pool_root = Node3D.new()
	_pool_root.name = "SwordArtsVisuals"
	_pool_root.top_level = true
	_pool_root.global_transform = Transform3D.IDENTITY
	var host: Node = player.get_parent() if player != null and player.get_parent() != null else self
	host.add_child(_pool_root)
	_prewarm()

func _load_arts() -> void:
	if not FileAccess.file_exists(ARTS_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(ARTS_PATH))
	if parsed is Dictionary:
		_crescent_def = parsed.get("crescent", {})
		_flying_def = parsed.get("flying_sword", {})

func _build_materials() -> void:
	_mat_qi = _emissive(_color(_crescent_def.get("color", "#bfe9ff")), 3.0, 0.85, true)
	_mat_blade = _emissive(_color(_flying_def.get("color", "#d7f0ff")), 3.4, 0.9, true)
	var b: Color = _color(_flying_def.get("color", "#d7f0ff"))
	_trail_grad = _gradient(Color(b.r, b.g, b.b, 0.7), Color(b.r, b.g, b.b, 0.0))

func _prewarm() -> void:
	for i in CRESCENT_POOL:
		var n := _make_crescent()
		n.visible = false
		_pool_root.add_child(n)
		_crescent_pool.append(n)
		_crescent_free.append(n)
	for i in SWORD_POOL:
		var n := _make_sword()
		n.visible = false
		_pool_root.add_child(n)
		_sword_pool.append(n)
		_sword_free.append(n)

# --- public API ----------------------------------------------------------------

func active_crescents() -> int:
	return _crescents.size()

func active_swords() -> int:
	return _swords.size()

func flying_cooldown() -> float:
	return _fly_cooldown

func release_crescent(direction := Vector3.ZERO) -> bool:
	if player == null or not is_instance_valid(player):
		return false
	var v := Game.vitals()
	if v == null or v.dead:
		return false
	var cost := float(_crescent_def.get("qi_cost", 14.0))
	if v.qi + 0.0001 < cost:
		return false
	var node := _take_crescent()
	if node == null:
		return false
	v.spend_qi(cost)
	var dir := direction
	if dir.length_squared() < 0.0001:
		dir = _aim_dir()
	dir = dir.normalized()
	var origin := player.global_position + Vector3.UP * ORIGIN_HEIGHT
	var rng_range := float(_crescent_def.get("range", 8.5))
	var speed := float(_crescent_def.get("speed", 26.0))
	var energy := 3.0
	var lem := 1.5
	var mat: StandardMaterial3D = node.get_meta("mat")
	var light: OmniLight3D = node.get_meta("light")
	var col: Color = _color(_crescent_def.get("color", "#bfe9ff"))
	if mat:
		mat.emission = col
		mat.albedo_color = Color(col.r, col.g, col.b, 0.85)
		mat.emission_energy_multiplier = energy
	if light:
		light.light_color = col
		light.light_energy = lem
	node.scale = Vector3.ONE * 0.75
	node.visible = true
	node.global_position = origin
	_orient(node, dir)
	_crescents.append({
		"node": node, "pos": origin, "dir": dir, "traveled": 0.0, "t": 0.0,
		"speed": speed, "range": rng_range, "damage": float(_crescent_def.get("damage", 32.0)),
		"hit_radius": float(_crescent_def.get("hit_radius", 1.1)),
		"knockback": float(_crescent_def.get("knockback", 6.0)),
		"max_life": rng_range / maxf(speed, 0.1) + 0.2,
		"energy": energy, "lem": lem, "mat": mat, "light": light, "hit_set": {},
	})
	crescent_released.emit(dir)
	Game.sfx("swing_light", player.global_position)
	return true

func launch_flying_sword() -> bool:
	if player == null or not is_instance_valid(player):
		return false
	var v := Game.vitals()
	if v == null or v.dead:
		return false
	if str(player.get("state")) in ["dodge", "ragdoll", "climb"]:
		return false
	if _fly_cooldown > 0.0:
		return false
	var cost := float(_flying_def.get("qi_cost", 30.0))
	if v.qi + 0.0001 < cost:
		return false
	var node := _take_sword()
	if node == null:
		return false
	v.spend_qi(cost)
	_fly_cooldown = float(_flying_def.get("cooldown", 6.0))
	var origin := player.global_position + Vector3.UP * ORIGIN_HEIGHT
	var rng_range := float(_flying_def.get("range", 14.0))
	var dir := _aim_dir()
	var target := _nearest_enemy(origin, rng_range)
	if target != null:
		dir = ((target.global_position + Vector3.UP * 0.8) - origin).normalized()
	var col: Color = _color(_flying_def.get("color", "#d7f0ff"))
	var mat: StandardMaterial3D = node.get_meta("mat")
	var light: OmniLight3D = node.get_meta("light")
	var trail: Trail3D = node.get_meta("trail")
	if mat:
		mat.emission = col
		mat.albedo_color = Color(col.r, col.g, col.b, 0.9)
	if light:
		light.light_color = col
		light.light_energy = 1.7
	if trail:
		trail.clear()
		trail.emitting = true
	node.scale = Vector3.ONE
	node.visible = true
	node.global_position = origin
	_orient(node, dir)
	_swords.append({
		"node": node, "phase": "out", "pos": origin, "dir": dir, "traveled": 0.0, "hits": 0,
		"t": 0.0, "max_life": float(_flying_def.get("max_lifetime", 3.0)),
		"speed": float(_flying_def.get("speed", 30.0)),
		"return_speed": float(_flying_def.get("return_speed", 34.0)),
		"range": rng_range, "damage": float(_flying_def.get("damage", 42.0)),
		"max_targets": int(_flying_def.get("max_targets", 3)),
		"hit_radius": float(_flying_def.get("hit_radius", 1.2)),
		"knockback": float(_flying_def.get("knockback", 7.0)),
		"mat": mat, "light": light, "trail": trail, "hit_set": {},
	})
	flying_sword_launched.emit(dir)
	Game.sfx("swing_heavy", player.global_position)
	return true

# --- input ---------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("sword_art") and not event.is_echo():
		if player == null or not is_instance_valid(player):
			return
		if Game.vitals().dead or (player.has_method("action_blocked") and bool(player.call("action_blocked", "sword_art"))):
			return
		if CastGuard.blocked(self):
			return
		var pad_event := event is InputEventJoypadButton or event is InputEventJoypadMotion
		if not pad_event and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			return
		launch_flying_sword()

func _process(delta: float) -> void:
	if _fly_cooldown > 0.0:
		_fly_cooldown = maxf(0.0, _fly_cooldown - delta)
	_update_crescents(delta)
	_update_swords(delta)

func _update_crescents(delta: float) -> void:
	var i := _crescents.size() - 1
	while i >= 0:
		var c: Dictionary = _crescents[i]
		var node: Node3D = c.node
		if not is_instance_valid(node):
			_crescents.remove_at(i)
			i -= 1
			continue
		c.t += delta
		var step := float(c.speed) * delta
		c.pos += Vector3(c.dir) * step
		c.traveled += step
		_sweep(c.pos, float(c.hit_radius), float(c.damage), float(c.knockback), player.global_position if player else c.pos, c.hit_set, "crescent")
		node.global_position = c.pos
		_orient(node, c.dir)
		var k := clampf(float(c.traveled) / maxf(float(c.range), 0.01), 0.0, 1.0)
		var mat: StandardMaterial3D = c.mat
		if mat:
			mat.emission_energy_multiplier = float(c.energy) * (1.0 - k)
		var light: OmniLight3D = c.light
		if light:
			light.light_energy = float(c.lem) * (1.0 - k)
		node.scale = Vector3.ONE * lerpf(0.75, 1.2, k)
		if float(c.traveled) >= float(c.range) or float(c.t) >= float(c.max_life):
			_release_crescent(node)
			_crescents.remove_at(i)
		i -= 1

func _update_swords(delta: float) -> void:
	var i := _swords.size() - 1
	while i >= 0:
		var s: Dictionary = _swords[i]
		var node: Node3D = s.node
		if not is_instance_valid(node):
			_swords.remove_at(i)
			i -= 1
			continue
		s.t += delta
		var done := false
		if str(s.phase) == "out":
			var tgt := _nearest_enemy(s.pos, float(s.range))
			if tgt != null:
				var want: Vector3 = ((tgt.global_position + Vector3.UP * 0.8) - Vector3(s.pos)).normalized()
				s.dir = Vector3(s.dir).lerp(want, clampf(7.0 * delta, 0.0, 1.0)).normalized()
			var step_out := float(s.speed) * delta
			s.pos += Vector3(s.dir) * step_out
			s.traveled += step_out
			s.hits += _sweep(s.pos, float(s.hit_radius), float(s.damage), float(s.knockback), player.global_position if player else s.pos, s.hit_set, "flying_sword", int(s.max_targets) - int(s.hits))
			node.global_position = s.pos
			_orient(node, s.dir)
			if int(s.hits) >= int(s.max_targets) or float(s.traveled) >= float(s.range) or float(s.t) >= float(s.max_life):
				s.phase = "return"
		else:
			var home: Vector3 = (player.global_position + Vector3.UP * ORIGIN_HEIGHT) if player else Vector3(s.pos)
			var to: Vector3 = home - Vector3(s.pos)
			var dist: float = to.length()
			if dist < 0.7:
				done = true
			else:
				s.pos += to.normalized() * (float(s.return_speed) * delta)
				node.global_position = s.pos
				_orient(node, -to.normalized())
			if float(s.t) >= float(s.max_life) + 1.5:
				done = true
		if done:
			_release_sword(node, s)
			_swords.remove_at(i)
		i -= 1

# --- damage --------------------------------------------------------------------

func _sweep(pos: Vector3, radius: float, damage: float, knockback: float, from: Vector3, hit_set: Dictionary, art: String, limit := -1) -> int:
	var hits := 0
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if limit >= 0 and hits >= limit:
			break
		if not is_instance_valid(enemy) or not enemy is Node3D:
			continue
		var hp = enemy.get("health")
		if hp != null and float(hp) <= 0.0:
			continue
		var eid: int = enemy.get_instance_id()
		if hit_set.has(eid):
			continue
		var c: Vector3 = enemy.global_position + Vector3.UP * 0.8
		if c.distance_to(pos) > radius:
			continue
		hit_set[eid] = true
		var away: Vector3 = c - from
		away.y = 0.0
		var impulse := away.normalized() * knockback if away.length_squared() > 0.01 else Vector3.FORWARD * knockback
		_damage(enemy, damage, from, impulse, art)
		hits += 1
	return hits

func _damage(target: Node, amount: float, from: Vector3, impulse: Vector3, art: String) -> void:
	if not is_instance_valid(target) or not target is Node3D or amount <= 0.0:
		return
	if not target.has_method("take_hit"):
		return
	target.call("take_hit", amount, from, impulse)
	var point: Vector3 = target.global_position + Vector3.UP * 0.8
	sword_hit.emit(target, point, art)
	Game.sfx("hit_flesh", point)

func _nearest_enemy(pos: Vector3, max_dist: float) -> Node3D:
	var best: Node3D = null
	var best_d := max_dist
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if not is_instance_valid(enemy) or not enemy is Node3D:
			continue
		var hp = enemy.get("health")
		if hp != null and float(hp) <= 0.0:
			continue
		var d: float = (enemy.global_position + Vector3.UP * 0.8).distance_to(pos)
		if d <= best_d:
			best_d = d
			best = enemy
	return best

func _aim_dir() -> Vector3:
	var dir := Vector3.FORWARD
	if player != null and is_instance_valid(player):
		dir = -player.global_basis.z
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		dir = Vector3.FORWARD
	return dir.normalized()

func _orient(node: Node3D, dir: Vector3) -> void:
	var d := dir
	if d.length_squared() < 0.0001:
		d = Vector3.FORWARD
	d = d.normalized()
	var up := Vector3.UP if absf(d.y) < 0.98 else Vector3.RIGHT
	node.look_at_from_position(node.global_position, node.global_position + d, up)

# --- pooling -------------------------------------------------------------------

func _take_crescent() -> Node3D:
	if not _crescent_free.is_empty():
		var n: Node3D = _crescent_free.pop_back()
		n.visible = true
		return n
	if _crescent_pool.is_empty():
		return null
	var old: Node3D = _crescent_pool[0]
	_forget(old)
	old.visible = true
	return old

func _release_crescent(node: Node3D) -> void:
	if node == null or not is_instance_valid(node):
		return
	node.visible = false
	if not _crescent_free.has(node):
		_crescent_free.append(node)

func _take_sword() -> Node3D:
	if not _sword_free.is_empty():
		var n: Node3D = _sword_free.pop_back()
		n.visible = true
		return n
	if _sword_pool.is_empty():
		return null
	var old: Node3D = _sword_pool[0]
	_forget(old)
	old.visible = true
	return old

func _release_sword(node: Node3D, s: Dictionary) -> void:
	if node == null or not is_instance_valid(node):
		return
	var trail: Trail3D = s.trail
	if trail:
		trail.emitting = false
	var mat: StandardMaterial3D = s.mat
	if mat:
		mat.emission_energy_multiplier = 1.0
	node.visible = false
	if not _sword_free.has(node):
		_sword_free.append(node)

func _forget(node: Node3D) -> void:
	for i in range(_crescents.size() - 1, -1, -1):
		if _crescents[i].node == node:
			_crescents.remove_at(i)
	for i in range(_swords.size() - 1, -1, -1):
		if _swords[i].node == node:
			_swords.remove_at(i)

# --- visuals (built once) ------------------------------------------------------

func _make_crescent() -> Node3D:
	var n := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = _crescent_mesh()
	mi.material_override = _mat_qi.duplicate()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.add_child(mi)
	var light := OmniLight3D.new()
	light.light_energy = 1.5
	light.omni_range = 3.0
	light.shadow_enabled = false
	n.add_child(light)
	n.set_meta("mat", mi.material_override)
	n.set_meta("light", light)
	return n

func _make_sword() -> Node3D:
	var n := Node3D.new()
	var mi := MeshInstance3D.new()
	var core := SphereMesh.new()
	core.radius = 0.5
	core.height = 1.0
	core.radial_segments = 10
	core.rings = 6
	mi.mesh = core
	mi.scale = Vector3(0.16, 0.16, 0.62)
	mi.material_override = _mat_blade.duplicate()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.add_child(mi)
	var trail := Trail3D.new()
	trail.lifetime = 0.3
	trail.width = 0.34
	trail.min_section_length = 0.05
	trail.limit_mode = Trail3D.LIMIT_MODE_LIFETIME
	trail.mesh_alignment = 1
	trail.material_mode = 1
	trail.tiling_mode = 0
	trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	trail.color_gradient = _trail_grad
	trail.emitting = false
	n.add_child(trail)
	var light := OmniLight3D.new()
	light.light_energy = 1.7
	light.omni_range = 3.5
	light.shadow_enabled = false
	n.add_child(light)
	n.set_meta("mat", mi.material_override)
	n.set_meta("trail", trail)
	n.set_meta("light", light)
	return n

func _crescent_mesh() -> Mesh:
	var rc := 0.5
	var w := 0.17
	var span := deg_to_rad(126.0)
	var segs := 20
	var half := span * 0.5
	var verts := PackedVector3Array()
	for i in segs:
		var a0 := -half + span * (float(i) / float(segs))
		var a1 := -half + span * (float(i + 1) / float(segs))
		var w0 := w * (1.0 - (a0 / half) * (a0 / half))
		var w1 := w * (1.0 - (a1 / half) * (a1 / half))
		var d0 := Vector3(sin(a0), cos(a0), 0.0)
		var d1 := Vector3(sin(a1), cos(a1), 0.0)
		var o0 := d0 * (rc + w0)
		var i0 := d0 * maxf(rc - w0, 0.0)
		var o1 := d1 * (rc + w1)
		var i1 := d1 * maxf(rc - w1, 0.0)
		verts.append(o0)
		verts.append(i0)
		verts.append(i1)
		verts.append(o0)
		verts.append(i1)
		verts.append(o1)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _emissive(color: Color, energy: float, alpha := 1.0, additive := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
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

func _color(hex: Variant) -> Color:
	var s := str(hex)
	if Color.html_is_valid(s):
		return Color.html(s)
	return Color(0.75, 0.9, 1.0)

func _exit_tree() -> void:
	_crescents.clear()
	_swords.clear()
	if _pool_root != null and is_instance_valid(_pool_root):
		_pool_root.queue_free()