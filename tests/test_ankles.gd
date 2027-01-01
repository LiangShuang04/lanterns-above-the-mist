extends "res://tests/run_tests.gd"
## Story 001: ankles follow the shins.
##
## Drives the REAL player (physics on) over flat ground, a 20 degree slope and
## steps, at idle, walk, run and landing, and samples once per physics tick
## (not per rendered frame, so counts and per-tick slip do not depend on the
## machine's rendering speed):
##   AC-1  the foot-to-shin angle stays within 3 degrees of the rest pose,
##   AC-2  no sole corner (heel/toe of the foot mesh) sinks more than 2 cm,
##   AC-3  planted-foot drift is no worse than the pre-fix baseline.
## On the unchanged code AC-1 fails everywhere (the foot is aligned to the
## ground normal, never to the leg) — that failure is the AC-4 evidence.
##
## The foot-to-shin angle is measured in the foot node's LOCAL frame (the foot
## is a child of the shin): the deviation of the current local basis from the
## rest local basis. The sole corners are the mesh-space min-Y face corners of
## every MeshInstance3D under each foot, transformed to world space per frame.

const ANGLE_LIMIT_DEG := 3.0
const SINK_LIMIT := 0.02
## Story tiptoe fix: standing and walk mid-stance must put the whole sole on
## the floor by themselves (hip raised, leg straight; the foot is never
## rotated toward the ground).
const SOLE_FLAT_IDLE_DEG := 3.0
const SOLE_FLAT_WALK_DEG := 6.0
const SOLE_CONTACT_TOL := 0.01
const SLOPE_DEG := 20.0
const STEP_RISE := 0.18
const STEP_RUN := 0.9
const STEP_COUNT := 4
## Worst planted-foot slip per physics tick in metres, measured on the pre-fix
## code with this exact metric (REPORT.md). AC-3: the fix must not skate worse
## than baseline + 5 mm.
const BASE_DRIFT := {
	"flat_idle": 0.0,
	"flat_walk": 0.0,
	"flat_run": 0.1206,
	"flat_land": 0.0,
	"slope_idle": 0.0,
	"slope_walk_up": 0.0307,
	"slope_run_up": 0.1046,
	"slope_walk_down": 0.0292,
	"slope_run_down": 0.1188,
	"steps_idle": 0.0,
	"steps_walk_down": 0.0,
	"steps_walk_top": 0.0127,
	"steps_land_up": 0.0454,
}
const Gait = preload("res://scripts/character/run_gait.gd")
const EXPECTED := ["flat_idle", "flat_walk", "flat_run", "flat_land", "slope_idle",
	"slope_walk_up", "slope_run_up", "slope_walk_down", "slope_run_down",
	"steps_idle", "steps_walk_down", "steps_walk_top", "steps_land_up"]

## Emits once per physics tick AFTER every node's _physics_process has run, so
## awaiting it resumes exactly once per tick with the tick's final pose ready.
class PhysicsTicker extends Node:
	signal ticked

	func _init() -> void:
		process_physics_priority = 1000000
		process_mode = Node.PROCESS_MODE_ALWAYS

	func _physics_process(_delta: float) -> void:
		ticked.emit()

var ticker: PhysicsTicker

## side -> Array of {"node": MeshInstance3D, "corners": Array[Vector3]} in mesh space.
var soles := {}
var mode := ""
## key+side -> {"pos": Vector3, "f": float} last grounded sample, for slip tracking.
var last_ground := {}
var worst_angle := {}
var worst_sink := {}
var worst_drift := {}
var sample_counts := {}
var worst_sole_flat_idle := 0.0
var worst_sole_contact_idle := 0.0
var worst_sole_flat_walk := 0.0
var worst_sole_contact_walk := 0.0
var sole_samples_idle := 0
var sole_samples_walk := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(300.0).timeout.connect(func():
		push_error("Test suite timed out")
		quit(1)
	)

## Wait `count` physics ticks, resuming after each tick's updates. Never waits
## on process_frame, so a slow or fast renderer cannot merge or skip ticks.
func frames(count: int) -> void:
	if ticker == null:
		ticker = PhysicsTicker.new()
		ticker.name = "AnklePhysicsTicker"
		root.add_child(ticker)
	for i in range(count):
		await ticker.ticked

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	var platform := _box(main, Vector3(100, 29.5, 100), Vector3(100, 1, 100))
	platform.name = "AnklePlatform"
	_build_slope(main)
	_build_steps(main)
	var player := main.get_node("Player") as CharacterBody3D
	await frames(30)
	_collect_soles(player)
	_diagnostics(player)
	await _flat_checks(player)
	await _sole_checks(player)
	await _slope_checks(player)
	await _steps_checks(player)
	_release_inputs()
	await frames(10)
	_report()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _box(parent: Node, at: Vector3, size: Vector3, rot := Basis.IDENTITY) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	parent.add_child(body)
	body.global_transform = Transform3D(rot, at)
	return body

