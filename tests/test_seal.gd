extends "res://tests/run_tests.gd"
## Three-Stroke Seal: perfect vs early/late dodge, stacking, expiry, strike damage
## (normal take_hit path with element and weak point), slow-motion restore on timer,
## death, pause and scene change, one-time toast, and the real player dodge hook.

class MockInteractor extends Node3D:
	var toasts: Array = []
	func show_toast(text: String) -> void:
		toasts.append(text)

class MockPlayer extends Node3D:
	signal dodge_started(air: bool, direction: Vector3)

class MockEnemy extends Node3D:
	var health := 100.0
	var state := "windup"
	var state_time := 0.0
	var windup := 0.6
	var active := 0.15
	var current_attack := "attack"
	var attacks: Array = []
	var enemy_id := "mock"
	var data := {"attack_range": 5.0, "windup": 0.6}
	var attack_resolved := true
	var attack_origin := Vector3.ZERO
	var attack_target_point := Vector3.ZERO
	var hits := 0
	var last_damage := 0.0
	var last_from := Vector3.ZERO
	var last_force := Vector3.ZERO
	var last_point: Variant = Vector3.INF
	var last_element := ""
	func _ready() -> void:
		add_to_group("enemy")
	func windup_duration() -> float:
		return windup
	func active_duration() -> float:
		return active
	func attack_data(attack_name: String) -> Dictionary:
		for entry in attacks:
			if entry is Dictionary and str(entry.get("name", "")) == attack_name:
				return entry
		return {}
	func take_hit(damage: float, from: Vector3, force := Vector3.ZERO, point: Variant = Vector3.INF, element := "") -> void:
		hits += 1
		last_damage = damage
		last_from = from
		last_force = force
		last_point = point
		last_element = element
		health -= damage

class MockEnemySimple extends Node3D:
	var health := 100.0
	var state := "windup"
	var state_time := 0.0
	var current_attack := "attack"
	var hits := 0
	var last_damage := 0.0
	func _ready() -> void:
		add_to_group("enemy")
	func windup_duration() -> float:
		return 0.6
	func take_hit(damage: float, _from: Vector3, _force := Vector3.ZERO) -> void:
		hits += 1
		last_damage = damage
		health -= damage

var board: Node3D
var player: MockPlayer
var seal: ThreeStrokeSeal
var hands: MockInteractor

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Seal test suite timed out")
		quit(1)
	)

