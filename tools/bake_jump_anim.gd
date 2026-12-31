extends SceneTree
## Dev tool: bakes CC0 Quaternius Universal Animation Library jump clips into per-part
## local euler rotations for our rigid-part character rig (scripts/player.gd).
## Run: godot --headless --path . --script res://tools/bake_jump_anim.gd
## Source: .dl/ual.glb (not committed; optional download in tools/install_addons.sh).
## Output: data/anim/jump_clips.json, read by scripts/character/clip_pose.gd.

const SRC := "res://.dl/ual.glb"
const OUT := "res://data/anim/jump_clips.json"
const CREDIT := "Quaternius Universal Animation Library, CC0 1.0"
const FPS := 30.0
const CLIPS := {
	"Jump_Start": {"trim": true, "loop": false},
	"Jump_Loop": {"trim": false, "loop": true},
	"Jump_Land": {"trim": false, "loop": false},
}
const PARTS := ["pelvis", "torso", "head", "arm_l", "arm_r", "fore_l", "fore_r", "thigh_l", "thigh_r", "shin_l", "shin_r", "foot_l", "foot_r"]
## Global rest joint positions of our rig (assets/models/cultivator.glb, basis identity).
const RIG_JOINTS := {
	"pelvis": Vector3(0.0, 0.93, 0.0),
	"torso": Vector3(0.0, 1.0, 0.0),
	"head": Vector3(0.0, 1.5, 0.01),
	"arm_l": Vector3(-0.19, 1.44, 0.01),
	"fore_l": Vector3(-0.25, 1.16, 0.02),
	"hand_l": Vector3(-0.286, 0.935, -0.008),
	"arm_r": Vector3(0.19, 1.44, 0.01),
	"fore_r": Vector3(0.25, 1.16, 0.02),
	"hand_r": Vector3(0.286, 0.935, -0.008),
	"thigh_l": Vector3(-0.1, 0.93, 0.0),
	"shin_l": Vector3(-0.105, 0.5, -0.01),
	"foot_l": Vector3(-0.11, 0.235, 0.01),
	"thigh_r": Vector3(0.1, 0.93, 0.0),
	"shin_r": Vector3(0.105, 0.5, -0.01),
	"foot_r": Vector3(0.11, 0.235, 0.01),
}

var skel: Skeleton3D
var globals := {}
var rest_globals := {}
var hips_rest_q := Quaternion.IDENTITY
var foot_rest_dir_l := Vector3.ZERO
var foot_rest_dir_r := Vector3.ZERO

