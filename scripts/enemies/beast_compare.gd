class_name BeastCompare
extends Node3D
## Story 040: the compare spot. A calm clearing a short walk from the start where each of
## our four-legged beasts stands beside its Quaternius pack counterpart in one row; every
## pair walks, eats and attacks in turn with name labels above. F8 teleports there (and
## leaves again); F7 swaps the body set of every mapped enemy in the world without a restart.
## Nothing here is part of normal play: no actors, labels or markers exist until F8, and the
## spot is only searched for (open flat ground, no props within 4 m) on first use.

const COMPARE_KEY := "beast_compare"
const TOGGLE_KEY := "beast_toggle"
const STAND_DISTANCE := 12.0
const SKIP_NAMES := ["Player", "Enemies", "BeastCompare", "Dust", "Rain", "Weather", "SkyDome", "FarRidges", "GrassField", "Loot", "AmbientLife"]
const SMALL_PLANT_WORDS := ["grass", "weed", "fern", "shrub", "herb", "flower", "leaf", "plant", "moss"]
const FALLBACK_CLEARANCE_STEPS := [[5.0, 1.2, 0.35], [4.0, 1.3, 0.4], [3.0, 1.5, 0.45], [2.0, 2.0, 0.65], [0.0, 4.0, 99.0]]

var world: Node3D
var terrain: Terrain3D
var player: CharacterBody3D
var center := Vector3.ZERO
var compare_on := false
var actors_root: Node3D
var actors: Array[BeastCompareActor] = []
var sign_label: Label3D
var cycle_time := 0.0
var saved_pos := Vector3.ZERO
var saved_yaw := 0.0
var saved_pitch := 0.0
var saved_state := false
# diagnostics of the chosen spot (checked by tests and printed by tools/beast_shots.gd)
var spot_ready := false
var obstacle_count := 0
var spot_clearance := 0.0
var spot_flatness_span := 0.0
var spot_local_flatness := 0.0
var spot_radius := 0.0
var spot_nearest := ""
var row_yaw := 0.0
var row_dir := Vector2(1.0, 0.0)
var face_dir := Vector2(0.0, 1.0)

static func install(p_world: Node3D) -> Node:
	var existing := p_world.get_node_or_null("BeastCompare")
	if existing != null:
		return existing
	var node := BeastCompare.new()
	node.name = "BeastCompare"
	node.world = p_world
	p_world.add_child(node)
	return node

func _ready() -> void:
	if world == null:
		world = get_parent() as Node3D
	if world != null:
		terrain = world.get_node_or_null("Terrain") as Terrain3D
		player = world.get_node_or_null("Player") as CharacterBody3D
	set_physics_process(false)

func compare_config() -> Dictionary:
	var raw: Variant = BeastPack.config().get("compare", {})
	return raw if raw is Dictionary else {}

func timeline() -> Array:
	var raw: Variant = compare_config().get("timeline", [])
	return raw if raw is Array else []

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(TOGGLE_KEY):
		var next := BeastPack.toggle()
		_toast("Beast bodies: %s (F7)" % ("Quaternius pack" if next == BeastPack.SET_PACK else "ours"))
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()
		return
	if event.is_action_pressed(COMPARE_KEY):
		set_compare(not compare_on)
		var vp2 := get_viewport()
		if vp2 != null:
			vp2.set_input_as_handled()

func _toast(text: String) -> void:
	if player == null or not is_instance_valid(player):
		return
	var hands := player.get_node_or_null("Interactor")
	if hands != null and hands.has_method("show_toast"):
		hands.call("show_toast", text)

func set_compare(on: bool) -> bool:
	if on == compare_on:
		return compare_on
	if on:
		if player == null or not is_instance_valid(player) or world == null:
			return false
		if Game.vitals() != null and Game.vitals().dead:
			return false
		_enter()
	else:
		_leave()
	return compare_on

