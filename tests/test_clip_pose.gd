extends SceneTree
## Applies Poses samples to the real player's parts and checks the baked jump clips:
## knees bend forward on every sampled frame, limbs are not all near rest, and limb
## directions agree with the source CC0 clip (catches mirrored/front-back-flipped bakes).

const Poses = preload("res://scripts/character/clip_pose.gd")
const CLIPS := ["Jump_Start", "Jump_Loop", "Jump_Land"]
const SOURCE := "res://.dl/ual.glb"
const DATA := "res://data/anim/jump_clips.json"

var failures := 0
var player: CharacterBody3D
var skel: Skeleton3D
var globals := {}
var src_clips := {}

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Poses test timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	player = main.get_node("Player") as CharacterBody3D
	if Game.state():
		Game.state().set_physics_process(false)
	for enemy in get_nodes_in_group("enemy"):
		enemy.set_physics_process(false)
		enemy.remove_from_group("enemy")
	player.set_physics_process(false)
	player.model.rotation = Vector3.ZERO
	await frames(2)

	for clip in CLIPS:
		var clip_len := Poses.length(clip)
		check(clip_len > 0.3 and clip_len < 4.0, "%s: baked length %.3f s" % [clip, clip_len])

	_check_sampling()
	_check_knees()
	_check_loop_pose()
	_check_source()
	main.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _apply(pose: Dictionary) -> void:
	for n in pose:
		var p: Node3D = player.parts[n]
		var rest: Transform3D = player.rests[n]
		var e: Vector3 = pose[n]
		var goal: Quaternion = rest.basis.get_rotation_quaternion() * Quaternion.from_euler(e)
		p.transform = Transform3D(Basis(goal), rest.origin)

func _knee(side: String) -> float:
	var hip: Vector3 = player.parts["thigh_" + side].global_position
	var knee: Vector3 = player.parts["shin_" + side].global_position
	var ankle: Vector3 = player.parts["foot_" + side].global_position
	return -rad_to_deg((knee - hip).signed_angle_to(ankle - knee, player.model.global_basis.x))

func _pose_diff(a: Dictionary, b: Dictionary) -> float:
	var worst := 0.0
	for n in a:
		if b.has(n):
			var ea: Vector3 = a[n]
			var eb: Vector3 = b[n]
			worst = maxf(worst, ea.distance_to(eb))
	return worst

func _check_sampling() -> void:
	var loop_len := Poses.length("Jump_Loop")
	var a := Poses.sample("Jump_Loop", 0.37)
	var b := Poses.sample("Jump_Loop", loop_len + 0.37)
	check(not a.is_empty() and _pose_diff(a, b) < 0.001, "Jump_Loop wraps: sample at %.2f + length matches sample at %.2f" % [loop_len, 0.37])
	var start0 := Poses.sample("Jump_Start", 0.0)
	var start_neg := Poses.sample("Jump_Start", -1.0)
	var start_len := Poses.length("Jump_Start")
	var start_end := Poses.sample("Jump_Start", start_len + 2.0)
	var start_end_real := Poses.sample("Jump_Start", start_len)
	check(_pose_diff(start0, start_neg) < 0.001, "Jump_Start clamps below 0")
	check(_pose_diff(start_end, start_end_real) < 0.001, "Jump_Start clamps above its length")
	check(a.size() >= 12 and a.has("pelvis") and a.has("thigh_l") and a.has("foot_r") and a.has("fore_l"), "clip pose has all limb part keys (%d keys)" % a.size())

