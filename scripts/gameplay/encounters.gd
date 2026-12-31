class_name Encounters
extends Node3D
## Authored encounters from data/encounters.json: guardian waystations with sealed spirit
## chests, earth-trap ambushes, mountain patrols, a cursed shrine and respawn spirit
## beacons. Spawned by Encounters.spawn(world) as World/Encounters; all timers tick from
## one 5 Hz loop here. Every encounter member, waypoint and cache stays at least
## SAFE_START_RADIUS from the start point and nothing here engages before the player moves.

const DATA_PATH := "res://data/encounters.json"
const TICK := 0.2
const PATROL_STEP := 4.0
const RISE_TIME := 0.4
const RELAY_REACH := 2.4
const SAFE_START_RADIUS := 40.0
const FIGHTING := ["alert", "chase", "attack", "windup", "recover", "flee"]
const TOAST_CACHE_OPENED := "Sealed chest opened"
const TOAST_BEACON_LIT := "Spirit beacon lit — you'll return here"
const BANNER_CAMP_CLEARED := "GUARDIANS DEFEATED"
const BANNER_DREAD_SITE := "CURSED SITE"
const BANNER_DREAD_CLEARED := "SITE PURIFIED"

static var _has_make_enemy_cache := -1

var world: Node3D
var terrain: Terrain3D
var player: CharacterBody3D
var enemies_root: Node3D
var nav: EnemyNavigation
var rects: Array[Rect2] = []

var data: Dictionary = {}
var rings: Array = []
var defs: Dictionary = {}
var records: Dictionary = {}
var caches: Dictionary = {}
var relays: Dictionary = {}
var ambushes: Array = []
var patrols: Array = []

var opened_caches: Array[String] = []
var rewired_relays: Array[String] = []
var current_relay_id := ""

var _built := false
var _clock := 0.0
var _patrol_clock := 0.0
var _has_rising := false
var _rng := RandomNumberGenerator.new()
var _prompt: Label
var _prompt_layer: CanvasLayer
var _pending_sidecar: Dictionary = {}
var _has_pending_sidecar := false
var _start_point := Vector2.ZERO
var _player_moved := false

static func spawn(target_world: Node3D) -> Node3D:
	if target_world == null:
		return null
	var existing := target_world.get_node_or_null("Encounters")
	if existing is Encounters:
		return existing
	var root := Encounters.new()
	root.name = "Encounters"
	target_world.add_child(root)
	root._begin(target_world)
	return root

func _begin(target_world: Node3D) -> void:
	world = target_world
	_rng.seed = 90210
	var gs := Game.state()
	if gs:
		if gs.has_signal("saved") and not gs.is_connected("saved", _on_saved):
			gs.connect("saved", _on_saved)
		if gs.has_signal("loaded") and not gs.is_connected("loaded", _on_loaded):
			gs.connect("loaded", _on_loaded)
	_wait_for_world()

func _wait_for_world() -> void:
	while is_inside_tree() and is_instance_valid(world) and world.get_node_or_null("Enemies/Navigation") == null:
		await get_tree().physics_frame
	if not is_inside_tree() or not is_instance_valid(world):
		return
	_build(world)
	if _has_pending_sidecar:
		_has_pending_sidecar = false
		var pending := _pending_sidecar
		_pending_sidecar = {}
		_restore(pending)

