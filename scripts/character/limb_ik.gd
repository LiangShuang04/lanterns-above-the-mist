extends RefCounted
## Analytic two-bone IK. The endpoint is a real articulated hand/boot pivot.
static func solve(upper: Node3D, lower: Node3D, tip: Node3D, target: Vector3, pole: Vector3) -> void:
	var origin := upper.global_position
	var a := upper.global_position.distance_to(lower.global_position)
	var b := lower.global_position.distance_to(tip.global_position)
	var offset := target - origin
	var distance := clampf(offset.length(), absf(a - b) + 0.0001, a + b - 0.0001)
	var axis := offset.normalized()
	if axis.length_squared() < 0.1:
		return
	var bend := (pole - axis * pole.dot(axis)).normalized()
	if bend.length_squared() < 0.1:
		bend = axis.cross(Vector3.RIGHT).normalized()
	var along := (a * a + distance * distance - b * b) / (2.0 * distance)
	var elbow := origin + axis * along + bend * sqrt(maxf(0.0, a * a - along * along))
	rotate_to(upper, lower.global_position - origin, elbow - origin)
	rotate_to(lower, tip.global_position - lower.global_position, target - lower.global_position)

static func rotate_to(node: Node3D, from: Vector3, to: Vector3) -> void:
	if from.length_squared() < 0.000001 or to.length_squared() < 0.000001:
		return
	node.global_basis = Basis(Quaternion(from.normalized(), to.normalized())) * node.global_basis
