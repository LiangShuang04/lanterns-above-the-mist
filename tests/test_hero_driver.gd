extends SceneTree
## Story 002b1: HeroDriver maps the player's movement state to HeroBody states.
## Fake player and fake body only; HeroBody itself is story 002a and lives elsewhere.

const Driver = preload("res://scripts/character/hero_driver.gd")
const DT := 1.0 / 60.0

var failures := 0

class FakePlayer extends Node:
	var state := "idle"
	var velocity := Vector3.ZERO
	var attack_kind := ""
	var stagger := 0.0
	var on_floor := true
	func is_on_floor() -> bool:
		return on_floor

class FakeBody extends Node:
	var record := true
	var plays: Array[String] = []
	var swords: Array[String] = []
	var last_speed := -1.0
	func has_state(name: String) -> bool:
		return true
	func play(name: String, blend := -1.0) -> bool:
		if record:
			plays.append(name)
		return true
	func play_sword(step: int, heavy := false, blend := 0.1) -> bool:
		if record:
			swords.append("sword_%d%s" % [step, "_heavy" if heavy else ""])
		return true
	func set_ground_speed(m_per_s: float) -> void:
		last_speed = m_per_s
	func current_clip() -> String:
		return ""

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("HeroDriver test timed out")
		quit(1)
	)

func _run() -> void:
	_locomotion()
	_one_shots()
	_sword_combo()
	_combo_window()
	_hit_react()
	_hit_hold()
	_death()
	_perf()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _fresh() -> Array:
	var player := FakePlayer.new()
	var body := FakeBody.new()
	var driver: RefCounted = Driver.new(player, body)
	return [player, body, driver]

func _locomotion() -> void:
	var f := _fresh()
	var player: FakePlayer = f[0]
	var body: FakeBody = f[1]
	var driver: RefCounted = f[2]
	player.state = "idle"
	for i in 5:
		driver.update(DT)
	check(body.plays == ["idle"], "idle plays the idle clip once: %s" % [body.plays])
	player.state = "walk"
	for i in 5:
		driver.update(DT)
	check(body.plays == ["idle", "walk"], "walk plays the walk clip once: %s" % [body.plays])
	player.velocity = Vector3(0.0, 0.0, 5.0)
	player.state = "run"
	driver.update(DT)
	check(body.plays.back() == "run" and is_equal_approx(body.last_speed, 5.0), "run at 5 m/s: clip %s, ground speed %.2f" % [body.plays.back(), body.last_speed])
	player.velocity = Vector3(3.0, 9.0, 4.0)
	driver.update(DT)
	check(is_equal_approx(body.last_speed, 5.0), "ground speed is horizontal only (3,9,4 -> 5.0): %.2f" % body.last_speed)
	player.velocity = Vector3(0.0, 0.0, 8.0)
	driver.update(DT)
	check(body.plays.back() == "sprint", "run at 8 m/s plays sprint: %s" % body.plays.back())
	player.on_floor = false
	driver.update(DT)
	check(is_equal_approx(body.last_speed, 0.0), "ground speed is 0 in the air: %.2f" % body.last_speed)
	player.free()
	body.free()

func _one_shots() -> void:
	var f := _fresh()
	var player: FakePlayer = f[0]
	var body: FakeBody = f[1]
	var driver: RefCounted = f[2]
	player.state = "jump"
	for i in 10:
		driver.update(DT)
	check(body.plays.count("jump_start") == 1, "jump_start fires once over 10 frames: %s" % [body.plays])
	player.state = "fall"
	for i in 10:
		driver.update(DT)
	check(body.plays.count("air") == 1, "air fires once over 10 frames: %s" % [body.plays])
	player.state = "land"
	for i in 10:
		driver.update(DT)
	check(body.plays.count("land") == 1, "land fires once over 10 frames: %s" % [body.plays])
	check(body.plays == ["jump_start", "air", "land"], "jump -> fall -> land order: %s" % [body.plays])
	for s in ["dodge", "cast", "meditate"]:
		player.state = s
		for i in 8:
			driver.update(DT)
		check(body.plays.count(s) == 1, "%s fires once over 8 frames: %s" % [s, body.plays])
	player.state = "idle"
	driver.update(DT)
	player.state = "jump"
	driver.update(DT)
	check(body.plays.count("jump_start") == 2, "jump_start fires again after a full cycle: %s" % [body.plays])
	player.free()
	body.free()

