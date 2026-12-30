class_name Breakthrough
extends Node3D
## Realm breakthrough done in the world: hold meditate while safe to gather, then survive
## a tribulation of telegraphed lightning strikes around the player. Dodging (the player's
## i-frames, `player.invulnerable`) or stepping out of the mark avoids a strike. A hit
## interrupts, costs a little cultivation and starts a short retry cooldown.

const COLOR_ELECTRIC := Color(0.8, 0.93, 1.0, 1.0)
const COLOR_ELECTRIC_RGB := Color(0.55, 0.82, 1.0)

var progression: Node
var world: Node3D
var player: Node3D
var rng := RandomNumberGenerator.new()
## "idle" | "meditating" | "tribulation" | "cooldown"
var phase := "idle"
var channel_t := 0.0
var strikes_total := 0
var strikes_resolved := 0
var strikes_left: Array = []
var cooldown_left := 0.0

var _spawned := 0
var _strike_timer := 0.0
var _strike_dur := 1.0
var _interval := 0.8
var _meditating_applied := false

func setup(prog: Node, w: Node3D) -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	progression = prog
	world = w
	player = w.get_node_or_null("Player") as Node3D
	rng.randomize()

func _exit_tree() -> void:
	_set_player_meditating(false)
	_clear_strikes()

func _tuning() -> Dictionary:
	if progression == null or not is_instance_valid(progression):
		return {}
	var t: Variant = progression.call("breakthrough_tuning")
	return t if t is Dictionary else {}

func _ready_break() -> bool:
	if progression == null or not is_instance_valid(progression):
		return false
	return bool(progression.call("ready_to_break"))

func _still_safe() -> bool:
	if not is_instance_valid(player) or not is_instance_valid(world):
		return false
	var v := Game.vitals()
	if v == null or v.dead:
		return false
	if player.has_method("is_on_floor") and not bool(player.call("is_on_floor")):
		return false
	var st := str(player.get("state"))
	if st in ["ragdoll", "climb", "attack", "dodge"]:
		return false
	var jp: Variant = player.get("jump_pending")
	if jp is bool and bool(jp):
		return false
	if progression == null or not is_instance_valid(progression):
		return false
	var t := _tuning()
	var since := float(progression.call("seconds_since_hurt"))
	if since < float(t.get("safe_seconds_after_hurt", 4.0)):
		return false
	var radius := float(t.get("safe_radius", 12.0))
	var pp := player.global_position
	for e in get_tree().get_nodes_in_group("enemy"):
		if not is_instance_valid(e) or not (e is Node3D):
			continue
		var hp: Variant = e.get("health")
		if hp != null and float(hp) <= 0.0:
			continue
		var pos: Vector3 = (e as Node3D).global_position
		if Vector2(pos.x - pp.x, pos.z - pp.z).length() <= radius:
			return false
	return true

func _meditate_held() -> bool:
	if not InputMap.has_action("meditate"):
		return false
	return Input.is_action_pressed("meditate")

func _moving() -> bool:
	if not InputMap.has_action("move_forward") or not InputMap.has_action("move_left"):
		return false
	return Input.get_vector("move_left", "move_right", "move_forward", "move_back").length() > 0.1

func _still_meditating() -> bool:
	if not is_instance_valid(player):
		return false
	var flag: Variant = player.get("meditating")
	if flag is bool:
		return bool(flag)
	return str(player.get("state")) in ["meditate", "idle"]

func _physics_process(delta: float) -> void:
	if progression == null or not is_instance_valid(progression):
		return
	if not is_instance_valid(world) or not is_instance_valid(player):
		return
	if cooldown_left > 0.0:
		cooldown_left = maxf(0.0, cooldown_left - delta)
	match phase:
		"idle":
			if cooldown_left <= 0.0 and _ready_break() and _meditate_held() and not _moving() and _still_safe():
				_begin_channel()
		"meditating":
			if not _meditate_held() or _moving() or not _still_meditating() or not _still_safe() or not _ready_break():
				cancel()
				return
			channel_t += delta
			var t := _tuning()
			if channel_t >= float(t.get("meditate_seconds", 1.6)):
				_begin_tribulation()
		"tribulation":
			_tribulation_step(delta)
		"cooldown":
			if cooldown_left <= 0.0:
				phase = "idle"

func _begin_channel() -> void:
	phase = "meditating"
	channel_t = 0.0
	_game_sfx("ui_open")
	_set_player_meditating(true)

func _begin_tribulation() -> void:
	var t := _tuning()
	var info: Variant = progression.call("realm_info")
	var realm_i := 0
	if info is Dictionary:
		realm_i = maxi(0, int((info as Dictionary).get("realm_index", 0)))
	var decay := float(t.get("speed_decay", 0.9))
	strikes_total = maxi(1, int(t.get("strikes_base", 3)) + realm_i * int(t.get("strikes_per_realm", 1)))
	_strike_dur = maxf(float(t.get("telegraph_min", 0.55)), float(t.get("telegraph_seconds", 1.25)) * pow(decay, float(realm_i)))
	_interval = maxf(float(t.get("strike_interval_min", 0.35)), float(t.get("strike_interval", 0.85)) * pow(decay, float(realm_i)))
	_spawned = 0
	strikes_resolved = 0
	strikes_left.clear()
	_strike_timer = 0.0
	phase = "tribulation"
	_set_player_meditating(false)
	progression.emit_signal("breakthrough_started")

