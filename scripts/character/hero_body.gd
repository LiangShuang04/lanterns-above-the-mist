class_name HeroBody
extends Node3D
## Standalone skinned hero body driven by an AnimationTree. Replaces the 17 code-posed
## parts of scripts/player.gd (story 002a); 002b wires it into the player.
##
## Data: data/anim/hero_rig.json (mesh path, bone map, clip table, locomotion blend
## points, part-to-bone map). The imported rigs are retargeted to
## SkeletonProfileHumanoid at import (assets/models/cultivator_anim/hero_retarget_import.gd),
## so clips from ual1 and ual2 (and a Mixamo-rigged mesh) all play on one humanoid skeleton.
##
## API (for 002b):
##   HeroBody.create(rig := {}) -> HeroBody
##   play(state, blend := -1.0) -> bool          states: idle walk run sprint jump_start air
##       land dodge cast sword_1 sword_2 sword_3 sword_heavy crouch meditate hit death
##   play_sword(step, heavy := false, blend := 0.1)
##   set_ground_speed(m_per_s) -> void           drives the locomotion blend + clip speed
##   parts: Dictionary (17 BoneAttachment3D-based Node3D, same names/axes as player.parts)
##   palms / get_hand(side)                      grip points like player.get_hand
##   apply_robe(id) / refresh_robe()             robe dyes (robe_dyes.gd)

signal state_changed(from: String, to: String)

const DATA_PATH := "res://data/anim/hero_rig.json"
const RobeDyes = preload("res://scripts/character/robe_dyes.gd")
const LOCOMOTION_STATES: Array[String] = ["idle", "walk", "run", "sprint"]
const STATE_ALIASES := {
	"jog": "run", "air_loop": "air", "jump": "jump_start", "sitting": "meditate",
	"roll": "dodge", "sword": "sword_1", "dead": "death", "sit": "meditate",
}
const PART_NAMES: Array[String] = [
	"pelvis", "thigh_l", "thigh_r", "shin_l", "shin_r", "foot_l", "foot_r", "torso",
	"head", "arm_l", "arm_r", "fore_l", "fore_r", "hand_l", "hand_r", "backpack", "scarf",
]

const LOD_FAR_DISTANCE := 15.0
const LOD_HALF_SKIP_FRAMES := 2
const LOD_AABB := AABB(Vector3(-0.5, 0.0, -0.5), Vector3(1.0, 1.9, 1.0))

static var _data_cache: Dictionary = {}
static var _source_cache: Dictionary = {}
static var _library_cache: Dictionary = {}
static var _tree_cache: Dictionary = {}

var data: Dictionary = {}
var rig_entry: Dictionary = {}
var mesh_path: String = ""
var bone_map_path: String = ""
var model: Node3D
var model_root: Node3D
var skeleton: Skeleton3D
var animation_player: AnimationPlayer
var animation_tree: AnimationTree
var parts: Dictionary = {}
var palms: Dictionary = {}
var state: String = "idle"
var ground_speed: float = 0.0
var auto_advance: bool = true
var apply_saved_robe: bool = false
var built: bool = false
var advance_calls: int = 0

var _rig_override: Dictionary = {}
var _state_machine: AnimationNodeStateMachine
var _screen_notifier: VisibleOnScreenNotifier3D
var _lod_level: String = "full"
var _lod_backlog: float = 0.0
var _lod_skip: int = 0
var _playback: AnimationNodeStateMachinePlayback
var _transitions: Dictionary = {}
var _blend_paths: Array[String] = []
var _speed_paths: Array[String] = []
var _speed_points: Array = []
var _states: Array[String] = []
var _upper_states: Array[String] = []
var _node: String = "locomotion"
const UPPER_BODY_SPEED := 0.25
var _syncing: bool = false
var _attachments: Array[BoneAttachment3D] = []
var _upper_clip_nodes: Dictionary = {}
var _variants: Dictionary = {}
var _sm_node: String = "locomotion"
var _robe_base: Dictionary = {}
var _robe_id: String = ""

