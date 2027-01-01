class_name BeastSkin
extends RefCounted
## Story 020: matte, natural skin for every beast model.
## One shared function (apply(enemy)) walks a beast's model and re-dresses its hide, scale,
## fur, bone and stone slots with one shared procedural shader (beast_skin.gdshader):
## high roughness, low specular, visible wrinkle/pore or plate normals, mottled albedo with
## a darker back and paler belly, and per-plate value/worn edges on scales.
## Emissive slots (emit_*, eyes, lenses, glow), translucent slots and everything under the
## weak_point part are left untouched. ShaderMaterials are cached, so there is no per-frame cost.

static var enabled := true
static var _cache: Dictionary = {}
static var _shader: Shader = preload("res://scripts/enemies/beast_skin.gdshader")

const SLOT_IDS := {"hide": 0, "fur": 1, "scale": 2, "stone": 3, "bone": 4}
const SLOT_SETTINGS := {
	"hide": {"detail": 6.5, "bump": 2.0, "rough": 0.82, "spec": 0.08, "back": 0.96, "belly": 1.52, "belly_mix": 0.55, "moss": 0.0},
	"fur": {"detail": 9.0, "bump": 1.4, "rough": 0.86, "spec": 0.10, "back": 0.80, "belly": 1.25, "belly_mix": 0.2, "moss": 0.0},
	"scale": {"detail": 8.5, "bump": 1.5, "rough": 0.86, "spec": 0.12, "back": 0.98, "belly": 1.10, "belly_mix": 0.08, "moss": 0.0},
	"stone": {"detail": 6.5, "bump": 1.0, "rough": 0.90, "spec": 0.12, "back": 0.86, "belly": 1.15, "belly_mix": 0.1, "moss": 0.0},
	"bone": {"detail": 8.5, "bump": 0.8, "rough": 0.82, "spec": 0.14, "back": 0.96, "belly": 1.10, "belly_mix": 0.08, "moss": 0.0},
}
const BELLY_COLOR := Color(0.78, 0.66, 0.50)
const EYE_COLOR := Color(0.035, 0.030, 0.026)
const EYE_GLINT := Color(0.32, 0.85, 0.58)
const DARK_COLOR := Color(0.045, 0.038, 0.032)

const SKIP_WORDS := ["emit", "lens", "glow", "spirit", "core", "light", "rune", "veil", "silk", "petal", "glass"]
const SCALE_WORDS := ["scale", "glaze", "shell", "carapace"]
const FUR_WORDS := ["fur", "mane", "plume", "hair", "feather", "ruff", "frill", "bristle"]
const STONE_WORDS := ["stone", "obsidian", "rock", "basalt", "slab"]
const BONE_WORDS := ["bone", "teeth", "tooth", "claw", "horn", "hoof", "tusk"]
const HIDE_WORDS := ["hide", "skin", "flesh", "accent", "sinew", "scar", "growth", "rib", "collar", "sac", "leg", "paw", "tail", "ear", "pelt", "body", "maw"]

## Applies the beast skin to every eligible surface under enemy.model. Returns the number
## of surfaces re-dressed (0 for non-beasts or when disabled).
static func apply(enemy: WastelandEnemy) -> int:
	if not enabled or enemy == null or not is_instance_valid(enemy):
		return 0
	if enemy.faction != "beast" or enemy.model == null:
		return 0
	var body: Dictionary = enemy.data.get("body", {}) if enemy.data.get("body") is Dictionary else {}
	if str(body.get("build", "")) != "pangolin":
		return 0
	var weak := enemy.model.find_child("weak_point", true, false) as Node3D
	var changed := 0
	for node in enemy.model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance == null or mesh_instance.mesh == null:
			continue
		if weak != null and (mesh_instance == weak or weak.is_ancestor_of(mesh_instance)):
			continue
		changed += apply_mesh(mesh_instance, enemy.data)
	return changed

static func apply_mesh(mesh_instance: MeshInstance3D, data: Dictionary) -> int:
	if mesh_instance == null or mesh_instance.mesh == null:
		return 0
	var mesh := mesh_instance.mesh
	var changed := 0
	var body: Dictionary = data.get("body", {}) if data.get("body") is Dictionary else {}
	for index in mesh.get_surface_count():
		var source := mesh.surface_get_material(index) as StandardMaterial3D
		if source == null:
			continue
		var slot := slot_for(source)
		if slot.is_empty():
			continue
		var tint := source.albedo_color
		var accent_slot := "accent" in source.resource_name.to_lower()
		if accent_slot and body.has("accent") and slot != "eye" and slot != "dark":
			tint = tint.lerp(Color(str(body.get("accent"))), 0.10)
		tint = _vary_tint(tint, slot, source.resource_name, data)
		var seed := _seed_for(slot, source.resource_name, data)
		mesh_instance.set_surface_override_material(index, material_for(slot, tint, seed))
		changed += 1
	return changed

