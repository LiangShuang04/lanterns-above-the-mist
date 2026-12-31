class_name SpiritSprings
extends Node3D
## Cultivating at the map team's spirit springs (gp-springs). Holding the meditate action
## inside a spring draws cultivation from it over time (each spring holds a limited pool
## that refills while you are not drawing from it), and beast cores (*_core in the pack)
## are absorbed there one per absorb_interval for cultivation by grade. A ready
## breakthrough always takes priority: while it is ready or active the springs stay quiet
## and never touch the player's meditate pose. Springs are read through the Discoveries
## public list (pois, spring_radius) and never edited. Installed through Gameplay.install
## as the "Springs" node under the world; pools live in the Progression sidecar.

const JADE := Color(0.56, 0.92, 1.0)
const REACH_MARGIN := 0.75
const FX_HEIGHT := 0.9

var world: Node3D
var player: Node3D
var progression: Node
var spring_radius := 2.0
var active_id := ""
var gathering := false
var last_line := ""

var _springs: Array[Dictionary] = []
var _tuning: Dictionary = {}
var _refresh_t := 0.0
var _gather_pending := 0.0
var _gather_t := 0.0
var _absorb_t := 0.0
var _absorb_msg_t := 0.0
var _absorb_msg_text := ""
var _hud_timer := 0.0
var _pose_ours := false

var _hud_layer: CanvasLayer
var _hud_label: Label
var _fx: Node3D
var _fx_light: OmniLight3D
var _fx_particles: GPUParticles3D
var _fx_time := 0.0
var _fx_on := false
var _fx_off_t := 0.0
var _absorb_flash := 0.0

## The one install hook, called from Gameplay.install: creates the Springs node under the
## world and starts following the player.
static func install(w: Node3D) -> Node3D:
	if w == null:
		return null
	var existing := w.get_node_or_null("Springs")
	if existing != null:
		return existing as Node3D
	var node := SpiritSprings.new()
	node.name = "Springs"
	w.add_child(node)
	node.setup(w)
	return node

func setup(w: Node3D) -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	world = w
	player = w.get_node_or_null("Player") as Node3D
	progression = Gameplay.progression()
	_load_tuning()
	_build_hud()
	_build_fx()
	refresh_springs()

func _exit_tree() -> void:
	if _pose_ours and is_instance_valid(player) and player.has_method("set_meditating"):
		player.call("set_meditating", false)
	_pose_ours = false

func _load_tuning() -> void:
	_tuning = {}
	if is_instance_valid(progression) and progression.has_method("spring_tuning"):
		var t: Variant = progression.call("spring_tuning")
		if t is Dictionary:
			_tuning = t

func _cfg(key: String, fallback: Variant) -> Variant:
	if _tuning.is_empty():
		_load_tuning()
	return _tuning.get(key, fallback)

func _capacity() -> float:
	return maxf(float(_cfg("gather_cap", 60.0)), 0.0)

func _rate() -> float:
	return maxf(float(_cfg("xp_per_second", 6.0)), 0.0)

func _core_xp_for(id: String) -> int:
	var table: Variant = _cfg("core_xp", {})
	if table is Dictionary:
		var v: Variant = (table as Dictionary).get(id, 0)
		if v is int or v is float:
			return maxi(0, roundi(float(v)))
	return 0

# --- springs from the map team's public list ---------------------------------------

