extends SceneTree
## Story 001b AC-3: one contact-sheet PNG of the real player's gait, side view.
## Run WITH a window (the lead runs it on main and on the branch, unchanged):
##   godot --path . --script res://tools/ankle_sheet.gd -- <out.png>
## Tiles: top row = the 6 run phases, middle row = idle + 4 walk phases,
## bottom row = uphill, downhill, stairs — so main and branch sheets can be
## compared row by row. The test floor/slope/stairs are visible checkered
## boxes matching every collider, the HUD (all CanvasLayers) is hidden, the
## world gets a bright neutral background, and the tracking camera sits at
## knee height, exactly side on, with the figure filling ~80% of the tile
## height and the ground line under the feet in view.
## Only public player/rig fields are used (global_position, velocity, state,
## phase, model), so it also runs on an older player.gd. The game's camera
## rig keeps yaw 0 so move_forward stays consistent with the stairs and slope
## layout. Phases are sampled with Engine.time_scale slowed down; the sheet is
## one image with a label burned into every tile.

const TILE_W := 360
const TILE_H := 480
const COLS := 6
const ROWS := 3
const SLOW := 0.25
const WALK_TARGETS := [0.0, 0.25, 0.5, 0.75]
const RUN_TARGETS := [0.0, 1.0 / 6.0, 2.0 / 6.0, 3.0 / 6.0, 4.0 / 6.0, 5.0 / 6.0]
const TERRAIN_TARGET := 0.25
## Knee-height camera, exactly side on (+X, no yaw). Pulled back and aimed a
## little low so the whole figure plus a clear margin of ground sit inside the
## tile: the boots and the ground line under them are never cut off at the
## bottom edge, even with gait bob. Figure fills roughly three quarters of the
## tile height.
const CAM_OFFSET := Vector3(2.6, 0.5, 0.0)
const CAM_LOOK_HEIGHT := 0.78
const CAM_FOV := 50.0
const CHECK_LIGHT := Color(0.72, 0.72, 0.74, 1.0)
const CHECK_DARK := Color(0.45, 0.45, 0.48, 1.0)
const PLATFORM_AT := Vector3(100, 29.5, 100)
const SLOPE_AT := Vector3(130, 32.725, 106.914)
const SLOPE_SIZE := Vector3(10, 0.5, 17)
const SLOPE_ROT_DEG := 20.0
const STEP_RISE := 0.18
const STEP_RUN := 0.9
const STEP_COUNT := 4
const TRACK_CAM_SRC := """
extends Camera3D
var target: Node3D
var offset := Vector3(2.6, 0.5, 0.0)
var look_at_height := 0.78
func _process(_delta: float) -> void:
	if target == null or not is_instance_valid(target):
		return
	global_position = target.global_position + offset
	look_at(target.global_position + Vector3(0.0, look_at_height, 0.0), Vector3.UP)
	var model = target.get("model")
	if model != null:
		model.visible = true
"""

var failures := 0
var sheet: Image
var tile_w := TILE_W
var tile_h := TILE_H
var label_layer: CanvasLayer
var label: Label
var tile_index := 0
var out_path := ""
var check_material: StandardMaterial3D

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("ankle_sheet: usage: godot --path . --script res://tools/ankle_sheet.gd -- <out.png>")
		quit(1)
		return
	out_path = args[0]
	call_deferred("_run")
	create_timer(900.0).timeout.connect(func():
		push_error("ankle_sheet: timed out")
		quit(1)
	)

