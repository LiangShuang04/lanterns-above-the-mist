extends RefCounted
## Robe dye sets for the cultivator: robe (coat / coat_lapel / coat_trim), sash
## ("scarf" material) and inner collar ("collar_rust"). Applied by material name
## through surface override materials: each dyed surface is a duplicate of the
## Materials.dress() override with a re-balanced albedo, so fabric normal maps,
## roughness and weave detail stay intact. Persisted in user://style.cfg.

const ORDER: Array[String] = ["indigo", "moon", "pine", "plum", "cinnabar", "mist"]
const SETS := {
	"indigo": {"name": "Indigo Dusk", "robe": Color(0.085, 0.115, 0.22), "sash": Color(0.60, 0.13, 0.09), "collar": Color(0.42, 0.22, 0.14)},
	"moon": {"name": "Moonlit Lotus", "robe": Color(0.78, 0.80, 0.83), "sash": Color(0.52, 0.16, 0.22), "collar": Color(0.78, 0.72, 0.60)},
	"pine": {"name": "Pine Shadow", "robe": Color(0.09, 0.20, 0.15), "sash": Color(0.76, 0.62, 0.26), "collar": Color(0.24, 0.17, 0.11)},
	"plum": {"name": "Plum Dusk", "robe": Color(0.26, 0.09, 0.24), "sash": Color(0.82, 0.52, 0.24), "collar": Color(0.62, 0.52, 0.62)},
	"cinnabar": {"name": "Cinnabar Flame", "robe": Color(0.48, 0.07, 0.05), "sash": Color(0.88, 0.72, 0.36), "collar": Color(0.22, 0.13, 0.09)},
	"mist": {"name": "Mist Jade", "robe": Color(0.30, 0.36, 0.37), "sash": Color(0.16, 0.45, 0.42), "collar": Color(0.62, 0.60, 0.54)},
}
static var config_path := "user://style.cfg"

static func ids() -> Array:
	return ORDER.duplicate()

static func has_id(id: String) -> bool:
	return SETS.has(id)

static func first_id() -> String:
	return ORDER[0]

static func display_name(id: String) -> String:
	return str((SETS.get(id, {}) as Dictionary).get("name", id))

static func colors(id: String) -> Dictionary:
	return (SETS.get(id, {}) as Dictionary).duplicate(true)

static func next_id(id: String) -> String:
	var i := ORDER.find(id)
	return ORDER[(i + 1) % ORDER.size()]

## Which dye slot a material name fills ("" when the material is not part of the robe).
static func role_for_material(mat_name: String) -> String:
	var n := mat_name.to_lower()
	if n.begins_with("coat"):
		return "robe"
	if n == "scarf":
		return "sash"
	if n.begins_with("collar"):
		return "collar"
	return ""

static func load_id(path := "") -> String:
	var p := config_path if path == "" else path
	if p == "" or not FileAccess.file_exists(p):
		return first_id()
	var cfg := ConfigFile.new()
	if cfg.load(p) != OK:
		return first_id()
	var id := str(cfg.get_value("style", "robe", first_id()))
	return id if has_id(id) else first_id()

static func save_id(id: String, path := "") -> bool:
	if not has_id(id):
		return false
	var p := config_path if path == "" else path
	if p == "":
		return false
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(p):
		cfg.load(p)
	cfg.set_value("style", "robe", id)
	return cfg.save(p) == OK

## Dyed surface count. base_cache keeps the undyed dressed material per surface
## (keyed by instance + surface) so repeated dyes never compound.
static func apply(root: Node, base_cache: Dictionary, id: String) -> int:
	if root == null or not SETS.has(id):
		return 0
	var dye: Dictionary = SETS[id]
	var meshes: Array = []
	if root is MeshInstance3D:
		meshes.append(root)
	for m in root.find_children("*", "MeshInstance3D", true, false):
		meshes.append(m)
	var changed := 0
	for node in meshes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src == null:
				continue
			var role := role_for_material(src.resource_name)
			if role == "" or not dye.has(role):
				continue
			var key := "%d:%d" % [mi.get_instance_id(), i]
			if not base_cache.has(key):
				var current := mi.get_active_material(i) as BaseMaterial3D
				if current == null:
					continue
				base_cache[key] = current
			var base := base_cache[key] as BaseMaterial3D
			if base == null:
				continue
			var orig := Color(1, 1, 1)
			if src is BaseMaterial3D:
				orig = (src as BaseMaterial3D).albedo_color
			var dyed := base.duplicate() as BaseMaterial3D
			if dyed == null:
				continue
			dyed.albedo_color = recolour(base.albedo_color, orig, dye[role])
			mi.set_surface_override_material(i, dyed)
			changed += 1
	return changed

## Materials.get_material() normalises the desaturated scan so its mean matches the
## original surface tint. Scale that albedo by target/original in linear space.
static func recolour(base_albedo: Color, orig_tint: Color, target: Color) -> Color:
	var base_lin := base_albedo.srgb_to_linear()
	var orig_lin := orig_tint.srgb_to_linear()
	var target_lin := target.srgb_to_linear()
	var out := Color(
		base_lin.r * target_lin.r / maxf(orig_lin.r, 0.0005),
		base_lin.g * target_lin.g / maxf(orig_lin.g, 0.0005),
		base_lin.b * target_lin.b / maxf(orig_lin.b, 0.0005),
		base_albedo.a)
	return out.linear_to_srgb()