func _build_slope(parent: Node) -> void:
	## Walkable 20 degree slope at x=130: surface y = 30.05 + (115 - z) * tan(20), z in [99, 115].
	var slope := _box(parent, Vector3(130, 32.725, 106.914), Vector3(10, 0.5, 17), Basis(Vector3.RIGHT, deg_to_rad(SLOPE_DEG)))
	slope.name = "AnkleSlope"

func _build_steps(parent: Node) -> void:
	## Four 0.18 m risers at x=130 rising toward -z from the platform top (y = 30.0) at z = 103,
	## with a landing at y = 30.72 beyond them.
	for i in STEP_COUNT:
		var rise: float = STEP_RISE * float(i + 1)
		var h: float = rise + 0.05
		var step := _box(parent, Vector3(130, 30.0 + h * 0.5 - 0.05, 103.0 - STEP_RUN * float(i + 0.5)), Vector3(6, h, STEP_RUN))
		step.name = "AnkleStep%d" % i
	var landing := _box(parent, Vector3(130, 30.0 + 0.77 * 0.5 - 0.05, 98.2), Vector3(6, 0.77, 2.4))
	landing.name = "AnkleLanding"

func _exclusions(player: Node3D) -> Array:
	var list: Array = [player.get_rid()]
	for node in player.find_children("*", "CollisionObject3D", true, false):
		list.append(node.get_rid())
	return list

func _meshes_under(foot: Node3D) -> Array:
	var meshes: Array = []
	if foot is MeshInstance3D and (foot as MeshInstance3D).mesh != null:
		meshes.append(foot)
	meshes.append_array(foot.find_children("*", "MeshInstance3D", true, false))
	return meshes

func _collect_soles(player: CharacterBody3D) -> void:
	for side in ["l", "r"]:
		var foot: Node3D = player.parts["foot_" + side]
		var entries: Array = []
		for m in _meshes_under(foot):
			var mesh: Mesh = (m as MeshInstance3D).mesh
			if mesh == null:
				continue
			var aabb: AABB = mesh.get_aabb()
			var lo: Vector3 = aabb.position
			var hi: Vector3 = aabb.end
			entries.append({"node": m, "corners": [
				Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z),
				Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z)]})
		soles[side] = entries

func _diagnostics(player: CharacterBody3D) -> void:
	for side in ["l", "r"]:
		var rest: Transform3D = player.rests["foot_" + side]
		print("foot_%s rest local basis %s origin %s" % [side, rest.basis, rest.origin])
	# Standing on clean flat ground: where is the boot relative to the foot origin?
	await _place(player, Vector3(140, 30.05, 60), 0.0, 60)
	var hit: Dictionary = player._ground(player.global_position)
	print("player origin %s, ground hit %s" % [player.global_position, hit.get("position", "none")])
	for side in ["l", "r"]:
		var foot: Node3D = player.parts["foot_" + side]
		print("foot_%s origin above player origin %.3f" % [side, foot.global_position.y - player.global_position.y])
		for entry in soles[side]:
			var node: MeshInstance3D = entry.node
			var world: AABB = node.global_transform * (node.mesh as Mesh).get_aabb()
			print("foot_%s mesh world aabb min y %.4f (sole vs ground %.4f)" % [side, world.position.y, world.position.y - (hit.get("position", player.global_position) as Vector3).y])

