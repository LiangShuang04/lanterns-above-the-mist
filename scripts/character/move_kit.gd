extends RefCounted
## Procedural pose recipes for the cultivator movement kit (cast, leap, meditate).

const CAST_TIMES := {"bolt": 0.32, "beam": 0.50, "area": 0.42, "charge": 0.82}
const CAST_RECOVER := 0.30
const QI_LEAP := 8.0
const QI_AIR_DASH := 6.0

static func cast_time(kind: String) -> float:
	return float(CAST_TIMES.get(kind, 0.0))

static func blend(targets: Dictionary, pose: Dictionary, weight: float) -> void:
	for n in pose:
		if targets.has(n):
			targets[n] = (targets[n] as Vector3) + (pose[n] as Vector3) * weight

static func leap_pose() -> Dictionary:
	return {
		"torso": Vector3(-0.10, 0.0, 0.0),
		"head": Vector3(-0.12, 0.0, 0.0),
		"arm_l": Vector3(-0.25, 0.0, -1.35),
		"arm_r": Vector3(-0.25, 0.0, 1.35),
		"fore_l": Vector3(0.30, 0.0, 0.0),
		"fore_r": Vector3(0.30, 0.0, 0.0),
		"scarf": Vector3(0.55, 0.0, 0.0),
		"backpack": Vector3(0.20, 0.0, 0.0),
		"thigh_l": Vector3(0.45, 0.0, -0.40),
		"thigh_r": Vector3(-0.20, 0.0, 0.40),
		"shin_l": Vector3(-1.05, 0.0, 0.0),
		"shin_r": Vector3(-0.35, 0.0, 0.0),
		"foot_l": Vector3(0.25, 0.0, 0.0),
		"foot_r": Vector3(0.15, 0.0, 0.0),
	}