## Which skin family a source material slot belongs to, or "" to leave it untouched.
static func slot_for(source: StandardMaterial3D) -> String:
	if source == null:
		return ""
	var material_name := source.resource_name.to_lower()
	if source.emission_enabled and source.emission_energy_multiplier > 0.0:
		return ""
	if "nostril" in material_name:
		return "dark"
	if "eye" in material_name and not "eyes" in material_name:
		return "eye"
	if _has_any(material_name, SKIP_WORDS):
		return ""
	if source.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or source.albedo_color.a < 0.98:
		return ""
	if source.metallic > 0.5:
		return ""
	if _has_any(material_name, SCALE_WORDS):
		return "scale"
	if _has_any(material_name, FUR_WORDS):
		return "fur"
	if _has_any(material_name, STONE_WORDS):
		return "stone"
	if _has_any(material_name, BONE_WORDS):
		return "bone"
	if _has_any(material_name, HIDE_WORDS):
		return "hide"
	var kind := Materials.kind_for(material_name)
	if kind in ["hide", "leather", "cloth"]:
		return "hide"
	if kind == "stone":
		return "stone"
	if kind == "bone":
		return "bone"
	if kind == "roof_tile":
		return "scale"
	return ""

static func material_for(slot: String, tint: Color, seed := 0.0) -> Material:
	if slot == "eye":
		return eye_material()
	if slot == "dark":
		var dark_key := "dark|%.4f,%.4f,%.4f" % [tint.r, tint.g, tint.b]
		if _cache.has(dark_key):
			return _cache[dark_key] as Material
		var dark := StandardMaterial3D.new()
		dark.resource_name = "beastskin_dark"
		dark.albedo_color = DARK_COLOR
		dark.roughness = 0.62
		dark.metallic = 0.0
		dark.metallic_specular = 0.2
		dark.set_meta("beast_skin_slot", "dark")
		_cache[dark_key] = dark
		return dark
	var key := "%s|%.4f,%.4f,%.4f|%.2f" % [slot, tint.r, tint.g, tint.b, seed]
	if _cache.has(key):
		return _cache[key] as Material
	var settings: Dictionary = SLOT_SETTINGS.get(slot, SLOT_SETTINGS["hide"])
	var mat := ShaderMaterial.new()
	mat.shader = _shader
	mat.resource_name = "beastskin_%s" % slot
	mat.set_shader_parameter("tint_color", tint)
	mat.set_shader_parameter("slot_kind", int(SLOT_IDS.get(slot, 0)))
	mat.set_shader_parameter("detail_scale", float(settings["detail"]))
	mat.set_shader_parameter("bump_strength", float(settings["bump"]))
	mat.set_shader_parameter("roughness_base", float(settings["rough"]))
	mat.set_shader_parameter("specular_amount", float(settings["spec"]))
	mat.set_shader_parameter("seed", seed)
	mat.set_shader_parameter("back_darken", float(settings["back"]))
	mat.set_shader_parameter("belly_pale", float(settings["belly"]))
	mat.set_shader_parameter("belly_mix", float(settings["belly_mix"]))
	mat.set_shader_parameter("belly_color", BELLY_COLOR)
	mat.set_shader_parameter("moss_color", Color(0.24, 0.21, 0.17))
	mat.set_shader_parameter("moss_amount", float(settings.get("moss", 0.0)))
	mat.set_meta("beast_skin_slot", slot)
	_cache[key] = mat
	return mat

## Per-enemy dark wet eye material: kept out of the cache so only the charging beast glints.
static func eye_material() -> StandardMaterial3D:
	var eye := StandardMaterial3D.new()
	eye.resource_name = "beastskin_eye"
	eye.albedo_color = EYE_COLOR
	eye.roughness = 0.07
	eye.metallic = 0.0
	eye.metallic_specular = 0.7
	eye.clearcoat_enabled = true
	eye.clearcoat = 0.65
	eye.clearcoat_roughness = 0.04
	eye.emission_enabled = false
	eye.emission = EYE_GLINT
	eye.emission_energy_multiplier = 0.0
	eye.set_meta("beast_skin_slot", "eye")
	return eye

static func reset_cache() -> void:
	_cache.clear()

static func _seed_for(slot: String, material_name: String, data: Dictionary) -> float:
	var h: int = absi(hash("%s|%s|%s" % [slot, material_name, str(data.get("id", ""))]))
	return float(h % 997) / 100.0

static func _vary_tint(tint: Color, slot: String, material_name: String, data: Dictionary) -> Color:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%s|%s|%s" % [slot, material_name, str(data.get("id", ""))])
	var hue := fposmod(tint.h + rng.randf_range(-0.012, 0.012), 1.0)
	var saturation := clampf(tint.s * rng.randf_range(0.94, 1.06), 0.0, 1.0)
	var value := clampf(tint.v * rng.randf_range(0.94, 1.06), 0.02, 1.0)
	return Color.from_hsv(hue, saturation, value, 1.0)

static func _has_any(material_name: String, words: Array) -> bool:
	for word in words:
		if material_name.find(String(word)) >= 0:
			return true
	return false