static func create(rig_override: Dictionary = {}, auto_process := true, use_player_robe := false) -> HeroBody:
	var hero := HeroBody.new()
	hero._rig_override = rig_override
	hero.auto_advance = auto_process
	hero.apply_saved_robe = use_player_robe
	return hero

static func load_data() -> Dictionary:
	if _data_cache.is_empty():
		var text := FileAccess.get_file_as_string(DATA_PATH)
		var parsed: Variant = JSON.parse_string(text)
		if parsed is Dictionary:
			_data_cache = parsed
	return _data_cache

func _ready() -> void:
	if not built:
		_build()

func _process(delta: float) -> void:
	if built and auto_advance:
		_lod_process(delta)

func _lod_process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d() if get_viewport() != null else null
	var level := "full"
	if camera != null and not _is_on_screen(camera):
		level = "off"
	elif camera != null and camera.global_position.distance_to(global_position) > LOD_FAR_DISTANCE:
		level = "half"
	_lod_level = level
	if level == "off":
		_lod_backlog = 0.0
		_lod_skip = 0
		return
	if level == "full":
		var dt := delta + _lod_backlog
		_lod_backlog = 0.0
		_lod_skip = 0
		advance(dt)
		return
	_lod_backlog += delta
	_lod_skip += 1
	if _lod_skip >= LOD_HALF_SKIP_FRAMES:
		_lod_skip = 0
		var dt := _lod_backlog
		_lod_backlog = 0.0
		advance(dt)

func _is_on_screen(camera: Camera3D) -> bool:
	if _screen_notifier == null:
		return true
	if DisplayServer.get_name() == "headless":
		# Headless has no renderer culling, so VisibleOnScreenNotifier3D never reports;
		# use the camera frustum directly for tool/test runs.
		return camera.is_position_in_frustum(global_position + Vector3(0.0, LOD_AABB.size.y * 0.5, 0.0))
	return _screen_notifier.is_on_screen()

func lod_level() -> String:
	return _lod_level

# ---- public API ---------------------------------------------------------------

func states() -> Array[String]:
	if not built:
		_build()
	return _states.duplicate()

func has_state(name: String) -> bool:
	var resolved := _resolve(name)
	return resolved != ""

func current_clip() -> String:
	if _node == "locomotion":
		return _nearest_locomotion_clip()
	return _node

func get_hand(side: String) -> Node3D:
	return palms.get({"left": "l", "right": "r", "l": "l", "r": "r"}.get(side, "")) as Node3D

## Select a state with a cross-fade. Locomotion states also set the ground speed to
## that clip's natural speed. blend < 0 uses the default cross-fade from the data file.
func play(name: String, blend: float = -1.0) -> bool:
	if not built:
		return false
	var resolved := _resolve(name)
	if resolved == "":
		push_warning("HeroBody: unknown state '%s'" % name)
		return false
	var fade := blend if blend >= 0.0 else float(data.get("crossfade", 0.15))
	var target := resolved
	if LOCOMOTION_STATES.has(resolved):
		target = "locomotion"
		set_ground_speed(_natural_speed(resolved))
	var from_state := state
	if target == "locomotion":
		if _sm_node == "locomotion":
			_playback.start("locomotion")
			_sm_node = "locomotion"
		else:
			_travel_to("locomotion", fade)
	else:
		# Each action state has two identical state-machine nodes; alternate them so every
		# entry (including replaying the same strike) is a fresh transition that resets the
		# clip to its start and initialises the blend tree's locomotion layer.
		var variants: Array = _variants.get(target, [target, target])
		var next_node := str(variants[1]) if _sm_node == str(variants[0]) else str(variants[0])
		_travel_to(next_node, fade)
	state = resolved
	_node = "locomotion" if LOCOMOTION_STATES.has(resolved) else resolved
	if from_state != resolved:
		state_changed.emit(from_state, resolved)
	return true

