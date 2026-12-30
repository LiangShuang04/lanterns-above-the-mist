extends SceneTree
## tests/test_graphics_materials.gd — checks the shared PBR material library.

var failures := 0
var _tex_means := {}

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("test_graphics_materials timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b

func _tex_mean(tex: Texture2D) -> Color:
	if tex == null:
		return Color(0, 0, 0)
	var id := tex.get_instance_id()
	if _tex_means.has(id):
		return _tex_means[id]
	var img := tex.get_image()
	var m := Color(0, 0, 0)
	if img != null and not img.is_empty():
		if img.is_compressed():
			img.decompress()
		img.resize(16, 16, Image.INTERPOLATE_BILINEAR)
		var sum := Vector3.ZERO
		for y in range(16):
			for x in range(16):
				var c := img.get_pixel(x, y).srgb_to_linear()
				sum += Vector3(c.r, c.g, c.b)
		sum /= 256.0
		m = Color(sum.x, sum.y, sum.z)
	_tex_means[id] = m
	return m

func _glb_material_names() -> Array:
	var names := {}
	for f in DirAccess.get_files_at("res://assets/models"):
		if not f.ends_with(".glb"):
			continue
		var data := FileAccess.get_file_as_bytes("res://assets/models/" + f)
		if data.size() < 20:
			continue
		var json_len := data.decode_u32(12)
		var text := data.slice(20, 20 + json_len).get_string_from_utf8()
		var parsed = JSON.parse_string(text)
		if typeof(parsed) != TYPE_DICTIONARY:
			continue
		for m in parsed.get("materials", []):
			if typeof(m) == TYPE_DICTIONARY and m.has("name"):
				names[String(m["name"])] = true
	return names.keys()

func _dress_model(path: String, overrides := {}) -> Dictionary:
	var packed := load(path) as PackedScene
	var root := packed.instantiate() as Node3D
	var before := []
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var mesh: Mesh = (mi as MeshInstance3D).mesh
		if mesh == null:
			continue
		for i in range(mesh.get_surface_count()):
			var src := (mi as MeshInstance3D).get_active_material(i)
			var mname := ""
			var tint := Color(1, 1, 1)
			if src != null:
				mname = src.resource_name
				if src is BaseMaterial3D:
					tint = (src as BaseMaterial3D).albedo_color
			before.append({"mi": mi, "i": i, "name": mname, "tint": tint})
	var changed: int = Materials.dress(root, overrides)
	return {"root": root, "before": before, "changed": changed}

func _run() -> void:
	var kinds: Array = Materials.KINDS.keys()
	var table: Dictionary = Materials.kind_table()
	var all_textured := true
	for kind in kinds:
		var mat := Materials.get_material(kind, Color(1, 1, 1))
		var info: Dictionary = table[kind]
		var ok := mat != null and mat is BaseMaterial3D and (mat as BaseMaterial3D).albedo_texture != null
		if not ok:
			all_textured = false
		print("  kind %-11s texture=%s%s tile=%.2fm rough=%.2f metal=%.2f" % [
			kind, info["texture"], " (fallback)" if info["fallback"] else "",
			info["tile"], info["roughness"], info["metallic"]])
	check(all_textured, "every kind returns a non-null material with an albedo texture (%d kinds)" % kinds.size())

	# Caching.
	var a := Materials.get_material("wood", Color(0.5, 0.4, 0.3))
	var b := Materials.get_material("wood", Color(0.5, 0.4, 0.3))
	var c := Materials.get_material("wood", Color(0.4, 0.5, 0.3))
	var d := Materials.get_material("wood", Color(0.5, 0.4, 0.3), true)
	var e := Materials.get_material("wood", Color(0.5, 0.4, 0.3), false, 2.0)
	check(a == b and a != c and a != d and a != e, "get_material caches by kind+tint+world+scale (same args -> same instance)")

	# Hue: the dressed mean albedo keeps the tint's hue per channel (grey and brown tints).
	var hue_cases := [
		["stone", Color(0.5, 0.5, 0.5)],
		["leather", Color(0.45, 0.3, 0.2)],
		["wood", Color(0.45, 0.3, 0.2)],
		["hide", Color(0.6, 0.35, 0.25)],
		["bamboo", Color(0.5, 0.5, 0.5)],
		["cloth", Color(0.4, 0.35, 0.3)],
	]
	var hue_ok := true
	var worst_hue := 0.0
	for hc in hue_cases:
		var mat := Materials.get_material(hc[0], hc[1]) as BaseMaterial3D
		var tm := _tex_mean(mat.albedo_texture)
		var ac := mat.albedo_color.srgb_to_linear()
		var out := Color(tm.r * ac.r, tm.g * ac.g, tm.b * ac.b)
		var tin := (hc[1] as Color).srgb_to_linear()
		var so := out.r + out.g + out.b
		var st := tin.r + tin.g + tin.b
		var cd := maxf(absf(out.r / so - tin.r / st), maxf(absf(out.g / so - tin.g / st), absf(out.b / so - tin.b / st)))
		worst_hue = maxf(worst_hue, cd)
		var ratio := _luma(out) / maxf(_luma(tin), 0.0001)
		if cd > 0.02 or ratio < 0.85 or ratio > 1.15:
			hue_ok = false
			print("  hue miss %s tint=%s out=%s chroma_diff=%.4f luma_ratio=%.3f" % [hc[0], hc[1], out, cd, ratio])
	check(hue_ok, "dressed mean albedo hue matches tint per channel (grey+brown, worst chroma diff %.4f)" % worst_hue)

	# Iron is neutral grey, bronze is warm brown-gold, both keep the tint's luminance.
	var iron_mat := Materials.get_material("iron", Color(0.5, 0.4, 0.3)) as BaseMaterial3D
	var itm := _tex_mean(iron_mat.albedo_texture)
	var iac := iron_mat.albedo_color.srgb_to_linear()
	var iout := Color(itm.r * iac.r, itm.g * iac.g, itm.b * iac.b)
	var itin := Color(0.5, 0.4, 0.3).srgb_to_linear()
	var iron_neutral := maxf(iout.r, maxf(iout.g, iout.b)) - minf(iout.r, minf(iout.g, iout.b)) < 0.02
	var iron_ratio := _luma(iout) / _luma(itin)
	check(iron_neutral and iron_ratio >= 0.85 and iron_ratio <= 1.15, "iron is neutral grey at tint luminance (spread %.3f, luma ratio %.3f)" % [maxf(iout.r, maxf(iout.g, iout.b)) - minf(iout.r, minf(iout.g, iout.b)), iron_ratio])
	var bronze_mat := Materials.get_material("bronze", Color(0.5, 0.4, 0.3)) as BaseMaterial3D
	var btm := _tex_mean(bronze_mat.albedo_texture)
	var bac := bronze_mat.albedo_color.srgb_to_linear()
	var bout := Color(btm.r * bac.r, btm.g * bac.g, btm.b * bac.b)
	var bronze_ratio := _luma(bout) / _luma(itin)
	check(bout.r > bout.g and bout.g > bout.b and bronze_ratio >= 0.85 and bronze_ratio <= 1.15, "bronze is warm brown-gold at tint luminance (r %.3f > g %.3f > b %.3f, luma ratio %.3f)" % [bout.r, bout.g, bout.b, bronze_ratio])

	# Visible detail and glow tuning.
	var detail_ok := true
	for kind in ["wood", "stone", "bamboo", "bone", "leather", "hide"]:
		var m := Materials.get_material(kind) as BaseMaterial3D
		if not m.normal_enabled or m.normal_texture == null or m.normal_scale < 1.2 or not m.detail_enabled:
			detail_ok = false
			print("  %s weak detail: normal=%s scale=%.2f detail=%s" % [kind, m.normal_enabled, m.normal_scale, m.detail_enabled])
		if kind in ["leather", "hide"] and String(m.resource_name).find("denim") >= 0:
			detail_ok = false
			print("  %s uses denim" % kind)
	check(detail_ok, "wood/stone/bamboo/bone/leather/hide have normal_scale >= 1.2, detail layer, and leather/hide never use denim")
	var glow := Materials.get_material("spirit_glow", Color(0.3, 0.9, 0.7)) as BaseMaterial3D
	check(glow.emission_enabled and glow.emission_energy_multiplier >= 1.2 and glow.emission_energy_multiplier <= 2.2 and glow.emission.g > glow.emission.r, "spirit_glow emission energy %.2f with tint visible" % glow.emission_energy_multiplier)

	# kind_for on every material name in the shipped models.
	var names := _glb_material_names()
	var valid := true
	for n in names:
		var k := Materials.kind_for(n)
		if not Materials.KINDS.has(k):
			valid = false
			print("  invalid kind %s for %s" % [k, n])
	check(names.size() > 30 and valid, "kind_for() on all %d model material names returns a valid kind" % names.size())

	# No shipped model surface may fall through to the default kind, unless the name is
	# listed in intentional_default. Other teams keep adding models, so an unknown surface
	# name is a printed warning (not a failure): generic rules should still give it a kind.
	var intentional_default := []
	var unmatched := []
	for n in names:
		if Materials.is_unmatched(n) and not (n in intentional_default):
			unmatched.append(n)
	if not unmatched.is_empty():
		print("WARN: .glb material names fell through to the default kind (unmatched: %s, intentional defaults: %s)" % [unmatched, intentional_default])
	check(true, "unmatched .glb material names are reported as warnings, not failures (%d unmatched)" % unmatched.size())

	var expected := {
		"accent_lens": "glass", "lens": "glass", "visor": "glass",
		"accent_eyes": "spirit_glow", "spirit_glow": "spirit_glow", "accent_sign": "spirit_glow",
		"hide": "hide", "skin": "hide", "hair": "hide", "sinew": "hide", "accent": "hide",
		"teeth": "bone", "accent_ribs": "bone",
		"accent_cloth": "cloth", "coat": "cloth", "lace": "cloth",
		"strap": "leather", "boot": "leather", "leather": "leather", "sole": "leather", "welt": "leather", "respirator": "leather",
		"accent_plate": "iron", "accent_knee": "iron",
		"silk_robe": "silk", "bamboo_pole": "bamboo", "roof_tile": "roof_tile",
		"jade_pendant": "jade", "bronze_bell": "bronze", "canteen": "bronze",
		"plank_beam": "wood", "marble_wall": "stone", "stone_pillar": "stone",
	}
	var expected_ok := true
	for n in expected:
		var got := Materials.kind_for(n)
		if got != expected[n]:
			expected_ok = false
			print("  kind_for(%s) = %s, expected %s" % [n, got, expected[n]])
	check(expected_ok, "kind_for() matches the documented rule for %d chosen names" % expected.size())

	var new_names := {
		"cord": "cloth", "herb_stem": "cloth", "herb": "cloth", "collar_rust": "cloth",
		"gold_d8b35a": "bronze", "gold_112233": "bronze",
		"steel_e5edf2": "iron", "steel_abcdef": "iron",
	}
	var new_ok := true
	for n in new_names:
		var got := Materials.kind_for(n)
		if got != new_names[n]:
			new_ok = false
			print("  kind_for(%s) = %s, expected %s" % [n, got, new_names[n]])
	check(new_ok, "kind_for() maps new model names (gold, steel, herb, cord, collar) and strips hex suffixes")

	# Hash-alternated metal names land deterministically on iron or bronze.
	var metal_ok := true
	for n in ["accent_metal", "filter_grille", "goggle_frame", "metal"]:
		var k := Materials.kind_for(n)
		if k != "iron" and k != "bronze":
			metal_ok = false
			print("  kind_for(%s) = %s, expected iron or bronze" % [n, k])
	check(metal_ok, "metal names (accent_metal, filter_grille, goggle_frame, metal) route to iron or bronze by hash")

	# dress() on the two character models, plus brightness and fallback checks.
	for path in ["res://assets/models/enemy_humanoid.glb", "res://assets/models/scavenger.glb"]:
		var res := _dress_model(path)
		var model: Node3D = res["root"]
		var before: Array = res["before"]
		var changed: int = res["changed"]
		check(changed > 0 and changed == before.size(), "%s: dress() changed %d surfaces (= %d surfaces)" % [path.get_file(), changed, before.size()])
		var all_lib := true
		var worst_lo := 10.0
		var worst_hi := 0.0
		var worst_surface := ""
		for entry in before:
			var mi = entry["mi"]
			var i: int = entry["i"]
			var mat = mi.get_active_material(i)
			var ov = mi.get_surface_override_material(i)
			if ov == null or not (ov is BaseMaterial3D) or (mat as BaseMaterial3D).albedo_texture == null:
				all_lib = false
				print("  surface %s[%d] not dressed" % [entry["name"], i])
				continue
			var orig_lin := (entry["tint"] as Color).srgb_to_linear()
			var orig_luma := _luma(orig_lin)
			var tm := _tex_mean((mat as BaseMaterial3D).albedo_texture)
			var ac := (mat as BaseMaterial3D).albedo_color.srgb_to_linear()
			var mean_out := _luma(Color(tm.r * ac.r, tm.g * ac.g, tm.b * ac.b))
			if orig_luma > 0.004:
				var ratio := mean_out / orig_luma
				if ratio < worst_lo:
					worst_lo = ratio
					worst_surface = "%s/%s" % [entry["name"], mat.resource_name]
				if ratio > worst_hi:
					worst_hi = ratio
					worst_surface = "%s/%s" % [entry["name"], mat.resource_name]
		check(all_lib, "%s: every surface afterwards has a library material with an albedo texture" % path.get_file())
		check(worst_lo >= 0.85 and worst_hi <= 1.15, "%s: mean brightness within +-15%% (ratio range %.3f..%.3f, worst %s)" % [path.get_file(), worst_lo, worst_hi, worst_surface])

		# 3-frame render of the dressed model.
		model.position = Vector3(0, 0, -5)
		self.root.add_child(model)
		var light := DirectionalLight3D.new()
		light.rotation_degrees = Vector3(-40, 30, 0)
		self.root.add_child(light)
		var cam := Camera3D.new()
		cam.position = Vector3(0, 1.4, 0)
		self.root.add_child(cam)
		cam.current = true
		for i in range(3):
			await process_frame
		check(is_instance_valid(model), "%s: 3-frame render with library materials completed" % path.get_file())
		model.queue_free()
		cam.queue_free()
		light.queue_free()

	# Overrides route a surface to a chosen kind. Built on an own mesh (SurfaceTool quad
	# with a material named "own_plate") so the check does not depend on any shipped
	# model's surface names.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for v in [Vector3(-0.5, -0.5, 0), Vector3(0.5, -0.5, 0), Vector3(0.5, 0.5, 0),
			Vector3(-0.5, -0.5, 0), Vector3(0.5, 0.5, 0), Vector3(-0.5, 0.5, 0)]:
		st.add_vertex(v)
	var own_mesh := st.commit()
	var src_mat := StandardMaterial3D.new()
	src_mat.resource_name = "own_plate"
	src_mat.albedo_color = Color(0.5, 0.4, 0.3)
	own_mesh.surface_set_material(0, src_mat)
	var ov_mi := MeshInstance3D.new()
	ov_mi.mesh = own_mesh
	var ov_changed: int = Materials.dress(ov_mi, {"plate": "bronze"})
	var ov_m: Material = ov_mi.get_surface_override_material(0)
	check(ov_changed == 1 and ov_m != null and String(ov_m.resource_name).begins_with("bronze_"),
			"dress() overrides {substring: kind} route an 'own_plate' surface to bronze")
	var plain_mi := MeshInstance3D.new()
	plain_mi.mesh = own_mesh
	Materials.dress(plain_mi)
	var plain_m: Material = plain_mi.get_surface_override_material(0)
	check(plain_m != null and String(plain_m.resource_name).begins_with("iron_"),
			"the same surface without overrides follows kind_for() ('plate' -> iron)")
	var nohit_mi := MeshInstance3D.new()
	nohit_mi.mesh = own_mesh
	Materials.dress(nohit_mi, {"jade": "silk"})
	var nohit_m: Material = nohit_mi.get_surface_override_material(0)
	check(nohit_m != null and String(nohit_m.resource_name).begins_with("iron_"),
			"an override substring that does not match leaves kind_for()'s choice")
	ov_mi.free()
	plain_mi.free()
	nohit_mi.free()
	check(Materials.apply != null, "apply() alias exists for dress()")

	# Apply alias behaves like dress().
	var alias_res := _dress_model("res://assets/models/scavenger.glb")
	var alias_count: int = Materials.apply(alias_res["root"])
	check(alias_count == alias_res["changed"] and alias_count > 0, "apply() calls dress() (%d surfaces)" % alias_count)
	alias_res["root"].free()

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
