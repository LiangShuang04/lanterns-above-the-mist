@tool
extends EditorScenePostImport
## Import-time humanoid retarget for the hero animation GLBs (ual1, ual2, and later a
## Mixamo-rigged Tripo mesh). Uses Godot's built-in SkeletonProfileHumanoid + BoneMap:
## renames the skeleton bones to the profile names, rewrites animation track paths to
## those names, drops tracks for unmapped helper bones and adds a RetargetModifier3D
## with the profile so every clip plays from one humanoid skeleton.

const BONE_MAP_DIR := "res://assets/models/cultivator_anim/"
const BONE_MAPS: Array[String] = ["bone_map_ual1.tres", "bone_map_ual2.tres", "bone_map_mixamo.tres"]

func _post_import(scene: Node) -> Object:
	var skel := _find(scene, "Skeleton3D") as Skeleton3D
	if skel == null:
		return scene
	var bm := _pick_bone_map(skel)
	if bm == null:
		return scene
	var profile := bm.get_profile() as SkeletonProfile
	if profile == null:
		return scene
	var renamed := {}
	var skip := {}
	var indexes: Array[int] = []
	var targets: Array[StringName] = []
	for i in profile.bone_size:
		var profile_bone := profile.get_bone_name(i)
		var src := bm.get_skeleton_bone_name(profile_bone)
		if src == &"":
			continue
		var idx := skel.find_bone(src)
		if idx < 0:
			continue
		renamed[String(src)] = String(profile_bone)
		indexes.append(idx)
		targets.append(profile_bone)
	# Old names that are being replaced are remapped; other old bones are unmapped.
	var old_names: Array[String] = []
	for b in skel.get_bone_count():
		old_names.append(String(skel.get_bone_name(b)))
	for i in indexes.size():
		skel.set_bone_name(indexes[i], targets[i])
	for skin_node in scene.find_children("*", "MeshInstance3D", true, false):
		var mi := skin_node as MeshInstance3D
		if mi.skin != null:
			for bi in mi.skin.get_bind_count():
				var bn := String(mi.skin.get_bind_name(bi))
				if renamed.has(bn):
					mi.skin.set_bind_name(bi, StringName(renamed[bn]))
	if not skel.has_node("RetargetModifier3D"):
		var modifier := RetargetModifier3D.new()
		modifier.name = "RetargetModifier3D"
		modifier.profile = profile
		skel.add_child(modifier)
		modifier.owner = scene
	_rewrite_animations(scene, renamed, old_names)
	return scene

func _find(n: Node, cls: String) -> Node:
	if n.is_class(cls):
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r:
			return r
	return null

func _pick_bone_map(skel: Skeleton3D) -> BoneMap:
	var best: BoneMap = null
	var best_score := -1
	for file in BONE_MAPS:
		var path := BONE_MAP_DIR + file
		if not ResourceLoader.exists(path):
			continue
		var bm := ResourceLoader.load(path) as BoneMap
		if bm == null or bm.get_profile() == null:
			continue
		var profile := bm.get_profile()
		var score := 0
		for i in profile.bone_size:
			var src := bm.get_skeleton_bone_name(profile.get_bone_name(i))
			if src != &"" and skel.find_bone(src) >= 0:
				score += 1
		if score > best_score:
			best_score = score
			best = bm
	return best if best_score >= 20 else null

func _rewrite_animations(scene: Node, renamed: Dictionary, old_names: Array[String]) -> void:
	for ap_node in scene.find_children("*", "AnimationPlayer", true, false):
		var ap := ap_node as AnimationPlayer
		if ap == null:
			continue
		var lib_names := ap.get_animation_library_list()
		for lib_name in lib_names:
			var lib := ap.get_animation_library(lib_name)
			for anim_name in lib.get_animation_list():
				var anim := lib.get_animation(anim_name)
				if anim == null:
					continue
				for t in range(anim.get_track_count() - 1, -1, -1):
					var path := anim.track_get_path(t)
					var path_text := str(path)
					var bone_name := path_text.get_slice(":", 1)
					if not old_names.has(bone_name):
						continue
					if renamed.has(bone_name):
						var node_part := path_text.get_slice(":", 0)
						anim.track_set_path(t, NodePath(node_part + ":" + str(renamed[bone_name])))
					else:
						anim.remove_track(t)
