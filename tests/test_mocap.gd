extends SceneTree
## Story 005: GEM-X motion captures -> humanoid-profile animations under data/anim/mocap/.
## Run: godot --headless --path . --script res://tests/test_mocap.gd

const MOCAP_DIR := "res://data/anim/mocap"
const CLIPS: Array[String] = [
	"meditate_in", "meditate_loop", "meditate_out",
	"cast_push", "cast_ground", "cast_flick",
	"ride_idle", "ride_lean_forward", "ride_crouch",
]
const LOOPS: Array[String] = ["meditate_loop", "ride_idle"]
const REMOVED: Array[String] = ["ride_lean_l", "ride_lean_r"]
const TOOL := "res://tools/hero/soma_to_godot.gd"
const ToolScript = preload("res://tools/hero/soma_to_godot.gd")
const SHOTS := "res://tools/hero/mocap_shots.gd"
const MAX_CLIP_BYTES := 160000
const FOOT_DRIFT_LIMIT := 0.02
const KNEE_LIMIT_DEG := -2.0
const LOOP_LIMIT_DEG := 2.0
const DIR_LIMIT_DEG := 15.0
const WRIST_KNEE_LIMIT_M := 0.2
const SAMPLE_STEPS := 12
const TAKES: Dictionary = {
	"meditate_in": "lotus", "meditate_loop": "lotus", "meditate_out": "lotus",
	"cast_push": "casts", "cast_ground": "casts", "cast_flick": "casts",
	"ride_idle": "sword_ride", "ride_lean_forward": "sword_ride", "ride_crouch": "sword_ride",
}
const SEGMENTS: Array = [
	{"name": "left upper arm", "hero": ["LeftUpperArm", "LeftLowerArm"], "soma": ["LeftArm", "LeftForeArm"]},
	{"name": "right upper arm", "hero": ["RightUpperArm", "RightLowerArm"], "soma": ["RightArm", "RightForeArm"]},
	{"name": "left forearm", "hero": ["LeftLowerArm", "LeftHand"], "soma": ["LeftForeArm", "LeftHand"]},
	{"name": "right forearm", "hero": ["RightLowerArm", "RightHand"], "soma": ["RightForeArm", "RightHand"]},
	{"name": "left hand", "hero": ["LeftHand", "LeftMiddleProximal"], "soma": ["LeftHand", "LeftHandMiddle1"]},
	{"name": "right hand", "hero": ["RightHand", "RightMiddleProximal"], "soma": ["RightHand", "RightHandMiddle1"]},
	{"name": "left thigh", "hero": ["LeftUpperLeg", "LeftLowerLeg"], "soma": ["LeftLeg", "LeftShin"]},
	{"name": "right thigh", "hero": ["RightUpperLeg", "RightLowerLeg"], "soma": ["RightLeg", "RightShin"]},
	{"name": "left shin", "hero": ["LeftLowerLeg", "LeftFoot"], "soma": ["LeftShin", "LeftFoot"]},
	{"name": "right shin", "hero": ["RightLowerLeg", "RightFoot"], "soma": ["RightShin", "RightFoot"]},
	{"name": "spine", "hero": ["Spine", "Chest"], "soma": ["Spine1", "Spine2"]},
	{"name": "chest", "hero": ["Chest", "UpperChest"], "soma": ["Spine2", "Chest"]},
	{"name": "neck", "hero": ["Neck", "Head"], "soma": ["Neck1", "Head"]},
]