func _check_knees() -> void:
	for clip in CLIPS:
		var clip_len := Poses.length(clip)
		var steps := maxi(1, int(ceil(clip_len / 0.04)))
		var min_l := INF
		var min_r := INF
		var max_bend_l := 0.0
		var max_bend_r := 0.0
		for i in steps + 1:
			var t := clip_len * float(i) / float(steps)
			var pose := Poses.sample(clip, t)
			_apply(pose)
			var a_l := _knee("l")
			var a_r := _knee("r")
			min_l = minf(min_l, a_l)
			min_r = minf(min_r, a_r)
			max_bend_l = maxf(max_bend_l, a_l)
			max_bend_r = maxf(max_bend_r, a_r)
		check(min_l >= -2.0 and min_r >= -2.0, "%s: knees bend forward in every sampled frame (min L %.1f, R %.1f deg; max bend L %.1f, R %.1f)" % [clip, min_l, min_r, max_bend_l, max_bend_r])

func _check_loop_pose() -> void:
	var clip_len := Poses.length("Jump_Loop")
	var steps := 50
	var max_knee := 0.0
	var max_rest_angle := 0.0
	var max_arm_rest := 0.0
	var max_arm_move := 0.0
	var prev := {}
	var first := {}
	for i in steps + 1:
		var t := clip_len * float(i) / float(steps)
		var pose := Poses.sample("Jump_Loop", t)
		_apply(pose)
		max_knee = maxf(max_knee, maxf(_knee("l"), _knee("r")))
		for part in ["arm_l", "arm_r", "fore_l", "fore_r", "thigh_l", "thigh_r", "shin_l", "shin_r"]:
			var q: Quaternion = Quaternion.from_euler(pose[part])
			max_rest_angle = maxf(max_rest_angle, q.get_angle())
			if part.begins_with("arm") or part.begins_with("fore"):
				max_arm_rest = maxf(max_arm_rest, q.get_angle())
				if first.has(part):
					var q0: Quaternion = first[part]
					max_arm_move = maxf(max_arm_move, q0.angle_to(q))
				else:
					first[part] = q
		prev = pose
	check(max_knee > 30.0, "Jump_Loop: knees visibly bent (max signed knee angle %.1f deg)" % max_knee)
	check(max_rest_angle > 0.4 and max_arm_rest > 0.4, "Jump_Loop: limbs are not all near rest (max rest deviation arm %.2f rad, limb %.2f rad)" % [max_arm_rest, max_rest_angle])
	check(max_arm_move > 0.03, "Jump_Loop: arms visibly move through the loop (max rotation change %.2f rad)" % max_arm_move)

func _load_source() -> bool:
	if skel != null:
		return true
	if not FileAccess.file_exists(SOURCE):
		return false
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(ProjectSettings.globalize_path(SOURCE), state) != OK:
		return false
	var scene := doc.generate_scene(state)
	skel = _find(scene, "Skeleton3D") as Skeleton3D
	var ap: AnimationPlayer = _find(scene, "AnimationPlayer") as AnimationPlayer
	if skel == null or ap == null:
		return false
	for clip in CLIPS:
		src_clips[clip] = ap.get_animation(clip)
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	if parsed is Dictionary:
		var d: Dictionary = parsed
		var clips_value: Variant = d.get("clips", {})
		if clips_value is Dictionary:
			_clip_data = clips_value
	return true

var _clip_data := {}

func _source_start(clip: String) -> float:
	if _clip_data.has(clip):
		var info: Dictionary = _clip_data[clip]
		return float(info.get("source_start", 0.0))
	return 0.0

func _set_source_pose(anim: Animation, t: float) -> void:
	var poses := {}
	for b in skel.get_bone_count():
		var rest := skel.get_bone_rest(b)
		poses[b] = Transform3D(rest.basis, rest.origin)
	for i in anim.get_track_count():
		var path := str(anim.track_get_path(i))
		var b := skel.find_bone(path.get_slice(":", 1))
		if b < 0:
			continue
		var xf: Transform3D = poses[b]
		match anim.track_get_type(i):
			Animation.TYPE_POSITION_3D:
				xf.origin = anim.position_track_interpolate(i, t)
			Animation.TYPE_ROTATION_3D:
				xf.basis = Basis(anim.rotation_track_interpolate(i, t))
			Animation.TYPE_SCALE_3D:
				xf.basis = xf.basis.scaled(anim.scale_track_interpolate(i, t))
		poses[b] = xf
	globals.clear()
	for b in skel.get_bone_count():
		globals[b] = _src_global(b, poses)

