class_name WastelandEnemy
extends CharacterBody3D

signal damaged(enemy, amount)
signal died(enemy)
signal barked(enemy, text: String)
signal state_changed(enemy, state)

const BARK_SUPPRESS_FALLBACK_SECONDS := 3.0
const FLASH_SECONDS := 0.06
const FOOT_SEAT_BUILD := "pangolin"
const FOOT_PART_NAMES: Array[StringName] = [&"fore_l", &"fore_r", &"shin_l", &"shin_r"]

static var bark_data: Dictionary = {}
static var enemy_bark_data: Dictionary = {}
static var enemy_name_map: Dictionary = {}
static var wear_textures := {}
static var tinted_meshes := {}
static var foot_support_cache := {}
var enemy_id := ""
var display_name := ""
var elite: Dictionary = {}
var shield := 0.0
var since_hit := 0.0
var combat_time := 0.0
var exploded := false
var effect_visual: MeshInstance3D
var elite_nameplate: Label3D
var spawn_uid := ""
var health := 1.0
var max_health := 1.0
var faction := ""
var behaviour := ""
var state := "idle"
var data: Dictionary
var player: CharacterBody3D
var navigation: EnemyNavigation
var home := Vector3.ZERO
var pack_slot := 0
var state_time := 0.0
var cooldown := 0.0
var path_clock := 0.0
var sense_clock := 0.0
var path := PackedVector3Array()
var path_index := 0
var destination := Vector3.ZERO
var attack_direction := Vector3.FORWARD
var impulse := Vector3.ZERO
var hit_pause := 0.0
var flash_time := 0.0
var phase := 0.0
var idle_phase := 0.0
var reaction := 0.0
var hit_react: HitReact
var model: Node3D
var parts := {}
var materials: Array[ShaderMaterial] = []
var rng := RandomNumberGenerator.new()
var bark_set := ""
var low_health_barked := false
var can_see_player := false
var last_seen := 0.0
var animation_clock := 0.0
var animation_distance := 0.0
var ai_clock := 0.0
var slept_delta := 0.0
var hsm: LimboHSM
var state_nodes := {}
var current_attack := "attack"
var last_seen_pos := Vector3.ZERO
var moving := false
var goal := Vector3.ZERO
var weak_point_exposed := true
var fx_script: Script
var death_fall: DeathFall = null
var active_telegraph: Node3D
var last_weak_glow_exposed := false
var last_hit_spark: Node3D
var next_attack := ""
var attack_cursor := 0
var attack_origin := Vector3.ZERO
var attack_target_point := Vector3.ZERO
var attack_resolved := true
var attack_prev_radius := 0.0
var attack_dash_speed := 0.0
var visuals: Array[MeshInstance3D] = []
var flash_overlay: ShaderMaterial
var library_materials := false
var rival: WastelandEnemy = null
var can_see_rival := false
var bark_clock := 0.0
var bark_suppressed_until := -1.0
var player_damaged := false
var uncredited_death := false
var infight_next_scan := 0.0
var _enemy_hit_source: WastelandEnemy = null
var foot_support_points := {}
var foot_terrain: Terrain3D = null

func configure(entry: Dictionary, uid: String, target: CharacterBody3D, nav: EnemyNavigation) -> void:
	data = entry.duplicate(true)
	enemy_id = str(data.id)
	display_name = str(data.name)
	var mapped := _name_map_entry()
	if mapped.has("name"):
		display_name = str(mapped.name)
		data.name = display_name
		if mapped.has("description"):
			data.description = str(mapped.description)
	elite = data.get("elite", {})
	if not elite.is_empty():
		var raw_name := str(entry.get("name", ""))
		var individual := raw_name.get_slice(", ", 0) if ", " in raw_name else ""
		display_name = "%s%s %s" % [individual + ", " if individual != "" else "", str(elite.get("prefix", "")), display_name]
	shield = float(elite.get("effect_value", 0)) if elite.get("effect") == "shielded" else 0.0
	spawn_uid = uid
	max_health = float(data.health)
	health = max_health
	faction = str(data.faction)
	behaviour = str(data.behaviour)
	player = target
	navigation = nav
	rng.seed = hash(uid)
	path_clock = rng.randf() * 0.4
	ai_clock = rng.randf() * 0.2
	sense_clock = rng.randf() * 0.2
	bark_set = "crawler" if data.body.build == "crawler" else ("raider_brute" if faction == "raider" and behaviour == "brute" else faction)

func _ready() -> void:
	add_to_group("enemy")
	name = display_name.validate_node_name() if not elite.is_empty() else spawn_uid.replace("#", "_")
	floor_snap_length = 0.6
	collision_layer = 2
	collision_mask = 3
	var collider := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = float(data.body.get("radius", 0.32 if data.body.build != "hulk" else 0.5))
	capsule.height = maxf(capsule.radius * 2, float(data.body.height))
	collider.shape = capsule
	collider.position.y = capsule.height * 0.5
	add_child(collider)
	model = Node3D.new()
	add_child(model)
	var asset := "res://assets/models/enemy_%s.glb" % data.body.build
	if ResourceLoader.exists(asset):
		model.add_child((load(asset) as PackedScene).instantiate())
	var base_height: float = float({"humanoid": 1.8, "quadruped": 0.95, "crawler": 0.55, "hulk": 2.35}.get(data.body.build, float(data.body.height)))
	model.scale = Vector3.ONE * float(data.body.height) / maxf(base_height, 0.001)
	for part_name in ["torso", "head", "neck", "thigh_l", "thigh_r", "shin_l", "shin_r", "arm_l", "arm_r", "fore_l", "fore_r", "tail", "weak_point"]:
		var part := model.find_child(part_name, true, false) as Node3D
		if part:
			parts[part_name] = part
	for pair in [["shin_l", "thigh_l"], ["shin_r", "thigh_r"], ["fore_l", "arm_l"], ["fore_r", "arm_r"], ["head", "torso"], ["arm_l", "torso"], ["arm_r", "torso"], ["tail", "torso"]]:
		if parts.has(pair[0]) and parts.has(pair[1]):
			parts[pair[0]].reparent(parts[pair[1]], true)
	if parts.has("neck") and parts.has("torso"):
		parts["neck"].reparent(parts["torso"], true)
		if parts.has("head"):
			parts["head"].reparent(parts["neck"], true)
	if parts.has("weak_point"):
		var weak_parent: Node3D = parts.get("neck") if parts.has("neck") else parts.get("torso")
		if weak_parent:
			parts["weak_point"].reparent(weak_parent, true)
	for key in parts:
		parts[key].set_meta("rest", parts[key].transform)
	if str(data.body.build) == FOOT_SEAT_BUILD:
		var build_key := str(data.body.build)
		if not foot_support_cache.has(build_key):
			foot_support_cache[build_key] = _collect_foot_support_points()
		foot_support_points = foot_support_cache[build_key]
	# The graphics material library dresses each surface with PBR materials; per-enemy
	# colours are applied through tinted library variants, emissive surfaces use the
	# spirit_glow/glass kinds, and hit flash is an additive overlay on top.
	var materials_script := _find_script_class("Materials")
	if materials_script and _script_has_method(materials_script, "dress") and _script_has_method(materials_script, "get_material") and _script_has_method(materials_script, "kind_for"):
		materials_script.call("dress", model)
		for visual in model.find_children("*", "MeshInstance3D", true, false):
			var mesh_instance := visual as MeshInstance3D
			mesh_instance.visibility_range_end = 70
			_dress_mesh_instance(mesh_instance, materials_script)
			visuals.append(mesh_instance)
		library_materials = true
	else:
		# Fallback for checkouts without the graphics material library: the worn shader.
		var material := ShaderMaterial.new()
		material.shader = preload("res://scripts/enemies/worn.gdshader")
		material.set_shader_parameter("construct", faction == "construct")
		var scanned := true
		for kind in ["rust", "cloth"]:
			var slug := "rusty_metal_02" if kind == "rust" else "cotton_jersey"
			for suffix in ["diff", "nor_gl", "arm"]:
				var path_name := "res://assets/polyhaven/textures/%s/%s_%s_1k.jpg" % [slug, slug, suffix]
				if not wear_textures.has(path_name):
					wear_textures[path_name] = load(path_name) if ResourceLoader.exists(path_name) else null
				if wear_textures[path_name]:
					var parameter: String = {"diff": "albedo", "nor_gl": "normal", "arm": "arm"}[suffix]
					material.set_shader_parameter(kind + "_" + str(parameter), wear_textures[path_name])
				else:
					scanned = false
		material.set_shader_parameter("scanned", scanned)
		materials.append(material)
		for visual in model.find_children("*", "MeshInstance3D", true, false):
			var mesh_instance := visual as MeshInstance3D
			mesh_instance.visibility_range_end = 70
			mesh_instance.mesh = tinted_mesh(mesh_instance.mesh)
			mesh_instance.material_override = material
			visuals.append(mesh_instance)
	BeastSkin.apply(self)
	flash_overlay = ShaderMaterial.new()
	flash_overlay.shader = preload("res://scripts/enemies/hit_flash.gdshader")
	flash_overlay.set_shader_parameter("hit_flash", 0.0)
	materials.append(flash_overlay)
	for mutation_name in ["mutation", "mutation_head"]:
		var mutation := model.find_child(mutation_name, true, false) as Node3D
		if mutation:
			mutation.visible = faction == "ghoul"
			var joint: Node3D = parts.get("head" if mutation_name == "mutation_head" else "torso")
			if joint:
				mutation.reparent(joint, true)
	if not elite.is_empty():
		elite_nameplate = Label3D.new()
		elite_nameplate.name = "EliteName"
		elite_nameplate.text = display_name.replace(", ", "\n")
		elite_nameplate.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		var name_color := Color(str(elite.tint)).lightened(0.35)
		var name_size := 24
		var options_script := _find_script_class("GameOptions")
		if options_script:
			if _script_has_method(options_script, "bark_text_size"):
				var size_value: Variant = options_script.call("bark_text_size")
				if size_value is int or size_value is float:
					name_size = maxi(12, roundi(float(size_value) * 24.0 / 14.0))
			if _script_has_method(options_script, "marker_color"):
				var tint_value: Variant = options_script.call("marker_color", name_color)
				if tint_value is Color:
					name_color = tint_value
		elite_nameplate.font_size = name_size
		elite_nameplate.outline_size = 5
		elite_nameplate.pixel_size = 0.003
		elite_nameplate.modulate = name_color
		elite_nameplate.visibility_range_end = 25
		add_child(elite_nameplate)
		elite_nameplate.position.y = float(data.body.height) + 0.4
	if shield > 0:
		make_effect_visual(0.7, Color(str(elite.tint)))
	if enemy_bark_data.is_empty() and FileAccess.file_exists("res://data/enemy_barks.json"):
		enemy_bark_data = JSON.parse_string(FileAccess.get_file_as_string("res://data/enemy_barks.json"))
	if bark_data.is_empty() and FileAccess.file_exists("res://data/barks.json"):
		bark_data = JSON.parse_string(FileAccess.get_file_as_string("res://data/barks.json"))
	last_seen_pos = global_position
	fx_script = _resolve_fx_script()
	hit_react = HitReact.attach(self)
	_refresh_weak_point_fx(true)
	add_child(CampLife.attach(self))
	BeastPack.attach(self)
	_build_ai()

