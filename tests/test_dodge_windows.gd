extends SceneTree
## Story 006: enemy attacks are readable and dodgeable (measured).
## Enumerates every enemy type and attack, runs each attack on a fixed 1/60 s timestep
## with a stationary player and measures:
##   - the time from the start of the visible windup to the damage,
##   - the time window (in fixed ticks) in which pressing dodge avoids the hit,
##   - whether the windup shows a tell (rig pose, ground mark / fx, sound).
## Prints a table and fails on a windup below the readability guideline (0.35 s light,
## 0.6 s heavy or area) or a dodge window below 0.2 s. Known violations are listed in
## ALLOW_LIST with a comment so the suite passes today.
## Run: godot --headless --path . --script res://tests/test_dodge_windows.gd

const DT := 1.0 / 60.0
const LIGHT_TELEGRAPH := 0.35
const HEAVY_TELEGRAPH := 0.6
const MIN_DODGE_WINDOW := 0.2
## A non-area attack is "heavy" when it hits this hard or more (the data has no heavy flag).
const HEAVY_DAMAGE := 15.0
const AREA_SHAPES := ["ring", "projectile", "leap"]
const MAX_TICKS := 360

## Known guideline violations, reported to the enemies team in REPORT.md.
const ALLOW_LIST := {
	# heavy hit (damage 15) with a 0.45 s windup; data/enemy_types/slagtusk.json:59
	"slagtusk.tusk_gore": "heavy 15 dmg, windup 0.45 s < 0.6 s (data/enemy_types/slagtusk.json:59)",
	# heavy hit (damage 22) with a 0.50 s windup; data/enemy_types/petalgill_serpent.json:13
	"petalgill_serpent.coil_strike": "heavy 22 dmg, windup 0.50 s < 0.6 s (data/enemy_types/petalgill_serpent.json:13)",
}

class SoundSpy:
	extends Node
	var events: Array[String] = []
	func play(event: String, _at := Vector3.INF) -> void:
		events.append(event)
	func has_event(_event: String) -> bool:
		return true
	func set_intensity(_v: float) -> void:
		pass
	func start_loop(_event: String, _at := Vector3.INF, _follow: Node3D = null) -> int:
		return 0
	func stop_loop(_id: int) -> void:
		pass
	func held_loops() -> int:
		return 0
	func active_voices() -> int:
		return 0

var failures := 0
var main: Node3D
var player: CharacterBody3D
var terrain: Terrain3D
var nav: EnemyNavigation
var enemy_root: Node3D
var spy: SoundSpy
var dodge_mask: Array[bool] = []
var actor_serial := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Dodge window tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func install_sound_spy() -> void:
	spy = SoundSpy.new()
	spy.name = "Sfx"
	var real := root.get_node_or_null("Sfx")
	if real:
		root.remove_child(real)
		real.queue_free()
	root.add_child(spy)

func terrain_point(x: float, z: float) -> Vector3:
	var at := Vector3(x, 0, z)
	at.y = terrain.data.get_height(at) + 0.05
	return at

func type_definitions() -> Array:
	var result: Array = []
	var seen := {}
	for entry in Spawner.definitions():
		if entry is Dictionary:
			var id := str((entry as Dictionary).get("id", ""))
			if id != "" and not seen.has(id):
				seen[id] = true
				result.append(entry)
	result.sort_custom(func(a, b): return str(a.get("id", "")) < str(b.get("id", "")))
	return result

func attack_shape(def: Dictionary, attack_name: String, attack: Dictionary) -> String:
	var build := str(def.get("body", {}).get("build", ""))
	var shape_script := preload("res://scripts/enemies/attack_shapes.gd")
	var config: Dictionary = shape_script.config(str(def.get("id", "")), attack_name, attack, build)
	return str(config.get("shape", "arc"))

