class_name WastelandEnemy
extends CharacterBody3D

signal damaged(enemy, amount)
signal died(enemy)
signal barked(enemy, text: String)
signal state_changed(enemy, state)

static var bark_data: Dictionary = {}
static var enemy_bark_data: Dictionary = {}
static var wear_textures := {}
static var tinted_meshes := {}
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

func configure(entry: Dictionary, uid: String, target: CharacterBody3D, nav: EnemyNavigation) -> void:
	data = entry.duplicate(true)
	enemy_id = str(data.id)
	display_name = str(data.name)
	elite = data.get("elite", {})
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
	# Keep material families in a single surface per joint, rather than washing
	# skin, cloth, glass and rust into one flat material.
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
		visual.visibility_range_end = 70
		visual.mesh = tinted_mesh(visual.mesh)
		visual.material_override = material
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
		elite_nameplate.font_size = 24
		elite_nameplate.outline_size = 5
		elite_nameplate.pixel_size = 0.003
		elite_nameplate.modulate = Color(str(elite.tint)).lightened(0.35)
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
	_build_ai()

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
			if is_instance_valid(player):
				attack_direction = (player.global_position - global_position).normalized()
				attack_direction.y = 0
				attack_direction = attack_direction.normalized()
			current_attack = choose_attack(distance_to_player())
			bark("attack")
			on_windup(current_attack, maxf(float(data.windup), 0.1))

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
			if state_time >= 0.45:
				transition("chase")
		"windup":
			if state_time >= maxf(float(data.windup), 0.1):
				transition("attack")
				on_strike(current_attack)
		"attack":
			if state_time > 0.15:
				transition("recover")
		"recover":
			if state_time >= maxf(0.25, attack_interval() * 0.45):
				transition("chase")
		"flee":
			if faction == "beast" and health >= max_health * 0.22:
				transition("chase")
			elif is_instance_valid(player):
				var away := global_position - player.global_position
				away.y = 0
				away = away.normalized() if away.length_squared() > 0.001 else Vector3.FORWARD
				goal = global_position + away * 9.0
				moving = true

func distance_to_player() -> float:
	if not is_instance_valid(player):
		return INF
	return global_position.distance_to(player.global_position)

func bark(event: String) -> void:
	var lines: Array = enemy_bark_data.get(enemy_id, {}).get(event, [])
	if lines.is_empty():
		lines = bark_data.get(bark_set, {}).get(event, [])
	if not lines.is_empty():
		barked.emit(self, str(lines[rng.randi() % lines.size()]))

func _physics_process(delta: float) -> void:
	var started := Time.get_ticks_usec() if EnemyProfiler.enabled else 0
	_tick(delta)
	if EnemyProfiler.enabled:
		EnemyProfiler.add("total", started)

func _tick(delta: float) -> void:
	if not is_instance_valid(player):
		return
	var distance_squared := global_position.distance_squared_to(player.global_position)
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
	if hit_pause > 0:
		hit_pause -= delta
		return
	state_time += delta
	update_elite(delta)
	cooldown = maxf(0, cooldown - delta)
	var was_flashing := flash_time > 0
	flash_time = maxf(0, flash_time - delta)
	reaction = move_toward(reaction, 0, delta * 4)
	if was_flashing and flash_time <= 0:
		for material in materials:
			material.set_shader_parameter("hit_flash", 0.0)
	if state == "dead":
		model.rotation.z = lerpf(model.rotation.z, 1.45, 1 - exp(-delta * 5))
		model.position.y = lerpf(model.position.y, -0.15, 1 - exp(-delta * 4))
		if state_time > 12:
			queue_free()
		return
	if not is_instance_valid(player):
		return
	var distance := global_position.distance_to(player.global_position)
	moving = false
	goal = global_position
	sense_clock -= delta
	if sense_clock <= 0:
		sense_clock = (0.2 if distance < 12 else 0.4) + rng.randf() * 0.08
		var sight := float(data.sight_range) * (0.4 if behaviour == "ambusher" and state == "idle" else 1.0)
		if distance < sight and not Game.vitals().dead and navigation.allow_sight_query():
			can_see_player = sight_line()
		if distance < sight and not Game.vitals().dead and can_see_player:
			last_seen = 0
			last_seen_pos = player.global_position
			if Game.vitals().health > 30:
				low_health_barked = false
			elif not low_health_barked and state not in ["idle", "patrol", "alert"]:
				bark("player_low_health")
				low_health_barked = true
			if state in ["idle", "patrol"]:
				transition("alert")
		else:
			last_seen += sense_clock
	if state in ["chase", "flee"] and (Game.vitals().dead or last_seen > 8 or distance > float(data.sight_range) * 2):
		transition("idle")
	if hsm:
		if can_see_player:
			last_seen_pos = player.global_position
		var bb: Blackboard = hsm.blackboard
		bb.set_var("target", player)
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
	velocity.x = direction.x * speed + impulse.x
	velocity.z = direction.z * speed + impulse.z
	impulse = impulse.move_toward(Vector3.ZERO, delta * 14)
	velocity.y = -1 if is_on_floor() else velocity.y - delta * 9.8
	var facing := attack_direction if state in ["windup", "attack", "recover"] else direction
	if facing.length_squared() > 0.1:
		model.rotation.y = lerp_angle(model.rotation.y, atan2(-facing.x, -facing.z), 1 - exp(-delta * 10))
	var before := global_position
	if direction.length_squared() > 0.01 or impulse.length_squared() > 0.01 or not is_on_floor():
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
	if distance < 12 or ((state not in ["idle", "alert"] or reaction > 0) and animation_clock >= (0.1 if distance < 30 else 0.2)):
		var rig_started := Time.get_ticks_usec() if EnemyProfiler.enabled else 0
		animate(animation_clock, animation_distance)
		if EnemyProfiler.enabled:
			EnemyProfiler.add("rig", rig_started)
		animation_clock = 0
		animation_distance = 0

