extends RefCounted
## Procedural emote poses for the cultivator: fist-and-palm salute, formal bow,
## seated rest and sword-finger flourish. Same recipe shape as move_kit.gd: joint
## Euler offsets blended onto the player's animation targets. parts["scarf"] is the
## inner collar and is never listed here.

const ORDER: Array[String] = ["salute", "bow", "rest", "flourish"]
const TIMES := {"salute": 2.0, "bow": 1.8, "rest": 3.2, "flourish": 1.6}
const NAMES := {"salute": "Fist-and-Palm Salute", "bow": "Formal Bow", "rest": "Seated Rest", "flourish": "Sword-Finger Flourish"}
const JOINTS := ["pelvis", "torso", "head", "arm_l", "arm_r", "fore_l", "fore_r", "hand_l", "hand_r", "thigh_l", "thigh_r", "shin_l", "shin_r", "foot_l", "foot_r", "backpack"]

static func ids() -> Array:
	return ORDER.duplicate()

static func has_id(id: String) -> bool:
	return TIMES.has(id)

static func duration(id: String) -> float:
	return float(TIMES.get(id, 0.0))

static func display_name(id: String) -> String:
	return str(NAMES.get(id, id))

static func next_id(id: String) -> String:
	var i := ORDER.find(id)
	return ORDER[(i + 1) % ORDER.size()]

static func _blank() -> Dictionary:
	var p := {}
	for n in JOINTS:
		p[n] = Vector3.ZERO
	return p

## Returns {"pose": {joint: Vector3}, "drop": float}. t is seconds since the emote began.
static func pose(id: String, t: float) -> Dictionary:
	match id:
		"salute":
			return _salute(t)
		"bow":
			return _bow(t, duration(id))
		"rest":
			return _rest(t)
		"flourish":
			return _flourish(t, duration(id))
	return {"pose": _blank(), "drop": 0.0}

## Right fist meets the left palm before the chest; both dip into a small bow.
static func _salute(t: float) -> Dictionary:
	var bow := sin(clampf((t - 0.45) / 1.05, 0.0, 1.0) * PI)
	var p := _blank()
	p.torso = Vector3(-0.08 - 0.34 * bow, 0.12 * bow, 0.0)
	p.head = Vector3(-0.05 - 0.22 * bow, -0.08 * bow, 0.0)
	p.pelvis = Vector3(0.0, -0.06 * bow, 0.0)
	p.arm_l = Vector3(1.02 + 0.10 * bow, 0.0, 0.42 + 0.08 * bow)
	p.arm_r = Vector3(1.08 + 0.10 * bow, 0.0, -0.42 - 0.08 * bow)
	p.fore_l = Vector3(1.92, 0.0, 0.0)
	p.fore_r = Vector3(1.98, 0.0, 0.0)
	p.hand_l = Vector3(-0.25, 0.0, 0.0)
	p.hand_r = Vector3(0.0, 0.0, 0.0)
	p.thigh_l = Vector3(0.16, 0.0, -0.06)
	p.thigh_r = Vector3(0.16, 0.0, 0.06)
	p.shin_l = Vector3(-0.32, 0.0, 0.0)
	p.shin_r = Vector3(-0.32, 0.0, 0.0)
	p.backpack = Vector3(0.10 * bow, 0.0, 0.0)
	return {"pose": p, "drop": 0.05 + 0.03 * bow}

## Deep waist bow, hands loose at the sides, slight knee give.
static func _bow(t: float, dur: float) -> Dictionary:
	var u := clampf(t / maxf(dur, 0.01), 0.0, 1.0)
	var bow := smoothstep(0.0, 0.35, u) * (1.0 - smoothstep(0.72, 1.0, u))
	var p := _blank()
	p.torso = Vector3(-0.82 * bow, 0.0, 0.0)
	p.head = Vector3(-0.20 * bow, 0.0, 0.0)
	p.arm_l = Vector3(0.35 * bow, 0.0, 0.16 * bow)
	p.arm_r = Vector3(0.35 * bow, 0.0, -0.16 * bow)
	p.fore_l = Vector3(0.55 * bow, 0.0, 0.0)
	p.fore_r = Vector3(0.55 * bow, 0.0, 0.0)
	p.thigh_l = Vector3(0.28 * bow, 0.0, -0.07 * bow)
	p.thigh_r = Vector3(0.28 * bow, 0.0, 0.07 * bow)
	p.shin_l = Vector3(-0.52 * bow, 0.0, 0.0)
	p.shin_r = Vector3(-0.52 * bow, 0.0, 0.0)
	p.backpack = Vector3(0.14 * bow, 0.0, 0.0)
	return {"pose": p, "drop": 0.06 * bow}

## Cross-legged rest on the ground, one hand on the knee, the other loose, slow breath.
static func _rest(t: float) -> Dictionary:
	var breathe := sin(t * 1.5)
	var p := _blank()
	p.torso = Vector3(0.05 + breathe * 0.02, 0.10, 0.03)
	p.head = Vector3(-0.12 - breathe * 0.02, 0.28, 0.0)
	p.pelvis = Vector3(0.0, -0.05, 0.0)
	p.arm_l = Vector3(0.58, 0.12, 0.28)
	p.fore_l = Vector3(0.62, 0.0, 0.0)
	p.arm_r = Vector3(0.22, -0.08, -0.18)
	p.fore_r = Vector3(0.80, 0.0, 0.0)
	p.thigh_l = Vector3(1.22, 0.0, -0.72)
	p.thigh_r = Vector3(1.18, 0.0, 0.72)
	p.shin_l = Vector3(-2.38, 1.0, 0.0)
	p.shin_r = Vector3(-2.34, -1.0, 0.0)
	p.backpack = Vector3(0.06, 0.0, 0.0)
	return {"pose": p, "drop": 0.50 + breathe * 0.012}

## Right hand forms the two-finger sword seal, draws high and out, then cuts across
## the body while the torso turns; the left hand stays folded behind the waist.
static func _flourish(t: float, dur: float) -> Dictionary:
	var u := clampf(t / maxf(dur, 0.01), 0.0, 1.0)
	var draw := smoothstep(0.0, 0.32, u)
	var sweep := smoothstep(0.28, 0.78, u)
	var settle := smoothstep(0.78, 1.0, u)
	var arc := draw * (1.0 - settle)
	var p := _blank()
	p.torso = Vector3(-0.10 - 0.06 * sweep, lerpf(-0.38, 0.34, sweep), 0.0)
	p.head = Vector3(-0.04, lerpf(0.24, -0.16, sweep), 0.0)
	p.pelvis = Vector3(0.0, lerpf(0.12, -0.10, sweep), 0.0)
	p.arm_r = Vector3(lerpf(0.35, 1.42, sweep), 0.0, lerpf(1.15, -0.52, sweep))
	p.fore_r = Vector3(lerpf(1.45, 0.12, sweep), 0.0, 0.0)
	p.hand_r = Vector3(0.0, 0.0, -0.35 * sin(u * TAU))
	p.arm_l = Vector3(-0.30, 0.0, 0.24)
	p.fore_l = Vector3(0.95, 0.0, 0.0)
	p.thigh_l = Vector3(0.26, 0.0, -0.12)
	p.thigh_r = Vector3(0.18, 0.0, 0.12)
	p.shin_l = Vector3(-0.38, 0.0, 0.0)
	p.shin_r = Vector3(-0.30, 0.0, 0.0)
	p.backpack = Vector3(-0.08 * arc, 0.0, 0.0)
	return {"pose": p, "drop": 0.04 + 0.03 * sweep}