func _name_map_entry() -> Dictionary:
	if enemy_name_map.is_empty() and FileAccess.file_exists("res://data/name_map.json"):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/name_map.json"))
		if parsed is Dictionary and parsed.get("enemies") is Dictionary:
			enemy_name_map = parsed.enemies
	var entry_value: Variant = enemy_name_map.get(enemy_id, {})
	return entry_value if entry_value is Dictionary else {}

func _dress_mesh_instance(mesh_instance: MeshInstance3D, materials_script: Script) -> void:
	var mesh := mesh_instance.mesh
	if mesh == null:
		return
	var accent := Color(str(data.body.accent))
	var body_color := Color(str(data.body.color))
	for index in mesh.get_surface_count():
		var source := mesh.surface_get_material(index) as StandardMaterial3D
		if source == null:
			continue
		var material_name := source.resource_name.to_lower()
		var source_color := source.albedo_color
		var family := material_family(material_name, source.metallic)
		var emissive := "emit" in material_name or "glow" in material_name or "lens" in material_name or "eyes" in material_name
		var tint := source_color
		if emissive:
			tint = source_color.lerp(accent, 0.2) if "emit" in material_name else source_color
		else:
			tint = source_color.lerp(accent if "accent" in material_name else body_color, 0.35 if family in [0.0, 1.0, 2.0] else 0.06)
		var kind := str(materials_script.call("kind_for", material_name))
		if kind == "spirit_glow" and tint.v < 0.45:
			kind = "stone"
		var dressed: Variant = materials_script.call("get_material", kind, tint, false, 1.0)
		if dressed is Material:
			mesh_instance.set_surface_override_material(index, dressed as Material)

func _set_hit_flash(active: bool) -> void:
	for material in materials:
		if material:
			material.set_shader_parameter("hit_flash", 1.0 if active else 0.0)
	for visual in visuals:
		if is_instance_valid(visual):
			visual.material_overlay = flash_overlay if active else null

func _build_ai() -> void:
	hsm = LimboHSM.new()
	hsm.name = "AI"
	add_child(hsm)
	var state_script := preload("res://scripts/enemies/ai/enemy_state.gd")
	for key in ["idle", "patrol", "alert", "windup", "attack", "recover", "flee", "dead"]:
		var state_node = state_script.new()
		state_node.name = key
		state_node.set("state_name", key)
		hsm.add_child(state_node)
		state_nodes[key] = state_node
	var chase := BTState.new()
	chase.name = "chase"
	chase.behavior_tree = preload("res://scripts/enemies/bt/trees.gd").for_behaviour(behaviour)
	chase.set_scene_root_hint(self)
	hsm.add_child(chase)
	state_nodes["chase"] = chase
	hsm.set_initial_state(state_nodes["idle"])
	for key in state_nodes:
		hsm.add_transition(hsm.anystate(), state_nodes[key], StringName(key))
	hsm.active_state_changed.connect(_on_active_state_changed)
	hsm.update_mode = LimboHSM.MANUAL
	hsm.initialize(self, null)
	hsm.set_active(true)

func _on_active_state_changed(current, previous) -> void:
	if current == null:
		return
	var next := String(current.name)
	state = next
	state_time = 0
	if next != "attack":
		attack_dash_speed = 0.0
	state_changed.emit(self, state)
	if previous == null:
		return
	_enter_state_effects(next)

func _enter_state_effects(next: String) -> void:
	match next:
		"alert":
			bark("alert")
			Game.sfx("enemy_alert", global_position)
			if faction in ["beast", "construct"]:
				Game.sfx("beast_growl" if faction == "beast" else "construct_whir", global_position)
		"idle":
			if rng.randf() < 0.15:
				bark("idle")
		"flee":
			bark("flee")
		"windup":
			var windup_target := _combat_target()
			if windup_target != null:
				attack_direction = (windup_target.global_position - global_position).normalized()
				attack_direction.y = 0
				attack_direction = attack_direction.normalized()
				attack_target_point = windup_target.global_position
			current_attack = next_attack if not next_attack.is_empty() else choose_attack(target_distance())
			next_attack = ""
			_reset_attack_state()
			bark("attack")
			on_windup(current_attack, windup_duration())
	_fx_call("skill_state", [model, next])

func transition(next: String) -> void:
	if not state_nodes.has(next):
		return
	if hsm == null:
		state = next
		state_time = 0
		state_changed.emit(self, state)
		_enter_state_effects(next)
		return
	if state == next:
		state_time = 0
		state_changed.emit(self, state)
		_enter_state_effects(next)
		return
	if not hsm.dispatch(StringName(next)):
		hsm.change_active_state(state_nodes[next])