func _build(target_world: Node3D) -> void:
	if _built:
		return
	data = _read_json(DATA_PATH)
	if data.is_empty():
		push_warning("Encounters: cannot read %s" % DATA_PATH)
		return
	rings = data.get("rings", [])
	terrain = target_world.get_node_or_null("Terrain") as Terrain3D
	player = target_world.get_node_or_null("Player") as CharacterBody3D
	enemies_root = target_world.get_node_or_null("Enemies") as Node3D
	nav = enemies_root.get_node_or_null("Navigation") as EnemyNavigation if enemies_root else null
	var raw_rects: Variant = target_world.get("ruin_rects")
	if raw_rects is Array:
		for r in raw_rects:
			if r is Rect2:
				rects.append(r)
	defs.clear()
	for d in Spawner.definitions():
		if d is Dictionary and d.get("id") is String:
			defs[str(d.id)] = d
	_make_prompt()
	var start := Vector2.ZERO
	if player and is_instance_valid(player):
		start = Vector2(player.global_position.x, player.global_position.z)
	_start_point = start
	_player_moved = false
	for enc in data.get("encounters", []):
		if not enc is Dictionary:
			continue
		match str(enc.get("kind", "")):
			"camp":
				_spawn_camp(enc, start, "camp")
			"dread":
				_spawn_camp(enc, start, "dread")
			"ambush":
				_spawn_ambush(enc, start)
			"patrol":
				_spawn_patrol(enc, start)
			"relay":
				_spawn_relay(enc)
	_built = true

# --- placement -------------------------------------------------------------------

func _ring_index(p: Vector2) -> int:
	var d := p.length()
	for i in rings.size():
		var ring: Dictionary = rings[i]
		if d <= float(ring.get("max_dist", 999.0)):
			return i
	return rings.size() - 1

func _ring_danger(p: Vector2) -> int:
	var i := _ring_index(p)
	if i < 0 or i >= rings.size():
		return 0
	return int((rings[i] as Dictionary).get("danger", 0))

func _base_point(enc: Dictionary) -> Vector2:
	if enc.has("at"):
		var at: Array = enc.at
		return Vector2(float(at[0]), float(at[1]))
	var anchor := str(enc.get("anchor", ""))
	var node := world.get_node_or_null("Ruins/" + anchor) as Node3D
	var origin := Vector2.ZERO
	if node:
		origin = Vector2(node.global_position.x, node.global_position.z)
	var offset: Array = enc.get("offset", [0, 0])
	return origin + Vector2(float(offset[0]), float(offset[1]))

## A new-player encounter may ask for a nearer `safe_dist` (>= 0) so the first weak pack
## stands just beyond the terrace; every other encounter keeps SAFE_START_RADIUS.
func _safe_dist(enc: Dictionary) -> float:
	return clampf(float(enc.get("safe_dist", SAFE_START_RADIUS)), 0.0, SAFE_START_RADIUS)

func _resolve_point(enc: Dictionary, start: Vector2) -> Vector2:
	var base := _base_point(enc)
	var danger := int(enc.get("danger", 0))
	return _free_spot(base, start, danger, _safe_dist(enc))

func _free_spot(base: Vector2, start: Vector2, min_danger: int, safe_dist := SAFE_START_RADIUS) -> Vector2:
	if _spot_ok(base, start, min_danger, safe_dist):
		return base
	var center := base
	if base.distance_to(start) < safe_dist + 0.5:
		var dir := base - start
		dir = dir.normalized() if dir.length() > 0.05 else Vector2.RIGHT
		center = start + dir * (safe_dist + 0.5)
		if _spot_ok(center, start, min_danger, safe_dist):
			return center
	for step in range(1, 41):
		var radius := float(step) * 0.5
		var phase := float(step) * 0.7
		for k in 8:
			var angle := phase + TAU * float(k) / 8.0
			var c := center + Vector2(cos(angle), sin(angle)) * radius
			if _spot_ok(c, start, min_danger, safe_dist):
				return c
	return center

func _spot_ok(p: Vector2, start: Vector2, min_danger: int, safe_dist := SAFE_START_RADIUS) -> bool:
	if p.distance_to(start) < safe_dist:
		return false
	if safe_dist >= SAFE_START_RADIUS:
		if not Spawner.valid_location(p, rects, start):
			return false
	else:
		if absf(p.x) > 57.5 or absf(p.y) > 57.5:
			return false
		for r in rects:
			if r.grow(1.0).has_point(p):
				return false
		for kind in Dressing.spots:
			for prop: Vector2 in Dressing.spots[kind]:
				if p.distance_to(prop) < (3.4 if kind == "car" else 2.2):
					return false
	if min_danger > 0 and _ring_danger(p) < min_danger:
		return false
	return true