func spawn_actor(def: Dictionary, at: Vector3) -> WastelandEnemy:
	actor_serial += 1
	var uid := "dw_%s_%d#0" % [str(def.get("id", "")), actor_serial]
	var script := Spawner.enemy_script(str(def.get("id", "")))
	var actor := script.new() as WastelandEnemy
	actor.configure(def.duplicate(true), uid, player, nav)
	enemy_root.add_child(actor)
	actor.global_position = at
	actor.home = at
	actor.set_physics_process(false)
	actor.can_see_player = true
	actor.sense_clock = 999.0
	actor.last_seen = 0.0
	actor.cooldown = 0.0
	return actor

func free_actor(actor: WastelandEnemy) -> void:
	if actor == null or not is_instance_valid(actor):
		return
	if actor.active_telegraph != null and is_instance_valid(actor.active_telegraph):
		actor.active_telegraph.free()
	actor.free()

func reset_player(at: Vector3) -> void:
	player.set_physics_process(false)
	player.attack_clock = -1.0
	player.cast_clock = -1.0
	player.dodge_clock = -1.0
	player.invulnerable = false
	player.air_dashing = false
	player.air_dash_available = true
	player.jump_pending = false
	player.jump_buffer = 0.0
	player.attack_buffer = ""
	player.attack_buffer_clock = 0.0
	player.dodge_buffer = Vector3.ZERO
	player.dodge_buffer_clock = 0.0
	player.stagger = 0.0
	player.flinch = Vector3.ZERO
	player.global_position = at
	player.velocity = Vector3.ZERO
	player.model.rotation.y = 0.0
	player._set_state("idle")
	# Settle on the ground with manual fixed ticks so is_on_floor() is true for dodge().
	for i in 12:
		player._physics_process(DT)
	player.velocity = Vector3.ZERO
	player._set_state("idle")
	player.invulnerable = false

func pose_rest(actor: WastelandEnemy) -> Dictionary:
	var rest := {}
	for key in actor.parts:
		var part := actor.parts[key] as Node3D
		if part != null:
			rest[key] = part.transform
	return rest

func pose_changed(actor: WastelandEnemy, rest: Dictionary) -> bool:
	for key in rest:
		if not actor.parts.has(key):
			continue
		var part := actor.parts[key] as Node3D
		if part == null:
			continue
		var before: Transform3D = rest[key]
		var now: Transform3D = part.transform
		var delta_basis: Basis = now.basis * before.basis.inverse()
		if delta_basis.get_rotation_quaternion().get_angle() > 0.03:
			return true
		if now.origin.distance_to(before.origin) > 0.02:
			return true
	return false

func measure_dodge_mask() -> Array[bool]:
	var mask: Array[bool] = []
	var at := terrain_point(0.0, -2.0)
	reset_player(at)
	var grounded := player.is_on_floor()
	var pin := player.global_position
	player.dodge(Vector3.RIGHT)
	var air: bool = player.air_dashing
	for i in 60:
		player._physics_process(DT)
		player.global_position = pin
		player.velocity = Vector3.ZERO
		mask.append(player.invulnerable)
	print("Dodge i-frames (player code, fixed %0.4f s ticks): grounded=%s air_dash=%s mask=%s" % [DT, str(grounded), str(air), str(mask)])
	player._set_state("idle")
	player.invulnerable = false
	return mask

func count_mask_window(hit_tick: int) -> int:
	var count := 0
	for k in range(1, hit_tick + 1):
		if k <= dodge_mask.size() and dodge_mask[k - 1]:
			count += 1
	return count

func mask_bounds() -> Dictionary:
	var first := -1
	var last := -1
	for i in dodge_mask.size():
		if dodge_mask[i]:
			if first < 0:
				first = i + 1
			last = i + 1
	return {"first": first, "last": last}

