class_name Pickup
extends Node3D
## An item lying in the world. Its mesh is built from the item's "look" in data/items.json
## (shape, size in metres lying down, colour, metal, roughness), so new content needs no art.
## The Interactor on the player finds these through the "pickup" group.

const RUST := "res://assets/polyhaven/textures/rusty_metal_02/rusty_metal_02_%s_1k.jpg"
const CLOTH := "res://assets/polyhaven/textures/cotton_jersey/cotton_jersey_nor_gl_1k.jpg"

static var _materials := {}

var item_id := ""
var count := 1
var item := {}
var _meshes: Array[MeshInstance3D] = []
var _lit := false
var icon_view := false

static func create(id: String, amount := 1) -> Pickup:
	var p := Pickup.new()
	p.item_id = id
	p.count = amount
	return p

func _ready() -> void:
	item = Game.items().get_item(item_id)
	name = "Pickup_%s" % item_id
	add_to_group("pickup")
	if item.is_empty():
		push_error("Pickup: unknown item %s" % item_id)
		return
	_build(item.look)

## Highest point of the object, for the hand to reach to.
func grab_point() -> Vector3:
	var h: float = item.get("look", {}).get("size", [0, 0.1, 0])[1]
	return global_position + Vector3.UP * h * 0.6

## A faint warm rim when it is the one the player would pick up. Each pickup gets its
## own lit copy so highlighting it never lights another pickup sharing the same material.
func highlight(on: bool) -> void:
	if on == _lit:
		return
	_lit = on
	for m in _meshes:
		if not is_instance_valid(m):
			continue
		if on:
			var base := m.material_override as StandardMaterial3D
			if base == null:
				continue
			var lit := base.duplicate() as StandardMaterial3D
			lit.emission_enabled = true
			lit.emission = Color(1.0, 0.78, 0.45)
			lit.emission_energy_multiplier = 0.25
			lit.rim_enabled = true
			lit.rim = 0.6
			m.set_meta("base_mat", base)
			m.material_override = lit
		else:
			if m.has_meta("base_mat"):
				m.material_override = m.get_meta("base_mat")
				m.remove_meta("base_mat")
			else:
				var mat := m.material_override as StandardMaterial3D
				if mat:
					mat.emission_enabled = false
					mat.rim_enabled = false