func _relay_free_spot(base: Vector2) -> Vector2:
	var ring := _ring_index(base)
	var near_start := base.distance_to(Vector2.ZERO) <= 12.0
	if _relay_ok(base, ring, near_start):
		return base
	for step in range(1, 17):
		var radius := step * 0.5
		var phase := step * 0.7
		for k in 8:
			var angle := phase + TAU * float(k) / 8.0
			var c := base + Vector2(cos(angle), sin(angle)) * radius
			if _relay_ok(c, ring, near_start):
				return c
	return base

func _relay_ok(p: Vector2, ring: int, near_start: bool) -> bool:
	if absf(p.x) > 57.5 or absf(p.y) > 57.5:
		return false
	if near_start and p.distance_to(Vector2.ZERO) > 12.0:
		return false
	if _ring_index(p) != ring:
		return false
	for r in rects:
		if r.grow(0.8).has_point(p):
			return false
	for kind in Dressing.spots:
		for prop: Vector2 in Dressing.spots[kind]:
			if p.distance_to(prop) < (3.4 if kind == "car" else 2.2):
				return false
	return true

func _ground(p: Vector2) -> Vector3:
	var at := Vector3(p.x, 0.0, p.y)
	if terrain and terrain.data:
		at.y = terrain.data.get_height(at) + 0.05
	return at

func _member_point(center: Vector2, index: int, start: Vector2, danger: int, safe_dist := SAFE_START_RADIUS) -> Vector2:
	var angle := float(index) * 2.39996 + float(hash(str(center)) % 628) / 100.0
	var radius := 1.8 + 0.5 * float(index % 2)
	return _free_spot(center + Vector2(cos(angle), sin(angle)) * radius, start, danger, safe_dist)

# --- spawning --------------------------------------------------------------------

func _is_killed(uid: String) -> bool:
	var gs := Game.state()
	if gs == null:
		return false
	var killed_v: Variant = gs.get("killed")
	return killed_v is Array and uid in killed_v

func _has_make_enemy() -> bool:
	if _has_make_enemy_cache < 0:
		var found := false
		var script: Script = preload("res://scripts/enemies/spawner.gd")
		for m in script.get_script_method_list():
			if str(m.get("name", "")) == "make_enemy":
				found = true
				break
		_has_make_enemy_cache = 1 if found else 0
	return _has_make_enemy_cache == 1

func _force_elite(def: Dictionary, uid: String) -> Dictionary:
	for salt in 20:
		var rolled := EliteAffixes.roll(def, "%s|elite%d" % [uid, salt])
		if rolled.has("elite"):
			return rolled
	return def.duplicate(true)

func _spawn_enemy(def: Dictionary, uid: String, at: Vector3, forced_elite: bool) -> WastelandEnemy:
	if forced_elite:
		var chosen := _force_elite(def, uid)
		var enemy := preload("res://scripts/enemies/enemy.gd").new() as WastelandEnemy
		enemy.configure(chosen, uid, player, nav)
		enemies_root.add_child(enemy)
		enemy.global_position = at
		enemy.home = at
		return enemy
	if _has_make_enemy():
		var spawner_script: Script = preload("res://scripts/enemies/spawner.gd")
		var made := spawner_script.call("make_enemy", def, uid, at, world) as WastelandEnemy
		if made != null:
			made.global_position = at
			made.home = at
			return made
	var rolled := EliteAffixes.roll(def, uid)
	var enemy := preload("res://scripts/enemies/enemy.gd").new() as WastelandEnemy
	enemy.configure(rolled, uid, player, nav)
	enemies_root.add_child(enemy)
	enemy.global_position = at
	enemy.home = at
	return enemy