## One physics tick of AC-1/AC-2/AC-3 sampling for both feet.
func _sample_frame(player: CharacterBody3D, key: String) -> void:
	for side in ["l", "r"]:
		var foot: Node3D = player.parts["foot_" + side]
		var rest: Transform3D = player.rests["foot_" + side]
		var rel: Basis = rest.basis.inverse() * foot.basis
		var dev: float = rad_to_deg(acos(clampf((rel.x.x + rel.y.y + rel.z.z - 1.0) * 0.5, -1.0, 1.0)))
		worst_angle[key] = maxf(worst_angle.get(key, -1.0), dev)
		worst_sink[key] = maxf(worst_sink.get(key, -INF), _sole_sink(player, side))
		var grounded := false
		var f := 0.0
		if mode == "run":
			f = fposmod(player.phase / TAU + (0.5 if side == "r" else 0.0), 1.0)
			grounded = f < Gait.STANCE
		else:
			grounded = (player.feet[side] as Dictionary).planted
		var id: String = key + side
		if grounded:
			var plant_point: Vector3 = Vector3.INF
			if mode != "run":
				plant_point = (player.feet[side] as Dictionary).point
			if last_ground.has(id):
				var last: Dictionary = last_ground[id]
				var delta: float = f - (last.f as float)
				# Only consecutive physics ticks of the same stance/plant window
				# count: no sampling gap (player.time), no phase wrap, and in
				# walk/idle the plant anchor itself must not have moved (a
				# re-plant is a step, not skating — the same rule run_tests uses).
				var fresh: bool = player.time - (last.t as float) < 0.04
				var contiguous: bool = delta > -0.5 and delta < 0.2 if mode == "run" else plant_point.distance_to(last.point) < 0.001
				if fresh and contiguous:
					var prev: Vector3 = last.pos
					var slip: Vector2 = Vector2(foot.global_position.x - prev.x, foot.global_position.z - prev.z)
					worst_drift[key] = maxf(worst_drift.get(key, 0.0), slip.length())
			last_ground[id] = {"pos": foot.global_position, "f": f if mode == "run" else -1.0, "t": player.time, "point": plant_point}
		else:
			last_ground.erase(id)
	sample_counts[key] = sample_counts.get(key, 0) + 1

func _sole_sink(player: CharacterBody3D, side: String) -> float:
	var query := PhysicsRayQueryParameters3D.new()
	query.collision_mask = 1
	query.exclude = _exclusions(player)
	var worst := -INF
	for entry in soles[side]:
		var node: MeshInstance3D = entry.node
		for c in entry.corners:
			var p: Vector3 = node.global_transform * (c as Vector3)
			query.from = p + Vector3.UP * 0.45
			query.to = p - Vector3.UP * 0.45
			var hit := player.get_world_3d().direct_space_state.intersect_ray(query)
			if hit.is_empty():
				continue
			worst = maxf(worst, (hit.position as Vector3).y - p.y)
	return worst

func _place(player: CharacterBody3D, pos: Vector3, yaw: float, settle := 30) -> void:
	_release_inputs()
	player.global_position = pos
	player.velocity = Vector3.ZERO
	player.model.rotation.y = yaw
	player.get_node("CameraRig").yaw = yaw
	await frames(settle)

func _release_inputs() -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump"]:
		Input.action_release(action)

func _sample_while(player: CharacterBody3D, key: String, count: int, states: Array) -> void:
	for i in count:
		await frames(1)
		if player.is_on_floor() and states.has(player.state):
			_sample_frame(player, key)

func _flat_checks(player: CharacterBody3D) -> void:
	await _place(player, Vector3(100, 30.05, 100), 0.0)
	mode = "idle"
	await _sample_while(player, "flat_idle", 60, ["idle"])
	# Hold forward: walk first, the automatic run dwell (0.6 s) then blends into run.
	Input.action_press("move_forward")
	mode = "walk"
	await _sample_while(player, "flat_walk", 34, ["walk"])
	mode = "run"
	await _sample_while(player, "flat_run", 150, ["run"])
	_release_inputs()
	await _place(player, Vector3(100, 30.05, 100), 0.0, 40)
	# Landing crouch: standing jump, then a 2.5 m drop.
	Input.action_press("jump")
	await frames(1)
	Input.action_release("jump")
	mode = "idle"
	for i in 60:
		await frames(1)
		if player.state == "land":
			_sample_frame(player, "flat_land")
	await frames(30)
	player.global_position += Vector3.UP * 2.5
	player.velocity = Vector3.ZERO
	for i in 180:
		await frames(1)
		if player.state == "land":
			_sample_frame(player, "flat_land")
		elif player.is_on_floor() and player.state in ["idle", "walk"]:
			break
	await frames(40)

func _slope_checks(player: CharacterBody3D) -> void:
	# Stand on the slope: surface y = 30.05 + (115 - z) * tan(20).
	await _place(player, Vector3(130, 31.9, 110.0), 0.0, 40)
	mode = "idle"
	await _sample_while(player, "slope_idle", 50, ["idle"])
	# Walk up (-z is uphill at yaw 0).
	await _place(player, Vector3(130, 31.2, 113.0), 0.0, 30)
	Input.action_press("move_forward")
	mode = "walk"
	await _sample_while(player, "slope_walk_up", 60, ["walk"])
	mode = "run"
	await _sample_while(player, "slope_run_up", 45, ["run"])
	_release_inputs()
	# Walk and run down (+z): face downhill with yaw PI.
	await _place(player, Vector3(130, 35.6, 100.6), PI, 40)
	Input.action_press("move_forward")
	mode = "walk"
	await _sample_while(player, "slope_walk_down", 90, ["walk"])
	_release_inputs()
	await _place(player, Vector3(130, 35.9, 100.2), PI, 40)
	Input.action_press("move_forward")
	await frames(70)
	mode = "run"
	await _sample_while(player, "slope_run_down", 40, ["run"])
	_release_inputs()

