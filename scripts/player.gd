extends CharacterBody3D
## Procedural rigid-part character. All targets are metres in world space.
signal reached
signal attack_landed(kind: String)
signal cast_released(kind: String)
signal dodge_started(air: bool, direction: Vector3)
var invulnerable := false
var move_hold := 0.0
var run_weight := 0.0
var motion_lean := Vector3.ZERO
var attack_kind := ""
var attack_clock := -1.0
var attack_contact := 0.0
var attack_sent := false
var dodge_clock := -1.0
var dodge_vector := Vector3.ZERO
var flinch := Vector3.ZERO
var stagger := 0.0
const SPEED := 5.0
const RUN_SPEED := 8.0
const RUN_STANCE := 0.065
const COYOTE_TIME := 0.12
const INPUT_BUFFER := 0.15
## Revive snaps the feet to the floor only when ground is this close; a revive
## further up falls as usual. The gap lets one slide register floor contact.
const REVIVE_GROUND_PROBE_UP := 0.05
const REVIVE_GROUND_PROBE_DOWN := 0.35
const REVIVE_GROUND_SNAP_GAP := 0.02
const REVIVE_GROUND_SNAP_SPEED := 2.0
const RUN_LEAN := 0.227
const AIR_DASH_TIME := 0.22
const AIR_DASH_SPEED := 13.0
const GROUND_ACCEL := 320.0
const GROUND_DECEL := 320.0
const AIR_ACCEL := 18.0
const TURN_RATE := 16.0
const IK = preload("res://scripts/character/limb_ik.gd")
const ActiveRagdoll = preload("res://scripts/character/active_ragdoll.gd")
const Gait = preload("res://scripts/character/run_gait.gd")
const MoveKit = preload("res://scripts/character/move_kit.gd")
const SwordFlight = preload("res://scripts/character/sword_flight.gd")
const RobeDyes = preload("res://scripts/character/robe_dyes.gd")
const Emotes = preload("res://scripts/character/emotes.gd")
const CharacterFx = preload("res://scripts/character/character_fx.gd")
const JumpClips = preload("res://scripts/character/clip_pose.gd")
const CLIP_TAKEOFF_TIME := 0.38
const CLIP_LOOP_RATE := 2.5
const CLIP_LAND_TIME := 0.55
const LAND_CLIP_MIN_SPEED := 2.0
const LAND_CLIP_FULL_SPEED := 8.5
const CLIP_FADE_IN := 14.0
const CLIP_FADE_OUT := 5.0
const CLIP_FADE_FAST := 14.0
const WALLRUN_TIME := 1.2
const WALLRUN_CLIMB := 3.4
const WALLRUN_KICK_OUT := 5.2
const WALLRUN_KICK_UP := 3.6
const WALLRUN_COOLDOWN := 0.35
const SPRING_SLOW := 0.78
const SPRING_QI_PER_SEC := 14.0
const MATERIALS_PATH := "res://scripts/graphics/materials.gd"
## Story 008: per-weapon attack motion hook (weapons team). Overridable for tests.
const ATTACK_MOTION_PATH := "res://scripts/weapons/attack_motion.gd"
const PLAYER_MATERIALS := {
	"coat": "cloth", "trousers": "cloth", "canvas": "cloth", "scarf": "silk",
	"leather": "leather", "bamboo": "bamboo", "wood": "wood", "cord": "cloth",
	"bronze": "bronze", "skin": "hide", "hair": "cloth",
	"jade_glow": "spirit_glow", "pin_glow": "spirit_glow", "lens": "glass",
	"collar_rust": "cloth", "lip": "hide", "eye_white": "glass",
}
const BLADE_MATERIALS := {
	"flight_bronze": "bronze", "flight_bronze_edge": "bronze",
	"flight_jade": "jade", "flight_jade_light": "jade", "flight_spirit": "spirit_glow",
}
var _materials_script = null
## Story 008: attack_motion.gd path, script and method table are resolved once per path.
var attack_motion_path := ATTACK_MOTION_PATH:
	set(value):
		attack_motion_path = value
		_attack_motion_resolved = false
		_attack_motion_script = null
		_attack_motion_methods = {}
var _attack_motion_script: Script = null
var _attack_motion_resolved := false
var _attack_motion_methods := {}
const RUN_ANKLE := 0.235
const RUN_LIFT := 0.028
## Story tiptoe fix: with the foot rigid on the shin, a bent leg tilts the boot
## toe-down (tiptoe). Standing raises the hip by the difference between the
## straight-leg hip height (RUN_ANKLE + thigh + shin) and the old crouch, so
## the leg is nearly straight and the flat sole rests on the ground by itself.
## Walking inverts the bob: the hip is highest at mid-stance (|sin(phase)|
## peaks there for each leg), keeping the stance knee straight and the shin
## vertical; touchdown keeps the old height so the planted foot does not skate.
const STAND_RAISE := 0.038
const MID_STANCE_RISE := 0.038
## How far a sole corner may sit under the ground before the ankle is lifted,
## and how many lift-and-resolve passes one frame may use (story 001).
const SOLE_SINK := 0.01
const SOLE_LIFT_TRIES := 4
@onready var model: Node3D = $Model
@onready var camera_rig: Node3D = $CameraRig
var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
var state: String = "idle"
var body: Node3D
var parts := {}
var palms := {}
var off_hand_target: Node3D
var off_hand_weight := 0.0
var off_hand_pose := Transform3D.IDENTITY
var rests := {}
var offsets := {}
var position_offsets := {}
var recovery_pose := {}
var recovering := false
var idle_settle := 0.0
var previous_ground_speed := 0.0
var previous_pose := {}
var springs := {}
var spring_velocities := {}
var feet := {}
## Rest local basis of each foot inside its shin, and the sole contact points
## of each boot (mesh-space corners following their mesh node). Story 001:
## the foot keeps its rest local rotation — it follows the leg, never the ground.
var foot_rest := {}
var soles := {}
var phase := 0.0
var walk := 0.0
var time := 0.0
var steps: Pool
var rng := RandomNumberGenerator.new()
var last_velocity := Vector3.ZERO
var acceleration := Vector3.ZERO
var turn_rate := 0.0
var chain := Vector3.ZERO
var state_age := 0.0
var changed_state := false
var jump_pending := false
var landing_compression := 0.0
var landing_penalty := 0.0
var fall_peak := 0.0
var reach_point := Vector3.ZERO
var reach_time := -1.0
var reach_duration := 0.6
var reach_sent := false
var reach_start := Vector3.ZERO
var mantle_start := Vector3.ZERO
var mantle_end := Vector3.ZERO
var ledge := Vector3.ZERO
var mantle_forward := Vector3.FORWARD
var mantle_approach := Vector3.ZERO
var ragdoll: Node3D
var ragdoll_time := 0.0
var _death_ragdoll := false
var coyote_clock := 0.0
var jump_buffer := 0.0
var attack_buffer := ""
var attack_buffer_clock := 0.0
var dodge_buffer := Vector3.ZERO
var dodge_buffer_clock := 0.0
var air_dash_available := true
var air_dashing := false
var air_dash_clock := 0.0
var cast_kind := ""
var cast_clock := -1.0
var cast_release := 0.0
var cast_sent := false
var meditating := false
const GAMEPLAY_ACTIONS := ["dodge", "ragdoll", "jump", "attack", "fly", "fly_down", "sprint", "meditate", "cast", "cycle_robe", "cycle_emote"]
var ui_blocked_actions := {}
var _ui_was_open := false
var meditate_weight := 0.0
var flight: Node3D
var _robe_base := {}
var _robe_id := ""
var emote_id := ""
var emote_clock := 0.0
var emote_duration := 0.0
var fx: Node3D
var wall_normal := Vector3.BACK
var wall_tangent := Vector3.ZERO
var wall_clock := 0.0
var wall_cooldown := 0.0
var wall_mode := "up"
var wall_along_speed := 0.0
var wall_climb_speed := 0.0
var wall_step_clock := 0.0
var wall_collider: Object = null
var wallrun_weight := 0.0
var in_spring := false
var spring_found := false
var spring_pos := Vector3.ZERO
var spring_radius := 0.0
var wade_fx_clock := 0.0
var spring_meditate_clock := 0.0
var spring_ripple_clock := 0.0
var jump_clip_weight := 0.0
var jump_clip_clock := 0.0
var land_clip_clock := 0.0
var land_clip_strength := 0.0
var jump_clip_local := {}
var last_clip_state := ""
const LOOK_YAW_LIMIT := deg_to_rad(70.0)
const LOOK_PITCH_LIMIT := deg_to_rad(35.0)
const LOOK_BEHIND := deg_to_rad(110.0)
const LOOK_NECK_SHARE := 0.4
const LOOK_EPSILON := 0.0001
var _look_point := Vector3.ZERO
var _look_active := false
var _look_weight_speed := 0.0
var _look_weight := 0.0
var _look_yaw := 0.0
var _look_pitch := 0.0

func _ready() -> void:
	add_to_group("player")
	body = model.get_child(0)
	for n in ["pelvis", "thigh_l", "thigh_r", "shin_l", "shin_r", "foot_l", "foot_r", "torso", "head", "arm_l", "arm_r", "fore_l", "fore_r", "hand_l", "hand_r", "backpack", "scarf"]:
		var node := body.find_child(n, true, false) as Node3D
		if node:
			parts[n] = node
	for pair in [["shin_l", "thigh_l"], ["shin_r", "thigh_r"], ["foot_l", "shin_l"], ["foot_r", "shin_r"], ["fore_l", "arm_l"], ["fore_r", "arm_r"], ["hand_l", "fore_l"], ["hand_r", "fore_r"], ["arm_l", "torso"], ["arm_r", "torso"], ["head", "torso"], ["backpack", "torso"], ["scarf", "torso"], ["torso", "pelvis"], ["thigh_l", "pelvis"], ["thigh_r", "pelvis"]]:
		if parts.has(pair[0]) and parts.has(pair[1]):
			parts[pair[0]].reparent(parts[pair[1]], true)
	for n in parts:
		rests[n] = parts[n].transform
		previous_pose[n] = parts[n].quaternion
		offsets[n] = Quaternion.IDENTITY
		position_offsets[n] = Vector3.ZERO
	for side in ["l", "r"]:
		if not parts.has("foot_" + side):
			continue
		var foot_rest_tf: Transform3D = rests["foot_" + side]
		foot_rest[side] = foot_rest_tf.basis
		soles[side] = _sole_points(parts["foot_" + side])
	for side in ["l", "r"]:
		feet[side] = {"planted": false, "point": Vector3.ZERO, "normal": Vector3.UP, "start": Vector3.ZERO, "was_stance": false}
	for side in ["l", "r"]:
		var palm := Node3D.new()
		palm.name = "PalmGrip"
		parts["hand_" + side].add_child(palm)
		# Centre of glove palm, below wrist; +Y runs from little to index finger
		# along the closed grip. Weapons author their handle along this axis.
		palm.position = Vector3(0.0, -0.035, -0.008)
		palm.rotation.z = PI * 0.5 if side == "r" else -PI * 0.5
		palms[side] = palm
	_dress_graphics(model, PLAYER_MATERIALS)
	_dress(body)
	_load_robe()
	steps = Pool.new(func():
		var a := AudioStreamPlayer3D.new()
		a.unit_size = 4.0
		return a, 4)
	add_child(steps)
	fx = CharacterFx.new()
	fx.name = "CharacterFX"
	add_child(fx)
	flight = SwordFlight.new()
	flight.name = "SwordFlight"
	add_child(flight)
	if flight and is_instance_valid(flight):
		_dress_graphics(flight.get("blade"), BLADE_MATERIALS)
	var seal := preload("res://scripts/character/seal.gd").new()
	seal.name = "Seal"
	add_child(seal)
	fall_peak = global_position.y
	var vitals := Game.vitals()
	if vitals != null and vitals.has_signal("died") and not vitals.died.is_connected(_on_died):
		vitals.died.connect(_on_died)