func _enter() -> void:
	saved_pos = player.global_position
	var rig := player.get_node_or_null("CameraRig")
	saved_yaw = float(rig.get("yaw")) if rig != null and rig.get("yaw") != null else 0.0
	saved_pitch = float(rig.get("pitch")) if rig != null and rig.get("pitch") != null else 0.0
	saved_state = true
	cycle_time = 0.0
	ensure_spot()
	_build_actors()
	var face3 := Vector3(face_dir.x, 0.0, face_dir.y)
	var stand := center + face3 * float(compare_config().get("stand_distance", STAND_DISTANCE))
	stand.y = _ground_height(stand) + 0.15
	player.global_position = stand
	if player is CharacterBody3D:
		(player as CharacterBody3D).velocity = Vector3.ZERO
	if rig != null:
		rig.set("yaw", atan2(face_dir.x, face_dir.y))
		rig.set("pitch", deg_to_rad(6.0))
	compare_on = true
	set_physics_process(true)
	_toast("Beast comparison — F7 swaps the body set, F8 leaves")

func _leave() -> void:
	compare_on = false
	set_physics_process(false)
	if actors_root != null and is_instance_valid(actors_root):
		actors_root.queue_free()
	actors_root = null
	actors.clear()
	sign_label = null
	if saved_state and player != null and is_instance_valid(player):
		player.global_position = saved_pos
		if player is CharacterBody3D:
			(player as CharacterBody3D).velocity = Vector3.ZERO
		var rig := player.get_node_or_null("CameraRig")
		if rig != null:
			rig.set("yaw", saved_yaw)
			rig.set("pitch", saved_pitch)
	saved_state = false
	_toast("Beast bodies: %s (F7)" % ("Quaternius pack" if BeastPack.active_set == BeastPack.SET_PACK else "ours"))

func _build_actors() -> void:
	if actors_root != null and is_instance_valid(actors_root):
		actors_root.queue_free()
	actors_root = Node3D.new()
	actors_root.name = "CompareActors"
	add_child(actors_root)
	actors.clear()
	var definitions := {}
	for entry in Spawner.definitions():
		if entry is Dictionary and entry.get("id") is String:
			definitions[str(entry.id)] = entry
	var ids := BeastPack.mapped_ids()
	var cmp := compare_config()
	var pair_spacing := float(cmp.get("pair_spacing", 4.4))
	var mate_spacing := float(cmp.get("mate_spacing", 2.0))
	var walk_range := float(cmp.get("walk_range", 2.2))
	var ours_walk := float(cmp.get("ours_walk_speed", 1.1))
	var placed: Array[String] = []
	for enemy_id in ids:
		var def: Dictionary = definitions.get(enemy_id, {})
		if def.is_empty():
			continue
		placed.append(enemy_id)
	var cols := placed.size()
	var row3 := Vector3(row_dir.x, 0.0, row_dir.y)
	var face3 := Vector3(face_dir.x, 0.0, face_dir.y)
	var lane3 := face3
	var actor_yaw := atan2(-face_dir.x, -face_dir.y)
	var index := 0
	for enemy_id in placed:
		var pair := BeastPack.pair(enemy_id)
		var def: Dictionary = definitions[enemy_id]
		var pack_name := str(pair.get("pack", ""))
		# one straight row along row_dir, all facing the player who arrives on face_dir
		var pair_center := center + row3 * ((float(index) - float(cols - 1) * 0.5) * pair_spacing)
		var ours_pos := pair_center - row3 * (mate_spacing * 0.5)
		var pack_pos := pair_center + row3 * (mate_spacing * 0.5)
		ours_pos.y = _ground_height(ours_pos)
		pack_pos.y = _ground_height(pack_pos)
		var ours_height := float(pair.get("ours_height", float(def.get("body", {}).get("height", 1.0))))
		var ours := BeastCompareActor.new()
		ours.name = "Ours_%s" % enemy_id
		actors_root.add_child(ours)
		ours.setup_ours(def, "%s (ours)" % str(def.get("name", enemy_id)))
		ours.base_pos = ours_pos
		ours.global_position = ours_pos
		ours.lane_dir = lane3
		ours.walk_speed = ours_walk
		ours.walk_range = walk_range
		ours.cycle_offset = index * float(cmp.get("pair_phase_offset", 0.9))
		ours.base_yaw = actor_yaw
		ours._yaw = actor_yaw
		actors.append(ours)
		var pack := BeastCompareActor.new()
		pack.name = "Pack_%s" % pack_name
		actors_root.add_child(pack)
		pack.setup_pack(pack_name, ours_height, "%s (pack)" % pack_name)
		pack.base_pos = pack_pos
		pack.global_position = pack_pos
		pack.lane_dir = lane3
		pack.walk_range = walk_range
		pack.cycle_offset = index * float(cmp.get("pair_phase_offset", 0.9))
		pack.base_yaw = actor_yaw
		pack._yaw = actor_yaw
		actors.append(pack)
		index += 1
	sign_label = Label3D.new()
	sign_label.name = "CompareSign"
	sign_label.text = "Beast comparison — [F7] swap bodies in the world  ·  [F8] leave"
	sign_label.font_size = int(cmp.get("sign_font_size", 46))
	sign_label.pixel_size = float(cmp.get("sign_pixel_size", 0.004))
	sign_label.outline_size = 10
	sign_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sign_label.modulate = Color(1.0, 0.93, 0.72)
	sign_label.outline_modulate = Color(0.04, 0.04, 0.05, 0.92)
	sign_label.position = center + face3 * (float(cmp.get("stand_distance", STAND_DISTANCE)) - 2.0) + Vector3(0.0, 3.6, 0.0)
	sign_label.visibility_range_end = 90.0
	actors_root.add_child(sign_label)