func _attack(player: FakePlayer, body: FakeBody, driver: RefCounted, kind: String) -> void:
	player.attack_kind = kind
	player.state = "attack"
	driver.update(DT)
	for i in 8:
		driver.update(DT)
	player.state = "idle"
	driver.update(DT)

func _sword_combo() -> void:
	var f := _fresh()
	var player: FakePlayer = f[0]
	var body: FakeBody = f[1]
	var driver: RefCounted = f[2]
	player.state = "idle"
	driver.update(DT)
	for i in 4:
		_attack(player, body, driver, "light")
	check(body.swords == ["sword_1", "sword_2", "sword_3", "sword_1"], "light attacks step the 3-hit combo and wrap: %s" % [body.swords])
	_attack(player, body, driver, "heavy")
	check(body.swords.back() == "sword_2_heavy", "heavy uses heavy=true (does not advance the combo): %s" % [body.swords])
	_attack(player, body, driver, "light")
	check(body.swords.back() == "sword_2", "light after heavy continues at the combo step: %s" % [body.swords])
	player.free()
	body.free()

func _combo_window() -> void:
	var f := _fresh()
	var player: FakePlayer = f[0]
	var body: FakeBody = f[1]
	var driver: RefCounted = f[2]
	player.state = "idle"
	driver.update(DT)
	_attack(player, body, driver, "light")
	for i in 60:
		driver.update(DT)
	_attack(player, body, driver, "light")
	check(body.swords == ["sword_1", "sword_1"], "combo restarts after %.1f s without a swing: %s" % [Driver.COMBO_WINDOW, body.swords])
	player.free()
	body.free()

func _hit_react() -> void:
	var f := _fresh()
	var player: FakePlayer = f[0]
	var body: FakeBody = f[1]
	var driver: RefCounted = f[2]
	player.state = "idle"
	driver.update(DT)
	player.stagger = 0.45
	driver.update(DT)
	driver.update(DT)
	check(body.plays.count("hit") == 1, "stagger rising edge plays hit once: %s" % [body.plays])
	player.stagger = 0.0
	driver.update(DT)
	player.stagger = 0.3
	driver.update(DT)
	check(body.plays.count("hit") == 2, "a second hit react plays hit again: %s" % [body.plays])
	player.free()
	body.free()

func _hit_hold() -> void:
	var f := _fresh()
	var player: FakePlayer = f[0]
	var body: FakeBody = f[1]
	var driver: RefCounted = f[2]
	player.state = "idle"
	driver.update(DT)
	player.stagger = 0.45
	driver.update(DT)
	driver.update(DT)
	check(body.plays.back() == "hit" and body.plays.count("hit") == 1, "hit plays once on the stagger rising edge: %s" % [body.plays])
	player.velocity = Vector3(0.0, 0.0, 5.0)
	driver.update(DT)
	check(body.plays.back() == "hit", "held state does not cancel the hit clip while stagger > 0: %s" % [body.plays])
	player.stagger = 0.0
	driver.update(DT)
	check(body.plays.back() == "idle", "returns to the held state at stagger 0: %s" % [body.plays])
	player.free()
	body.free()

func _death() -> void:
	var vitals := Game.vitals()
	if vitals == null:
		check(false, "Vitals autoload missing; cannot test death")
		return
	var f := _fresh()
	var player: FakePlayer = f[0]
	var body: FakeBody = f[1]
	var driver: RefCounted = f[2]
	player.state = "run"
	player.velocity = Vector3(0.0, 0.0, 6.0)
	driver.update(DT)
	vitals.dead = true
	player.state = "idle"
	for i in 10:
		driver.update(DT)
	vitals.dead = false
	player.state = "idle"
	driver.update(DT)
	check(body.plays == ["run", "death", "idle"], "vitals death plays death once, blocks other states, and recovers: %s" % [body.plays])
	player.free()
	body.free()

func _perf() -> void:
	var f := _fresh()
	var player: FakePlayer = f[0]
	var body: FakeBody = f[1]
	body.record = false
	var driver: RefCounted = f[2]
	var states := ["idle", "walk", "run", "jump", "fall", "land", "attack", "dodge", "cast", "meditate"]
	var i := 0
	var t0 := Time.get_ticks_usec()
	for n in 6000:
		player.state = states[i % states.size()]
		i += 1
		driver.update(DT)
	var us := float(Time.get_ticks_usec() - t0) / 6000.0
	check(us < 50.0, "update() costs %.3f us per call, under the 50 us (0.05 ms) budget" % us)
	player.free()
	body.free()