## Shared PBR materials (graphics team), loaded duck-typed at runtime: the branch may
## not have scripts/graphics/materials.gd yet. Returns the changed surface count.
func _dress_graphics(root: Node, overrides: Dictionary = {}) -> int:
	if root == null or not ResourceLoader.exists(MATERIALS_PATH):
		return 0
	if _materials_script == null:
		_materials_script = load(MATERIALS_PATH)
	if _materials_script == null:
		return 0
	return int(_materials_script.dress(root, overrides))

## Story 008: per-weapon attack motion (scripts/weapons/attack_motion.gd, duck-typed).
## Static hooks: pose(player, targets, delta) -> bool, optional foot_offset(player, side)
## -> Vector3 in model-local metres, post_pose(player). The file is optional and is
## loaded once per path; without it every hook is a no-op.
func _attack_motion_can(method: String) -> bool:
	if not _attack_motion_resolved:
		_attack_motion_resolved = true
		_attack_motion_script = null
		_attack_motion_methods = {}
		if attack_motion_path != "" and ResourceLoader.exists(attack_motion_path):
			var res: Variant = load(attack_motion_path)
			if res is Script:
				_attack_motion_script = res as Script
				for m in _attack_motion_script.get_script_method_list():
					_attack_motion_methods[str(m.get("name", ""))] = true
	return _attack_motion_script != null and _attack_motion_methods.has(method)

func _attack_pose(targets: Dictionary, delta: float) -> bool:
	if state != "attack" or not _attack_motion_can("pose"):
		return false
	return bool(_attack_motion_script.call("pose", self, targets, delta))

func _attack_foot_offset(side: String) -> Vector3:
	if state != "attack" or not _attack_motion_can("foot_offset"):
		return Vector3.ZERO
	var offset: Variant = _attack_motion_script.call("foot_offset", self, side)
	return offset if offset is Vector3 else Vector3.ZERO

func _attack_post_pose() -> void:
	if state != "attack" or not _attack_motion_can("post_pose"):
		return
	_attack_motion_script.call("post_pose", self)

func _set_state(next: String) -> void:
	if state == next:
		return
	if state == "emote" and next != "emote":
		emote_id = ""
		emote_clock = 0.0
		emote_duration = 0.0
	state = next
	state_age = 0.0
	changed_state = true
	if next == "land":
		land_clip_strength = 0.0
	if next != "dodge":
		invulnerable = false

func _ui_open() -> bool:
	if not is_inside_tree():
		return false
	var tree := get_tree()
	if not UiScreen.any_open(tree):
		return false
	var vitals := Game.vitals()
	if vitals != null and not vitals.dead:
		# A death screen left visible after a revive/reset (not dead any more) is stale
		# and must not freeze gameplay.
		for screen in tree.get_nodes_in_group("ui_screen"):
			if screen != null and screen.visible and screen.get("respawn_button") == null:
				return true
		return false
	return true

## Marks gameplay actions pressed while a UI screen is open (or still held as it closes)
## as blocked until they are released, so the press that closed the screen cannot leak
## into gameplay.
func _track_ui_block() -> void:
	var open := _ui_open()
	var pressed_now := {}
	for action in GAMEPLAY_ACTIONS:
		if InputMap.has_action(action) and Input.is_action_pressed(action):
			pressed_now[action] = true
	if open:
		for action in pressed_now:
			ui_blocked_actions[action] = true
		_ui_was_open = true
	else:
		if _ui_was_open:
			for action in pressed_now:
				ui_blocked_actions[action] = true
			_ui_was_open = false
		for action in ui_blocked_actions.keys():
			if not pressed_now.has(action):
				ui_blocked_actions.erase(action)
	# Drop input-buffered moves from before/while a screen was open; direct API calls
	# (play_attack, dodge, ...) stay available to code (e.g. map travel, breakthrough).
	if open or ui_blocked_actions.has("jump"):
		jump_buffer = 0.0
	if open or ui_blocked_actions.has("attack"):
		attack_buffer = ""
		attack_buffer_clock = 0.0
	if open or ui_blocked_actions.has("dodge"):
		dodge_buffer = Vector3.ZERO
		dodge_buffer_clock = 0.0

## Shared death/control check: everything that reads player input goes through here.
func is_dead() -> bool:
	var v := Game.vitals()
	return v != null and bool(v.get("dead"))

func action_blocked(action: String) -> bool:
	return is_dead() or _ui_open() or ui_blocked_actions.has(action)

func action_just_pressed(action: String) -> bool:
	if not InputMap.has_action(action) or action_blocked(action):
		return false
	return Input.is_action_just_pressed(action)

func action_pressed(action: String) -> bool:
	if not InputMap.has_action(action) or action_blocked(action):
		return false
	return Input.is_action_pressed(action)

func _clear_action_state() -> void:
	jump_pending = false
	jump_buffer = 0.0
	attack_buffer = ""
	attack_buffer_clock = 0.0
	dodge_buffer = Vector3.ZERO
	dodge_buffer_clock = 0.0
	move_hold = 0.0
	run_weight = 0.0
	stagger = 0.0
	flinch = Vector3.ZERO

func _on_died() -> void:
	if not is_dead():
		return
	_clear_action_state()
	_death_ragdoll = true
	if state == "ragdoll":
		return
	attack_clock = -1.0
	attack_kind = ""
	cast_clock = -1.0
	cast_kind = ""
	dodge_clock = -1.0
	air_dashing = false
	air_dash_clock = 0.0
	meditating = false
	invulnerable = false
	emote_id = ""
	emote_clock = 0.0
	emote_duration = 0.0
	reach_time = -1.0
	set_ragdoll(true)

## Dead body: the ragdoll owns the pose and keeps lying there (no recovery timer, no input).
func _death_step(delta: float) -> void:
	_clear_action_state()
	_death_ragdoll = true
	if state != "ragdoll":
		_on_died()
	time += delta
	state_age += delta
	if state != "ragdoll" or ragdoll == null or not is_instance_valid(ragdoll):
		return
	ragdoll_time += delta
	global_position = ragdoll.bodies["pelvis"].global_position - Vector3.UP * 0.93
	_animate(delta, 0.0)
	ragdoll.drive(delta, parts)

## Death can be undone by any path (respawn, load, vitals.reset or a direct
## `dead = false`) with no signal, so the player polls is_dead() and leaves the
## ragdoll on the first live physics tick.
## is_on_floor() is stale after the ragdoll: probe the ground, snap the feet
## onto it and slide once so floor contact is fresh on this tick. Returns true
## when the player is standing on the ground after the slide.
func _refresh_revive_floor() -> bool:
	var hit := _ray(global_position + Vector3.UP * REVIVE_GROUND_PROBE_UP, global_position - Vector3.UP * REVIVE_GROUND_PROBE_DOWN)
	var grounded := false
	if not hit.is_empty():
		var normal: Vector3 = hit.get("normal", Vector3.UP)
		if normal.dot(up_direction) >= cos(floor_max_angle):
			global_position = Vector3(hit.position) + Vector3.UP * REVIVE_GROUND_SNAP_GAP
			grounded = true
	velocity = Vector3(0.0, -REVIVE_GROUND_SNAP_SPEED, 0.0) if grounded else Vector3.ZERO
	move_and_slide()
	velocity = Vector3.ZERO
	return grounded and is_on_floor()

func _revive_from_death() -> void:
	_death_ragdoll = false
	_clear_action_state()
	attack_clock = -1.0
	attack_kind = ""
	cast_clock = -1.0
	cast_kind = ""
	dodge_clock = -1.0
	air_dashing = false
	air_dash_clock = 0.0
	meditating = false
	invulnerable = false
	emote_id = ""
	emote_clock = 0.0
	emote_duration = 0.0
	reach_time = -1.0
	recovering = false
	recovery_pose.clear()
	if state == "ragdoll" or ragdoll != null:
		if ragdoll != null and is_instance_valid(ragdoll):
			ragdoll.queue_free()
		ragdoll = null
		ragdoll_time = 0.0
		body.visible = true
		$CollisionShape3D.disabled = false
		velocity = Vector3.ZERO
		landing_compression = 0.0
		landing_penalty = 0.0
		land_clip_strength = 0.0
		land_clip_clock = 0.0
		jump_pending = false
		wall_cooldown = 0.0
		var grounded := _refresh_revive_floor()
		fall_peak = global_position.y
		if grounded:
			coyote_clock = COYOTE_TIME
			air_dash_available = true
			_set_state("idle")
		else:
			coyote_clock = 0.0
			_set_state("fall")