## Rebuilds the spring list from Discoveries.pois (kind "spring"); falls back to a simple
## world scan when the map system is absent. Positions of live nodes are refreshed in step.
func refresh_springs() -> void:
	_springs.clear()
	spring_radius = 2.0
	var disc: Node = world.get_node_or_null("Discoveries") if is_instance_valid(world) else null
	if disc != null and "pois" in disc:
		if "spring_radius" in disc:
			spring_radius = maxf(float(disc.get("spring_radius")), 0.5)
		var pois_v: Variant = disc.get("pois")
		if pois_v is Array:
			for p in pois_v:
				if p == null or not (p is Object):
					continue
				if str((p as Object).get("kind")) != "spring":
					continue
				var id := str((p as Object).get("id"))
				var nm := str((p as Object).get("name"))
				var node_v: Variant = (p as Object).get("node")
				var pos := Vector3.ZERO
				if node_v != null and is_instance_valid(node_v) and node_v is Node3D and (node_v as Node3D).is_inside_tree():
					pos = (node_v as Node3D).global_position
				else:
					var pv: Variant = (p as Object).get("pos")
					if pv is Vector2:
						pos = Vector3((pv as Vector2).x, 0.0, (pv as Vector2).y)
				if id == "":
					id = "spring_%d" % _springs.size()
				if nm == "":
					nm = "Spirit Spring"
				_springs.append({"id": id, "name": nm, "pos": pos, "node": node_v})
	if _springs.is_empty() and is_instance_valid(world):
		_scan_fallback(world)

func _scan_fallback(n: Node) -> void:
	for g in n.get_groups():
		if str(g).to_lower() == "spring":
			_add_fallback(n)
			return
	if n is Node3D:
		var nm := str(n.name).to_lower()
		if nm == "spring" or nm.begins_with("spring_"):
			_add_fallback(n)
	for c in n.get_children():
		_scan_fallback(c)

func _add_fallback(n: Node) -> void:
	if not (n is Node3D) or not (n as Node3D).is_inside_tree():
		return
	var pos := (n as Node3D).global_position
	for s in _springs:
		var sp: Vector3 = s.pos
		if Vector2(sp.x - pos.x, sp.z - pos.z).length_squared() < 0.25:
			return
	_springs.append({"id": "spring:%s" % str(world.get_path_to(n)), "name": "Spirit Spring", "pos": pos, "node": n})

func spring_ids() -> Array[String]:
	var out: Array[String] = []
	for s in _springs:
		out.append(str(s.id))
	return out

func spring_pos(id: String) -> Vector3:
	for s in _springs:
		if str(s.id) == id:
			return s.pos as Vector3
	return Vector3.INF

func spring_name(id: String) -> String:
	for s in _springs:
		if str(s.id) == id:
			return str(s.name)
	return ""

func _update_positions() -> void:
	for s in _springs:
		var n: Variant = s.get("node")
		if n != null and is_instance_valid(n) and n is Node3D and (n as Node3D).is_inside_tree():
			s["pos"] = (n as Node3D).global_position

func _nearest() -> int:
	if not is_instance_valid(player):
		return -1
	var pp := player.global_position
	var best := -1
	var best_d := 1e9
	var reach := spring_radius + REACH_MARGIN
	for i in _springs.size():
		var pos: Vector3 = _springs[i].pos
		var d := Vector2(pp.x - pos.x, pp.z - pos.z).length()
		if d <= reach and d < best_d:
			best_d = d
			best = i
	return best

# --- input and player pose ----------------------------------------------------------

func _meditate_held() -> bool:
	if not InputMap.has_action("meditate"):
		return false
	return Input.is_action_pressed("meditate")

func _moving() -> bool:
	if not InputMap.has_action("move_forward") or not InputMap.has_action("move_left"):
		return false
	return Input.get_vector("move_left", "move_right", "move_forward", "move_back").length() > 0.1

func _player_ok() -> bool:
	if not is_instance_valid(player):
		return false
	var v := Game.vitals()
	if v != null and v.dead:
		return false
	if player.has_method("is_on_floor") and not bool(player.call("is_on_floor")):
		return false
	var st := str(player.get("state"))
	if st in ["ragdoll", "climb", "dodge", "attack", "cast", "fly", "plunge"]:
		return false
	var jp: Variant = player.get("jump_pending")
	if jp is bool and bool(jp):
		return false
	return true

func _breakthrough_active() -> bool:
	if not is_instance_valid(progression):
		return false
	var bt: Variant = progression.get("breakthrough")
	if bt == null or not is_instance_valid(bt) or not (bt is Object):
		return false
	if (bt as Object).has_method("is_active") and bool((bt as Object).call("is_active")):
		return true
	var ph: Variant = (bt as Object).get("phase")
	return ph is String and str(ph) in ["meditating", "tribulation"]