func _tribulation_step(delta: float) -> void:
	_strike_timer -= delta
	while _spawned < strikes_total and _strike_timer <= 0.0:
		_spawn_strike(_spawned)
		_spawned += 1
		_strike_timer += _interval
	var failed := false
	var hit_pos := Vector3.ZERO
	var remaining: Array = []
	for s in strikes_left:
		var d: Dictionary = s
		d["t"] = float(d.get("t", 0.0)) + delta
		if float(d["t"]) >= float(d.get("dur", 1.0)):
			_resolve_visual(d)
			var pos: Vector3 = d.get("pos", Vector3.ZERO)
			if not failed:
				_flash_strike(pos)
				if _strike_hits_player(pos):
					failed = true
					hit_pos = pos
			strikes_resolved += 1
		else:
			remaining.append(d)
	strikes_left = remaining
	if failed:
		_fail(hit_pos)
		return
	if _spawned >= strikes_total and strikes_left.is_empty():
		_succeed()

func _spawn_strike(index: int) -> void:
	if not is_instance_valid(player) or not is_instance_valid(world):
		return
	var t := _tuning()
	var pp := player.global_position
	var target := pp
	if index > 0:
		var spread := float(t.get("strike_spread", 5.0))
		var ang := rng.randf_range(0.0, TAU)
		var dist := rng.randf_range(0.0, spread)
		target = pp + Vector3(cos(ang) * dist, 0.0, sin(ang) * dist)
		target.x = clampf(target.x, -58.0, 58.0)
		target.z = clampf(target.z, -58.0, 58.0)
	target.y = _ground_y(target, pp.y)
	var radius := float(t.get("strike_radius", 2.4))
	var vis := _make_telegraph(target, radius, _strike_dur)
	strikes_left.append({"pos": target, "t": 0.0, "dur": _strike_dur, "vis": vis})

func _ground_y(at: Vector3, fallback: float) -> float:
	if world != null and is_instance_valid(world):
		var terrain := world.get_node_or_null("Terrain") as Terrain3D
		if terrain and terrain.data:
			var h: float = terrain.data.get_height(Vector3(at.x, 0.0, at.z))
			if is_finite(h):
				return h + 0.04
	return fallback

func _strike_hits_player(pos: Vector3) -> bool:
	if not is_instance_valid(player):
		return false
	var pp := player.global_position
	var t := _tuning()
	var radius := float(t.get("strike_radius", 2.4))
	if Vector2(pp.x - pos.x, pp.z - pos.z).length() > radius:
		return false
	var inv: Variant = player.get("invulnerable")
	if inv != null and bool(inv):
		return false
	return true

func _fail(at: Vector3) -> void:
	_clear_strikes()
	_set_player_meditating(false)
	var t := _tuning()
	var v := Game.vitals()
	if v and not v.dead:
		var dmg := float(t.get("strike_damage", 14.0))
		dmg = minf(dmg, maxf(0.0, float(v.health) - 1.0))
		if dmg > 0.0:
			v.damage(dmg, at)
	if is_instance_valid(player) and player.has_method("hit_react"):
		player.call("hit_react", at, 3.0)
	if progression != null and is_instance_valid(progression):
		progression.call("fail_breakthrough")
	phase = "cooldown"
	cooldown_left = maxf(0.0, float(t.get("retry_cooldown", 6.0)))

func _succeed() -> void:
	_clear_strikes()
	_set_player_meditating(false)
	if progression != null and is_instance_valid(progression):
		progression.call("complete_breakthrough")
	_game_sfx("ui_open")
	phase = "idle"
	channel_t = 0.0

## Aborts any channel, tribulation or cooldown (save load, reset, world detach).
func cancel() -> void:
	_clear_strikes()
	_set_player_meditating(false)
	phase = "idle"
	channel_t = 0.0
	cooldown_left = 0.0
	_spawned = 0
	strikes_total = 0
	strikes_resolved = 0

func is_active() -> bool:
	return phase == "meditating" or phase == "tribulation"

func _set_player_meditating(on: bool) -> void:
	if on == _meditating_applied:
		return
	if is_instance_valid(player) and player.has_method("set_meditating"):
		player.call("set_meditating", on)
	_meditating_applied = on

func _clear_strikes() -> void:
	for s in strikes_left:
		if s is Dictionary:
			_resolve_visual(s as Dictionary)
	strikes_left.clear()