func _physics_process(delta: float) -> void:
	if is_dead():
		_death_ragdoll = true
		_death_step(delta)
		return
	if _death_ragdoll:
		_revive_from_death()
	_track_ui_block()
	time += delta
	state_age += delta
	wall_cooldown = maxf(0.0, wall_cooldown - delta)
	if flight and flight.tick(delta):
		_animate(delta, flight.animate_speed)
		return
	if action_just_pressed("ragdoll"):
		set_ragdoll(state != "ragdoll")
	if state == "ragdoll":
		ragdoll_time += delta
		global_position = ragdoll.bodies["pelvis"].global_position - Vector3.UP * 0.93
		_animate(delta, 0.0)
		ragdoll.drive(delta, parts)
		if ragdoll_time > 3.0:
			set_ragdoll(false)
		return
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := Vector3(input.x, 0.0, input.y).rotated(Vector3.UP, camera_rig.get_yaw())
	if action_just_pressed("cycle_robe"):
		cycle_robe()
	if action_just_pressed("cycle_emote"):
		cycle_emote()
	if state == "emote":
		var cancel := input.length() > 0.1 or action_just_pressed("jump") or action_just_pressed("dodge") or action_just_pressed("attack")
		if cancel:
			stop_emote()
		else:
			velocity = Vector3.ZERO
			_emote_ground(delta)
			emote_clock += delta
			if emote_clock >= emote_duration:
				stop_emote()
				_animate(delta, 0.0)
				return
			_animate(delta, 0.0)
			return
	if state == "climb":
		_mantle(delta)
		_animate(delta, 0.0)
		return
	if state == "wallrun":
		_wallrun_step(delta, direction)
		_animate(delta, 4.2)
		return
	if state == "meditate":
		if input.length() > 0.1 or action_just_pressed("jump") or action_just_pressed("dodge"):
			set_meditating(false)
		else:
			velocity = Vector3.ZERO
			_meditate_ground(delta)
			_spring_meditate(delta)
			_animate(delta, 0.0)
			return
	if action_just_pressed("jump"):
		jump_buffer = INPUT_BUFFER
		if state not in ["attack", "dodge", "cast", "climb", "ragdoll", "meditate"] and _can_ground_jump():
			_start_ground_jump(direction)
	if jump_buffer > 0.0 and not jump_pending and state not in ["attack", "dodge", "cast", "climb", "ragdoll", "meditate"] and _can_ground_jump():
		_start_ground_jump(direction)
	jump_buffer = maxf(0.0, jump_buffer - delta)
	if state == "climb":
		return
	_update_buffers(delta)
	if action_just_pressed("dodge"):
		dodge(direction if direction.length_squared() > 0.01 else -model.global_basis.z)
	if state not in ["attack", "dodge", "cast", "climb", "ragdoll", "meditate"]:
		if attack_buffer_clock > 0.0 and is_on_floor():
			var queued_attack := attack_buffer
			attack_buffer = ""
			attack_buffer_clock = 0.0
			play_attack(queued_attack)
		elif dodge_buffer_clock > 0.0 and is_on_floor():
			var queued_dodge := dodge_buffer
			dodge_buffer = Vector3.ZERO
			dodge_buffer_clock = 0.0
			dodge(queued_dodge)
	if state in ["attack", "dodge", "cast"]:
		_combat_step(delta)
		_animate(delta, 0.0)
		return
	move_hold = move_hold + delta if input.length() > 0.95 and not Input.is_action_pressed("sprint") else 0.0
	run_weight = move_toward(run_weight, 1.0 if move_hold > 0.6 else 0.0, delta * 3.0)
	stagger = move_toward(stagger, 0.0, delta)
	landing_penalty = move_toward(landing_penalty, 0.0, delta * 3.0)
	var desired_speed := lerpf(SPEED, RUN_SPEED, run_weight)
	in_spring = _in_spring()
	if in_spring:
		desired_speed *= SPRING_SLOW
	if stagger > 0.0:
		desired_speed *= 0.25
	var penalty := 0.55 if landing_penalty > 0.0 else 1.0
	var target_velocity := Vector3(direction.x, 0.0, direction.z) * desired_speed * penalty
	var response := GROUND_DECEL if target_velocity.length_squared() < 0.01 else GROUND_ACCEL
	if not is_on_floor():
		response = AIR_ACCEL
	velocity.x = move_toward(velocity.x, target_velocity.x, response * delta)
	velocity.z = move_toward(velocity.z, target_velocity.z, response * delta)
	if not is_on_floor():
		velocity.y -= gravity * delta * _air_gravity(delta)
	elif velocity.y < 0.0:
		velocity.y = 0.0
	var old_yaw := model.rotation.y
	if direction.length_squared() > 0.0001:
		model.rotation.y = lerp_angle(old_yaw, atan2(-direction.x, -direction.z), 1.0 - exp(-TURN_RATE * delta))
	turn_rate = wrapf(model.rotation.y - old_yaw, -PI, PI) / delta
	var before := global_position
	var impact_speed := -velocity.y
	var was_floor := is_on_floor()
	move_and_slide()
	var actual := (global_position - before) / delta
	acceleration = acceleration.lerp((actual - last_velocity) / delta, 1.0 - exp(-8.0 * delta))
	last_velocity = actual
	var speed := Vector2(actual.x, actual.z).length()
	if is_on_floor():
		coyote_clock = COYOTE_TIME
		air_dash_available = true
		if not was_floor and impact_speed > 2.0:
			landing_compression = clampf(impact_speed / 22.0, 0.04, 0.34)
			landing_penalty = 0.55 if impact_speed > 8.5 else 0.0
			_set_state("land")
			land_clip_strength = smoothstep(LAND_CLIP_MIN_SPEED, LAND_CLIP_FULL_SPEED, impact_speed)
		fall_peak = global_position.y
		if state != "land" or state_age > 0.26:
			_set_state("idle" if speed < 0.1 else ("run" if speed > SPEED + 0.5 else "walk"))
		_try_start_wallrun(direction, input)
	else:
		coyote_clock = maxf(0.0, coyote_clock - delta)
		fall_peak = maxf(fall_peak, global_position.y)
		_set_state("jump" if velocity.y > 0.0 else "fall")
		if fall_peak - global_position.y > 4.0:
			set_ragdoll(true)
		_try_start_wallrun(direction, input)
	in_spring = _in_spring()
	if in_spring and is_on_floor() and speed > 0.25:
		wade_fx_clock += delta
		if wade_fx_clock >= 0.26:
			wade_fx_clock = 0.0
			_wade_fx(speed)
	else:
		wade_fx_clock = 0.0
	if state == "wallrun":
		_animate(delta, 4.2)
		return
	_animate(delta, speed)

func _update_buffers(delta: float) -> void:
	if attack_buffer_clock > 0.0:
		attack_buffer_clock -= delta
		if attack_buffer_clock <= 0.0:
			attack_buffer = ""
	if dodge_buffer_clock > 0.0:
		dodge_buffer_clock -= delta
		if dodge_buffer_clock <= 0.0:
			dodge_buffer = Vector3.ZERO

func _can_ground_jump() -> bool:
	return (is_on_floor() or coyote_clock > 0.0) and not jump_pending

func _start_ground_jump(direction: Vector3) -> void:
	if _try_mantle(direction if direction.length() > 0.1 else -model.global_basis.z):
		jump_buffer = 0.0
		return
	jump_pending = false
	coyote_clock = 0.0
	jump_buffer = 0.0
	velocity.y = 3.1
	Game.sfx("jump", global_position)
	_set_state("jump")

func _air_gravity(_delta: float) -> float:
	return 0.42 if absf(velocity.y) < 0.4 else 1.0

## Wall-run (qinggong): only ruin walls and pillars, never enemies or the map boundary.
func _wallrun_allowed(collider: Object) -> bool:
	if collider == null or not (collider is StaticBody3D):
		return false
	var node := collider as Node
	var depth := 0
	var cur: Node = node
	while cur != null and depth < 4:
		if cur.is_in_group("enemy"):
			return false
		cur = cur.get_parent()
		depth += 1
	var world := get_parent()
	if world != null:
		var bounds := world.get_node_or_null("Boundaries")
		if bounds != null and (node == bounds or bounds.is_ancestor_of(node)):
			return false
		var ruins := world.get_node_or_null("Ruins")
		if ruins != null and (node == ruins or ruins.is_ancestor_of(node)):
			return true
	if String(node.name).begins_with("Ruin"):
		return true
	return false

func _try_start_wallrun(direction: Vector3, input: Vector2) -> void:
	if state not in ["jump", "fall", "walk", "run", "land"] or wall_cooldown > 0.0:
		return
	if input.length() < 0.5:
		return
	if is_on_floor() and not Input.is_action_pressed("sprint"):
		return
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length_squared() < 0.01:
		return
	flat = flat.normalized()
	for i in get_slide_collision_count():
		var col := get_slide_collision(i)
		var n: Vector3 = col.get_normal()
		if absf(n.y) > 0.35:
			continue
		if flat.dot(-n) < 0.18:
			continue
		if not _wallrun_allowed(col.get_collider()):
			continue
		_begin_wallrun(n.normalized(), flat, col.get_collider())
		return

func _begin_wallrun(normal: Vector3, flat_dir: Vector3, collider: Object) -> void:
	wall_normal = normal
	wall_collider = collider
	wall_clock = 0.0
	wall_step_clock = 0.0
	var t := flat_dir - normal * flat_dir.dot(normal)
	t.y = 0.0
	if t.length_squared() < 0.01:
		t = normal.cross(Vector3.UP)
		if t.length_squared() < 0.01:
			t = Vector3.FORWARD
	t = t.normalized()
	if t.dot(flat_dir) < 0.0:
		t = -t
	wall_tangent = t
	var into := clampf(flat_dir.dot(-normal), 0.0, 1.0)
	var tang := absf(flat_dir.dot(t))
	wall_mode = "up" if into > 0.5 and into >= tang * 0.8 else "along"
	var head_on := clampf((into - 0.2) / 0.8, 0.0, 1.0)
	wall_climb_speed = lerpf(0.9, WALLRUN_CLIMB, head_on)
	if wall_mode == "along":
		wall_along_speed = maxf(tang * RUN_SPEED, 3.0)
	else:
		wall_along_speed = minf(tang * RUN_SPEED, 0.6)
	jump_pending = false
	jump_buffer = 0.0
	air_dashing = false
	if wall_mode == "along":
		model.rotation.y = atan2(-t.x, -t.z)
	else:
		model.rotation.y = atan2(normal.x, normal.z)
	velocity = -normal * 0.6 + t * wall_along_speed + Vector3.UP * wall_climb_speed
	_set_state("wallrun")
	if fx:
		fx.dust_puff(global_position + Vector3.UP * 0.35 - normal * 0.05, normal)

func _wallrun_step(delta: float, direction: Vector3) -> void:
	wall_clock += delta
	wall_step_clock += delta
	if action_just_pressed("jump"):
		_kick_off_wall()
		return
	if wall_clock >= WALLRUN_TIME or direction.length() < 0.25:
		_end_wallrun()
		return
	var normal := wall_normal
	var desired := Vector3(direction.x, 0.0, direction.z)
	if desired.length_squared() > 0.01:
		var proj := desired - normal * desired.dot(normal)
		proj.y = 0.0
		if proj.length_squared() > 0.02:
			var steer := proj.normalized()
			if steer.dot(wall_tangent) > 0.15:
				wall_tangent = wall_tangent.lerp(steer, 1.0 - exp(-6.0 * delta)).normalized()
	var climb := wall_climb_speed * clampf(1.0 - wall_clock / (WALLRUN_TIME * 1.08), 0.35, 1.0)
	velocity.x = wall_tangent.x * wall_along_speed - normal.x * 1.4
	velocity.z = wall_tangent.z * wall_along_speed - normal.z * 1.4
	velocity.y = climb
	if wall_clock > 0.1 and _try_wall_mantle():
		return
	var before := global_position
	move_and_slide()
	var touched := false
	for i in get_slide_collision_count():
		var col := get_slide_collision(i)
		var cn: Vector3 = col.get_normal()
		if absf(cn.y) > 0.35 or not _wallrun_allowed(col.get_collider()):
			continue
		if wall_normal.dot(cn) > 0.0:
			wall_normal = wall_normal.lerp(cn.normalized(), 1.0 - exp(-12.0 * delta)).normalized()
		else:
			wall_normal = cn.normalized()
		var flat_t := wall_tangent - wall_normal * wall_tangent.dot(wall_normal)
		flat_t.y = 0.0
		if flat_t.length_squared() > 0.01:
			wall_tangent = flat_t.normalized()
		wall_collider = col.get_collider()
		touched = true
		break
	if is_on_floor() and state_age > 0.15:
		_end_wallrun("land")
		return
	if not touched and wall_clock > 0.08:
		var probe := _ray(global_position + Vector3.UP * 0.6, global_position + Vector3.UP * 0.6 - wall_normal * 0.75)
		if probe.is_empty() or not _wallrun_allowed(probe.collider):
			_end_wallrun()
			return
		wall_normal = (probe.normal as Vector3).normalized()
		wall_collider = probe.collider
	if wall_clock > 0.1 and _try_wall_mantle():
		return
	if not touched and global_position.distance_to(before) < 0.001 and wall_clock > 0.2:
		_end_wallrun()
		return
	if wall_step_clock >= 0.16:
		wall_step_clock -= 0.16
		var side := "l" if int(wall_clock / 0.16) % 2 == 0 else "r"
		var foot: Vector3 = parts["foot_" + side].global_position
		if fx:
			fx.dust_puff(foot - wall_normal * 0.03, wall_normal)
		_footstep(4.0)

## Near the top of the wall, reuse the real mantle (hand-over-ledge) instead of flying off.
func _try_wall_mantle() -> bool:
	var p := global_position - wall_normal * 0.42
	var hit := _ray(p + Vector3.UP * 1.65, p - Vector3.UP * 0.45)
	if hit.is_empty() or float(hit.normal.y) < 0.75 or not _wallrun_allowed(hit.collider):
		return false
	var top: Vector3 = hit.position
	var height := top.y - global_position.y
	if height > 1.15 or height < -0.3:
		return false
	if height < 0.36:
		wall_cooldown = WALLRUN_COOLDOWN
		velocity = -wall_normal * 1.8 + wall_tangent * wall_along_speed * 0.4 + Vector3.UP * 1.2
		_set_state("jump")
		return true
	if _try_mantle(-wall_normal):
		return true
	return false

