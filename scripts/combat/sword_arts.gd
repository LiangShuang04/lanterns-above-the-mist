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
## Footwork fallbacks when data/sword_arts.json has no footwork block.
const FOOTWORK_DEFAULT := {"light": 0.35, "heavy": 0.7}
const FOOTWORK_META := "combat_attack"
## Impact sparks: a tiny pooled one-shot burst at the struck point.
const SPARK_POOL := 6
const SPARK_AMOUNT := 14
const SPARK_LIFETIME := 0.35
const SPARK_SPEED_MIN := 2.5
const SPARK_SPEED_MAX := 6.5
const SPARK_SPREAD := 65.0
const SPARK_GRAVITY := -9.0
const SPARK_QUAD := Vector2(0.014, 0.09)
const SPARK_LINGER := 0.1
## Fading cut mark on the ground under an impact.
const CUT_POOL := 8
const CUT_TEXTURE := "res://assets/vfx/kenney/slash_02.png"
const CUT_FALLBACK_TEXTURE := "res://assets/vfx/kenney/scratch_01.png"
const CUT_LIFETIME := 3.5
const CUT_FADE := 1.4
const CUT_SIZE := 1.35
const CUT_HEIGHT := 0.7
const CUT_ALPHA := 0.85
const CUT_LIFT_FRACTION := 0.28
const CUT_JITTER := 0.22
## Soft light pool cast on the ground under a travelling crescent or flying sword.
const GLOW_SIZE := 2.4
const GLOW_HEIGHT := 4.0
const GLOW_ENERGY := 2.2
const GLOW_ALBEDO_MIX := 0.12
const GLOW_ALPHA := 0.85
const GLOW_LIFT_FRACTION := 0.28
const GLOW_TEX_SIZE := 64
const GROUND_RAY_UP := 0.8
const GROUND_RAY_DOWN := 3.5
const GROUND_MAX_STEP := 2.0

var player: Node3D
var _crescent_def: Dictionary = {}
var _flying_def: Dictionary = {}
var _footwork_def: Dictionary = {}
var _last_swing: Variant = null
var _fly_cooldown := 0.0
var _mat_qi: StandardMaterial3D
var _mat_blade: StandardMaterial3D
var _trail_grad: Gradient
var _glow_tex: Texture2D
var _cut_tex: Texture2D
var _crescent_pool: Array = []
var _crescent_free: Array = []
var _sword_pool: Array = []
var _sword_free: Array = []
var _pool_root: Node3D
var _crescents: Array = []
var _swords: Array = []
var _sparks: Array = []
var _spark_left: Array[float] = []
var _spark_cursor := 0
var _cuts: Array = []
var _cut_left: Array[float] = []
var _cut_life: Array[float] = []
var _cut_alpha: Array[float] = []
var _cut_rng := RandomNumberGenerator.new()
var _ray := PhysicsRayQueryParameters3D.new()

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
		_footwork_def = parsed.get("footwork", {})

func _build_materials() -> void:
	_mat_qi = _emissive(_color(_crescent_def.get("color", "#bfe9ff")), 3.0, 0.85, true)
	_mat_blade = _emissive(_color(_flying_def.get("color", "#d7f0ff")), 3.4, 0.9, true)
	var b: Color = _color(_flying_def.get("color", "#d7f0ff"))
	_trail_grad = _gradient(Color(b.r, b.g, b.b, 0.7), Color(b.r, b.g, b.b, 0.0))
	_glow_tex = _glow_texture()
	_cut_tex = _cut_texture()
	_cut_rng.seed = 5051
	_ray.collision_mask = 1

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
	_build_sparks()
	_build_cuts()

# --- public API ----------------------------------------------------------------

func active_crescents() -> int:
	return _crescents.size()

func active_swords() -> int:
	return _swords.size()

func flying_cooldown() -> float:
	return _fly_cooldown

func active_spark_count() -> int:
	var n := 0
	for left in _spark_left:
		if left > 0.0:
			n += 1
	return n

func active_cut_count() -> int:
	var n := 0
	for left in _cut_left:
		if left > 0.0:
			n += 1
	return n

