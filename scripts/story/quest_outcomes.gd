class_name QuestOutcomes
extends Node3D
## Visible world consequences for the side quests' choices: one prop per outcome flag,
## placed at the outcome's landmarks site and rebuilt from the saved quest flags
## (Game.state().quests.read_notes), so the consequence survives save and load.

const QUESTS_PATH := "res://data/quests.json"
const MODEL_PATH := "res://assets/models/story_%s.glb"
const POLL_EVERY := 0.2
const SEAT_SINK := 0.015
const SEAT_NORMAL_SPAN := 0.35
const LABEL_RANGE := 4.0
const LABEL_FADE := 0.8
const LABEL_ALPHA_MIN := 0.01
const LABEL_HEIGHT := 1.5
const LABEL_COLOR := Color(0.96, 0.88, 0.72)
## Name tags sample the player distance LABEL_CHECK_EVERY seconds apart and blend
## linearly from the previous alpha to the new target over that interval.
const LABEL_CHECK_EVERY := 0.1
## When no player is found, look again only this often instead of every frame.
const PLAYER_RETRY_EVERY := 1.0
## Clear-spot placement (outcome props, rival marks and outcome notes):
## - clearance margin between the prop footprint and any obstacle box;
## - standing body radius and height for a spot 3 m away with line of sight;
## - eye height and sight distance used for the reachability check.
const CLEAR_MARGIN := 0.18
const STAND_RADIUS := 0.38
const STAND_TOP := 1.75
const STAND_STEP := 0.3
const EYE_HEIGHT := 1.6
const SIGHT_DISTANCE := 3.0
const SIGHT_DIRECTIONS := 16
const LOS_STEP := 0.2
const LOS_TERRAIN_GAP := 0.04
const SITE_LIMIT := 56.0
const GROUND_FLAT_SPAN := 0.9
const GROUND_FLAT_MAX := 0.6
## Deterministic rings searched around the preferred spot, in order (metres).
const SEARCH_RADII := [0.0, 0.6, 1.1, 1.6, 2.1, 2.6, 3.2, 3.8, 4.4, 5.0, 5.8, 6.6, 7.5]
const MAX_SEARCH_RADIUS := 7.5
## Static environment roots whose visual meshes are checked (rocks, ruins, props).
const OBSTACLE_ROOTS := ["Props", "Scenery", "Ruins", "SectTemple"]
## Foliage meshes (grass, ferns, weeds, shrubs) do not block or hide a prop.
const FOLIAGE_MARKERS := ["tufts", "fronds", "weed_plant", "shrub", "grass", "fern"]
## Model props keep the warm/cool glow their primitive stand-ins had.
const KIND_LIGHTS := {
	"weir_lamp": [Color(1.0, 0.72, 0.36), 1.8, 5.5, Vector3(0.0, 1.5, 0.0)],
	"mint_patch": [Color(0.55, 0.95, 0.65), 0.7, 3.2, Vector3(0.0, 0.65, 0.0)],
	"wick_lit": [Color(1.0, 0.70, 0.34), 2.2, 6.0, Vector3(0.0, 0.80, 0.0)],
	"wick_rest": [Color(0.44, 0.68, 0.96), 0.6, 3.0, Vector3(0.0, 0.72, 0.0)],
}

var world: Node3D
var terrain: Terrain3D
var rects: Array[Rect2] = []
var _descs: Dictionary = {}
var _order: Array[String] = []
var _props: Dictionary = {}
var _labels: Dictionary = {}
var _label_props: Dictionary = {}
var _label_alpha: Dictionary = {}
var _label_from: Dictionary = {}
var _label_to: Dictionary = {}
var _label_check_t := 0.0
var _label_check_due := true
var _label_interpolating := false
var _label_samples := 0
var _player: Node3D
var _player_retry_t := 0.0
var _player_searches := 0
var _state: Node
var _poll_t := 0.0

func setup(w: Node3D, t: Terrain3D, r: Array[Rect2]) -> void:
	world = w
	terrain = t
	rects = r.duplicate()
	_load_descs()
	_connect_state()
	refresh()

func _load_descs() -> void:
	_descs.clear()
	_order.clear()
	if not FileAccess.file_exists(QUESTS_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(QUESTS_PATH))
	if not parsed is Array:
		return
	for q in (parsed as Array):
		if not q is Dictionary:
			continue
		var props: Variant = (q as Dictionary).get("outcome_props", [])
		if not props is Array:
			continue
		for p in (props as Array):
			if not p is Dictionary:
				continue
			var flag := str((p as Dictionary).get("flag", ""))
			if flag == "" or _descs.has(flag):
				continue
			var offset := Vector2.ZERO
			var off: Variant = (p as Dictionary).get("offset", [0.0, 0.0])
			if off is Array and (off as Array).size() >= 2:
				offset = Vector2(float((off as Array)[0]), float((off as Array)[1]))
			_descs[flag] = {
				"site": str((p as Dictionary).get("site", "")),
				"kind": str((p as Dictionary).get("kind", "")),
				"offset": offset,
				"label": str((p as Dictionary).get("label", "")),
			}
			_order.append(flag)

