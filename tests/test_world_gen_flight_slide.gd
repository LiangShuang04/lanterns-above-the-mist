extends SceneTree
## Story 027 AC-4: a player flying into a karst tower with the fly-forward input
## held slides along it and is not held (fixed physics frames, real player + flight).
## Builds the same karst mesh collision feature_stream.gd makes (Scenery._add_karst,
## trimesh shape) on the main scene and flies dead-on at the tower.
## Exit 0 all checks pass, 1 a check failed, 2 the scene or tower could not be built.

const TIMEOUT := 120.0
const TOWER_HEIGHT := 70.0
const TOWER_RADIUS_RATIO := 0.20
const START_CLEARANCE := 9.0
const START_HEIGHT := 30.0
const HOLD_FRAMES := 420
const HELD_STEP_M := 0.02
const MAX_HELD_FRAMES := 30
## More than the 9 m approach: a player held against a radius-14 m tower travels about 8 m and stops.
const MIN_SLIDING_M := 15.0

var failures := 0
var player: CharacterBody3D
var rig: Node3D
var flight: Node
var terrain: Terrain3D

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("test_world_gen_flight_slide timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func release_all() -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump", "dodge", "attack", "fly", "fly_down"]:
		Input.action_release(action)

func ground_at(x: float, z: float) -> float:
	return float(terrain.data.get_height(Vector3(x, 0.0, z)))

func tap(action: String) -> void:
	Input.action_press(action)
	await frames(2)
	Input.action_release(action)

func make_tower(center_x: float, center_z: float, height: float, br: float) -> StaticBody3D:
	var noise := FastNoiseLite.new()
	noise.seed = 6227
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 1.35
	noise.fractal_octaves = 4
	noise.fractal_gain = 0.55
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var spots: Array = []
	Scenery._add_karst(st, noise, 0.0, 0.0, br, height, 12, 7, Color(0.95, 0.96, 0.94), 3.0, 0.0, 0.0, 0, spots)
	st.index()
	var mesh := st.commit()
	var base_y := ground_at(center_x, center_z)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = Vector3(center_x, base_y, center_z)
	var body := StaticBody3D.new()
	body.name = "TestKarstTower"
	body.collision_layer = 1
	body.collision_mask = 1
	body.position = Vector3(center_x, base_y, center_z)
	var cs := CollisionShape3D.new()
	cs.shape = mesh.create_trimesh_shape()
	body.add_child(cs)
	var host := player.get_parent()
	host.add_child(mi)
	host.add_child(body)
	return body

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	if main == null:
		print("NOT RUN: scenes/main.tscn missing")
		check(false, "scenes/main.tscn loads")
		print("Result: %d failure(s)" % failures)
		quit(2)
		return
	root.add_child(main)
	current_scene = main
	await frames(30)
	player = main.get_node("Player") as CharacterBody3D
	terrain = main.get_node("Terrain") as Terrain3D
	rig = player.get_node("CameraRig")
	flight = player.get_node_or_null("SwordFlight")
	if player == null or terrain == null or flight == null:
		print("NOT RUN: Player / Terrain / SwordFlight missing")
		check(false, "player, terrain and SwordFlight exist")
		print("Result: %d failure(s)" % failures)
		quit(2)
		return
	if Game.state():
		Game.state().set_physics_process(false)
	for enemy in get_nodes_in_group("enemy"):
		enemy.set_physics_process(false)
		enemy.remove_from_group("enemy")
	if flight.has_method("set_bounds"):
		flight.call("set_bounds", INF, INF)
	release_all()
	var tower_x := 0.0
	var tower_z := -34.0
	var br := TOWER_HEIGHT * TOWER_RADIUS_RATIO
	var body := make_tower(tower_x, tower_z, TOWER_HEIGHT, br)
	var base_y := ground_at(tower_x, tower_z)
	check(body != null and body.get_child_count() == 1, "karst tower collision body built (radius %.1f m, height %.0f m)" % [br, TOWER_HEIGHT])
	await frames(5)

	# Player starts west of the tower at mid height, facing +X into the tower.
	var start := Vector3(tower_x - br - START_CLEARANCE, base_y + START_HEIGHT, tower_z)
	player.global_position = start
	player.velocity = Vector3.ZERO
	player.fall_peak = start.y
	player._set_state("idle")
	if rig:
		rig.yaw = -PI * 0.5
	await frames(3)
	await tap("fly")
	await frames(2)
	check(bool(flight.get("active")) and String(player.get("state")) == "fly", "flight mounted at the tower approach")
	player.global_position = start
	player.velocity = Vector3.ZERO
	await frames(2)

	Input.action_press("move_forward")
	var prev := player.global_position
	var max_held := 0
	var held_run := 0
	var travelled := 0.0
	var min_clear := INF
	var stop_pos := Vector3.ZERO
	for i in HOLD_FRAMES:
		await physics_frame
		var pos := player.global_position
		var step := Vector2(pos.x - prev.x, pos.z - prev.z).length()
		travelled += step
		if step < HELD_STEP_M:
			held_run += 1
			max_held = maxi(max_held, held_run)
			if held_run == MAX_HELD_FRAMES and stop_pos == Vector3.ZERO:
				stop_pos = pos
		else:
			held_run = 0
		min_clear = minf(min_clear, Vector2(pos.x - tower_x, pos.z - tower_z).length())
		prev = pos
	Input.action_release("move_forward")
	await frames(2)
	var final_pos := player.global_position
	if stop_pos != Vector3.ZERO:
		var contact := ""
		if player.get_slide_collision_count() > 0:
			var col := player.get_slide_collision(0)
			contact = " contact normal %s at %s" % [str(col.get_normal()), str(col.get_position())]
		print("held: player stopped at %s for %d+ frames with move_forward held (velocity %s, wall_min_slide_angle %.3f)%s" % [str(stop_pos), MAX_HELD_FRAMES, str(player.velocity), player.wall_min_slide_angle, contact])
	var around := Vector2(final_pos.x - tower_x, final_pos.z - tower_z).length()
	print("tower base (%.1f, %.1f) r=%.1f base_y=%.1f; start %s final (%.1f, %.1f, %.1f) travelled=%.1f m around=%.1f m min_clear=%.1f" % [tower_x, tower_z, br, base_y, str(start), final_pos.x, final_pos.y, final_pos.z, travelled, around, min_clear])
	check(max_held < MAX_HELD_FRAMES, "player was never held against the tower (longest run of < %.2f m steps: %d frames, limit %d)" % [HELD_STEP_M, max_held, MAX_HELD_FRAMES])
	check(travelled >= MIN_SLIDING_M, "player slid around the tower with input held (travelled %.1f m in %.1f s, minimum %.0f m)" % [travelled, float(HOLD_FRAMES) / 60.0, MIN_SLIDING_M])
	check(min_clear >= br - 1.5, "player never entered the tower collision (closest %.1f m from its axis, foot radius about %.1f m)" % [min_clear, br])
	print("Result: %d failure(s)" % failures)
	main.queue_free()
	await frames(3)
	quit(0 if failures == 0 else 1)