func _on_state_enter(_state_name: String) -> void:
	pass

func _on_state_exit(_state_name: String) -> void:
	pass

func _on_state_update(state_name: String, _delta: float) -> void:
	match state_name:
		"idle":
			if state_time > 3 and behaviour != "ambusher":
				destination = home + Vector3(rng.randf_range(-4, 4), 0, rng.randf_range(-4, 4))
				transition("patrol")
		"patrol":
			goal = destination
			moving = true
			if global_position.distance_to(goal) < 1 or state_time > 5:
				transition("idle")
		"alert":
			if rival != null and not has_rival():
				_end_rival("idle")
				return
			if state_time >= 0.45:
				transition("chase")
		"windup":
			if state_time >= windup_duration():
				transition("attack")
				on_strike(current_attack)
		"attack":
			if not attack_data(current_attack).is_empty():
				_update_data_attack(state_time)
				if state_time >= active_duration():
					transition("recover")
			elif state_time > 0.15:
				transition("recover")
		"recover":
			if state_time >= recover_duration():
				transition("chase")
		"flee":
			if faction == "beast" and health >= max_health * 0.22:
				transition("chase")
			else:
				var flee_target := _combat_target()
				if flee_target != null:
					var away := global_position - flee_target.global_position
					away.y = 0
					away = away.normalized() if away.length_squared() > 0.001 else Vector3.FORWARD
					goal = global_position + away * 9.0
					moving = true

func distance_to_player() -> float:
	if not is_instance_valid(player):
		return INF
	return global_position.distance_to(player.global_position)

func has_rival() -> bool:
	if rival == null or not is_instance_valid(rival):
		return false
	if rival == self or rival.health <= 0.0 or rival.state == "dead":
		return false
	return rival.rival == self

func _combat_target() -> Node3D:
	if has_rival():
		return rival
	if is_instance_valid(player):
		return player
	return null

func target_node() -> Node3D:
	return _combat_target()

func target_position() -> Vector3:
	var target := _combat_target()
	return target.global_position if target != null else global_position

func target_distance() -> float:
	var target := _combat_target()
	return global_position.distance_to(target.global_position) if target != null else INF