func strike() -> void:
	cooldown = attack_interval()
	Game.sfx("enemy_attack", global_position)
	if behaviour == "thrower":
		var projectile := EnemyDebris.new()
		projectile.player = player
		projectile.shooter = self
		projectile.damage = float(data.damage)
		projectile.elite = elite.duplicate(true)
		get_parent().add_child(projectile)
		projectile.global_position = global_position + Vector3.UP * minf(float(data.body.height), 1.6) + attack_direction * 0.6
		var target := player.global_position + Vector3.UP * 0.8
		var flight := clampf(projectile.global_position.distance_to(target) / 10.0, 0.6, 1.4)
		projectile.velocity = (target - projectile.global_position) / flight + Vector3.UP * 4.9 * flight
		return
	var offset := player.global_position - global_position
	if offset.length() <= float(data.attack_range) + 0.25 and attack_direction.dot(offset.normalized()) > 0.3 and sight_line():
		if CombatDamage.hurt_player(player, float(data.damage), global_position, 5 if behaviour == "brute" else 2):
			EliteAffixes.on_hit(player, elite, global_position)

func attack_names() -> Array[String]:
	return ["attack"]

func choose_attack(_distance: float) -> String:
	return "attack"

func on_windup(_attack: String, _duration: float) -> void:
	pass

func on_strike(_attack: String) -> void:
	strike()

func weak_point_multiplier(point: Vector3) -> float:
	if point == Vector3.INF or not data.has("weak_point") or model == null:
		return 1.0
	var weak := model.find_child("weak_point", true, false) as Node3D
	if weak == null or not weak.is_visible_in_tree():
		return 1.0
	var spec: Variant = data.weak_point
	var multiplier := 1.0
	if spec is Dictionary:
		var exposed_value: Variant = spec.get("exposed", true)
		if exposed_value is bool:
			if not exposed_value:
				return 1.0
		elif exposed_value is String:
			if exposed_value == "never":
				return 1.0
			if exposed_value != "always" and not weak_point_exposed:
				return 1.0
		multiplier = float(spec.get("multiplier", 1.0))
	elif spec is float or spec is int:
		multiplier = float(spec)
	if point.distance_to(weak.global_position) <= 0.45:
		return multiplier
	return 1.0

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

func take_hit(damage: float, from: Vector3, force := Vector3.ZERO, point := Vector3.INF) -> void:
	if health <= 0 or damage <= 0:
		return
	if point != Vector3.INF:
		damage *= weak_point_multiplier(point)
	since_hit = 0
	if shield > 0:
		var blocked := minf(shield, damage)
		shield -= blocked
		damage -= blocked
		Game.sfx("hit_block", global_position)
		if effect_visual:
			effect_visual.visible = shield > 0
		if state in ["idle", "patrol"]:
			transition("alert")
		if damage <= 0:
			return
	if elite.get("effect") == "armored":
		damage -= minf(float(elite.effect_value), damage * 0.8)
	var taken := minf(health, damage)
	health -= taken
	impulse += force
	reaction = 0.65
	flash_time = 0.14
	for material in materials:
		material.set_shader_parameter("hit_flash", 1.0)
	damaged.emit(self, taken)
	Game.sfx("enemy_hurt", global_position)
	if health <= 0:
		transition("dead")
		if elite_nameplate:
			elite_nameplate.hide()
		if elite.get("effect") == "explosive_death":
			make_effect_visual(3.0, Color(str(elite.tint)))
		bark("death")
		Game.sfx("enemy_death", global_position)
		set_collision_layer_value(2, false)
		set_collision_mask_value(1, false)
		set_collision_mask_value(2, false)
		drop_loot()
		on_death_fx()
		died.emit(self)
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
	var charge := clampf(state_time / maxf(float(data.windup), 0.1), 0, 1) if state == "windup" else 0.0
	var swing := 1.0 - clampf(state_time / 0.25, 0, 1) if state == "attack" else 0.0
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

func pose(key: String, rotation_offset: Vector3) -> void:
	if not parts.has(key):
		return
	var part: Node3D = parts[key]
	var rest: Transform3D = part.get_meta("rest")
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
