extends SceneTree
## tests/test_metal.gd — story 022: no tread plate anywhere in the world. bronze and iron
## (and every other kind) must not resolve to or list metal_plate (diamond tread plate, which
## made bowls/furnaces/fittings read as wicker); the plain aged rusty_metal_02 scan replaces
## it. Bronze takes the scan's normal and roughness maps but keeps our own desaturated warm
## albedo and the verdigris detail layer (no rust colour); the rust colour belongs to iron
## alone (raw rusty albedo, mean-matched to its tint so brightness tests hold).
## godot --headless --path . --script res://tests/test_metal.gd

const RUSTY_DIFF := "res://assets/polyhaven/textures/rusty_metal_02/rusty_metal_02_diff_1k.jpg"

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("Metal test timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

## True when every sampled pixel is neutral (the desaturated albedo carries no rust colour).
func _is_grey(tex: Texture2D) -> bool:
	if tex == null:
		return false
	var img := tex.get_image()
	if img == null or img.is_empty():
		return false
	if img.is_compressed():
		img.decompress()
	img.resize(32, 32, Image.INTERPOLATE_BILINEAR)
	for y in range(32):
		for x in range(32):
			var c := img.get_pixel(x, y)
			if maxf(c.r, maxf(c.g, c.b)) - minf(c.r, minf(c.g, c.b)) > 0.03:
				return false
	return true

func _tex_mean(tex: Texture2D) -> Color:
	if tex == null:
		return Color(0.25, 0.25, 0.25)
	var img := tex.get_image()
	if img == null or img.is_empty():
		return Color(0.25, 0.25, 0.25)
	if img.is_compressed():
		img.decompress()
	img.resize(32, 32, Image.INTERPOLATE_BILINEAR)
	var w := img.get_width()
	var h := img.get_height()
	var sum := Vector3.ZERO
	for y in range(h):
		for x in range(w):
			var c := img.get_pixel(x, y).srgb_to_linear()
			sum += Vector3(c.r, c.g, c.b)
	var n := float(w * h)
	return Color(sum.x / n, sum.y / n, sum.z / n)

func _has_roughness(mat: BaseMaterial3D) -> bool:
	return (mat is ORMMaterial3D and (mat as ORMMaterial3D).orm_texture != null) or mat.roughness_texture != null

func _run() -> void:
	var rusty_on_disk := ResourceLoader.exists(RUSTY_DIFF)
	# ---- no tread plate anywhere: no kind resolves to it and no kind lists it
	var table: Dictionary = Materials.kind_table()
	var any_plate := false
	for kind in Materials.KINDS:
		if String(table[kind]["texture"]) == "metal_plate":
			any_plate = true
		var cfg: Dictionary = Materials.KINDS[kind]
		for s in cfg["slugs"]:
			if String(s) == "metal_plate":
				any_plate = true
	check(not any_plate, "no kind resolves to or lists metal_plate (tread plate is out of the world)")
	if rusty_on_disk:
		check(String(table["bronze"]["texture"]) == "rusty_metal_02", "bronze resolves to the plain aged metal (rusty_metal_02)")
		check(String(table["iron"]["texture"]) == "rusty_metal_02", "iron resolves to the plain aged metal (rusty_metal_02)")
	else:
		print("  (rusty_metal_02 not fetched: slug resolution checks skipped)")

	# ---- bronze: aged maps, our own warm albedo, verdigris, no rust colour
	var bronze := Materials.get_material("bronze", Color(0.5, 0.4, 0.2), true, 1.0) as BaseMaterial3D
	check(bronze != null and bronze.albedo_texture != null, "bronze has an albedo map")
	check(bronze != null and bronze.normal_enabled and bronze.normal_texture != null, "bronze carries the scan normal map")
	check(bronze != null and _has_roughness(bronze), "bronze carries the scan roughness map")
	check(bronze != null and bronze.detail_enabled and bronze.detail_albedo != null, "bronze keeps its verdigris detail layer")
	check(bronze != null and bronze.albedo_color.r > bronze.albedo_color.g and bronze.albedo_color.g > bronze.albedo_color.b,
		"bronze albedo is warm brown-gold (%s)" % str(bronze.albedo_color if bronze != null else "-"))
	if rusty_on_disk:
		check(bronze != null and _is_grey(bronze.albedo_texture), "bronze albedo texture is desaturated (no rust colour on bronze)")

	# ---- iron: rust colour lives here alone, brightness still tied to the tint
	var tint := Color(0.45, 0.45, 0.45)
	var iron := Materials.get_material("iron", tint, true, 1.0) as BaseMaterial3D
	check(iron != null and iron.albedo_texture != null, "iron has an albedo map")
	check(iron != null and iron.normal_enabled and iron.normal_texture != null, "iron carries the scan normal map")
	check(iron != null and _has_roughness(iron), "iron carries the scan roughness map")
	if rusty_on_disk:
		check(iron != null and not _is_grey(iron.albedo_texture), "iron alone keeps the rust colour (raw rusty albedo)")
		var mean := _tex_mean(iron.albedo_texture)
		var ac := iron.albedo_color.srgb_to_linear()
		var out := Color(mean.r * ac.r, mean.g * ac.g, mean.b * ac.b)
		var tin := tint.srgb_to_linear()
		check(absf(out.r - tin.r) < 0.02 and absf(out.g - tin.g) < 0.02 and absf(out.b - tin.b) < 0.02,
			"iron mean albedo matches its neutral tint (out %.3f,%.3f,%.3f vs %.3f,%.3f,%.3f)" % [out.r, out.g, out.b, tin.r, tin.g, tin.b])

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)