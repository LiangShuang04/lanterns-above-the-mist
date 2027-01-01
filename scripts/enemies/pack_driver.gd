class_name PackDriver
extends Node3D
## Per-enemy node (only on mapped beasts) that keeps a PackBody in sync with the enemy:
## visibility follows BeastPack.active_set, facing follows enemy.model.rotation.y, the role
## clip follows the enemy state and the ground speed, and hit/death come from the enemy's
## own signals/state. Everything about the enemy (AI, stats, hitbox) stays untouched.
## The pack body is built lazily on the first switch to "pack", so default play (ours) pays
## nothing beyond this empty node.

var enemy: WastelandEnemy
var body: PackBody
var active := false
var hit_time_left := 0.0
var dead_started := false
var _pack_name := ""
var _target_height := 1.0
var _last_root_basis := Basis.IDENTITY
var _last_model_transform := Transform3D.IDENTITY

static func create(host: Node) -> PackDriver:
	var driver := PackDriver.new()
	driver.name = "PackDriver"
	driver.enemy = host as WastelandEnemy
	driver.process_physics_priority = 2
	return driver

func _ready() -> void:
	if enemy == null:
		return
	var pair := BeastPack.pair(enemy.enemy_id)
	if pair.is_empty():
		queue_free()
		return
	_pack_name = str(pair.get("pack", ""))
	_target_height = BeastPack.target_height(enemy.enemy_id, float(enemy.data.get("body", {}).get("height", 1.0)))
	_last_root_basis = enemy.global_basis
	if is_instance_valid(enemy.model):
		_last_model_transform = enemy.model.transform
	if not enemy.damaged.is_connected(_on_damaged):
		enemy.damaged.connect(_on_damaged)
	if BeastPack.active_set == BeastPack.SET_PACK:
		_ensure_body()

func _ensure_body() -> bool:
	if body != null and is_instance_valid(body):
		return body.built
	body = PackBody.new()
	body.name = "PackBody"
	add_child(body)
	if not body.build(_pack_name, _target_height):
		body.queue_free()
		body = null
		return false
	body.visible = false
	body.set_active(false)
	return true

func _on_damaged(_who: Variant, _amount: float) -> void:
	if body == null:
		return
	hit_time_left = maxf(float(body.clip_lengths.get("hit", 0.5)), 0.25)

func _physics_process(delta: float) -> void:
	if enemy == null or not is_instance_valid(enemy):
		return
	if not is_instance_valid(enemy.model):
		return
	var want := BeastPack.active_set == BeastPack.SET_PACK
	if want and (body == null or not is_instance_valid(body)):
		if not _ensure_body():
			return
	if want != active:
		active = want
		if active:
			body.visible = true
			body.set_active(true)
			enemy.model.visible = false
			body.rotation.y = enemy.model.rotation.y
			dead_started = false
			hit_time_left = 0.0
			body.play_role("idle")
		else:
			body.set_hit_flash(null, false)
			body.set_active(false)
			body.visible = false
			enemy.model.visible = true
	var state := str(enemy.state)
	if active and state != "dead":
		_last_root_basis = enemy.global_basis
		_last_model_transform = enemy.model.transform
	if not active:
		return
	body.rotation.y = enemy.model.rotation.y
	var flashing := float(enemy.flash_time) > 0.0
	body.set_hit_flash(enemy.flash_overlay, flashing)
	if state == "dead":
		if not dead_started:
			dead_started = true
			hit_time_left = 0.0
			body.play_role("death")
			if enemy.death_fall != null:
				# The pack animal's own Death clip is the fall: undo the generic topple pose.
				enemy.death_fall = null
				enemy.global_basis = _last_root_basis
				enemy.model.transform = _last_model_transform
		return
	if hit_time_left > 0.0:
		hit_time_left -= delta
		body.play_role("hit")
		return
	if state in ["windup", "attack"]:
		if body.current_role != "attack":
			var timing := enemy.windup_duration() + enemy.active_duration()
			body.restart_role("attack", maxf(timing, 0.2))
		return
	var speed := Vector2(enemy.velocity.x, enemy.velocity.z).length()
	var move_speed := maxf(float(enemy.data.get("move_speed", 3.0)), 0.1)
	var threshold := float(BeastPack.config().get("run_threshold", 0.55)) * move_speed
	if speed > 0.25:
		if speed > threshold:
			body.play_role("run", speed)
		else:
			body.play_role("walk", speed)
	else:
		body.play_role("idle")