func _breakthrough_takes_over() -> bool:
	if is_instance_valid(progression) and progression.has_method("ready_to_break") and bool(progression.call("ready_to_break")):
		return true
	return _breakthrough_active()

func _begin_pose() -> void:
	if _pose_ours:
		return
	if _breakthrough_takes_over():
		return
	if is_instance_valid(player) and player.has_method("set_meditating"):
		player.call("set_meditating", true)
		_pose_ours = true

func _release_pose(breakthrough_active: bool) -> void:
	if not _pose_ours:
		return
	_pose_ours = false
	if breakthrough_active:
		return
	if is_instance_valid(player) and player.has_method("set_meditating"):
		player.call("set_meditating", false)

# --- per-frame ----------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not is_instance_valid(world):
		return
	step(delta)

## Advances gathering, core absorption, refills, feedback and the HUD by `delta` seconds.
## Tests call this directly with _physics_process off so timing never depends on frames.
func step(delta: float) -> void:
	if not is_instance_valid(world):
		return
	if not is_instance_valid(progression):
		progression = Gameplay.progression()
	_refresh_t -= delta
	if _refresh_t <= 0.0:
		_refresh_t = 0.5
		_load_tuning()
		refresh_springs()
	_update_positions()
	_tick_hud_timers(delta)
	_tick_fx(delta)

	var near := _nearest()
	var holding := _meditate_held() and not _moving()
	var busy := _breakthrough_takes_over()
	var cinematic := Gameplay.cinematic_active(self)
	var can := near >= 0 and holding and not busy and not cinematic and _player_ok()

	if can:
		var s: Dictionary = _springs[near]
		var id := str(s.id)
		if not is_instance_valid(progression):
			return
		if active_id != id:
			_flush_gather()
			_gather_pending = 0.0
			_gather_t = 0.0
			_absorb_t = 0.0
			active_id = id
		gathering = true
		_begin_pose()
		_gather_from(id, delta, s)
		_absorb_cores(delta, s)
		_hud_timer = maxf(_hud_timer, 0.8)
		if _absorb_msg_t > 0.0:
			_set_hud(_absorb_msg_text)
		else:
			_set_hud(_gather_text(s))
		_activate_fx(s, delta)
	else:
		if active_id != "":
			_flush_gather()
			_gather_pending = 0.0
			_gather_t = 0.0
			_absorb_t = 0.0
			active_id = ""
		gathering = false
		_release_pose(_breakthrough_active())
		_stop_fx(delta)
		if near >= 0 and not busy and not cinematic:
			_set_hud(_idle_text(_springs[near]))
		else:
			var show := _hud_timer > 0.0 and last_line != "" and not cinematic
			if _hud_label != null:
				_hud_label.visible = show

	_refill_pools(delta, active_id if can else "")

func _gather_from(id: String, delta: float, s: Dictionary) -> void:
	if not is_instance_valid(progression):
		return
	var cap := _capacity()
	var rate := _rate()
	var pool := float(progression.call("spring_pool", id, cap))
	if pool <= 0.0 or rate <= 0.0:
		return
	var take := minf(pool, rate * delta)
	pool = maxf(0.0, pool - take)
	progression.call("set_spring_pool", id, pool, cap)
	_gather_pending += take
	_gather_t += delta
	var tick := maxf(float(_cfg("gather_tick", 0.5)), 0.05)
	if _gather_t >= tick - 0.00001 or pool <= 0.00001:
		_flush_gather()

func _flush_gather() -> void:
	var whole := int(floor(_gather_pending + 0.0001))
	_gather_t = 0.0
	if whole <= 0:
		return
	_gather_pending = maxf(0.0, _gather_pending - float(whole))
	if not is_instance_valid(progression):
		return
	var at := Vector3.INF
	if is_instance_valid(player):
		at = player.global_position + Vector3.UP * 0.4
	progression.call("add_xp", whole, "spring", at)