func _travel_to(sm_node: String, fade: float) -> void:
	var key := _sm_node + ">" + sm_node
	if _transitions.has(key):
		(_transitions[key] as AnimationNodeStateMachineTransition).xfade_time = maxf(0.0, fade)
	_playback.travel(sm_node)
	_sm_node = sm_node
	# Consume the entry frame without freezing the blend-space sync (a zero delta does).
	animation_tree.advance(0.00001)

## 3-hit sword combo (step 1..3) or heavy strike (heavy = true).
func play_sword(step: int, heavy := false, blend := 0.1) -> bool:
	if heavy:
		return play("sword_heavy", blend)
	return play("sword_%d" % clampi(step, 1, 3), blend)

## Ground speed in m/s. Drives the idle/walk/run/sprint blend and the clip playback rate.
func set_ground_speed(m_per_s: float) -> void:
	ground_speed = maxf(0.0, m_per_s)
	if built:
		_apply_speed()

## Advance the tree one step and refresh the skeleton (used by _process and by tests).
func advance(delta: float) -> void:
	advance_calls += 1
	if animation_tree != null:
		animation_tree.advance(delta)
	if skeleton != null:
		skeleton.force_update_all_bone_transforms()
	for attach in _attachments:
		attach.on_skeleton_update()

## Average update cost in milliseconds per frame (tree advance + bone update).
func measure_update_cost(steps := 120, delta := 1.0 / 60.0) -> float:
	if not built:
		return 0.0
	for i in 10:
		advance(delta)
	var t0 := Time.get_ticks_usec()
	for i in steps:
		advance(delta)
	var ms := float(Time.get_ticks_usec() - t0) / float(maxi(1, steps)) / 1000.0
	print("HeroBody update cost: %.3f ms/frame (%d steps)" % [ms, steps])
	return ms

## Apply a robe dye set; falls back cleanly (returns 0) when the body has no coat/scarf/collar
## materials yet (the mannequin stand-in).
func apply_robe(id: String) -> int:
	if not RobeDyes.has_id(id):
		return 0
	var changed := int(RobeDyes.apply(self, _robe_base, id))
	if changed > 0 or _robe_id == "":
		_robe_id = id
	return changed

func refresh_robe() -> int:
	_robe_base.clear()
	return apply_robe(_robe_id) if _robe_id != "" else 0

func robe_id() -> String:
	return _robe_id

# ---- build ---------------------------------------------------------------------

func _build() -> void:
	if built:
		return
	data = load_data()
	if data.is_empty():
		push_error("HeroBody: cannot read %s" % DATA_PATH)
		return
	var rig: Variant = data.get("rig", {})
	rig_entry = (rig as Dictionary).duplicate(true) if rig is Dictionary else {}
	for key in _rig_override:
		rig_entry[key] = _rig_override[key]
	mesh_path = str(rig_entry.get("mesh", ""))
	bone_map_path = str(rig_entry.get("bone_map", ""))
	var yaw := deg_to_rad(float(rig_entry.get("yaw_deg", 0.0)))
	if mesh_path == "" or not ResourceLoader.exists(mesh_path):
		push_error("HeroBody: mesh not found: %s" % mesh_path)
		return
	var packed := load(mesh_path) as PackedScene
	if packed == null:
		push_error("HeroBody: cannot load %s" % mesh_path)
		return
	model = Node3D.new()
	model.name = "Model"
	model.rotation.y = yaw
	add_child(model)
	model_root = packed.instantiate() as Node3D
	if model_root == null:
		push_error("HeroBody: %s is not a Node3D scene" % mesh_path)
		return
	model.add_child(model_root)
	skeleton = _find(model_root, "Skeleton3D") as Skeleton3D
	if skeleton == null:
		push_error("HeroBody: %s has no Skeleton3D" % mesh_path)
		return
	animation_player = _find(model_root, "AnimationPlayer") as AnimationPlayer
	_build_library()
	_build_tree()
	_build_parts(yaw)
	_build_screen_notifier()
	built = true
	_robe_base.clear()
	_robe_id = ""
	if apply_saved_robe:
		apply_robe(RobeDyes.load_id())
	_apply_speed()

