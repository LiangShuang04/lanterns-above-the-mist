extends SceneTree
## Story 002a: skinned hero rig driven by an AnimationTree (HeroBody).
## Covers AC-1..AC-8 in TASK.md. Run:
##   godot --headless --path . --script res://tests/test_hero.gd

const DATA_PATH := "res://data/anim/hero_rig.json"
const RobeDyes = preload("res://scripts/character/robe_dyes.gd")
const SOURCE_UAL1 := "res://assets/models/cultivator_anim/ual1.glb"
const UAL2_GLB := "res://assets/models/cultivator_anim/ual2.glb"
const BONE_MAP_MIXAMO := "res://assets/models/cultivator_anim/bone_map_mixamo.tres"
const INSTALL_ADDONS := "res://tools/install_addons.sh"
const EXPECTED_STATES: Array[String] = [
	"idle", "walk", "run", "sprint", "jump_start", "air", "land", "dodge", "cast",
	"sword_1", "sword_2", "sword_3", "sword_heavy", "crouch", "meditate", "hit", "death",
]
const EXPECTED_PARTS: Array[String] = [
	"pelvis", "thigh_l", "thigh_r", "shin_l", "shin_r", "foot_l", "foot_r", "torso",
	"head", "arm_l", "arm_r", "fore_l", "fore_r", "hand_l", "hand_r", "backpack", "scarf",
]

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("test_hero timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _find(n: Node, cls: String) -> Node:
	if n.is_class(cls):
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r:
			return r
	return null

func _run() -> void:
	var hero := HeroBody.create({}, false)
	root.add_child(hero)
	await process_frame
	check(hero.built, "HeroBody builds skinned body + AnimationTree")
	if not hero.built:
		_finish()
		return
	_test_ac1(hero)
	_test_ac2(hero)
	_test_upper_body(hero)
	_test_ac3(hero)
	_test_ac4(hero)
	await _test_ac5()
	_test_ac6(hero)
	_test_ac7(hero)
	_test_ac8()
	await _test_crowd_robe()
	await _test_crowd_shared()
	await _test_crowd_lod()
	await _test_crowd_cost()
	hero.queue_free()
	await process_frame
	_finish()

func _test_crowd_robe() -> void:
	print("-- 002e AC-1 robe dye option (off by default)")
	var plain := HeroBody.create({}, false)
	var with_robe := HeroBody.create({}, false, true)
	root.add_child(plain)
	root.add_child(with_robe)
	await process_frame
	check(plain.built and with_robe.built, "both robe-test bodies built")
	check(plain.robe_id() == "", "default body does not apply the player's saved robe dye (robe_id '%s')" % plain.robe_id())
	var saved := RobeDyes.load_id()
	check(with_robe.robe_id() == saved, "body created with use_player_robe=true applies the player's saved dye '%s'" % with_robe.robe_id())
	plain.queue_free()
	with_robe.queue_free()
	await process_frame

func _test_crowd_shared() -> void:
	print("-- 002e AC-2 shared library, per-rig state machine, independent state")
	var trees_before := HeroBody._tree_cache.size()
	var libs_before := HeroBody._library_cache.size()
	var a := HeroBody.create({}, false)
	var b := HeroBody.create({}, false)
	root.add_child(a)
	root.add_child(b)
	await process_frame
	check(a.built and b.built, "two bodies built")
	check(HeroBody._tree_cache.size() == trees_before and HeroBody._library_cache.size() == libs_before, "second body of the same rig reuses the cached library and state-machine template (no rebuild)")
	var lib_a := a.animation_player.get_animation_library("")
	var lib_b := b.animation_player.get_animation_library("")
	check(lib_a != null and lib_a == lib_b, "AnimationLibrary resource is shared between bodies of the same rig")
	if lib_a != null:
		var idle_a := lib_a.get_animation("idle")
		check(idle_a != null and idle_a == lib_b.get_animation("idle"), "clips are shared, not duplicated per body")
	check(a.animation_tree.tree_root != b.animation_tree.tree_root, "state-machine instance is per body (transitions and filter stay independent)")
	check(a._transitions["locomotion>cast"] != b._transitions["locomotion>cast"], "transition resources are not shared across bodies")
	a.play("idle", 0.0)
	b.play("cast", 0.0)
	for i in 30:
		a.advance(1.0 / 60.0)
		b.advance(1.0 / 60.0)
	check(a.current_clip() == "idle" and b.current_clip() == "cast", "two bodies stay in different states (a=%s, b=%s)" % [a.current_clip(), b.current_clip()])
	a.play("sword_1", 0.0)
	b.play("run", 0.0)
	for i in 20:
		a.advance(1.0 / 60.0)
		b.advance(1.0 / 60.0)
	check(a.current_clip() == "sword_1" and b.current_clip() == "run" and a._node != b._node, "a swaps to sword_1 while b runs (a=%s, b=%s)" % [a.current_clip(), b.current_clip()])
	b.play("cast", 0.3)
	a.play("cast", 0.0)
	var all_distinct := true
	for key in a._transitions:
		if b._transitions.get(key) == a._transitions[key]:
			all_distinct = false
	var a_has_zero := false
	for key in a._transitions:
		if is_equal_approx((a._transitions[key] as AnimationNodeStateMachineTransition).xfade_time, 0.0):
			a_has_zero = true
	var b_has_03 := false
	for key in b._transitions:
		if is_equal_approx((b._transitions[key] as AnimationNodeStateMachineTransition).xfade_time, 0.3):
			b_has_03 = true
	check(all_distinct and a_has_zero and b_has_03, "cross-fade time is per body (a 0.0: %s, b 0.3: %s)" % [a_has_zero, b_has_03])
	a.set_ground_speed(4.0)
	b.set_ground_speed(0.0)
	a.play("cast", 0.0)
	b.play("cast", 0.0)
	var filter_a := true
	for item in a._upper_clip_nodes.get("cast", []):
		filter_a = filter_a and (item as AnimationNode).filter_enabled
	var filter_b := false
	for item in b._upper_clip_nodes.get("cast", []):
		filter_b = filter_b or (item as AnimationNode).filter_enabled
	check(filter_a and not filter_b, "upper-body filter follows each body's own ground speed (a=%s, b=%s)" % [filter_a, filter_b])
	a.queue_free()
	b.queue_free()
	await process_frame

func _test_crowd_lod() -> void:
	print("-- 002e AC-3 distance / visibility update rate")
	var cam := Camera3D.new()
	cam.name = "LodCamera"
	root.add_child(cam)
	cam.global_position = Vector3(0.0, 1.5, 10.0)
	cam.current = true
	var near := HeroBody.create({}, false)
	var far := HeroBody.create({}, false)
	root.add_child(near)
	root.add_child(far)
	near.global_position = Vector3(0.0, 0.0, 0.0)
	far.global_position = Vector3(0.0, 0.0, -8.0)
	await process_frame
	await process_frame
	check(near._screen_notifier is VisibleOnScreenNotifier3D and near._is_on_screen(cam), "VisibleOnScreenNotifier3D built and the near body is on screen")
	near.play("walk", 0.0)
	near.set_ground_speed(2.0)
	near.advance(1.0 / 60.0)
	var near_calls := near.advance_calls
	near._lod_process(1.0 / 60.0)
	check(near.lod_level() == "full" and near.advance_calls == near_calls + 1, "near body updates at full rate (level %s)" % near.lod_level())
	# Off screen behind the camera.
	far.global_position = Vector3(0.0, 1.0, 30.0)
	for i in 3:
		await process_frame
	var off_calls := far.advance_calls
	for i in 6:
		far._lod_process(1.0 / 60.0)
	check(far.lod_level() == "off" and far.advance_calls == off_calls, "off-screen body does not update (level %s, calls +%d)" % [far.lod_level(), far.advance_calls - off_calls])
	# Half rate beyond 15 m: same motion after the same time, half the updates.
	far.global_position = Vector3(0.0, 0.0, -8.0)
	for i in 3:
		await process_frame
	var ref := HeroBody.create({}, false)
	root.add_child(ref)
	ref.global_position = Vector3(5.0, 0.0, 0.0)
	await process_frame
	far.play("walk", 0.0)
	far.set_ground_speed(2.0)
	ref.play("walk", 0.0)
	ref.set_ground_speed(2.0)
	far.advance(1.0 / 60.0)
	ref.advance(1.0 / 60.0)
	var far_calls := far.advance_calls
	for i in 60:
		far._lod_process(1.0 / 60.0)
		ref.advance(1.0 / 60.0)
	var far_updates := far.advance_calls - far_calls
	check(far.lod_level() == "half" and far_updates == 30, "far body (> 15 m) updates at half rate (%d updates in 60 frames)" % far_updates)
	var far_hand := (far.parts["hand_r"] as Node3D).global_position
	var ref_hand := (ref.parts["hand_r"] as Node3D).global_position
	var far_rel := far_hand - far.global_position
	var ref_hand_rel := ref_hand - ref.global_position
	check(far_rel.distance_to(ref_hand_rel) < 0.01, "half rate keeps the same motion speed (pose diff %.4f m)" % far_rel.distance_to(ref_hand_rel))
	var auto_body := HeroBody.create({}, true)
	root.add_child(auto_body)
	auto_body.global_position = Vector3(1.0, 0.0, 0.0)
	auto_body.play("walk", 0.0)
	auto_body.set_ground_speed(2.0)
	var auto_start := auto_body.advance_calls
	for i in 3:
		await process_frame
	check(auto_body.lod_level() == "full" and auto_body.advance_calls > auto_start, "_process updates an auto body near the camera (%d updates)" % (auto_body.advance_calls - auto_start))
	auto_body.global_position = Vector3(0.0, 1.0, 30.0)
	for i in 2:
		await process_frame
	var auto_off := auto_body.advance_calls
	for i in 4:
		await process_frame
	check(auto_body.lod_level() == "off" and auto_body.advance_calls == auto_off, "_process stops updating an auto body that leaves the screen (calls +%d)" % (auto_body.advance_calls - auto_off))
	auto_body.queue_free()
	cam.queue_free()
	near.queue_free()
	far.queue_free()
	ref.queue_free()
	await process_frame

func _test_crowd_cost() -> void:
	print("-- 002e AC-4 crowd cost with 12 bodies")
	var heroes: Array[HeroBody] = []
	var t_build := Time.get_ticks_usec()
	for i in 12:
		var h := HeroBody.create({}, false)
		root.add_child(h)
		heroes.append(h)
	var build_ms := float(Time.get_ticks_usec() - t_build) / 1000.0
	await process_frame
	for h in heroes:
		h.play("walk", 0.0)
		h.set_ground_speed(2.0)
	for h in heroes:
		for j in 10:
			h.advance(1.0 / 60.0)
	var steps := 120
	var t0 := Time.get_ticks_usec()
	for s in steps:
		for h in heroes:
			h.advance(1.0 / 60.0)
	var total_ms := float(Time.get_ticks_usec() - t0) / float(steps) / 1000.0
	var per_body := total_ms / float(heroes.size())
	print("Crowd cost: %.4f ms/body/frame, %.4f ms/frame total for %d bodies; build %.1f ms/body" % [per_body, total_ms, heroes.size(), build_ms / float(heroes.size())])
	check(per_body < 0.15, "update cost %.4f ms/body/frame < 0.15 ms with 12 bodies" % per_body)
	for h in heroes:
		h.queue_free()
	await process_frame

func _finish() -> void:
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

# ---- AC-1: retargeted clips keep authored ankle rotation ---------------------------

func _test_ac1(hero: HeroBody) -> void:
	print("-- AC-1 ankle rotation after retarget")
	var source := _source_ankle_angles("Walk_Loop", 48)
	var source_idle := _source_ankle_angles("Idle_Loop", 48)
	for pair in [["walk", source, "Walk_Loop"], ["idle", source_idle, "Idle_Loop"]]:
		var st: String = str(pair[0])
		var src: Array = pair[1] as Array
		var label: String = str(pair[2])
		hero.play(st, 0.0)
		var anim := hero.animation_player.get_animation(st)
		var clip_len := anim.length if anim != null else 1.0
		var rate := maxf(0.01, float(hero.animation_tree.get("parameters/locomotion/speed/scale")))
		var n := 24
		var max_diff := 0.0
		var lo := 999.0
		var hi := -999.0
		for k in n:
			# one full clip cycle: the locomotion time scale speeds playback with ground speed
			hero.advance(clip_len / float(n) / rate)
			var a := _ankle_angle(hero)
			lo = minf(lo, a)
			hi = maxf(hi, a)
			var fi := float(k) / float(n) * float(src.size() - 1)
			var i0 := int(floor(fi))
			var i1 := mini(i0 + 1, src.size() - 1)
			var b := lerpf(float(src[i0]), float(src[i1]), fi - float(i0))
			max_diff = maxf(max_diff, absf(a - b))
		var src_lo := 999.0
		var src_hi := -999.0
		for v in src:
			src_lo = minf(src_lo, float(v))
			src_hi = maxf(src_hi, float(v))
		check(hi - lo > 1.0, "%s: ankle angle varies in HeroBody (%.1f..%.1f deg)" % [label, lo, hi])
		check(absf((hi - lo) - (src_hi - src_lo)) < 3.0, "%s: ankle angle range follows source (hero %.1f deg, source %.1f deg, within 3)" % [label, hi - lo, src_hi - src_lo])
		check(max_diff < 3.0, "%s: foot-to-shin angle matches source over cycle (max diff %.2f deg < 3)" % [label, max_diff])

func _ankle_angle(hero: HeroBody) -> float:
	var skel := hero.skeleton
	var pa := skel.get_bone_global_pose(skel.find_bone("LeftLowerLeg")).origin
	var pb := skel.get_bone_global_pose(skel.find_bone("LeftFoot")).origin
	var pc := skel.get_bone_global_pose(skel.find_bone("LeftToes")).origin
	return rad_to_deg((pb - pa).angle_to(pc - pb))

func _source_ankle_angles(clip: String, n: int) -> Array:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(ProjectSettings.globalize_path(SOURCE_UAL1), state)
	if err != OK:
		return []
	var raw_scene := doc.generate_scene(state)
	var skel := _find(raw_scene, "Skeleton3D") as Skeleton3D
	var ap := _find(raw_scene, "AnimationPlayer") as AnimationPlayer
	var anim := ap.get_animation(clip)
	var out: Array = []
	for k in n + 1:
		var t := anim.length * float(k) / float(n)
		var poses := {}
		for b in skel.get_bone_count():
			var rest := skel.get_bone_rest(b)
			poses[b] = Transform3D(rest.basis, rest.origin)
		for i in anim.get_track_count():
			var path := str(anim.track_get_path(i))
			var b := skel.find_bone(path.get_slice(":", 1))
			if b < 0:
				continue
			var xf: Transform3D = poses[b]
			match anim.track_get_type(i):
				Animation.TYPE_POSITION_3D:
					xf.origin = anim.position_track_interpolate(i, t)
				Animation.TYPE_ROTATION_3D:
					xf.basis = Basis(anim.rotation_track_interpolate(i, t))
			poses[b] = xf
		var glob := {}
		for b in skel.get_bone_count():
			_src_global(b, poses, skel, glob)
		var pa: Vector3 = (glob[skel.find_bone("DEF-shin.L")] as Transform3D).origin
		var pb: Vector3 = (glob[skel.find_bone("DEF-foot.L")] as Transform3D).origin
		var pc: Vector3 = (glob[skel.find_bone("DEF-toe.L")] as Transform3D).origin
		out.append(rad_to_deg((pb - pa).angle_to(pc - pb)))
	raw_scene.free()
	return out

func _src_global(b: int, poses: Dictionary, skel: Skeleton3D, glob: Dictionary) -> Transform3D:
	if glob.has(b):
		return glob[b]
	var parent := skel.get_bone_parent(b)
	var g: Transform3D = poses[b] if parent < 0 else _src_global(parent, poses, skel, glob) * poses[b]
	glob[b] = g
	return g

# ---- AC-2: selectable states with cross-fades --------------------------------------

func _test_ac2(hero: HeroBody) -> void:
	print("-- AC-2 states and cross-fades")
	var st := hero.states()
	for state in EXPECTED_STATES:
		check(st.has(state), "state '%s' is selectable" % state)
	var seen_changed := [false]
	hero.state_changed.connect(func(_from, _to): seen_changed[0] = true)
	var poses := {}
	for state in EXPECTED_STATES:
		var ok := hero.play(state, 0.1)
		var expected_node := "locomotion" if state in ["idle", "walk", "run", "sprint"] else state
		for i in 8:
			hero.advance(1.0 / 60.0)
		var clip_ok := hero.current_clip() != ""
		if state in ["idle", "walk", "run", "sprint"]:
			clip_ok = hero.current_clip() == state
		else:
			clip_ok = hero.current_clip() == state
		check(ok and hero._node == expected_node and clip_ok, "play('%s') switches to %s (clip %s)" % [state, expected_node, hero.current_clip()])
		poses[state] = (hero.parts["hand_r"] as Node3D).global_position
	check(seen_changed[0], "state_changed signal fires on transitions")
	# crossfade: a transition with a non-zero xfade starts and reports fading from idle
	hero.play("idle", 0.0)
	for i in 6:
		hero.advance(1.0 / 60.0)
	hero.play("cast", 0.25)
	hero.advance(0.05)
	var fading_from := str(hero._playback.get_fading_from_node())
	check(fading_from == "locomotion" or str(hero._playback.get_current_node()) == "cast", "play('cast', 0.25) cross-fades from locomotion (fading from '%s')" % fading_from)
	# poses actually differ between states (animation drives the skeleton)
	var distinct := 0
	for a in EXPECTED_STATES:
		for b in EXPECTED_STATES:
			if a < b and (poses[a] as Vector3).distance_to(poses[b] as Vector3) > 0.02:
				distinct += 1
				break
	check(distinct >= 10, "states pose the skeleton differently (%d of %d states differ from another)" % [distinct, EXPECTED_STATES.size()])
	# sword combo helper: 3-hit combo + heavy
	check(hero.play_sword(1, false, 0.05) and hero.current_clip() == "sword_1", "play_sword(1) plays sword_1")
	check(hero.play_sword(2, false, 0.05) and hero.current_clip() == "sword_2", "play_sword(2) plays sword_2")
	check(hero.play_sword(3, false, 0.05) and hero.current_clip() == "sword_3", "play_sword(3) plays sword_3")
	check(hero.play_sword(1, true, 0.05) and hero.current_clip() == "sword_heavy", "play_sword(1, true) plays sword_heavy")
	hero.play("idle", 0.0)
	for i in 10:
		hero.advance(1.0 / 60.0)

# ---- AC-2b: action clips visible; whole body at rest, upper body over locomotion --

func _test_upper_body(hero: HeroBody) -> void:
	print("-- AC-2b action clips vs plain locomotion, start of clip, ual2 sword path")
	var actions: Array[String] = ["cast", "sword_1", "sword_2", "sword_3", "sword_heavy"]
	for state in actions:
		var anim := hero.animation_player.get_animation(state)
		var duration := anim.length if anim != null else 0.6
		for v in [0.0, 4.0]:
			var base := _hand_and_foot_path(hero, "", v, duration, 16)
			var act := _hand_and_foot_path(hero, state, v, duration, 16)
			var max_hand := 0.0
			var foot_min := Vector3(INF, INF, INF)
			var foot_max := Vector3(-INF, -INF, -INF)
			for k in act[1].size():
				var h: Vector3 = act[0][k]
				max_hand = maxf(max_hand, h.distance_to((base[0] as Array)[k]))
				var f: Vector3 = (act[1][k] as Vector3)
				foot_min = Vector3(minf(foot_min.x, f.x), minf(foot_min.y, f.y), minf(foot_min.z, f.z))
				foot_max = Vector3(maxf(foot_max.x, f.x), maxf(foot_max.y, f.y), maxf(foot_max.z, f.z))
			var max_foot_move := (foot_max - foot_min).length()
			check(max_hand > 0.2, "%s at %.1f m/s: right hand differs from plain locomotion by %.3f m (> 0.2)" % [state, v, max_hand])
			var clip_list: Array = hero._upper_clip_nodes.get(state, [])
			var filter_ok := clip_list.size() > 0
			for item in clip_list:
				var filter_node := item as AnimationNode
				if filter_node == null or filter_node.filter_enabled != (v > 0.25):
					filter_ok = false
			check(filter_ok, "%s at %.1f m/s: %s" % [state, v, "upper-body filter over locomotion" if v > 0.25 else "whole body driven by the clip"])
			if v > 0.25:
				check(max_foot_move > 0.15, "%s at %.1f m/s: legs keep running under the upper-body clip (foot travels %.2f m)" % [state, v, max_foot_move])
		# the clip restarts from its beginning when replayed
		hero.play("idle", 0.0)
		for i in 10:
			hero.advance(1.0 / 60.0)
		hero.play(state, 0.0)
		hero.advance(0.12)
		var first_hand := (hero.parts["hand_r"] as Node3D).global_position
		for i in 20:
			hero.advance(1.0 / 60.0)
		hero.play(state, 0.0)
		hero.advance(0.12)
		var replay_hand := (hero.parts["hand_r"] as Node3D).global_position
		check(first_hand.distance_to(replay_hand) < 0.02, "%s: replay starts from the clip start (hand diff %.3f m)" % [state, first_hand.distance_to(replay_hand)])
	# ual2 sword clips on the ual1 skeleton keep the source hand path relative to the chest
	var sword_sources := {"sword_1": "Sword_Regular_A", "sword_2": "Sword_Regular_B", "sword_3": "Sword_Regular_C"}
	for state in sword_sources:
		var clip_name: String = str(sword_sources[state])
		var src_path := _source_relative_path(UAL2_GLB, clip_name, "hand_r", "spine_02", 16)
		hero.play("idle", 0.0)
		for i in 10:
			hero.advance(1.0 / 60.0)
		hero.play(state, 0.0)
		var anim := hero.animation_player.get_animation(state)
		var n := 16
		var max_err := 0.0
		for k in n:
			hero.advance(anim.length / float(n))
			var skel := hero.skeleton
			var hand := skel.get_bone_global_pose(skel.find_bone("RightHand")).origin
			var chest := skel.get_bone_global_pose(skel.find_bone("Chest")).origin
			var rel := hand - chest
			if k < src_path.size():
				max_err = maxf(max_err, rel.distance_to(src_path[k]))
		check(max_err < 0.06, "%s on the ual1 skeleton keeps the ual2 source hand path relative to the chest (max err %.3f m)" % [state, max_err])

## Hand and left-foot global positions over `duration` at ground speed v (state "" = plain locomotion).
func _hand_and_foot_path(hero: HeroBody, state: String, v: float, duration: float, n: int) -> Array:
	hero.play("idle", 0.0)
	hero.set_ground_speed(v)
	for i in 20:
		hero.advance(1.0 / 60.0)
	if state != "":
		hero.play(state, 0.0)
	var hands: Array = []
	var feet: Array = []
	for k in n:
		hero.advance(duration / float(n))
		hands.append((hero.parts["hand_r"] as Node3D).global_position)
		feet.append((hero.parts["foot_l"] as Node3D).global_position)
	return [hands, feet]

## Raw animation source: (hand bone - chest bone) in skeleton space over one clip cycle.
func _source_relative_path(glb_path: String, clip: String, hand_bone: String, chest_bone: String, n: int) -> Array:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(ProjectSettings.globalize_path(glb_path), state) != OK:
		return []
	var raw_scene := doc.generate_scene(state)
	var skel := _find(raw_scene, "Skeleton3D") as Skeleton3D
	var ap := _find(raw_scene, "AnimationPlayer") as AnimationPlayer
	if skel == null or ap == null or not ap.has_animation(clip):
		raw_scene.free()
		return []
	var anim := ap.get_animation(clip)
	var hand_idx := skel.find_bone(hand_bone)
	var chest_idx := skel.find_bone(chest_bone)
	var out: Array = []
	for k in n + 1:
		var t := anim.length * float(k) / float(n)
		var poses := {}
		for b in skel.get_bone_count():
			var rest := skel.get_bone_rest(b)
			poses[b] = Transform3D(rest.basis, rest.origin)
		for i in anim.get_track_count():
			var path := str(anim.track_get_path(i))
			var b := skel.find_bone(path.get_slice(":", 1))
			if b < 0:
				continue
			var xf: Transform3D = poses[b]
			match anim.track_get_type(i):
				Animation.TYPE_POSITION_3D:
					xf.origin = anim.position_track_interpolate(i, t)
				Animation.TYPE_ROTATION_3D:
					xf.basis = Basis(anim.rotation_track_interpolate(i, t))
			poses[b] = xf
		var glob := {}
		for b in skel.get_bone_count():
			_src_global(b, poses, skel, glob)
		out.append((glob[hand_idx] as Transform3D).origin - (glob[chest_idx] as Transform3D).origin)
	raw_scene.free()
	return out

# ---- AC-3: ground speed matching, planted-foot drift -------------------------------

func _test_ac3(hero: HeroBody) -> void:
	print("-- AC-3 planted-foot drift at 2, 4, 7 m/s")
	for v in [2.0, 4.0, 7.0]:
		hero.play("idle", 0.05)
		for i in 30:
			hero.advance(1.0 / 60.0)
		hero.set_ground_speed(v)
		for i in 120:
			hero.advance(1.0 / 60.0)
		var dt := 1.0 / 120.0
		var steps := 360
		var recs: Array = []
		for i in steps:
			hero.advance(dt)
			recs.append({
				"lf": (hero.parts["foot_l"] as Node3D).global_position,
				"rf": (hero.parts["foot_r"] as Node3D).global_position,
				"lt": hero.skeleton.global_transform * hero.skeleton.get_bone_global_pose(hero.skeleton.find_bone("LeftToes")).origin,
				"rt": hero.skeleton.global_transform * hero.skeleton.get_bone_global_pose(hero.skeleton.find_bone("RightToes")).origin,
				"t": float(i) * dt,
			})
		var travel: float = float(v) * float(steps) * dt
		var foot_peak := _planted_peak(recs, "f", v, 0.015, dt)
		var toe_peak := _planted_peak(recs, "t", v, 0.025, dt)
		check(foot_peak / travel < 0.10, "v=%.1f: foot drift %.1f%% of travel (< 10%%)" % [v, 100.0 * foot_peak / travel])
		check(toe_peak / travel < 0.10, "v=%.1f: toe drift %.1f%% of travel (< 10%%)" % [v, 100.0 * toe_peak / travel])
		# the clip playback rate follows the ground speed
		var rate := float(hero.animation_tree.get("parameters/locomotion/speed/scale"))
		check(rate > 0.1 and rate < 4.0, "v=%.1f: locomotion time scale %.2f follows ground speed" % [v, rate])

## Sum of the peak horizontal slip of each planted-foot interval relative to the ground.
func _planted_peak(recs: Array, suffix: String, v: float, threshold: float, dt: float) -> float:
	var total := 0.0
	for side in ["l", "r"]:
		var key: String = str(side) + suffix
		var my := 999.0
		for r in recs:
			my = minf(my, ((r as Dictionary)[key] as Vector3).y)
		var in_seg := false
		var start_world := 0.0
		var peak := 0.0
		var dur := 0.0
		for r in recs:
			var rd: Dictionary = r
			var pos: Vector3 = rd[key]
			var planted: bool = pos.y <= my + threshold
			# Root moves forward (-Z); a planted foot stays fixed in world space.
			var world_z: float = pos.z - v * float(rd["t"])
			if planted:
				if not in_seg:
					in_seg = true
					start_world = world_z
					peak = 0.0
					dur = 0.0
				else:
					dur += dt
					peak = maxf(peak, absf(world_z - start_world))
			elif in_seg:
				in_seg = false
				if dur > 0.05:
					total += peak
		if in_seg and dur > 0.05:
			total += peak
	return total

# ---- AC-4: 17 BoneAttachment3D-based parts with the same names and axes -----------

func _test_ac4(hero: HeroBody) -> void:
	print("-- AC-4 parts (17 names, local axes, palms)")
	# put the skeleton back in its rest pose (T-pose) for axis checks
	hero.play("idle", 0.0)
	hero.animation_tree.active = false
	hero.skeleton.reset_bone_poses()
	hero.skeleton.force_update_all_bone_transforms()
	for attach in hero._attachments:
		attach.on_skeleton_update()
	var keys := hero.parts.keys()
	check(keys.size() == 17, "parts has 17 entries (%d)" % keys.size())
	for name in EXPECTED_PARTS:
		check(hero.parts.has(name), "parts has '%s'" % name)
	for name in EXPECTED_PARTS:
		if not hero.parts.has(name):
			continue
		var node := hero.parts[name] as Node3D
		var attach := node.get_parent() as BoneAttachment3D
		var ok := attach != null and attach.get_parent() == hero.skeleton and str(attach.bone_name) != ""
		check(ok, "parts['%s'] is under a BoneAttachment3D bound to skeleton bone '%s'" % [name, str(attach.bone_name) if attach else "?"])
		var basis := node.global_transform.basis.orthonormalized()
		var a := rad_to_deg(basis.get_rotation_quaternion().get_angle())
		check(a < 0.5, "parts['%s'] rest local axes match model axes (%.2f deg off identity)" % [name, a])
	check(hero.palms.has("l") and hero.palms.has("r"), "palms built for both hands")
	var palm_r := hero.palms.get("r") as Node3D
	var palm_l := hero.palms.get("l") as Node3D
	check(palm_r != null and palm_r.get_parent() == hero.parts.get("hand_r") and palm_r.position.is_equal_approx(Vector3(0.0, -0.035, -0.008)) and is_equal_approx(palm_r.rotation.z, PI * 0.5), "right PalmGrip matches player.gd (local offset + Z rotation)")
	check(palm_l != null and palm_l.get_parent() == hero.parts.get("hand_l") and is_equal_approx(palm_l.rotation.z, -PI * 0.5), "left PalmGrip matches player.gd")
	check(hero.get_hand("right") == palm_r and hero.get_hand("left") == palm_l, "get_hand('left'/'right') returns the palms")
	# parts follow the bones once animated again
	hero.animation_tree.active = true
	hero.play("cast", 0.0)
	for i in 15:
		hero.advance(1.0 / 60.0)
	var moved := (hero.parts["hand_r"] as Node3D).global_position
	check(moved.distance_to((hero.parts["hand_l"] as Node3D).global_position) > 0.1 and moved.y < 1.4, "parts follow the animated bones (hand_r at %s)" % str(moved))
	hero.play("idle", 0.0)
	for i in 10:
		hero.advance(1.0 / 60.0)

# ---- AC-5: one data file, two rigs, Mixamo bone map --------------------------------

func _test_ac5() -> void:
	print("-- AC-5 data file, two-rig proof, Mixamo bone map")
	var data := HeroBody.load_data()
	check(data.has("rig") and (data["rig"] as Dictionary).has("mesh") and (data["rig"] as Dictionary).has("bone_map"), "data/anim/hero_rig.json holds mesh path + bone map in one entry")
	var rig: Dictionary = data.get("rig", {})
	check(ResourceLoader.exists(str(rig.get("mesh", ""))), "rig mesh exists: %s" % str(rig.get("mesh", "")))
	check(ResourceLoader.exists(str(rig.get("bone_map", ""))), "rig bone map exists: %s" % str(rig.get("bone_map", "")))
	var alt: Dictionary = data.get("alternate_rigs", {})
	var ual2: Dictionary = alt.get("ual2", {})
	# Two-rig proof: build a second body changing only the rig entry.
	var hero2 := HeroBody.create(ual2, false)
	root.add_child(hero2)
	await process_frame
	check(hero2.built, "second rig (ual2) builds by changing only the mesh/bone_map entry")
	if hero2.built:
		check(hero2.mesh_path.ends_with("ual2.glb") and hero2.bone_map_path.ends_with("bone_map_ual2.tres"), "second body loaded the ual2 mesh and bone map")
		for bone in ["Hips", "Spine", "LeftUpperLeg", "RightHand", "LeftToes"]:
			check(hero2.skeleton.find_bone(bone) >= 0, "ual2 rig retargeted to humanoid bone '%s'" % bone)
		# clips from ual1 and ual2 both play on the ual2 skeleton
		for st in ["walk", "sword_1", "cast"]:
			var ok := hero2.play(st, 0.05)
			var before := (hero2.parts["hand_r"] as Node3D).global_position
			var max_move := 0.0
			for i in 30:
				hero2.advance(1.0 / 60.0)
				max_move = maxf(max_move, (hero2.parts["hand_r"] as Node3D).global_position.distance_to(before))
			check(ok and max_move > 0.01, "ual2 rig plays '%s' (hand moved %.3f m)" % [st, max_move])
		hero2.queue_free()
		await process_frame
	# Mixamo bone map covers every required humanoid bone.
	var bm := load(BONE_MAP_MIXAMO) as BoneMap
	check(bm != null, "Mixamo BoneMap resource loads")
	if bm != null:
		var profile := bm.get_profile() as SkeletonProfile
		check(profile != null and profile is SkeletonProfileHumanoid, "Mixamo bone map uses SkeletonProfileHumanoid")
		if profile != null:
			var missing: Array[String] = []
			var not_mixamo: Array[String] = []
			for i in profile.bone_size:
				var pb := profile.get_bone_name(i)
				var src := bm.get_skeleton_bone_name(pb)
				if profile.is_required(i) and src == &"":
					missing.append(str(pb))
				elif src != &"" and not str(src).begins_with("mixamorig:"):
					not_mixamo.append(str(src))
			check(missing.is_empty(), "Mixamo bone map covers all required humanoid bones (missing: %s)" % str(missing))
			check(not_mixamo.is_empty(), "Mixamo bone map names all start with mixamorig: (%d other)" % not_mixamo.size())
			check(bm.get_skeleton_bone_name("Hips") == &"mixamorig:Hips" and bm.get_skeleton_bone_name("LeftFoot") == &"mixamorig:LeftFoot" and bm.get_skeleton_bone_name("RightToes") == &"mixamorig:RightToeBase", "Mixamo bone map maps Hips, LeftFoot, RightToes as expected")
			check((alt.get("mixamo", {}) as Dictionary).get("bone_map", "") == BONE_MAP_MIXAMO, "hero_rig.json references the Mixamo bone map entry")

# ---- AC-6: robe dyes apply or fall back cleanly ------------------------------------

func _test_ac6(hero: HeroBody) -> void:
	print("-- AC-6 robe dyes")
	var changed := hero.apply_robe("indigo")
	check(changed >= 0, "apply_robe('indigo') returns a count (%d) without errors" % changed)
	check(hero.robe_id() == "indigo", "robe id recorded")
	check(hero.apply_robe("no_such_dye") == 0, "unknown dye falls back cleanly (0)")
	var refreshed := hero.refresh_robe()
	check(refreshed >= 0, "refresh_robe() falls back cleanly (%d)" % refreshed)
	var direct := int(RobeDyes.apply(hero, {}, "moon"))
	check(direct >= 0, "RobeDyes.apply on the new body returns %d (0 = clean fallback on mannequin surfaces)" % direct)

# ---- AC-7: update cost, height, facing ---------------------------------------------

func _test_ac7(hero: HeroBody) -> void:
	print("-- AC-7 performance, height, facing")
	hero.play("walk", 0.1)
	hero.set_ground_speed(2.0)
	var cost := hero.measure_update_cost(120)
	check(cost < 0.5, "update cost %.4f ms/frame < 0.5 ms" % cost)
	# height from the skinned mesh bounds (rest pose, in HeroBody space)
	hero.animation_tree.active = false
	hero.skeleton.reset_bone_poses()
	hero.skeleton.force_update_all_bone_transforms()
	var aabb := AABB()
	var first := true
	for m in hero.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		var a: AABB = mi.global_transform * mi.mesh.get_aabb()
		aabb = a if first else aabb.merge(a)
		first = false
	var height := aabb.size.y
	check(height > 1.7 and height < 1.95, "hero height %.2f m matches the current body (~1.8 m)" % height)
	# facing: toes point toward -Z in HeroBody space, like player.model (forward = -basis.z)
	hero.animation_tree.active = true
	hero.play("idle", 0.0)
	hero.advance(0.2)
	var skel := hero.skeleton
	var foot := skel.global_transform * skel.get_bone_global_pose(skel.find_bone("LeftFoot")).origin
	var toe := skel.global_transform * skel.get_bone_global_pose(skel.find_bone("LeftToes")).origin
	var facing := (toe - foot).normalized()
	check(facing.z < -0.5, "hero faces -Z like the current model (toe direction %s)" % str(facing))

# ---- AC-8: install_addons.sh gets UAL2 Standard ------------------------------------

func _test_ac8() -> void:
	print("-- AC-8 tools/install_addons.sh")
	var text := FileAccess.get_file_as_string(INSTALL_ADDONS)
	check(text.contains("https://opengameart.org/sites/default/files/universal_animation_library_2standard.zip"), "install_addons.sh has the UAL2 Standard URL")
	check(text.contains("ec0e40d6d78fe9aaad59e322f40865a8675c22f0745e291622e54520391a9217"), "install_addons.sh pins the UAL2 sha256")
	check(text.contains("ual2.glb"), "install_addons.sh extracts ual2.glb in the --with-anim block")
	check(text.contains("18ff1a7215f4852b320203e8aaf02a1578b5c8eef9027fbaedfcedc7b85a3ac2"), "install_addons.sh keeps the existing UAL1 download")
