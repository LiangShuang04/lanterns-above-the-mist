extends RefCounted
## Keyed joint-angle curves for the run cycle, in degrees over one leg cycle (0 = contact).

const HIP := [[0.0, 18.0], [0.075, 16.0], [0.15, 15.0], [0.225, 8.0], [0.3, -10.0], [0.4, 5.0], [0.5, 15.0], [0.6, 25.0], [0.7, 45.0], [0.8, 60.0], [0.88, 48.0], [0.94, 34.0], [1.0, 18.0]]
const KNEE := [[0.0, 20.0], [0.075, 30.0], [0.15, 40.0], [0.225, 36.0], [0.3, 12.0], [0.38, 65.0], [0.45, 100.0], [0.52, 108.0], [0.6, 105.0], [0.68, 95.0], [0.76, 80.0], [0.85, 58.0], [0.93, 34.0], [1.0, 20.0]]

const STANCE := 0.3
## Story 001b: late stance rises onto the toe. From TOE_START the hip and the
## ankle path raise smoothly until STANCE, so the heel leaves the ground and
## the trailing leg stays straight through toe-off instead of folding at the
## ankle lift. The hip rise is larger than the ankle rise: the leg extends,
## the rigid boot tilts toe-down, the toe stays the lowest sole point.
const TOE_START := 0.2
const TOE_HIP_RISE := 0.05
const TOE_ANKLE_RISE := 0.03

static func toe_rise(f: float) -> float:
	return smoothstep(TOE_START, STANCE, f)

const ARM := [[0.0, 0.0], [0.05, 0.0], [0.155, 0.12], [0.305, 1.0], [0.5, 1.0], [0.655, 0.12], [0.8, 0.0], [1.0, 0.0]]

## Periodic Catmull-Rom lookup over [fraction, value] keys covering 0..1.
static func sample(keys: Array, f: float) -> float:
	var n := keys.size() - 1
	f = fposmod(f, 1.0)
	var i := 0
	while i < n - 1 and f >= float(keys[i + 1][0]):
		i += 1
	var x0: float = keys[i][0]
	var x1: float = keys[i + 1][0]
	var p0: float = keys[i - 1][1] if i > 0 else keys[n - 1][1]
	var p1: float = keys[i][1]
	var p2: float = keys[i + 1][1]
	var p3: float = keys[i + 2][1] if i + 2 <= n else keys[1][1]
	var t := (f - x0) / maxf(0.0001, x1 - x0)
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)

static func hip_flex(f: float) -> float:
	return deg_to_rad(sample(HIP, f))

static func knee_flex(f: float) -> float:
	return deg_to_rad(sample(KNEE, f))

static func arm_weight(f: float) -> float:
	f = fposmod(f, 1.0)
	var n := ARM.size()
	for i in n - 1:
		var x0: float = ARM[i][0]
		var x1: float = ARM[i + 1][0]
		if f >= x0 and f <= x1:
			return lerpf(float(ARM[i][1]), float(ARM[i + 1][1]), smoothstep(0.0, 1.0, (f - x0) / maxf(0.0001, x1 - x0)))
	return 0.0

## Vertical hip-to-ankle distance for the given joint angles (metres).
static func drop(hip: float, knee: float) -> float:
	return 0.43 * cos(hip) + 0.2658 * cos(hip - knee)