func _run() -> void:
	DisplayServer.window_set_size(Vector2i(TILE_W, TILE_H))
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(60)
	var dn: Node = main.get_node_or_null("DayNight")
	if dn and dn.has_method("set_hour"):
		dn.paused = true
		dn.set_hour(16.5)
	var player := main.get_node("Player") as CharacterBody3D
	_make_label()
	_hide_huds()
	_make_bright_environment(main)
	_make_tracking_camera(player)
	_make_check_material()
	_make_terrain(main)
	sheet = Image.create(COLS * tile_w, ROWS * tile_h, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.25, 0.25, 0.27, 1.0))
	# idle
	await _place(player, Vector3(100, 30.05, 100), 0.0)
	await _frames(60)
	await _capture(player, "idle", Vector2i(0, 1))
	# walk: the first 0.6 s of move_forward is the walk dwell
	Input.action_press("move_forward")
	Engine.time_scale = SLOW
	await _until_state(player, "walk", 240)
	for i in WALK_TARGETS.size():
		await _capture_phase(player, float(WALK_TARGETS[i]), "walk", "walk %d/4" % (i + 1), Vector2i(1 + i, 1))
	Input.action_release("move_forward")
	Engine.time_scale = 1.0
	await _frames(20)
	# run: hold forward through the dwell until the run state, then 6 phases
	await _place(player, Vector3(100, 30.05, 100), 0.0)
	Input.action_press("move_forward")
	Engine.time_scale = SLOW
	await _until_state(player, "run", 600)
	for i in RUN_TARGETS.size():
		await _capture_phase(player, float(RUN_TARGETS[i]), "run", "run %d/6" % (i + 1), Vector2i(i, 0))
	Input.action_release("move_forward")
	Engine.time_scale = 1.0
	await _frames(20)
	# uphill (-z is uphill at yaw 0)
	await _place(player, Vector3(130, 31.9, 110.0), 0.0)
	Input.action_press("move_forward")
	Engine.time_scale = SLOW
	await _frames(90)
	await _capture_phase(player, TERRAIN_TARGET, "", "uphill", Vector2i(0, 2))
	Input.action_release("move_forward")
	Engine.time_scale = 1.0
	await _frames(20)
	# downhill: face +z with yaw PI
	await _place(player, Vector3(130, 35.6, 100.6), PI)
	Input.action_press("move_forward")
	Engine.time_scale = SLOW
	await _frames(90)
	await _capture_phase(player, TERRAIN_TARGET, "", "downhill", Vector2i(1, 2))
	Input.action_release("move_forward")
	Engine.time_scale = 1.0
	await _frames(20)
	# stairs: walk down the treads from the landing (the capsule cannot climb
	# a 0.18 m riser; test_ankles walks them down, so the sheet does too)
	await _place(player, Vector3(130, 30.74, 98.4), PI)
	Input.action_press("move_forward")
	Engine.time_scale = SLOW
	await _capture_stairs(player)
	Input.action_release("move_forward")
	Engine.time_scale = 1.0
	await _frames(10)
	DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())
	var err := sheet.save_png(out_path)
	if err != OK:
		push_error("ankle_sheet: cannot write %s (err %d)" % [out_path, err])
		quit(1)
		return
	print("ankle_sheet: wrote %s (%dx%d, %d tiles)" % [out_path, sheet.get_width(), sheet.get_height(), tile_index])
	main.queue_free()
	await _frames(3)
	quit(0)

func _make_label() -> void:
	label_layer = CanvasLayer.new()
	label_layer.layer = 100
	root.add_child(label_layer)
	label = Label.new()
	label.position = Vector2(10, tile_h - 54)
	label.add_theme_font_size_override("font_size", 30)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_shadow_color", Color.BLACK)
	label.add_theme_constant_override("shadow_outline_size", 8)
	label_layer.add_child(label)

## Hides every CanvasLayer (the game HUD, the rig hint, ...) except this
## tool's own label layer, so nothing covers the tiles.
func _hide_huds() -> void:
	for c in root.get_children():
		if c != label_layer:
			_hide_huds_under(c)

func _hide_huds_under(node: Node) -> void:
	if node is CanvasLayer:
		(node as CanvasLayer).visible = false
	for c in node.get_children():
		_hide_huds_under(c)

## Bright neutral studio look: flat light background + soft ambient fill, so
## the figure is never dark and the ground line reads clearly.
func _make_bright_environment(main: Node) -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.85, 0.86, 0.88, 1.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.92, 0.92, 0.94, 1.0)
	env.ambient_light_energy = 1.0
	var we := main.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we != null:
		we.environment = env

func _make_tracking_camera(player: CharacterBody3D) -> void:
	var cam := Camera3D.new()
	var s := GDScript.new()
	s.source_code = TRACK_CAM_SRC
	var reload_err := s.reload()
	if reload_err != OK:
		push_error("ankle_sheet: tracking camera script failed to compile (err %d)" % reload_err)
	cam.set_script(s)
	cam.set("target", player)
	cam.set("offset", CAM_OFFSET)
	cam.set("look_at_height", CAM_LOOK_HEIGHT)
	cam.fov = CAM_FOV
	cam.current = true
	root.add_child(cam)

func _make_check_material() -> void:
	var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	for y in 256:
		for x in 256:
			var cell := ((x / 32) + (y / 32)) % 2
			img.set_pixel(x, y, CHECK_LIGHT if cell == 0 else CHECK_DARK)
	var tex := ImageTexture.create_from_image(img)
	check_material = StandardMaterial3D.new()
	check_material.albedo_texture = tex
	check_material.uv1_triplanar = true
	check_material.uv1_scale = Vector3(0.25, 0.25, 0.25)