func _spawn_members(enc: Dictionary, center: Vector3, start: Vector2, hidden := false) -> Array:
	var id := str(enc.get("id", ""))
	var danger := int(enc.get("danger", 0))
	var out: Array = []
	var index := 0
	var center2 := Vector2(center.x, center.z)
	for member in enc.get("members", []):
		if not member is Dictionary:
			continue
		var def: Dictionary = defs.get(str(member.get("enemy", "")), {})
		var count := int(member.get("count", 1))
		var forced := bool(member.get("elite", false))
		for k in count:
			var uid := "%s#%d" % [id, index]
			index += 1
			if def.is_empty() or _is_killed(uid):
				continue
			var p2 := _member_point(center2, index, start, danger, _safe_dist(enc))
			var at := _ground(p2)
			if hidden:
				at.y -= 1.5
			var e := _spawn_enemy(def, uid, at, forced)
			if e == null:
				continue
			if hidden:
				e.process_mode = Node.PROCESS_MODE_DISABLED
				e.visible = false
			out.append(e)
	return out

func _spawn_camp(enc: Dictionary, start: Vector2, kind: String) -> void:
	var id := str(enc.get("id", ""))
	var danger := int(enc.get("danger", 0))
	var center2 := _resolve_point(enc, start)
	var center := _ground(center2)
	var cache_def: Dictionary = enc.get("cache", {"tier": 1, "rolls": 3})
	var cache_offset := Vector2(2.0, 1.2).rotated(float(hash(id) % 628) / 100.0)
	var cache2 := _free_spot(center2 + cache_offset, start, danger, _safe_dist(enc))
	var cache := SalvageCache.new()
	cache.cache_id = id
	cache.tier = int(cache_def.get("tier", 1))
	cache.rolls = int(cache_def.get("rolls", 3))
	add_child(cache)
	cache.global_position = _ground(cache2)
	cache.rotation.y = float(hash(id + ":yaw") % 628) / 100.0
	cache.opened.connect(_on_cache_opened)
	caches[id] = cache
	var enemies := _spawn_members(enc, center, start)
	var rec := {
		"id": id,
		"kind": kind,
		"name": str(enc.get("name", id)),
		"danger": danger,
		"center": center,
		"enemies": enemies,
		"alive": enemies.size(),
		"cache": cache,
		"xp_bonus": int(enc.get("xp_bonus", 0)),
		"cleared": false,
		"warned": false,
	}
	records[id] = rec
	for e in enemies:
		if is_instance_valid(e) and e is Node:
			(e as Node).connect("died", _on_member_died.bind(id))
	if enemies.is_empty():
		rec.cleared = true
		cache.unlock(false)

func _spawn_ambush(enc: Dictionary, start: Vector2) -> void:
	var id := str(enc.get("id", ""))
	var center2 := _resolve_point(enc, start)
	var center := _ground(center2)
	var enemies := _spawn_members(enc, center, start, true)
	var from_ys: Array = []
	var to_ys: Array = []
	for e in enemies:
		if not is_instance_valid(e):
			continue
		var enemy := e as Node3D
		if enemy == null:
			continue
		var ground := _ground(Vector2(enemy.global_position.x, enemy.global_position.z))
		from_ys.append(ground.y - 1.5)
		to_ys.append(ground.y)
		enemy.global_position = Vector3(enemy.global_position.x, ground.y - 1.5, enemy.global_position.z)
	var particles := _make_tell_particles()
	add_child(particles)
	particles.global_position = center + Vector3.UP * 0.05
	var rec := {
		"id": id,
		"kind": "ambush",
		"center": center,
		"radius": float(enc.get("trigger_radius", 6.0)),
		"enemies": enemies,
		"triggered": enemies.is_empty(),
		"rising": false,
		"rise_t": 0.0,
		"from_ys": from_ys,
		"to_ys": to_ys,
		"tell_t": _rng.randf_range(1.2, 2.4),
		"particles": particles,
	}
	ambushes.append(rec)
	records[id] = rec

