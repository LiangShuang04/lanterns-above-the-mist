extends RefCounted
## Shared styling for enemy telegraph ground markers. The cultivation terrain is green,
## so green/cyan telegraph colours are pushed toward pale high-contrast jade/ice and
## alphas are lifted; other tints get a small brightness lift. Rims stay the primary
## outline; fills are brighter and more opaque so they read over moss.

static func contrast(tint: Color) -> Color:
	var high := tint
	if tint.g > tint.r * 1.10 and tint.g > tint.b * 0.85:
		high = tint.lerp(Color(0.96, 1.0, 0.82), 0.45)
	elif tint.b > 0.55 and tint.g > 0.55 and tint.r < 0.65:
		high = tint.lerp(Color(0.88, 1.0, 1.0), 0.40)
	else:
		high = tint.lerp(Color(1.0, 0.95, 0.75), 0.18)
	return high.lightened(0.16)

static func ground_material(tint: Color, alpha: float, fill := false) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var color := contrast(tint)
	var a := clampf(alpha * (1.35 if fill else 1.1), 0.0, 1.0)
	mat.albedo_color = Color(color.r, color.g, color.b, a)
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 1.2
	return mat