func _make_terrain(parent: Node) -> void:
	_box(parent, PLATFORM_AT, Vector3(100, 1, 100), Basis.IDENTITY, "SheetPlatform")
	_box(parent, SLOPE_AT, SLOPE_SIZE, Basis(Vector3.RIGHT, deg_to_rad(SLOPE_ROT_DEG)), "SheetSlope")
	for i in STEP_COUNT:
		var rise: float = STEP_RISE * float(i + 1)
		var h: float = rise + 0.05
		_box(parent, Vector3(130, 30.0 + h * 0.5 - 0.05, 103.0 - STEP_RUN * float(i + 0.5)), Vector3(6, h, STEP_RUN), Basis.IDENTITY, "SheetStep%d" % i)
	_box(parent, Vector3(130, 30.0 + 0.77 * 0.5 - 0.05, 98.2), Vector3(6, 0.77, 2.4), Basis.IDENTITY, "SheetLanding")

## A visible checkered box matching every collider, so the floor, slope and
## stairs read clearly under the feet instead of the figure floating.
func _box(parent: Node, at: Vector3, size: Vector3, rot: Basis, name: String) -> void:
	var body := StaticBody3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	parent.add_child(body)
	body.global_transform = Transform3D(rot, at)
	body.name = name
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = check_material
	body.add_child(mi)

func _place(player: CharacterBody3D, pos: Vector3, yaw: float) -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump"]:
		Input.action_release(action)
	player.global_position = pos
	player.velocity = Vector3.ZERO
	player.model.rotation.y = yaw
	# Movement is camera-relative, so the rig must face the travel direction
	# too (the same trick test_ankles uses); the sheet's own tracking camera
	# keeps the side view regardless.
	var rig: Node3D = player.get_node("CameraRig")
	rig.yaw = yaw
	await _frames(40)

func _until_state(player: CharacterBody3D, want: String, max_frames: int) -> void:
	for i in max_frames:
		if player.state == want:
			return
		await _frames(1)
	print("ankle_sheet: warning: state never became %s (stuck at %s)" % [want, player.state])

func _phase(player: CharacterBody3D) -> float:
	return fposmod(player.phase / TAU, 1.0)

## Steps physics until the leg phase reaches `target` on a fresh cycle (a phase
## already past the target waits for the wrap), then captures into `slot`.
func _capture_phase(player: CharacterBody3D, target: float, want_state: String, tile: String, slot: Vector2i) -> void:
	var prev := _phase(player)
	var past := prev >= target
	var steps := 0
	while steps < 3000:
		await _frames(1)
		steps += 1
		var f := _phase(player)
		if f < prev:
			past = false
		prev = f
		if not past and f >= target and (want_state.is_empty() or player.state == want_state):
			await _capture(player, tile, slot)
			return
		if f >= target:
			past = true
	await _capture(player, tile + " (phase timeout)", slot)

func _capture_stairs(player: CharacterBody3D) -> void:
	for i in 3000:
		await _frames(1)
		var pos: Vector3 = player.global_position
		var on_steps: bool = pos.z > 99.8 and pos.z < 102.9 and pos.y > 30.05 and pos.y < 30.75
		var walking: bool = player.state == "walk" or player.state == "run"
		if on_steps and walking and _phase(player) > 0.15:
			await _capture(player, "stairs", Vector2i(2, 2))
			return
	await _capture(player, "stairs (timeout)", Vector2i(2, 2))

func _capture(player: CharacterBody3D, tile: String, slot: Vector2i) -> void:
	label.text = tile
	await _frames(1)
	var img := root.get_viewport().get_texture().get_image()
	if img.get_width() != tile_w or img.get_height() != tile_h:
		tile_w = img.get_width()
		tile_h = img.get_height()
		sheet = Image.create(COLS * tile_w, ROWS * tile_h, false, Image.FORMAT_RGBA8)
		sheet.fill(Color(0.25, 0.25, 0.27, 1.0))
	if slot.x < COLS and slot.y < ROWS:
		img.convert(sheet.get_format())
		sheet.blit_rect(img, Rect2(0, 0, tile_w, tile_h), Vector2i(slot.x * tile_w, slot.y * tile_h))
	else:
		push_error("ankle_sheet: tile slot %s outside the sheet" % str(slot))
	tile_index += 1
	print("ankle_sheet: tile %d %-14s slot=%s state=%s phase=%.2f pos=%s" % [tile_index, tile, str(slot), player.state, _phase(player), player.global_position])

func _frames(n: int) -> void:
	for i in range(n):
		await process_frame