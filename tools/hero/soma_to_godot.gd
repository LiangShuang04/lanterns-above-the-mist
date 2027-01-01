extends SceneTree
## GEM-X motion capture (.npz) -> Godot Animation resources on humanoid-profile bones.
## Usage:
##   godot --headless --path . --script res://tools/hero/soma_to_godot.gd -- <input.npz> [out_dir]
## Optional debug modes: --inspect [--bones] [--summary] [--all] [--fk] [--cuts]
## Reads plain npz directly with ZIPReader + a small .npy header parser. Deterministic.
## Prints what was read, written and skipped; exits non-zero on bad input.

const DEFAULT_OUT_DIR := "res://data/anim/mocap"
const HERO_GLB := "res://assets/models/cultivator_anim/ual1.glb"
const SMOOTH_CUTOFF_HZ := 5.0
const CONTACT_THRESHOLD := 1.0
const KEY_ROT_TOL_DEG := 0.35
const KEY_POS_TOL_M := 0.002

## SOMA joint name -> Godot SkeletonProfileHumanoid bone name (bones present on the hero rig).
const BONE_MAP := {
	"Hips": "Hips",
	"Spine1": "Spine", "Spine2": "Chest", "Chest": "UpperChest",
	"Neck1": "Neck", "Head": "Head",
	"LeftShoulder": "LeftShoulder", "LeftArm": "LeftUpperArm", "LeftForeArm": "LeftLowerArm", "LeftHand": "LeftHand",
	"RightShoulder": "RightShoulder", "RightArm": "RightUpperArm", "RightForeArm": "RightLowerArm", "RightHand": "RightHand",
	"LeftLeg": "LeftUpperLeg", "LeftShin": "LeftLowerLeg", "LeftFoot": "LeftFoot", "LeftToeBase": "LeftToes",
	"RightLeg": "RightUpperLeg", "RightShin": "RightLowerLeg", "RightFoot": "RightFoot", "RightToeBase": "RightToes",
	"LeftHandThumb1": "LeftThumbMetacarpal", "LeftHandThumb2": "LeftThumbProximal", "LeftHandThumb3": "LeftThumbDistal",
	"LeftHandIndex1": "LeftIndexProximal", "LeftHandIndex2": "LeftIndexIntermediate", "LeftHandIndex3": "LeftIndexDistal",
	"LeftHandMiddle1": "LeftMiddleProximal", "LeftHandMiddle2": "LeftMiddleIntermediate", "LeftHandMiddle3": "LeftMiddleDistal",
	"LeftHandRing1": "LeftRingProximal", "LeftHandRing2": "LeftRingIntermediate", "LeftHandRing3": "LeftRingDistal",
	"LeftHandPinky1": "LeftLittleProximal", "LeftHandPinky2": "LeftLittleIntermediate", "LeftHandPinky3": "LeftLittleDistal",
	"RightHandThumb1": "RightThumbMetacarpal", "RightHandThumb2": "RightThumbProximal", "RightHandThumb3": "RightThumbDistal",
	"RightHandIndex1": "RightIndexProximal", "RightHandIndex2": "RightIndexIntermediate", "RightHandIndex3": "RightIndexDistal",
	"RightHandMiddle1": "RightMiddleProximal", "RightHandMiddle2": "RightMiddleIntermediate", "RightHandMiddle3": "RightMiddleDistal",
	"RightHandRing1": "RightRingProximal", "RightHandRing2": "RightRingIntermediate", "RightHandRing3": "RightRingDistal",
	"RightHandPinky1": "RightLittleProximal", "RightHandPinky2": "RightLittleIntermediate", "RightHandPinky3": "RightLittleDistal",
}

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 1 or args[0].begins_with("--"):
		printerr("usage: soma_to_godot.gd -- <input.npz> [out_dir] [--inspect] [--summary] [--all] [--bones] [--fk] [--cuts]")
		quit(2)
		return
	var input := args[0]
	var out_dir := DEFAULT_OUT_DIR
	if args.size() >= 2 and not args[1].begins_with("--"):
		out_dir = args[1]
	if args.has("--inspect") or args.has("--fk") or args.has("--cuts") or args.has("--summary") or args.has("--all") or args.has("--bones"):
		_inspect(input)
		quit(0)
		return
	var res: Dictionary = convert_npz(input, out_dir)
	quit(0 if bool(res.get("ok", false)) else 1)

static func convert_npz(input: String, out_dir: String, verbose := true) -> Dictionary:
	var base := input.get_file().get_basename().to_lower()
	var npz := read_npz(input)
	if not bool(npz.get("ok", false)):
		var msg := str(npz.get("error", "cannot read input"))
		printerr("soma_to_godot: ", msg)
		return {"ok": false, "error": msg}
	var take := _parse_take(npz, input)
	if not bool(take.get("ok", false)):
		var tmsg := str(take.get("error", "bad take"))
		printerr("soma_to_godot: ", tmsg)
		return {"ok": false, "error": tmsg}
	var specs: Array = []
	match base:
		"lotus":
			specs = _segment_lotus(take)
		"casts":
			specs = _segment_casts(take)
		"sword_ride":
			specs = _segment_sword_ride(take)
		_:
			var smsg := "unsupported take '%s' (expected lotus, casts or sword_ride)" % base
			printerr("soma_to_godot: ", smsg)
			return {"ok": false, "error": smsg}
	if specs.is_empty():
		var emsg := "no clips found in %s" % input
		printerr("soma_to_godot: ", emsg)
		return {"ok": false, "error": emsg}
	var out_abs := ProjectSettings.globalize_path(out_dir)
	if not DirAccess.dir_exists_absolute(out_abs):
		var mk := DirAccess.make_dir_recursive_absolute(out_abs)
		if mk != OK:
			var dmsg := "cannot create output directory %s (error %d)" % [out_dir, mk]
			printerr("soma_to_godot: ", dmsg)
			return {"ok": false, "error": dmsg}
	if verbose:
		print("soma_to_godot: read %s: %d frames @ %.0f fps, %d joints, %d mapped to humanoid bones, %d skipped" % [input, int(take.frames), float(take.fps), (take.names as Array).size(), BONE_MAP.size(), (take.names as Array).size() - BONE_MAP.size()])
		var skipped: Array[String] = []
		for n in take.names:
			if not BONE_MAP.has(str(n)):
				skipped.append(str(n))
		print("soma_to_godot: skipped SOMA joints: %s" % ", ".join(skipped))
	var retarget := _retarget_take(take)
	if not bool(retarget.get("ok", false)):
		var rmsg := str(retarget.get("error", "retarget failed"))
		printerr("soma_to_godot: ", rmsg)
		return {"ok": false, "error": rmsg}
	var written: Array[String] = []
	for sp in specs:
		var spec: Dictionary = sp
		var res: Dictionary = _build_clip(take, retarget, spec, out_dir)
		if not bool(res.get("ok", false)):
			var cmsg := "clip '%s' failed: %s" % [str(spec.get("name", "?")), str(res.get("error", "?"))]
			printerr("soma_to_godot: ", cmsg)
			return {"ok": false, "error": cmsg}
		written.append(str(res.path))
		if verbose:
			print("soma_to_godot: wrote %s (%d frames %.2fs, %d bones, %d keys, loop=%s, %d planted spans, %d bytes)" % [res.path, int(res.frames), float(res.duration), int(res.bones), int(res.keys), str(bool(spec.get("loop", false))), (res.spans as Array).size(), int(res.bytes)])
	if verbose:
		print("soma_to_godot: done: %d clip(s) from %s" % [written.size(), input])
	return {"ok": true, "written": written}

# ---- debug inspection -------------------------------------------------------------

func _inspect(path: String) -> void:
	var npz := read_npz(path)
	if not bool(npz.get("ok", false)):
		printerr("soma_to_godot: ", str(npz.get("error", "cannot read input")))
		return
	print("soma_to_godot: %s keys: %s" % [path, ", ".join((npz.arrays as Dictionary).keys())])
	for key in npz.arrays:
		var arr: Dictionary = (npz.arrays as Dictionary)[key]
		print("  %-14s shape=%s descr=%s size=%d" % [key, str(arr.shape), str(arr.descr), (arr.data as PackedByteArray).size()])
	if OS.get_cmdline_user_args().has("--bones"):
		_print_bones()
	if OS.get_cmdline_user_args().has("--summary") or OS.get_cmdline_user_args().has("--fk") or OS.get_cmdline_user_args().has("--cuts"):
		if OS.get_cmdline_user_args().has("--summary"):
			_print_summary(npz)
		if OS.get_cmdline_user_args().has("--fk"):
			_test_fk(npz)
		if OS.get_cmdline_user_args().has("--cuts"):
			_debug_cuts(npz)

