extends SceneTree
## Imports the Quaternius pack animals used by data/beast_pack.json as .glb into
## assets/models/animals_q/ and writes measurements to .dl/animals_measure.json
## (true vertex bounds, facing, clips, material names/colours, foot-measured walk/gallop speed).
## Source: ~/dev/rpg-hub/downloads/quaternius_animals/gltf/glTF/<Name>.gltf (CC0, self-contained).
## Never runs anything from the download folder: it is only read as data by GLTFDocument.

const SRC_DIR := "/Users/liang/dev/rpg-hub/downloads/quaternius_animals/gltf/glTF/"
const OUT_DIR := "res://assets/models/animals_q"
const DATA_PATH := "res://data/beast_pack.json"

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var raw := FileAccess.get_file_as_string(DATA_PATH)
	var cfg: Dictionary = JSON.parse_string(raw) as Dictionary
	if cfg.is_empty():
		push_error("beast_pack.json missing")
		quit(1)
		return
	var used: Array[String] = []
	for enemy_id in cfg.get("pairs", {}):
		var pack := str((cfg.pairs[enemy_id] as Dictionary).get("pack", ""))
		if pack != "" and not pack in used:
			used.append(pack)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var report := {}
	for animal in used:
		var src: String = SRC_DIR + animal + ".gltf"
		if not FileAccess.file_exists(src):
			push_error("missing source " + src)
			continue
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		var err := doc.append_from_file(src, state)
		if err != OK:
			push_error("append_from_file %s: %d" % [animal, err])
			continue
		var out_path: String = "%s/%s.glb" % [OUT_DIR, animal.to_lower()]
		var buffer := doc.generate_buffer(state)
		if buffer.is_empty():
			push_error("empty glb for " + animal)
			continue
		var f := FileAccess.open(out_path, FileAccess.WRITE)
		if f == null:
			push_error("cannot write " + out_path)
			continue
		f.store_buffer(buffer)
		f.close()
		var scene := doc.generate_scene(state) as Node3D
		if scene == null:
			push_error("no scene for " + animal)
			continue
		root.add_child(scene)
		await process_frame
		var measured := _measure(scene)
		measured["file"] = out_path
		measured["glb_bytes"] = buffer.size()
		report[animal] = measured
		scene.queue_free()
		await process_frame
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://.dl"))
	var out := FileAccess.open("res://.dl/animals_measure.json", FileAccess.WRITE)
	out.store_string(JSON.stringify(report, "  "))
	out.close()
	print("IMPORTED %d animals: %s" % [used.size(), ", ".join(used)])
	quit(0)

func _vertex_bounds(mi: MeshInstance3D) -> AABB:
	var each := AABB()
	var have := false
	var xform := mi.global_transform
	for si in mi.mesh.get_surface_count():
		var arrays := mi.mesh.surface_get_arrays(si)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for v in verts:
			var p: Vector3 = xform * v
			if not have:
				each = AABB(p, Vector3.ZERO)
				have = true
			else:
				each = each.expand(p)
	return each

func _measure(scene: Node3D) -> Dictionary:
	var anim_player: AnimationPlayer = null
	var skel: Skeleton3D = null
	for n in scene.find_children("*", "AnimationPlayer", true, false):
		anim_player = n as AnimationPlayer
		break
	for n in scene.find_children("*", "Skeleton3D", true, false):
		skel = n as Skeleton3D
		break
	var clips := {}
	if anim_player != null:
		for a in anim_player.get_animation_list():
			var anim := anim_player.get_animation(str(a))
			if anim != null:
				clips[str(a)] = snappedf(anim.length, 0.001)
	var mats := {}
	var mesh_materials := {}
	var bounds := AABB()
	var have := false
	for n in scene.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var box := _vertex_bounds(mi)
		if box.size == Vector3.ZERO:
			continue
		if not have:
			bounds = box
			have = true
		else:
			bounds = bounds.expand(box.position).expand(box.end)
		for si in mi.mesh.get_surface_count():
			var m := mi.get_active_material(si) as BaseMaterial3D
			if m != null:
				mats[m.resource_name] = m.albedo_color
		var names: Array[String] = []
		for si in mi.mesh.get_surface_count():
			var sm := mi.mesh.surface_get_material(si) as BaseMaterial3D
			if sm != null:
				names.append(sm.resource_name)
			else:
				var am := mi.get_active_material(si) as BaseMaterial3D
				if am != null:
					names.append(am.resource_name)
		mesh_materials[str(mi.name)] = names
	var facing := 0.0
	var head_z := 0.0
	if skel != null:
		var head_idx := skel.find_bone("Head")
		if head_idx >= 0:
			head_z = skel.get_bone_global_pose(head_idx).origin.z
		if head_z > 0.0:
			facing = 180.0
	var speeds := {}
	if anim_player != null and skel != null:
		for clip in ["Walk", "Gallop"]:
			if clips.has(clip):
				speeds[clip.to_lower()] = _clip_speed(anim_player, skel, clip, float(clips[clip]))
	return {
		"bounds": {"pos": bounds.position, "size": bounds.size},
		"native_height": snappedf(bounds.size.y, 0.001),
		"native_min_y": snappedf(bounds.position.y, 0.001),
		"length": snappedf(bounds.size.z, 0.001),
		"width": snappedf(bounds.size.x, 0.001),
		"head_local_z": snappedf(head_z, 0.001),
		"yaw_offset_deg": facing,
		"clips": clips,
		"materials": mats,
		"mesh_materials": mesh_materials,
		"speeds": speeds,
	}

## Foot bones (the IK foot targets, at ground contact) over one cycle: the stance phase is
## the lowest part of each foot's height curve; the backward drift rate there in model space
## is the ground speed the clip was authored for (native scale).
func _clip_speed(anim_player: AnimationPlayer, skel: Skeleton3D, clip: String, length: float) -> Dictionary:
	var samples := 32
	var speeds: Array[float] = []
	var ranges := {}
	anim_player.play(clip)
	for foot in ["FF.L", "FF.R", "FFB.L", "FFB.R"]:
		var idx := skel.find_bone(foot)
		if idx < 0:
			continue
		var pts: Array[Vector3] = []
		for i in samples:
			var t := length * float(i) / float(samples)
			anim_player.seek(t, true)
			pts.append(skel.get_bone_global_pose(idx).origin)
		var min_y := INF
		var max_y := -INF
		var min_z := INF
		var max_z := -INF
		for p in pts:
			min_y = minf(min_y, p.y)
			max_y = maxf(max_y, p.y)
			min_z = minf(min_z, p.z)
			max_z = maxf(max_z, p.z)
		ranges[foot] = snappedf(max_z - min_z, 0.001)
		var threshold := min_y + (max_y - min_y) * 0.25
		var best := 0.0
		var best_run := 0
		for start in samples:
			if pts[start].y > threshold or pts[(start + samples - 1) % samples].y <= threshold:
				continue
			var run := 0
			var drift := 0.0
			var j := start
			while pts[j % samples].y <= threshold and run < samples:
				var a := pts[j % samples]
				var b := pts[(j + 1) % samples]
				if b.y <= threshold:
					drift += b.z - a.z
				run += 1
				j += 1
			if run > best_run:
				best_run = run
				best = drift
		if best_run >= 2:
			var dt := length * float(best_run) / float(samples)
			speeds.append(absf(best / dt))
	var total := 0.0
	for v in speeds:
		total += v
	return {
		"speed": snappedf(total / maxf(float(speeds.size()), 1.0), 0.01),
		"per_foot": speeds,
		"foot_z_range": ranges,
		"length": snappedf(length, 0.001),
	}
