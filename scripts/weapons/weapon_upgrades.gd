class_name WeaponUpgrades
extends RefCounted
## Each installed upgrade is one small mesh, including assembled multi-piece details.
static func create(id: String, design: Dictionary) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.name = id
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var length := float(design.get("length", 0.7))
	var head := length * 0.64
	var tint := Color(0.29, 0.23, 0.16)
	match id:
		"u_barbed_wire_binding", "u_radio_shock_core":
			tint = Color(0.46, 0.25, 0.12) if id == "u_radio_shock_core" else Color(0.34, 0.32, 0.28)
			for i in 7:
				var ring := TorusMesh.new()
				ring.inner_radius = 0.029
				ring.outer_radius = 0.035
				ring.rings = 10
				ring.ring_segments = 4
				_add(surface, ring, Vector3(0, head + i * 0.009, 0))
				if id == "u_barbed_wire_binding" and i % 2 == 0:
					_add(surface, _cone(0.005, 0.035), Vector3(0.032, head + i * 0.009, 0), Vector3(0, 0, -0.9))
		"u_serrated_saw_edge", "u_glass_sliver_edge", "u_glass_shard_point":
			tint = Color(0.33, 0.52, 0.43) if id != "u_serrated_saw_edge" else Color(0.46, 0.43, 0.36)
			for i in 5:
				_add(surface, _cone(0.014, 0.065), Vector3(0, head + i * 0.027, 0.04), Vector3(0.85, 0, 0))
		"u_riveted_scrap_plating":
			_add(surface, _box(Vector3(0.085, 0.12, 0.013)), Vector3(0, head, 0.035))
			for x in [-0.03, 0.03]:
				for y in [-0.04, 0.04]:
					_add(surface, _cone(0.008, 0.01, 0.008), Vector3(x, head + y, 0.045), Vector3(PI / 2, 0, 0))
		"u_torch_fuel_reservoir":
			tint = Color(0.45, 0.26, 0.10)
			_add(surface, _cone(0.045, 0.11, 0.045), Vector3(0.055, head * 0.6, 0))
			_add(surface, _box(Vector3(0.10, 0.018, 0.02)), Vector3(0.035, head * 0.6, 0))
			_add(surface, _cone(0.022, 0.07), Vector3(0, head + 0.1, 0)) # charred rag tongue
		"u_hooked_pry_bar", "u_sweeping_crowbar_guard":
			var y := head if id == "u_hooked_pry_bar" else 0.12
			_add(surface, _box(Vector3(0.18, 0.019, 0.022)), Vector3(0, y, 0.025))
			_add(surface, _box(Vector3(0.02, 0.065, 0.022)), Vector3(0.08, y + 0.025, 0.025), Vector3(0, 0, -0.3))
		"u_counterweight_caps":
			tint = Color(0.43, 0.34, 0.16)
			_add(surface, _cone(0.04, 0.055, 0.025), Vector3(0, -float(design.get("grip_length", 0.15)) * 0.5, 0))
		"u_quick_taped_grip":
			tint = Color(0.34, 0.35, 0.27)
			for i in 5:
				_add(surface, _box(Vector3(0.055, 0.014, 0.04)), Vector3(0, (i - 2) * 0.022, 0), Vector3(0, 0.2 * i, 0.22 if i % 2 == 0 else -0.22))
		"u_pipe_reach_extension":
			_add(surface, _cone(0.023, 0.28, 0.023), Vector3(0.025, 0.28, 0))
		_:
			m.free()
			return null
	m.mesh = surface.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.metallic = 0.65
	mat.roughness = 0.78
	if id == "u_torch_fuel_reservoir":
		mat.emission_enabled = true
		mat.emission = Color(0.42, 0.08, 0.005)
		mat.emission_energy_multiplier = 0.6
	m.material_override = mat
	return m

static func _add(st: SurfaceTool, mesh: PrimitiveMesh, pos: Vector3, rot := Vector3.ZERO) -> void:
	st.append_from(mesh, 0, Transform3D(Basis.from_euler(rot), pos))

static func _box(size: Vector3) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = size
	return mesh

static func _cone(radius: float, height: float, top := 0.0) -> CylinderMesh:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = radius
	mesh.top_radius = top
	mesh.height = height
	mesh.radial_segments = 8
	mesh.rings = 1
	return mesh
