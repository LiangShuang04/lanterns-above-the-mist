class_name WastelandEnemy
extends CharacterBody3D

signal damaged(enemy, amount)
signal died(enemy)
signal barked(enemy, text: String)
signal state_changed(enemy, state)

static var bark_data: Dictionary = {}
static var enemy_bark_data: Dictionary = {}
static var wear_normals := {}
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
var reaction := 0.0
var model: Node3D
var parts := {}
var materials: Array[StandardMaterial3D] = []
var rng := RandomNumberGenerator.new()
var bark_set := ""
var low_health_barked := false
var last_seen := 0.0
var animation_clock := 0.0
var animation_distance := 0.0
var ai_clock := 0.0
var slept_delta := 0.0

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
	capsule.radius = 0.32 if data.body.build != "hulk" else 0.5
	capsule.height = maxf(capsule.radius * 2, float(data.body.height))
	collider.shape = capsule
	collider.position.y = capsule.height * 0.5
	add_child(collider)
	model = Node3D.new()
	add_child(model)
	var asset := "res://assets/models/enemy_%s.glb" % data.body.build
	if ResourceLoader.exists(asset):
		model.add_child((load(asset) as PackedScene).instantiate())
	var base_height: float = {"humanoid": 1.8, "quadruped": 0.95, "crawler": 0.55, "hulk": 2.35}.get(data.body.build, 1.8)
	model.scale = Vector3.ONE * float(data.body.height) / base_height
	for part_name in ["torso", "head", "thigh_l", "thigh_r", "shin_l", "shin_r", "arm_l", "arm_r", "fore_l", "fore_r", "tail"]:
		var part := model.find_child(part_name, true, false) as Node3D
		if part:
			parts[part_name] = part
	for pair in [["shin_l", "thigh_l"], ["shin_r", "thigh_r"], ["fore_l", "arm_l"], ["fore_r", "arm_r"], ["head", "torso"], ["arm_l", "torso"], ["arm_r", "torso"], ["tail", "torso"]]:
		if parts.has(pair[0]) and parts.has(pair[1]):
			parts[pair[0]].reparent(parts[pair[1]], true)
	for key in parts:
		parts[key].set_meta("rest", parts[key].transform)
	# Fold material surfaces into vertex colors once per enemy type and mesh.
	# Ten articulated parts stay ten draw calls instead of dozens of tiny surfaces.
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.roughness = 0.92
	material.metallic = 0.65 if faction == "construct" else 0.1
	var texture_kind := "rusty_metal_02" if faction == "construct" else "cotton_jersey"
	var texture_path := "res://assets/polyhaven/textures/%s/%s_nor_gl_1k.jpg" % [texture_kind, texture_kind]
	if not wear_normals.has(texture_kind):
		wear_normals[texture_kind] = load(texture_path) if ResourceLoader.exists(texture_path) else null
	if wear_normals[texture_kind]:
		material.normal_enabled = true
		material.normal_texture = wear_normals[texture_kind]
		material.normal_scale = 0.6
		material.uv1_triplanar = true
		material.uv1_scale = Vector3.ONE * 4
	materials.append(material)
	for visual in model.find_children("*", "MeshInstance3D", true, false):
		visual.visibility_range_end = 70
		visual.mesh = tinted_mesh(visual.mesh)
		visual.material_override = material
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

func transition(next: String) -> void:
	state = next
	state_time = 0
	state_changed.emit(self, state)
	if next == "alert":
		bark("alert")
		Game.sfx("enemy_alert", global_position)
		if faction in ["beast", "construct"]:
			Game.sfx("beast_growl" if faction == "beast" else "construct_whir", global_position)
	elif next == "idle" and rng.randf() < 0.15:
		bark("idle")
	elif next == "flee":
		bark("flee")
	elif next == "windup":
		attack_direction = (player.global_position - global_position).normalized()
		attack_direction.y = 0
		attack_direction = attack_direction.normalized()
		bark("attack")

func bark(event: String) -> void:
	var lines: Array = enemy_bark_data.get(enemy_id, {}).get(event, [])
	if lines.is_empty():
		lines = bark_data.get(bark_set, {}).get(event, [])
	if not lines.is_empty():
		barked.emit(self, str(lines[rng.randi() % lines.size()]))