func _spawn_patrol(enc: Dictionary, start: Vector2) -> void:
	var id := str(enc.get("id", ""))
	var danger := int(enc.get("danger", 0))
	var route: Array = []
	for wp in enc.get("route", []):
		var base := Vector2(float(wp[0]), float(wp[1]))
		route.append(_ground(_free_spot(base, start, danger, _safe_dist(enc))))
	if route.is_empty():
		return
	var first: Vector3 = route[0]
	var enemies := _spawn_members(enc, first, start)
	for e in enemies:
		if is_instance_valid(e):
			var en := e as Node3D
			if en:
				en.set("home", first)
	var rec := {
		"id": id,
		"kind": "patrol",
		"route": route,
		"index": 0,
		"enemies": enemies,
	}
	patrols.append(rec)
	records[id] = rec

func _spawn_relay(enc: Dictionary) -> void:
	var id := str(enc.get("id", ""))
	var base := _base_point(enc)
	var p2 := _relay_free_spot(base)
	var relay := RelayMast.new()
	relay.relay_id = id
	relay.display_name = str(enc.get("name", id))
	relay.xp_bonus = int(enc.get("xp_bonus", 0))
	add_child(relay)
	relay.global_position = _ground(p2)
	relay.rotation.y = float(hash(id) % 628) / 100.0
	relays[id] = relay
	records[id] = {"id": id, "kind": "relay", "relay": relay}

func _make_tell_particles() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "SandTell"
	p.amount = 10
	p.lifetime = 1.2
	p.one_shot = true
	p.explosiveness = 0.5
	p.emitting = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-2, -1, -2), Vector3(4, 3, 4))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.35
	pm.direction = Vector3.UP
	pm.spread = 30.0
	pm.initial_velocity_min = 0.2
	pm.initial_velocity_max = 0.8
	pm.gravity = Vector3(0, 0.35, 0)
	pm.scale_min = 0.6
	pm.scale_max = 1.2
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.14, 0.14)
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(0.78, 0.68, 0.52, 0.65)
	quad.material = mat
	p.draw_pass_1 = quad
	return p

# --- runtime ---------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not _built:
		return
	if _has_rising:
		var still := false
		for rec in ambushes:
			if not rec.rising:
				continue
			rec.rise_t = float(rec.rise_t) + delta
			var t := clampf(float(rec.rise_t) / RISE_TIME, 0.0, 1.0)
			var enemies: Array = rec.enemies
			var from_ys: Array = rec.from_ys
			var to_ys: Array = rec.to_ys
			for i in enemies.size():
				var raw: Variant = enemies[i]
				if not is_instance_valid(raw):
					continue
				var e := raw as Node3D
				if e != null:
					var gp := e.global_position
					gp.y = lerpf(float(from_ys[i]), float(to_ys[i]), t)
					e.global_position = gp
			if t >= 1.0:
				_finish_rise(rec)
			else:
				still = true
		_has_rising = still
	_clock += delta
	if _clock >= TICK:
		_clock -= TICK
		_tick()

func _tick() -> void:
	if player == null or not is_instance_valid(player):
		return
	var ppos := player.global_position
	if not _player_moved:
		if Vector2(ppos.x - _start_point.x, ppos.z - _start_point.y).length() > 1.0:
			_player_moved = true
		else:
			_update_prompt()
			return
	for rec in ambushes:
		if bool(rec.triggered):
			continue
		var c: Vector3 = rec.center
		var d := Vector2(ppos.x - c.x, ppos.z - c.z).length()
		if d <= float(rec.radius):
			_trigger_ambush(rec)
		else:
			rec.tell_t = float(rec.tell_t) - TICK
			if float(rec.tell_t) <= 0.0:
				rec.tell_t = _rng.randf_range(2.0, 3.0)
				var pv: Variant = rec.particles
				if is_instance_valid(pv):
					var particles := pv as GPUParticles3D
					if particles:
						particles.restart()
	_patrol_clock += TICK
	if _patrol_clock >= PATROL_STEP:
		_patrol_clock -= PATROL_STEP
		for rec in patrols:
			_step_patrol(rec)
	for id in records:
		var rec: Dictionary = records[id]
		if str(rec.kind) == "dread" and not bool(rec.warned):
			var c: Vector3 = rec.center
			if Vector2(ppos.x - c.x, ppos.z - c.z).length() <= 25.0:
				rec.warned = true
				_banner(BANNER_DREAD_SITE, str(rec.name))
	_update_prompt()