var failures := 0
var hero: HeroBody
var anims: Dictionary = {}

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("test_mocap timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _run() -> void:
	_test_files()
	hero = HeroBody.create({}, false)
	root.add_child(hero)
	await process_frame
	check(hero.built, "HeroBody builds for playback")
	if hero.built:
		hero.animation_tree.active = false
		_test_plays(hero)
		_test_loops(hero)
		_test_planted_feet(hero)
		_test_knees(hero)
		_test_source_match(hero)
		_test_meditation_wrists(hero)
	await _test_synthetic_fixture()
	if hero != null:
		hero.queue_free()
		await process_frame
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

# ---- AC-1: resources ------------------------------------------------------------------

func _test_files() -> void:
	print("-- AC-1 resources under data/anim/mocap/")
	var total_bytes := 0
	for name in CLIPS:
		var path := "%s/%s.tres" % [MOCAP_DIR, name]
		var exists := ResourceLoader.exists(path) and FileAccess.file_exists(path)
		check(exists, "clip resource exists: %s" % path)
		if not exists:
			continue
		var size := FileAccess.get_file_as_bytes(path).size()
		total_bytes += size
		check(size > 1000 and size <= MAX_CLIP_BYTES, "%s is a small resource (%d bytes <= %d)" % [name, size, MAX_CLIP_BYTES])
		var anim := load(path) as Animation
		check(anim != null, "%s loads as Animation" % name)
		if anim == null:
			continue
		anims[name] = anim
		check(anim.length > 0.5 and anim.length < 5.0, "%s has a sensible length (%.2f s)" % [name, anim.length])
		check(anim.get_track_count() >= 53, "%s has %d tracks (>= 53 humanoid bones + hips position)" % [name, anim.get_track_count()])
		var finger_tracks := 0
		var position_ok := false
		var bad_paths := 0
		for tr in anim.get_track_count():
			var p := str(anim.track_get_path(tr))
			if not p.begins_with("Skeleton3D:"):
				bad_paths += 1
				continue
			var bone := p.get_slice(":", 1)
			if bone.contains("Thumb") or bone.contains("Index") or bone.contains("Middle") or bone.contains("Ring") or bone.contains("Little"):
				finger_tracks += 1
			if anim.track_get_type(tr) == Animation.TYPE_POSITION_3D and bone == "Hips":
				position_ok = true
		check(bad_paths == 0, "%s: all track paths target Skeleton3D bones (%d bad)" % [name, bad_paths])
		check(finger_tracks >= 30, "%s: finger bones animated (%d finger tracks)" % [name, finger_tracks])
		check(position_ok, "%s: has a Hips position track" % name)
		var loop := bool(anim.get_meta("loop", false))
		check(loop == LOOPS.has(name), "%s: loop flag %s matches (%s)" % [name, str(loop), "loop" if LOOPS.has(name) else "one-shot"])
		if LOOPS.has(name):
			check(anim.loop_mode == Animation.LOOP_LINEAR, "%s: loop_mode is LOOP_LINEAR" % name)
		check(anim.get_meta("planted", []) is Array, "%s: carries planted-foot spans metadata" % name)
		check(FileAccess.get_file_as_string(path).find("Skeleton3D:Hips") >= 0, "%s: resource targets Skeleton3D:Hips" % name)
	check(total_bytes <= 1200000, "all %d clips together are small (%d bytes <= 1.2 MB)" % [CLIPS.size(), total_bytes])
	for name in REMOVED:
		check(not FileAccess.file_exists("%s/%s.tres" % [MOCAP_DIR, name]), "no %s clip after the sword_ride correction" % name)
	check(ToolScript != null, "tool script %s loads" % TOOL)
	check(FileAccess.file_exists(SHOTS), "mocap_shots.gd exists for the lead's windowed capture")

# ---- AC-4: plays on HeroBody's skeleton -----------------------------------------------

func _apply_pose(anim: Animation, t: float) -> void:
	var skel := hero.skeleton
	skel.reset_bone_poses()
	var tt := clampf(t, 0.0, anim.length)
	for tr in anim.get_track_count():
		var bone := str(anim.track_get_path(tr)).get_slice(":", 1)
		var idx := skel.find_bone(bone)
		if idx < 0:
			continue
		match anim.track_get_type(tr):
			Animation.TYPE_ROTATION_3D:
				skel.set_bone_pose_rotation(idx, anim.rotation_track_interpolate(tr, tt))
			Animation.TYPE_POSITION_3D:
				skel.set_bone_pose_position(idx, anim.position_track_interpolate(tr, tt))
	skel.force_update_all_bone_transforms()

func _pose_snapshot() -> Dictionary:
	var skel := hero.skeleton
	var out := {}
	for b in skel.get_bone_count():
		var bn := skel.get_bone_name(b)
		out[bn] = {"pos": skel.get_bone_global_pose(b).origin, "rot": skel.get_bone_pose_rotation(b)}
	return out

func _test_plays(_hero: HeroBody) -> void:
	print("-- AC-4 clips play on HeroBody's skeleton")
	for name in CLIPS:
		if not anims.has(name):
			continue
		var anim: Animation = anims[name]
		_apply_pose(anim, 0.0)
		var first := _pose_snapshot()
		_apply_pose(anim, anim.length * 0.5)
		var mid := _pose_snapshot()
		_apply_pose(anim, anim.length)
		var last := _pose_snapshot()
		var moved_pos := 0.0
		var moved_rot := 0.0
		for bn in first:
			var p0: Vector3 = (first[bn] as Dictionary).pos
			var p1: Vector3 = (mid[bn] as Dictionary).pos
			var p2: Vector3 = (last[bn] as Dictionary).pos
			moved_pos = maxf(moved_pos, maxf(p0.distance_to(p1), p0.distance_to(p2)))
			var q0: Quaternion = (first[bn] as Dictionary).rot
			var q1: Quaternion = (mid[bn] as Dictionary).rot
			var q2: Quaternion = (last[bn] as Dictionary).rot
			moved_rot = maxf(moved_rot, maxf(rad_to_deg(q0.angle_to(q1)), rad_to_deg(q0.angle_to(q2))))
		check(moved_pos > 0.005 and moved_rot > 2.0, "%s: animates HeroBody's skeleton (max bone move %.3f m, %.1f deg)" % [name, moved_pos, moved_rot])
		var hips_anim := anim.position_track_interpolate(_track_index(anim, "Skeleton3D:Hips", Animation.TYPE_POSITION_3D), 0.0)
		check(hips_anim.length() > 0.01, "%s: Hips position track is populated (%s)" % [name, str(hips_anim)])

func _track_index(anim: Animation, path: String, type: int) -> int:
	for tr in anim.get_track_count():
		if anim.track_get_type(tr) == type and str(anim.track_get_path(tr)) == path:
			return tr
	return -1

# ---- AC-2: clean loops ----------------------------------------------------------------

func _test_loops(_hero: HeroBody) -> void:
	print("-- AC-2 loop clips start and end within %.1f deg per bone" % LOOP_LIMIT_DEG)
	for name in LOOPS:
		if not anims.has(name):
			continue
		var anim: Animation = anims[name]
		_apply_pose(anim, 0.0)
		var first := _pose_snapshot()
		_apply_pose(anim, anim.length)
		var last := _pose_snapshot()
		var worst := 0.0
		var worst_bone := ""
		for bn in first:
			var q0: Quaternion = (first[bn] as Dictionary).rot
			var q1: Quaternion = (last[bn] as Dictionary).rot
			var ang := rad_to_deg(q0.angle_to(q1))
			if ang > worst:
				worst = ang
				worst_bone = str(bn)
		var hips_diff := ((first["Hips"] as Dictionary).pos as Vector3).distance_to((last["Hips"] as Dictionary).pos as Vector3)
		check(worst <= LOOP_LIMIT_DEG, "%s: first/last pose match (worst %.3f deg on %s <= %.1f)" % [name, worst, worst_bone, LOOP_LIMIT_DEG])
		check(hips_diff < 0.002, "%s: first/last Hips position match (%.5f m)" % [name, hips_diff])
		check(anim.loop_mode == Animation.LOOP_LINEAR, "%s: loop mode linear" % name)

# ---- AC-3: planted feet and knees -----------------------------------------------------

func _test_planted_feet(_hero: HeroBody) -> void:
	print("-- AC-3 planted feet drift < %.0f cm" % (FOOT_DRIFT_LIMIT * 100.0))
	var total_spans := 0
	for name in CLIPS:
		if not anims.has(name):
			continue
		var anim: Animation = anims[name]
		var spans: Array = anim.get_meta("planted", [])
		check(spans.size() >= 2, "%s: has planted spans metadata (%d spans)" % [name, spans.size()])
		var worst := 0.0
		var checked := 0
		for sp in spans:
			var d: Dictionary = sp
			var dur := float(d.get("end", 0.0)) - float(d.get("start", 0.0))
			if dur < 0.2:
				continue
			checked += 1
			total_spans += 1
			var side := str(d.get("side", "Left"))
			var foot_bone := hero.skeleton.find_bone(side + "Foot")
			var t0 := float(d.get("start", 0.0))
			var t1 := float(d.get("end", 0.0))
			var steps := maxi(2, int(round(dur * 30.0)))
			var anchor := Vector3.INF
			for k in steps + 1:
				var t := lerpf(t0, t1, float(k) / float(steps))
				_apply_pose(anim, t)
				var pos := hero.skeleton.get_bone_global_pose(foot_bone).origin
				if k == 0:
					anchor = pos
				else:
					worst = maxf(worst, pos.distance_to(anchor))
		check(checked >= 2, "%s: checked %d planted spans >= 0.2 s" % [name, checked])
		check(worst < FOOT_DRIFT_LIMIT, "%s: planted foot drift %.4f m < %.3f m" % [name, worst, FOOT_DRIFT_LIMIT])
	check(total_spans >= 20, "checked %d planted spans across all clips" % total_spans)

func _test_knees(_hero: HeroBody) -> void:
	print("-- AC-3 knees never bend backwards (signed angle >= %.1f deg)" % KNEE_LIMIT_DEG)
	var axis := -hero.model.global_basis.x
	var skel := hero.skeleton
	var l_hip := skel.find_bone("LeftUpperLeg")
	var l_knee := skel.find_bone("LeftLowerLeg")
	var l_foot := skel.find_bone("LeftFoot")
	var r_hip := skel.find_bone("RightUpperLeg")
	var r_knee := skel.find_bone("RightLowerLeg")
	var r_foot := skel.find_bone("RightFoot")
	for name in CLIPS:
		if not anims.has(name):
			continue
		var anim: Animation = anims[name]
		var n := maxi(2, int(ceil(anim.length * 30.0)))
		var worst := INF
		var worst_t := 0.0
		var worst_side := ""
		for k in n + 1:
			var t := anim.length * float(k) / float(n)
			_apply_pose(anim, t)
			for side in ["L", "R"]:
				var hip_i := l_hip if side == "L" else r_hip
				var knee_i := l_knee if side == "L" else r_knee
				var foot_i := l_foot if side == "L" else r_foot
				var hip := skel.global_transform * skel.get_bone_global_pose(hip_i).origin
				var knee := skel.global_transform * skel.get_bone_global_pose(knee_i).origin
				var foot := skel.global_transform * skel.get_bone_global_pose(foot_i).origin
				var a := -rad_to_deg((knee - hip).signed_angle_to(foot - knee, axis))
				if a < worst:
					worst = a
					worst_t = t
					worst_side = side
		check(worst >= KNEE_LIMIT_DEG, "%s: knees bend forward on every frame (min %.2f deg %s at t=%.2fs)" % [name, worst, worst_side, worst_t])

# ---- Story 005b AC-1: clip segments match the source joint directions ---------------

func _load_take(take_name: String, cache: Dictionary) -> Dictionary:
	if cache.has(take_name):
		return cache[take_name]
	var path := ProjectSettings.globalize_path("res://.dl/%s.npz" % take_name)
	var npz: Dictionary = ToolScript.read_npz(path)
	if not bool(npz.get("ok", false)):
		var bad := {"ok": false, "error": str(npz.get("error", "cannot read %s" % path))}
		cache[take_name] = bad
		return bad
	var take: Dictionary = ToolScript._parse_take(npz, path)
	cache[take_name] = take
	return take

func _soma_dir(take: Dictionary, f: int, a: String, b: String) -> Vector3:
	var names: Array = take.names
	var joints: PackedFloat64Array = take.joints
	var jcount := names.size()
	var ja := names.find(a)
	var jb := names.find(b)
	if ja < 0 or jb < 0:
		return Vector3.ZERO
	var oa := (f * jcount + ja) * 3
	var ob := (f * jcount + jb) * 3
	var pa := Vector3(joints[oa], joints[oa + 1], joints[oa + 2])
	var pb := Vector3(joints[ob], joints[ob + 1], joints[ob + 2])
	return (pb - pa).normalized()

func _hero_dir(hero_body: HeroBody, a: String, b: String) -> Vector3:
	var skel := hero_body.skeleton
	var ia := skel.find_bone(a)
	var ib := skel.find_bone(b)
	if ia < 0 or ib < 0:
		return Vector3.ZERO
	var pa := skel.get_bone_global_pose(ia).origin
	var pb := skel.get_bone_global_pose(ib).origin
	return (pb - pa).normalized()

func _test_source_match(hero_body: HeroBody) -> void:
	print("-- AC-1 every sampled segment direction matches the npz joints within %.0f deg (one common yaw per take)" % DIR_LIMIT_DEG)
	var absent: Array[String] = []
	for name in CLIPS:
		if not TAKES.has(name):
			continue
		var take_name := str(TAKES[name])
		if absent.has(take_name):
			continue
		if not FileAccess.file_exists(ProjectSettings.globalize_path("res://.dl/%s.npz" % take_name)):
			absent.append(take_name)
	if not absent.is_empty():
		print("SKIP: source npz files absent under res://.dl/ (%s); source comparison skipped" % ", ".join(absent))
		return
	var takes: Dictionary = {}
	for name in CLIPS:
		if not TAKES.has(name):
			continue
		var take: Dictionary = _load_take(str(TAKES[name]), takes)
		check(bool(take.get("ok", false)), "source npz loaded for %s (%s): %s" % [name, str(TAKES[name]), str(take.get("error", "ok"))])
	var samples: Array = []
	var yaw_acc: Dictionary = {}
	for name in CLIPS:
		if not anims.has(name):
			continue
		var take: Dictionary = takes.get(str(TAKES[name]), {})
		if not bool(take.get("ok", false)):
			continue
		var take_name := str(TAKES[name])
		if not yaw_acc.has(take_name):
			yaw_acc[take_name] = [0.0, 0.0]
		var acc: Array = yaw_acc[take_name]
		var anim: Animation = anims[name]
		var fps := float(anim.get_meta("fps", 30.0))
		var start := int(anim.get_meta("source_start", 0))
		var end := int(anim.get_meta("source_end", int(take.frames) - 1))
		for k in SAMPLE_STEPS + 1:
			var t := anim.length * float(k) / float(SAMPLE_STEPS)
			var f := clampi(start + int(round(t * fps)), start, end)
			_apply_pose(anim, t)
			for seg in SEGMENTS:
				var d: Dictionary = seg
				var hdir := _hero_dir(hero_body, str((d.hero as Array)[0]), str((d.hero as Array)[1]))
				var sdir := _soma_dir(take, f, str((d.soma as Array)[0]), str((d.soma as Array)[1]))
				if hdir.length_squared() < 0.5 or sdir.length_squared() < 0.5:
					samples.append({"clip": name, "take": take_name, "frame": f, "seg": str(d.name), "h": Vector3.ZERO, "s": Vector3.ZERO})
					continue
				samples.append({"clip": name, "take": take_name, "frame": f, "seg": str(d.name), "h": hdir, "s": sdir})
				acc[0] = float(acc[0]) + sdir.x * hdir.x + sdir.z * hdir.z
				acc[1] = float(acc[1]) + sdir.z * hdir.x - sdir.x * hdir.z
	var yaw: Dictionary = {}
	for take_name in yaw_acc:
		var acc: Array = yaw_acc[take_name]
		yaw[take_name] = atan2(float(acc[1]), float(acc[0]))
		print("  take %s: common yaw %.2f deg" % [take_name, rad_to_deg(float(yaw[take_name]))])
	var worst_by_clip: Dictionary = {}
	var worst_by_seg: Dictionary = {}
	var violations: Dictionary = {}
	for sm in samples:
		var s: Dictionary = sm
		var clip := str(s.clip)
		if not worst_by_clip.has(clip):
			worst_by_clip[clip] = [0.0, "", -1]
		if bool(s.h == Vector3.ZERO and s.s == Vector3.ZERO):
			continue
		var basis := Basis(Vector3.UP, float(yaw[str(s.take)]))
		var aligned: Vector3 = (basis * (s.s as Vector3)).normalized()
		var ang := rad_to_deg(aligned.angle_to(s.h as Vector3))
		var cur: Array = worst_by_clip[clip]
		if ang > float(cur[0]):
			worst_by_clip[clip] = [ang, str(s.seg), int(s.frame)]
		var segname := str(s.seg)
		worst_by_seg[segname] = maxf(float(worst_by_seg.get(segname, 0.0)), ang)
		if ang > DIR_LIMIT_DEG:
			violations[clip] = int(violations.get(clip, 0)) + 1
	for name in CLIPS:
		if not worst_by_clip.has(name):
			check(false, "%s: had no source samples to compare" % name)
			continue
		var w: Array = worst_by_clip[name]
		check(float(w[0]) <= DIR_LIMIT_DEG, "%s: segment directions match source (worst %.2f deg on %s at frame %d <= %.0f, %d violations)" % [name, float(w[0]), str(w[1]), int(w[2]), DIR_LIMIT_DEG, int(violations.get(name, 0))])
	var worst_seg := ""
	var worst_seg_deg := 0.0
	for segname in worst_by_seg:
		if float(worst_by_seg[segname]) > worst_seg_deg:
			worst_seg_deg = float(worst_by_seg[segname])
			worst_seg = str(segname)
	print("  worst segment overall: %s %.2f deg (samples: %d)" % [worst_seg, worst_seg_deg, samples.size()])

func _test_meditation_wrists(hero_body: HeroBody) -> void:
	print("-- AC-2 meditate_loop: both wrists within %.1f m of the knees" % WRIST_KNEE_LIMIT_M)
	if not anims.has("meditate_loop"):
		check(false, "meditate_loop clip is available")
		return
	var anim: Animation = anims["meditate_loop"]
	var skel := hero_body.skeleton
	var lh := skel.find_bone("LeftHand")
	var rh := skel.find_bone("RightHand")
	var lk := skel.find_bone("LeftLowerLeg")
	var rk := skel.find_bone("RightLowerLeg")
	var worst_l := 0.0
	var worst_r := 0.0
	var worst_l_t := 0.0
	var worst_r_t := 0.0
	var steps := maxi(SAMPLE_STEPS, int(ceil(anim.length * 30.0)))
	for k in steps + 1:
		var t := anim.length * float(k) / float(steps)
		_apply_pose(anim, t)
		var lw := skel.get_bone_global_pose(lh).origin
		var rw := skel.get_bone_global_pose(rh).origin
		var lkn := skel.get_bone_global_pose(lk).origin
		var rkn := skel.get_bone_global_pose(rk).origin
		var dl := minf(lw.distance_to(lkn), lw.distance_to(rkn))
		var dr := minf(rw.distance_to(lkn), rw.distance_to(rkn))
		if dl > worst_l:
			worst_l = dl
			worst_l_t = t
		if dr > worst_r:
			worst_r = dr
			worst_r_t = t
	check(worst_l <= WRIST_KNEE_LIMIT_M, "meditate_loop: left wrist near a knee (worst %.3f m at t=%.2fs <= %.2f)" % [worst_l, worst_l_t, WRIST_KNEE_LIMIT_M])
	check(worst_r <= WRIST_KNEE_LIMIT_M, "meditate_loop: right wrist near a knee (worst %.3f m at t=%.2fs <= %.2f)" % [worst_r, worst_r_t, WRIST_KNEE_LIMIT_M])

# ---- synthetic fixture: tool determinism and bad input --------------------------------

const SYNTH_FRAMES := 256
const SYNTH_NAMES: Array[String] = [
	"Hips", "Spine1", "Spine2", "Chest", "Neck1", "Head",
	"LeftShoulder", "LeftArm", "LeftForeArm", "LeftHand",
	"LeftHandIndex1", "LeftHandIndex2", "LeftHandIndex3",
	"LeftHandMiddle1", "LeftHandMiddle2", "LeftHandMiddle3",
	"LeftHandRing1", "LeftHandRing2", "LeftHandRing3",
	"LeftHandPinky1", "LeftHandPinky2", "LeftHandPinky3",
	"LeftHandThumb1", "LeftHandThumb2", "LeftHandThumb3",
	"RightShoulder", "RightArm", "RightForeArm", "RightHand",
	"RightHandIndex1", "RightHandIndex2", "RightHandIndex3",
	"RightHandMiddle1", "RightHandMiddle2", "RightHandMiddle3",
	"RightHandRing1", "RightHandRing2", "RightHandRing3",
	"RightHandPinky1", "RightHandPinky2", "RightHandPinky3",
	"RightHandThumb1", "RightHandThumb2", "RightHandThumb3",
	"LeftLeg", "LeftShin", "LeftFoot", "LeftToeBase",
	"RightLeg", "RightShin", "RightFoot", "RightToeBase",
]
const SYNTH_PARENTS: Array[String] = [
	"", "Hips", "Spine1", "Spine2", "Chest", "Neck1",
	"Chest", "LeftShoulder", "LeftArm", "LeftForeArm",
	"LeftHand", "LeftHandIndex1", "LeftHandIndex2",
	"LeftHand", "LeftHandMiddle1", "LeftHandMiddle2",
	"LeftHand", "LeftHandRing1", "LeftHandRing2",
	"LeftHand", "LeftHandPinky1", "LeftHandPinky2",
	"LeftHand", "LeftHandThumb1", "LeftHandThumb2",
	"Chest", "RightShoulder", "RightArm", "RightForeArm",
	"RightHand", "RightHandIndex1", "RightHandIndex2",
	"RightHand", "RightHandMiddle1", "RightHandMiddle2",
	"RightHand", "RightHandRing1", "RightHandRing2",
	"RightHand", "RightHandPinky1", "RightHandPinky2",
	"RightHand", "RightHandThumb1", "RightHandThumb2",
	"Hips", "LeftLeg", "LeftShin", "LeftFoot",
	"Hips", "RightLeg", "RightShin", "RightFoot",
]

func _test_synthetic_fixture() -> void:
	print("-- tool: synthetic npz fixture, determinism and bad input")
	var dir := "user://mocap_test"
	var abs_dir := ProjectSettings.globalize_path(dir)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var fixture := dir.path_join("lotus.npz")
	var write_ok := _write_synthetic_npz(fixture)
	check(write_ok, "synthetic fixture npz written (%s)" % fixture)
	if not write_ok:
		return
	var a := dir.path_join("out_a")
	var b := dir.path_join("out_b")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(a))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(b))
	var res_a: Dictionary = ToolScript.convert_npz(fixture, a, false)
	var res_b: Dictionary = ToolScript.convert_npz(fixture, b, false)
	check(bool(res_a.get("ok", false)) and bool(res_b.get("ok", false)), "tool converts the synthetic fixture twice")
	if bool(res_a.get("ok", false)) and bool(res_b.get("ok", false)):
		var same := true
		var count := 0
		for clip in ["meditate_in", "meditate_loop", "meditate_out"]:
			var pa := a.path_join(clip + ".tres")
			var pb := b.path_join(clip + ".tres")
			if not FileAccess.file_exists(pa) or not FileAccess.file_exists(pb):
				same = false
				continue
			count += 1
			if FileAccess.get_file_as_string(pa) != FileAccess.get_file_as_string(pb):
				same = false
		check(count == 3 and same, "running twice gives byte-identical resources (%d clips compared)" % count)
	var bad_path := dir.path_join("bad.npz")
	var bad_file := FileAccess.open(bad_path, FileAccess.WRITE)
	if bad_file != null:
		bad_file.store_string("not an npz")
		bad_file.close()
	var bad_res: Dictionary = ToolScript.convert_npz(bad_path, dir.path_join("bad_out"), false)
	check(not bool(bad_res.get("ok", false)) and str(bad_res.get("error", "")) != "", "bad input fails with a clear error: %s" % str(bad_res.get("error", "")))
	var missing_res: Dictionary = ToolScript.convert_npz(dir.path_join("does_not_exist.npz"), dir.path_join("bad_out"), false)
	check(not bool(missing_res.get("ok", false)) and str(missing_res.get("error", "")) != "", "missing input fails with a clear error: %s" % str(missing_res.get("error", "")))
	await process_frame