func _physics_process(delta: float) -> void:
	# Quiet distant actors think at 10 Hz; combat and nearby movement remain 60 Hz.
	if state == "idle" and is_instance_valid(player) and global_position.distance_squared_to(player.global_position) > 900:
		slept_delta += delta
		ai_clock -= delta
		if ai_clock > 0:
			return
		ai_clock = 0.1
		delta = slept_delta
		slept_delta = 0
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
			material.emission_enabled = false
	if state == "dead":
		model.rotation.z = lerpf(model.rotation.z, 1.45, 1 - exp(-delta * 5))
		model.position.y = lerpf(model.position.y, -0.15, 1 - exp(-delta * 4))
		if state_time > 12:
			queue_free()
		return
	if not is_instance_valid(player):
		return
	var distance := global_position.distance_to(player.global_position)
	var moving := false
	var goal := global_position
	sense_clock -= delta
	if sense_clock <= 0:
		sense_clock = 0.2
		var sight := float(data.sight_range) * (0.4 if behaviour == "ambusher" and state == "idle" else 1.0)
		if distance < sight and not Game.vitals().dead and CombatDamage.clear_line(self, player.global_position + Vector3.UP * 0.8, player):
			last_seen = 0
			if Game.vitals().health > 30:
				low_health_barked = false
			elif not low_health_barked and state not in ["idle", "patrol", "alert"]:
				bark("player_low_health")
				low_health_barked = true
			if state in ["idle", "patrol"]:
				transition("alert")
		else:
			last_seen += 0.2
	match state:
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
		"chase", "flee":
			if Game.vitals().dead or last_seen > 8 or distance > float(data.sight_range) * 2:
				transition("idle")
			elif faction == "beast" and health < max_health * 0.22:
				if state != "flee":
					transition("flee")
				goal = global_position + (global_position - player.global_position).normalized() * 9
				moving = true
			elif behaviour == "thrower" and distance < float(data.attack_range) * 0.6:
				goal = global_position + (global_position - player.global_position).normalized() * 5
				moving = true
			elif distance <= float(data.attack_range) and cooldown <= 0 and CombatDamage.clear_line(self, player.global_position + Vector3.UP * 0.8, player):
				transition("windup")
			else:
				goal = player.global_position
				if behaviour in ["flanker", "pack"] and distance > float(data.attack_range) * 1.3:
					var flank := (global_position - player.global_position).normalized().rotated(Vector3.UP, (-1 if pack_slot % 2 == 0 else 1) * 0.95)
					goal += flank * minf(3.5, distance * 0.4)
				moving = distance > float(data.attack_range) * 0.85
		"windup":
			if state_time >= maxf(float(data.windup), 0.1):
				transition("attack")
				strike()
		"attack":
			if state_time > 0.15:
				transition("recover")
		"recover":
			if state_time >= maxf(0.25, attack_interval() * 0.45):
				transition("chase")
	var direction := Vector3.ZERO
	path_clock -= delta
	if moving and navigation.ready_for_paths:
		if path_clock <= 0:
			path_clock = 0.35 + rng.randf() * 0.1
			path = navigation.route(global_position, goal)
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
		move_and_slide()
	animation_clock += delta
	animation_distance += Vector2(global_position.x - before.x, global_position.z - before.z).length()
	if distance < 18 or animation_clock >= 0.1:
		animate(animation_clock, animation_distance)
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
	if offset.length() <= float(data.attack_range) + 0.25 and attack_direction.dot(offset.normalized()) > 0.3 and CombatDamage.clear_line(self, player.global_position + Vector3.UP * 0.8, player):
		if CombatDamage.hurt_player(player, float(data.damage), global_position, 5 if behaviour == "brute" else 2):
			EliteAffixes.on_hit(player, elite, global_position)

func take_hit(damage: float, from: Vector3, force := Vector3.ZERO) -> void:
	if health <= 0 or damage <= 0:
		return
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
		material.emission_enabled = true
		material.emission = Color(1, 0.5, 0.25)
		material.emission_energy_multiplier = 0.7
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
	phase += distance * 5
	var gait := clampf(distance / maxf(delta, 0.001) / float(data.move_speed), 0, 1)
	var s := sin(phase)
	var charge := clampf(state_time / maxf(float(data.windup), 0.1), 0, 1) if state == "windup" else 0.0
	var swing := 1.0 - clampf(state_time / 0.25, 0, 1) if state == "attack" else 0.0
	pose("torso", Vector3(-gait * 0.14 + charge * 0.25 - swing * 0.45 + reaction, s * gait * 0.08, 0))
	pose("head", Vector3(-charge * 0.25 - reaction * 0.5, -s * gait * 0.06, 0))
	pose("thigh_l", Vector3(s * gait * 0.65, 0, 0))
	pose("thigh_r", Vector3(-s * gait * 0.65, 0, 0))
	pose("shin_l", Vector3(-maxf(0, cos(phase - 0.3)) * gait * 0.8, 0, 0))
	pose("shin_r", Vector3(-maxf(0, -cos(phase - 0.3)) * gait * 0.8, 0, 0))
	pose("arm_l", Vector3(-s * gait * 0.5 + charge * 1.5 - swing * 1.1, 0, -charge * 0.3))
	pose("arm_r", Vector3(s * gait * 0.5 + charge * 2.0 - swing * 1.4, 0, charge * 0.35))
	pose("fore_l", Vector3(0.15 + charge * 0.6 + sin(phase - 0.5) * gait * 0.2, 0, 0))
	pose("fore_r", Vector3(0.15 + charge * 0.8 - sin(phase - 0.5) * gait * 0.2, 0, 0))
	pose("tail", Vector3(0, sin(phase - 0.7) * 0.2, 0))
	model.position.y = -absf(s) * gait * 0.035
	if data.body.build in ["quadruped", "crawler"]:
		# Low creatures load their hindquarters and bare the jaw before a bite.
		pose("torso", Vector3(charge * 0.16 - swing * 0.25 + reaction * 0.4, s * gait * 0.06, 0))
		pose("head", Vector3(charge * 0.35 - swing * 0.5, 0, 0))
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
		if source_material:
			var tint := Color(str(data.body.accent if "accent" in source_material.resource_name else data.body.color))
			color = source_material.albedo_color.lerp(tint, 0.65)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for vertex_index in indices:
			surface.set_color(color)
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
				if is_instance_valid(player) and global_position.distance_to(player.global_position) <= 3 and CombatDamage.clear_line(self, player.global_position + Vector3.UP * 0.8, player):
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