func _print_bones() -> void:
	var rig := _load_hero_rig()
	if not bool(rig.get("ok", false)):
		printerr("soma_to_godot: ", str(rig.get("error", "?")))
		return
	var names: Array = rig.names
	var parent: Array = rig.parent
	var rest_local: Array[Basis] = rig.rest_local_basis
	var global_rest: Array[Basis] = rig.global_rest_basis
	var global_origin: PackedVector3Array = rig.global_rest_origin
	for b in int(rig.count):
		var rl: Basis = rest_local[b]
		var gr: Basis = global_rest[b]
		var go: Vector3 = global_origin[b]
		print("  %3d %-22s parent=%-20s local_o=(%.3f,%.3f,%.3f) local_y=(%.2f,%.2f,%.2f) global_y=(%.2f,%.2f,%.2f) global_x=(%.2f,%.2f,%.2f) global_z=(%.2f,%.2f,%.2f) go=(%.3f,%.3f,%.3f)" % [b, str(names[b]), str(parent[b]), rig.local_origin[b].x, rig.local_origin[b].y, rig.local_origin[b].z, rl.y.x, rl.y.y, rl.y.z, gr.y.x, gr.y.y, gr.y.z, gr.x.x, gr.x.y, gr.x.z, gr.z.x, gr.z.y, gr.z.z, go.x, go.y, go.z])

func _print_summary(npz: Dictionary) -> void:
	var arrays: Dictionary = npz.arrays
	var names := arr_strings(arrays.names)
	var rest_names := arr_strings(arrays.rest_names)
	var joints := arr_floats(arrays.joints)
	var sc := arr_floats(arrays.static_conf)
	var frames := int((arrays.joints as Dictionary).shape[0])
	var jcount := names.size()
	var fpsv := arr_floats(arrays.fps)[0]
	print("  fps=%s frames=%d duration=%.3fs joints=%d" % [str(fpsv), frames, float(frames) / fpsv, jcount])
	var hips := names.find("Hips")
	var head := names.find("Head")
	var l_foot := names.find("LeftFoot")
	var r_foot := names.find("RightFoot")
	var l_hand := names.find("LeftHand")
	var r_hand := names.find("RightHand")
	var l_knee := names.find("LeftShin")
	var r_knee := names.find("RightShin")
	var step := 1 if OS.get_cmdline_user_args().has("--all") else maxi(1, frames / 100)
	for f in range(0, frames, step):
		var hp := _jpos(joints, jcount, f, hips)
		var hd := _jpos(joints, jcount, f, head)
		var torso := (hd - hp).normalized()
		var pitch := rad_to_deg(atan2(torso.z, torso.y))
		var lf := _jpos(joints, jcount, f, l_foot)
		var rf := _jpos(joints, jcount, f, r_foot)
		var lh := _jpos(joints, jcount, f, l_hand)
		var rh := _jpos(joints, jcount, f, r_hand)
		print("  f%03d t=%.2f hip=(%.2f,%.2f,%.2f) head_y=%.3f pitch=%.1f lf=(%.2f,%.3f,%.2f) rf=(%.2f,%.3f,%.2f) lh=(%.2f,%.2f,%.2f) rh=(%.2f,%.2f,%.2f) knee=%.3f/%.3f sc=%s" % [f, float(f) / fpsv, hp.x, hp.y, hp.z, hd.y, pitch, lf.x, lf.y, lf.z, rf.x, rf.y, rf.z, lh.x, lh.y, lh.z, rh.x, rh.y, rh.z, _jpos(joints, jcount, f, l_knee).y, _jpos(joints, jcount, f, r_knee).y, str(_v6(sc, f))])

func _test_fk(npz: Dictionary) -> void:
	var arrays: Dictionary = npz.arrays
	var names := arr_strings(arrays.names)
	var rest_names := arr_strings(arrays.rest_names)
	var rest := arr_floats(arrays.rest)
	var go := arr_floats(arrays.global_orient)
	var bp := arr_floats(arrays.body_pose)
	var joints := arr_floats(arrays.joints)
	var parents := arr_floats(arrays.parents)
	var jcount := names.size()
	var test_joints: Array[int] = [1, 3, 11, 12, 13, 14, 67, 68, 69, 70]
	for cand in 6:
		var total_spread := 0.0
		for j in test_joints:
			var child := -1
			for k in jcount:
				if int(parents[k]) == j:
					child = k
					break
			if child < 0:
				continue
			var first_dir := Vector3.ZERO
			var spread := 0.0
			for f in [0, 15, 30, 45, 60]:
				var g := _fk_frame(cand, f, names, rest_names, rest, go, bp, parents, jcount)
				var dir := g[j].inverse() * (_jpos(joints, jcount, f, child) - _jpos(joints, jcount, f, j)).normalized()
				if f == 0:
					first_dir = dir
				else:
					spread = maxf(spread, rad_to_deg(first_dir.angle_to(dir)))
			total_spread += spread
		print("  FK cand %d: avg spread %.2f deg" % [cand, total_spread / float(test_joints.size())])

func _debug_cuts(npz: Dictionary) -> void:
	var arrays: Dictionary = npz.arrays
	var names := arr_strings(arrays.names)
	var joints := arr_floats(arrays.joints)
	var jcount := names.size()
	var frames := int((arrays.joints as Dictionary).shape[0])
	var hips := names.find("Hips")
	var head := names.find("Head")
	for f in frames:
		var speed := 0.0
		if f > 0:
			for j in jcount:
				var d := _jpos(joints, jcount, f, j) - _jpos(joints, jcount, f - 1, j)
				speed = maxf(speed, d.length() * 30.0)
		var hp := _jpos(joints, jcount, f, hips)
		var hd := _jpos(joints, jcount, f, head)
		var torso := (hd - hp).normalized()
		var pitch := rad_to_deg(atan2(torso.z, torso.y))
		print("CUT f%03d t=%.2f speed=%.3f hip=(%.3f,%.3f,%.3f) pitch=%.1f" % [f, float(f) / 30.0, speed, hp.x, hp.y, hp.z, pitch])

static func _rest_basis(rest_names: Array, rest: PackedFloat64Array, name: String) -> Basis:
	var idx := rest_names.find(name)
	if idx < 0:
		return Basis.IDENTITY
	var b := idx * 9
	return Basis(Vector3(rest[b + 0], rest[b + 3], rest[b + 6]), Vector3(rest[b + 1], rest[b + 4], rest[b + 7]), Vector3(rest[b + 2], rest[b + 5], rest[b + 8]))

static func _exp_basis(v: Vector3) -> Basis:
	var len := v.length()
	if len < 1e-9:
		return Basis.IDENTITY
	return Basis(Quaternion(v / len, len))

func _fk_frame(cand: int, f: int, names: Array[String], rest_names: Array[String], rest: PackedFloat64Array, go: PackedFloat64Array, bp: PackedFloat64Array, parents: PackedFloat64Array, jcount: int) -> Array[Basis]:
	var g: Array[Basis] = []
	g.resize(jcount)
	for j in jcount:
		var exp_local := _exp_basis(_v3(go, f * 3)) if j == 0 else _exp_basis(_v3(bp, (f * (jcount - 1) + (j - 1)) * 3))
		var r_self := _rest_basis(rest_names, rest, names[j])
		if j == 0:
			match cand:
				1, 2, 5:
					g[j] = exp_local * r_self
				4:
					g[j] = r_self * exp_local
				_:
					g[j] = exp_local
			continue
		var p := int(parents[j])
		var r_parent := _rest_basis(rest_names, rest, names[p])
		var local_rest := r_parent.inverse() * r_self
		match cand:
			0, 3:
				g[j] = g[p] * exp_local
			1, 4, 5:
				g[j] = g[p] * local_rest * exp_local
			2:
				g[j] = g[p] * exp_local * local_rest
	return g

# ---- npz / npy reading ------------------------------------------------------------

static func read_npz(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "input file not found: %s" % path}
	var zip := ZIPReader.new()
	var err := zip.open(path)
	if err != OK:
		return {"ok": false, "error": "cannot open %s as npz (ZIP error %d)" % [path, err]}
	var arrays := {}
	var files := zip.get_files()
	for f in files:
		if not String(f).ends_with(".npy"):
			continue
		var bytes := zip.read_file(f)
		var key := String(f).get_file().get_basename()
		var parsed := parse_npy(bytes)
		if not bool(parsed.get("ok", false)):
			zip.close()
			return {"ok": false, "error": "%s: %s" % [f, str(parsed.get("error", "bad npy"))]}
		arrays[key] = parsed
	zip.close()
	if arrays.is_empty():
		return {"ok": false, "error": "%s has no .npy arrays" % path}
	return {"ok": true, "arrays": arrays, "files": files}