func _build_screen_notifier() -> void:
	_screen_notifier = VisibleOnScreenNotifier3D.new()
	_screen_notifier.name = "ScreenNotifier"
	_screen_notifier.aabb = LOD_AABB
	add_child(_screen_notifier)

func _find(n: Node, cls: String) -> Node:
	if n.is_class(cls):
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r:
			return r
	return null

func _rel_path(from: Node, to: Node) -> String:
	var names: Array[String] = []
	var n: Node = to
	while n != null and n != from:
		names.push_front(str(n.name))
		n = n.get_parent()
	return "/".join(names)

func _source_animations(source_path: String) -> Dictionary:
	if _source_cache.has(source_path):
		return _source_cache[source_path]
	var out := {}
	var packed := load(source_path) as PackedScene
	if packed != null:
		var inst := packed.instantiate()
		var ap := _find(inst, "AnimationPlayer") as AnimationPlayer
		if ap != null:
			for lib_name in ap.get_animation_library_list():
				var lib := ap.get_animation_library(lib_name)
				for anim_name in lib.get_animation_list():
					var anim := lib.get_animation(anim_name)
					if anim != null:
						out[str(anim_name)] = anim.duplicate(true)
		inst.free()
	_source_cache[source_path] = out
	return out

func _build_library() -> void:
	if animation_player == null:
		animation_player = AnimationPlayer.new()
		animation_player.name = "AnimationPlayer"
		model_root.add_child(animation_player)
	var skel_rel := _rel_path(model_root, skeleton)
	var rig_key := mesh_path + "|" + bone_map_path + "|" + skel_rel
	var library: AnimationLibrary = _library_cache.get(rig_key)
	if library == null:
		library = _build_library_resource(skel_rel)
		_library_cache[rig_key] = library
	if animation_player.has_animation_library(""):
		animation_player.remove_animation_library("")
	animation_player.add_animation_library("", library)

func _build_library_resource(skel_rel: String) -> AnimationLibrary:
	var sources: Dictionary = data.get("sources", {})
	var clips: Dictionary = data.get("clips", {})
	var library := AnimationLibrary.new()
	for clip_name in clips:
		var info: Dictionary = clips[clip_name]
		var src_key := str(info.get("source", ""))
		var src_path := str(sources.get(src_key, ""))
		var src_anims := _source_animations(src_path) if src_path != "" else {}
		var src_name := str(info.get("anim", ""))
		if not src_anims.has(src_name):
			push_warning("HeroBody: clip '%s' not found in %s" % [clip_name, src_path])
			continue
		var anim := (src_anims[src_name] as Animation).duplicate(true) as Animation
		anim.loop_mode = Animation.LOOP_LINEAR if bool(info.get("loop", false)) else Animation.LOOP_NONE
		for t in range(anim.get_track_count() - 1, -1, -1):
			var text := str(anim.track_get_path(t))
			var colon := text.rfind(":")
			if colon < 0:
				continue
			var node_part := text.substr(0, colon)
			var bone := text.substr(colon + 1)
			if not node_part.ends_with("Skeleton3D"):
				continue
			if skeleton.find_bone(bone) < 0:
				anim.remove_track(t)
			else:
				anim.track_set_path(t, NodePath(skel_rel + ":" + bone))
		library.add_animation(clip_name, anim)
	return library