func footwork_distance(kind: String) -> float:
	var raw: Variant = _footwork_def.get(kind, FOOTWORK_DEFAULT.get(kind, 0.0))
	return maxf(0.0, float(raw))

## Hides every ground mark and stops every spark burst (used by tests and on scene exit).
func clear_fx() -> void:
	for i in _cuts.size():
		if _cut_left[i] > 0.0:
			var d: Decal = _cuts[i]
			if is_instance_valid(d):
				d.visible = false
				d.modulate = Color(1, 1, 1, 0)
			_cut_left[i] = 0.0
	for i in _sparks.size():
		if _spark_left[i] > 0.0:
			var p: GPUParticles3D = _sparks[i]
			if is_instance_valid(p):
				p.emitting = false
			_spark_left[i] = 0.0

## Footwork: at the start of each melee swing PlayerCombat publishes a fresh "combat_attack"
## dictionary on the player. We read its kind and ask the character's attack_step to move
## the body (when the character branch provides it); this node never moves the player.
func _apply_footwork() -> void:
	if player == null or not is_instance_valid(player):
		return
	if not player.has_meta(FOOTWORK_META):
		return
	var swing: Variant = player.get_meta(FOOTWORK_META)
	if swing == null:
		return
	if _last_swing != null and is_same(swing, _last_swing):
		return
	_last_swing = swing
	if not (swing is Dictionary):
		return
	var kind := str((swing as Dictionary).get("kind", ""))
	var dist := footwork_distance(kind)
	if dist > 0.0 and player.has_method("attack_step"):
		player.call("attack_step", dist)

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
	var glow: Decal = node.get_meta("glow", null)
	_update_ground_light(glow, origin, col, 1.0, 1.0)
	_crescents.append({
		"node": node, "pos": origin, "dir": dir, "traveled": 0.0, "t": 0.0,
		"speed": speed, "range": rng_range, "damage": float(_crescent_def.get("damage", 32.0)),
		"hit_radius": float(_crescent_def.get("hit_radius", 1.1)),
		"knockback": float(_crescent_def.get("knockback", 6.0)),
		"max_life": rng_range / maxf(speed, 0.1) + 0.2,
		"energy": energy, "lem": lem, "mat": mat, "light": light, "glow": glow,
		"color": col, "hit_set": {},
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
	var glow: Decal = node.get_meta("glow", null)
	_update_ground_light(glow, origin, col, 1.0, 1.0)
	_swords.append({
		"node": node, "phase": "out", "pos": origin, "dir": dir, "traveled": 0.0, "hits": 0,
		"t": 0.0, "max_life": float(_flying_def.get("max_lifetime", 3.0)),
		"speed": float(_flying_def.get("speed", 30.0)),
		"return_speed": float(_flying_def.get("return_speed", 34.0)),
		"range": rng_range, "damage": float(_flying_def.get("damage", 42.0)),
		"max_targets": int(_flying_def.get("max_targets", 3)),
		"hit_radius": float(_flying_def.get("hit_radius", 1.2)),
		"knockback": float(_flying_def.get("knockback", 7.0)),
		"mat": mat, "light": light, "trail": trail, "glow": glow, "color": col, "hit_set": {},
	})
	flying_sword_launched.emit(dir)
	Game.sfx("swing_heavy", player.global_position)
	return true

# --- input ---------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("sword_art") and not event.is_echo():
		if player == null or not is_instance_valid(player):
			return
		if Game.vitals().dead:
			return
		if CastGuard.blocked(self):
			return
		var pad_event := event is InputEventJoypadButton or event is InputEventJoypadMotion
		if not pad_event and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			return
		launch_flying_sword()

func _physics_process(_delta: float) -> void:
	_apply_footwork()

func _process(delta: float) -> void:
	if _fly_cooldown > 0.0:
		_fly_cooldown = maxf(0.0, _fly_cooldown - delta)
	_update_crescents(delta)
	_update_swords(delta)
	_update_sparks(delta)
	_update_cuts(delta)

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
		_sweep(c.pos, float(c.hit_radius), float(c.damage), float(c.knockback), player.global_position if player else c.pos, c.hit_set, "crescent", -1, c.dir)
		node.global_position = c.pos
		_orient(node, c.dir)
		var k := clampf(float(c.traveled) / maxf(float(c.range), 0.01), 0.0, 1.0)
		var mat: StandardMaterial3D = c.mat
		if mat:
			mat.emission_energy_multiplier = float(c.energy) * (1.0 - k)
		var light: OmniLight3D = c.light
		if light:
			light.light_energy = float(c.lem) * (1.0 - k)
		_update_ground_light(c.glow, c.pos, c.color, 1.0 - k, 1.0)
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
			s.hits += _sweep(s.pos, float(s.hit_radius), float(s.damage), float(s.knockback), player.global_position if player else s.pos, s.hit_set, "flying_sword", int(s.max_targets) - int(s.hits), s.dir)
			node.global_position = s.pos
			_orient(node, s.dir)
			_update_ground_light(s.glow, s.pos, s.color, 1.0, 1.0)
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
				_update_ground_light(s.glow, s.pos, s.color, 1.0, 0.8)
			if float(s.t) >= float(s.max_life) + 1.5:
				done = true
		if done:
			_release_sword(node, s)
			_swords.remove_at(i)
		i -= 1

# --- damage --------------------------------------------------------------------

func _sweep(pos: Vector3, radius: float, damage: float, knockback: float, from: Vector3, hit_set: Dictionary, art: String, limit := -1, swing_dir := Vector3.ZERO) -> int:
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
		_damage(enemy, damage, from, impulse, art, swing_dir)
		hits += 1
	return hits

func _damage(target: Node, amount: float, from: Vector3, impulse: Vector3, art: String, swing_dir := Vector3.ZERO) -> void:
	if not is_instance_valid(target) or not target is Node3D or amount <= 0.0:
		return
	if not target.has_method("take_hit"):
		return
	target.call("take_hit", amount, from, impulse)
	var point: Vector3 = target.global_position + Vector3.UP * 0.8
	sword_hit.emit(target, point, art)
	Game.sfx("hit_flesh", point)
	_impact_fx(point, swing_dir)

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

# --- impact and ground effects (pooled, built once) ---------------------------

func _build_sparks() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.82, 0.48)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.68, 0.28)
	mat.emission_energy_multiplier = 5.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mesh := QuadMesh.new()
	mesh.size = SPARK_QUAD
	mesh.material = mat
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3.UP
	process.spread = SPARK_SPREAD
	process.initial_velocity_min = SPARK_SPEED_MIN
	process.initial_velocity_max = SPARK_SPEED_MAX
	process.gravity = Vector3(0.0, SPARK_GRAVITY, 0.0)
	process.particle_flag_align_y = true
	process.scale_min = 0.8
	process.scale_max = 1.2
	process.scale_curve = _fx_curve_texture([Vector2(0.0, 1.0), Vector2(1.0, 0.0)])
	for i in SPARK_POOL:
		var p := GPUParticles3D.new()
		p.name = "SwordSpark%02d" % i
		p.emitting = false
		p.one_shot = true
		p.explosiveness = 1.0
		p.local_coords = false
		p.amount = SPARK_AMOUNT
		p.lifetime = SPARK_LIFETIME
		p.process_material = process
		p.draw_pass_1 = mesh
		p.visibility_aabb = AABB(Vector3.ONE * -3.0, Vector3.ONE * 6.0)
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_pool_root.add_child(p)
		_sparks.append(p)
		_spark_left.append(0.0)

