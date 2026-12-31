class_name EnemyDebris
extends Node3D
## Ballistic, visible debris. Sweep each physics step so thin walls stop a lob.
var velocity := Vector3.ZERO
var damage := 1.0
var player: Node3D
var target: Node3D
var attacker: Node
var shooter: CollisionObject3D
var age := 0.0
var elite: Dictionary = {}

func _ready() -> void:
	var visual := MeshInstance3D.new()
	var rock := SphereMesh.new()
	rock.radius = 0.18
	rock.height = 0.30
	rock.radial_segments = 8
	rock.rings = 4
	visual.mesh = rock
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("a38b70")
	mat.roughness = 1
	visual.material_override = mat
	add_child(visual)

func _physics_process(delta: float) -> void:
	age += delta
	if age > 5:
		queue_free()
		return
	var before := global_position
	velocity.y -= 9.8 * delta
	var after := before + velocity * delta
	var query := PhysicsRayQueryParameters3D.create(before, after)
	if is_instance_valid(shooter):
		query.exclude = [shooter.get_rid()]
	elif attacker is CollisionObject3D:
		query.exclude = [(attacker as CollisionObject3D).get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var victim: Object = hit.get("collider")
		if victim == player and is_instance_valid(player):
			if CombatDamage.hurt_player(player, damage, before):
				EliteAffixes.on_hit(player, elite, before)
		elif target != null and is_instance_valid(target) and victim == target and victim is WastelandEnemy and attacker is WastelandEnemy:
			(victim as WastelandEnemy).take_hit_from_enemy(attacker as WastelandEnemy, damage, before)
		queue_free()
		return
	global_position = after
	rotate_x(delta * 8)
	rotate_z(delta * 5)