func _kick_off_wall() -> void:
	wall_cooldown = WALLRUN_COOLDOWN
	jump_buffer = 0.0
	air_dash_available = true
	velocity = wall_normal * WALLRUN_KICK_OUT + wall_tangent * clampf(wall_along_speed * 0.4, 0.0, 2.4) + Vector3.UP * WALLRUN_KICK_UP
	Game.sfx("jump", global_position)
	if fx:
		fx.dust_puff(global_position + Vector3.UP * 0.6 - wall_normal * 0.05, wall_normal)
	_set_state("jump")

func _end_wallrun(next_state: String = "fall") -> void:
	wall_cooldown = WALLRUN_COOLDOWN
	if next_state == "land":
		velocity = Vector3(wall_tangent.x, 0.0, wall_tangent.z) * wall_along_speed * 0.4
		fall_peak = global_position.y
		_set_state("land")
		return
	velocity.x = wall_tangent.x * wall_along_speed * 0.55
	velocity.z = wall_tangent.z * wall_along_speed * 0.55
	velocity.y = minf(velocity.y, 1.2)
	_set_state("jump" if velocity.y > 0.0 else "fall")

# ---- spirit spring (read-only from Scenery): wading, splashes, faster qi while meditating

func _refresh_spring() -> bool:
	var world := get_parent()
	if world == null:
		return false
	var sc := world.get_node_or_null("Scenery")
	if sc == null:
		spring_found = false
		return false
	var pos: Variant = sc.get("spring_position")
	var sp := sc.get_node_or_null("Spring")
	if pos is Vector3 and (pos as Vector3) != Vector3.ZERO:
		spring_pos = pos
	elif sp != null and sp is Node3D:
		spring_pos = (sp as Node3D).global_position
	else:
		spring_found = false
		return false
	var script: Script = sc.get_script()
	if script != null:
		var consts: Dictionary = script.get_script_constant_map()
		spring_radius = float(consts.get("SPRING_RADIUS", 2.4))
	if spring_radius <= 0.0:
		spring_radius = 2.4
	spring_found = true
	return true

func _in_spring() -> bool:
	if not spring_found and not _refresh_spring():
		return false
	var dx := global_position.x - spring_pos.x
	var dz := global_position.z - spring_pos.z
	if dx * dx + dz * dz > spring_radius * spring_radius:
		return false
	return global_position.y <= spring_pos.y + 0.55 and global_position.y >= spring_pos.y - 1.3

func water_surface() -> Vector3:
	return Vector3(global_position.x, spring_pos.y, global_position.z)

func _wade_fx(speed: float) -> void:
	if fx == null:
		return
	var at := water_surface()
	fx.ripple(at)
	if speed > 1.6:
		fx.splash(at, Vector3.UP)

## Bonus qi restoration while meditating in the spirit spring. Uses whatever qi API the
## vitals node exposes; returns false when the node has none (the current branch).
func _restore_qi(amount: float, node: Object = null) -> bool:
	var v: Object = node if node != null else Game.vitals()
	if v == null or amount <= 0.0:
		return false
	for method in ["restore_qi", "add_qi", "gain_qi", "recharge_qi", "refill_qi"]:
		if v.has_method(method):
			v.call(method, amount)
			return true
	var q: Variant = v.get("qi")
	var mq: Variant = v.get("max_qi")
	if (q is float or q is int) and (mq is float or mq is int):
		var cap := float(mq)
		var cur := float(q)
		var next := minf(cap, cur + amount)
		if next != cur:
			v.set("qi", next)
			if v.has_signal("qi_changed"):
				v.emit_signal("qi_changed", next, cap)
		return true
	return false

func _spring_meditate(delta: float) -> void:
	if not _in_spring():
		return
	spring_meditate_clock += delta
	spring_ripple_clock += delta
	_restore_qi(SPRING_QI_PER_SEC * delta)
	if fx and spring_ripple_clock >= 0.5:
		spring_ripple_clock = 0.0
		var at := water_surface()
		fx.ripple(at)
		fx.splash(at, Vector3.UP)

func _spend_qi(amount: float) -> void:
	var v := Game.vitals()
	if v != null and v.has_method("spend_qi"):
		v.call("spend_qi", amount)

func _meditate_ground(delta: float) -> void:
	if is_on_floor():
		coyote_clock = COYOTE_TIME
		fall_peak = global_position.y
	else:
		velocity.y -= gravity * delta
		move_and_slide()

func _emote_ground(delta: float) -> void:
	if is_on_floor():
		coyote_clock = COYOTE_TIME
		fall_peak = global_position.y
	else:
		velocity.y -= gravity * delta
		move_and_slide()

func _ray(from: Vector3, to: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to, 1, [get_rid()])
	return get_world_3d().direct_space_state.intersect_ray(query)

func _ground(point: Vector3) -> Dictionary:
	return _ray(point + Vector3.UP * 0.65, point - Vector3.UP * 0.85)

func _animate(delta: float, speed: float) -> void:
	if parts.size() < 17:
		return
	walk = move_toward(walk, clampf(speed / SPEED, 0.0, 1.0), delta * 5.0)
	var run_blend := clampf((speed - SPEED) / (RUN_SPEED - SPEED), 0.0, 1.0)
	meditate_weight = move_toward(meditate_weight, 1.0 if state == "meditate" else 0.0, delta * 6.0)
	wallrun_weight = move_toward(wallrun_weight, 1.0 if state == "wallrun" else 0.0, delta * 9.0)
	# Distance drives the clock; cadence increases with speed, stride grows for running.
	var cycle_distance := lerpf(1.0, 5.6, run_blend)
	if state == "wallrun":
		run_blend = 0.0
		cycle_distance = 2.1
	phase = fmod(phase + speed * delta / cycle_distance * TAU, TAU)
	var s := sin(phase)
	landing_compression = move_toward(landing_compression, 0.0, delta * 1.6)
	var crouch := 0.0
	if state == "climb":
		crouch = 0.13 * sin(clampf(state_age / 0.24, 0.0, 1.0) * PI) * (1.0 - smoothstep(0.55, 0.95, state_age))
	if reach_time >= 0.0:
		var reach_u := reach_time / reach_duration
		var reach_weight := smoothstep(0.0, 0.38, reach_u) * (1.0 - smoothstep(0.7, 1.0, reach_u))
		crouch = maxf(crouch, clampf(global_position.y + 1.12 - reach_point.y, 0.0, 0.86) * reach_weight)
	# Story tiptoe fix: idle/walk raise the hip so the leg is nearly straight and
	# the flat sole rests on the ground by itself (the foot is never rotated to
	# the ground). The raise fades out with run_blend and is disabled in the air,
	# on landing, wallrun and climb, so run/land/air keep the original hip math.
	var gait_raise := ((1.0 - walk) * STAND_RAISE + absf(s) * MID_STANCE_RISE * walk) * (1.0 - run_blend)
	var gait_bob := -absf(s) * 0.018 * walk * run_blend
	if state == "land" or state == "jump" or state == "fall" or state == "wallrun" or state == "climb":
		gait_raise = 0.0
		gait_bob = -absf(s) * 0.018 * walk
	body.position.y = -0.035 + gait_raise + gait_bob - landing_compression - crouch
	body.rotation.x = 0.0
	body.rotation.z = 0.0
	if wallrun_weight > 0.001:
		# Roll and pitch toward the wall while the feet drive up it.
		var local_normal := model.global_basis.inverse() * wall_normal
		body.rotation.z = -local_normal.x * 0.32 * wallrun_weight
		body.rotation.x = local_normal.z * 0.16 * wallrun_weight
	if meditate_weight > 0.001:
		body.position.y -= float(MoveKit.meditate_pose(time).get("drop", 0.0)) * meditate_weight
	if state == "climb":
		# Keep the shoulders within reach of the lip while the capsule lifts over it.
		var hang_drop := minf(0.0, ledge.y + 0.29 - (global_position.y + 1.44))
		body.position.y += hang_drop * (1.0 - smoothstep(0.68, 1.06, state_age))
	var local_accel := model.global_basis.inverse() * acceleration
	var lean := clampf(local_accel.z * 0.006, -0.16, 0.16) - walk * lerpf(0.0, RUN_LEAN, run_blend)
	motion_lean = motion_lean.lerp(Vector3(lean, 0, clampf(-turn_rate * speed * 0.008, -0.22, 0.22)), 1.0 - exp(-8.0 * delta))
	lean = motion_lean.x
	var pull_twist := sin(state_age * 5.0) * 0.18 if state == "climb" else 0.0
	chain.x = lerpf(chain.x, clampf(-turn_rate * 0.05 + pull_twist, -0.3, 0.3), 1.0 - exp(-16.0 * delta))
	chain.y = lerpf(chain.y, chain.x, 1.0 - exp(-9.0 * delta))
	chain.z = lerpf(chain.z, chain.y, 1.0 - exp(-5.0 * delta))
	body.position.z = 0.0
	if reach_time >= 0.0 and reach_point.y < global_position.y + 0.4:
		var u := reach_time / reach_duration
		var weight := smoothstep(0, 0.38, u) * (1.0 - smoothstep(0.7, 1.0, u))
		lean -= 0.95 * weight
		body.position.z = -0.12 * weight
	var targets := {}
	for n in parts:
		targets[n] = Vector3.ZERO
	var pelvis_yaw := s * 0.09 * walk
	var torso_yaw := -s * 0.17 * walk
	if run_blend > 0.0:
		pelvis_yaw = lerpf(pelvis_yaw, -0.12 * s, run_blend)
		torso_yaw = lerpf(torso_yaw, 0.18 * s, run_blend)
	targets.pelvis = Vector3(0, pelvis_yaw + chain.x, 0)
	targets.torso = Vector3(lean, torso_yaw + chain.y - chain.x, motion_lean.z)
	targets.head = _spring("head", Vector3(-lean * lerpf(0.6, 1.0, run_blend), -(pelvis_yaw + torso_yaw) * lerpf(0.5, 1.0, run_blend) - chain.z * 0.5, 0), delta, 55.0)
	targets.arm_l = _spring("arm_l", Vector3(-s * 0.65 * walk, chain.z - chain.y, -0.09), delta, 100.0)
	targets.arm_r = _spring("arm_r", Vector3(s * 0.65 * walk, chain.z - chain.y, 0.09), delta, 100.0)
	targets.fore_l = Vector3(0.15 + run_blend * 0.65 + maxf(0, s) * walk * 0.25, 0, 0)
	targets.fore_r = Vector3(0.15 + run_blend * 0.65 + maxf(0, -s) * walk * 0.25, 0, 0)
	targets.backpack = _spring("backpack", Vector3(-lean * 0.7 + cos(phase * 2) * walk * 0.035, -chain.z * 0.6, -chain.x * 0.2), delta, 45.0)
	targets.scarf = Vector3.ZERO
	if state == "ragdoll":
		# Positive thigh swings the leg forward; negative shin bends the knee the human way.
		targets.thigh_l = Vector3(0.30, 0, -0.08)
		targets.shin_l = Vector3(-0.65, 0, 0)
		targets.foot_l = Vector3(0.20, 0, 0)
		targets.thigh_r = Vector3(0.12, 0, 0.08)
		targets.shin_r = Vector3(-0.50, 0, 0)
		targets.foot_r = Vector3(0.20, 0, 0)
		targets.arm_l.x = -0.7
		targets.arm_r.x = -0.7
	_update_jump_clips(delta)
	if wallrun_weight > 0.001:
		var w := wallrun_weight
		targets.torso += Vector3(-0.24, s * 0.10, 0.0) * w
		targets.head += Vector3(-0.16, -s * 0.06, 0.0) * w
		targets.pelvis += Vector3(0.0, -s * 0.08, 0.0) * w
		targets.arm_l += Vector3(-0.85 + s * 0.32, 0.0, -0.62) * w
		targets.arm_r += Vector3(-0.85 - s * 0.32, 0.0, 0.62) * w
		targets.fore_l += Vector3(0.75 - s * 0.25, 0.0, 0.0) * w
		targets.fore_r += Vector3(0.75 + s * 0.25, 0.0, 0.0) * w
		targets.thigh_l += Vector3(0.22 + s * 0.60, 0.0, -0.16) * w
		targets.thigh_r += Vector3(0.22 - s * 0.60, 0.0, 0.16) * w
		targets.shin_l += Vector3(-0.55 - s * 0.45, 0.0, 0.0) * w
		targets.shin_r += Vector3(-0.55 + s * 0.45, 0.0, 0.0) * w
		targets.foot_l += Vector3(0.28 + s * 0.12, 0.0, 0.0) * w
		targets.foot_r += Vector3(0.28 - s * 0.12, 0.0, 0.0) * w
		targets.backpack += Vector3(0.12, 0.0, 0.0) * w
	if state == "climb":
		# Readable hand-over-ledge arc: pull up, lead knee onto the lip, swing over, settle.
		var climb_out := 1.0 - smoothstep(0.90, 1.08, state_age)
		var pull := sin(clampf(state_age / 1.06, 0.0, 1.0) * PI)
		targets.pelvis.y += sin(state_age * 4.4) * 0.07 * climb_out
		targets.torso.x = -0.32 * pull
		targets.torso.y += sin(state_age * 4.4) * 0.06 * climb_out
		targets.head.x = 0.12 * pull
		var lead := smoothstep(0.46, 0.80, state_age) * climb_out
		targets.thigh_l.x = 0.25 * climb_out
		targets.shin_l.x = -0.55 * climb_out
		targets.foot_l.x = -0.20 * climb_out
		targets.thigh_r.x = lerpf(-0.10 * climb_out, 1.05, lead)
		targets.shin_r.x = lerpf(-0.35 * climb_out, -1.45, lead)
		targets.foot_r.x = lerpf(-0.25 * climb_out, 0.25, lead)
		targets.arm_l.x += -0.20 * pull
		targets.arm_r.x += -0.20 * pull
	if meditate_weight > 0.001:
		MoveKit.blend(targets, MoveKit.meditate_pose(time).get("pose", {}), meditate_weight)
	if state == "emote" and emote_duration > 0.0:
		var emote_pose: Dictionary = Emotes.pose(emote_id, emote_clock)
		var emote_weight := smoothstep(0.0, 0.22, emote_clock) * (1.0 - smoothstep(emote_duration - 0.28, emote_duration, emote_clock))
		MoveKit.blend(targets, emote_pose.get("pose", {}), emote_weight)
		body.position.y -= float(emote_pose.get("drop", 0.0)) * emote_weight
	_combat_pose(targets, delta)
	if flight and flight.active:
		flight.pose(targets, delta)
	_update_look(targets, delta)
	for n in parts:
		var p: Node3D = parts[n]
		var rest: Transform3D = rests[n]
		var rest_q := rest.basis.get_rotation_quaternion()
		var local_q := Quaternion.from_euler(targets[n])
		if jump_clip_weight > 0.001 and jump_clip_local.has(n):
			local_q = local_q.slerp(jump_clip_local[n], jump_clip_weight)
		var goal := rest_q * local_q
		if changed_state:
			offsets[n] = goal.inverse() * previous_pose[n]
		if recovery_pose.has(n):
			var parent_pose: Transform3D = recovery_pose.get(str(p.get_parent().name), p.get_parent().global_transform)
			var physical_local: Transform3D = parent_pose.affine_inverse() * recovery_pose[n]
			offsets[n] = goal.inverse() * physical_local.basis.get_rotation_quaternion()
			position_offsets[n] = physical_local.origin - rest.origin
		var decay := 1.0 - exp(-(7.0 if recovering else 18.0) * delta)
		var offset: Quaternion = offsets[n]
		offset = offset.slerp(Quaternion.IDENTITY, decay)
		offsets[n] = offset
		position_offsets[n] = (position_offsets[n] as Vector3).lerp(Vector3.ZERO, decay)
		p.transform = Transform3D(Basis(goal * offset), rest.origin + position_offsets[n])
	recovery_pose.clear()
	if recovering and state_age > 0.65:
		recovering = false
	changed_state = false
	if is_on_floor() and state not in ["climb", "ragdoll", "meditate", "emote", "fly", "plunge", "wallrun"]:
		if run_blend > 0.05:
			_run_pose(speed, run_blend)
		else:
			_feet(delta, speed, cycle_distance)
	else:
		for side in feet:
			feet[side].planted = false
			feet[side].was_stance = false
	_attack_post_pose()
	if state == "climb":
		# Both hands plant on the lip, the right hand pushes off first as the body
		# swings across, then the left follows; the IK stays on the real ledge.
		var grips := {}
		for side in ["l", "r"]:
			var sign_side := -1.0 if side == "l" else 1.0
			var grip := ledge + model.global_basis.x * sign_side * 0.19
			var release: float = smoothstep(0.62, 0.78, state_age) if side == "r" else smoothstep(0.74, 0.90, state_age)
			grips[side] = grip.lerp(parts["hand_" + side].global_position, release)
		for side in ["l", "r"]:
			_arm_ik(side, grips[side])
	_reach(delta)
	_hold_weapon(delta)
	for n in parts:
		previous_pose[n] = parts[n].quaternion
	if flight and flight.active:
		flight.fit_blade()