func outcome_flags() -> Array:
	var st := Game.state()
	if st == null:
		return []
	var q: Variant = st.get("quests")
	if q == null:
		return []
	var rn: Variant = q.get("read_notes")
	return rn if rn is Array else []

func _connect_state() -> void:
	var st := Game.state()
	if st == _state:
		return
	_state = st
	if _state == null:
		return
	for sig in ["quest_started", "quest_updated", "quest_done", "loaded"]:
		if _state.has_signal(sig):
			var cb := Callable(self, "_on_state")
			if not _state.is_connected(sig, cb):
				_state.connect(sig, cb)

func _on_state(_arg: Variant = null, _arg2: Variant = null) -> void:
	refresh()

func _process(delta: float) -> void:
	_poll_t += delta
	if _poll_t >= POLL_EVERY:
		_poll_t = 0.0
		refresh()
	if _player_retry_t > 0.0:
		_player_retry_t = maxf(0.0, _player_retry_t - delta)
	_update_labels(delta)

## Public so tests and tools can apply flags at once instead of waiting for the poll.
func refresh() -> void:
	if world == null or not is_instance_valid(world):
		return
	_connect_state()
	var flags := outcome_flags()
	for flag in _order:
		var want: bool = flag in flags
		var node: Node3D = active_prop(flag)
		if want and node == null:
			_spawn_prop(flag)
		elif not want and node != null:
			node.queue_free()
			_props.erase(flag)
			_forget_label(flag)
	for flag in _props.keys():
		if not str(flag) in _order:
			var gone: Node3D = active_prop(str(flag))
			if gone != null:
				gone.queue_free()
			_props.erase(flag)
			_forget_label(str(flag))

func _forget_label(flag: String) -> void:
	_labels.erase(flag)
	_label_props.erase(flag)
	_label_alpha.erase(flag)
	_label_from.erase(flag)
	_label_to.erase(flag)

func active_prop(flag: String) -> Node3D:
	var n: Variant = _props.get(flag)
	if n != null and is_instance_valid(n):
		return n as Node3D
	return null

func has_prop(flag: String) -> bool:
	return active_prop(flag) != null

func _preferred_spot(d: Dictionary) -> Vector2:
	var site := str(d.get("site", ""))
	var base := Story.site_base(world, site) if site != "" else Vector2.ZERO
	var off: Vector2 = d.get("offset", Vector2.ZERO)
	return base + off

func _spawn_prop(flag: String) -> Node3D:
	if not _descs.has(flag):
		return null
	var d: Dictionary = _descs[flag]
	var root := Node3D.new()
	root.name = "Outcome_%s" % flag.validate_node_name()
	root.add_to_group("story_outcome")
	root.set_meta("flag", flag)
	add_child(root)
	_build_kind(root, str(d.get("kind", "")))
	var preferred := _preferred_spot(d)
	var box := local_aabb(root)
	root.global_transform = place_transform(world, terrain, preferred, box, 0.0, MAX_SEARCH_RADIUS, 0.0)
	var label_text := str(d.get("label", ""))
	if label_text != "":
		var tag := Label3D.new()
		tag.text = label_text
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.font_size = 30
		tag.pixel_size = 0.0035
		tag.outline_size = 8
		tag.outline_modulate = Color(0.05, 0.04, 0.03, 0.92)
		var start_col := LABEL_COLOR
		start_col.a = 0.0
		tag.modulate = start_col
		tag.position = Vector3(0.0, LABEL_HEIGHT, 0.0)
		tag.visible = false
		root.add_child(tag)
		_labels[flag] = tag
		_label_props[flag] = root
		_label_alpha[flag] = 0.0
		_label_from[flag] = 0.0
		_label_to[flag] = 0.0
		_label_check_due = true
	_props[flag] = root
	return root

func _player_node() -> Node3D:
	if _player != null and is_instance_valid(_player) and _player.is_inside_tree():
		return _player
	_player = null
	if _player_retry_t > 0.0:
		return null
	_player_searches += 1
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null:
		_player_retry_t = PLAYER_RETRY_EVERY
		return null
	var p := loop.get_first_node_in_group("player")
	if p is Node3D and (p as Node3D).is_inside_tree():
		_player = p as Node3D
		return _player
	if loop.root != null:
		var alt := loop.root.find_child("Player", true, false)
		if alt is Node3D and (alt as Node3D).is_inside_tree():
			_player = alt as Node3D
			return _player
	_player_retry_t = PLAYER_RETRY_EVERY
	return null

