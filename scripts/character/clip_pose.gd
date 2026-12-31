class_name ClipPose
extends RefCounted
## Reads data/anim/jump_clips.json, baked from the CC0 Quaternius Universal Animation
## Library by tools/bake_jump_anim.gd. Returns local euler rotations for our rig's parts.

const PATH := "res://data/anim/jump_clips.json"

static var _clips: Dictionary = {}

static func _data() -> Dictionary:
	if _clips.is_empty():
		var text := FileAccess.get_file_as_string(PATH)
		var parsed: Variant = JSON.parse_string(text)
		if parsed is Dictionary:
			var root_dict: Dictionary = parsed
			var clips_value: Variant = root_dict.get("clips", {})
			if clips_value is Dictionary:
				_clips = clips_value
	return _clips

static func length(clip: String) -> float:
	var clips := _data()
	if not clips.has(clip):
		return 0.0
	var info: Dictionary = clips[clip]
	return float(info.get("length", 0.0))

static func sample(clip: String, t: float) -> Dictionary:
	var clips := _data()
	if not clips.has(clip):
		return {}
	var info: Dictionary = clips[clip]
	var clip_length := float(info.get("length", 0.0))
	var loop := bool(info.get("loop", false))
	var poses: Array = info.get("poses", [])
	var times: Array = info.get("times", [])
	var count := mini(poses.size(), times.size())
	if count == 0:
		return {}
	if loop and clip_length > 0.0:
		t = fposmod(t, clip_length)
	else:
		t = clampf(t, 0.0, clip_length)
	var i := 0
	while i < count - 1 and t >= float(times[i + 1]):
		i += 1
	var pose_a: Dictionary = poses[i]
	if i >= count - 1 or t <= float(times[i]):
		return _copy_pose(pose_a)
	var u := (t - float(times[i])) / maxf(0.000001, float(times[i + 1]) - float(times[i]))
	var pose_b: Dictionary = poses[i + 1]
	var out := {}
	for part in pose_a:
		var ea: Array = pose_a[part]
		var eb: Array = pose_b.get(part, ea)
		out[part] = Vector3(
			lerpf(float(ea[0]), float(eb[0]), u),
			lerpf(float(ea[1]), float(eb[1]), u),
			lerpf(float(ea[2]), float(eb[2]), u))
	return out

static func _copy_pose(pose: Dictionary) -> Dictionary:
	var out := {}
	for part in pose:
		var e: Array = pose[part]
		out[part] = Vector3(float(e[0]), float(e[1]), float(e[2]))
	return out