func _initialize() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(ProjectSettings.globalize_path(SRC), state)
	if err != OK:
		push_error("Cannot load %s (err %d)" % [SRC, err])
		quit(1)
		return
	var scene := doc.generate_scene(state)
	skel = _find(scene, "Skeleton3D") as Skeleton3D
	var ap: AnimationPlayer = _find(scene, "AnimationPlayer") as AnimationPlayer
	if skel == null or ap == null:
		push_error("Source GLB has no Skeleton3D/AnimationPlayer")
		quit(1)
		return
	_set_rest_globals()
	hips_rest_q = rest_globals[skel.find_bone("DEF-hips")].basis.get_rotation_quaternion()
	foot_rest_dir_l = (_bp_rest("DEF-toe.L") - _bp_rest("DEF-foot.L")).normalized()
	foot_rest_dir_r = (_bp_rest("DEF-toe.R") - _bp_rest("DEF-foot.R")).normalized()

	var out := {
		"credit": CREDIT,
		"fps": FPS,
		"parts": PARTS,
		"clips": {},
	}
	for clip_name in CLIPS:
		var info: Dictionary = CLIPS[clip_name]
		var anim := ap.get_animation(clip_name)
		if anim == null:
			push_error("Missing clip " + clip_name)
			quit(1)
			return
		var trim: bool = bool(info.get("trim", false))
		var loop: bool = bool(info.get("loop", false))
		var start := _toe_off(anim) if trim else 0.0
		var length := anim.length - start
		var steps := maxi(1, int(ceil(length * FPS)))
		var times: Array = []
		var poses: Array = []
		var prev: Dictionary = {}
		for i in steps + 1:
			var t := length * float(i) / float(steps)
			var src_t := start + t
			if loop and i == steps:
				src_t = start
			_set_pose(anim, src_t)
			var pose := _bake_pose()
			for part in PARTS:
				var e: Vector3 = pose[part]
				if prev.has(part):
					var p: Vector3 = prev[part]
					e = Vector3(p.x + angle_difference(p.x, e.x), p.y + angle_difference(p.y, e.y), p.z + angle_difference(p.z, e.z))
				pose[part] = e
			prev = pose
			times.append(t)
			var flat := {}
			for part in PARTS:
				var e: Vector3 = pose[part]
				flat[part] = [snappedf(e.x, 0.0001), snappedf(e.y, 0.0001), snappedf(e.z, 0.0001)]
			poses.append(flat)
		out["clips"][clip_name] = {
			"length": snappedf(length, 0.0001),
			"loop": loop,
			"source_start": snappedf(start, 0.0001),
			"source_length": snappedf(anim.length, 0.0001),
			"times": times,
			"poses": poses,
		}
		print("%s: start=%.3f len=%.3f keys=%d" % [clip_name, start, length, poses.size()])

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://data/anim"))
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	if f == null:
		push_error("Cannot write " + OUT)
		quit(1)
		return
	f.store_string(JSON.stringify(out, " "))
	f.close()
	print("Wrote ", OUT)
	quit(0)

func _toe_off(anim: Animation) -> float:
	var t := 0.05
	while t < anim.length * 0.5:
		_set_pose(anim, t)
		var toe_l := _bp("DEF-toe.L").y
		var toe_r := _bp("DEF-toe.R").y
		if toe_l > 0.02 and toe_r > 0.02:
			return t
		t += 1.0 / 120.0
	return 0.0

func _set_rest_globals() -> void:
	var poses := {}
	for b in skel.get_bone_count():
		var r := skel.get_bone_rest(b)
		poses[b] = Transform3D(r.basis, r.origin)
	rest_globals.clear()
	for b in skel.get_bone_count():
		rest_globals[b] = _rest_global(b, poses)

func _rest_global(b: int, poses: Dictionary) -> Transform3D:
	if rest_globals.has(b):
		return rest_globals[b]
	var parent := skel.get_bone_parent(b)
	var g: Transform3D = poses[b] if parent < 0 else _rest_global(parent, poses) * poses[b]
	rest_globals[b] = g
	return g

func _set_pose(anim: Animation, t: float) -> void:
	var poses := {}
	for b in skel.get_bone_count():
		var rest := skel.get_bone_rest(b)
		poses[b] = Transform3D(rest.basis, rest.origin)
	for i in anim.get_track_count():
		var path := str(anim.track_get_path(i))
		var bone_name := path.get_slice(":", 1)
		var b := skel.find_bone(bone_name)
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
		globals[b] = _global(b, poses)

func _global(b: int, poses: Dictionary) -> Transform3D:
	if globals.has(b):
		return globals[b]
	var parent := skel.get_bone_parent(b)
	var g: Transform3D = poses[b] if parent < 0 else _global(parent, poses) * poses[b]
	globals[b] = g
	return g

## Source bone position mapped into our rig frame (right +X, up +Y, front -Z).
func _bp(n: String) -> Vector3:
	var p: Vector3 = globals[skel.find_bone(n)].origin
	return Vector3(-p.x, p.y, -p.z)

func _bp_rest(n: String) -> Vector3:
	var p: Vector3 = rest_globals[skel.find_bone(n)].origin
	return Vector3(-p.x, p.y, -p.z)

