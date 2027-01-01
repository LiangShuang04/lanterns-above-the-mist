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
	_update_labels()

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
			_labels.erase(flag)
	for flag in _props.keys():
		if not str(flag) in _order:
			var gone: Node3D = active_prop(str(flag))
			if gone != null:
				gone.queue_free()
			_props.erase(flag)
			_labels.erase(flag)

func active_prop(flag: String) -> Node3D:
	var n: Variant = _props.get(flag)
	if n != null and is_instance_valid(n):
		return n as Node3D
	return null

func has_prop(flag: String) -> bool:
	return active_prop(flag) != null

func _spawn_prop(flag: String) -> Node3D:
	if not _descs.has(flag):
		return null
	var d: Dictionary = _descs[flag]
	var off: Vector2 = d.get("offset", Vector2.ZERO)
	var placement_data := {"site": str(d.get("site", "")), "offset": [off.x, off.y]}
	var pos := Story.placement(world, terrain, rects, placement_data)
	var root := Node3D.new()
	root.name = "Outcome_%s" % flag.validate_node_name()
	root.add_to_group("story_outcome")
	root.set_meta("flag", flag)
	add_child(root)
	root.global_position = pos
	_build_kind(root, str(d.get("kind", "")))
	seat_on_terrain(root, terrain)
	var label_text := str(d.get("label", ""))
	if label_text != "":
		var tag := Label3D.new()
		tag.text = label_text
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.font_size = 30
		tag.pixel_size = 0.0035
		tag.outline_size = 8
		tag.outline_modulate = Color(0.05, 0.04, 0.03, 0.92)
		tag.modulate = LABEL_COLOR
		tag.position = Vector3(0.0, LABEL_HEIGHT, 0.0)
		tag.visible = false
		root.add_child(tag)
		_labels[flag] = tag
	_props[flag] = root
	_update_labels()
	return root

func _player_node() -> Node3D:
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null:
		return null
	var p := loop.get_first_node_in_group("player")
	if p is Node3D:
		return p as Node3D
	if loop.root != null:
		var alt := loop.root.find_child("Player", true, false)
		if alt is Node3D:
			return alt as Node3D
	return null

## The name tag fades in only when the player stands within LABEL_RANGE metres.
func _update_labels() -> void:
	if _labels.is_empty():
		return
	var player := _player_node()
	for flag in _labels.keys():
		var raw: Variant = _labels[flag]
		if raw == null or not is_instance_valid(raw):
			_labels.erase(flag)
			continue
		var tag := raw as Label3D
		var prop := active_prop(str(flag))
		if tag == null or prop == null or player == null:
			if tag != null:
				tag.visible = false
			continue
		var d := prop.global_position.distance_to(player.global_position)
		var a := clampf((LABEL_RANGE - d) / LABEL_FADE, 0.0, 1.0)
		if d >= LABEL_RANGE:
			a = 0.0
		var col := LABEL_COLOR
		col.a = a
		tag.modulate = col
		tag.visible = a > LABEL_ALPHA_MIN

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