func _build_cuts() -> void:
	for i in CUT_POOL:
		var d := Decal.new()
		d.name = "CutMark%02d" % i
		d.size = Vector3(CUT_SIZE, CUT_HEIGHT, CUT_SIZE)
		d.texture_albedo = _cut_tex
		d.albedo_mix = 1.0
		d.normal_fade = 0.5
		d.upper_fade = 0.3
		d.lower_fade = 0.3
		d.modulate = Color(1, 1, 1, 0)
		d.visible = false
		_pool_root.add_child(d)
		_cuts.append(d)
		_cut_left.append(0.0)
		_cut_life.append(1.0)
		_cut_alpha.append(1.0)

func _fx_curve_texture(points: Array) -> CurveTexture:
	var curve := Curve.new()
	curve.min_value = 0.0
	curve.max_value = 1.0
	for p in points:
		var point: Vector2 = p
		curve.add_point(point)
	var tex := CurveTexture.new()
	tex.curve = curve
	return tex

func _glow_texture() -> Texture2D:
	var img := Image.create(GLOW_TEX_SIZE, GLOW_TEX_SIZE, false, Image.FORMAT_RGBA8)
	var half := float(GLOW_TEX_SIZE) * 0.5
	for y in GLOW_TEX_SIZE:
		for x in GLOW_TEX_SIZE:
			var u := (float(x) + 0.5 - half) / half
			var v := (float(y) + 0.5 - half) / half
			var r := sqrt(u * u + v * v)
			var a := clampf(1.0 - r, 0.0, 1.0)
			a = a * a
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)