func _build_tree() -> void:
	animation_tree = AnimationTree.new()
	animation_tree.name = "AnimationTree"
	model_root.add_child(animation_tree)
	animation_tree.root_node = NodePath("..")
	animation_tree.anim_player = NodePath("../AnimationPlayer")
	var skel_rel := _rel_path(model_root, skeleton)
	var rig_key := mesh_path + "|" + bone_map_path + "|" + skel_rel
	var tmpl: Dictionary = _tree_cache.get(rig_key, {})
	if tmpl.is_empty():
		tmpl = _build_tree_template()
		_tree_cache[rig_key] = tmpl
	_state_machine = (tmpl["sm"] as AnimationNodeStateMachine).duplicate(true) as AnimationNodeStateMachine
	_states.assign(tmpl["states"])
	_upper_states.assign(tmpl["upper_states"])
	_variants = (tmpl["variants"] as Dictionary).duplicate(true)
	_blend_paths.assign(tmpl["blend_paths"])
	_speed_paths.assign(tmpl["speed_paths"])
	_speed_points = (tmpl["speed_points"] as Array).duplicate(true)
	_transitions.clear()
	for i in _state_machine.get_transition_count():
		var tr := _state_machine.get_transition(i)
		if tr != null:
			var key := "%s>%s" % [str(_state_machine.get_transition_from(i)), str(_state_machine.get_transition_to(i))]
			_transitions[key] = tr
	_upper_clip_nodes.clear()
	for name in _upper_states:
		var clip_list: Array = []
		for variant in (_variants.get(name, []) as Array):
			var node := _state_machine.get_node(StringName(str(variant))) as AnimationNodeBlendTree
			if node != null:
				var mix := node.get_node("mix")
				if mix != null:
					clip_list.append(mix)
		_upper_clip_nodes[name] = clip_list
	animation_tree.tree_root = _state_machine
	for name in _upper_states:
		for variant in (_variants.get(name, []) as Array):
			animation_tree.set("parameters/%s/mix/blend_amount" % str(variant), 1.0)
	animation_tree.active = true
	animation_tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_playback = animation_tree.get("parameters/playback") as AnimationNodeStateMachinePlayback
	_playback.start("locomotion")
	_sm_node = "locomotion"
	_node = "locomotion"
	state = "idle"

func _build_tree_template() -> Dictionary:
	var sm := AnimationNodeStateMachine.new()
	sm.allow_transition_to_self = true
	var states: Array[String] = []
	var upper_states: Array[String] = []
	var blend_paths: Array[String] = []
	var speed_paths: Array[String] = []
	var speed_points: Array = []
	var variants: Dictionary = {}
	var clips: Dictionary = data.get("clips", {})
	var upper_list: Array = data.get("upper_body_states", [])
	var loco_points: Array = data.get("locomotion", [])
	for p in loco_points:
		var pd: Dictionary = p
		speed_points.append({
			"state": str(pd.get("state", "idle")),
			"speed": float(pd.get("speed", 0.0)),
			"natural": float(pd.get("natural", 0.0)),
		})
	speed_points.sort_custom(func(a, b): return float((a as Dictionary).get("speed", 0.0)) < float((b as Dictionary).get("speed", 0.0)))
	for p in speed_points:
		states.append(str((p as Dictionary).get("state", "")))
	# Locomotion state: blend space -> time scale -> output.
	sm.add_node("locomotion", _loco_blend_tree(speed_points))
	blend_paths.append("parameters/locomotion/blend/blend_position")
	speed_paths.append("parameters/locomotion/speed/scale")
	# Two state-machine nodes per non-locomotion clip (A and A~): replaying an action
	# alternates between them so every entry is a fresh resetting transition.
	var all_nodes: Array[String] = ["locomotion"]
	for clip_name in clips:
		var name := str(clip_name)
		if LOCOMOTION_STATES.has(name):
			continue
		states.append(name)
		var is_upper := upper_list.has(name)
		if is_upper:
			upper_states.append(name)
		var pair: Array[String] = [name, name + "~"]
		for variant in pair:
			all_nodes.append(variant)
			if is_upper:
				sm.add_node(variant, _upper_blend_tree(variant, name, speed_points))
				blend_paths.append("parameters/%s/loco/blend_position" % variant)
				speed_paths.append("parameters/%s/speed/scale" % variant)
			else:
				var node := AnimationNodeAnimation.new()
				node.animation = StringName(name)
				sm.add_node(variant, node)
		variants[name] = pair
	# Cross-fade transitions between every ordered pair of state-machine nodes.
	var fade := float(data.get("crossfade", 0.15))
	for from_name in all_nodes:
		for to_name in all_nodes:
			if from_name == to_name:
				continue
			var tr := AnimationNodeStateMachineTransition.new()
			tr.xfade_time = fade
			tr.reset = to_name != "locomotion"
			sm.add_transition(from_name, to_name, tr)
	return {
		"sm": sm,
		"states": states,
		"upper_states": upper_states,
		"variants": variants,
		"blend_paths": blend_paths,
		"speed_paths": speed_paths,
		"speed_points": speed_points,
		"all_nodes": all_nodes,
	}