func measure_attack(def: Dictionary, attack: Dictionary) -> Dictionary:
	var id := str(def.get("id", ""))
	var attack_name := str(attack.get("name", "attack"))
	var reach := float(attack.get("range", def.get("attack_range", 2.0)))
	var stand := clampf(reach * 0.5, 1.0, 3.0)
	var actor_pos := terrain_point(0.0, 0.0)
	var player_pos := terrain_point(0.0, -stand)
	Game.vitals().reset()
	reset_player(player_pos)
	var actor := spawn_actor(def, actor_pos)
	var rest := pose_rest(actor)
	var before := Game.vitals().health
	spy.events.clear()
	var started := actor.begin_attack(attack_name)
	var windup_s := actor.windup_duration()
	var active_s := actor.active_duration()
	var damage_tick := -1
	var pose_tell := false
	var fx_tell := false
	var sound_tell := false
	for tick in MAX_TICKS:
		if actor.state == "windup":
			if actor.active_telegraph != null and is_instance_valid(actor.active_telegraph):
				fx_tell = true
			if pose_changed(actor, rest):
				pose_tell = true
			if not spy.events.is_empty():
				sound_tell = true
		nav.path_queries = 0
		nav.sight_queries = 0
		actor._physics_process(DT)
		if Game.vitals().health < before - 0.0001:
			damage_tick = tick + 1
			break
	free_actor(actor)
	Game.vitals().reset()
	player.invulnerable = false
	player._set_state("idle")
	return {
		"enemy": id,
		"name": str(def.get("name", id)),
		"attack": attack_name,
		"started": started,
		"windup": windup_s,
		"active": active_s,
		"damage_tick": damage_tick,
		"damage_time": float(damage_tick) * DT if damage_tick > 0 else -1.0,
		"pose": pose_tell,
		"fx": fx_tell,
		"sound": sound_tell,
		"shape": attack_shape(def, attack_name, attack),
		"damage": float(attack.get("damage", def.get("damage", 0.0))),
	}

func simulate_press(def: Dictionary, attack: Dictionary, press_tick: int, damage_tick: int) -> Dictionary:
	var id := str(def.get("id", ""))
	var attack_name := str(attack.get("name", "attack"))
	var reach := float(attack.get("range", def.get("attack_range", 2.0)))
	var stand := clampf(reach * 0.5, 1.0, 3.0)
	var actor_pos := terrain_point(0.0, 0.0)
	var player_pos := terrain_point(0.0, -stand)
	Game.vitals().reset()
	reset_player(player_pos)
	var pin := player.global_position
	var actor := spawn_actor(def, actor_pos)
	var before := Game.vitals().health
	var started := actor.begin_attack(attack_name)
	var hit := false
	var hit_tick := -1
	var invulnerable_at_hit := false
	# Only the single attack being measured counts: stop right after its damage tick so a
	# second, later attack cannot mask an avoided first one.
	var limit := mini(damage_tick + 3, MAX_TICKS)
	for elapsed in limit:
		if elapsed == press_tick:
			player.dodge(Vector3.RIGHT)
		if elapsed >= press_tick:
			player._physics_process(DT)
			player.global_position = pin
			player.velocity = Vector3.ZERO
		nav.path_queries = 0
		nav.sight_queries = 0
		actor._physics_process(DT)
		if Game.vitals().health < before - 0.0001:
			hit = true
			hit_tick = elapsed + 1
			invulnerable_at_hit = player.invulnerable
			break
	free_actor(actor)
	Game.vitals().reset()
	player.invulnerable = false
	player._set_state("idle")
	return {"started": started, "hit": hit, "hit_tick": hit_tick, "invulnerable_at_hit": invulnerable_at_hit, "enemy": id, "attack": attack_name}

func tell_text(row: Dictionary) -> String:
	var parts: Array[String] = []
	if bool(row.pose):
		parts.append("pose")
	if bool(row.fx):
		parts.append("ground mark")
	if bool(row.sound):
		parts.append("sound")
	return "+".join(parts) if not parts.is_empty() else "none"