func _src_global(b: int, poses: Dictionary) -> Transform3D:
	if globals.has(b):
		return globals[b]
	var parent := skel.get_bone_parent(b)
	var g: Transform3D = poses[b] if parent < 0 else _src_global(parent, poses) * poses[b]
	globals[b] = g
	return g

func _src_bp(n: String) -> Vector3:
	var p: Vector3 = globals[skel.find_bone(n)].origin
	return Vector3(-p.x, p.y, -p.z)

func _src_dir(name_: String) -> Vector3:
	match name_:
		"thigh_l":
			return (_src_bp("DEF-shin.L") - _src_bp("DEF-thigh.L")).normalized()
		"thigh_r":
			return (_src_bp("DEF-shin.R") - _src_bp("DEF-thigh.R")).normalized()
		"shin_l":
			return (_src_bp("DEF-foot.L") - _src_bp("DEF-shin.L")).normalized()
		"shin_r":
			return (_src_bp("DEF-foot.R") - _src_bp("DEF-shin.R")).normalized()
		"arm_l":
			return (_src_bp("DEF-forearm.L") - _src_bp("DEF-upper_arm.L")).normalized()
		"arm_r":
			return (_src_bp("DEF-forearm.R") - _src_bp("DEF-upper_arm.R")).normalized()
		"fore_l":
			return (_src_bp("DEF-hand.L") - _src_bp("DEF-forearm.L")).normalized()
		"fore_r":
			return (_src_bp("DEF-hand.R") - _src_bp("DEF-forearm.R")).normalized()
	return Vector3.ZERO

func _our_dir(name_: String) -> Vector3:
	var a := ""
	var b := ""
	match name_:
		"thigh_l":
			a = "thigh_l"
			b = "shin_l"
		"thigh_r":
			a = "thigh_r"
			b = "shin_r"
		"shin_l":
			a = "shin_l"
			b = "foot_l"
		"shin_r":
			a = "shin_r"
			b = "foot_r"
		"arm_l":
			a = "arm_l"
			b = "fore_l"
		"arm_r":
			a = "arm_r"
			b = "fore_r"
		"fore_l":
			a = "fore_l"
			b = "hand_l"
		"fore_r":
			a = "fore_r"
			b = "hand_r"
	var pa: Vector3 = player.parts[a].global_position
	var pb: Vector3 = player.parts[b].global_position
	return (pb - pa).normalized()

func _check_source() -> void:
	if not _load_source():
		check(false, "Source clip %s is available for limb-direction comparison" % SOURCE)
		return
	var cases := [
		["Jump_Land", 0.3, ["thigh_l", "shin_l", "arm_l", "fore_r"]],
		["Jump_Loop", 1.0, ["thigh_r", "shin_r", "arm_r", "fore_l"]],
		["Jump_Start", 0.4, ["thigh_l", "shin_r", "arm_r", "fore_l"]],
	]
	for c in cases:
		var clip_name: String = str(c[0])
		var t: float = float(c[1])
		var pose := Poses.sample(clip_name, t)
		_apply(pose)
		_set_source_pose(src_clips[clip_name], _source_start(clip_name) + t)
		var names: Array = c[2]
		for limb in names:
			var limb_name: String = str(limb)
			var ours := _our_dir(limb_name)
			var src := _src_dir(limb_name)
			var err := rad_to_deg(ours.angle_to(src))
			check(err < 8.0, "%s@%.2fs %s direction matches source (%.1f deg off; ours %.2f,%.2f,%.2f)" % [clip_name, t, limb_name, err, ours.x, ours.y, ours.z])

func _find(n: Node, cls: String) -> Node:
	if n.is_class(cls):
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r:
			return r
	return null