func _make_blend_space(speed_points: Array) -> AnimationNodeBlendSpace1D:
	var bs := AnimationNodeBlendSpace1D.new()
	bs.min_space = 0.0
	var max_speed := 0.0
	for p in speed_points:
		max_speed = maxf(max_speed, float((p as Dictionary).get("speed", 0.0)))
	bs.max_space = maxf(max_speed, 0.001)
	bs.sync = true
	for p in speed_points:
		var pd: Dictionary = p
		var node := AnimationNodeAnimation.new()
		node.animation = StringName(str(pd.get("state", "idle")))
		bs.add_blend_point(node, float(pd.get("speed", 0.0)), -1, StringName(str(pd.get("state", "idle"))))
	return bs

func _loco_blend_tree(speed_points: Array) -> AnimationNodeBlendTree:
	var bt := AnimationNodeBlendTree.new()
	bt.add_node("blend", _make_blend_space(speed_points), Vector2(0, 0))
	bt.add_node("speed", AnimationNodeTimeScale.new(), Vector2(200, 0))
	bt.connect_node("speed", 0, "blend")
	bt.connect_node("output", 0, "speed")
	return bt

func _upper_blend_tree(variant_name: String, clip_name: String, speed_points: Array) -> AnimationNodeBlendTree:
	var bt := AnimationNodeBlendTree.new()
	bt.add_node("loco", _make_blend_space(speed_points), Vector2(0, 0))
	bt.add_node("speed", AnimationNodeTimeScale.new(), Vector2(180, 0))
	var clip_node := AnimationNodeAnimation.new()
	clip_node.animation = StringName(clip_name)
	bt.add_node("clip", clip_node, Vector2(0, 160))
	var mix := AnimationNodeBlend2.new()
	var upper_bones: Array = data.get("upper_body_bones", [])
	var lib := animation_player.get_animation_library("")
	var anim: Animation = lib.get_animation(clip_name) if lib != null else null
	mix.filter_enabled = false
	if anim != null:
		for t in anim.get_track_count():
			var tp := str(anim.track_get_path(t))
			var colon := tp.rfind(":")
			var bone := tp.substr(colon + 1) if colon >= 0 else ""
			mix.set_filter_path(NodePath(tp), upper_bones.has(bone))
	bt.add_node("mix", mix, Vector2(220, 80))
	bt.connect_node("mix", 0, "speed")
	bt.connect_node("speed", 0, "loco")
	bt.connect_node("mix", 1, "clip")
	bt.connect_node("output", 0, "mix")
	return bt