func _cut_texture() -> Texture2D:
	for path in [CUT_TEXTURE, CUT_FALLBACK_TEXTURE]:
		if ResourceLoader.exists(path):
			var res = load(path)
			if res is Texture2D:
				return res as Texture2D
	return _slash_texture()

func _slash_texture() -> Texture2D:
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for y in size:
		for x in size:
			var u := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(size) * 2.0 - 1.0
			var across := absf(u * 0.7 + v * 0.7)
			var along := absf(u * 0.7 - v * 0.7)
			var taper := clampf(1.0 - along, 0.0, 1.0)
			var a := clampf((0.16 * taper - across) / 0.10, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a * 0.9))
	return ImageTexture.create_from_image(img)

func _ground_below(pos: Vector3) -> Dictionary:
	var result := {"pos": Vector3(pos.x, pos.y - ORIGIN_HEIGHT, pos.z), "normal": Vector3.UP}
	if not is_inside_tree():
		return result
	var world := get_world_3d()
	if world == null:
		return result
	_ray.from = pos + Vector3.UP * GROUND_RAY_UP
	_ray.to = pos - Vector3.UP * GROUND_RAY_DOWN
	var exclude: Array[RID] = []
	if player is CollisionObject3D:
		exclude.append((player as CollisionObject3D).get_rid())
	for attempt in 2:
		_ray.exclude = exclude
		var hit := world.direct_space_state.intersect_ray(_ray)
		if hit.is_empty():
			return result
		var collider = hit.get("collider")
		var skip := false
		if collider is Node:
			var cn := collider as Node
			skip = cn.is_in_group("enemy") or cn.is_in_group("player") or cn.is_in_group("pickup")
		if not skip:
			var hp: Vector3 = hit.position
			result.pos = hp
			result.normal = hit.normal
			return result
		if collider is CollisionObject3D:
			exclude.append((collider as CollisionObject3D).get_rid())
		else:
			break
	return result

func _update_ground_light(glow: Decal, pos: Vector3, col: Color, energy_scale: float, alpha_scale: float) -> void:
	if glow == null or not is_instance_valid(glow):
		return
	var ground := _ground_below(pos)
	var up: Vector3 = ground.normal
	if up.length_squared() < 0.0001:
		up = Vector3.UP
	up = up.normalized()
	var ground_pos: Vector3 = ground.pos
	glow.global_transform = Transform3D(Basis.IDENTITY, ground_pos + up * (GLOW_HEIGHT * GLOW_LIFT_FRACTION))
	glow.modulate = Color(col.r, col.g, col.b, GLOW_ALPHA * clampf(alpha_scale, 0.0, 1.0))
	glow.emission_energy = GLOW_ENERGY * clampf(energy_scale, 0.0, 1.0)

func _impact_fx(point: Vector3, swing_dir: Vector3) -> void:
	_spawn_sparks(point)
	_spawn_cut(point, swing_dir)

func _spawn_sparks(point: Vector3) -> void:
	if _sparks.is_empty():
		return
	var index := -1
	for i in _sparks.size():
		if _spark_left[i] <= 0.0:
			index = i
			break
	if index < 0:
		index = _spark_cursor % _sparks.size()
		_spark_cursor = (index + 1) % _sparks.size()
	var p: GPUParticles3D = _sparks[index]
	if not is_instance_valid(p):
		return
	p.global_position = point
	p.restart()
	p.emitting = true
	_spark_left[index] = SPARK_LIFETIME + SPARK_LINGER