func _steps_checks(player: CharacterBody3D) -> void:
	# The capsule cannot climb a vertical riser (0.18 m blocks it; the game only
	# mantles 0.35 m+), so the steps cover what the character can do there: idle
	# on a tread, walk down the treads, walk the top landing, and jump onto a
	# tread (landing crouch on step geometry).
	# Idle standing on step 2 (top y = 30.54, z in [100.3, 101.2]).
	await _place(player, Vector3(130, 30.56, 100.9), 0.0, 40)
	mode = "idle"
	await _sample_while(player, "steps_idle", 45, ["idle"])
	# Walk down from the landing to the platform.
	await _place(player, Vector3(130, 30.74, 98.4), PI, 30)
	Input.action_press("move_forward")
	mode = "walk"
	await _sample_while(player, "steps_walk_down", 130, ["walk"])
	_release_inputs()
	# Walk the top landing and the treads level with it.
	await _place(player, Vector3(130, 30.74, 99.2), PI, 30)
	Input.action_press("move_forward")
	mode = "walk"
	await _sample_while(player, "steps_walk_top", 60, ["walk"])
	_release_inputs()
	# Jump onto the first tread from the platform and land on it.
	await _place(player, Vector3(130, 30.05, 105.2), 0.0, 30)
	Input.action_press("move_forward")
	await frames(12)
	Input.action_press("jump")
	await frames(1)
	Input.action_release("jump")
	mode = "walk"
	for i in 110:
		await frames(1)
		if player.global_position.y > 30.1 and player.state in ["land", "walk", "idle"]:
			_sample_frame(player, "steps_land_up")
	_release_inputs()
	var on_steps: bool = player.global_position.y > 30.1
	check(on_steps, "Jump landed on the steps: y=%.2f z=%.2f" % [player.global_position.y, player.global_position.z])

## Story tiptoe fix: sample idle and walk mid-stance; the sole must lie flat
## on the floor with heel AND toe corners on it (the hip raises, the leg
## straightens — the foot itself is never rotated toward the ground).
func _sole_checks(player: CharacterBody3D) -> void:
	await _place(player, Vector3(100, 30.05, 100), 0.0, 60)
	for i in 40:
		await frames(1)
		for side in ["l", "r"]:
			var m := _sole_metrics(player, side)
			worst_sole_flat_idle = maxf(worst_sole_flat_idle, float(m.flat_deg))
			worst_sole_contact_idle = maxf(worst_sole_contact_idle, float(m.contact))
			sole_samples_idle += 1
	Input.action_press("move_forward")
	# Wait for a steady walk: the first cycle after leaving idle is still
	# settling (and the heel rises again at toe-off), so sample only mid-stance
	# once the player is at walking speed.
	for i in 400:
		await frames(1)
		if player.state == "walk" and player.velocity.length() > 3.5:
			break
	for i in 400:
		await frames(1)
		if player.state != "walk" or player.velocity.length() < 3.5:
			continue
		var f_global: float = fposmod(player.phase, TAU) / TAU
		for side in ["l", "r"]:
			var f: float = fposmod(f_global + (0.5 if side == "r" else 0.0), 1.0)
			if f > 0.22 and f < 0.28:
				var m := _sole_metrics(player, side)
				worst_sole_flat_walk = maxf(worst_sole_flat_walk, float(m.flat_deg))
				worst_sole_contact_walk = maxf(worst_sole_contact_walk, float(m.contact))
				sole_samples_walk += 1
	Input.action_release("move_forward")
	await frames(10)