func sight_line_to(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if target == player:
		return sight_line()
	return CombatDamage.clear_line(self, target.global_position + Vector3.UP * 0.8, target)

func engage_rival(other: WastelandEnemy) -> void:
	if other == null or other == self:
		return
	rival = other
	can_see_rival = true
	last_seen = 0.0
	if state in ["idle", "patrol", "alert"]:
		transition("alert")
	elif state == "flee":
		transition("chase")

func _cancel_attack() -> void:
	attack_resolved = true
	attack_dash_speed = 0.0
	if active_telegraph != null and is_instance_valid(active_telegraph):
		active_telegraph.queue_free()
	active_telegraph = null

func _abort_to_idle() -> void:
	if state in ["alert", "chase", "windup", "attack", "recover", "flee"]:
		_cancel_attack()
		transition("idle")

func _drop_rival_reference() -> void:
	var other := rival
	rival = null
	can_see_rival = false
	if other != null and is_instance_valid(other) and other.rival == self:
		other.rival = null
		other.can_see_rival = false
		other._abort_to_idle()

func _end_rival(next: String) -> void:
	_drop_rival_reference()
	if state in ["alert", "chase", "windup", "attack", "recover", "flee"]:
		_cancel_attack()
		transition(next)

func _turn_to_player() -> void:
	if not is_instance_valid(player):
		return
	last_seen = 0.0
	last_seen_pos = player.global_position
	can_see_player = true
	var to_player := player.global_position - global_position
	to_player.y = 0.0
	if to_player.length_squared() > 0.001:
		attack_direction = to_player.normalized()
	attack_target_point = player.global_position
	if state == "chase":
		return
	if state in ["idle", "patrol", "alert", "windup", "attack", "recover", "flee"]:
		_cancel_attack()
		transition("alert")

func _notice_player_in_brawl() -> void:
	if rival == null:
		return
	var other := rival
	rival = null
	can_see_rival = false
	if other != null and is_instance_valid(other) and other.rival == self:
		other.rival = null
		other.can_see_rival = false
		other._turn_to_player()
	_turn_to_player()

func _on_player_damaged(from: Vector3, damage: float, force: Vector3, shield_blocked: bool) -> void:
	player_damaged = true
	var other := rival
	if other != null and is_instance_valid(other):
		rival = null
		can_see_rival = false
		if other.rival == self:
			other.rival = null
			other.can_see_rival = false
			other._abort_to_idle()
		_turn_to_player()
		return
	if state in ["idle", "patrol"]:
		if is_instance_valid(player):
			last_seen = 0.0
			last_seen_pos = player.global_position
			can_see_player = true
			var to_player := player.global_position - global_position
			to_player.y = 0.0
			if to_player.length_squared() > 0.001:
				attack_direction = to_player.normalized()
			attack_target_point = player.global_position
		else:
			attack_direction = global_position - from
			attack_direction.y = 0.0
			if attack_direction.length_squared() > 0.001:
				attack_direction = attack_direction.normalized()
		transition("alert")
		return
	# Light hits interrupt a windup only in its first third; heavy hits (damage >= heavy_fraction
	# of max health or force length >= heavy_force) cancel windup/attack/recover. Shield-blocked
	# hits count as light. Bosses shrug off light hits at any point. Flee is never interrupted.
	var cfg: Dictionary = Infighting.config()
	var heavy_fraction := float(cfg.get("heavy_fraction", 0.15))
	var heavy_force := float(cfg.get("heavy_force", 8.0))
	var windup_share := float(cfg.get("windup_interrupt_share", 0.333))
	var is_heavy := false
	if not shield_blocked:
		is_heavy = damage >= heavy_fraction * max_health or force.length() >= heavy_force
	var boss := is_boss_enemy() or bool(data.get("king", false))
	if state == "windup":
		if boss:
			if is_heavy:
				_interrupt_attack_from(from)
			return
		if is_heavy or state_time < windup_duration() * windup_share:
			_interrupt_attack_from(from)
		return
	if state in ["attack", "recover"]:
		if is_heavy:
			_interrupt_attack_from(from)

func _interrupt_attack_from(from: Vector3) -> void:
	if is_instance_valid(player):
		last_seen = 0.0
		last_seen_pos = player.global_position
		can_see_player = true
		var to_player := player.global_position - global_position
		to_player.y = 0.0
		if to_player.length_squared() > 0.001:
			attack_direction = to_player.normalized()
		attack_target_point = player.global_position
	else:
		attack_direction = global_position - from
		attack_direction.y = 0.0
		if attack_direction.length_squared() > 0.001:
			attack_direction = attack_direction.normalized()
	_cancel_attack()
	transition("alert")

func take_hit_from_enemy(attacker: WastelandEnemy, damage: float, from: Vector3, force := Vector3.ZERO) -> void:
	if attacker == null or attacker == self:
		return
	if attacker is WastelandEnemy and rival == null and attacker.rival == self:
		rival = attacker
		can_see_rival = true
	_enemy_hit_source = attacker
	take_hit(damage, from, force)
	_enemy_hit_source = null

func bark(event: String) -> void:
	var lines: Array = enemy_bark_data.get(enemy_id, {}).get(event, [])
	if lines.is_empty():
		lines = bark_data.get(bark_set, {}).get(event, [])
	if lines.is_empty():
		return
	var other := rival
	var brawling := other != null and is_instance_valid(other) and other.health > 0.0 and other.state != "dead"
	if brawling and event != "death":
		var window := maxf(0.0, float(Infighting.config().get("bark_suppress_seconds", BARK_SUPPRESS_FALLBACK_SECONDS)))
		if bark_clock < bark_suppressed_until:
			return
		bark_suppressed_until = bark_clock + window
		other.bark_suppressed_until = maxf(other.bark_suppressed_until, other.bark_clock + window)
	barked.emit(self, str(lines[rng.randi() % lines.size()]))

func _physics_process(delta: float) -> void:
	var started := Time.get_ticks_usec() if EnemyProfiler.enabled else 0
	_tick(delta)
	if EnemyProfiler.enabled:
		EnemyProfiler.add("total", started)

func _tick(delta: float) -> void:
	var was_flashing := flash_time > 0
	flash_time = maxf(0.0, flash_time - delta)
	if was_flashing and flash_time <= 0:
		_set_hit_flash(false)
	if not is_instance_valid(player):
		return
	if rival != null:
		if not has_rival():
			_end_rival("idle")
		elif Game.vitals().dead or global_position.distance_to(rival.global_position) > Infighting.leash_radius() or global_position.distance_to(player.global_position) > Infighting.player_leave_radius():
			_end_rival("idle")
	if rival != null and has_rival() and not Game.vitals().dead and global_position.distance_to(player.global_position) <= Infighting.player_notice_radius():
		_notice_player_in_brawl()
	var target_position_node := _combat_target()
	var distance_squared := global_position.distance_squared_to(target_position_node.global_position) if target_position_node != null else INF
	# Sweep far actors at 5/10 Hz; close combat, airborne bodies and impacts stay 60 Hz.
	# Each actor has a seeded phase, so wakes do not converge on one physics tick.
	var urgent := state in ["windup", "attack", "recover", "dead"] or hit_pause > 0 or impulse.length_squared() > 0.01 or not is_on_floor()
	var interval := 0.0 if urgent or distance_squared < 144 else (0.1 if distance_squared < 900 else 0.2)
	slept_delta += delta
	ai_clock -= delta
	if interval > 0 and ai_clock > 0:
		return
	delta = slept_delta
	slept_delta = 0
	ai_clock += interval if interval > 0 else -ai_clock
	bark_clock += delta
	if hit_pause > 0:
		hit_pause -= delta
		return
	state_time += delta
	update_elite(delta)
	cooldown = maxf(0, cooldown - delta)
	reaction = move_toward(reaction, 0, delta * 4)
	if hit_react != null:
		hit_react.tick(self, delta)
	if state == "dead":
		if death_fall != null and death_fall.tick(delta):
			return
		model.rotation.z = lerpf(model.rotation.z, 1.45, 1 - exp(-delta * 5))
		model.position.y = lerpf(model.position.y, -0.15, 1 - exp(-delta * 4))
		if state_time > 12:
			queue_free()
		return
	if not is_instance_valid(player):
		return
	var player_distance := global_position.distance_to(player.global_position)
	var distance := global_position.distance_to(rival.global_position) if has_rival() else player_distance
	moving = false
	goal = global_position
	sense_clock -= delta
	if sense_clock <= 0:
		sense_clock = (0.2 if player_distance < 12 else 0.4) + rng.randf() * 0.08
		var sight := float(data.sight_range) * (0.4 if behaviour == "ambusher" and state == "idle" else 1.0)
		if player_distance < sight and not Game.vitals().dead and navigation.allow_sight_query():
			can_see_player = sight_line()
		if player_distance < sight and not Game.vitals().dead and can_see_player:
			last_seen = 0
			last_seen_pos = player.global_position
			if Game.vitals().health > 30:
				low_health_barked = false
			elif not low_health_barked and state not in ["idle", "patrol", "alert"]:
				bark("player_low_health")
				low_health_barked = true
			if state in ["idle", "patrol"] and not has_rival():
				transition("alert")
		else:
			last_seen += sense_clock
	if not has_rival() and Game.vitals().dead and state in ["alert", "windup", "attack", "recover", "flee"]:
		_abort_to_idle()
	if not has_rival() and state in ["chase", "flee"] and (Game.vitals().dead or last_seen > 8 or distance > float(data.sight_range) * 2):
		transition("idle")
	if hsm:
		if can_see_player:
			last_seen_pos = player.global_position
		var bb: Blackboard = hsm.blackboard
		var bb_target := _combat_target()
		bb.set_var("target", bb_target if bb_target != null else player)
		bb.set_var("rival", has_rival())
		bb.set_var("last_seen_pos", last_seen_pos)
		bb.set_var("path", path)
		bb.set_var("timers", {"cooldown": cooldown, "sense": sense_clock, "path": path_clock})
		bb.set_var("distance", distance)
		bb.set_var("can_see_player", can_see_player)
		bb.set_var("state_time", state_time)
		if state != "dead":
			var ai_started := Time.get_ticks_usec() if EnemyProfiler.enabled else 0
			hsm.update(delta)
			if EnemyProfiler.enabled:
				EnemyProfiler.add("ai", ai_started)
		if fx_script:
			_refresh_weak_point_fx()
	var direction := Vector3.ZERO
	path_clock -= delta
	if moving and navigation.ready_for_paths:
		if path_clock <= 0 and navigation.allow_path_query():
			path_clock = (0.35 if distance < 12 else (0.65 if distance < 30 else 1.2)) + rng.randf() * 0.15
			var path_started := Time.get_ticks_usec() if EnemyProfiler.enabled else 0
			path = navigation.route(global_position, goal)
			if EnemyProfiler.enabled:
				EnemyProfiler.add("path", path_started)
			path_index = 1 if path.size() > 1 else 0
		while path_index < path.size() and Vector2(path[path_index].x - position.x, path[path_index].z - position.z).length() < 0.45:
			path_index += 1
		if path_index < path.size():
			direction = path[path_index] - global_position
			direction.y = 0
			direction = direction.normalized()
	var speed := float(data.move_speed) * (0.3 if state == "patrol" else 1.0)
	var dash := Vector3.ZERO
	if state == "attack" and attack_dash_speed > 0.0:
		dash = attack_direction * attack_dash_speed
	velocity.x = direction.x * speed + dash.x + impulse.x
	velocity.z = direction.z * speed + dash.z + impulse.z
	impulse = impulse.move_toward(Vector3.ZERO, delta * 14)
	velocity.y = -1 if is_on_floor() else velocity.y - delta * 9.8
	var facing := attack_direction if state in ["windup", "attack", "recover"] else direction
	if facing.length_squared() > 0.1:
		model.rotation.y = lerp_angle(model.rotation.y, atan2(-facing.x, -facing.z), 1 - exp(-delta * 10))
	var before := global_position
	if direction.length_squared() > 0.01 or dash.length_squared() > 0.01 or impulse.length_squared() > 0.01 or not is_on_floor():
		var movement_started := Time.get_ticks_usec() if EnemyProfiler.enabled else 0
		# move_and_slide integrates a fixed physics delta internally. Scale its
		# swept velocity for elapsed LOD time, then restore metres/second.
		var step_scale := delta / get_physics_process_delta_time()
		velocity *= step_scale
		move_and_slide()
		velocity /= step_scale
		if EnemyProfiler.enabled:
			EnemyProfiler.add("movement", movement_started)
	animation_clock += delta
	animation_distance += Vector2(global_position.x - before.x, global_position.z - before.z).length()
	if distance < 12 or ((state not in ["idle", "alert"] or reaction > 0 or (hit_react != null and hit_react.active)) and animation_clock >= (0.1 if distance < 30 else 0.2)):
		var rig_started := Time.get_ticks_usec() if EnemyProfiler.enabled else 0
		animate(animation_clock, animation_distance)
		if EnemyProfiler.enabled:
			EnemyProfiler.add("rig", rig_started)
		animation_clock = 0
		animation_distance = 0

func strike() -> void:
	cooldown = attack_interval()
	Game.sfx("enemy_attack", global_position)
	var target := _combat_target()
	if target == null:
		return
	if behaviour == "thrower":
		var projectile := EnemyDebris.new()
		projectile.player = player
		projectile.target = target
		projectile.attacker = self
		var base_damage := float(data.damage)
		projectile.damage = base_damage * Infighting.damage_scale() if target != player else base_damage
		projectile.elite = elite.duplicate(true)
		get_parent().add_child(projectile)
		projectile.global_position = global_position + Vector3.UP * minf(float(data.body.height), 1.6) + attack_direction * 0.6
		var aim := target.global_position + Vector3.UP * 0.8
		var flight := clampf(projectile.global_position.distance_to(aim) / 10.0, 0.6, 1.4)
		projectile.velocity = (aim - projectile.global_position) / flight + Vector3.UP * 4.9 * flight
		return
	var offset := target.global_position - global_position
	if offset.length() <= float(data.attack_range) + 0.25 and attack_direction.dot(offset.normalized()) > 0.3 and sight_line_to(target):
		if target != player:
			_hurt_rival(target as WastelandEnemy, _capped_damage(float(data.damage)), 5 if behaviour == "brute" else 2)
		elif CombatDamage.hurt_player(player, _capped_damage(float(data.damage)), global_position, 5 if behaviour == "brute" else 2):
			EliteAffixes.on_hit(player, elite, global_position)

func attack_names() -> Array[String]:
	if data.has("attacks") and data.attacks is Array:
		var names: Array[String] = []
		for attack in data.attacks:
			if attack is Dictionary:
				var attack_name := str(attack.get("name", "attack"))
				if not attack_name.is_empty():
					names.append(attack_name)
		if not names.is_empty():
			return names
	return ["attack"]

func attack_data(attack_name: String) -> Dictionary:
	if not data.has("attacks") or not data.attacks is Array:
		return {}
	for attack in data.attacks:
		if attack is Dictionary and str(attack.get("name", "")) == attack_name:
			return attack as Dictionary
	return {}

func choose_attack(distance: float) -> String:
	var names := attack_names()
	if names.is_empty():
		return "attack"
	var eligible: Array[String] = []
	var longest_name := names[0]
	var longest_range := -1.0
	for attack_name in names:
		var attack := attack_data(attack_name)
		var reach := float(attack.get("range", data.attack_range))
		if reach > longest_range:
			longest_range = reach
			longest_name = attack_name
		if distance <= reach + 0.05:
			eligible.append(attack_name)
	if eligible.is_empty():
		return longest_name
	var pick: String = eligible[attack_cursor % eligible.size()]
	attack_cursor += 1
	return pick

func can_attack_now(distance := -1.0) -> bool:
	if cooldown > 0.0:
		return false
	if has_rival():
		if target_distance() > float(data.sight_range) * 1.5:
			return false
	elif not can_see_player:
		return false
	var d := distance if distance >= 0.0 else target_distance()
	for attack_name in attack_names():
		var attack := attack_data(attack_name)
		var reach := float(attack.get("range", data.attack_range))
		if d <= reach + 0.05:
			return true
	return false

func begin_attack(attack_name: String) -> bool:
	if attack_data(attack_name).is_empty() and attack_name != "attack":
		return false
	next_attack = attack_name
	transition("windup")
	return true

func windup_duration() -> float:
	var attack := attack_data(current_attack)
	if not attack.is_empty():
		return maxf(float(attack.get("windup", data.windup)), 0.1)
	return maxf(float(data.windup), 0.1)

func active_duration() -> float:
	var attack := attack_data(current_attack)
	if not attack.is_empty():
		return maxf(float(attack.get("active", 0.15)), 0.05)
	return 0.15

func recover_duration() -> float:
	var attack := attack_data(current_attack)
	if not attack.is_empty():
		return maxf(float(attack.get("recover", 0.25)), 0.1)
	return maxf(0.25, attack_interval() * 0.45)

func phase_number() -> int:
	return 1

func on_windup(attack: String, duration: float) -> void:
	if active_telegraph != null and is_instance_valid(active_telegraph):
		active_telegraph.queue_free()
	active_telegraph = null
	var node: Variant = _fx_call("telegraph", [model, attack, duration])
	if node is Node3D:
		active_telegraph = node

func on_strike(attack: String) -> void:
	if attack_data(attack).is_empty():
		strike()
	else:
		_begin_data_attack(attack)

func _reset_attack_state() -> void:
	attack_origin = global_position
	attack_resolved = true
	attack_prev_radius = 0.0
	attack_dash_speed = 0.0

func _begin_data_attack(attack_name: String) -> void:
	var attack := attack_data(attack_name)
	var config: Dictionary = preload("res://scripts/enemies/attack_shapes.gd").config(enemy_id, attack_name, attack, str(data.body.build))
	var shape := str(config.get("shape", "arc"))
	var reach := float(attack.get("range", data.attack_range))
	cooldown = attack_interval()
	attack_origin = global_position
	attack_resolved = false
	attack_prev_radius = float(config.get("start_radius", 0.4))
	attack_dash_speed = 0.0
	Game.sfx("enemy_attack", global_position)
	if bool(config.get("moving", false)) and shape in ["leap", "line"]:
		var target := attack_target_point if shape == "leap" else attack_origin + attack_direction * reach
		var dir := Vector3(target.x - global_position.x, 0, target.z - global_position.z)
		if dir.length_squared() > 0.01:
			attack_direction = dir.normalized()
		var distance_to_target := dir.length()
		var move_distance := distance_to_target if shape == "leap" else reach
		attack_dash_speed = move_distance / maxf(active_duration(), 0.05)
		if attack_target_point != attack_origin and _combat_target() != null and shape == "leap":
			attack_target_point = Vector3(attack_target_point.x, global_position.y, attack_target_point.z)
	match shape:
		"arc", "line", "leap":
			_resolve_immediate_attack(attack, config, shape, reach)
		"projectile":
			_spawn_attack_projectiles(attack, config, reach)
		"ring":
			pass

func _resolve_immediate_attack(attack: Dictionary, config: Dictionary, shape: String, reach: float) -> void:
	attack_resolved = true
	if _combat_target() == null:
		return
	var hit := false
	match shape:
		"arc":
			hit = _arc_hits(attack_origin, attack_direction, reach, float(config.get("arc", 90.0)))
		"line":
			hit = _line_hits(attack_origin, attack_direction, reach, float(config.get("width", 1.5)))
		"leap":
			hit = _leap_hits(attack_target_point, float(config.get("radius", 2.4)))
	if hit:
		_hurt_from_attack(attack, float(config.get("strength", 2.0)))

func _update_data_attack(state_time_value: float) -> void:
	var attack := attack_data(current_attack)
	if attack.is_empty() or attack_resolved:
		return
	var config: Dictionary = preload("res://scripts/enemies/attack_shapes.gd").config(enemy_id, current_attack, attack, str(data.body.build))
	var shape := str(config.get("shape", "arc"))
	var reach := float(attack.get("range", data.attack_range))
	var active := active_duration()
	var progress := clampf(state_time_value / active, 0.0, 1.0)
	if shape == "ring":
		var radius := lerpf(float(config.get("start_radius", 0.4)), reach, progress)
		var ring_target := _combat_target()
		var offset := ring_target.global_position - attack_origin if ring_target != null else Vector3.ZERO
		offset.y = 0.0
		if offset.length() <= radius:
			attack_resolved = true
			attack_prev_radius = radius
			var jump_height := float(config.get("jump_height", 0.35))
			if ring_target != null and ring_target.global_position.y - attack_origin.y <= jump_height:
				_hurt_from_attack(attack, float(config.get("strength", 2.0)))
	elif shape == "projectile" and progress >= 1.0:
		attack_resolved = true
		if _projectile_hits(attack, config, attack_origin, attack_direction, attack_target_point, reach):
			_hurt_from_attack(attack, float(config.get("strength", 2.0)))

func is_boss_enemy() -> bool:
	return behaviour == "boss" or enemy_id == "bell_warden" or bool(data.get("boss", false))

func _capped_damage(raw_damage: float) -> float:
	var limit := 55.0 if is_boss_enemy() else 40.0
	return minf(raw_damage, limit)

func _hurt_from_attack(attack: Dictionary, strength := 2.0) -> bool:
	if has_rival():
		return _hurt_rival(rival, _capped_damage(float(attack.get("damage", data.damage))), strength)
	if not is_instance_valid(player):
		return false
	var damage := _capped_damage(float(attack.get("damage", data.damage)))
	if CombatDamage.hurt_player(player, damage, global_position, strength):
		EliteAffixes.on_hit(player, elite, global_position)
		return true
	return false

func _hurt_rival(target: WastelandEnemy, damage: float, strength := 2.0) -> bool:
	if target == null or not is_instance_valid(target) or target == self or target.health <= 0.0:
		return false
	var scaled := damage * Infighting.damage_scale()
	if scaled <= 0.0:
		return false
	target.take_hit_from_enemy(self, scaled, global_position, attack_direction * strength)
	return true

func _arc_hits(origin: Vector3, direction: Vector3, reach: float, arc_degrees: float) -> bool:
	var target := _combat_target()
	if target == null or not sight_line_to(target):
		return false
	var offset := target.global_position - origin
	offset.y = 0.0
	if offset.length() > reach + 0.05 or offset.length_squared() < 0.0001:
		return false
	if absf(target.global_position.y - origin.y) > 2.5:
		return false
	var half_arc := deg_to_rad(clampf(arc_degrees, 5.0, 360.0) * 0.5)
	return direction.dot(offset.normalized()) >= cos(half_arc)

func _line_hits(origin: Vector3, direction: Vector3, reach: float, width: float) -> bool:
	var target := _combat_target()
	if target == null or not sight_line_to(target):
		return false
	var offset := target.global_position - origin
	offset.y = 0.0
	if absf(target.global_position.y - origin.y) > 2.5:
		return false
	var along := offset.dot(direction)
	if along < -0.1 or along > reach + 0.05:
		return false
	var lateral := absf(offset.x * direction.z - offset.z * direction.x)
	return lateral <= width * 0.5

func _leap_hits(target_point: Vector3, radius: float) -> bool:
	var target := _combat_target()
	if target == null:
		return false
	var offset := target.global_position - target_point
	offset.y = 0.0
	return offset.length() <= radius

func _projectile_hits(attack: Dictionary, config: Dictionary, origin: Vector3, direction: Vector3, target_point: Vector3, reach: float) -> bool:
	var target := _combat_target()
	if target == null:
		return false
	if bool(config.get("targeted", false)):
		var offset := target.global_position - target_point
		offset.y = 0.0
		return offset.length() <= float(config.get("radius", 1.8))
	var count := maxi(1, int(config.get("fan", 1)))
	var spread := float(config.get("spread", 0.0))
	var width := float(config.get("width", 0.55))
	if sight_line_to(target) == false:
		return false
	for index in count:
		var angle := (index - (count - 1) * 0.5) * spread
		var fan_dir := direction.rotated(Vector3.UP, angle)
		var offset := target.global_position - origin
		offset.y = 0.0
		var along := offset.dot(fan_dir)
		if along < -0.1 or along > reach + 0.05:
			continue
		var lateral := absf(offset.x * fan_dir.z - offset.z * fan_dir.x)
		if lateral <= width * 0.5:
			return true
	return false

func _spawn_attack_projectiles(attack: Dictionary, config: Dictionary, reach: float) -> void:
	if _combat_target() == null:
		return
	var parent_node := get_parent() as Node3D
	if parent_node == null:
		parent_node = self
	var tint := Color(str(data.body.accent)) if data.body.has("accent") else Color(1.0, 0.72, 0.25)
	var height := float(data.body.height)
	var start := global_position + Vector3.UP * minf(height * 0.6, 2.2)
	var travel := active_duration()
	if bool(config.get("targeted", false)):
		var target := Vector3(attack_target_point.x, attack_target_point.y + 0.1, attack_target_point.z)
		var bolt := EnemyBolt.new()
		bolt.from = start
		bolt.to = target
		bolt.travel = travel
		bolt.arc_height = float(config.get("arc_height", 1.2))
		bolt.tint = tint
		parent_node.add_child(bolt)
		return
	var count := maxi(1, int(config.get("fan", 1)))
	var spread := float(config.get("spread", 0.0))
	for index in count:
		var angle := (index - (count - 1) * 0.5) * spread
		var fan_dir := attack_direction.rotated(Vector3.UP, angle)
		var bolt := EnemyBolt.new()
		bolt.from = start
		bolt.to = global_position + fan_dir * reach + Vector3.UP * minf(height * 0.5, 1.8)
		bolt.travel = travel
		bolt.arc_height = float(config.get("arc_height", 0.2))
		bolt.tint = tint
		parent_node.add_child(bolt)

func _weak_exposed_spec() -> String:
	var spec: Variant = data.get("weak_point", {})
	if spec is Dictionary:
		var exposed_value: Variant = (spec as Dictionary).get("exposed", "always")
		if exposed_value is bool:
			return "always" if exposed_value else "never"
		return str(exposed_value)
	return "always"

func _weak_point_exposed_now() -> bool:
	var exposed := _weak_exposed_spec()
	if exposed == "always":
		return true
	if exposed == "never":
		return false
	if exposed.begins_with("after:"):
		var attack_name := exposed.substr(6)
		return current_attack == attack_name and state in ["windup", "attack", "recover"]
	if exposed.begins_with("phase:"):
		return phase_number() >= int(exposed.substr(6))
	return false

func weak_point_multiplier(point: Vector3) -> float:
	if point == Vector3.INF or not data.has("weak_point") or model == null:
		return 1.0
	var weak := model.find_child("weak_point", true, false) as Node3D
	if weak == null or not weak.is_visible_in_tree():
		return 1.0
	if not _weak_point_exposed_now():
		return 1.0
	var spec: Variant = data.weak_point
	var multiplier := 1.0
	if spec is Dictionary:
		multiplier = float((spec as Dictionary).get("multiplier", 1.0))
	elif spec is float or spec is int:
		multiplier = float(spec)
	if point.distance_to(weak.global_position) <= 0.45:
		return multiplier
	return 1.0

func _resolve_fx_script() -> Script:
	var names: Array[String] = []
	var requested := str(data.get("death_fx", ""))
	if not requested.is_empty():
		names.append(requested)
	var id_class := str(enemy_id).to_pascal_case().replace(" ", "") + "Fx"
	if not id_class in names:
		names.append(id_class)
	if not requested.is_empty() and not requested.ends_with("Fx"):
		var cap_class := requested.to_pascal_case().replace(" ", "") + "Fx"
		if not cap_class in names:
			names.append(cap_class)
	for class_name_value in names:
		var script := _find_script_class(class_name_value)
		if script != null and (_script_has_method(script, "telegraph") or _script_has_method(script, "weak_point_glow") or _script_has_method(script, "hit_spark") or _script_has_method(script, "death")):
			return script
	return null

func _fx_call(method_name_value: String, args: Array) -> Variant:
	if fx_script == null:
		return null
	if not _script_has_method(fx_script, method_name_value):
		return null
	return fx_script.callv(method_name_value, args)

func _refresh_weak_point_fx(force := false) -> void:
	if fx_script == null:
		return
	var exposed := _weak_point_exposed_now()
	if not force and exposed == weak_point_exposed and last_weak_glow_exposed == exposed:
		return
	weak_point_exposed = exposed
	last_weak_glow_exposed = exposed
	_fx_call("weak_point_glow", [model, exposed])

func on_death_fx() -> void:
	var requested := str(data.get("death_fx", ""))
	if requested.is_empty():
		return
	var names: Array[String] = [requested]
	var id_class := str(enemy_id).to_pascal_case().replace(" ", "") + "Fx"
	if id_class != requested:
		names.append(id_class)
	if not requested.ends_with("Fx") and requested.to_pascal_case() + "Fx" != requested:
		names.append(requested.to_pascal_case() + "Fx")
	for class_name_value in names:
		var script := _find_script_class(class_name_value)
		if script == null:
			continue
		if not _script_has_method(script, "death"):
			continue
		_invoke_death_fx(script)
		return

func _find_script_class(class_name_value: String) -> Script:
	for entry in ProjectSettings.get_global_class_list():
		if str(entry.get("class", "")) == class_name_value:
			return load(str(entry.get("path", ""))) as Script
	for folder in ["res://scripts/enemies/fx/", "res://scripts/enemies/types/", "res://scripts/combat/", "res://scripts/"]:
		var path: String = str(folder) + class_name_value + ".gd"
		if ResourceLoader.exists(path):
			return load(path) as Script
	return null

func _script_has_method(script: Script, method_name_value: String) -> bool:
	for method in script.get_script_method_list():
		if str(method.get("name", "")) == method_name_value:
			return true
	return false

func _invoke_death_fx(script: Script) -> void:
	var arg_count := 0
	for method in script.get_script_method_list():
		if str(method.get("name", "")) == "death":
			arg_count = (method.get("args", []) as Array).size()
			break
	if arg_count <= 0:
		script.call("death")
	elif arg_count == 1:
		script.call("death", self)
	elif arg_count == 2:
		var parent_node: Node3D = get_parent() as Node3D
		if parent_node == null:
			parent_node = self
		script.call("death", parent_node, Transform3D(Basis(), global_position))
	else:
		script.call("death", get_parent(), Transform3D(Basis(), global_position), data)

func _incoming_element() -> String:
	if not is_instance_valid(player):
		return ""
	var holder := player.get_node_or_null("PlayerCombat")
	if holder:
		for key in ["element", "attack_element", "damage_element"]:
			var value: Variant = holder.get(key)
			if value != null and str(value) != "":
				return str(value)
	for key in ["element", "attack_element", "damage_element"]:
		var value: Variant = player.get(key)
		if value != null and str(value) != "":
			return str(value)
	return ""

func take_hit(damage: float, from: Vector3, force := Vector3.ZERO, point: Variant = Vector3.INF, element := "") -> void:
	if health <= 0 or damage <= 0:
		return
	if point is String:
		element = str(point)
		point = Vector3.INF
	if element == "":
		element = _incoming_element()
	if element != "" and element == str(data.get("weakness", "")):
		damage *= 1.5
	var weak_hit := false
	var contact_point := global_position + Vector3.UP * minf(float(data.body.height), 1.8) * 0.55
	if point is Vector3 and point != Vector3.INF:
		contact_point = point as Vector3
		var weak_multiplier := weak_point_multiplier(contact_point)
		if weak_multiplier > 1.0:
			weak_hit = true
			damage *= weak_multiplier
	since_hit = 0
	var shield_blocked := false
	if shield > 0:
		var blocked := minf(shield, damage)
		shield -= blocked
		damage -= blocked
		shield_blocked = blocked > 0.0
		Game.sfx("hit_block", global_position)
		if effect_visual:
			effect_visual.visible = shield > 0
		if state in ["idle", "patrol"]:
			transition("alert")
		if damage <= 0:
			if _enemy_hit_source == null:
				_on_player_damaged(from, damage, force, true)
			return
	if _enemy_hit_source == null:
		_on_player_damaged(from, damage, force, shield_blocked)
	if elite.get("effect") == "armored":
		damage -= minf(float(elite.effect_value), damage * 0.8)
	if _enemy_hit_source != null and Infighting.is_encounter_member(self):
		var floor_health := Infighting.encounter_health_floor()
		if health - damage < floor_health:
			damage = maxf(0.0, health - floor_health)
		if damage <= 0.0:
			reaction = 0.65
			flash_time = FLASH_SECONDS
			_set_hit_flash(true)
			return
	var taken := minf(health, damage)
	health -= taken
	impulse += force
	if hit_react != null:
		hit_react.trigger(self, taken, from, force, weak_hit)
	reaction = 0.65
	flash_time = FLASH_SECONDS
	_set_hit_flash(true)
	damaged.emit(self, taken)
	Game.sfx("enemy_hurt", global_position)
	var spark_parent := get_parent() as Node3D
	if spark_parent == null:
		spark_parent = self
	var spark_node: Variant = _fx_call("hit_spark", [spark_parent, contact_point, weak_hit])
	last_hit_spark = spark_node as Node3D if spark_node is Node3D else null
	if health <= 0:
		transition("dead")
		death_fall = DeathFall.start(self, from)
		if elite_nameplate:
			elite_nameplate.hide()
		if elite.get("effect") == "explosive_death":
			make_effect_visual(3.0, Color(str(elite.tint)))
		bark("death")
		Game.sfx("enemy_death", global_position)
		set_collision_layer_value(2, false)
		set_collision_mask_value(1, false)
		set_collision_mask_value(2, false)
		_drop_rival_reference()
		on_death_fx()
		if player_damaged:
			drop_loot()
			died.emit(self)
		else:
			uncredited_death = true
			Infighting.on_uncredited_death(self)
	else:
		bark("hurt")
		if state in ["idle", "patrol"]:
			attack_direction = (from - global_position).normalized()
			transition("alert")

func drop_loot() -> void:
	var loot_rng := RandomNumberGenerator.new()
	loot_rng.seed = hash(spawn_uid + ":loot")
	for entry: Dictionary in data.get("loot", []):
		if loot_rng.randf() >= loot_chance(float(entry.chance)):
			continue
		var pickup := Pickup.create(str(entry.id), loot_rng.randi_range(int(entry.count[0]), int(entry.count[1])))
		get_parent().get_parent().add_child(pickup)
		pickup.global_position = global_position + Vector3(loot_rng.randf_range(-0.4, 0.4), 0, loot_rng.randf_range(-0.4, 0.4))
		var terrain := get_parent().get_parent().get_node_or_null("Terrain") as Terrain3D
		if terrain:
			pickup.global_position.y = terrain.data.get_height(pickup.global_position)

func _relative_to(node: Node3D, ancestor: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var current: Node = node
	while current != null and current != ancestor:
		if current is Node3D:
			t = (current as Node3D).transform * t
		current = current.get_parent()
	return t

func _collect_foot_support_points() -> Dictionary:
	var result := {}
	for part_name in FOOT_PART_NAMES:
		var part := parts.get(part_name) as Node3D
		if part == null:
			continue
		var meshes: Array = []
		if part is MeshInstance3D:
			meshes.append(part)
		meshes.append_array(part.find_children("*", "MeshInstance3D", true, false))
		var by_yz := {}
		for node in meshes:
			var mesh_instance := node as MeshInstance3D
			if mesh_instance == null or mesh_instance.mesh == null:
				continue
			var to_part := _relative_to(mesh_instance, part)
			for surface in mesh_instance.mesh.get_surface_count():
				var arrays := mesh_instance.mesh.surface_get_arrays(surface)
				var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				for vertex in vertices:
					var local: Vector3 = to_part * vertex
					var key := Vector2i(roundi(local.y * 1000.0), roundi(local.z * 1000.0))
					if not by_yz.has(key):
						by_yz[key] = local
		if by_yz.is_empty():
			continue
		var flat := PackedVector2Array()
		for key in by_yz:
			var point: Vector3 = by_yz[key]
			flat.append(Vector2(point.y, point.z))
		var hull := Geometry2D.convex_hull(flat)
		var support := PackedVector3Array()
		var seen := {}
		for hull_point in hull:
			var key := Vector2i(roundi(hull_point.x * 1000.0), roundi(hull_point.y * 1000.0))
			if by_yz.has(key) and not seen.has(key):
				seen[key] = true
				support.append(by_yz[key])
		if not support.is_empty():
			result[part_name] = support
	return result

func _seat_feet_on_ground() -> void:
	if foot_support_points.is_empty():
		return
	var lowest := INF
	var lowest_x := 0.0
	var lowest_z := 0.0
	for part_name in foot_support_points:
		var part := parts.get(part_name) as Node3D
		if part == null:
			continue
		var xform := part.global_transform
		for point in foot_support_points[part_name]:
			var world: Vector3 = xform * point
			if world.y < lowest:
				lowest = world.y
				lowest_x = world.x
				lowest_z = world.z
	if lowest == INF:
		return
	var ground := global_position.y
	if not is_instance_valid(foot_terrain):
		var holder := get_parent()
		if holder != null and holder.get_parent() != null:
			foot_terrain = holder.get_parent().get_node_or_null("Terrain") as Terrain3D
	if is_instance_valid(foot_terrain) and foot_terrain.data != null:
		ground = float(foot_terrain.data.get_height(Vector3(lowest_x, 0.0, lowest_z)))
	model.position.y += ground - lowest

func animate(delta: float, distance: float) -> void:
	idle_phase += delta
	phase += distance * 5
	var gait := clampf(distance / maxf(delta, 0.001) / float(data.move_speed), 0, 1)
	var s := sin(phase)
	var calm := clampf(1.0 - gait * 2.0, 0.0, 1.0)
	var breath := sin(idle_phase * 1.7)
	var head_yaw := 0.0
	if calm > 0.0 and is_instance_valid(player):
		var to_player := model.global_transform.basis.inverse() * (player.global_position - global_position)
		if Vector2(to_player.x, to_player.z).length_squared() > 0.01:
			head_yaw = clampf(atan2(-to_player.x, -to_player.z), -0.75, 0.75) * calm
	var charge := clampf(state_time / windup_duration(), 0, 1) if state == "windup" else 0.0
	var swing := 1.0 - clampf(state_time / maxf(active_duration(), 0.15), 0, 1) if state == "attack" else 0.0
	pose("torso", Vector3(-gait * 0.14 + charge * 0.25 - swing * 0.45 + reaction + breath * 0.012 * calm, s * gait * 0.08, 0))
	pose("neck", Vector3(charge * 0.08 + breath * 0.008 * calm, head_yaw * 0.45, 0))
	pose("head", Vector3(-charge * 0.25 - reaction * 0.5 + breath * 0.015 * calm, -s * gait * 0.06 + head_yaw, 0))
	pose("thigh_l", Vector3(s * gait * 0.65, 0, 0))
	pose("thigh_r", Vector3(-s * gait * 0.65, 0, 0))
	pose("shin_l", Vector3(-maxf(0, cos(phase - 0.3)) * gait * 0.8, 0, 0))
	pose("shin_r", Vector3(-maxf(0, -cos(phase - 0.3)) * gait * 0.8, 0, 0))
	pose("arm_l", Vector3(-s * gait * 0.5 + charge * 1.5 - swing * 1.1, 0, -charge * 0.3))
	pose("arm_r", Vector3(s * gait * 0.5 + charge * 2.0 - swing * 1.4, 0, charge * 0.35))
	pose("fore_l", Vector3(0.15 + charge * 0.6 + sin(phase - 0.5) * gait * 0.2, 0, 0))
	pose("fore_r", Vector3(0.15 + charge * 0.8 - sin(phase - 0.5) * gait * 0.2, 0, 0))
	pose("tail", Vector3(0, sin(phase - 0.7) * 0.2, 0))
	model.position.y = -absf(s) * gait * 0.035 + breath * 0.006 * calm
	if data.body.build in ["quadruped", "crawler"]:
		# Low creatures load their hindquarters and bare the jaw before a bite.
		pose("torso", Vector3(charge * 0.16 - swing * 0.25 + reaction * 0.4 + breath * 0.008 * calm, s * gait * 0.06, 0))
		pose("head", Vector3(charge * 0.35 - swing * 0.5 + breath * 0.01 * calm, head_yaw, 0))
		pose("arm_l", Vector3(-s * gait * 0.5 - charge * 0.2 + swing * 0.4, 0, 0))
		pose("arm_r", Vector3(s * gait * 0.5 - charge * 0.2 + swing * 0.4, 0, 0))
		model.position.y -= charge * 0.09
	if str(data.body.build) == FOOT_SEAT_BUILD:
		_seat_feet_on_ground()

func pose(key: String, rotation_offset: Vector3) -> void:
	if not parts.has(key):
		return
	var part: Node3D = parts[key]
	var rest: Transform3D = part.get_meta("rest")
	if hit_react != null:
		rotation_offset += hit_react.pose_offset(key)
	part.transform = Transform3D(rest.basis * Basis.from_euler(rotation_offset), rest.origin)

func tinted_mesh(original: Mesh) -> ArrayMesh:
	var key := "%s:%s:%s" % [enemy_id, elite.get("id", ""), original.get_rid()]
	if tinted_meshes.has(key):
		return tinted_meshes[key]
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for index in original.get_surface_count():
		var arrays := original.surface_get_arrays(index)
		var source_material := original.surface_get_material(index) as StandardMaterial3D
		var color := Color(str(data.body.color))
		var family := 0.0
		var roughness := 0.95
		if source_material:
			var material_name := source_material.resource_name.to_lower()
			family = material_family(material_name, source_material.metallic)
			roughness = source_material.roughness
			var tint := Color(str(data.body.accent if "accent" in material_name else data.body.color))
			var mix_amount := 0.35 if family in [0.0, 1.0, 2.0] else 0.06
			color = source_material.albedo_color.lerp(tint, mix_amount)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		for vertex_index in indices:
			surface.set_color((color * (colors[vertex_index] if not colors.is_empty() else Color.WHITE)).srgb_to_linear())
			surface.set_uv(Vector2(family, roughness))
			surface.set_normal(normals[vertex_index])
			surface.add_vertex(vertices[vertex_index])
	surface.index()
	var importer := ImporterMesh.new()
	importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, surface.commit_to_arrays())
	importer.generate_lods(25.0, 60.0, [])
	var result := importer.get_mesh()
	tinted_meshes[key] = result
	return result

func loot_chance(base: float) -> float:
	return clampf(base * float(elite.get("loot_bonus", 1.0)), 0, 1)

func attack_interval() -> float:
	var frenzy := 0.0
	if elite.get("effect") == "frenzied":
		frenzy = clampf(float(elite.effect_value) / 100, 0, 0.75) * clampf(combat_time / 10, 0, 1)
	# Frenzy speeds recovery/cooldown, never shortens the advertised windup.
	return float(data.attack_cooldown) * (1 - frenzy)

func update_elite(delta: float) -> void:
	if elite.is_empty():
		return
	if health <= 0:
		if elite.get("effect") == "explosive_death" and not exploded:
			if effect_visual:
				effect_visual.scale = Vector3.ONE * (0.92 + sin(state_time * 30) * 0.08)
			if state_time >= 0.75:
				exploded = true
				if effect_visual:
					effect_visual.queue_free()
					effect_visual = null
				Game.sfx("hit_metal", global_position)
				if is_instance_valid(player) and global_position.distance_to(player.global_position) <= 3 and sight_line():
					CombatDamage.hurt_player(player, float(elite.effect_value), global_position, 6)
		return
	since_hit += delta
	combat_time = combat_time + delta if state not in ["idle", "patrol", "flee"] else 0.0
	if elite.get("effect") == "regenerating" and since_hit >= 3:
		health = minf(max_health, health + float(elite.effect_value) * delta)

func make_effect_visual(radius: float, tint: Color) -> void:
	effect_visual = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2
	sphere.radial_segments = 16
	sphere.rings = 8
	effect_visual.mesh = sphere
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(tint, 0.16)
	material.emission_enabled = true
	material.emission = tint
	material.emission_energy_multiplier = 0.6
	effect_visual.material_override = material
	effect_visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(effect_visual)
	effect_visual.position.y = float(data.body.height) * 0.5 if shield > 0 else 0.15

func sight_line() -> bool:
	var started := Time.get_ticks_usec() if EnemyProfiler.enabled else 0
	var clear := CombatDamage.clear_line(self, player.global_position + Vector3.UP * 0.8, player)
	if EnemyProfiler.enabled:
		EnemyProfiler.add("sight", started)
	return clear

func material_family(label: String, metallic: float) -> float:
	if "lens" in label or "eyes" in label:
		return 4
	if "bone" in label or "teeth" in label:
		return 5
	if "skin" in label or "sinew" in label or "hide" in label or "ribs" in label or data.body.build in ["quadruped", "crawler"]:
		return 2
	if metallic > 0.3 or "metal" in label or "plate" in label or "grille" in label or "buckle" in label:
		return 1
	if "leather" in label or "boot" in label or "glove" in label or "sole" in label or "strap" in label or "hair" in label:
		return 3
	return 0