func _run() -> void:
	await process_frame
	if Game.state():
		Game.state().set_physics_process(false)
	Game.inventory().clear()
	Game.vitals().reset()
	install_sound_spy()
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	player = main.get_node("Player") as CharacterBody3D
	terrain = main.get_node("Terrain") as Terrain3D
	enemy_root = main.get_node("Enemies") as Node3D
	nav = enemy_root.get_node("Navigation") as EnemyNavigation
	await frames(4)
	for enemy in get_nodes_in_group("enemy"):
		enemy.set_physics_process(false)
	# The character's Seal answers a perfect dodge with a counter-attack that damages the
	# enemy. It is a separate mechanic (tested by the character suite); disable it here so
	# the measured dodge window is the enemy attack's own i-frame window.
	var seal := player.get_node_or_null("Seal")
	if seal != null:
		seal.free()

	dodge_mask = measure_dodge_mask()
	var bounds := mask_bounds()
	var iframe_window := 0.0
	for value in dodge_mask:
		if value:
			iframe_window += DT
	var mask_ok: bool = bool(bounds["first"] > 0) and bool(bounds["last"] >= bounds["first"]) and iframe_window > 0.0
	check(mask_ok and iframe_window >= MIN_DODGE_WINDOW, "AC-1: player dodge i-frames measured on fixed ticks: %d invulnerable tick(s) = %.3f s (ticks %d..%d), >= %.2f s" % [int(round(iframe_window / DT)), iframe_window, int(bounds["first"]), int(bounds["last"]), MIN_DODGE_WINDOW])

	var definitions := type_definitions()
	var expected_attacks := 0
	for def: Dictionary in definitions:
		var attacks: Array = def.get("attacks", [])
		expected_attacks += attacks.size() if not attacks.is_empty() else 1
	check(definitions.size() >= 20 and expected_attacks >= 40, "AC-1: enumerated %d enemy types and %d attacks from data/enemy_types/*.json" % [definitions.size(), expected_attacks])

	print("")
	print("Enemy | Attack | Shape | Windup s | Time to damage s | Dodge window s | Tell | Status")
	print("---|---|---|---|---|---|---|---")
	var measured := 0
	var violations: Array[String] = []
	var allowed_seen := {}
	for def: Dictionary in definitions:
		var id := str(def.get("id", ""))
		var attacks: Array = def.get("attacks", [])
		if attacks.is_empty():
			attacks = [{"name": "attack", "windup": def.get("windup", 0.5), "damage": def.get("damage", 0.0)}]
		for attack_value in attacks:
			var attack: Dictionary = attack_value if attack_value is Dictionary else {}
			var attack_name := str(attack.get("name", "attack"))
			var row := measure_attack(def, attack)
			measured += 1
			var key := "%s.%s" % [id, attack_name]
			var shape := str(row.shape)
			var is_area: bool = shape in AREA_SHAPES
			var is_heavy: bool = is_area or float(row.damage) >= HEAVY_DAMAGE
			var required := HEAVY_TELEGRAPH if is_heavy else LIGHT_TELEGRAPH
			var hit_tick := int(row.damage_tick)
			var window_ticks := count_mask_window(hit_tick) if hit_tick > 0 else 0
			var window_s := float(window_ticks) * DT
			var tell := tell_text(row)
			var windup_s := float(row.windup)
			var status := "ok"

			var started_ok: bool = bool(row.started)
			var damage_ok: bool = hit_tick > 0
			var order_ok: bool = damage_ok and float(row.damage_time) >= windup_s - DT and float(row.damage_time) <= windup_s + float(row.active) + 2.0 * DT
			var tell_ok: bool = tell != "none"
			var window_ok: bool = window_s >= MIN_DODGE_WINDOW - 0.0001
			var windup_ok: bool = windup_s >= required - 0.0001
			if not windup_ok:
				if ALLOW_LIST.has(key):
					allowed_seen[key] = true
					status = "allowed: " + str(ALLOW_LIST[key])
				else:
					status = "VIOLATION windup %.2f < %.2f (%s)" % [windup_s, required, "heavy/area" if is_heavy else "light"]
					violations.append(key)
			if not started_ok or not damage_ok or not order_ok:
				status = "BAD MEASUREMENT started=%s damage_tick=%d time=%.3f windup=%.3f active=%.3f" % [str(started_ok), hit_tick, float(row.damage_time), windup_s, float(row.active)]
				violations.append(key)
			if not tell_ok:
				status = "NO TELL"
				violations.append(key)
			if not window_ok:
				status = "WINDOW %.3f < %.2f" % [window_s, MIN_DODGE_WINDOW]
				violations.append(key)

			# Confirm the measured window with direct fixed-tick runs at its boundaries.
			var boundary_ok := false
			var boundary_detail := ""
			if damage_ok and bool(bounds["first"] > 0):
				var k_first := int(bounds["first"])
				var k_last := int(bounds["last"])
				var p_latest_in := hit_tick - k_first
				var p_late_out := hit_tick - k_first + 1
				var p_earliest_in := hit_tick - k_last
				var p_early_out := hit_tick - k_last - 1
				var latest_in := simulate_press(def, attack, p_latest_in, hit_tick)
				var late_out := simulate_press(def, attack, p_late_out, hit_tick)
				boundary_ok = p_latest_in >= 0 and not bool(latest_in.hit) and bool(late_out.hit)
				boundary_detail = "latest_in(p=%d)=%s late_out(p=%d)=%s" % [p_latest_in, "avoid" if not bool(latest_in.hit) else "HIT", p_late_out, "avoid" if not bool(late_out.hit) else "HIT"]
				if p_earliest_in >= 0:
					var early_in := simulate_press(def, attack, p_earliest_in, hit_tick)
					boundary_ok = boundary_ok and (not bool(early_in.hit))
					boundary_detail += " earliest_in(p=%d)=%s" % [p_earliest_in, "avoid" if not bool(early_in.hit) else "HIT"]
				if p_early_out >= 0:
					var early_out := simulate_press(def, attack, p_early_out, hit_tick)
					boundary_ok = boundary_ok and bool(early_out.hit)
					boundary_detail += " early_out(p=%d)=%s" % [p_early_out, "avoid" if not bool(early_out.hit) else "HIT"]
				if not boundary_ok:
					status = "WINDOW EDGE MISMATCH " + boundary_detail
					violations.append(key)

			print("%s | %s | %s | %.2f | %.3f | %.3f | %s | %s" % [id, attack_name, shape, windup_s, float(row.damage_time), window_s, tell, status])
			if status != "ok" and not status.begins_with("allowed:"):
				check(false, "AC-2 %s: %s" % [key, status])
			elif ALLOW_LIST.has(key):
				check(true, "AC-2 %s: known violation allowed (%s)" % [key, str(ALLOW_LIST[key])])

	for key in ALLOW_LIST:
		if not allowed_seen.has(key):
			check(false, "AC-2 allow list: %s is listed but is not a measured violation it matches (%s) — remove it" % [key, str(ALLOW_LIST[key])])

	check(violations.is_empty(), "AC-1/AC-2: all %d attacks measured (windup-to-damage, dodge window, tell) with no unexpected violation%s" % [measured, (": " + ", ".join(violations)) if not violations.is_empty() else ""])
	check(measured == expected_attacks, "AC-1: every enumerated attack was measured (%d/%d)" % [measured, expected_attacks])

	print("")
	print("Known violations (allow list, reported to enemies team): %d" % allowed_seen.size())
	for key in allowed_seen:
		print("  - %s: %s" % [key, str(ALLOW_LIST[key])])
	print("Result: %d failure(s)" % failures)

	main.queue_free()
	await frames(2)
	quit(0 if failures == 0 else 1)