func _build_parts(yaw: float) -> void:
	var part_defs: Dictionary = data.get("parts", {})
	var inv_rot := Basis(Vector3.UP, -yaw)
	for part_name in PART_NAMES:
		if not part_defs.has(part_name):
			continue
		var def: Dictionary = part_defs[part_name]
		var bone_name := str(def.get("bone", ""))
		var bone_idx := skeleton.find_bone(bone_name)
		if bone_idx < 0:
			push_warning("HeroBody: bone '%s' missing for part '%s'" % [bone_name, part_name])
			continue
		var rest := skeleton.get_bone_global_rest(bone_idx)
		var target_skel: Transform3D
		if str(def.get("anchor", "bone")) == "rest":
			var rest_pos: Array = def.get("rest", [0.0, 0.0, 0.0])
			var hero_pos := Vector3(float(rest_pos[0]), float(rest_pos[1]), float(rest_pos[2]))
			target_skel = Transform3D(inv_rot, inv_rot * hero_pos)
		else:
			# Joint part: origin at the bone joint, axes model-aligned at rest.
			target_skel = Transform3D(inv_rot, rest.origin)
		var offset := rest.affine_inverse() * target_skel
		var attach := BoneAttachment3D.new()
		attach.name = "Attach_" + part_name
		attach.bone_name = bone_name
		skeleton.add_child(attach)
		_attachments.append(attach)
		var node := Node3D.new()
		node.name = part_name
		node.transform = offset
		attach.add_child(node)
		parts[part_name] = node
	for side in ["l", "r"]:
		if not parts.has("hand_" + side):
			continue
		var palm := Node3D.new()
		palm.name = "PalmGrip"
		parts["hand_" + side].add_child(palm)
		palm.position = Vector3(0.0, -0.035, -0.008)
		palm.rotation.z = PI * 0.5 if side == "r" else -PI * 0.5
		palms[side] = palm

# ---- internals -----------------------------------------------------------------

func _resolve(name: String) -> String:
	if _states.is_empty():
		return ""
	var key := str(STATE_ALIASES.get(name, name))
	return key if _states.has(key) else ""

func _natural_speed(loco_state: String) -> float:
	for p in _speed_points:
		var pd: Dictionary = p
		if str(pd.get("state", "")) == loco_state:
			return float(pd.get("speed", 0.0))
	return 0.0

func _nearest_locomotion_clip() -> String:
	if _speed_points.is_empty():
		return "idle"
	var best := str((_speed_points[0] as Dictionary).get("state", "idle"))
	var best_d := INF
	for p in _speed_points:
		var pd: Dictionary = p
		var d := absf(float(pd.get("speed", 0.0)) - ground_speed)
		if d < best_d:
			best_d = d
			best = str(pd.get("state", "idle"))
	return best

func _apply_speed() -> void:
	if _syncing or animation_tree == null or _speed_points.is_empty():
		return
	_syncing = true
	var min_s := float((_speed_points[0] as Dictionary).get("speed", 0.0))
	var max_s := float((_speed_points[_speed_points.size() - 1] as Dictionary).get("speed", 0.0))
	var clamped := clampf(ground_speed, min_s, max_s)
	var rate := 1.0
	var natural := _natural_speed_at(clamped)
	if ground_speed > 0.01 and natural > 0.01:
		rate = ground_speed / natural
	for path in _blend_paths:
		animation_tree.set(path, clamped)
	for path in _speed_paths:
		animation_tree.set(path, rate)
	for key in _upper_clip_nodes:
		var clip_list: Array = _upper_clip_nodes[key]
		for item in clip_list:
			var filter_node := item as AnimationNode
			if filter_node != null:
				filter_node.filter_enabled = ground_speed > UPPER_BODY_SPEED
	_syncing = false

## Natural planted-foot speed of the blended clip at a blend-space position (piecewise linear).
func _natural_speed_at(v: float) -> float:
	if _speed_points.is_empty():
		return 0.0
	var first: Dictionary = _speed_points[0]
	if v <= float(first.get("speed", 0.0)):
		return float(first.get("natural", 0.0))
	for i in range(_speed_points.size() - 1):
		var a: Dictionary = _speed_points[i]
		var b: Dictionary = _speed_points[i + 1]
		var sa := float(a.get("speed", 0.0))
		var sb := float(b.get("speed", 0.0))
		if v >= sa and v <= sb:
			var u := (v - sa) / (sb - sa) if sb > sa else 0.0
			return lerpf(float(a.get("natural", 0.0)), float(b.get("natural", 0.0)), u)
	var last: Dictionary = _speed_points[_speed_points.size() - 1]
	return float(last.get("natural", 0.0))
