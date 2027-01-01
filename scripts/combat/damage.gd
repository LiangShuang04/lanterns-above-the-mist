class_name CombatDamage
extends RefCounted

static func invulnerable(player: Node) -> bool:
	if player != null and is_instance_valid(player) and player.get("invulnerable") == true:
		return true
	return dialogue_open(player)

static func dialogue_open(node: Node) -> bool:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return false
	var tree := node.get_tree()
	if tree == null:
		return false
	for n in tree.get_nodes_in_group("dialogue_ui"):
		if n != null and is_instance_valid(n) and n.has_method("is_open") and bool(n.call("is_open")):
			return true
	return false

static func hurt_player(player: Node3D, damage: float, from: Vector3, strength := 2.0) -> bool:
	if not is_instance_valid(player) or invulnerable(player) or Game.vitals().dead:
		return false
	var taken := Game.vitals().damage(damage, from)
	if taken <= 0:
		return false
	var away := (player.global_position - from).normalized()
	if player.has_method("apply_hit"):
		player.call("apply_hit", away * strength)
	if player.has_method("hit_react"):
		player.call("hit_react", from, strength)
	return true

static func clear_line(owner_body: CollisionObject3D, to: Vector3, target: Object = null) -> bool:
	var query := PhysicsRayQueryParameters3D.create(owner_body.global_position + Vector3.UP * 0.8, to)
	query.exclude = [owner_body.get_rid()]
	var hit := owner_body.get_world_3d().direct_space_state.intersect_ray(query)
	return hit.is_empty() or hit.collider == target
