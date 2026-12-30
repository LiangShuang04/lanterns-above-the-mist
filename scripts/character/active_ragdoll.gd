extends Node3D
## Jolt rigid parts, pivot joints and reduced-strength angular servo motors.
var bodies := {}
var joints := {}
var parents := {}

func build(parts: Dictionary, initial_velocity: Vector3, player_rid: RID) -> void:
	for key in parts:
		var source: Node3D = parts[key]
		var rigid := RigidBody3D.new()
		rigid.name = "Physics_" + key
		rigid.mass = 7.0 if key == "torso" else (3.0 if key.begins_with("thigh") else 1.0)
		rigid.collision_layer = 4
		rigid.collision_mask = 1
		rigid.linear_damp = 0.65
		rigid.angular_damp = 2.5
		rigid.continuous_cd = true
		add_child(rigid)
		rigid.global_transform = source.global_transform
		_exclude(rigid, player_rid)
		var bounds := _copy_meshes(source, rigid, Transform3D.IDENTITY, parts)
		var shape := BoxShape3D.new()
		# Keep clothing out of the collision hull; joints are at the actual pivots.
		shape.size = bounds.size * 0.72
		shape.size = shape.size.max(Vector3.ONE * 0.035)
		var collider := CollisionShape3D.new()
		collider.shape = shape
		collider.position = bounds.get_center()
		rigid.add_child(collider)
		rigid.linear_velocity = initial_velocity
		bodies[key] = rigid
	for key in parts:
		var parent_name: String = parts[key].get_parent().name
		if not bodies.has(parent_name):
			continue
		parents[key] = parent_name
		var joint := Generic6DOFJoint3D.new()
		add_child(joint)
		joint.global_transform = parts[key].global_transform
		joint.node_a = joint.get_path_to(bodies[parent_name])
		joint.node_b = joint.get_path_to(bodies[key])
		for axis in ["x", "y", "z"]:
			joint.set("linear_limit_%s/enabled" % axis, true)
			joint.set("linear_limit_%s/lower_distance" % axis, 0.0)
			joint.set("linear_limit_%s/upper_distance" % axis, 0.0)
			joint.set("angular_limit_%s/enabled" % axis, true)
			joint.set("angular_limit_%s/lower_angle" % axis, -1.3)
			joint.set("angular_limit_%s/upper_angle" % axis, 1.3)
			joint.set("angular_motor_%s/enabled" % axis, true)
			joint.set("angular_drive_%s/torque_limit" % axis, 5.0)
		joints[key] = joint

func _exclude(rigid: RigidBody3D, rid: RID) -> void:
	PhysicsServer3D.body_add_collision_exception(rigid.get_rid(), rid)

func _copy_meshes(source: Node3D, target: Node3D, relative: Transform3D, parts: Dictionary) -> AABB:
	var bounds := AABB(Vector3(-0.04, -0.04, -0.04), Vector3.ONE * 0.08)
	if source is MeshInstance3D:
		var mesh := MeshInstance3D.new()
		mesh.mesh = source.mesh
		mesh.transform = relative
		for i in source.get_surface_override_material_count():
			mesh.set_surface_override_material(i, source.get_surface_override_material(i))
		target.add_child(mesh)
		bounds = relative * source.get_aabb()
	for child in source.get_children():
		if child is Node3D and not parts.values().has(child):
			bounds = bounds.merge(_copy_meshes(child, target, relative * child.transform, parts))
	return bounds

func drive(_delta: float, parts: Dictionary) -> void:
	for key in joints:
		var parent: RigidBody3D = bodies[parents[key]]
		var rigid: RigidBody3D = bodies[key]
		var desired: Basis = parts[parents[key]].global_basis.inverse() * parts[key].global_basis
		var current := parent.global_basis.inverse() * rigid.global_basis
		var error := (desired * current.inverse()).get_rotation_quaternion().normalized()
		if error.w < 0.0:
			error = -error
		var angular := error.get_axis() * error.get_angle() * 4.0
		angular = angular.limit_length(5.0)
		var joint: Generic6DOFJoint3D = joints[key]
		# Jolt exposes velocity motors. A proportional pose servo feeds their targets.
		var local_angular := joint.global_basis.inverse() * parent.global_basis * angular
		for axis in 3:
			joint.set("angular_motor_%s/target_velocity" % ["x", "y", "z"][axis], local_angular[axis])
