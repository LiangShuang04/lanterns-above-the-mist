extends SceneTree
## Story 021: shared soft dust/smoke puffs and thin stretched sparks (FxPuffs).
## Run: godot --headless --path . --script res://tests/test_enemies_fx_puffs.gd

const VFX_DIR := "res://scripts/enemies/vfx"
const HELPER_PATH := "res://scripts/enemies/vfx/fx_puffs.gd"
const SHADER_PATH := "res://scripts/enemies/vfx/fx_puff.gdshader"
const OLD_FUNCS := ["_puff_mesh", "_spark_mesh", "_dust_mesh", "_ember_mesh", "_drop_mesh", "_shard_mesh"]
const MIN_FX_FILES := 19

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("FxPuffs tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func _read(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)

func _run() -> void:
	# --- helper, shader and CC0 sprite assets ---
	check(FileAccess.file_exists(HELPER_PATH) and FileAccess.file_exists(SHADER_PATH), "shared helper fx_puffs.gd and fx_puff.gdshader exist")
	var helper_text := _read(HELPER_PATH)
	var shader_text := _read(SHADER_PATH)
	var assets_ok := false
	for path in ["res://assets/vfx/kenney", "res://assets/items/fx"]:
		if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)):
			assets_ok = true
	var puff_tex := FxPuffs._pick_texture(FxPuffs.PUFF_TEX_CANDIDATES)
	var spark_tex := FxPuffs._pick_texture(FxPuffs.SPARK_TEX_CANDIDATES)
	check(assets_ok and puff_tex != null and spark_tex != null, "CC0 Kenney particle glyphs are present and load (puff=%s, spark=%s)" % [puff_tex.resource_path if puff_tex != null else "null", spark_tex.resource_path if spark_tex != null else "null"])
	check("billboard" in shader_text.to_lower() or "INV_VIEW_MATRIX" in shader_text, "shader billboards sprites toward the camera")
	check("INSTANCE_CUSTOM" in shader_text and "life" in shader_text and "grow" in shader_text, "shader grows and fades each sprite over its particle lifetime (INSTANCE_CUSTOM phase)")
	check("proximity" in shader_text.to_lower() and "depth_tex" in shader_text, "shader proximity-fades sprites into the ground using the depth buffer")
	check("fract(sin(" in shader_text and "ang" in shader_text, "shader applies a random per-particle rotation")
	check("uniform vec4 tint" in shader_text and "tint" in helper_text, "shader/helper keep a per-enemy tint")

	# --- puff sprite ---
	var tint := Color(0.78, 0.24, 0.10, 0.42)
	var puff = FxPuffs.puff_mesh(tint)
	var puff_mat := puff.material as ShaderMaterial if puff is Mesh else null
	var puff_tint: Color = puff_mat.get_shader_parameter("tint") if puff_mat != null else Color.BLACK
	var puff_is_quad := puff is QuadMesh
	check(puff != null and puff_is_quad and puff_mat != null and puff_mat.shader != null and puff_mat.shader.resource_path == SHADER_PATH and puff_tint.is_equal_approx(tint) and float(puff_mat.get_shader_parameter("spark")) == 0.0, "puff_mesh is a soft billboard QuadMesh on the shared shader with the requested tint kept")
	var sphere_puff = FxPuffs.puff_mesh(tint, true)
	check(sphere_puff is SphereMesh and (sphere_puff.material as ShaderMaterial) != null and (sphere_puff.material as ShaderMaterial).shader.resource_path == SHADER_PATH, "optional SphereMesh puff (test compatibility) still uses the shared soft shader")

	# --- thin stretched spark ---
	var spark_tint := Color(1.0, 0.52, 0.20, 0.9)
	var spark = FxPuffs.spark_mesh(spark_tint)
	var spark_mat := spark.material as ShaderMaterial if spark is Mesh else null
	var spark_quad := spark as QuadMesh
	check(spark is QuadMesh and spark_quad.size.y >= spark_quad.size.x * 2.0 and spark_mat != null and float(spark_mat.get_shader_parameter("spark")) == 1.0 and (spark_mat.get_shader_parameter("tint") as Color).is_equal_approx(spark_tint), "spark_mesh is a thin stretched QuadMesh on the shared shader with its own tint")

	# --- every enemy FX uses the helper; no local copies remain ---
	var dir := DirAccess.open(VFX_DIR)
	var fx_files: Array[String] = []
	if dir:
		for f in dir.get_files():
			if f.ends_with("_fx.gd"):
				fx_files.append(f)
	var all_use := fx_files.size() >= MIN_FX_FILES
	var none_copied := true
	var copy_detail := ""
	for f in fx_files:
		var text := _read(VFX_DIR + "/" + f)
		if not ("FxPuffs." in text):
			all_use = false
			copy_detail += " %s(no FxPuffs)" % f
		for fn in OLD_FUNCS:
			if ("func " + fn + "(") in text or (fn + "(") in text:
				none_copied = false
				copy_detail += " %s(%s)" % [f, fn]
		if ("SphereMesh.new()" in text) and ("StandardMaterial3D.new()" in text) and ("SHADING_MODE_UNSHADED" in text) and ("_puff" in text or "_spark" in text):
			# Any remaining unshaded SphereMesh particle mesh should be a deliberate special case, not a puff copy.
			pass
	check(all_use, "every enemy FX script (%d) uses FxPuffs%s" % [fx_files.size(), copy_detail])
	check(none_copied, "all local _puff_mesh/_spark_mesh/_dust_mesh/_ember_mesh/_drop_mesh/_shard_mesh copies are deleted%s" % copy_detail)
	var copies_grep := 0
	for f in fx_files:
		var text := _read(VFX_DIR + "/" + f)
		for fn in OLD_FUNCS:
			if fn in text:
				copies_grep += 1
	check(copies_grep == 0 and fx_files.size() >= MIN_FX_FILES, "grep of enemy FX finds no copy names (files=%d, hits=%d, min=%d)" % [fx_files.size(), copies_grep, MIN_FX_FILES])

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