func _write_synthetic_npz(path: String) -> bool:
	var names := PackedStringArray(SYNTH_NAMES)
	var n := SYNTH_NAMES.size()
	var parents := PackedInt64Array()
	parents.resize(n)
	for i in n:
		var p := SYNTH_PARENTS[i]
		parents[i] = -1 if p == "" else SYNTH_NAMES.find(p)
		if p != "" and parents[i] < 0:
			push_error("bad synthetic parent")
			return false
	var rest_names := PackedStringArray(["Root"])
	rest_names.append_array(names)
	var fps := 30
	var go := PackedFloat32Array()
	go.resize(SYNTH_FRAMES * 3)
	go.fill(0.0)
	var bp := PackedFloat32Array()
	bp.resize(SYNTH_FRAMES * (n - 1) * 3)
	bp.fill(0.0)
	var joints := PackedFloat32Array()
	joints.resize(SYNTH_FRAMES * n * 3)
	for f in SYNTH_FRAMES:
		for j in n:
			var o := (f * n + j) * 3
			joints[o] = 0.0
			joints[o + 1] = 1.0 if j == 0 else 0.5
			joints[o + 2] = 0.0
	var sc := PackedFloat32Array()
	sc.resize(SYNTH_FRAMES * 6)
	sc.fill(5.0)
	var rest := PackedFloat32Array()
	rest.resize(rest_names.size() * 9)
	for i in rest_names.size():
		rest[i * 9 + 0] = 1.0
		rest[i * 9 + 4] = 1.0
		rest[i * 9 + 8] = 1.0
	var files := {
		"names.npy": _npy_unicode(names, 18),
		"parents.npy": _npy_i64(parents, [n]),
		"fps.npy": _npy_i64(PackedInt64Array([fps]), []),
		"joints.npy": _npy_f32(joints, [SYNTH_FRAMES, n, 3]),
		"global_orient.npy": _npy_f32(go, [SYNTH_FRAMES, 3]),
		"body_pose.npy": _npy_f32(bp, [SYNTH_FRAMES, n - 1, 3]),
		"static_conf.npy": _npy_f32(sc, [SYNTH_FRAMES, 6]),
		"rest.npy": _npy_f32(rest, [rest_names.size(), 3, 3]),
		"rest_names.npy": _npy_unicode(rest_names, 18),
	}
	var zip := ZIPPacker.new()
	var err := zip.open(ProjectSettings.globalize_path(path))
	if err != OK:
		return false
	for fname in files:
		if zip.start_file(str(fname)) != OK:
			zip.close()
			return false
		zip.write_file((files[fname] as PackedByteArray))
		zip.close_file()
	zip.close()
	return FileAccess.file_exists(path)