func _update_sparks(delta: float) -> void:
	for i in _spark_left.size():
		if _spark_left[i] > 0.0:
			_spark_left[i] = maxf(0.0, _spark_left[i] - delta)
			if _spark_left[i] <= 0.0:
				var p: GPUParticles3D = _sparks[i]
				if is_instance_valid(p):
					p.emitting = false

func _spawn_cut(point: Vector3, swing_dir: Vector3) -> Decal:
	if _cuts.is_empty():
		return null
	var index := -1
	for i in _cuts.size():
		if _cut_left[i] <= 0.0:
			index = i
			break
	if index < 0:
		var oldest := INF
		for i in _cuts.size():
			if _cut_left[i] < oldest:
				oldest = _cut_left[i]
				index = i
	if index < 0:
		return null
	var ground := _ground_below(point)
	var up: Vector3 = ground.normal
	up = up.normalized() if up.length_squared() > 0.0001 else Vector3.UP
	var flat := Vector3(swing_dir.x, 0.0, swing_dir.z)
	if flat.length_squared() < 0.0001:
		flat = Vector3.FORWARD
	# The mark runs across the cut: local X across the travel direction, local Y up (the
	# Decal projection axis).
	var x_axis := flat.normalized().cross(up)
	if x_axis.length_squared() < 0.0001:
		x_axis = Vector3.RIGHT
	x_axis = x_axis.normalized()
	var z_axis := x_axis.cross(up).normalized()
	var basis := Basis(x_axis, up, z_axis).rotated(up, _cut_rng.randf_range(-CUT_JITTER, CUT_JITTER))
	var foot := CUT_SIZE * _cut_rng.randf_range(0.9, 1.15)
	var ground_pos: Vector3 = ground.pos
	var d: Decal = _cuts[index]
	if not is_instance_valid(d):
		return null
	d.size = Vector3(foot, CUT_HEIGHT, foot)
	d.texture_albedo = _cut_tex
	d.modulate = Color(1, 1, 1, CUT_ALPHA)
	d.global_transform = Transform3D(basis, ground_pos + up * (CUT_HEIGHT * CUT_LIFT_FRACTION))
	d.visible = true
	_cut_left[index] = CUT_LIFETIME
	_cut_life[index] = CUT_LIFETIME
	_cut_alpha[index] = CUT_ALPHA
	return d

func _update_cuts(delta: float) -> void:
	for i in _cut_left.size():
		if _cut_left[i] <= 0.0:
			continue
		_cut_left[i] = maxf(0.0, _cut_left[i] - delta)
		var d: Decal = _cuts[i]
		if not is_instance_valid(d):
			continue
		if _cut_left[i] <= 0.0:
			d.visible = false
			d.modulate = Color(1, 1, 1, 0)
		else:
			var fade := clampf(_cut_left[i] / maxf(CUT_FADE, 0.01), 0.0, 1.0)
			d.modulate = Color(1, 1, 1, _cut_alpha[i] * fade)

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
	var glow := _make_ground_glow(n)
	n.set_meta("mat", mi.material_override)
	n.set_meta("light", light)
	n.set_meta("glow", glow)
	return n

func _make_ground_glow(parent: Node3D) -> Decal:
	var d := Decal.new()
	d.name = "GroundLight"
	d.top_level = true
	d.size = Vector3(GLOW_SIZE, GLOW_HEIGHT, GLOW_SIZE)
	d.texture_albedo = _glow_tex
	d.texture_emission = _glow_tex
	d.albedo_mix = GLOW_ALBEDO_MIX
	d.emission_energy = GLOW_ENERGY
	d.modulate = Color(1, 1, 1, GLOW_ALPHA)
	d.visible = true
	parent.add_child(d)
	return d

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
	var glow := _make_ground_glow(n)
	n.set_meta("mat", mi.material_override)
	n.set_meta("trail", trail)
	n.set_meta("light", light)
	n.set_meta("glow", glow)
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
	_sparks.clear()
	_cuts.clear()
	if _pool_root != null and is_instance_valid(_pool_root):
		_pool_root.queue_free()