func _physics_process(delta: float) -> void:
	advance(delta)

## Advances the compare timeline by delta (also called directly by the tests with fixed steps).
func advance(delta: float) -> void:
	if not compare_on:
		return
	var steps := timeline()
	var total := 0.0
	for entry in steps:
		if entry is Array and (entry as Array).size() >= 2:
			total += float(entry[1])
	if total <= 0.0:
		return
	cycle_time += delta
	for actor in actors:
		if not is_instance_valid(actor):
			continue
		var t := fposmod(cycle_time + actor.cycle_offset, total)
		var action := "idle"
		var action_t := 0.0
		for entry in steps:
			if not (entry is Array) or (entry as Array).size() < 2:
				continue
			var duration := float(entry[1])
			if t < duration:
				action = str(entry[0])
				action_t = t
				break
			t -= duration
		actor.step(action, action_t, delta)

func _ground_height(at: Vector3) -> float:
	if terrain != null and terrain.data != null and terrain.data.has_method("get_height"):
		return float(terrain.data.get_height(Vector3(at.x, 0.0, at.z)))
	return 0.0

## Finds (once) the compare spot: open flat ground, a short walk from the start, no props or
## colliders within prop_clearance (4 m) of any of the twelve actor spots, one straight row
## (its direction is searched too so it fits the open ground). The spot chosen is the
## flattest, clearest candidate with the most margin above the 4 m clearance.
func ensure_spot() -> void:
	if spot_ready:
		return
	spot_ready = true
	var cmp := compare_config()
	var min_radius := float(cmp.get("min_radius", 14.0))
	var max_radius := float(cmp.get("max_radius", 28.0))
	var pair_spacing := float(cmp.get("pair_spacing", 4.4))
	var mate_spacing := float(cmp.get("mate_spacing", 2.0))
	var calm_radius := float(cmp.get("calm_actor_radius", 38.0))
	var obstacles := _collect_obstacles()
	obstacle_count = obstacles.size()
	var row_half := (float(maxi(BeastPack.mapped_ids().size(), 1) - 1) * 0.5) * pair_spacing + mate_spacing * 0.5
	var best := {}
	for limits in FALLBACK_CLEARANCE_STEPS:
		var need_clear := float(limits[0])
		var max_span := float(limits[1])
		var max_local := float(limits[2])
		best = {}
		for yaw_i in 12:
			var yaw := PI * float(yaw_i) / 12.0
			var row := Vector2(cos(yaw), sin(yaw))
			var face := Vector2(-row.y, row.x)
			for radius_i in range(int(min_radius), int(max_radius) + 1, 1):
				for angle_i in 72:
					var angle := TAU * float(angle_i) / 72.0
					var c := Vector2(cos(angle), sin(angle)) * float(radius_i)
					if absf(c.x) > 45.0 or absf(c.y) > 45.0:
						continue
					var actors := _layout_actors(c, pair_spacing, mate_spacing, row)
					var in_calm := true
					for actor in actors:
						if actor.length() > calm_radius:
							in_calm = false
							break
					if not in_calm:
						continue
					var min_clear := 999.0
					var nearest := ""
					var blocked := false
					for actor in actors:
						for obstacle in obstacles:
							var distance := _rect_distance(actor, obstacle["rect"] as Rect2)
							if distance < min_clear:
								min_clear = distance
								nearest = str(obstacle.get("name", ""))
								if min_clear < need_clear:
									blocked = true
									break
						if blocked:
							break
					if blocked:
						continue
					var span := _terrain_span(c, row_half, row, face)
					if span > max_span:
						continue
					var local := _local_span(actors)
					if local > max_local:
						continue
					var score := minf(min_clear, 8.0) - span * 3.0 - absf(float(radius_i) - 20.0) * 0.08 - local * 8.0
					if best.is_empty() or score > float(best["score"]):
						best = {"c": c, "clear": min_clear, "span": span, "local": local, "radius": float(radius_i), "score": score, "nearest": nearest, "row": row, "face": face}
		if not best.is_empty():
			break
	if best.is_empty():
		best = {"c": Vector2(0.0, -20.0), "clear": 0.0, "span": 0.0, "local": 0.0, "radius": 20.0, "score": 0.0, "nearest": "", "row": Vector2(1.0, 0.0), "face": Vector2(0.0, 1.0)}
	var chosen: Vector2 = best["c"]
	spot_clearance = float(best["clear"])
	spot_flatness_span = float(best["span"])
	spot_local_flatness = float(best["local"])
	spot_radius = float(best["radius"])
	spot_nearest = str(best.get("nearest", ""))
	row_dir = best["row"] as Vector2
	face_dir = best["face"] as Vector2
	row_yaw = atan2(row_dir.y, row_dir.x)
	center = Vector3(chosen.x, _ground_height(Vector3(chosen.x, 0.0, chosen.y)), chosen.y)