func _absorb_cores(delta: float, s: Dictionary) -> void:
	var inv := Game.inventory()
	if inv == null:
		return
	var core_id := _first_core(inv)
	if core_id == "":
		_absorb_t = 0.0
		return
	var interval := maxf(float(_cfg("absorb_interval", 2.5)), 0.1)
	_absorb_t += delta
	while _absorb_t >= interval - 0.00001 and core_id != "":
		_absorb_t -= interval
		if _absorb_one(core_id, s):
			_absorb_msg_t = 2.2
		core_id = _first_core(inv)

func _first_core(inv: Node) -> String:
	var slots_v: Variant = inv.get("slots")
	if not (slots_v is Array):
		return ""
	for s in slots_v:
		if not (s is Dictionary) or (s as Dictionary).is_empty():
			continue
		var id := str((s as Dictionary).get("id", ""))
		if id.ends_with("_core") and _core_xp_for(id) > 0:
			return id
	return ""

func _absorb_one(core_id: String, _s: Dictionary) -> bool:
	var inv := Game.inventory()
	if inv == null or not is_instance_valid(progression):
		return false
	var removed := int(inv.call("remove", core_id, 1))
	if removed <= 0:
		return false
	var xp := _core_xp_for(core_id)
	var item := Game.items().get_item(core_id)
	var core_name := str(item.get("name", core_id))
	var at := Vector3.INF
	if is_instance_valid(player):
		at = player.global_position + Vector3.UP * 0.4
	var added := int(progression.call("add_xp", xp, "core", at))
	if added <= 0:
		added = xp
	_absorb_msg_text = "Absorbed %s · +%d cultivation" % [core_name, added]
	last_line = _absorb_msg_text
	_absorb_flash = 1.0
	_hud_timer = maxf(_hud_timer, 2.2)
	Game.sfx("use_item", at if at.is_finite() else Vector3.INF)
	return true

func _refill_pools(delta: float, active: String) -> void:
	if not is_instance_valid(progression):
		return
	var cap := _capacity()
	var refill := maxf(float(_cfg("refill_per_second", 0.5)), 0.0)
	if cap <= 0.0 or refill <= 0.0:
		return
	for s in _springs:
		var id := str(s.id)
		if id == active:
			continue
		var cur := float(progression.call("spring_pool", id, cap))
		if cur < cap:
			progression.call("set_spring_pool", id, minf(cap, cur + refill * delta), cap)

# --- HUD ----------------------------------------------------------------------------

func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.name = "SpringHud"
	_hud_layer.layer = 5
	add_child(_hud_layer)
	_hud_label = Label.new()
	_hud_label.name = "SpringLine"
	_hud_label.anchor_left = 0.5
	_hud_label.anchor_right = 0.5
	_hud_label.anchor_top = 1.0
	_hud_label.anchor_bottom = 1.0
	_hud_label.offset_left = -320.0
	_hud_label.offset_right = 320.0
	_hud_label.offset_top = -206.0
	_hud_label.offset_bottom = -182.0
	_hud_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hud_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hud_label.add_theme_font_size_override("font_size", 16)
	_hud_label.add_theme_color_override("font_color", Color("#c8f2ff"))
	_hud_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.8))
	_hud_label.add_theme_constant_override("outline_size", 5)
	_hud_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_label.visible = false
	_hud_layer.add_child(_hud_label)

func hud_label() -> Label:
	return _hud_label

func _tick_hud_timers(delta: float) -> void:
	_hud_timer = maxf(0.0, _hud_timer - delta)
	_absorb_msg_t = maxf(0.0, _absorb_msg_t - delta)

func _set_hud(text: String) -> void:
	last_line = text
	if _hud_label == null:
		return
	if _hud_label.text != text:
		_hud_label.text = text
	_hud_label.visible = not Gameplay.cinematic_active(self)

func _idle_text(s: Dictionary) -> String:
	var hint := ProgressionHud.meditate_hint()
	if hint == "":
		hint = "Hold M to meditate"
	hint = hint.replace("meditate", "draw its spirit")
	return "%s — %s" % [str(s.name), hint]