func _update_jump_clips(delta: float) -> void:
	var in_air := state == "jump" or state == "fall"
	var landing := state == "land"
	var was_air := last_clip_state == "jump" or last_clip_state == "fall"
	if in_air and not was_air:
		jump_clip_clock = 0.0
	if landing and last_clip_state != "land":
		land_clip_clock = 0.0
	last_clip_state = state
	jump_clip_clock += delta
	land_clip_clock += delta
	var target_weight := 1.0 if (in_air or landing) else 0.0
	var fade := CLIP_FADE_IN
	if target_weight < jump_clip_weight:
		fade = CLIP_FADE_OUT if state in ["idle", "walk", "run"] else CLIP_FADE_FAST
	jump_clip_weight = move_toward(jump_clip_weight, target_weight, fade * delta)
	if jump_clip_weight <= 0.001:
		jump_clip_weight = 0.0
		jump_clip_local.clear()
		return
	var local := {}
	if in_air:
		var start_len := JumpClips.length("Jump_Start")
		var start_t := clampf(jump_clip_clock * (start_len / CLIP_TAKEOFF_TIME), 0.0, start_len)
		var start_quats := _clip_quats(JumpClips.sample("Jump_Start", start_t))
		var takeoff_w := smoothstep(0.0, 0.8, velocity.y)
		if takeoff_w >= 0.999:
			local = start_quats
		else:
			var loop_len := JumpClips.length("Jump_Loop")
			var loop_t := fposmod(jump_clip_clock * CLIP_LOOP_RATE, maxf(0.0001, loop_len))
			var loop_quats := _clip_quats(JumpClips.sample("Jump_Loop", loop_t))
			if takeoff_w <= 0.001:
				local = loop_quats
			else:
				var blend_w := 1.0 - takeoff_w
				for n in start_quats:
					local[n] = (start_quats[n] as Quaternion).slerp(loop_quats.get(n, start_quats[n]), blend_w)
	else:
		var land_len := JumpClips.length("Jump_Land")
		var land_t := clampf(land_clip_clock * (land_len / CLIP_LAND_TIME), 0.0, land_len)
		var land_quats := _clip_quats(JumpClips.sample("Jump_Land", land_t))
		if land_clip_strength >= 0.999:
			local = land_quats
		else:
			for n in land_quats:
				local[n] = Quaternion.IDENTITY.slerp(land_quats[n], land_clip_strength)
	jump_clip_local = local

func _clip_quats(pose: Dictionary) -> Dictionary:
	var out := {}
	for n in pose:
		out[n] = Quaternion.from_euler(pose[n])
	return out

func _spring(key: String, target: Vector3, delta: float, stiffness: float) -> Vector3:
	var value: Vector3 = springs.get(key, target)
	var v: Vector3 = spring_velocities.get(key, Vector3.ZERO)
	# Substeps keep the damped spring stable across low frame rates.
	var count := maxi(1, ceili(delta / 0.008))
	var dt := delta / count
	for i in count:
		v += ((target - value) * stiffness - v * sqrt(stiffness) * 1.6) * dt
		value += v * dt
	springs[key] = value
	spring_velocities[key] = v
	return value

## Sole contact points of a boot: the min-Y face corners of every mesh under the
## foot node, kept in mesh space so each follows its mesh node in world space.
func _sole_points(foot: Node3D) -> Array:
	var points: Array = []
	var meshes: Array = []
	if foot is MeshInstance3D and (foot as MeshInstance3D).mesh != null:
		meshes.append(foot)
	meshes.append_array(foot.find_children("*", "MeshInstance3D", true, false))
	for m in meshes:
		var mesh: Mesh = (m as MeshInstance3D).mesh
		if mesh == null:
			continue
		var node := m as MeshInstance3D
		var aabb: AABB = mesh.get_aabb()
		var lo: Vector3 = aabb.position
		var hi: Vector3 = aabb.end
		for corner in [Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z),
				Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z)]:
			points.append({"node": node, "corner": corner})
	return points

## How far the lowest sole point of this foot is under the ground, in metres;
## negative when the whole sole is above the ground.
func _sole_sink(side: String) -> float:
	var worst := -INF
	for point in soles[side]:
		var p: Vector3 = (point["node"] as MeshInstance3D).global_transform * (point["corner"] as Vector3)
		var hit := _ray(p + Vector3.UP * 0.45, p - Vector3.UP * 0.45)
		if hit.is_empty():
			continue
		worst = maxf(worst, (hit.position as Vector3).y - p.y)
	return worst

## After the leg IK has placed the boot, lift the ankle (never rotate the foot)
## until the sole stays above the ground. Story 001: the foot keeps its rest
## local rotation with the shin; the ground only moves the ankle up.
func _ankle_clear(thigh: Node3D, shin: Node3D, boot: Node3D, ankle: Vector3, side: String, forward: Vector3) -> Vector3:
	var target := ankle
	for i in SOLE_LIFT_TRIES:
		var sink := _sole_sink(side)
		if sink <= SOLE_SINK:
			break
		target += Vector3.UP * (sink - SOLE_SINK)
		IK.solve(thigh, shin, boot, target, forward)
	return target

## Lift a swinging boot so its sole clears the ground (story 001, AC-2). The
## lift swings the whole leg at the hip: the knee angle and the foot's rest
## angle inside the shin stay exactly as the gait set them, so the run keeps
## its straight trailing leg at toe-off (story 001b). A foot that still will
## not clear after the hip swings falls back to the ankle IK lift.
func _lift_swing(thigh: Node3D, shin: Node3D, foot: Node3D, side: String, forward: Vector3) -> void:
	var pelvis := thigh.get_parent() as Node3D
	for i in SOLE_LIFT_TRIES:
		var sink := _sole_sink(side)
		if sink <= SOLE_SINK:
			return
		var p: Vector3 = (pelvis.global_transform.affine_inverse() * foot.global_position) - thigh.position
		var denom: float = p.z if absf(p.z) > 0.08 else (0.08 if p.z >= 0.0 else -0.08)
		var dphi: float = clampf(-(sink - SOLE_SINK) / denom, -0.15, 0.15)
		thigh.basis = Basis(Vector3.RIGHT, dphi) * thigh.basis
	var last_sink := _sole_sink(side)
	if last_sink > SOLE_SINK:
		_ankle_clear(thigh, shin, foot, foot.global_position + Vector3.UP * (last_sink - SOLE_SINK), side, forward)