func _resolve_visual(d: Dictionary) -> void:
	var vis: Variant = d.get("vis")
	if not (vis is Dictionary):
		return
	var vd: Dictionary = vis
	var tw: Variant = vd.get("tw")
	if tw != null and tw is Tween and (tw as Tween).is_valid():
		(tw as Tween).kill()
	var node: Variant = vd.get("node")
	if is_instance_valid(node):
		var n := node as Node
		if n != null:
			n.queue_free()
	d["vis"] = null

func _game_sfx(event: String) -> void:
	var at := player.global_position if is_instance_valid(player) else Vector3.INF
	Game.sfx(event, at)

# --- visuals ------------------------------------------------------------------------

func _material(color: Color, energy: float = 2.5) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = COLOR_ELECTRIC_RGB
	mat.emission_energy_multiplier = energy
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat

func _make_telegraph(at: Vector3, radius: float, dur: float) -> Dictionary:
	var seg := 28
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(seg):
		var a0 := TAU * float(i) / float(seg)
		var a1 := TAU * float(i + 1) / float(seg)
		mesh.surface_add_vertex(Vector3.ZERO)
		mesh.surface_add_vertex(Vector3(cos(a0), 0.0, sin(a0)) * radius)
		mesh.surface_add_vertex(Vector3(cos(a1), 0.0, sin(a1)) * radius)
	mesh.surface_end()
	mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for i in range(seg + 1):
		var ang := TAU * float(i) / float(seg)
		mesh.surface_add_vertex(Vector3(cos(ang), 0.01, sin(ang)) * radius)
	mesh.surface_end()
	var mat := _material(Color(0.8, 0.93, 1.0, 0.18), 1.8)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	world.add_child(mi)
	mi.global_position = at
	mi.scale = Vector3(1.12, 1.0, 1.12)
	var tw := mi.create_tween()
	tw.set_parallel(true)
	tw.tween_property(mat, "albedo_color", Color(0.86, 0.96, 1.0, 0.62), maxf(0.05, dur))
	tw.tween_property(mi, "scale", Vector3.ONE, maxf(0.05, dur)).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	return {"node": mi, "tw": tw}

func _flash_strike(at: Vector3) -> void:
	if not is_instance_valid(world):
		return
	_draw_bolt(at)
	_draw_ground_flash(at, float(_tuning().get("strike_radius", 2.4)))
	_spark_burst(at)

func _draw_bolt(at: Vector3) -> void:
	var top := Vector3(0.0, 16.0, 0.0)
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	var steps := 9
	for i in range(steps + 1):
		var t := float(i) / float(steps)
		var p := top.lerp(Vector3(0.0, 0.05, 0.0), t)
		if i > 0 and i < steps:
			p += Vector3(randf_range(-0.45, 0.45), 0.0, randf_range(-0.45, 0.45))
		mesh.surface_add_vertex(p)
	mesh.surface_end()
	var mat := _material(COLOR_ELECTRIC, 3.5)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	world.add_child(mi)
	mi.global_position = at
	var tw := mi.create_tween()
	tw.tween_property(mat, "albedo_color", Color(0.8, 0.93, 1.0, 0.0), 0.18)
	tw.tween_callback(mi.queue_free)

func _draw_ground_flash(at: Vector3, radius: float) -> void:
	var seg := 28
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for i in range(seg + 1):
		var ang := TAU * float(i) / float(seg)
		mesh.surface_add_vertex(Vector3(cos(ang), 0.02, sin(ang)) * radius)
	mesh.surface_end()
	var mat := _material(Color(0.9, 0.97, 1.0, 0.95), 3.0)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	world.add_child(mi)
	mi.global_position = at
	mi.scale = Vector3(0.5, 1.0, 0.5)
	var tw := mi.create_tween()
	tw.set_parallel(true)
	tw.tween_property(mi, "scale", Vector3(1.35, 1.0, 1.35), 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "albedo_color", Color(0.8, 0.93, 1.0, 0.0), 0.22)
	tw.chain().tween_callback(mi.queue_free)

func _spark_burst(at: Vector3) -> void:
	var p := GPUParticles3D.new()
	p.amount = 14
	p.lifetime = 0.35
	p.one_shot = true
	p.explosiveness = 0.95
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 65.0
	pm.initial_velocity_min = 2.5
	pm.initial_velocity_max = 5.5
	pm.gravity = Vector3(0.0, -12.0, 0.0)
	pm.scale_min = 0.5
	pm.scale_max = 1.2
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.3
	p.process_material = pm
	var qm := QuadMesh.new()
	qm.size = Vector2(0.09, 0.09)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.86, 0.96, 1.0, 1.0)
	m.emission_enabled = true
	m.emission = COLOR_ELECTRIC_RGB
	m.emission_energy_multiplier = 3.0
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	qm.material = m
	p.draw_pass_1 = qm
	world.add_child(p)
	p.global_position = at + Vector3(0.0, 0.2, 0.0)
	p.emitting = true
	var tw := p.create_tween()
	tw.tween_interval(0.7)
	tw.tween_callback(p.queue_free)