static func cast_pose(kind: String, t: float, release: float) -> Dictionary:
	var hold := clampf(t / maxf(release * 0.55, 0.01), 0.0, 1.0)
	var swing := smoothstep(0.0, 1.0, clampf((t - release * 0.55) / maxf(release * 0.45, 0.01), 0.0, 1.0))
	var pose := {
		"pelvis": Vector3.ZERO,
		"torso": Vector3.ZERO,
		"head": Vector3.ZERO,
		"arm_l": Vector3.ZERO,
		"arm_r": Vector3.ZERO,
		"fore_l": Vector3.ZERO,
		"fore_r": Vector3.ZERO,
		"hand_l": Vector3.ZERO,
		"hand_r": Vector3.ZERO,
		"thigh_l": Vector3.ZERO,
		"thigh_r": Vector3.ZERO,
		"shin_l": Vector3.ZERO,
		"shin_r": Vector3.ZERO,
		"foot_l": Vector3.ZERO,
		"foot_r": Vector3.ZERO,
		"scarf": Vector3.ZERO,
		"backpack": Vector3.ZERO,
	}
	var crouch := 0.0
	match kind:
		"bolt":
			# Off hand guards the chest, casting hand draws back then snaps straight forward.
			pose.arm_l = Vector3(0.95, 0.0, 0.30)
			pose.fore_l = Vector3(1.30, 0.0, 0.0)
			pose.torso = Vector3(-0.10, -0.34 + 0.10 * swing, 0.0)
			pose.pelvis = Vector3(0.0, 0.14, 0.0)
			pose.arm_r = Vector3(lerpf(-0.65, 1.52, swing), 0.0, lerpf(0.35, 0.05, swing))
			pose.fore_r = Vector3(lerpf(1.55, 0.06, swing), 0.0, 0.0)
			pose.hand_r = Vector3(-0.25 * swing, 0.0, 0.0)
			pose.thigh_l = Vector3(0.30, 0.0, -0.08)
			pose.shin_l = Vector3(-0.38, 0.0, 0.0)
			pose.thigh_r = Vector3(-0.28, 0.0, 0.08)
			pose.shin_r = Vector3(-0.10, 0.0, 0.0)
			pose.head = Vector3(-0.05, 0.16, 0.0)
			pose.scarf = Vector3(0.20 * swing, 0.0, 0.0)
			crouch = 0.05 * swing
		"beam":
			# Both palms meet at the chest and drive forward together, braced stance.
			pose.torso = Vector3(-0.08 - 0.12 * swing, 0.0, 0.0)
			pose.head = Vector3(-0.04, 0.0, 0.0)
			pose.arm_l = Vector3(lerpf(0.80, 1.48, swing), 0.0, lerpf(0.62, 0.26, swing))
			pose.arm_r = Vector3(lerpf(0.80, 1.48, swing), 0.0, lerpf(-0.62, -0.26, swing))
			pose.fore_l = Vector3(lerpf(1.95, 0.05, swing), 0.0, 0.0)
			pose.fore_r = Vector3(lerpf(1.95, 0.05, swing), 0.0, 0.0)
			pose.thigh_l = Vector3(0.32, 0.0, -0.10)
			pose.shin_l = Vector3(-0.55, 0.0, 0.0)
			pose.thigh_r = Vector3(-0.30, 0.0, 0.10)
			pose.shin_r = Vector3(-0.10, 0.0, 0.0)
			pose.scarf = Vector3(0.35 * swing, 0.0, 0.0)
			pose.backpack = Vector3(0.15 * swing, 0.0, 0.0)
			crouch = 0.12 + 0.05 * swing
		"area":
			# Arms sweep from a low cross out to a wide ring, chest opening upward.
			pose.torso = Vector3(-0.18 + 0.30 * swing, 0.0, 0.0)
			pose.head = Vector3(-0.10 - 0.12 * swing, 0.0, 0.0)
			pose.arm_l = Vector3(lerpf(0.85, 0.12, swing), 0.0, lerpf(0.55, -1.48, swing))
			pose.arm_r = Vector3(lerpf(0.85, 0.12, swing), 0.0, lerpf(-0.55, 1.48, swing))
			pose.fore_l = Vector3(lerpf(1.45, -0.12, swing), 0.0, 0.0)
			pose.fore_r = Vector3(lerpf(1.45, -0.12, swing), 0.0, 0.0)
			pose.pelvis = Vector3(0.0, 0.0, 0.0)
			pose.thigh_l = Vector3(0.38, 0.0, lerpf(-0.05, -0.30, swing))
			pose.thigh_r = Vector3(0.38, 0.0, lerpf(0.05, 0.30, swing))
			pose.shin_l = Vector3(-0.62, 0.0, 0.0)
			pose.shin_r = Vector3(-0.62, 0.0, 0.0)
			pose.scarf = Vector3(0.25 + 0.30 * swing, 0.0, 0.0)
			crouch = 0.15 - 0.04 * swing
		"charge":
			# One palm cups the dantian while the other draws a rising thread of qi overhead.
			pose.torso = Vector3(-0.20 + 0.25 * hold, 0.0, 0.10 * hold)
			pose.head = Vector3(-0.08 - 0.06 * hold, 0.0, 0.0)
			pose.arm_l = Vector3(0.10, 0.0, 0.60)
			pose.fore_l = Vector3(0.90, 0.0, 0.0)
			pose.arm_r = Vector3(lerpf(2.20, 2.80, hold), 0.0, -0.15)
			pose.fore_r = Vector3(lerpf(0.55, 0.35, hold), 0.0, 0.0)
			pose.hand_r = Vector3(0.0, 0.0, 0.0)
			pose.thigh_l = Vector3(0.42, 0.0, -0.18)
			pose.thigh_r = Vector3(0.42, 0.0, 0.18)
			pose.shin_l = Vector3(-0.78, 0.0, 0.0)
			pose.shin_r = Vector3(-0.78, 0.0, 0.0)
			pose.scarf = Vector3(-0.10 + 0.30 * hold, 0.0, 0.0)
			crouch = 0.24 - 0.10 * hold
	return {"pose": pose, "crouch": crouch}

static func meditate_pose(time: float) -> Dictionary:
	var breathe := sin(time * 1.7)
	var pose := {
		"pelvis": Vector3(0.0, 0.0, 0.0),
		"torso": Vector3(-0.05 + breathe * 0.025, 0.0, 0.0),
		"head": Vector3(0.02 - breathe * 0.02, 0.0, 0.0),
		"arm_l": Vector3(0.40, 0.25, 0.0),
		"arm_r": Vector3(0.40, -0.25, 0.0),
		"fore_l": Vector3(0.05, 0.0, 0.0),
		"fore_r": Vector3(0.05, 0.0, 0.0),
		"hand_l": Vector3(0.0, 0.0, 0.0),
		"hand_r": Vector3(0.0, 0.0, 0.0),
		"thigh_l": Vector3(1.2, 0.0, -0.7),
		"thigh_r": Vector3(1.2, 0.0, 0.7),
		"shin_l": Vector3(-2.4, 1.0, 0.0),
		"shin_r": Vector3(-2.4, -1.0, 0.0),
		"foot_l": Vector3(0.0, 0.0, 0.0),
		"foot_r": Vector3(0.0, 0.0, 0.0),
		"scarf": Vector3(0.18 + breathe * 0.04, 0.0, 0.0),
		"backpack": Vector3(0.0, 0.0, 0.0),
	}
	return {"pose": pose, "drop": 0.50 + breathe * 0.012}