func _feet(_delta: float, speed: float, cycle_distance: float) -> void:
	if previous_ground_speed < 0.1 and speed >= 0.1:
		phase = 0.0
		for side in feet:
			feet[side].planted = false
	previous_ground_speed = speed
	idle_settle = idle_settle + _delta if speed < 0.1 else 0.0
	var forward := -model.global_basis.z
	var targets := {}
	for side in ["l", "r"]:
		var foot: Node3D = parts["foot_" + side]
		var f: Dictionary = feet[side]
		var fraction := fposmod(phase / TAU + (0.5 if side == "r" else 0.0), 1.0)
		var stance_fraction := lerpf(0.52, 0.34, clampf((speed - SPEED) / (RUN_SPEED - SPEED), 0, 1))
		var stance := fraction < stance_fraction or speed < 0.1
		var lateral := -0.11 if side == "l" else 0.11
		var neutral := global_position + model.global_basis.x * lateral
		# A half-cycle covers one step. Shorten at low speeds and at walls.
		var stride := cycle_distance * stance_fraction * 0.5 * clampf(speed / SPEED, 0.0, 1.0)
		var desired := neutral + forward * stride
		if stance and not f.planted and speed >= 0.1:
			desired = neutral + forward * stride * (1.0 - 2.0 * fraction / stance_fraction)
		var hit := _ground(desired)
		var normal: Vector3 = hit.get("normal", Vector3.UP)
		var contact: Vector3 = hit.get("position", desired)
		var ankle := contact + normal * RUN_ANKLE
		if stance:
			if not f.planted:
				if speed < 0.1:
					# Plant at the actual boot location on idle.
					var idle_hit := _ground(foot.global_position - Vector3.UP * RUN_ANKLE)
					ankle = idle_hit.get("position", neutral) + Vector3.UP * RUN_ANKLE
					f.point = ankle
					f.normal = normal
					f.planted = true
					_footstep(speed)
				else:
					# Plant at the forward contact on touchdown; the boot settles
					# into its stance angle over the next frames while the ankle
					# lift rises (story 001 keeps the foot rigid on the shin).
					f.point = ankle
					f.normal = normal
					f.planted = true
					_footstep(speed)
			if f.planted:
				# Teleports, sharp turns and stops may require an early toe-off.
				if Vector2(f.point.x - neutral.x, f.point.z - neutral.z).length() > 0.55:
					f.planted = false
					f.point = neutral + Vector3.UP * RUN_ANKLE
				ankle = f.point
		else:
			if f.planted or f.was_stance:
				f.start = f.point
			f.planted = false
			var u := (fraction - stance_fraction) / (1.0 - stance_fraction)
			ankle = (f.start as Vector3).lerp(ankle, smoothstep(0, 1, u)) + Vector3.UP * sin(u * PI) * lerpf(0.10, 0.19, clampf(speed / RUN_SPEED, 0, 1))
		if speed < 0.1:
			var u := clampf((idle_settle - (0.25 if side == "r" else 0.0)) / 0.25, 0, 1)
			var home_hit := _ground(neutral)
			var home: Vector3 = home_hit.get("position", neutral) + Vector3.UP * RUN_ANKLE
			ankle = (f.point as Vector3).lerp(home, smoothstep(0, 1, u)) + Vector3.UP * sin(u * PI) * 0.035
			if u >= 1.0:
				f.point = home
		f.was_stance = stance
		targets[side] = {"ankle": ankle}
	# Lower the shared hip until both planted legs can reach without stretching.
	# Solve before either limb so the second leg cannot move the first one's anchor.
	var drop := 0.0
	for side in targets:
		if not feet[side].planted:
			continue
		var hip: Node3D = parts["thigh_" + side]
		var knee: Node3D = parts["shin_" + side]
		var boot: Node3D = parts["foot_" + side]
		var length := hip.global_position.distance_to(knee.global_position) + knee.global_position.distance_to(boot.global_position) - 0.003
		var to_foot: Vector3 = targets[side].ankle - hip.global_position
		var planar := Vector2(to_foot.x, to_foot.z).length_squared()
		var allowed_height := sqrt(maxf(0.01, length * length - planar))
		drop = maxf(drop, -to_foot.y - allowed_height)
	# The cap lets the hip drop far enough on slopes that the planted boot can
	# still reach its anchor; beyond that the IK would drag the foot (story 001).
	body.position.y -= clampf(drop, 0.0, 0.16 if speed <= SPEED else 0.10)
	for side in targets:
		var boot: Node3D = parts["foot_" + side]
		var thigh: Node3D = parts["thigh_" + side]
		var shin: Node3D = parts["shin_" + side]
		# Story 008: model-local attack foot offset shifts the IK target only; the
		# stored plant point below is kept in base space so it never accumulates.
		var offset := model.global_basis * _attack_foot_offset(side)
		IK.solve(thigh, shin, boot, targets[side].ankle + offset, forward)
		# Story 001: the foot keeps its rest local rotation inside the shin;
		# the ankle lift below is the only ground contact left in the foot.
		boot.basis = foot_rest[side]
		var lifted := _ankle_clear(thigh, shin, boot, targets[side].ankle + offset, side, forward)
		if feet[side].planted:
			# The plant anchor tracks the intentional ankle lift, so skating
			# checks compare against the settled pose, not the touchdown instant.
			feet[side].point = lifted - offset

func _footstep(speed: float) -> void:
	if speed < 0.3 or Ambience.steps.is_empty():
		return
	if fx and _in_spring():
		var at := water_surface()
		fx.ripple(at)
		fx.splash(at, Vector3.UP)
	var voice := steps.take() as AudioStreamPlayer3D
	voice.stream = Ambience.steps[rng.randi() % Ambience.steps.size()]
	voice.pitch_scale = rng.randf_range(0.92, 1.08)
	voice.volume_db = -10.0
	voice.play()

func _arm_ik(side: String, target: Vector3) -> void:
	var pole := model.global_basis * Vector3(-1 if side == "l" else 1, -0.5, 0.4)
	IK.solve(parts["arm_" + side], parts["fore_" + side], parts["hand_" + side], target, pole)

## Reach uses a fixed world target. Unreachable points do not emit a false success.
func reach_for(point: Vector3, duration: float = 0.6) -> void:
	if is_dead():
		return
	reach_point = point
	reach_duration = maxf(duration, 0.2)
	reach_time = 0.0
	reach_sent = false
	reach_start = parts["hand_r"].global_position

func _reach(delta: float) -> void:
	if reach_time < 0.0 or state in ["ragdoll", "climb", "meditate", "emote"]:
		return
	reach_time += delta
	var u := reach_time / reach_duration
	var animated: Vector3 = parts["hand_r"].global_position
	var target := reach_start.lerp(reach_point, smoothstep(0, 0.42, u))
	if u > 0.7:
		target = reach_point.lerp(animated, smoothstep(0.7, 1.0, u))
	_arm_ik("r", target)
	if not reach_sent and u >= 0.42 and parts["hand_r"].global_position.distance_to(reach_point) < 0.05:
		reach_sent = true
		reached.emit()
	if u >= 1.0:
		reach_time = -1.0

func _try_mantle(direction: Vector3) -> bool:
	var forward := direction.normalized()
	var wall := _ray(global_position + Vector3.UP * 0.55, global_position + Vector3.UP * 0.55 + forward * 0.9)
	if wall.is_empty() or not wall.collider is StaticBody3D:
		return false
	var probe: Vector3 = wall.position + forward * 0.43
	var top := _ray(Vector3(probe.x, global_position.y + 2.18, probe.z), Vector3(probe.x, global_position.y + 0.25, probe.z))
	if top.is_empty() or top.normal.y < 0.75:
		return false
	var height: float = top.position.y - global_position.y
	if height < 0.35 or height > 2.1:
		return false
	var destination: Vector3 = top.position + Vector3.UP * 0.025
	# Test the standing capsule before committing to a root-warped arc.
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = $CollisionShape3D.shape
	query.transform = Transform3D(Basis.IDENTITY, destination + Vector3.UP * 0.93)
	query.exclude = [get_rid()]
	if not get_world_3d().direct_space_state.intersect_shape(query).is_empty():
		return false
	mantle_start = global_position
	mantle_approach = global_position + forward * maxf(0.0, global_position.distance_to(Vector3(wall.position.x, global_position.y, wall.position.z)) - 0.40)
	mantle_end = destination
	ledge = Vector3(wall.position.x, top.position.y + 0.025, wall.position.z)
	mantle_forward = forward
	model.rotation.y = atan2(-forward.x, -forward.z)
	velocity = Vector3.ZERO
	_set_state("climb")
	return true

func _mantle(_delta: float) -> void:
	var u := smoothstep(0.18, 1.08, state_age)
	# Lift clear of the lip before moving the capsule across it.
	var lift := smoothstep(0.0, 0.7, u)
	var across := smoothstep(0.42, 1.0, u)
	var near_wall := mantle_start.lerp(mantle_approach, smoothstep(0.0, 0.18, state_age))
	var target := near_wall.lerp(mantle_end, across)
	target.y = lerpf(mantle_start.y, mantle_end.y + 0.08, lift)
	if u > 0.9:
		target.y = lerpf(mantle_end.y + 0.08, mantle_end.y, (u - 0.9) / 0.1)
	# Sweep each increment. A new obstruction cancels, never teleports through it.
	var collision := move_and_collide(target - global_position)
	if collision and state_age > 0.25 and global_position.distance_to(target) > 0.08:
		_set_state("fall")
		return
	if state_age >= 1.08:
		velocity = Vector3.ZERO
		_set_state("land")
		landing_compression = 0.06

## External combat code can pass an impulse; hard impacts activate the joint rig.
func apply_hit(impulse: Vector3) -> void:
	if is_dead():
		return
	if flight and flight.active:
		flight.on_hit()
	if state == "meditate":
		set_meditating(false)
	if state == "emote":
		stop_emote()
	if impulse.length() >= 8.0:
		set_ragdoll(true)
		if ragdoll:
			ragdoll.bodies["torso"].apply_central_impulse(impulse)
	else:
		velocity += impulse

func set_ragdoll(on: bool) -> void:
	if on == (state == "ragdoll"):
		return
	if not on and is_dead():
		return
	if on:
		if flight and flight.active:
			flight.dismount("ragdoll")
		attack_clock = -1.0
		dodge_clock = -1.0
		cast_clock = -1.0
		meditating = false
		air_dashing = false
		invulnerable = false
		jump_pending = false
		jump_buffer = 0.0
		attack_buffer = ""
		attack_buffer_clock = 0.0
		dodge_buffer = Vector3.ZERO
		dodge_buffer_clock = 0.0
		_set_state("ragdoll")
		ragdoll_time = 0.0
		ragdoll = ActiveRagdoll.new()
		get_parent().add_child(ragdoll)
		ragdoll.build(parts, velocity, get_rid())
		body.visible = false
		$CollisionShape3D.set_deferred("disabled", true)
	else:
		var recovery: Vector3 = ragdoll.bodies["torso"].global_position
		var hit := _ray(recovery + Vector3.UP * 1.0, recovery - Vector3.UP * 5.0)
		if not hit.is_empty():
			recovery = hit.position + Vector3.UP * 0.04
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = $CollisionShape3D.shape
		query.collision_mask = 1
		query.exclude = [get_rid()]
		query.transform = Transform3D(Basis.IDENTITY, recovery + Vector3.UP * 0.9)
		if not get_world_3d().direct_space_state.intersect_shape(query).is_empty():
			recovery = global_position + Vector3.UP * 0.05
		global_position = recovery
		# Store the full physical pose before freeing it. Animation consumes these
		# world transforms after positioning the crouched get-up root, preserving C0.
		for n in parts:
			recovery_pose[n] = ragdoll.bodies[n].global_transform
		recovering = true
		ragdoll.queue_free()
		ragdoll = null
		body.visible = true
		$CollisionShape3D.set_deferred("disabled", false)
		velocity = Vector3.ZERO
		fall_peak = global_position.y
		landing_compression = 0.25
		landing_penalty = 0.6
		_set_state("land")
		land_clip_strength = 0.75