func _build(look: Dictionary) -> void:
	if item.get("category") == "weapon" and WeaponVisuals.build_pickup(self, item_id, _meshes):
		for m in _meshes:
			m.visibility_range_end = ItemArt.VIEW_RANGE
			m.visibility_range_end_margin = ItemArt.VIEW_FADE
			m.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			m.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		if icon_view:
			var e := ItemArt.entry(item_id)
			if e.has("icon_rot"):
				var holder := get_node_or_null("WeaponModel") as Node3D
				if holder:
					holder.rotation_degrees = ItemArt.rot_degrees(e.get("icon_rot"))
		return
	if ItemArt.place(self, item, _meshes, icon_view) != null:
		return
	var size := Vector3(look.size[0], look.size[1], look.size[2])
	var shape: String = look.shape
	var mat := _material(look)
	match shape:
		"cylinder", "can", "jar":
			# stands on its end
			_part(_cyl(minf(size.x, size.z) * 0.5, size.y), Vector3(0, size.y * 0.5, 0), Vector3.ZERO, mat)
			if shape == "jar":
				_part(_cyl(minf(size.x, size.z) * 0.42, size.y * 0.12), Vector3(0, size.y * 1.03, 0), Vector3.ZERO, _material(look, 0.6))
		"bottle":
			# lying on its side, neck along x
			var r := minf(size.y, size.z) * 0.5
			_part(_cyl(r, size.x * 0.7), Vector3(-size.x * 0.15, r, 0), Vector3(0, 0, PI * 0.5), mat)
			_part(_cyl(r * 0.35, size.x * 0.3), Vector3(size.x * 0.35, r, 0), Vector3(0, 0, PI * 0.5), mat)
		"pipe", "rod":
			var r := minf(size.y, size.z) * 0.5
			_part(_cyl(r, size.x), Vector3(0, r, 0), Vector3(0, 0, PI * 0.5), mat)
		"blade":
			# a grip and a flat blade
			_part(_box(Vector3(size.x * 0.7, size.y * 0.4, size.z)), Vector3(size.x * 0.15, size.y * 0.2, 0), Vector3.ZERO, mat)
			_part(_cyl(size.y * 0.5, size.x * 0.3), Vector3(-size.x * 0.35, size.y * 0.5, 0), Vector3(0, 0, PI * 0.5), _material(look, 0.0, Color(0.22, 0.18, 0.15)))
		"sphere":
			var s := SphereMesh.new()
			s.radius = 0.5
			s.height = 1.0
			s.radial_segments = 16
			s.rings = 8
			_part(s, Vector3(0, size.y * 0.5, 0), Vector3.ZERO, mat, size)
		"bundle", "bag":
			# soft: a squashed capsule, slumped
			var c := CapsuleMesh.new()
			c.radius = 0.5
			c.height = 1.0
			c.radial_segments = 12
			c.rings = 4
			_part(c, Vector3(0, size.y * 0.45, 0), Vector3(0, 0, PI * 0.5), mat, Vector3(size.y, size.x, size.z))
			if shape == "bag":
				_part(_box(Vector3(size.x * 0.1, size.y * 0.5, size.z * 1.02)), Vector3(size.x * 0.3, size.y * 0.5, 0), Vector3.ZERO, _material(look, 0.0, Color(0.2, 0.17, 0.13)))
		"crate":
			_part(_box(size), Vector3(0, size.y * 0.5, 0), Vector3.ZERO, mat)
			for x in [-0.42, 0.42]:
				_part(_box(Vector3(size.x * 0.08, size.y * 1.02, size.z * 1.02)), Vector3(size.x * x, size.y * 0.5, 0), Vector3.ZERO, _material(look, 0.0, Color(0.25, 0.2, 0.15)))
		"sheet":
			# a bent plate, one corner lifted off the ground
			_part(_box(size), Vector3(0, size.y * 0.5 + size.x * 0.05, 0), Vector3(0.0, 0.0, 0.1), mat)
		_:
			_part(_box(size), Vector3(0, size.y * 0.5, 0), Vector3.ZERO, mat)

func _part(mesh: Mesh, pos: Vector3, rot: Vector3, mat: Material, scale_by := Vector3.ONE) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	mi.scale = scale_by
	mi.material_override = (mat as StandardMaterial3D).duplicate()
	mi.visibility_range_end = ItemArt.VIEW_RANGE
	mi.visibility_range_end_margin = ItemArt.VIEW_FADE
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)
	_meshes.append(mi)

func _box(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b

func _cyl(r: float, h: float) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = r
	c.bottom_radius = r
	c.height = h
	c.radial_segments = 14
	c.rings = 1
	return c

## Shared per look: worn metal gets the rust scan's normals, soft things the cloth weave.
func _material(look: Dictionary, metal_override := -1.0, tint := Color(-1, 0, 0)) -> StandardMaterial3D:
	var key := "%s|%s|%s|%s" % [look.get("color"), look.get("metal"), metal_override, tint]
	if _materials.has(key):
		return _materials[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = tint if tint.r >= 0.0 else Color.html(look.get("color", "#6b6258"))
	m.metallic = metal_override if metal_override >= 0.0 else float(look.get("metal", 0.2))
	m.roughness = float(look.get("rough", 0.8))
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE / 0.25
	var soft: bool = look.get("shape") in ["bundle", "bag"]
	var normal := CLOTH if soft else RUST % "nor_gl"
	if ResourceLoader.exists(normal):
		m.normal_enabled = true
		m.normal_texture = load(normal)
		m.normal_scale = 0.7
	if not soft and m.metallic > 0.4 and ResourceLoader.exists(RUST % "diff"):
		# rust shows through worn metal
		m.detail_enabled = true
		m.detail_mask = load(RUST % "arm")
		m.detail_albedo = load(RUST % "diff")
		m.detail_blend_mode = BaseMaterial3D.BLEND_MODE_MUL
		m.detail_uv_layer = BaseMaterial3D.DETAIL_UV_1
	_materials[key] = m
	return m