func _shape_text(shape: Array) -> String:
	if shape.is_empty():
		return "()"
	var parts: Array[String] = []
	for v in shape:
		parts.append(str(int(v)))
	if parts.size() == 1:
		return "(%s,)" % parts[0]
	return "(" + ", ".join(parts) + ")"

func _npy_header(descr: String, shape: Array) -> PackedByteArray:
	var header := "{'descr': '%s', 'fortran_order': False, 'shape': %s, }" % [descr, _shape_text(shape)]
	var out := PackedByteArray()
	out.append(0x93)
	out.append_array("NUMPY".to_ascii_buffer())
	out.append(1)
	out.append(0)
	var len_bytes := PackedByteArray()
	len_bytes.resize(2)
	header += "\n"
	len_bytes.encode_u16(0, header.length())
	out.append_array(len_bytes)
	out.append_array(header.to_ascii_buffer())
	return out

func _npy_f32(values: PackedFloat32Array, shape: Array) -> PackedByteArray:
	var out := _npy_header("<f4", shape)
	var data := PackedByteArray()
	data.resize(values.size() * 4)
	for i in values.size():
		data.encode_float(i * 4, values[i])
	out.append_array(data)
	return out

func _npy_i64(values: PackedInt64Array, shape: Array) -> PackedByteArray:
	var out := _npy_header("<i8", shape)
	var data := PackedByteArray()
	data.resize(values.size() * 8)
	for i in values.size():
		data.encode_s64(i * 8, values[i])
	out.append_array(data)
	return out

func _npy_unicode(values: PackedStringArray, width: int) -> PackedByteArray:
	var out := _npy_header("<U%d" % width, [values.size()])
	var data := PackedByteArray()
	data.resize(values.size() * width * 4)
	for i in values.size():
		var s := values[i]
		for c in mini(width, s.length()):
			data.encode_u32((i * width + c) * 4, s.unicode_at(c))
	out.append_array(data)
	return out
