class_name QuestOutcomes
extends Node3D
## Visible world consequences for the side quests' choices: one prop per outcome flag,
## placed at the outcome's landmarks site and rebuilt from the saved quest flags
## (Game.state().quests.read_notes), so the consequence survives save and load.

const QUESTS_PATH := "res://data/quests.json"
const POLL_EVERY := 0.2

var world: Node3D
var terrain: Terrain3D
var rects: Array[Rect2] = []
var _descs: Dictionary = {}
var _order: Array[String] = []
var _props: Dictionary = {}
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
	for flag in _props.keys():
		if not str(flag) in _order:
			var gone: Node3D = active_prop(str(flag))
			if gone != null:
				gone.queue_free()
			_props.erase(flag)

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
	var label_text := str(d.get("label", ""))
	if label_text != "":
		var tag := Label3D.new()
		tag.text = label_text
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.font_size = 30
		tag.pixel_size = 0.0035
		tag.outline_size = 8
		tag.outline_modulate = Color(0.05, 0.04, 0.03, 0.92)
		tag.modulate = Color(0.96, 0.88, 0.72)
		tag.position = Vector3(0.0, 1.5, 0.0)
		root.add_child(tag)
	_props[flag] = root
	return root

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

func _build_kind(root: Node3D, kind: String) -> void:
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