func _layout_actors(c: Vector2, pair_spacing: float, mate_spacing: float, row: Vector2) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var cols := maxi(BeastPack.mapped_ids().size(), 1)
	for col in cols:
		for side in [-0.5, 0.5]:
			out.append(c + row * ((float(col) - float(cols - 1) * 0.5) * pair_spacing + float(side) * mate_spacing))
	return out

func _terrain_span(c: Vector2, row_half: float, row: Vector2, face: Vector2) -> float:
	if terrain == null or terrain.data == null:
		return 0.0
	var low := 999.0
	var high := -999.0
	for x_i in 19:
		var x := -row_half - 1.5 + float(x_i) * (row_half * 2.0 + 3.0) / 18.0
		for z_i in 9:
			var z := -4.0 + float(z_i)
			var p := c + row * x + face * z
			var h := float(terrain.data.get_height(Vector3(p.x, 0.0, p.y)))
			low = minf(low, h)
			high = maxf(high, h)
	return high - low if high >= low else 0.0

func _local_span(actors: Array[Vector2]) -> float:
	if terrain == null or terrain.data == null:
		return 0.0
	var worst := 0.0
	for actor in actors:
		var low := 999.0
		var high := -999.0
		for dx in [-1.0, 0.0, 1.0]:
			for dz in [-1.0, 0.0, 1.0]:
				var h := float(terrain.data.get_height(Vector3(actor.x + float(dx), 0.0, actor.y + float(dz))))
				low = minf(low, h)
				high = maxf(high, h)
		worst = maxf(worst, high - low)
	return worst

