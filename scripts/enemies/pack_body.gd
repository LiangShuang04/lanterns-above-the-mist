class_name PackBody
extends Node3D
## One Quaternius pack animal body, dressed with our fur/hide material library and driven
## by the clips mapped in data/beast_pack.json. Used by PackDriver (on a real enemy) and by
## BeastCompareActor (in the compare spot). Only the body and its clips live here.

const DATA_PATH := "res://data/beast_pack.json"
const LOOPING_ROLES := ["idle", "walk", "run", "eat"]
const FALLBACK_ATTACK_CLIPS := ["Attack", "Attack_Headbutt", "Attack_Kick"]

static var _config_cache: Dictionary = {}

static func config() -> Dictionary:
	if _config_cache.is_empty() and FileAccess.file_exists(DATA_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
		if parsed is Dictionary:
			_config_cache = parsed as Dictionary
	return _config_cache

static func reset_config() -> void:
	_config_cache = {}

static func clips_config() -> Dictionary:
	var raw: Variant = config().get("clips", {})
	return raw if raw is Dictionary else {}

static func animal_config(pack_name: String) -> Dictionary:
	var animals: Variant = config().get("animals", {})
	if animals is Dictionary and (animals as Dictionary).get(pack_name) is Dictionary:
		return (animals as Dictionary)[pack_name] as Dictionary
	return {}

static func material_rules(pack_name: String) -> Dictionary:
	var rules: Variant = config().get("materials", {})
	if not (rules is Dictionary):
		return {}
	var out: Dictionary = {}
	var default_rules: Variant = (rules as Dictionary).get("_default")
	if default_rules is Dictionary:
		for key in (default_rules as Dictionary):
			out[str(key).to_lower()] = (default_rules as Dictionary)[key]
	var own: Variant = (rules as Dictionary).get(pack_name)
	if own is Dictionary:
		for key in (own as Dictionary):
			out[str(key).to_lower()] = (own as Dictionary)[key]
	return out

var pack_name := ""
var target_height := 1.0
var native_height := 1.0
var scale_factor := 1.0
var native_walk_speed := 1.0
var native_run_speed := 3.0
var pivot: Node3D
var orient: Node3D
var instance: Node3D
var anim: AnimationPlayer
var skeleton: Skeleton3D
var meshes: Array[MeshInstance3D] = []
var clips: Dictionary = {}
var clip_lengths: Dictionary = {}
var current_role := ""
var current_clip := ""
var playback_speed := 1.0
var built := false

## Builds the animal, scaled so its rest pose is target_height tall with its feet at y = 0.
func build(p_pack_name: String, p_target_height: float) -> bool:
	pack_name = p_pack_name
	target_height = maxf(p_target_height, 0.05)
	var cfg: Dictionary = animal_config(pack_name)
	var path := str(cfg.get("file", "res://assets/models/animals_q/%s.glb" % pack_name.to_lower()))
	if not ResourceLoader.exists(path):
		push_warning("PackBody: missing model %s" % path)
		return false
	var scene := load(path) as PackedScene
	if scene == null:
		push_warning("PackBody: cannot load %s" % path)
		return false
	instance = scene.instantiate() as Node3D
	if instance == null:
		return false
	orient = Node3D.new()
	orient.name = "Orient"
	orient.rotation_degrees.y = float(cfg.get("yaw_offset_deg", 0.0))
	orient.add_child(instance)
	pivot = Node3D.new()
	pivot.name = "Pivot"
	pivot.add_child(orient)
	add_child(pivot)
	pivot.scale = Vector3.ONE
	native_height = float(cfg.get("native_height", 0.0))
	if native_height <= 0.0:
		var measured := _vertex_bounds(instance)
		native_height = maxf(measured.size.y, 0.01)
		orient.position.y = -measured.position.y
		if not cfg.has("native_min_y"):
			orient.position.y = -measured.position.y
	else:
		orient.position.y = -float(cfg.get("native_min_y", 0.0))
	scale_factor = target_height / maxf(native_height, 0.001)
	pivot.scale = Vector3.ONE * scale_factor
	anim = _find_anim(instance)
	skeleton = _find_skeleton(instance)
	if anim != null:
		anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_PHYSICS
		_prepare_library()
	_dress()
	meshes.clear()
	for node in instance.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		mi.visibility_range_end = 70.0
		meshes.append(mi)
	native_walk_speed = maxf(float(cfg.get("walk_mps", 1.0)), 0.05)
	native_run_speed = maxf(float(cfg.get("gallop_mps", 3.0)), 0.05)
	built = true
	play_role("idle")
	return true

func _find_anim(root: Node) -> AnimationPlayer:
	for node in root.find_children("*", "AnimationPlayer", true, false):
		if node is AnimationPlayer:
			return node as AnimationPlayer
	return null

func _find_skeleton(root: Node) -> Skeleton3D:
	for node in root.find_children("*", "Skeleton3D", true, false):
		if node is Skeleton3D:
			return node as Skeleton3D
	return null

## Per-instance copy of the imported clip library with our role clips (named "role_<role>")
## and the right loop mode; the imported source animations are left untouched.
func _prepare_library() -> void:
	var source := anim.get_animation_library("")
	if source == null:
		return
	var library := AnimationLibrary.new()
	for clip_name in source.get_animation_list():
		var source_anim := source.get_animation(clip_name)
		if source_anim != null:
			library.add_animation(clip_name, source_anim.duplicate())
	anim.remove_animation_library("")
	anim.add_animation_library("", library)
	var rules := clips_config()
	var available := {}
	for clip_name in library.get_animation_list():
		available[str(clip_name)] = true
	for role in ["idle", "walk", "run", "attack", "hit", "death", "eat"]:
		var candidates: Array = []
		if rules.get(role) is Array:
			for entry in rules[role]:
				candidates.append(str(entry))
		if role == "attack":
			var attack_clip := str(animal_config(pack_name).get("attack_clip", ""))
			if attack_clip != "":
				candidates.push_front(attack_clip)
			for fallback in FALLBACK_ATTACK_CLIPS:
				if not fallback in candidates:
					candidates.append(fallback)
		var chosen := ""
		for candidate in candidates:
			if available.has(candidate):
				chosen = candidate
				break
		if chosen == "":
			continue
		var dup := library.get_animation(chosen).duplicate() as Animation
		if dup == null:
			continue
		dup.loop_mode = Animation.LOOP_LINEAR if role in LOOPING_ROLES else Animation.LOOP_NONE
		var role_name := "role_%s" % role
		if library.has_animation(role_name):
			library.remove_animation(role_name)
		library.add_animation(role_name, dup)
		clips[role] = role_name
		clip_lengths[role] = dup.length

## Believability pass (AC-4): every surface gets a library material instead of a flat colour.
## hide/fur uses our hide kind (scanned or procedural grain, normal detail, rim, roughness),
## eyes are glossy glass, hooves leather, horns/antlers/beaks bone; the original albedo
## colour is kept as the tint.
func _dress() -> void:
	var rules := material_rules(pack_name)
	for node in instance.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for index in mi.mesh.get_surface_count():
			var source := mi.get_active_material(index) as BaseMaterial3D
			var source_name := source.resource_name if source != null else ""
			var tint := source.albedo_color if source != null else Color(1, 1, 1)
			var kind := kind_for(source_name, tint, rules)
			mi.set_surface_override_material(index, Materials.get_material(kind, tint, false, 1.0))

static func _norm_name(material_name: String) -> String:
	var out := ""
	for i in material_name.length():
		var code := material_name.unicode_at(i)
		if code >= 65 and code <= 90:
			out += char(code + 32)
		elif (code >= 48 and code <= 57) or (code >= 97 and code <= 122):
			out += char(code)
	return out

## The glTF importer rewrites material names (Material.011 -> Material_0112, Eyes -> Eyes2),
## so names are matched on letters+digits only, prefix-style, longest rule first.
static func kind_for(material_name: String, tint: Color, rules: Dictionary = {}) -> String:
	var lname := _norm_name(material_name)
	var best_key := ""
	var best_kind := ""
	for raw_key in rules:
		var nkey := _norm_name(str(raw_key))
		if nkey == "":
			continue
		if lname == nkey or lname.begins_with(nkey):
			if nkey.length() > best_key.length():
				var value: Variant = rules.get(raw_key)
				if value is String and str(value) != "":
					best_key = nkey
					best_kind = str(value)
	if best_kind != "":
		return best_kind
	# Generic names ("Material", "Material.001", Stag/Husky): dark near-black parts are eyes,
	# everything else is fur/hide.
	if tint.v < 0.13:
		return "glass"
	return "hide"

func has_clip(role: String) -> bool:
	return clips.has(role)

## Plays a role clip. ground_speed > 0 scales walk/run playback to the actual speed so the
## feet do not slide; fit_duration > 0 stretches a one-shot (attack) to the enemy's timing.
func play_role(role: String, ground_speed := 0.0, fit_duration := 0.0) -> void:
	if anim == null or not clips.has(role):
		return
	var clip_name: String = str(clips[role])
	if anim.is_playing() and role == current_role:
		_update_speed(role, ground_speed, fit_duration)
		return
	current_role = role
	current_clip = clip_name
	anim.play(clip_name, 0.12)
	if not LOOPING_ROLES.has(role):
		anim.seek(0.0, true)
	_update_speed(role, ground_speed, fit_duration)

func restart_role(role: String, fit_duration := 0.0) -> void:
	if anim == null or not clips.has(role):
		return
	current_role = role
	current_clip = str(clips[role])
	anim.stop()
	anim.play(current_clip, 0.05)
	anim.seek(0.0, true)
	_update_speed(role, 0.0, fit_duration)

func _update_speed(role: String, ground_speed: float, fit_duration: float) -> void:
	if anim == null:
		return
	playback_speed = 1.0
	if fit_duration > 0.0:
		var length := float(clip_lengths.get(role, 0.0))
		if length > 0.0:
			playback_speed = clampf(length / fit_duration, 0.3, 3.0)
	elif role == "walk" and ground_speed > 0.0:
		playback_speed = clampf(ground_speed / maxf(native_walk_speed * scale_factor, 0.01), 0.3, 4.0)
	elif role == "run" and ground_speed > 0.0:
		playback_speed = clampf(ground_speed / maxf(native_run_speed * scale_factor, 0.01), 0.3, 4.0)
	anim.speed_scale = playback_speed

## Stops/starts the animation player when the body is hidden/shown (inactive bodies cost
## nothing while our own beasts are the active set).
func set_active(on: bool) -> void:
	visible = on
	if anim == null:
		return
	anim.active = on
	if on and current_clip != "" and anim.current_animation != current_clip:
		anim.play(current_clip, 0.05)

func set_hit_flash(overlay: Material, active: bool) -> void:
	for mesh_instance in meshes:
		if is_instance_valid(mesh_instance):
			mesh_instance.material_overlay = overlay if active else null

## Ground speed the walk clip is authored for at this build scale (m/s).
func walk_ground_speed() -> float:
	return native_walk_speed * scale_factor

## Ground speed the gallop clip is authored for at this build scale (m/s).
func run_ground_speed() -> float:
	return native_run_speed * scale_factor

static func _vertex_bounds(root: Node3D) -> AABB:
	var result := AABB()
	var have := false
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var box := mi.mesh.get_aabb()
		var xform := _relative_transform(root, mi)
		for corner in 8:
			var p: Vector3 = xform * box.get_endpoint(corner)
			if not have:
				result = AABB(p, Vector3.ZERO)
				have = true
			else:
				result = result.expand(p)
	return result

static func _relative_transform(root: Node3D, node: Node3D) -> Transform3D:
	var xform := Transform3D.IDENTITY
	var current: Node = node
	while current != null and current != root:
		if current is Node3D:
			xform = (current as Node3D).transform * xform
		current = current.get_parent()
	return xform