func _gather_text(s: Dictionary) -> String:
	var id := str(s.id)
	var cap := maxf(_capacity(), 0.001)
	var pool := 0.0
	if is_instance_valid(progression):
		pool = float(progression.call("spring_pool", id, cap))
	if pool <= 0.001:
		return "%s · its spirit is spent — it refills when you let go" % str(s.name)
	return "%s · drawing spirit +%s/s · %d left" % [str(s.name), _fmt_rate(_rate()), roundi(pool)]

func _fmt_rate(v: float) -> String:
	if is_equal_approx(v, roundf(v)):
		return "%d" % roundi(v)
	return "%.1f" % v

# --- feedback: particles and soft light ---------------------------------------------

func _build_fx() -> void:
	_fx = Node3D.new()
	_fx.name = "SpringFx"
	add_child(_fx)
	_fx_light = OmniLight3D.new()
	_fx_light.name = "SpringLight"
	_fx_light.light_color = JADE
	_fx_light.light_energy = 0.0
	_fx_light.light_specular = 0.25
	_fx_light.omni_range = 5.0
	_fx_light.omni_attenuation = 1.4
	_fx_light.shadow_enabled = false
	_fx_light.visible = false
	_fx.add_child(_fx_light)
	_fx_particles = GPUParticles3D.new()
	_fx_particles.name = "SpringMotes"
	_fx_particles.amount = 28
	_fx_particles.lifetime = 1.5
	_fx_particles.one_shot = false
	_fx_particles.emitting = false
	_fx_particles.visible = false
	_fx_particles.local_coords = false
	_fx_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 22.0
	pm.initial_velocity_min = 0.5
	pm.initial_velocity_max = 1.3
	pm.gravity = Vector3(0.0, 0.35, 0.0)
	pm.scale_min = 0.5
	pm.scale_max = 1.3
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.9
	_fx_particles.process_material = pm
	var qm := QuadMesh.new()
	qm.size = Vector2(0.085, 0.085)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.72, 0.96, 1.0, 0.95)
	m.emission_enabled = true
	m.emission = Color(0.5, 0.9, 1.0)
	m.emission_energy_multiplier = 2.2
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	qm.material = m
	_fx_particles.draw_pass_1 = qm
	_fx.add_child(_fx_particles)

func fx_particles() -> GPUParticles3D:
	return _fx_particles

func fx_light() -> OmniLight3D:
	return _fx_light

func _activate_fx(s: Dictionary, _delta: float) -> void:
	_fx_on = true
	_fx_off_t = 0.0
	var at := player.global_position if is_instance_valid(player) else (s.pos as Vector3)
	_fx_particles.global_position = at + Vector3(0.0, FX_HEIGHT, 0.0)
	if not _fx_particles.emitting:
		_fx_particles.visible = true
		_fx_particles.emitting = true
	_fx_light.visible = true
	_fx_light.global_position = at + Vector3(0.0, FX_HEIGHT + 0.5, 0.0)
	_fx_light.light_energy = (0.65 + 0.1 * sin(_fx_time * 3.0)) * (1.0 + 0.9 * _absorb_flash)

func _stop_fx(delta: float) -> void:
	_fx_on = false
	if _fx_particles != null:
		_fx_particles.emitting = false
	if _fx_light != null and _fx_light.visible:
		_fx_light.light_energy = move_toward(_fx_light.light_energy, 0.0, delta * 3.0)
		if _fx_light.light_energy <= 0.01:
			_fx_light.light_energy = 0.0
			_fx_light.visible = false
	_fx_off_t += delta
	if _fx_particles != null and _fx_particles.visible and not _fx_particles.emitting and _fx_off_t > 1.6:
		_fx_particles.visible = false

func _tick_fx(delta: float) -> void:
	if _absorb_flash > 0.0:
		_absorb_flash = maxf(0.0, _absorb_flash - delta * 2.5)
	if _fx_on:
		_fx_time += delta