## Cloth with weave (37): the sculpt's colours stay, the scanned weave gives the light
## something to break on.
func _dress(root: Node) -> void:
	var weave := {"coat": "cotton_jersey", "trousers": "denim_fabric", "scarf": "cotton_jersey", "wrap": "cotton_jersey", "canvas": "cotton_jersey", "bedroll": "cotton_jersey"}
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i) as StandardMaterial3D
			if m == null or not weave.has(m.resource_name):
				continue
			var slug: String = weave[m.resource_name]
			var path := "res://assets/polyhaven/textures/%s/%s_nor_gl_1k.jpg" % [slug, slug]
			if not ResourceLoader.exists(path):
				continue
			var active := mi.get_active_material(i) as StandardMaterial3D
			var base := active if active != null else m
			var d: StandardMaterial3D = base.duplicate()
			d.normal_enabled = true
			d.normal_texture = load(path)
			d.normal_scale = 0.8
			d.uv1_triplanar = true
			d.uv1_scale = Vector3.ONE / 0.3
			if base == m:
				d.roughness = 0.95
			mi.set_surface_override_material(i, d)

## Returns zero when busy; accepted attacks emit exactly once at the contact time.
## A request made while busy is buffered for INPUT_BUFFER seconds.
func play_attack(kind: String) -> float:
	if is_dead() or kind not in ["light", "heavy"]:
		return 0.0
	if state == "emote":
		stop_emote()
	if state in ["attack", "dodge", "cast"] and is_on_floor():
		attack_buffer = kind
		attack_buffer_clock = INPUT_BUFFER
		return 0.0
	if state in ["attack", "dodge", "climb", "ragdoll", "meditate", "fly", "plunge", "wallrun"] or not is_on_floor():
		return 0.0
	jump_pending = false
	cast_clock = -1.0
	attack_kind = kind
	attack_contact = 0.28 if kind == "light" else 0.52
	attack_clock = 0.0
	attack_sent = false
	_set_state("attack")
	return attack_contact

## Casting: returns seconds until the release, emits cast_released once at that time.
func play_cast(kind: String) -> float:
	if is_dead() or not MoveKit.CAST_TIMES.has(kind) or state in ["attack", "dodge", "climb", "ragdoll", "cast", "meditate", "fly", "plunge", "wallrun"]:
		return 0.0
	jump_pending = false
	jump_buffer = 0.0
	dodge_buffer = Vector3.ZERO
	dodge_buffer_clock = 0.0
	attack_buffer = ""
	attack_buffer_clock = 0.0
	attack_clock = -1.0
	cast_kind = kind
	cast_release = MoveKit.cast_time(kind)
	cast_clock = 0.0
	cast_sent = false
	_set_state("cast")
	return cast_release

## Seated cross-legged cultivation pose with a slight hover and breathing.
func set_meditating(on: bool) -> void:
	if is_dead():
		return
	if on:
		if state in ["ragdoll", "climb", "fly", "plunge", "wallrun"]:
			return
		meditating = true
		jump_pending = false
		jump_buffer = 0.0
		attack_clock = -1.0
		cast_clock = -1.0
		dodge_clock = -1.0
		air_dashing = false
		invulnerable = false
		attack_buffer = ""
		attack_buffer_clock = 0.0
		dodge_buffer = Vector3.ZERO
		dodge_buffer_clock = 0.0
		velocity = Vector3.ZERO
		spring_meditate_clock = 0.0
		spring_ripple_clock = 0.0
		_set_state("meditate")
	else:
		meditating = false
		if state == "meditate":
			_set_state("idle")

func dodge(direction: Vector3) -> void:
	if is_dead() or state in ["climb", "ragdoll", "fly", "plunge", "wallrun"]:
		return
	var dir := Vector3(direction.x, 0.0, direction.z)
	if dir.length_squared() < 0.1:
		dir = -model.global_basis.z
	dir = dir.normalized()
	if not is_on_floor():
		if not air_dash_available or state == "dodge":
			dodge_buffer = dir
			dodge_buffer_clock = INPUT_BUFFER
			return
		air_dash_available = false
		air_dashing = true
		air_dash_clock = 0.0
		attack_clock = -1.0
		cast_clock = -1.0
		jump_pending = false
		jump_buffer = 0.0
		dodge_vector = dir
		dodge_clock = 0.0
		invulnerable = false
		velocity.y = maxf(velocity.y, 0.0) + 0.35
		_spend_qi(MoveKit.QI_AIR_DASH)
		Game.sfx("swing_light", global_position)
		_set_state("dodge")
		dodge_started.emit(true, dir)
		return
	if state == "dodge":
		dodge_buffer = dir
		dodge_buffer_clock = INPUT_BUFFER
		return
	air_dashing = false
	attack_clock = -1.0
	cast_clock = -1.0
	dodge_vector = dir
	jump_pending = false
	jump_buffer = 0.0
	dodge_clock = 0.0
	invulnerable = false
	_set_state("dodge")
	dodge_started.emit(false, dir)

func hit_react(from: Vector3, strength: float) -> void:
	if is_dead():
		return
	if flight and flight.active:
		flight.on_hit()
	if invulnerable or strength <= 0.0:
		return
	if state == "meditate":
		set_meditating(false)
	if state == "emote":
		stop_emote()
	var away := global_position - from
	away.y = 0.0
	if away.length_squared() < 0.01:
		away = model.global_basis.z
	if strength >= 8.0:
		apply_hit(away.normalized() * strength)
		return
	var local := model.global_basis.inverse() * away.normalized()
	flinch = Vector3(local.z, 0, -local.x) * minf(strength * 0.085, 0.55)
	stagger = 0.45 if strength >= 4.0 else 0.0
	if stagger > 0.0 and state in ["attack", "cast"]:
		attack_clock = -1.0
		cast_clock = -1.0
		_set_state("idle")

func look_at_point(point: Vector3, weight_speed := 4.0) -> void:
	_look_point = point
	_look_weight_speed = maxf(weight_speed, 0.0) if not is_nan(weight_speed) else 0.0
	_look_active = true

func clear_look() -> void:
	_look_active = false

func _look_point_local() -> Vector3:
	if not parts.has("head") or not (parts["head"] is Node3D):
		return Vector3(0, 0, -1)
	var head: Node3D = parts["head"]
	var parent := head.get_parent() as Node3D
	if parent == null:
		return Vector3(0, 0, -1)
	var rest: Transform3D = rests.get("head", head.transform)
	var neutral := parent.global_transform * rest
	var to_point := _look_point - neutral.origin
	if not to_point.is_finite():
		return Vector3.ZERO
	return neutral.basis.inverse() * to_point

func _look_target_angles() -> Vector2:
	var d := _look_point_local()
	if not d.is_finite() or d.length() <= LOOK_EPSILON:
		return Vector2.ZERO
	var horiz := Vector2(d.x, d.z).length()
	var raw_yaw := atan2(-d.x, -d.z)
	if absf(raw_yaw) > LOOK_BEHIND:
		return Vector2.ZERO
	var yaw := clampf(raw_yaw, -LOOK_YAW_LIMIT, LOOK_YAW_LIMIT)
	var pitch := clampf(atan2(d.y, maxf(horiz, LOOK_EPSILON)), -LOOK_PITCH_LIMIT, LOOK_PITCH_LIMIT)
	return Vector2(yaw, pitch)

func _update_look(targets: Dictionary, delta: float) -> void:
	var target_weight := 1.0 if _look_active else 0.0
	if _look_weight_speed > 0.0 and delta > 0.0:
		_look_weight = move_toward(_look_weight, target_weight, _look_weight_speed * delta)
		var ease_factor := 1.0 - exp(-_look_weight_speed * delta)
		var goal := _look_target_angles() if _look_active else Vector2.ZERO
		_look_yaw = lerp_angle(_look_yaw, goal.x, ease_factor)
		_look_pitch = lerpf(_look_pitch, goal.y, ease_factor)
	else:
		# weight_speed <= 0: no easing; keep the current pose without producing NaN.
		_look_weight = clampf(_look_weight if _look_weight == _look_weight else 0.0, 0.0, 1.0)
		if not _look_active:
			_look_weight = 0.0
	if not _look_active and _look_weight <= 0.0:
		_look_yaw = 0.0
		_look_pitch = 0.0
	if _look_weight <= 0.0:
		return
	if not _look_yaw == _look_yaw or not _look_pitch == _look_pitch:
		_look_yaw = 0.0
		_look_pitch = 0.0
	var yaw_w := _look_yaw * _look_weight
	var pitch_w := _look_pitch * _look_weight
	var neck_share := LOOK_NECK_SHARE if parts.has("neck") else 0.0
	if parts.has("neck") and targets.has("neck"):
		targets["neck"] = (targets["neck"] as Vector3) + Vector3(pitch_w * neck_share, yaw_w * neck_share, 0.0)
	if targets.has("head"):
		targets["head"] = (targets["head"] as Vector3) + Vector3(pitch_w * (1.0 - neck_share), yaw_w * (1.0 - neck_share), 0.0)

func _combat_step(delta: float) -> void:
	if state == "cast":
		velocity.x = move_toward(velocity.x, 0.0, GROUND_DECEL * delta)
		velocity.z = move_toward(velocity.z, 0.0, GROUND_DECEL * delta)
		velocity.y = -0.5 if is_on_floor() else velocity.y - gravity * delta
		cast_clock += delta
		if not cast_sent and cast_clock >= cast_release:
			cast_sent = true
			cast_released.emit(cast_kind)
		if state != "cast":
			return
		if cast_clock >= cast_release + MoveKit.CAST_RECOVER:
			cast_clock = -1.0
			cast_kind = ""
			_set_state("idle")
		move_and_slide()
		return
	velocity.x = 0.0
	velocity.z = 0.0
	velocity.y = -0.5 if is_on_floor() else velocity.y - gravity * delta
	if state == "attack":
		attack_clock += delta
		if not attack_sent and attack_clock >= attack_contact:
			attack_sent = true
			attack_landed.emit(attack_kind)
		if state != "attack":
			return
		if attack_clock >= attack_contact + 0.36:
			attack_clock = -1.0
			_set_state("idle")
	elif air_dashing:
		dodge_clock += delta
		air_dash_clock = dodge_clock
		invulnerable = false
		velocity.y = maxf(velocity.y - gravity * 0.3 * delta, -1.2)
		var u := clampf(dodge_clock / AIR_DASH_TIME, 0.0, 1.0)
		var burst := AIR_DASH_SPEED * (1.0 - u * u)
		velocity.x = dodge_vector.x * burst
		velocity.z = dodge_vector.z * burst
		if dodge_clock >= AIR_DASH_TIME:
			dodge_clock = -1.0
			air_dashing = false
			_set_state("jump" if velocity.y > 0.0 else "fall")
	else:
		dodge_clock += delta
		invulnerable = dodge_clock >= 0.10 and dodge_clock < 0.40
		var speed := 7.0 * sin(clampf(dodge_clock / 0.55, 0, 1) * PI)
		velocity.x = dodge_vector.x * speed
		velocity.z = dodge_vector.z * speed
		if dodge_clock >= 0.55:
			dodge_clock = -1.0
			invulnerable = false
			_set_state("idle")
	move_and_slide()