## The name tag fades in only when the player stands within LABEL_RANGE metres.
## The distance is sampled at LABEL_CHECK_EVERY; every frame interpolates between
## the previous and the sampled alpha so the fade never steps.
func _update_labels(delta: float = 0.0) -> void:
	if _labels.is_empty():
		_label_alpha.clear()
		_label_from.clear()
		_label_to.clear()
		_label_check_t = 0.0
		_label_check_due = true
		_label_interpolating = false
		return
	_label_check_t += delta
	var sampled := false
	if _label_check_due or _label_check_t >= LABEL_CHECK_EVERY:
		_label_check_t = 0.0
		_label_check_due = false
		sampled = true
		_sample_labels()
	if not sampled and not _label_interpolating:
		return
	var u := clampf(_label_check_t / LABEL_CHECK_EVERY, 0.0, 1.0)
	var all_done := true
	for flag in _labels.keys():
		var raw: Variant = _labels[flag]
		if raw == null or not is_instance_valid(raw):
			_forget_label(str(flag))
			continue
		var tag := raw as Label3D
		var prop: Variant = _label_props.get(flag)
		if tag == null or prop == null or not is_instance_valid(prop) or _player == null:
			if tag != null:
				tag.visible = false
			_label_alpha[flag] = 0.0
			_label_from[flag] = 0.0
			_label_to[flag] = 0.0
			continue
		var from_a: float = float(_label_from.get(flag, 0.0))
		var to_a: float = float(_label_to.get(flag, 0.0))
		var a := to_a if from_a == to_a else lerpf(from_a, to_a, u)
		var vis := a > LABEL_ALPHA_MIN
		if a != float(_label_alpha.get(flag, 0.0)) or tag.visible != vis:
			_label_alpha[flag] = a
			var col := LABEL_COLOR
			col.a = a
			tag.modulate = col
			tag.visible = vis
		if from_a != to_a and u < 1.0:
			all_done = false
	_label_interpolating = not all_done

func _sample_labels() -> void:
	_label_samples += 1
	var player := _player_node()
	for flag in _labels.keys():
		_label_from[flag] = float(_label_to.get(flag, _label_alpha.get(flag, 0.0)))
		if player == null:
			_label_to[flag] = 0.0
			continue
		var prop: Variant = _label_props.get(flag)
		if prop == null or not is_instance_valid(prop):
			_label_to[flag] = 0.0
			continue
		var d := (prop as Node3D).global_position.distance_to(player.global_position)
		var a := clampf((LABEL_RANGE - d) / LABEL_FADE, 0.0, 1.0)
		if d >= LABEL_RANGE:
			a = 0.0
		_label_to[flag] = a

## Loads assets/models/story_<kind>.glb, dresses it with the shared PBR library and
## restores the translucent wick flame layers. Returns false when the model is missing.
static func attach_model(root: Node3D, kind: String) -> bool:
	var glb := MODEL_PATH % kind
	if not ResourceLoader.exists(glb):
		return false
	var packed := load(glb) as PackedScene
	if packed == null:
		return false
	var model := packed.instantiate() as Node3D
	if model == null:
		return false
	model.name = "Model"
	root.add_child(model)
	Materials.dress(model)
	_keep_flame_translucent(model)
	return true

static func _keep_flame_translucent(model: Node3D) -> void:
	for raw in model.find_children("*", "MeshInstance3D", true, false):
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if src == null or not ("flame" in src.resource_name.to_lower()):
				continue
			var over := mi.get_surface_override_material(s) as StandardMaterial3D
			if over == null:
				continue
			var mat := over.duplicate() as StandardMaterial3D
			var col := mat.albedo_color
			col.a = src.albedo_color.a
			mat.albedo_color = col
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			if src.albedo_color.a < 0.9:
				mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			mat.emission_enabled = true
			mat.emission = src.albedo_color
			mat.emission_energy_multiplier = 2.6
			mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			mi.set_surface_override_material(s, mat)