func _trigger_ambush(rec: Dictionary) -> void:
	rec.triggered = true
	rec.rising = true
	rec.rise_t = 0.0
	_has_rising = true
	var pv: Variant = rec.particles
	if is_instance_valid(pv):
		var particles := pv as GPUParticles3D
		if particles:
			particles.amount = 28
			particles.restart()
	for e in rec.enemies:
		if is_instance_valid(e):
			var en := e as Node3D
			if en:
				en.visible = true

func _finish_rise(rec: Dictionary) -> void:
	rec.rising = false
	var enemies: Array = rec.enemies
	var to_ys: Array = rec.to_ys
	for i in enemies.size():
		var raw: Variant = enemies[i]
		if not is_instance_valid(raw):
			continue
		var e := raw as WastelandEnemy
		if e == null:
			continue
		var gp := e.global_position
		gp.y = float(to_ys[i])
		e.global_position = gp
		e.velocity = Vector3.ZERO
		e.process_mode = Node.PROCESS_MODE_INHERIT
		if e.state != "dead":
			e.transition("alert")

func _step_patrol(rec: Dictionary) -> void:
	var living: Array = []
	for e in rec.enemies:
		if is_instance_valid(e) and float(e.get("health")) > 0.0 and str(e.get("state")) != "dead":
			living.append(e)
	if living.is_empty():
		return
	var route: Array = rec.route
	var index := int(rec.index)
	var wp: Vector3 = route[index]
	for e in living:
		var pos: Vector3 = (e as Node3D).global_position
		if Vector2(pos.x - wp.x, pos.z - wp.z).length() > 3.0:
			return
	index = (index + 1) % route.size()
	rec.index = index
	var next: Vector3 = route[index]
	for e in living:
		if not str(e.get("state")) in FIGHTING:
			e.set("home", next)

func _on_cache_opened(cache: SalvageCache) -> void:
	if cache and not cache.cache_id in opened_caches:
		opened_caches.append(cache.cache_id)

func _on_member_died(_enemy: Node, rec_id: String) -> void:
	var rec: Dictionary = records.get(rec_id, {})
	if rec.is_empty():
		return
	rec.alive = maxi(0, int(rec.alive) - 1)
	if int(rec.alive) > 0 or bool(rec.cleared):
		return
	rec.cleared = true
	var cache_v: Variant = rec.get("cache")
	var cache: SalvageCache = cache_v as SalvageCache if is_instance_valid(cache_v) else null
	if cache and not cache.is_open:
		cache.unlock(true)
	var kind := str(rec.kind)
	_banner(BANNER_DREAD_CLEARED if kind == "dread" else BANNER_CAMP_CLEARED, str(rec.name))
	var at: Vector3 = cache.global_position if cache else rec.center
	_add_xp(int(rec.get("xp_bonus", 0)), kind, at)

# --- interaction -----------------------------------------------------------------

func _make_prompt() -> void:
	var layer := CanvasLayer.new()
	layer.name = "EncounterPrompt"
	layer.layer = 5
	layer.visible = false
	add_child(layer)
	_prompt_layer = layer
	var root := UiRoot.on(layer)
	_prompt = Label.new()
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.anchor_left = 0.0
	_prompt.anchor_right = 1.0
	_prompt.anchor_top = 0.62
	_prompt.anchor_bottom = 0.62
	_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt.add_theme_font_size_override("font_size", 17)
	_prompt.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	_prompt.add_theme_constant_override("shadow_offset_y", 2)
	root.add_child(_prompt)