static func parse_npy(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < 10 or bytes[0] != 0x93 or bytes.slice(1, 6).get_string_from_ascii() != "NUMPY":
		return {"ok": false, "error": "not an .npy file"}
	var major := bytes[6]
	var header_len := 0
	var header_start := 0
	if major == 1:
		header_len = bytes.decode_u16(8)
		header_start = 10
	elif major == 2 or major == 3:
		header_len = bytes.decode_u32(8)
		header_start = 12
	else:
		return {"ok": false, "error": "unsupported .npy version %d" % major}
	if header_start + header_len > bytes.size():
		return {"ok": false, "error": "truncated .npy header"}
	var header := bytes.slice(header_start, header_start + header_len).get_string_from_ascii()
	var descr := _header_string(header, "descr")
	var fortran := _header_string(header, "fortran_order") == "True"
	var shape_text := _header_shape(header)
	if descr == "" or shape_text == "":
		return {"ok": false, "error": "cannot parse .npy header: %s" % header.strip_edges()}
	if shape_text == "()":
		shape_text = ""
	else:
		shape_text = shape_text.substr(1, shape_text.length() - 2)
	var shape: Array[int] = []
	var total := 1
	for part in shape_text.split(","):
		var t := String(part).strip_edges()
		if t == "":
			continue
		if not t.is_valid_int():
			return {"ok": false, "error": "bad .npy shape %s" % shape_text}
		var dim := int(t)
		shape.append(dim)
		total *= dim
	var data_start := header_start + header_len
	var itemsize := _dtype_size(descr)
	if itemsize <= 0:
		return {"ok": false, "error": "unsupported .npy dtype %s" % descr}
	if data_start + total * itemsize > bytes.size():
		return {"ok": false, "error": ".npy data truncated (%d bytes for %d x %d)" % [bytes.size() - data_start, total, itemsize]}
	var data := bytes.slice(data_start, data_start + total * itemsize)
	return {"ok": true, "descr": descr, "shape": shape, "fortran_order": fortran, "data": data, "count": total}

static func _header_string(header: String, key: String) -> String:
	var at := header.find("'%s'" % key)
	if at < 0:
		return ""
	var colon := header.find(":", at)
	if colon < 0:
		return ""
	var rest := header.substr(colon + 1).strip_edges()
	if rest.begins_with("'"):
		var end := rest.find("'", 1)
		return rest.substr(1, end - 1) if end > 0 else ""
	var end_tok := -1
	for i in rest.length():
		if rest[i] == " " or rest[i] == "," or rest[i] == "}":
			end_tok = i
			break
	if end_tok > 0:
		return rest.substr(0, end_tok)
	return rest

static func _header_shape(header: String) -> String:
	var at := header.find("'shape'")
	if at < 0:
		return ""
	var open := header.find("(", at)
	var close := header.find(")", open)
	if open < 0 or close < 0:
		return ""
	return "(" + header.substr(open + 1, close - open - 1) + ")"

static func _dtype_size(descr: String) -> int:
	if descr.begins_with("<U") or descr.begins_with(">U"):
		return int(descr.substr(2)) * 4
	if descr.begins_with("|S") or descr.begins_with("<S") or descr.begins_with(">S"):
		return maxi(1, int(descr.substr(2)))
	match descr:
		"<f4", ">f4", "<i4", ">i4", "<u4", ">u4":
			return 4
		"<f8", ">f8", "<i8", ">i8", "<u8", ">u8":
			return 8
		"|b1", "<b1", "<i2", "<u2":
			return 2
	return 0

static func arr_strings(arr: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var descr: String = arr.descr
	if descr.begins_with("<U") or descr.begins_with(">U"):
		var width := int(descr.substr(2))
		var data: PackedByteArray = arr.data
		for i in int(arr.count):
			var chars := ""
			for c in width:
				var at := (i * width + c) * 4
				var cp := data.decode_u32(at) if at + 4 <= data.size() else 0
				if cp == 0:
					break
				chars += char(cp)
			out.append(chars)
	elif descr.begins_with("|S") or descr.begins_with("<S"):
		var width := int(descr.substr(2))
		var data: PackedByteArray = arr.data
		for i in int(arr.count):
			var chunk := data.slice(i * width, (i + 1) * width)
			var zero := chunk.find(0)
			out.append(chunk.slice(0, zero if zero >= 0 else width).get_string_from_ascii())
	else:
		for v in arr_floats(arr):
			out.append(str(int(v)))
	return out

static func arr_floats(arr: Dictionary) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(int(arr.count))
	var descr: String = arr.descr
	var data: PackedByteArray = arr.data
	for i in int(arr.count):
		match descr:
			"<f4":
				out[i] = data.decode_float(i * 4)
			"<f8":
				out[i] = data.decode_double(i * 8)
			"<i4":
				out[i] = float(data.decode_s32(i * 4))
			"<i8":
				out[i] = float(data.decode_s64(i * 8))
			"<u4":
				out[i] = float(data.decode_u32(i * 4))
			"<u8":
				out[i] = float(data.decode_u64(i * 8))
			"|b1", "<b1":
				out[i] = float(data.decode_u8(i))
			"<i2":
				out[i] = float(data.decode_s16(i * 2))
			"<u2":
				out[i] = float(data.decode_u16(i * 2))
			_:
				out[i] = 0.0
	return out

static func _v3(arr: PackedFloat64Array, base: int) -> Vector3:
	return Vector3(arr[base], arr[base + 1], arr[base + 2])

static func _v6(arr: PackedFloat64Array, f: int) -> Array:
	var out: Array = []
	for i in 6:
		out.append(snappedf(arr[f * 6 + i], 0.01))
	return out

static func _jpos(joints: PackedFloat64Array, jcount: int, f: int, j: int) -> Vector3:
	var o := (f * jcount + j) * 3
	return Vector3(joints[o], joints[o + 1], joints[o + 2])

# ---- take parsing & segmentation --------------------------------------------------

static func _parse_take(npz: Dictionary, input: String) -> Dictionary:
	var arrays: Dictionary = npz.arrays
	for key in ["names", "parents", "fps", "joints", "global_orient", "body_pose", "static_conf", "rest", "rest_names"]:
		if not arrays.has(key):
			return {"ok": false, "error": "missing array '%s'" % key}
	var names := arr_strings(arrays.names)
	var parents := arr_floats(arrays.parents)
	var fps_arr := arr_floats(arrays.fps)
	var fps := fps_arr[0] if fps_arr.size() > 0 else 0.0
	if fps <= 0.0:
		return {"ok": false, "error": "bad fps in %s" % input}
	var jshape: Array = (arrays.joints as Dictionary).shape
	if jshape.size() != 3 or int(jshape[1]) != names.size() or int(jshape[2]) != 3:
		return {"ok": false, "error": "joints shape %s does not match %d names" % [str(jshape), names.size()]}
	if int(jshape[0]) < 2:
		return {"ok": false, "error": "too few frames (%d)" % int(jshape[0])}
	var frames := int(jshape[0])
	var sc_shape: Array = (arrays.static_conf as Dictionary).shape
	if sc_shape.is_empty() or int(sc_shape[0]) != frames or int(sc_shape[1]) < 4:
		return {"ok": false, "error": "static_conf shape %s does not match %d frames" % [str(sc_shape), frames]}
	var bp_shape: Array = (arrays.body_pose as Dictionary).shape
	if bp_shape.size() != 3 or int(bp_shape[0]) != frames or int(bp_shape[1]) != names.size() - 1 or int(bp_shape[2]) != 3:
		return {"ok": false, "error": "body_pose shape %s does not match %d joints (expected [%d, %d, 3])" % [str(bp_shape), names.size(), frames, names.size() - 1]}
	var go_shape: Array = (arrays.global_orient as Dictionary).shape
	if go_shape.size() != 2 or int(go_shape[0]) != frames or int(go_shape[1]) != 3:
		return {"ok": false, "error": "global_orient shape %s does not match frames" % str(go_shape)}
	var rest_names := arr_strings(arrays.rest_names)
	if rest_names.size() != names.size() + 1:
		return {"ok": false, "error": "rest_names has %d entries, expected %d (Root + joints)" % [rest_names.size(), names.size() + 1]}
	var rshape: Array = (arrays.rest as Dictionary).shape
	if rshape.size() != 3 or int(rshape[0]) != rest_names.size() or int(rshape[1]) != 3 or int(rshape[2]) != 3:
		return {"ok": false, "error": "rest shape %s does not match %d rest_names" % [str(rshape), rest_names.size()]}
	for i in names.size():
		if rest_names[i + 1] != names[i]:
			return {"ok": false, "error": "rest_names order differs from names at joint %d (%s vs %s)" % [i, rest_names[i + 1], names[i]]}
	return {
		"ok": true, "input": input,
		"names": names, "parents": parents, "fps": fps, "frames": frames,
		"joints": arr_floats(arrays.joints),
		"global_orient": arr_floats(arrays.global_orient),
		"body_pose": arr_floats(arrays.body_pose),
		"static_conf": arr_floats(arrays.static_conf),
		"rest_names": rest_names,
		"rest": arr_floats(arrays.rest),
	}

static func _hip_head_curve(take: Dictionary) -> Dictionary:
	var names: Array = take.names
	var joints: PackedFloat64Array = take.joints
	var jcount := names.size()
	var frames := int(take.frames)
	var hips_j := names.find("Hips")
	var head_j := names.find("Head")
	var hip := PackedVector3Array()
	var pitch := PackedFloat64Array()
	hip.resize(frames)
	pitch.resize(frames)
	for f in frames:
		var hp := _jpos(joints, jcount, f, hips_j)
		var hd := _jpos(joints, jcount, f, head_j)
		hip[f] = hp
		pitch[f] = rad_to_deg(atan2((hd - hp).normalized().z, (hd - hp).normalized().y))
	return {"hip": hip, "pitch": pitch}

static func _pose_diff_deg(a: Array[Basis], b: Array[Basis]) -> float:
	var worst := 0.0
	for j in a.size():
		var q1 := a[j].get_rotation_quaternion()
		var q2 := b[j].get_rotation_quaternion()
		var ang := rad_to_deg(q1.angle_to(q2))
		worst = maxf(worst, ang)
	return worst

static func _segment_lotus(_take: Dictionary) -> Array:
	return [
		{"name": "meditate_in", "start": 24, "end": 125, "loop": false, "anchor": "take"},
		{"name": "meditate_loop", "start": 125, "end": 185, "loop": true, "anchor": "take"},
		{"name": "meditate_out", "start": 185, "end": 255, "loop": false, "anchor": "take_return"},
	]

static func _segment_casts(_take: Dictionary) -> Array:
	return [
		{"name": "cast_push", "start": 24, "end": 86, "loop": false, "anchor": "clip"},
		{"name": "cast_ground", "start": 101, "end": 180, "loop": false, "anchor": "clip"},
		{"name": "cast_flick", "start": 192, "end": 272, "loop": false, "anchor": "clip"},
	]

static func _segment_sword_ride(take: Dictionary) -> Array:
	var curve := _hip_head_curve(take)
	var hip: PackedVector3Array = curve.hip
	var pitch: PackedFloat64Array = curve.pitch
	var frames := int(take.frames)
	var base_n := mini(45, frames / 4)
	var base_pitch := 0.0
	var base_hip := 0.0
	for f in base_n:
		base_pitch += pitch[f]
		base_hip += hip[f].y
	base_pitch /= float(maxi(1, base_n))
	base_hip /= float(maxi(1, base_n))
	var specs: Array = []
	# ride_lean_forward: deepest forward-lean interval from chest pitch.
	var lean_ranges := _find_intervals(frames, func(f: int) -> bool: return pitch[f] < base_pitch - 3.0)
	if lean_ranges.is_empty():
		return []
	var best_lean: Array[int] = [0, 0]
	var best_depth := INF
	for r in lean_ranges:
		var range: Array[int] = [int(r[0]), int(r[1])]
		var lo := _expand_interval(frames, range[0], range[1], func(f: int) -> bool: return pitch[f] < base_pitch - 1.2)
		var depth := 0.0
		for f in range(lo[0], lo[1] + 1):
			depth = minf(depth, pitch[f] - base_pitch)
		if depth < best_depth:
			best_depth = depth
			best_lean = lo
	var leg_start := maxi(0, best_lean[0] - 2)
	var leg_end := mini(frames - 1, best_lean[1] + 2)
	specs.append({"name": "ride_lean_forward", "start": leg_start, "end": leg_end, "loop": false, "anchor": "clip"})
	# ride_crouch: lowest hip interval (clearly below the lean dip).
	var crouch_ranges := _find_intervals(frames, func(f: int) -> bool: return hip[f].y < base_hip - 0.12)
	if not crouch_ranges.is_empty():
		var best_crouch: Array[int] = [0, 0]
		var lowest := INF
		for r in crouch_ranges:
			var range: Array[int] = [int(r[0]), int(r[1])]
			var lo := _expand_interval(frames, range[0], range[1], func(f: int) -> bool: return hip[f].y < base_hip - 0.06)
			var min_y := INF
			for f in range(lo[0], lo[1] + 1):
				min_y = minf(min_y, hip[f].y)
			if min_y < lowest:
				lowest = min_y
				best_crouch = lo
		var cr_start := maxi(0, best_crouch[0] - 2)
		var cr_end := mini(frames - 1, best_crouch[1] + 2)
		specs.append({"name": "ride_crouch", "start": cr_start, "end": cr_end, "loop": false, "anchor": "clip"})
	# ride_idle: best matching frame pair in the glide phase before the lean.
	var limit := maxi(0, leg_start - 3)
	var pair := _best_loop_pair(take, 0, limit, int(round(1.0 * float(take.fps))), int(round(2.5 * float(take.fps))))
	specs.push_front({"name": "ride_idle", "start": pair[0], "end": pair[1], "loop": true, "anchor": "clip"})
	return specs

static func _find_intervals(frames: int, pred: Callable) -> Array:
	var out: Array = []
	var start := -1
	for f in frames:
		var on: bool = bool(pred.call(f))
		if on and start < 0:
			start = f
		elif not on and start >= 0:
			out.append([start, f - 1])
			start = -1
	if start >= 0:
		out.append([start, frames - 1])
	return out

static func _expand_interval(frames: int, start: int, end: int, pred: Callable) -> Array[int]:
	var a := start
	var b := end
	while a > 0 and bool(pred.call(a - 1)):
		a -= 1
	while b < frames - 1 and bool(pred.call(b + 1)):
		b += 1
	return [a, b]

static func _best_loop_pair(take: Dictionary, from_frame: int, to_frame: int, min_len: int, max_len: int) -> Array[int]:
	var frames := int(take.frames)
	to_frame = mini(to_frame, frames - 1)
	var g_cache: Dictionary = {}
	var g_of := func(f: int) -> Array[Basis]:
		if not g_cache.has(f):
			g_cache[f] = _soma_globals_of_frame(take, f)
		return g_cache[f]
	var best: Array[int] = [from_frame, mini(to_frame, from_frame + min_len)]
	var best_diff := INF
	var max_i := mini(to_frame - min_len, from_frame + 30)
	for i in range(from_frame, max_i + 1):
		var a: Array[Basis] = g_of.call(i)
		for j in range(i + min_len, mini(to_frame, i + max_len) + 1):
			var b: Array[Basis] = g_of.call(j)
			var d := _pose_diff_deg(a, b)
			if d < best_diff - 1e-6:
				best_diff = d
				best = [i, j]
	return best

# ---- take retarget -----------------------------------------------------------------

static func _load_hero_rig() -> Dictionary:
	var packed := load(HERO_GLB) as PackedScene
	if packed == null:
		return {"ok": false, "error": "cannot load hero rig %s (run --import first)" % HERO_GLB}
	var inst := packed.instantiate()
	var skel := _find_skeleton(inst)
	if skel == null:
		inst.free()
		return {"ok": false, "error": "hero rig %s has no Skeleton3D" % HERO_GLB}
	var count := skel.get_bone_count()
	var names: Array[String] = []
	var index := {}
	var parent: Array[String] = []
	var local_origin := PackedVector3Array()
	var rest_local_basis: Array[Basis] = []
	var global_rest_basis: Array[Basis] = []
	var global_rest_origin := PackedVector3Array()
	local_origin.resize(count)
	global_rest_origin.resize(count)
	for b in count:
		var bn := skel.get_bone_name(b)
		names.append(bn)
		index[bn] = b
		var p := skel.get_bone_parent(b)
		parent.append(skel.get_bone_name(p) if p >= 0 else "")
		var rest := skel.get_bone_rest(b)
		local_origin[b] = rest.origin
		rest_local_basis.append(rest.basis)
		var gr := skel.get_bone_global_rest(b)
		global_rest_basis.append(gr.basis)
		global_rest_origin[b] = gr.origin
	inst.free()
	for hero_bone in BONE_MAP.values():
		if not index.has(str(hero_bone)):
			return {"ok": false, "error": "hero rig is missing humanoid bone '%s'" % str(hero_bone)}
	return {
		"ok": true, "count": count, "names": names, "index": index, "parent": parent,
		"local_origin": local_origin, "rest_local_basis": rest_local_basis,
		"global_rest_basis": global_rest_basis, "global_rest_origin": global_rest_origin,
		"hips_rest": global_rest_origin[int(index["Hips"])],
		"root_rest": Transform3D(global_rest_basis[int(index["Root"])], global_rest_origin[int(index["Root"])]),
	}

static func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n as Skeleton3D
	for c in n.get_children():
		var r := _find_skeleton(c)
		if r != null:
			return r
	return null

static func _soma_globals_of_frame(take: Dictionary, f: int) -> Array[Basis]:
	var names: Array = take.names
	var parents: PackedFloat64Array = take.parents
	var go: PackedFloat64Array = take.global_orient
	var bp: PackedFloat64Array = take.body_pose
	var jcount := names.size()
	var g: Array[Basis] = []
	g.resize(jcount)
	for j in jcount:
		var exp_local := _exp_basis(Vector3(go[f * 3], go[f * 3 + 1], go[f * 3 + 2])) if j == 0 else _exp_basis(Vector3(bp[(f * (jcount - 1) + (j - 1)) * 3], bp[(f * (jcount - 1) + (j - 1)) * 3 + 1], bp[(f * (jcount - 1) + (j - 1)) * 3 + 2]))
		if j == 0:
			g[j] = exp_local
		else:
			g[j] = g[int(parents[j])] * exp_local
	return g

static func _retarget_take(take: Dictionary) -> Dictionary:
	var rig := _load_hero_rig()
	if not bool(rig.get("ok", false)):
		return {"ok": false, "error": str(rig.get("error", "hero rig load failed"))}
	var names: Array = take.names
	var frames := int(take.frames)
	var joints: PackedFloat64Array = take.joints
	var jcount := names.size()
	var soma_index := {}
	for j in jcount:
		soma_index[str(names[j])] = j
	var rig_names: Array = rig.names
	var rig_index: Dictionary = rig.index
	var rig_parent: Array = rig.parent
	var rig_global_rest: Array[Basis] = rig.global_rest_basis
	var rig_rest_local: Array[Basis] = rig.rest_local_basis
	var rig_local_origin: PackedVector3Array = rig.local_origin
	var q_flip := Basis(Vector3.UP, PI)
	# Hero bone -> SOMA joint index; unmapped bones stay at rest.
	var hero_to_soma: Dictionary = {}
	for soma_name in BONE_MAP:
		var hero_bone := str(BONE_MAP[soma_name])
		hero_to_soma[hero_bone] = int(soma_index[soma_name])
	# Hero bone -> [SOMA joint, SOMA child joint] used to aim the bone along the source limb.
	var soma_parents: PackedFloat64Array = take.parents
	var aim_soma: Dictionary = {}
	for b_idx in int(rig.count):
		var bn := str(rig_names[b_idx])
		if bn == "Root" or not hero_to_soma.has(bn):
			continue
		var sj: int = int(hero_to_soma[bn])
		var best_child := -1
		var best_dot := -INF
		for k in int(rig.count):
			if str(rig_parent[k]) == bn:
				var off: Vector3 = rig_local_origin[k]
				var off_len := off.length()
				if off_len > 1e-6 and off.y / off_len > best_dot:
					best_dot = off.y / off_len
					best_child = k
		var child_soma := -1
		if best_child >= 0 and hero_to_soma.has(str(rig_names[best_child])):
			child_soma = int(hero_to_soma[str(rig_names[best_child])])
		if child_soma < 0:
			for k in jcount:
				if int(soma_parents[k]) == sj:
					child_soma = k
					break
		if child_soma >= 0:
			aim_soma[bn] = [sj, child_soma]
	var hips_rest: Vector3 = rig.hips_rest
	var somaref_hip := _jpos(joints, jcount, 0, int(soma_index["Hips"]))
	var scale := hips_rest.y / maxf(0.01, somaref_hip.y)
	var qref := q_flip * (somaref_hip * scale)
	var track_bones: Array[String] = []
	for hero_bone in BONE_MAP.values():
		track_bones.append(str(hero_bone))
	var locals: Dictionary = {}
	for bn in track_bones:
		var arr: Array[Quaternion] = []
		arr.resize(frames)
		locals[bn] = arr
	var hips_global := PackedVector3Array()
	hips_global.resize(frames)
	for f in frames:
		var g_soma := _soma_globals_of_frame(take, f)
		var target_global: Dictionary = {}
		for b_idx in int(rig.count):
			var bn: String = str(rig_names[b_idx])
			if bn == "Root":
				continue
			if not hero_to_soma.has(bn):
				continue
			var sj: int = int(hero_to_soma[bn])
			var target: Basis = q_flip * (g_soma[sj] as Basis) * rig_global_rest[b_idx]
			if aim_soma.has(bn):
				var pair: Array = aim_soma[bn]
				var sj0 := int(pair[0])
				var sj1 := int(pair[1])
				var sdir := _jpos(joints, jcount, f, sj1) - _jpos(joints, jcount, f, sj0)
				if sdir.length_squared() > 1e-10:
					var want: Vector3 = (q_flip * sdir).normalized()
					var cur: Vector3 = target * Vector3.UP
					if cur.length_squared() > 1e-10:
						cur = cur.normalized()
						var dot := clampf(cur.dot(want), -1.0, 1.0)
						if dot < 1.0 - 1e-9:
							if dot < -0.999999:
								var axis: Vector3 = target.x
								if absf(cur.dot(axis)) > 0.9:
									axis = target.z
								target = Basis(Quaternion(axis.normalized(), PI)) * target
							else:
								var swing := Quaternion(cur, want)
								target = Basis(swing) * target
			target_global[bn] = target
		for b_idx in int(rig.count):
			var bn: String = str(rig_names[b_idx])
			if not target_global.has(bn):
				continue
			var parent_name: String = str(rig_parent[b_idx])
			var parent_basis: Basis = rig_global_rest[int(rig_index["Root"])]
			if parent_name != "Root" and target_global.has(parent_name):
				parent_basis = target_global[parent_name]
			var local_basis: Basis = parent_basis.inverse() * (target_global[bn] as Basis)
			(locals[bn] as Array)[f] = local_basis.get_rotation_quaternion()
		var hip_pos := _jpos(joints, jcount, f, int(soma_index["Hips"]))
		var qp := q_flip * (hip_pos * scale)
		hips_global[f] = Vector3(qp.x - qref.x + hips_rest.x, qp.y, qp.z - qref.z + hips_rest.z)
	# Unmapped skeleton bones keep their rest local orientation.
	for b_idx in int(rig.count):
		var bn := str(rig_names[b_idx])
		if not locals.has(bn):
			var arr: Array[Quaternion] = []
			arr.resize(frames)
			var rq := rig_rest_local[b_idx].get_rotation_quaternion()
			for f in frames:
				arr[f] = rq
			locals[bn] = arr
	return {
		"ok": true, "rig": rig, "scale": scale, "locals": locals, "hips_global": hips_global,
		"track_bones": track_bones, "q_flip": q_flip,
	}

# ---- clip build -------------------------------------------------------------------

static func _build_clip(take: Dictionary, retarget: Dictionary, spec: Dictionary, out_dir: String) -> Dictionary:
	var fps := float(take.fps)
	var start := int(spec.start)
	var end := int(spec.end)
	var frames_total := int(take.frames)
	if start < 0 or end >= frames_total or end - start < 2:
		return {"ok": false, "error": "bad frame range %d..%d for %d frames" % [start, end, frames_total]}
	var n := end - start + 1
	var clip_name := str(spec.name)
	var rig: Dictionary = retarget.rig
	var rig_names: Array = rig.names
	var rig_count := int(rig.count)
	var rig_index: Dictionary = rig.index
	var rig_parent: Array = rig.parent
	var rig_local_origin: PackedVector3Array = rig.local_origin
	var rig_rest_local: Array[Basis] = rig.rest_local_basis
	var hips_rest: Vector3 = rig.hips_rest
	var root_rest: Transform3D = rig.root_rest
	var locals_take: Dictionary = retarget.locals
	var hips_global_take: PackedVector3Array = retarget.hips_global
	# Meditation clips: wrists rest on the knees; solve the arms onto that target.
	var is_meditate := clip_name.begins_with("meditate")
	var soma_names: Array = take.names
	var soma_index := {}
	if is_meditate:
		for j in soma_names.size():
			soma_index[str(soma_names[j])] = j
	# Slice and anchor the hips horizontally.
	var anchor_mode := str(spec.get("anchor", "clip"))
	var hips_global := PackedVector3Array()
	hips_global.resize(n)
	for i in n:
		hips_global[i] = hips_global_take[start + i]
	var delta := Vector3.ZERO
	if anchor_mode == "clip":
		delta = Vector3(hips_global[0].x - hips_rest.x, 0.0, hips_global[0].z - hips_rest.z)
	elif anchor_mode == "take_return":
		delta = Vector3.ZERO
	var end_delta := Vector3.ZERO
	if anchor_mode == "take_return":
		end_delta = Vector3(hips_global[n - 1].x - hips_rest.x, 0.0, hips_global[n - 1].z - hips_rest.z)
	# Local hips positions (relative to Root), sliced, anchored, smoothed.
	var hips_local := PackedVector3Array()
	hips_local.resize(n)
	var root_inv := root_rest.affine_inverse()
	for i in n:
		var u := float(i) / float(maxi(1, n - 1))
		var pos := hips_global[i] - delta - end_delta * u
		hips_local[i] = root_inv * pos
	# Smooth rotations and hips position (Butterworth, zero-phase).
	var basis_tracks: Dictionary = {}
	for b_idx in rig_count:
		var bn := str(rig_names[b_idx])
		var quats_raw: Array = locals_take[bn]
		var quats: Array[Quaternion] = []
		quats.resize(n)
		var prev := Quaternion.IDENTITY
		var has_prev := false
		for i in n:
			var q: Quaternion = quats_raw[start + i]
			if has_prev and q.dot(prev) < 0.0:
				q = -q
			prev = q
			has_prev = true
			quats[i] = q
		var sx := PackedFloat64Array(); sx.resize(n)
		var sy := PackedFloat64Array(); sy.resize(n)
		var sz := PackedFloat64Array(); sz.resize(n)
		var sw := PackedFloat64Array(); sw.resize(n)
		for i in n:
			sx[i] = quats[i].x
			sy[i] = quats[i].y
			sz[i] = quats[i].z
			sw[i] = quats[i].w
		sx = _butterworth_filtfilt(sx, fps, SMOOTH_CUTOFF_HZ)
		sy = _butterworth_filtfilt(sy, fps, SMOOTH_CUTOFF_HZ)
		sz = _butterworth_filtfilt(sz, fps, SMOOTH_CUTOFF_HZ)
		sw = _butterworth_filtfilt(sw, fps, SMOOTH_CUTOFF_HZ)
		var smoothed: Array[Quaternion] = []
		smoothed.resize(n)
		for i in n:
			var q := Quaternion(sx[i], sy[i], sz[i], sw[i])
			if q.length_squared() < 1e-12:
				q = Quaternion.IDENTITY
			else:
				q = q.normalized()
			if i > 0 and q.dot(smoothed[i - 1]) < 0.0:
				q = -q
			smoothed[i] = q
		basis_tracks[bn] = _quats_to_bases(smoothed)
	var px := PackedFloat64Array(); px.resize(n)
	var py := PackedFloat64Array(); py.resize(n)
	var pz := PackedFloat64Array(); pz.resize(n)
	for i in n:
		px[i] = hips_local[i].x
		py[i] = hips_local[i].y
		pz[i] = hips_local[i].z
	px = _butterworth_filtfilt(px, fps, SMOOTH_CUTOFF_HZ)
	py = _butterworth_filtfilt(py, fps, SMOOTH_CUTOFF_HZ)
	pz = _butterworth_filtfilt(pz, fps, SMOOTH_CUTOFF_HZ)
	for i in n:
		hips_local[i] = Vector3(px[i], py[i], pz[i])
	# Loop seam: blend the tail into the first pose and end exactly on it.
	var is_loop := bool(spec.get("loop", false))
	if is_loop:
		var blend_n := maxi(2, int(round(0.18 * fps)))
		blend_n = mini(blend_n, n - 1)
		for bn in basis_tracks:
			var tr: Array[Basis] = basis_tracks[bn]
			var q_first := tr[0].get_rotation_quaternion()
			for k in blend_n:
				var i := n - blend_n + k
				var u := float(k + 1) / float(blend_n)
				u = u * u * (3.0 - 2.0 * u)
				var q := tr[i].get_rotation_quaternion().slerp(q_first, u)
				if q.dot(tr[i].get_rotation_quaternion()) < 0.0:
					q = -q
				tr[i] = Basis(q)
			tr[n - 1] = tr[0]
		var first_pos := hips_local[0]
		for k in blend_n:
			var i := n - blend_n + k
			var u := float(k + 1) / float(blend_n)
			u = u * u * (3.0 - 2.0 * u)
			hips_local[i] = hips_local[i].lerp(first_pos, u)
		hips_local[n - 1] = first_pos
	# Foot contact segments from static_conf (l_ankle, l_foot, r_ankle, r_foot).
	var contact: Dictionary = {"Left": PackedByteArray(), "Right": PackedByteArray()}
	for side in ["Left", "Right"]:
		var arr := PackedByteArray()
		arr.resize(n)
		var ci := 0 if side == "Left" else 2
		var sc: PackedFloat64Array = take.static_conf
		for i in n:
			var f := start + i
			var ankle := sc[f * 6 + ci]
			var foot := sc[f * 6 + ci + 1]
			arr[i] = 1 if minf(ankle, foot) > CONTACT_THRESHOLD else 0
		contact[side] = arr
	var spans: Array = []
	var anchors: Dictionary = {}
	for side in ["Left", "Right"]:
		var segs: Array = _contact_segments(contact[side], is_loop)
		var side_anchors: Array = []
		side_anchors.resize(segs.size())
		for si in segs.size():
			var seg: Array = segs[si]
			side_anchors[si] = _reachable_anchor(rig, basis_tracks, hips_local, seg, side)
		anchors[side] = side_anchors
		for si in segs.size():
			var seg: Array = segs[si]
			var dur := float(int(seg[1]) - int(seg[0])) / fps
			if dur >= 0.25:
				var p: Vector3 = anchors[side][si]
				spans.append({"side": side, "start": float(int(seg[0])) / fps, "end": float(int(seg[1])) / fps, "anchor": [p.x, p.y, p.z]})
	# Leg IK cleanup: pin planted ankles, preserve foot-to-shin local angle.
	var foot_lock_max := 0.0
	var seg_index := {"Left": 0, "Right": 0}
	for f in n:
		var local_basis: Array[Basis] = []
		local_basis.resize(rig_count)
		var local_origin := PackedVector3Array()
		local_origin.resize(rig_count)
		for b_idx in rig_count:
			var bn := str(rig_names[b_idx])
			local_basis[b_idx] = (basis_tracks[bn] as Array)[f]
			local_origin[b_idx] = hips_local[f] if bn == "Hips" else rig_local_origin[b_idx]
		var global_xf := _forward_kinematics(rig, local_basis, local_origin)
		for side in ["Left", "Right"]:
			var segs: Array = _contact_segments(contact[side], is_loop)
			var si_cur := int(seg_index[side])
			while si_cur < segs.size() and f > int((segs[si_cur] as Array)[1]):
				si_cur += 1
			seg_index[side] = si_cur
			if si_cur >= segs.size():
				continue
			var seg: Array = segs[si_cur]
			if f < int(seg[0]) or f > int(seg[1]):
				continue
			var target: Vector3 = anchors[side][si_cur]
			var err := _solve_leg_ik(side, target, rig, local_basis, local_origin, global_xf)
			foot_lock_max = maxf(foot_lock_max, err)
		for side in ["Left", "Right"]:
			_fix_knee_hyperextension(side, rig, local_basis, local_origin, global_xf)
		if is_meditate:
			var src_frame := start + f
			var jcount := soma_names.size()
			var joints: PackedFloat64Array = take.joints
			for side in ["Left", "Right"]:
				var sdist := _jpos(joints, jcount, src_frame, int(soma_index[side + "Hand"])).distance_to(_jpos(joints, jcount, src_frame, int(soma_index[side + "Shin"])))
				var w := 1.0 - smoothstep(0.19, 0.23, sdist)
				if w > 0.002:
					var knee := global_xf[int(rig_index[side + "LowerLeg"])].origin
					var cur_wrist := global_xf[int(rig_index[side + "Hand"])].origin
					var cur_off := cur_wrist - knee
					var cur_dist := cur_off.length()
					if cur_dist > 1e-5 and cur_dist > 0.17:
						var want_dist := lerpf(cur_dist, 0.17, w)
						_solve_arm_ik(side, knee + cur_off / cur_dist * want_dist, rig, local_basis, local_origin, global_xf)
		for b_idx in rig_count:
			var bn := str(rig_names[b_idx])
			var tr: Array = basis_tracks[bn]
			tr[f] = local_basis[b_idx]
	if is_loop:
		for b_idx in rig_count:
			var bn := str(rig_names[b_idx])
			(basis_tracks[bn] as Array)[n - 1] = (basis_tracks[bn] as Array)[0]
		hips_local[n - 1] = hips_local[0]
	# Track data: quaternion keys per bone, plus Hips local position.
	var bone_keys: Dictionary = {}
	for bn in retarget.track_bones:
		var bases: Array = basis_tracks[bn]
		var qs: Array[Quaternion] = []
		qs.resize(n)
		for i in n:
			var q: Quaternion = (bases[i] as Basis).get_rotation_quaternion().normalized()
			if i > 0 and q.dot(qs[i - 1]) < 0.0:
				q = -q
			qs[i] = q
		bone_keys[bn] = qs
	var anim := Animation.new()
	anim.resource_name = clip_name
	anim.length = float(n - 1) / fps
	anim.loop_mode = Animation.LOOP_LINEAR if is_loop else Animation.LOOP_NONE
	var total_keys := 0
	for b_idx in rig_count:
		var bn := str(rig_names[b_idx])
		if not bone_keys.has(bn):
			continue
		var qs: Array[Quaternion] = bone_keys[bn]
		var kept := _simplify_rotations(qs, fps)
		var track := anim.add_track(Animation.TYPE_ROTATION_3D)
		anim.track_set_path(track, NodePath("Skeleton3D:" + bn))
		anim.track_set_interpolation_type(track, Animation.INTERPOLATION_LINEAR)
		for idx in kept:
			anim.rotation_track_insert_key(track, float(idx) / fps, qs[idx])
		total_keys += kept.size()
	var hips_kept := _simplify_positions(hips_local, fps)
	var pos_track := anim.add_track(Animation.TYPE_POSITION_3D)
	anim.track_set_path(pos_track, NodePath("Skeleton3D:Hips"))
	anim.track_set_interpolation_type(pos_track, Animation.INTERPOLATION_LINEAR)
	for idx in hips_kept:
		anim.position_track_insert_key(pos_track, float(idx) / fps, hips_local[idx])
	total_keys += hips_kept.size()
	anim.set_meta("source", str(take.input).get_file())
	anim.set_meta("fps", fps)
	anim.set_meta("loop", is_loop)
	anim.set_meta("frames", n)
	anim.set_meta("source_start", start)
	anim.set_meta("source_end", end)
	anim.set_meta("scale", float(retarget.scale))
	anim.set_meta("planted", spans)
	anim.set_meta("foot_lock_error_m", foot_lock_max)
	var out_path := out_dir.path_join(clip_name + ".tres")
	var err := ResourceSaver.save(anim, out_path)
	if err != OK:
		return {"ok": false, "error": "ResourceSaver.save(%s) failed: %d" % [out_path, err]}
	# Validate it loads back.
	var loaded := load(out_path) as Animation
	if loaded == null:
		return {"ok": false, "error": "wrote %s but it does not load as Animation" % out_path}
	return {
		"ok": true, "path": out_path, "frames": n, "duration": anim.length, "bones": bone_keys.size(),
		"keys": total_keys, "spans": spans, "bytes": _file_size(out_path), "foot_lock_error": foot_lock_max,
	}

static func _fix_knee_hyperextension(side: String, rig: Dictionary, local_basis: Array[Basis], local_origin: PackedVector3Array, global_xf: Array[Transform3D]) -> void:
	var idx: Dictionary = rig.index
	var upper := int(idx[side + "UpperLeg"])
	var lower := int(idx[side + "LowerLeg"])
	var foot := int(idx[side + "Foot"])
	var toes := int(idx[side + "Toes"])
	var rest_origin: PackedVector3Array = rig.local_origin
	var l1 := rest_origin[lower].length()
	var l2 := rest_origin[foot].length()
	var h := global_xf[upper].origin
	var k := global_xf[lower].origin
	var a := global_xf[foot].origin
	var axis := Vector3(-1.0, 0.0, 0.0)
	var knee_deg := -rad_to_deg((k - h).signed_angle_to(a - k, axis))
	if knee_deg >= 0.0:
		return
	var to_a := a - h
	var d := to_a.length()
	if d < absf(l1 - l2) - 1e-6 or d > l1 + l2 + 1e-6 or d < 1e-5:
		return
	var dir_t := to_a / d
	var forward := Vector3(0.0, 0.0, 1.0)
	var bend := forward - dir_t * forward.dot(dir_t)
	if bend.length_squared() < 1e-8:
		return
	bend = bend.normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var k_new := h + dir_t * (l1 * cos_a) + bend * (l1 * sin_a)
	var u1_cur := (k - h).normalized()
	var u2_cur := (a - k).normalized()
	var u1_new := (k_new - h).normalized()
	var u2_new := (a - k_new).normalized()
	var q1 := Quaternion(u1_cur, u1_new)
	var q2 := Quaternion(u2_cur, u2_new)
	var thigh_global := Basis(q1) * global_xf[upper].basis
	var shin_global := Basis(q2) * global_xf[lower].basis
	var parent_basis := global_xf[int(idx[str(rig.parent[upper])])].basis
	local_basis[upper] = parent_basis.inverse() * thigh_global
	local_basis[lower] = thigh_global.inverse() * shin_global
	var upper_global := Transform3D(thigh_global, h)
	var lower_global := Transform3D(shin_global, h + u1_new * l1)
	var foot_global := lower_global * Transform3D(local_basis[foot], rest_origin[foot])
	var toes_global := foot_global * Transform3D(local_basis[toes], rest_origin[toes])
	global_xf[upper] = upper_global
	global_xf[lower] = lower_global
	global_xf[foot] = foot_global
	global_xf[toes] = toes_global

static func _quats_to_bases(qs: Array[Quaternion]) -> Array[Basis]:
	var out: Array[Basis] = []
	out.resize(qs.size())
	for i in qs.size():
		out[i] = Basis(qs[i])
	return out

static func _butterworth_filtfilt(x: PackedFloat64Array, fs: float, cutoff: float) -> PackedFloat64Array:
	var n := x.size()
	if n < 3:
		return x.duplicate()
	var w0 := TAU * cutoff / fs
	var cosw := cos(w0)
	var sinw := sin(w0)
	var alpha := sinw / (2.0 * 0.7071067811865476)
	var a0 := 1.0 + alpha
	var b0 := ((1.0 - cosw) * 0.5) / a0
	var b1 := (1.0 - cosw) / a0
	var b2 := b0
	var a1 := (-2.0 * cosw) / a0
	var a2 := (1.0 - alpha) / a0
	var fwd := PackedFloat64Array()
	fwd.resize(n)
	var x1 := x[0]
	var x2 := x[0]
	var y1 := x[0]
	var y2 := x[0]
	for i in n:
		var y := b0 * x[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
		fwd[i] = y
		x2 = x1
		x1 = x[i]
		y2 = y1
		y1 = y
	var out := PackedFloat64Array()
	out.resize(n)
	x1 = fwd[n - 1]
	x2 = fwd[n - 1]
	y1 = fwd[n - 1]
	y2 = fwd[n - 1]
	for i in range(n - 1, -1, -1):
		var y := b0 * fwd[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
		out[i] = y
		x2 = x1
		x1 = fwd[i]
		y2 = y1
		y1 = y
	return out

static func _contact_segments(flags: PackedByteArray, is_loop: bool) -> Array:
	var segs: Array = []
	var n := flags.size()
	var start := -1
	for i in n:
		if flags[i] != 0 and start < 0:
			start = i
		elif flags[i] == 0 and start >= 0:
			segs.append([start, i - 1])
			start = -1
	if start >= 0:
		segs.append([start, n - 1])
	if is_loop and segs.size() >= 2:
		var first: Array = segs[0]
		var last: Array = segs[segs.size() - 1]
		if int(first[0]) == 0 and int(last[1]) == n - 1:
			var merged: Array = [last[0], last[1]]
			segs.pop_back()
			segs.pop_front()
			segs.append(merged)
			segs.append(first)
	segs.sort_custom(func(a, b): return int((a as Array)[0]) < int((b as Array)[0]))
	return segs

static func _forward_kinematics(rig: Dictionary, local_basis: Array[Basis], local_origin: PackedVector3Array) -> Array[Transform3D]:
	var count := int(rig.count)
	var rig_parent: Array = rig.parent
	var out: Array[Transform3D] = []
	out.resize(count)
	for b in count:
		var p_name := str(rig_parent[b])
		var xf := Transform3D(local_basis[b], local_origin[b])
		if p_name == "":
			out[b] = xf
		else:
			out[b] = out[int((rig.index as Dictionary)[p_name])] * xf
	return out

static func _global_xf_at(rig: Dictionary, basis_tracks: Dictionary, hips_local: PackedVector3Array, f: int) -> Array[Transform3D]:
	var rig_names: Array = rig.names
	var count := int(rig.count)
	var local_basis: Array[Basis] = []
	local_basis.resize(count)
	var local_origin := PackedVector3Array()
	local_origin.resize(count)
	var rig_local_origin: PackedVector3Array = rig.local_origin
	for b in count:
		var bn := str(rig_names[b])
		local_basis[b] = (basis_tracks[bn] as Array)[f]
		local_origin[b] = hips_local[f] if bn == "Hips" else rig_local_origin[b]
	return _forward_kinematics(rig, local_basis, local_origin)

static func _ankle_origin_at(rig: Dictionary, basis_tracks: Dictionary, hips_local: PackedVector3Array, f: int, side: String) -> Vector3:
	var g := _global_xf_at(rig, basis_tracks, hips_local, f)
	return g[int((rig.index as Dictionary)[side + "Foot"])].origin

static func _reachable_anchor(rig: Dictionary, basis_tracks: Dictionary, hips_local: PackedVector3Array, seg: Array, side: String) -> Vector3:
	var idx: Dictionary = rig.index
	var upper := int(idx[side + "UpperLeg"])
	var foot := int(idx[side + "Foot"])
	var rest_origin: PackedVector3Array = rig.local_origin
	var l1 := rest_origin[int(idx[side + "LowerLeg"])].length()
	var l2 := rest_origin[foot].length()
	var max_r := l1 + l2 - 0.002
	var min_r := absf(l1 - l2) + 0.01
	var start_f := int(seg[0])
	var end_f := int(seg[1])
	var anchor := _ankle_origin_at(rig, basis_tracks, hips_local, start_f, side)
	var hips: Array[Vector3] = []
	for f in range(start_f, end_f + 1):
		hips.append(_global_xf_at(rig, basis_tracks, hips_local, f)[upper].origin)
	for _iter in 30:
		var moved := 0.0
		for h in hips:
			var v := anchor - h
			var d := v.length()
			if d < 1e-6:
				continue
			if d > max_r:
				var next := h + v / d * max_r
				moved = maxf(moved, next.distance_to(anchor))
				anchor = next
			elif d < min_r:
				var next2 := h + v / d * min_r
				moved = maxf(moved, next2.distance_to(anchor))
				anchor = next2
		if moved < 1e-5:
			break
	return anchor

static func _solve_leg_ik(side: String, target: Vector3, rig: Dictionary, local_basis: Array[Basis], local_origin: PackedVector3Array, global_xf: Array[Transform3D]) -> float:
	var idx: Dictionary = rig.index
	return _solve_limb_ik(int(idx[side + "UpperLeg"]), int(idx[side + "LowerLeg"]), int(idx[side + "Foot"]), int(idx[side + "Toes"]), target, rig, local_basis, local_origin, global_xf)

static func _solve_arm_ik(side: String, target: Vector3, rig: Dictionary, local_basis: Array[Basis], local_origin: PackedVector3Array, global_xf: Array[Transform3D]) -> float:
	var idx: Dictionary = rig.index
	return _solve_limb_ik(int(idx[side + "UpperArm"]), int(idx[side + "LowerArm"]), int(idx[side + "Hand"]), int(idx[side + "MiddleProximal"]), target, rig, local_basis, local_origin, global_xf)

static func _solve_limb_ik(upper: int, lower: int, end: int, end_child: int, target: Vector3, rig: Dictionary, local_basis: Array[Basis], _local_origin: PackedVector3Array, global_xf: Array[Transform3D]) -> float:
	var idx: Dictionary = rig.index
	var rest_origin: PackedVector3Array = rig.local_origin
	# Child joint offsets in the parent bone frame (bone chain is along local +Y).
	var l1 := rest_origin[lower].length()
	var l2 := rest_origin[end].length()
	if l1 < 1e-5 or l2 < 1e-5:
		return 0.0
	var parent_name := str(rig.parent[upper])
	var g_parent := global_xf[int(idx[parent_name])]
	var h := global_xf[upper].origin
	var k := global_xf[lower].origin
	var a := global_xf[end].origin
	var err := a.distance_to(target)
	if err < 1e-5:
		return 0.0
	var to_t := target - h
	var d_raw := to_t.length()
	if d_raw < 1e-5:
		return err
	var d := clampf(d_raw, absf(l1 - l2) + 1e-4, l1 + l2 - 1e-4)
	var dir_t := to_t / d_raw
	var k_off := k - h
	var perp := k_off - dir_t * k_off.dot(dir_t)
	if perp.length_squared() < 1e-8:
		perp = global_xf[upper].basis.z - dir_t * global_xf[upper].basis.z.dot(dir_t)
	if perp.length_squared() < 1e-8:
		return err
	var bend := perp.normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var k_new := h + dir_t * (l1 * cos_a) + bend * (l1 * sin_a)
	var u1_cur := (k - h).normalized()
	var u2_cur := (a - k).normalized()
	var u1_new := (k_new - h).normalized()
	var u2_new := ((h + dir_t * d) - k_new).normalized()
	var q1 := Quaternion(u1_cur, u1_new)
	var q2 := Quaternion(u2_cur, u2_new)
	var upper_global_basis := Basis(q1) * global_xf[upper].basis
	var lower_global_basis := Basis(q2) * global_xf[lower].basis
	var parent_basis := g_parent.basis
	local_basis[upper] = parent_basis.inverse() * upper_global_basis
	local_basis[lower] = upper_global_basis.inverse() * lower_global_basis
	# Rebuild globals of the chain; the end bone and its child keep their local pose relative to the lower bone.
	var upper_global := Transform3D(upper_global_basis, h)
	var lower_global := Transform3D(lower_global_basis, h + u1_new * l1)
	var end_global := lower_global * Transform3D(local_basis[end], rest_origin[end])
	var child_global := end_global * Transform3D(local_basis[end_child], rest_origin[end_child])
	global_xf[upper] = upper_global
	global_xf[lower] = lower_global
	global_xf[end] = end_global
	global_xf[end_child] = child_global
	var final_err := end_global.origin.distance_to(target)
	return final_err

static func _simplify_rotations(qs: Array[Quaternion], fps: float) -> Array:
	var n := qs.size()
	if n <= 2:
		var all: Array = []
		for i in n:
			all.append(i)
		return all
	var tol := deg_to_rad(KEY_ROT_TOL_DEG)
	var kept: Array = [0]
	var last := 0
	while last < n - 1:
		var end := last + 1
		while end < n - 1:
			if _rot_interval_err(qs, last, end + 1, fps) > tol:
				break
			end += 1
		kept.append(end)
		last = end
	return kept

static func _rot_interval_err(qs: Array[Quaternion], a: int, b: int, fps: float) -> float:
	var ta := float(a) / fps
	var tb := float(b) / fps
	var span := maxf(1e-9, tb - ta)
	var worst := 0.0
	for m in range(a + 1, b):
		var u := (float(m) / fps - ta) / span
		var q := qs[a].slerp(qs[b], u)
		var dot := clampf(absf(q.dot(qs[m])), 0.0, 1.0)
		var ang := 2.0 * acos(dot)
		worst = maxf(worst, ang)
	return worst

static func _simplify_positions(ps: PackedVector3Array, fps: float) -> Array:
	var n := ps.size()
	if n <= 2:
		var all: Array = []
		for i in n:
			all.append(i)
		return all
	var kept: Array = [0]
	var last := 0
	while last < n - 1:
		var end := last + 1
		while end < n - 1:
			if _pos_interval_err(ps, last, end + 1, fps) > KEY_POS_TOL_M:
				break
			end += 1
		kept.append(end)
		last = end
	return kept

static func _pos_interval_err(ps: PackedVector3Array, a: int, b: int, fps: float) -> float:
	var ta := float(a) / fps
	var tb := float(b) / fps
	var span := maxf(1e-9, tb - ta)
	var worst := 0.0
	for m in range(a + 1, b):
		var u := (float(m) / fps - ta) / span
		var p := ps[a].lerp(ps[b], u)
		worst = maxf(worst, p.distance_to(ps[m]))
	return worst

static func _file_size(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0
	var size := f.get_length()
	f.close()
	return size