func _arc(from: Vector3, to: Vector3) -> Quaternion:
	var a := from.normalized()
	var b := to.normalized()
	if a.length_squared() < 0.5 or b.length_squared() < 0.5:
		return Quaternion.IDENTITY
	if a.dot(b) > 0.999999:
		return Quaternion.IDENTITY
	if a.dot(b) < -0.999999:
		var axis := a.cross(Vector3.RIGHT)
		if axis.length_squared() < 0.01:
			axis = a.cross(Vector3.UP)
		return Quaternion(axis.normalized(), PI)
	return Quaternion(a, b)

func _dir(part_a: String, part_b: String) -> Vector3:
	return ((RIG_JOINTS[part_b] as Vector3) - (RIG_JOINTS[part_a] as Vector3)).normalized()

func _bake_pose() -> Dictionary:
	var up: Vector3 = Vector3.UP
	var q_f: Quaternion = Quaternion(0.0, 1.0, 0.0, 0.0)
	var hips_xf: Transform3D = globals[skel.find_bone("DEF-hips")]
	var q_pelvis: Quaternion = q_f * (hips_xf.basis.get_rotation_quaternion() * hips_rest_q.inverse()) * q_f.inverse()
	var pelvis_g: Quaternion = q_pelvis

	var torso_target: Vector3 = (_bp("DEF-spine.002") - _bp("DEF-hips")).normalized()
	var q_torso: Quaternion = _arc(up, pelvis_g.inverse() * torso_target)
	var torso_g: Quaternion = pelvis_g * q_torso

	var head_target: Vector3 = (_bp("DEF-head") - _bp("DEF-spine.003")).normalized()
	var q_head: Quaternion = _arc(up, torso_g.inverse() * head_target)

	var out: Dictionary = {"pelvis": q_pelvis.get_euler(), "torso": q_torso.get_euler(), "head": q_head.get_euler()}
	for side in ["l", "r"]:
		var side_name: String = str(side)
		var s: String = side_name.to_upper()
		var arm_target: Vector3 = (_bp("DEF-forearm." + s) - _bp("DEF-upper_arm." + s)).normalized()
		var q_arm: Quaternion = _arc(_dir("arm_" + side_name, "fore_" + side_name), torso_g.inverse() * arm_target)
		var arm_g: Quaternion = torso_g * q_arm
		var fore_target: Vector3 = (_bp("DEF-hand." + s) - _bp("DEF-forearm." + s)).normalized()
		var q_fore: Quaternion = _arc(_dir("fore_" + side_name, "hand_" + side_name), arm_g.inverse() * fore_target)
		out["arm_" + side_name] = q_arm.get_euler()
		out["fore_" + side_name] = q_fore.get_euler()

		var thigh_target: Vector3 = (_bp("DEF-shin." + s) - _bp("DEF-thigh." + s)).normalized()
		var q_thigh: Quaternion = _arc(_dir("thigh_" + side_name, "shin_" + side_name), pelvis_g.inverse() * thigh_target)
		var thigh_g: Quaternion = pelvis_g * q_thigh
		var shin_target: Vector3 = (_bp("DEF-foot." + s) - _bp("DEF-shin." + s)).normalized()
		var q_shin: Quaternion = _arc(_dir("shin_" + side_name, "foot_" + side_name), thigh_g.inverse() * shin_target)
		var shin_g: Quaternion = thigh_g * q_shin
		var foot_target: Vector3 = (_bp("DEF-toe." + s) - _bp("DEF-foot." + s)).normalized()
		var foot_rest: Vector3 = foot_rest_dir_l if side_name == "l" else foot_rest_dir_r
		var q_foot: Quaternion = _arc(foot_rest, shin_g.inverse() * foot_target)
		out["thigh_" + side_name] = q_thigh.get_euler()
		out["shin_" + side_name] = q_shin.get_euler()
		out["foot_" + side_name] = q_foot.get_euler()
	return out

func _find(n: Node, cls: String) -> Node:
	if n.is_class(cls):
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r:
			return r
	return null