func _run() -> void:
	Engine.time_scale = 1.0
	await reset_world()
	var e1 := await add_enemy(Vector3(0, 0, -3))
	var e2 := await add_enemy(Vector3(3, 0, 0))
	var e3 := await add_enemy(Vector3(-3, 0, 0))
	var weak_e1 := e1.get_node("weak_point") as Node3D
	var struck_targets: Array = []
	seal.seal_released.connect(func(targets): struck_targets.clear(); struck_targets.append_array(targets))

	# --- perfect ground dodge within 0.3 s of the hit
	e1.state = "windup"
	e1.state_time = 0.4
	player.dodge_started.emit(false, Vector3.BACK)
	await frames(1)
	e1.state = "idle"
	check(seal.strokes == 1 and seal.marks.has(e1), "Perfect ground dodge paints a stroke and marks the attacker")
	check(seal.indicator_count() == 1, "Foot indicator shows one stroke")
	check(seal.is_time_slowed() and Engine.time_scale < 0.9 and Engine.time_scale > 0.1, "Perfect dodge slows time (scale %.2f)" % Engine.time_scale)
	check(hands.toasts.size() == 1 and hands.toasts[0].length() > 12, "First perfect dodge shows the explaining toast")
	check(_mesh_children() >= 1, "A glowing brush stroke is painted in the world")
	check(e1.get_node_or_null("SealMark") != null, "The marked attacker carries a glowing seal mark")
	check(player.find_children("*", "MeshInstance3D", true, false).is_empty() and board.get_node_or_null("SealIndicator") != null, "Seal indicator lives in the world, not under the player")
	player.position = Vector3(2.0, 0.0, 1.0)
	await frames(1)
	var indicator := board.get_node_or_null("SealIndicator") as Node3D
	check(indicator != null and indicator.global_position.distance_to(player.global_position + Vector3(0.0, ThreeStrokeSeal.INDICATOR_Y, 0.0)) < 0.01, "Seal indicator follows the player each physics frame")
	player.position = Vector3.ZERO
	await frames(1)
	await frames(20)
	check(not seal.is_time_slowed() and is_equal_approx(Engine.time_scale, 1.0), "Time scale restores after the slow-motion beat")

	# --- early dodge: 0.5 s before the hit lands
	e1.state = "windup"
	e1.state_time = 0.1
	player.dodge_started.emit(false, Vector3.BACK)
	await frames(1)
	e1.state = "idle"
	check(seal.strokes == 1 and Engine.time_scale == 1.0, "Early dodge (0.5 s before hit) paints no stroke and does not slow time")
	# --- late dodge: the blow already resolved or the enemy is idle
	e1.state = "attack"
	e1.attack_resolved = true
	e1.state_time = 0.05
	player.dodge_started.emit(false, Vector3.BACK)
	await frames(1)
	e1.state = "idle"
	e1.state_time = 0.0
	player.dodge_started.emit(false, Vector3.BACK)
	await frames(1)
	check(seal.strokes == 1 and Engine.time_scale == 1.0, "Late dodge after the blow paints no stroke")
	check(hands.toasts.size() == 1, "Toast is not repeated")

	# --- out of range windup is not a threat
	e1.state = "windup"
	e1.state_time = 0.5
	e1.position = Vector3(0, 0, -20)
	player.dodge_started.emit(false, Vector3.BACK)
	await frames(1)
	e1.state = "idle"
	check(seal.strokes == 1, "Distant windup does not count as a threat")
	e1.position = Vector3(0, 0, -3)

	# --- air dash counts too and stacks a second stroke
	e2.state = "windup"
	e2.state_time = 0.48
	player.dodge_started.emit(true, Vector3.RIGHT)
	await frames(1)
	e2.state = "idle"
	check(seal.strokes == 2 and seal.marks.has(e2) and seal.indicator_count() == 2, "Perfect air dash stacks a second stroke and mark")
	check(seal.is_time_slowed() and Engine.time_scale < 0.9, "Second perfect dodge slows time again")
	await frames(20)
	check(is_equal_approx(Engine.time_scale, 1.0), "Time restores after the second slow beat")

	# --- third stroke: an in-flight data projectile (heron spit) counts, and the seal fires
	e3.enemy_id = "heron"
	e3.attacks = [{"name": "spit", "range": 8.0, "active": 0.5, "damage": 4.0}]
	e3.current_attack = "spit"
	e3.active = 0.5
	e3.state = "attack"
	e3.state_time = 0.35
	e3.attack_resolved = false
	player.dodge_started.emit(false, Vector3.LEFT)
	await frames(1)
	e3.state = "idle"
	check(seal.strokes == 0 and seal.marks.is_empty() and seal.indicator_count() == 0, "Third stroke completes the seal and resets the strokes")
	check(struck_targets.size() == 3, "Seal strikes every marked living enemy")
	check(e1.hits == 1 and e2.hits == 1 and e3.hits == 1, "Each marked enemy is struck exactly once")
	check(is_equal_approx(e1.last_damage, ThreeStrokeSeal.STROKE_DAMAGE) and is_equal_approx(e2.last_damage, ThreeStrokeSeal.STROKE_DAMAGE), "Seal strike uses the seal damage through take_hit")
	check(e1.last_element == "lightning" and e2.last_element == "lightning", "Seal strike passes the lightning element to take_hit")
	check(e1.last_point is Vector3 and (e1.last_point as Vector3).distance_to(weak_e1.global_position) < 0.01, "Seal strike aims at the enemy's weak point when it has one")
	check(e1.last_from.distance_to(player.global_position) < 0.01 and e2.last_force.length() > 0.1, "Seal strike passes player as source and a directional impulse")
	check(seal.is_time_slowed() and Engine.time_scale < 0.9, "Third perfect dodge also gets its slow beat")
	await frames(2)
	check(_mesh_children() >= 5, "Seal release spawns thick jade-white sky bolts in the world")
	check(_count_board("OmniLight3D") >= 3, "Seal release flashes an OmniLight3D at each marked enemy")
	check(_count_board("CPUParticles3D") >= 3, "Seal release emits soft spark particles at each marked enemy")
	check(board.get_node_or_null("SealGlyph") != null, "Seal release flares a large three-stroke glyph on the ground")
	check(e1.get_node_or_null("SealMark") == null, "Seal marks clear when the seal is released")
	await frames(20)
	check(is_equal_approx(Engine.time_scale, 1.0), "Time restores after the seal release slow beat")
	await frames(90)
	check(_count_board("OmniLight3D") == 0 and _count_board("CPUParticles3D") == 0 and board.get_node_or_null("SealGlyph") == null and _mesh_children() == 0, "Seal burst visuals free themselves")

	# --- fresh world: stacking the same attacker, dead marks, simple take_hit, expiry
	await reset_world()
	e1 = await add_enemy(Vector3(0, 0, -3))
	e2 = await add_enemy(Vector3(3, 0, 0))
	seal.seal_released.connect(func(targets): struck_targets.clear(); struck_targets.append_array(targets))
	for i in 2:
		e1.state = "windup"
		e1.state_time = 0.4
		player.dodge_started.emit(false, Vector3.BACK)
		await frames(1)
		e1.state = "idle"
		await frames(19)
	check(seal.strokes == 2 and seal.marks.size() == 1, "Repeated perfect dodges stack strokes but mark the attacker once")
	e2.health = 0.0
	var simple := MockEnemySimple.new()
	board.add_child(simple)
	simple.position = Vector3(-1.5, 0, -1.0)
	simple.state_time = 0.35
	await frames(1)
	player.dodge_started.emit(true, Vector3.LEFT)
	await frames(1)
	simple.state = "idle"
	check(seal.strokes == 0 and struck_targets.size() == 2, "Seal skips dead marked enemies")
	check(e1.hits == 1 and e2.hits == 0 and simple.hits == 1 and is_equal_approx(simple.last_damage, ThreeStrokeSeal.STROKE_DAMAGE), "Same attacker marked twice is struck once; 3-arg take_hit still works")
	await frames(20)
	check(is_equal_approx(Engine.time_scale, 1.0), "Time restores after the stacking scenario")

	# --- strokes expire after ~8 s without a new one
	e1.state = "windup"
	e1.state_time = 0.4
	player.dodge_started.emit(false, Vector3.BACK)
	await frames(1)
	e1.state = "idle"
	await frames(19)
	check(seal.strokes == 1, "A new stroke starts a fresh seal")
	await frames(7 * 60)
	check(seal.strokes == 1 and seal.indicator_count() == 1, "Strokes are still held after 7 s")
	await frames(2 * 60)
	check(seal.strokes == 0 and seal.marks.is_empty() and seal.indicator_count() == 0, "Strokes fade after ~8 s without a new one")
	check(is_equal_approx(Engine.time_scale, 1.0), "Expiry leaves time scale at 1")

	# --- time scale restores on death
	e1.state = "windup"
	e1.state_time = 0.4
	player.dodge_started.emit(false, Vector3.BACK)
	await frames(1)
	e1.state = "idle"
	check(Engine.time_scale < 0.9, "Slow beat active before death")
	Game.vitals().died.emit()
	check(not seal.is_time_slowed() and is_equal_approx(Engine.time_scale, 1.0), "Time scale restores on death")
	Game.vitals().reset()

	# --- time scale restores on pause
	e1.state = "windup"
	e1.state_time = 0.4
	player.dodge_started.emit(false, Vector3.BACK)
	await frames(1)
	e1.state = "idle"
	check(Engine.time_scale < 0.9, "Slow beat active before pause")
	paused = true
	await frames(2)
	check(not seal.is_time_slowed() and is_equal_approx(Engine.time_scale, 1.0), "Time scale restores on pause")
	paused = false

	# --- time scale restores on scene change / node exit
	e1.state = "windup"
	e1.state_time = 0.4
	player.dodge_started.emit(false, Vector3.BACK)
	await frames(1)
	e1.state = "idle"
	check(Engine.time_scale < 0.9, "Slow beat active before scene change")
	board.queue_free()
	await frames(2)
	check(is_equal_approx(Engine.time_scale, 1.0), "Time scale restores on scene change")
	board = null

	# --- the real player emits dodge_started and carries a Seal child
	var holder := Node3D.new()
	root.add_child(holder)
	var real_player := (load("res://scenes/player.tscn") as PackedScene).instantiate() as CharacterBody3D
	holder.add_child(real_player)
	await frames(3)
	var real_seal := real_player.get_node_or_null("Seal")
	check(real_seal is ThreeStrokeSeal, "Player scene attaches the Seal node")
	var seal_overrides := true
	if real_seal is Node:
		for mesh in (real_seal as Node).find_children("*", "MeshInstance3D", true, false):
			var mi := mesh as MeshInstance3D
			for surface in mi.mesh.get_surface_count():
				if mi.get_surface_override_material(surface) == null:
					seal_overrides = false
	check(seal_overrides, "Seal meshes under the player all carry surface override materials")
	check(real_seal != null and (real_seal as Node).find_children("*", "MeshInstance3D", true, false).is_empty() and holder.get_node_or_null("SealIndicator") != null, "No Seal MeshInstance3D is a descendant of the player")
	var dodges: Array = []
	if real_player.has_signal("dodge_started"):
		real_player.dodge_started.connect(func(air, dir): dodges.append([air, dir]))
	real_player.call("dodge", Vector3.RIGHT)
	await frames(2)
	check(dodges.size() == 1 and dodges[0][0] == true, "Real player dodge() emits dodge_started (air dash when airborne)")
	real_player.queue_free()
	await frames(2)
	check(holder.get_node_or_null("SealIndicator") == null, "Seal indicator is freed with the player")
	holder.queue_free()
	await frames(2)
	Engine.time_scale = 1.0

	# --- real world scene: the world is still setting up when the seal is created
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(20)
	var main_player := main.get_node_or_null("Player") as Node3D
	var main_seal := main.get_node_or_null("Player/Seal") as Node
	var main_indicator := main.get_node_or_null("SealIndicator") as Node3D
	check(main_player != null and main_seal != null and main_indicator != null and main_indicator.is_inside_tree(), "Real main: SealIndicator is a world child inside the tree")
	var seal_under_player: Array = []
	if main_player != null and main_seal != null:
		for mesh in main_player.find_children("*", "MeshInstance3D", true, false):
			if main_seal.is_ancestor_of(mesh):
				seal_under_player.append(mesh)
	check(seal_under_player.is_empty(), "Real main: no Seal MeshInstance3D descends from the player")
	check(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) == 0, "Real main: no orphan nodes after world load")
	main.queue_free()
	await frames(3)
	check(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) == 0, "Real main: no orphan nodes after the scene is freed")
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _count_board(type_name: String) -> int:
	var count := 0
	if board == null or not is_instance_valid(board):
		return 0
	for child in board.get_children():
		if child.is_class(type_name):
			count += 1
	return count

func _mesh_children() -> int:
	var count := 0
	if board == null or not is_instance_valid(board):
		return 0
	for child in board.get_children():
		if child is MeshInstance3D:
			count += 1
	return count

func reset_world() -> void:
	if board != null and is_instance_valid(board):
		board.queue_free()
		await frames(2)
	Engine.time_scale = 1.0
	board = Node3D.new()
	root.add_child(board)
	player = MockPlayer.new()
	board.add_child(player)
	hands = MockInteractor.new()
	hands.name = "Interactor"
	player.add_child(hands)
	seal = ThreeStrokeSeal.new()
	seal.name = "Seal"
	player.add_child(seal)
	await frames(2)

func add_enemy(at: Vector3) -> MockEnemy:
	var enemy := MockEnemy.new()
	board.add_child(enemy)
	enemy.position = at
	var weak := Node3D.new()
	weak.name = "weak_point"
	weak.position = Vector3(0, 1.4, 0)
	enemy.add_child(weak)
	await frames(1)
	return enemy