## All things that would sit in the way near the compare spot: prop meshes, static body
## colliders (ruins, slabs, boulders, kiln, temple, ...), batched props (cars, barrels,
## rocks, pottery...), the ruin footprints and the car/barrel clusters. Tiny plants/pickups
## are ignored.
func _collect_obstacles() -> Array:
	var obstacles: Array = []
	if world == null:
		return obstacles
	for node in world.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_visible_in_tree() or _ignored(mi):
			continue
		var box := mi.mesh.get_aabb()
		var xform := mi.global_transform
		var aabb := AABB(xform * box.position, Vector3.ZERO)
		for corner in 8:
			var p: Vector3 = xform * box.get_endpoint(corner)
			aabb = aabb.expand(p)
		var size := aabb.size
		if size.y < 0.4 or size.y > 30.0 or maxf(size.x, size.z) > 45.0:
			continue
		var rect := Rect2(aabb.position.x, aabb.position.z, size.x, size.z)
		if rect.get_center().length() > 46.0:
			continue
		obstacles.append({"name": str(world.get_path_to(mi)), "rect": rect})
	for node in world.find_children("*", "StaticBody3D", true, false):
		var body := node as StaticBody3D
		if body == null or _ignored(body):
			continue
		for child in body.get_children():
			if child is CollisionShape3D:
				var rect := _shape_rect(child as CollisionShape3D)
				if rect.size != Vector2.ZERO and rect.get_center().length() < 46.0:
					obstacles.append({"name": "body:" + str(world.get_path_to(body)), "rect": rect})
	for node in world.find_children("*", "MultiMeshInstance3D", true, false):
		var mmi := node as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null or mmi.multimesh.mesh == null or not mmi.is_visible_in_tree() or _ignored(mmi):
			continue
		var lname := str(mmi.name).to_lower()
		var small_plant := false
		for word in SMALL_PLANT_WORDS:
			if word in lname:
				small_plant = true
				break
		if small_plant:
			continue
		var count := mmi.multimesh.instance_count
		if count > 300:
			continue
		var mesh_aabb := mmi.multimesh.mesh.get_aabb()
		if mesh_aabb.size.y < 0.45 or mesh_aabb.size.y > 25.0:
			continue
		var base := mmi.global_transform
		for i in count:
			var xf: Transform3D = base * mmi.multimesh.get_instance_transform(i)
			var origin := xf.origin
			if Vector2(origin.x, origin.z).length() > 46.0:
				continue
			var sc := xf.basis.get_scale()
			var radius := maxf(mesh_aabb.size.x, mesh_aabb.size.z) * 0.5 * maxf(sc.x, sc.z)
			if mesh_aabb.size.y * sc.y < 0.45 or radius < 0.2:
				continue
			obstacles.append({"name": "batch:" + str(world.get_path_to(mmi)), "rect": Rect2(origin.x - radius, origin.z - radius, radius * 2.0, radius * 2.0)})
	for kind in Dressing.spots:
		var radius := 2.6 if kind == "car" else 2.0
		for p in Dressing.spots[kind]:
			if p is Vector2:
				obstacles.append({"name": "spot:" + str(kind), "rect": Rect2((p as Vector2).x - radius, (p as Vector2).y - radius, radius * 2.0, radius * 2.0)})
	var rects: Variant = world.get("ruin_rects")
	if rects is Array:
		for raw in rects:
			if raw is Rect2:
				obstacles.append({"name": "ruin_rect", "rect": raw})
	for array_pos in Spawner.spirit_array_positions():
		obstacles.append({"name": "spirit_array", "rect": Rect2(array_pos.x - 4.0, array_pos.y - 4.0, 8.0, 8.0)})
	return obstacles

func _ignored(node: Node) -> bool:
	var cur: Node = node
	while cur != null and cur != world:
		if str(cur.name) in SKIP_NAMES:
			return true
		cur = cur.get_parent()
	return false

func _shape_rect(cs: CollisionShape3D) -> Rect2:
	var shape := cs.shape
	if shape == null:
		return Rect2()
	var xform := cs.global_transform
	var corners: Array[Vector3] = []
	if shape is BoxShape3D:
		var half: Vector3 = (shape as BoxShape3D).size * 0.5
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				corners.append(xform * Vector3(half.x * float(sx), 0.0, half.z * float(sz)))
	elif shape is CylinderShape3D:
		var r: float = (shape as CylinderShape3D).radius
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				corners.append(xform * Vector3(r * float(sx), 0.0, r * float(sz)))
	elif shape is SphereShape3D:
		var r2: float = (shape as SphereShape3D).radius
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				corners.append(xform * Vector3(r2 * float(sx), 0.0, r2 * float(sz)))
	elif shape is CapsuleShape3D:
		var r3: float = (shape as CapsuleShape3D).radius
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				corners.append(xform * Vector3(r3 * float(sx), 0.0, r3 * float(sz)))
	elif shape is ConvexPolygonShape3D:
		var points: PackedVector3Array = (shape as ConvexPolygonShape3D).points
		for p in points:
			corners.append(xform * Vector3(p.x, 0.0, p.z))
	else:
		return Rect2()
	if corners.is_empty():
		return Rect2()
	var rect := Rect2(Vector2(corners[0].x, corners[0].z), Vector2.ZERO)
	for corner in corners:
		rect = rect.expand(Vector2(corner.x, corner.z))
	return rect

func _rect_distance(p: Vector2, r: Rect2) -> float:
	var dx := maxf(maxf(r.position.x - p.x, 0.0), p.x - r.end.x)
	var dy := maxf(maxf(r.position.y - p.y, 0.0), p.y - r.end.y)
	return sqrt(dx * dx + dy * dy)