func _interactor() -> Node:
	if player and is_instance_valid(player):
		return player.get_node_or_null("Interactor")
	return null

func _nearest_interactable() -> Node3D:
	if player == null or not is_instance_valid(player) or Game.vitals().dead:
		return null
	var best: Node3D = null
	var best_d := RELAY_REACH
	var ppos := player.global_position
	for cache in caches.values():
		if not is_instance_valid(cache):
			continue
		var cache_node := cache as Node3D
		if cache_node == null:
			continue
		var cp: Vector3 = cache_node.global_position
		var d := Vector2(cp.x - ppos.x, cp.z - ppos.z).length()
		if d < best_d:
			best_d = d
			best = cache_node
	for relay in relays.values():
		if not is_instance_valid(relay) or bool(relay.get("current")):
			continue
		var relay_node := relay as Node3D
		if relay_node == null:
			continue
		var rp: Vector3 = relay_node.global_position
		var d := Vector2(rp.x - ppos.x, rp.z - ppos.z).length()
		if d < best_d:
			best_d = d
			best = relay_node
	return best

func _update_prompt() -> void:
	if _prompt == null:
		return
	var allowed := not Gameplay.cinematic_active(self)
	if _prompt_layer != null and is_instance_valid(_prompt_layer):
		_prompt_layer.visible = allowed
	if not allowed:
		if _prompt.text != "":
			_prompt.text = ""
		return
	var it := _nearest_interactable()
	var hands := _interactor()
	var pickup_target: Variant = hands.get("target") if hands else null
	if it == null or pickup_target != null:
		if _prompt.text != "":
			_prompt.text = ""
		return
	var text := ""
	if it.has_method("prompt"):
		text = str(it.call("prompt"))
	if _prompt.text != text:
		_prompt.text = text

func _unhandled_input(event: InputEvent) -> void:
	if not _built or event.is_echo():
		return
	if not event.is_action_pressed("interact"):
		return
	if Gameplay.cinematic_active(self):
		return
	if player == null or not is_instance_valid(player) or Game.vitals().dead:
		return
	var hands := _interactor()
	if hands and hands.get("target") != null:
		return
	var it := _nearest_interactable()
	if it == null:
		return
	if it is SalvageCache:
		var cache := it as SalvageCache
		if cache.is_interactable() and cache.open(world, terrain):
			_toast(TOAST_CACHE_OPENED)
			_reach(cache.global_position + Vector3.UP * 0.5)
			get_viewport().set_input_as_handled()
	elif it is RelayMast:
		_rewire_relay(it as RelayMast)
		get_viewport().set_input_as_handled()

func _rewire_relay(relay: RelayMast) -> void:
	var first := not relay.relay_id in rewired_relays
	if first:
		rewired_relays.append(relay.relay_id)
		var v := Game.vitals()
		v.health = minf(100.0, v.health + 15.0)
		v.changed.emit()
		_add_xp(relay.xp_bonus, "relay", relay.global_position)
	if current_relay_id != "" and current_relay_id != relay.relay_id and relays.has(current_relay_id):
		var prev_v: Variant = relays[current_relay_id]
		if is_instance_valid(prev_v):
			var prev := prev_v as RelayMast
			if prev:
				prev.set_lit(true, false)
	current_relay_id = relay.relay_id
	relay.set_lit(true, true)
	_set_respawn(relay, NAN)
	_toast(TOAST_BEACON_LIT)
	_reach(relay.global_position + Vector3.UP * 1.5)
	Game.sfx("ui_click")