## Local-space bounds of every mesh under root (labels, lights and colliders ignored).
static func local_aabb(root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var stack: Array = [[root, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var entry: Array = stack.pop_back()
		var node: Node = entry[0] as Node
		var xf: Transform3D = entry[1]
		for c in node.get_children():
			var ct := xf
			if c is Node3D:
				ct = xf * (c as Node3D).transform
			if c is MeshInstance3D:
				var mi := c as MeshInstance3D
				if mi.mesh != null:
					var b: AABB = ct * mi.mesh.get_aabb()
					if first:
						out = b
						first = false
					else:
						out = out.merge(b)
			if c.get_child_count() > 0:
				stack.append([c, ct])
	if first:
		return AABB(Vector3.ZERO, Vector3.ZERO)
	return out

static func terrain_sampler(t: Terrain3D) -> Callable:
	return func(x: float, z: float) -> float:
		if t == null or t.data == null:
			return 0.0
		var h: float = t.data.get_height(Vector3(x, 0.0, z))
		return h if is_finite(h) else 0.0

## Tilts a prop to the ground normal around (x, z) and drops it so no base edge point
## floats above the sampled surface (sunk by sink at most). `sample` is Callable(x, z) -> y.
static func seated_transform(x: float, z: float, yaw: float, box: AABB, sample: Callable, sink := SEAT_SINK) -> Transform3D:
	var e := SEAT_NORMAL_SPAN
	var hx0: float = sample.call(x - e, z)
	var hx1: float = sample.call(x + e, z)
	var hz0: float = sample.call(x, z - e)
	var hz1: float = sample.call(x, z + e)
	var n := Vector3(-(hx1 - hx0), 2.0 * e, -(hz1 - hz0))
	if n.length() < 0.0001 or not is_finite(n.x + n.y + n.z):
		n = Vector3.UP
	n = n.normalized()
	var basis := Basis(Quaternion(Vector3.UP, n)) * Basis(Vector3.UP, yaw)
	var base_y := box.position.y
	var xs := [box.position.x, box.position.x + box.size.x * 0.5, box.end.x]
	var zs := [box.position.z, box.position.z + box.size.z * 0.5, box.end.z]
	var lowest := INF
	for u in xs:
		for v in zs:
			var off := basis * Vector3(float(u), base_y, float(v))
			var h: float = sample.call(x + off.x, z + off.z)
			lowest = minf(lowest, h - off.y)
	if not is_finite(lowest):
		lowest = float(sample.call(x, z))
	return Transform3D(basis, Vector3(x, lowest - sink, z))

static func seat_on_terrain(root: Node3D, t: Terrain3D, sink := SEAT_SINK) -> void:
	if root == null or not is_instance_valid(root):
		return
	var p := root.global_position
	var yaw := root.rotation.y
	root.global_transform = seated_transform(p.x, p.z, yaw, local_aabb(root), terrain_sampler(t), sink)

## Largest height gap between a prop's base footprint and `sample` (positive = floating).
static func base_gaps(root: Node3D, sample: Callable) -> Array[float]:
	var out: Array[float] = []
	var box := local_aabb(root)
	var xf := root.global_transform
	var base_y := box.position.y
	var xs := [box.position.x, box.position.x + box.size.x * 0.5, box.end.x]
	var zs := [box.position.z, box.position.z + box.size.z * 0.5, box.end.z]
	for u in xs:
		for v in zs:
			var world := xf * Vector3(float(u), base_y, float(v))
			var h: float = sample.call(world.x, world.z)
			out.append(world.y - h)
	return out

## ---------------------------------------------------------------- clear placement

static func boxes_overlap(a: AABB, b: AABB, grow := 0.0) -> bool:
	return a.position.x <= b.end.x + grow and a.end.x >= b.position.x - grow \
		and a.position.y <= b.end.y + grow and a.end.y >= b.position.y - grow \
		and a.position.z <= b.end.z + grow and a.end.z >= b.position.z - grow

static func transformed_aabb(box: AABB, xf: Transform3D) -> AABB:
	return xf * box

static func _is_foliage(node_name: String) -> bool:
	var lower := node_name.to_lower()
	for marker in FOLIAGE_MARKERS:
		if lower.find(str(marker)) >= 0:
			return true
	return false

static func _is_terrain_body(w: Node3D, body: Node) -> bool:
	if body is Terrain3D:
		return true
	var tn := w.get_node_or_null("Terrain")
	return tn != null and (body == tn or body.is_ancestor_of(tn) or tn.is_ancestor_of(body))

## World-space AABB of one CollisionShape3D (rotated shapes get their axis-aligned box).
static func shape_world_aabb(cs: CollisionShape3D) -> AABB:
	if cs == null or cs.shape == null:
		return AABB()
	var local := AABB()
	var sh := cs.shape
	if sh is BoxShape3D:
		var s := (sh as BoxShape3D).size
		local = AABB(-s * 0.5, s)
	elif sh is CylinderShape3D:
		var cy := sh as CylinderShape3D
		local = AABB(Vector3(-cy.radius, -cy.height * 0.5, -cy.radius), Vector3(cy.radius * 2.0, cy.height, cy.radius * 2.0))
	elif sh is CapsuleShape3D:
		var ca := sh as CapsuleShape3D
		local = AABB(Vector3(-ca.radius, -ca.height * 0.5, -ca.radius), Vector3(ca.radius * 2.0, ca.height, ca.radius * 2.0))
	elif sh is SphereShape3D:
		var sp := sh as SphereShape3D
		local = AABB(Vector3(-sp.radius, -sp.radius, -sp.radius), Vector3(sp.radius * 2.0, sp.radius * 2.0, sp.radius * 2.0))
	elif sh is ConvexPolygonShape3D:
		var pts: PackedVector3Array = (sh as ConvexPolygonShape3D).points
		if pts.is_empty():
			return AABB(cs.global_position, Vector3.ZERO)
		local = AABB(pts[0], Vector3.ZERO)
		for p in pts:
			local = local.expand(p)
	else:
		local = AABB(Vector3(-0.4, -0.4, -0.4), Vector3(0.8, 0.8, 0.8))
	return cs.global_transform * local

static func _static_body_boxes(node: Node, out: Array[AABB], region: AABB) -> void:
	if node is CollisionShape3D:
		var cs := node as CollisionShape3D
		if not cs.disabled and cs.shape != null:
			var b := shape_world_aabb(cs)
			if b.size != Vector3.ZERO and boxes_overlap(b, region, 0.0):
				out.append(b)
	for c in node.get_children():
		_static_body_boxes(c, out, region)

## Far decorative peaks (and their cover/rock scatter) sit outside the walls: their ring
## meshes have AABBs that span the whole valley, so they are not play-area obstacles.
const SKIP_MESH_ROOTS := ["Peaks", "PeakCover", "PeakRocks"]

static func _collect_mesh_boxes(node: Node, out: Array[AABB], region: AABB) -> void:
	if node is Node3D and str(node.name) in SKIP_MESH_ROOTS:
		return
	if node is MultiMeshInstance3D:
		var mmi := node as MultiMeshInstance3D
		if not _is_foliage(mmi.name) and mmi.multimesh != null and mmi.multimesh.mesh != null:
			var mm := mmi.multimesh
			var mesh_box: AABB = mm.mesh.get_aabb()
			var node_xf := mmi.global_transform
			var pad := mesh_box.size.length()
			for i in mm.instance_count:
				var xf: Transform3D = node_xf * mm.get_instance_transform(i)
				if absf(xf.origin.x - region.get_center().x) > region.size.x * 0.5 + pad:
					continue
				if absf(xf.origin.z - region.get_center().z) > region.size.z * 0.5 + pad:
					continue
				var b: AABB = xf * mesh_box
				if b.size != Vector3.ZERO and boxes_overlap(b, region, 0.0):
					out.append(b)
	elif node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var b2: AABB = mi.global_transform * mi.mesh.get_aabb()
			if b2.size != Vector3.ZERO and boxes_overlap(b2, region, 0.0):
				out.append(b2)
	for c in node.get_children():
		_collect_mesh_boxes(c, out, region)

## Every static collider and visible rock/ruin/prop mesh box within `reach` around
## `center` (axis-aligned, world space). Foliage and dynamic characters are skipped.
static func obstacle_boxes(w: Node3D, t: Terrain3D, center: Vector3, reach: float) -> Array[AABB]:
	var out: Array[AABB] = []
	if w == null or not w.is_inside_tree():
		return out
	var region := AABB(Vector3(center.x - reach, center.y - 9.0, center.z - reach), Vector3(reach * 2.0, 34.0, reach * 2.0))
	var world3d := w.get_world_3d()
	if world3d != null:
		var space := world3d.direct_space_state
		if space != null:
			var shape := BoxShape3D.new()
			shape.size = Vector3(reach * 2.0, 26.0, reach * 2.0)
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = shape
			q.transform = Transform3D(Basis.IDENTITY, Vector3(center.x, center.y + 4.0, center.z))
			q.collision_mask = 0xFFFFFFFF
			q.collide_with_bodies = true
			q.collide_with_areas = false
			var seen := {}
			for hit in space.intersect_shape(q, 256):
				var col: Variant = hit.get("collider")
				if not col is StaticBody3D:
					continue
				var sb := col as StaticBody3D
				if _is_terrain_body(w, sb) or seen.has(sb.get_instance_id()):
					continue
				seen[sb.get_instance_id()] = true
				_static_body_boxes(sb, out, region)
	for root_name in OBSTACLE_ROOTS:
		var root_node := w.get_node_or_null(str(root_name))
		if root_node != null:
			_collect_mesh_boxes(root_node, out, region)
	return out

static func _ground_flat(t: Terrain3D, x: float, z: float) -> bool:
	if t == null or t.data == null:
		return true
	var h0: float = t.data.get_height(Vector3(x, 0.0, z))
	if not is_finite(h0):
		return false
	for d in [Vector2(GROUND_FLAT_SPAN, 0.0), Vector2(-GROUND_FLAT_SPAN, 0.0), Vector2(0.0, GROUND_FLAT_SPAN), Vector2(0.0, -GROUND_FLAT_SPAN)]:
		var h: float = t.data.get_height(Vector3(x + d.x, 0.0, z + d.y))
		if not is_finite(h) or absf(h - h0) > GROUND_FLAT_MAX:
			return false
	return true

## True when the straight line from eye to target crosses neither terrain nor an
## obstacle box (endpoints excluded: the target sits inside the prop itself).
static func segment_clear(from: Vector3, to: Vector3, sampler: Callable, obstacles: Array[AABB]) -> bool:
	var delta := to - from
	var length := delta.length()
	if length < 0.01:
		return true
	var steps := maxi(1, ceili(length / LOS_STEP))
	for i in range(1, steps):
		var p := from.lerp(to, float(i) / float(steps))
		var h: float = float(sampler.call(p.x, p.z))
		if is_finite(h) and p.y < h + LOS_TERRAIN_GAP:
			return false
		for ob in obstacles:
			if boxes_overlap(AABB(p, Vector3.ZERO), ob, 0.02):
				return false
	return true

static func _stand_clear(sx: float, sz: float, sy: float, obstacles: Array[AABB]) -> bool:
	var r := STAND_RADIUS
	var stand := AABB(Vector3(sx - r, sy + STAND_STEP, sz - r), Vector3(r * 2.0, STAND_TOP - STAND_STEP, r * 2.0))
	for ob in obstacles:
		if boxes_overlap(stand, ob, 0.05):
			return false
	return true

static func _view_clear(px: float, pz: float, target: Vector3, ground_y: float, sampler: Callable, obstacles: Array[AABB], seed_angle: float) -> bool:
	var look := Vector3(target.x, maxf(target.y, ground_y + 0.35), target.z)
	for k in SIGHT_DIRECTIONS:
		var ang := seed_angle + float(k) * TAU / float(SIGHT_DIRECTIONS)
		var sx := px + cos(ang) * SIGHT_DISTANCE
		var sz := pz + sin(ang) * SIGHT_DISTANCE
		if absf(sx) > SITE_LIMIT or absf(sz) > SITE_LIMIT:
			continue
		var sy: float = float(sampler.call(sx, sz))
		if not is_finite(sy):
			continue
		if not _stand_clear(sx, sz, sy, obstacles):
			continue
		if segment_clear(Vector3(sx, sy + EYE_HEIGHT, sz), look, sampler, obstacles):
			return true
	return false

static func _candidate_transform(x: float, z: float, yaw: float, box: AABB, sampler: Callable) -> Transform3D:
	return seated_transform(x, z, yaw, box, sampler)

## Deterministic clear spot for a prop with local bounds `box` near `preferred` (x, z):
## no overlap with any static collider or rock/ruin/prop mesh box, on flat-enough ground,
## with a clear standing spot 3 m away at eye height that can see the prop. Searches
## fixed rings around the preferred spot; returns the seated transform.
static func place_transform(w: Node3D, t: Terrain3D, preferred: Vector2, box: AABB, yaw := 0.0, max_radius := MAX_SEARCH_RADIUS, seed_angle := 0.0, extra: Array[AABB] = []) -> Transform3D:
	var sampler := terrain_sampler(t)
	var base_x := clampf(preferred.x, -SITE_LIMIT, SITE_LIMIT)
	var base_z := clampf(preferred.y, -SITE_LIMIT, SITE_LIMIT)
	var reach := max_radius + SIGHT_DISTANCE + 2.5
	var base_y: float = float(sampler.call(base_x, base_z))
	var obstacles := obstacle_boxes(w, t, Vector3(base_x, base_y, base_z), reach)
	for b in extra:
		obstacles.append(b as AABB)
	var fallback := _candidate_transform(base_x, base_z, yaw, box, sampler)
	for radius_v in SEARCH_RADII:
		var radius := float(radius_v)
		if radius > max_radius + 0.001:
			break
		var count := 1 if radius <= 0.001 else clampi(int(round(radius * 8.0)), 8, 24)
		for k in count:
			var ang := seed_angle + float(k) * TAU / float(count)
			var x := clampf(base_x + cos(ang) * radius, -SITE_LIMIT, SITE_LIMIT)
			var z := clampf(base_z + sin(ang) * radius, -SITE_LIMIT, SITE_LIMIT)
			if not _ground_flat(t, x, z):
				continue
			var xf := _candidate_transform(x, z, yaw, box, sampler)
			var world_box := transformed_aabb(box, xf)
			var hit := false
			for ob in obstacles:
				if boxes_overlap(world_box, ob, CLEAR_MARGIN):
					hit = true
					break
			if hit:
				continue
			var gy: float = float(sampler.call(x, z))
			if not _view_clear(x, z, world_box.get_center(), gy, sampler, obstacles, seed_angle):
				continue
			return xf
	return fallback

## Report for a placed prop: number of overlapping obstacle boxes, number of clear
## 3 m eye-height sight directions, and ok = both satisfy the placement rules.
static func prop_clear_report(w: Node3D, t: Terrain3D, prop: Node3D) -> Dictionary:
	var report := {"ok": false, "overlaps": 0, "sight_dirs": 0, "obstacles": 0}
	if w == null or prop == null or not is_instance_valid(prop):
		return report
	var box := transformed_aabb(local_aabb(prop), prop.global_transform)
	var sampler := terrain_sampler(t)
	var pos := prop.global_position
	var obstacles := obstacle_boxes(w, t, pos, SIGHT_DISTANCE + 12.0)
	var overlaps := 0
	for ob in obstacles:
		if boxes_overlap(box, ob, 0.0):
			overlaps += 1
	var sight := 0
	var gy: float = float(sampler.call(pos.x, pos.z))
	var look := Vector3(box.get_center().x, maxf(box.get_center().y, gy + 0.35), box.get_center().z)
	for k in SIGHT_DIRECTIONS:
		var ang := float(k) * TAU / float(SIGHT_DIRECTIONS)
		var sx := pos.x + cos(ang) * SIGHT_DISTANCE
		var sz := pos.z + sin(ang) * SIGHT_DISTANCE
		if absf(sx) > SITE_LIMIT or absf(sz) > SITE_LIMIT:
			continue
		var sy: float = float(sampler.call(sx, sz))
		if not is_finite(sy):
			continue
		if not _stand_clear(sx, sz, sy, obstacles):
			continue
		if segment_clear(Vector3(sx, sy + EYE_HEIGHT, sz), look, sampler, obstacles):
			sight += 1
	report["overlaps"] = overlaps
	report["sight_dirs"] = sight
	report["obstacles"] = obstacles.size()
	report["ok"] = overlaps == 0 and sight > 0
	return report

func _mat(color: Color, emission := Color(0, 0, 0), energy := 0.0, rough := 0.85, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	if energy > 0.0:
		m.emission_enabled = true
		m.emission = emission if emission != Color(0, 0, 0) else color
		m.emission_energy_multiplier = energy
	return m

func _add(parent: Node3D, mesh: Mesh, pos: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	mi.material_override = mat
	parent.add_child(mi)
	return mi

func _lamp_light(parent: Node3D, color: Color, energy: float, reach: float, pos: Vector3) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.light_color = color
	light.light_energy = energy
	light.omni_range = reach
	light.position = pos
	parent.add_child(light)
	return light

func _sprig(parent: Node3D, at: Vector3, height: float, mat: Material) -> void:
	var stem := CylinderMesh.new()
	stem.top_radius = 0.022
	stem.bottom_radius = 0.04
	stem.height = height
	_add(parent, stem, at + Vector3(0.0, height * 0.5, 0.0), mat)
	var leaf := SphereMesh.new()
	leaf.radius = 0.085
	leaf.height = height * 0.72
	_add(parent, leaf, at + Vector3(0.0, height * 0.72, 0.0), mat)

func _add_kind_light(root: Node3D, kind: String) -> void:
	if not KIND_LIGHTS.has(kind):
		return
	var spec: Array = KIND_LIGHTS[kind]
	_lamp_light(root, spec[0] as Color, float(spec[1]), float(spec[2]), spec[3] as Vector3)

func _build_kind(root: Node3D, kind: String) -> void:
	if attach_model(root, kind):
		_add_kind_light(root, kind)
		return
	match kind:
		"beast_cairn":
			var stone := _mat(Color(0.42, 0.44, 0.38), Color(0.0, 0.0, 0.0), 0.0, 0.9)
			var moss := _mat(Color(0.48, 0.72, 0.40), Color(0.36, 0.80, 0.30), 0.5, 0.8)
			var bone := _mat(Color(0.82, 0.78, 0.66), Color(0.0, 0.0, 0.0), 0.0, 0.7)
			for i in 4:
				var rock := SphereMesh.new()
				rock.radius = 0.42 - 0.06 * float(i)
				rock.height = rock.radius * 1.5
				var ang := float(i) * 1.7
				_add(root, rock, Vector3(cos(ang) * 0.32, 0.16 + 0.11 * float(i), sin(ang) * 0.32), stone)
			for i in 2:
				var tusk := CylinderMesh.new()
				tusk.top_radius = 0.012
				tusk.bottom_radius = 0.085
				tusk.height = 0.85
				var side := -1.0 if i == 0 else 1.0
				_add(root, tusk, Vector3(side * 0.34, 0.42, 0.08), bone, Vector3(0.12, 0.0, side * -0.2))
			var mark := SphereMesh.new()
			mark.radius = 0.16
			mark.height = 0.3
			_add(root, mark, Vector3(0.0, 0.66, 0.0), moss)
		"weir_lamp":
			var wood := _mat(Color(0.30, 0.22, 0.14), Color(0.0, 0.0, 0.0), 0.0, 0.8)
			var iron := _mat(Color(0.24, 0.23, 0.21), Color(0.0, 0.0, 0.0), 0.0, 0.5, 0.6)
			var glow := _mat(Color(1.0, 0.80, 0.42), Color(1.0, 0.66, 0.28), 2.8, 0.4)
			var post := CylinderMesh.new()
			post.top_radius = 0.055
			post.bottom_radius = 0.075
			post.height = 1.55
			_add(root, post, Vector3(0.0, 0.775, 0.0), wood)
			var cage := BoxMesh.new()
			cage.size = Vector3(0.30, 0.34, 0.30)
			_add(root, cage, Vector3(0.0, 1.72, 0.0), iron)
			var flame := SphereMesh.new()
			flame.radius = 0.13
			flame.height = 0.26
			_add(root, flame, Vector3(0.0, 1.70, 0.0), glow)
			var roof := CylinderMesh.new()
			roof.top_radius = 0.02
			roof.bottom_radius = 0.28
			roof.height = 0.18
			_add(root, roof, Vector3(0.0, 1.98, 0.0), iron)
			_lamp_light(root, Color(1.0, 0.72, 0.36), 1.8, 5.5, Vector3(0.0, 1.72, 0.0))
		"mint_basket":
			var wicker := _mat(Color(0.44, 0.32, 0.18), Color(0.0, 0.0, 0.0), 0.0, 0.9)
			var mint := _mat(Color(0.56, 0.84, 0.58), Color(0.32, 0.78, 0.42), 0.5, 0.7)
			var band := _mat(Color(0.30, 0.22, 0.14), Color(0.0, 0.0, 0.0), 0.0, 0.85)
			var basket := CylinderMesh.new()
			basket.top_radius = 0.30
			basket.bottom_radius = 0.23
			basket.height = 0.30
			_add(root, basket, Vector3(0.0, 0.15, 0.0), wicker)
			var rim := TorusMesh.new()
			rim.inner_radius = 0.26
			rim.outer_radius = 0.32
			_add(root, rim, Vector3(0.0, 0.30, 0.0), band, Vector3(PI * 0.5, 0.0, 0.0))
			for i in 4:
				var ang := float(i) * TAU / 4.0 + 0.4
				_sprig(root, Vector3(cos(ang) * 0.12, 0.26, sin(ang) * 0.12), 0.34 + 0.05 * float(i % 2), mint)
		"mint_patch":
			var soil := _mat(Color(0.26, 0.20, 0.14), Color(0.0, 0.0, 0.0), 0.0, 0.95)
			var mint := _mat(Color(0.52, 0.82, 0.56), Color(0.36, 0.86, 0.48), 1.0, 0.65)
			var bed := CylinderMesh.new()
			bed.top_radius = 0.48
			bed.bottom_radius = 0.58
			bed.height = 0.12
			_add(root, bed, Vector3(0.0, 0.06, 0.0), soil)
			for i in 8:
				var ang := float(i) * TAU / 8.0
				var r := 0.14 + 0.16 * float(i % 3)
				_sprig(root, Vector3(cos(ang) * r, 0.10, sin(ang) * r), 0.42 + 0.07 * float(i % 3), mint)
			_lamp_light(root, Color(0.55, 0.95, 0.65), 0.7, 3.2, Vector3(0.0, 0.65, 0.0))
		"wick_lit":
			var stone := _mat(Color(0.40, 0.38, 0.34), Color(0.0, 0.0, 0.0), 0.0, 0.9)
			var brass := _mat(Color(0.62, 0.48, 0.22), Color(0.0, 0.0, 0.0), 0.0, 0.45, 0.65)
			var glow := _mat(Color(1.0, 0.82, 0.46), Color(1.0, 0.62, 0.24), 3.4, 0.35)
			var base := CylinderMesh.new()
			base.top_radius = 0.34
			base.bottom_radius = 0.44
			base.height = 0.24
			_add(root, base, Vector3(0.0, 0.12, 0.0), stone)
			var bowl := CylinderMesh.new()
			bowl.top_radius = 0.24
			bowl.bottom_radius = 0.18
			bowl.height = 0.22
			_add(root, bowl, Vector3(0.0, 0.52, 0.0), brass)
			var flame := SphereMesh.new()
			flame.radius = 0.12
			flame.height = 0.34
			_add(root, flame, Vector3(0.0, 0.76, 0.0), glow)
			_lamp_light(root, Color(1.0, 0.70, 0.34), 2.2, 6.0, Vector3(0.0, 0.80, 0.0))
		"wick_rest":
			var stone := _mat(Color(0.38, 0.40, 0.42), Color(0.0, 0.0, 0.0), 0.0, 0.9)
			var cloth := _mat(Color(0.40, 0.50, 0.60), Color(0.34, 0.58, 0.82), 0.55, 0.8)
			for i in 3:
				var slab := BoxMesh.new()
				slab.size = Vector3(0.62 - 0.12 * float(i), 0.16, 0.48 - 0.10 * float(i))
				_add(root, slab, Vector3(0.0, 0.08 + 0.16 * float(i), 0.0), stone, Vector3(0.0, 0.22 * float(i), 0.0))
			for i in 4:
				var wick := CylinderMesh.new()
				wick.top_radius = 0.028
				wick.bottom_radius = 0.028
				wick.height = 0.46
				_add(root, wick, Vector3(-0.18 + 0.12 * float(i), 0.60, 0.06 * float(i % 2)), cloth, Vector3(0.0, 0.0, PI * 0.5))
			_lamp_light(root, Color(0.44, 0.68, 0.96), 0.6, 3.0, Vector3(0.0, 0.72, 0.0))
		_:
			var box := BoxMesh.new()
			box.size = Vector3(0.4, 0.4, 0.4)
			_add(root, box, Vector3(0.0, 0.2, 0.0), _mat(Color(0.6, 0.55, 0.45)))
