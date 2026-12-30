class_name WeaponTrail
extends MeshInstance3D
## World-space samples; cleared immediately on recovery/cancel/unequip.
const WINDOW := 0.15
var samples: Array[Dictionary] = []
var clock := 0.0
var ribbon := ImmediateMesh.new()

func _init() -> void:
	mesh = ribbon
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	material_override = mat
	visible = false

func clear() -> void:
	samples.clear()
	ribbon.clear_surfaces()
	visible = false

func sample(delta: float, active: bool, tip: Vector3, heel: Vector3, tint: Color) -> void:
	if not active:
		if visible or not samples.is_empty():
			clear()
		return
	clock += delta
	samples.append({"time": clock, "tip": tip, "heel": heel})
	while not samples.is_empty() and clock - float(samples[0].time) > WINDOW:
		samples.pop_front()
	ribbon.clear_surfaces()
	visible = samples.size() >= 2
	if not visible:
		return
	ribbon.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for s in samples:
		var color := tint
		color.a = 0.55 * (1.0 - (clock - float(s.time)) / WINDOW)
		ribbon.surface_set_color(color)
		ribbon.surface_add_vertex(s.heel)
		ribbon.surface_add_vertex(s.tip)
	ribbon.surface_end()