func _combat_pose(targets: Dictionary, delta: float) -> void:
	flinch = flinch.lerp(Vector3.ZERO, 1.0 - exp(-7.0 * delta))
	targets.torso += flinch
	targets.head += flinch * 0.55
	targets.arm_l += flinch * 0.35
	targets.arm_r += flinch * 0.35
	if state == "attack" and not _attack_pose(targets, delta):
		# Proximal joints lead; distal joints arrive at the blow's contact time.
		var names := ["pelvis", "torso", "arm_r", "fore_r"]
		for i in names.size():
			var t := attack_clock - i * 0.035
			var wind := smoothstep(0, attack_contact * 0.5, t)
			var swing := smoothstep(attack_contact * 0.5, attack_contact - 0.105, t)
			var settle := 1.0 - smoothstep(attack_contact, attack_contact + 0.25, t)
			var angle := (wind * -0.45 + swing * 1.3) * settle
			targets[names[i]] += Vector3(-absf(angle) * 0.4 if i > 1 else 0.0, angle * (0.55 if i < 2 else 1.0), 0)
	if state == "cast" and cast_clock >= 0.0:
		var cp := MoveKit.cast_pose(cast_kind, cast_clock, cast_release)
		var weight := smoothstep(0.0, 0.10, cast_clock) * (1.0 - smoothstep(cast_release + 0.05, cast_release + MoveKit.CAST_RECOVER * 0.8, cast_clock))
		MoveKit.blend(targets, cp.get("pose", {}), weight)
		body.position.y -= float(cp.get("crouch", 0.0)) * weight
	if state == "dodge":
		if air_dashing:
			var u := clampf(dodge_clock / AIR_DASH_TIME, 0.0, 1.0)
			var weight := sin(u * PI)
			body.rotation.x = -0.55 * weight
			body.position.y -= weight * 0.05
			targets.torso.x -= weight * 0.15
			targets.arm_l.x -= weight * 0.9
			targets.arm_r.x -= weight * 0.9
			targets.thigh_l.x += weight * 0.45
			targets.shin_l.x -= weight * 0.75
			targets.foot_l.x += weight * 0.20
			targets.thigh_r.x -= weight * 0.15
			targets.shin_r.x -= weight * 0.45
			targets.foot_r.x += weight * 0.30
		else:
			var weight := sin(clampf(dodge_clock / 0.55, 0, 1) * PI)
			body.position.y -= weight * 0.18
			body.rotation.x = -weight * 0.85
			targets.torso.x -= weight * 0.35
			targets.arm_l.x -= weight * 0.7
			targets.arm_r.x -= weight * 0.7
			targets.thigh_l.x += weight * 0.55
			targets.shin_l.x -= weight * 0.75

func _run_hip_height(f_global: float) -> float:
	for offset in [0.0, 0.5]:
		var f := fposmod(f_global - offset, 1.0)
		if f < Gait.STANCE:
			# Story 001b: rise onto the toe through late stance so the trailing
			# leg extends instead of folding at the ankle lift.
			return RUN_ANKLE + Gait.drop(Gait.hip_flex(f), Gait.knee_flex(f)) + Gait.TOE_HIP_RISE * Gait.toe_rise(f)
	var start := 0.3 if f_global < 0.5 else 0.8
	var u := clampf((f_global - start) / 0.2, 0.0, 1.0)
	var h0 := RUN_ANKLE + Gait.drop(Gait.hip_flex(Gait.STANCE), Gait.knee_flex(Gait.STANCE))
	var h1 := RUN_ANKLE + Gait.drop(Gait.hip_flex(0.0), Gait.knee_flex(0.0))
	return lerpf(h0, h1, smoothstep(0.0, 1.0, u)) + RUN_LIFT * pow(sin(PI * u), 2.0)

## A full cycle is left contact to left contact: two 2.8 m steps at 8 m/s.
## Hip and knee angles follow keyed curves; IK only pins the stance boot to the
## ground. Arms swing opposite the legs by shoulder and elbow angles.
func _run_pose(speed: float, weight: float) -> void:
	for side in feet:
		feet[side].planted = false
		feet[side].was_stance = false
	var f_global := phase / TAU
	body.position.y = lerpf(body.position.y, _run_hip_height(f_global) - 0.93, weight)
	var forward := -model.global_basis.z
	for side in ["l", "r"]:
		var sign_side := -1.0 if side == "l" else 1.0
		var f := fposmod(f_global + (0.5 if side == "r" else 0.0), 1.0)
		var prev_f: float = feet[side].get("run_f", f)
		if weight > 0.5 and f < prev_f and f < 0.1:
			_footstep(speed)
		feet[side].run_f = f
		var hip := Gait.hip_flex(f)
		var knee := Gait.knee_flex(f)
		var thigh: Node3D = parts["thigh_" + side]
		var shin: Node3D = parts["shin_" + side]
		var foot: Node3D = parts["foot_" + side]
		thigh.quaternion = (thigh.quaternion as Quaternion).slerp(Quaternion.from_euler(Vector3(hip, 0, 0)), weight)
		shin.quaternion = (shin.quaternion as Quaternion).slerp(Quaternion.from_euler(Vector3(-knee, 0, 0)), weight)
		# Story 001: the foot keeps its rest local rotation inside the shin and
		# follows the leg; the ankle lift is the only ground contact left in it.
		foot.basis = foot_rest[side]
		var fk := foot.global_position
		if f < Gait.STANCE:
			var probe := _ground(Vector3(fk.x, global_position.y, fk.z))
			var floor_y: float = probe.get("position", Vector3(fk.x, global_position.y, fk.z)).y
			var ground_point := Vector3(fk.x, floor_y + RUN_ANKLE, fk.z)
			var pinned := fk.lerp(ground_point, weight)
			# Story 001b: the ankle path raises through late stance (less than
			# the hip rise) so the heel leaves the ground and the toe stays the
			# lowest sole point instead of the boot digging and the lift
			# folding the trailing knee.
			pinned += Vector3.UP * (Gait.TOE_ANKLE_RISE * Gait.toe_rise(f) * weight)
			pinned += model.global_basis * _attack_foot_offset(side)
			IK.solve(thigh, shin, foot, pinned, forward)
			# Planted foot: lift the ankle in place, never swing the leg (that
			# would slide the foot that is supposed to be gripping the ground).
			_ankle_clear(thigh, shin, foot, pinned, side, forward)
		else:
			_lift_swing(thigh, shin, foot, side, forward)
		# Arms: shoulder and elbow angles, same-side arm opposite its leg. The
		# shoulder rolls inward so the hands swing near the body centre line.
		var wave := Gait.arm_weight(f)
		var shoulder := deg_to_rad(lerpf(-46.0, 47.0, wave))
		shoulder += 0.048 * sin(phase) * (1.0 if side == "l" else -1.0)
		var elbow := deg_to_rad(lerpf(70.0, 80.0, wave))
		var inward := deg_to_rad(lerpf(2.0, 30.0, wave))
		var arm: Node3D = parts["arm_" + side]
		var fore: Node3D = parts["fore_" + side]
		arm.quaternion = (arm.quaternion as Quaternion).slerp(Quaternion.from_euler(Vector3(shoulder, -inward if side == "l" else inward, 0.0)), weight)
		fore.quaternion = (fore.quaternion as Quaternion).slerp(Quaternion.from_euler(Vector3(elbow, 0, 0)), weight)

func get_hand(side: String) -> Node3D:
	return palms.get({"left": "l", "right": "r", "l": "l", "r": "r"}.get(side, ""))

# ---- style: robe dyes -------------------------------------------------------

func _load_robe() -> void:
	var saved := RobeDyes.load_id()
	_apply_robe(saved if RobeDyes.has_id(saved) else RobeDyes.first_id())

func _apply_robe(id: String) -> void:
	_robe_id = id
	RobeDyes.apply(model, _robe_base, id)

func refresh_robe() -> void:
	_robe_base.clear()
	_apply_robe(_robe_id)

func set_robe(id: String) -> bool:
	if not RobeDyes.has_id(id):
		return false
	_apply_robe(id)
	RobeDyes.save_id(id)
	return true

func robe_id() -> String:
	return _robe_id

func robe_list() -> Array:
	return RobeDyes.ids()

func cycle_robe() -> String:
	var next_robe := RobeDyes.next_id(_robe_id)
	set_robe(next_robe)
	_toast("Robe: %s" % RobeDyes.display_name(next_robe))
	return next_robe

func _toast(text: String) -> void:
	var hands := get_node_or_null("Interactor")
	if hands and hands.has_method("show_toast"):
		hands.call("show_toast", text)

# ---- style: emotes ----------------------------------------------------------

func emote_list() -> Array:
	return Emotes.ids()

func play_emote(id: String) -> float:
	if is_dead() or not Emotes.has_id(id):
		return 0.0
	if state in ["ragdoll", "climb", "fly", "plunge", "attack", "dodge", "cast", "wallrun"]:
		return 0.0
	if state != "emote" and not is_on_floor():
		return 0.0
	if state == "meditate":
		set_meditating(false)
	emote_id = id
	emote_clock = 0.0
	emote_duration = Emotes.duration(id)
	velocity = Vector3.ZERO
	_set_state("emote")
	return emote_duration

func stop_emote() -> void:
	if state == "emote":
		_set_state("idle")
	emote_id = ""
	emote_clock = 0.0
	emote_duration = 0.0

func cycle_emote() -> String:
	var next_emote := Emotes.next_id(emote_id if state == "emote" else "")
	if play_emote(next_emote) > 0.0:
		_toast("Emote: %s" % Emotes.display_name(next_emote))
	return next_emote

func set_off_hand_target(node: Node3D) -> void:
	off_hand_target = node

func _hold_weapon(delta: float) -> void:
	var active := is_instance_valid(off_hand_target) and state not in ["climb", "ragdoll", "dodge", "cast", "meditate", "emote", "fly", "plunge", "wallrun"] and reach_time < 0.0
	off_hand_weight = move_toward(off_hand_weight, 1.0 if active else 0.0, delta * 8.0)
	if off_hand_weight <= 0.0 or state in ["climb", "ragdoll", "dodge", "cast", "meditate", "emote", "fly", "plunge", "wallrun"]:
		return
	# Bring the right arm into a carrying pose before resolving the target, which
	# may be parented to a weapon on that very hand.
	var carry := global_position + model.global_basis * Vector3(0.22, 1.20, -0.28)
	if state not in ["attack", "cast", "meditate"]:
		_arm_ik("r", parts.hand_r.global_position.lerp(carry, off_hand_weight))
	if active:
		off_hand_pose = off_hand_target.global_transform
	var hand: Node3D = parts.hand_l
	var palm: Node3D = palms.l
	var orientation := off_hand_pose.basis * palm.basis.inverse()
	var wrist := off_hand_pose.origin - orientation * palm.position
	_arm_ik("l", hand.global_position.lerp(wrist, off_hand_weight))
	hand.global_basis = Basis(hand.global_basis.get_rotation_quaternion().slerp(orientation.get_rotation_quaternion(), off_hand_weight))