func _set_respawn(relay: RelayMast, yaw: float = NAN) -> void:
	var gs := Game.state()
	if gs == null or relay == null or not is_instance_valid(relay):
		return
	gs.set("start_position", relay.global_position)
	var use_yaw := yaw
	if is_nan(use_yaw):
		var rig: Node = player.get_node_or_null("CameraRig") if player and is_instance_valid(player) else null
		use_yaw = float(rig.get("yaw")) if rig else 0.0
	gs.set("start_yaw", use_yaw)

func _reach(point: Vector3) -> void:
	if player and is_instance_valid(player) and player.has_method("reach_for"):
		player.call("reach_for", point, 0.3)

# --- feedback / progression hooks (duck typed) -----------------------------------

func _banner(top: String, main_text: String) -> void:
	if not is_inside_tree():
		return
	var hud := get_tree().get_first_node_in_group("hud")
	if hud and hud.has_method("banner_line"):
		hud.call("banner_line", top, main_text)

func _toast(text: String) -> void:
	var hands := _interactor()
	if hands and hands.has_method("show_toast"):
		hands.call("show_toast", text)

func _call_prog(method: String, amount: int, tag: String, at: Vector3) -> bool:
	if not is_inside_tree():
		return false
	var prog := get_node_or_null("/root/Progression")
	if prog == null or not prog.has_method(method):
		return false
	for m in prog.get_method_list():
		if str(m.get("name", "")) != method:
			continue
		var args: Variant = m.get("args")
		var argc: int = (args as Array).size() if args is Array else 0
		if argc >= 3:
			prog.call(method, amount, tag, at)
		elif argc == 2:
			prog.call(method, amount, tag)
		elif argc == 1:
			prog.call(method, amount)
		else:
			prog.call(method)
		return true
	return false

func _add_xp(amount: int, tag: String, at: Vector3) -> void:
	_call_prog("add_xp", amount, tag, at)

# --- save sidecar -----------------------------------------------------------------

func _sidecar_path(slot: String) -> String:
	var gs := Game.state()
	if gs == null or not gs.has_method("save_path"):
		return ""
	return str(gs.call("save_path", slot)).get_basename() + ".encounters.json"

func _on_saved(slot: String) -> void:
	var path := _sidecar_path(slot)
	if path == "":
		return
	_write_json(path, {
		"opened_caches": opened_caches.duplicate(),
		"relays": rewired_relays.duplicate(),
		"current_relay": current_relay_id,
	})

func _on_loaded(slot: String) -> void:
	var path := _sidecar_path(slot)
	var saved := _read_json(path) if path != "" else {}
	if not _built:
		_pending_sidecar = saved
		_has_pending_sidecar = true
		return
	_restore(saved)

func _restore(saved: Dictionary) -> void:
	if saved.is_empty():
		return
	var opened: Variant = saved.get("opened_caches", [])
	if opened is Array:
		for id in opened:
			var sid := str(id)
			if not sid in opened_caches:
				opened_caches.append(sid)
			if caches.has(sid):
				var cache_v: Variant = caches[sid]
				if is_instance_valid(cache_v):
					var cache := cache_v as SalvageCache
					if cache:
						cache.mark_open_empty()
	current_relay_id = str(saved.get("current_relay", ""))
	var lit: Variant = saved.get("relays", [])
	if lit is Array:
		for id in lit:
			var rid := str(id)
			if not rid in rewired_relays:
				rewired_relays.append(rid)
			if relays.has(rid):
				var relay_v: Variant = relays[rid]
				if is_instance_valid(relay_v):
					var relay := relay_v as RelayMast
					if relay:
						relay.set_lit(true, rid == current_relay_id)
	if current_relay_id != "" and relays.has(current_relay_id):
		var cur_v: Variant = relays[current_relay_id]
		if is_instance_valid(cur_v):
			var cur := cur_v as RelayMast
			if cur:
				if not cur.relay_id in rewired_relays:
					rewired_relays.append(cur.relay_id)
				cur.set_lit(true, true)
				_set_respawn(cur, cur.rotation.y + PI)

func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}

func _write_json(path: String, value: Variant) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(value, "\t"))
	f.close()
	return true