## Worst sole tilt (deg, heel-centre to toe-centre line) and worst corner
## distance to the floor (m, ray-cast per sole corner) for one foot.
func _sole_metrics(player: CharacterBody3D, side: String) -> Dictionary:
	var forward: Vector3 = -player.model.global_basis.z
	var foot: Node3D = player.parts["foot_" + side]
	var heel_pts := PackedVector3Array()
	var toe_pts := PackedVector3Array()
	var contact := 0.0
	for entry in soles[side]:
		var node: MeshInstance3D = entry.node
		for c in entry.corners:
			var p: Vector3 = node.global_transform * (c as Vector3)
			var q := PhysicsRayQueryParameters3D.new()
			q.collision_mask = 1
			q.exclude = _exclusions(player)
			q.from = p + Vector3.UP * 0.45
			q.to = p - Vector3.UP * 0.45
			var hit := player.get_world_3d().direct_space_state.intersect_ray(q)
			var gy: float = (hit.get("position") as Vector3).y if not hit.is_empty() else player.global_position.y
			contact = maxf(contact, absf(p.y - gy))
			if (p - foot.global_position).dot(forward) >= 0.0:
				toe_pts.push_back(p)
			else:
				heel_pts.push_back(p)
	var flat := 0.0
	if heel_pts.size() > 0 and toe_pts.size() > 0:
		var hc := Vector3.ZERO
		for p in heel_pts:
			hc += p
		hc /= heel_pts.size()
		var tc := Vector3.ZERO
		for p in toe_pts:
			tc += p
		tc /= toe_pts.size()
		var line := tc - hc
		var horiz := Vector3(line.x, 0.0, line.z)
		if horiz.length_squared() > 1e-8:
			flat = rad_to_deg(line.angle_to(horiz))
	return {"flat_deg": flat, "contact": contact}

func _report() -> void:
	print("---- ankle sampling summary ----")
	for key in EXPECTED:
		check(sample_counts.get(key, 0) > 20, "coverage %s: %d sampled ticks" % [key, sample_counts.get(key, 0)])
	for key in worst_angle:
		print("angle %-16s worst %.2f deg over %d ticks" % [key, worst_angle[key], sample_counts.get(key, 0)])
	for key in worst_sink:
		print("sink  %-16s worst %.4f m" % [key, worst_sink[key]])
	for key in worst_drift:
		print("drift %-16s worst %.4f m/tick (baseline %.4f)" % [key, worst_drift[key], BASE_DRIFT.get(key, 0.0)])
	for key in worst_angle:
		check(worst_angle[key] <= ANGLE_LIMIT_DEG and sample_counts.get(key, 0) > 20,
			"AC-1 %s: foot-to-shin deviation %.2f deg <= %.1f (%d ticks)" % [key, worst_angle[key], ANGLE_LIMIT_DEG, sample_counts.get(key, 0)])
	for key in worst_sink:
		check(worst_sink[key] <= SINK_LIMIT and sample_counts.get(key, 0) > 20,
			"AC-2 %s: sole sink %.4f m <= %.2f (%d ticks)" % [key, worst_sink[key], SINK_LIMIT, sample_counts.get(key, 0)])
	for key in worst_drift:
		check(worst_drift[key] <= BASE_DRIFT.get(key, 0.0) + 0.005,
			"AC-3 %s: planted slip %.4f m/tick <= baseline %.4f + 0.005" % [key, worst_drift[key], BASE_DRIFT.get(key, 0.0)])
	print("sole  idle tilt %.2f deg contact %.4f m (%d samples); walk tilt %.2f deg contact %.4f m (%d samples)" % [worst_sole_flat_idle, worst_sole_contact_idle, sole_samples_idle, worst_sole_flat_walk, worst_sole_contact_walk, sole_samples_walk])
	check(sole_samples_idle > 20, "SOLE-FLAT idle coverage: %d samples" % sole_samples_idle)
	check(worst_sole_contact_idle <= SOLE_CONTACT_TOL, "SOLE-FLAT idle: heel+toe corners within %.2f m of the floor (worst %.4f m)" % [SOLE_CONTACT_TOL, worst_sole_contact_idle])
	check(worst_sole_flat_idle <= SOLE_FLAT_IDLE_DEG, "SOLE-FLAT idle: sole tilt %.2f deg <= %.1f" % [worst_sole_flat_idle, SOLE_FLAT_IDLE_DEG])
	check(sole_samples_walk > 2, "SOLE-FLAT walk coverage: %d samples" % sole_samples_walk)
	check(worst_sole_contact_walk <= SOLE_CONTACT_TOL, "SOLE-FLAT walk mid-stance: heel+toe corners within %.2f m of the floor (worst %.4f m)" % [SOLE_CONTACT_TOL, worst_sole_contact_walk])
	check(worst_sole_flat_walk <= SOLE_FLAT_WALK_DEG, "SOLE-FLAT walk mid-stance: sole tilt %.2f deg <= %.1f" % [worst_sole_flat_walk, SOLE_FLAT_WALK_DEG])