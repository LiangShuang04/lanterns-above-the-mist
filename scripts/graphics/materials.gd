class_name Materials
extends RefCounted
## Shared PBR material library ("The Rust Flats" / cultivation theme pivot).
##
## Usage (one line after instancing a model):
##   Materials.dress(model_root)
## or pick a single material:
##   Materials.get_material("jade", Color(0.4, 0.8, 0.55))
##
## Every scan albedo is desaturated once (cached grey ImageTexture with mipmaps, luminance
## detail kept) so the result's mean colour matches the tint per channel; the gain is
## normalised in linear space so the mean luminance matches the tint. iron is forced to a
## neutral grey of the tint's luminance, bronze to a warm brown-gold (luminance kept) with
## a slight verdigris detail layer.
##
## Kinds:
##   wood         weathered timber / lacquer, grain stretched along Y (weathered_brown_planks -> concrete_wall_008)
##   bamboo       smooth stalk, fibres stretched along Y (cotton_jersey -> weathered_brown_planks)
##   stone        weathered carved masonry for real walls: a fetched mossy_stone_wall scan
##                tiles at 7 m (scan_tile, ~28-33 cm stones); without a scan the old 0.9 m tile
##                (marble_01, monastery_stone_floor, mossy_rock -> concrete_wall_008)
##   stone_carved matte pale carved granite/limestone for columns, drums and steps: the carved_stone
##                need (CC0 rock_08, 2 m real size) keeps its own warm albedo (raw_albedo)
##                tinted directly (about 0.85, mean albedo 0.35-0.45) instead of being
##                desaturated; flat matte roughness 0.92 (no roughness map) and specular 0.3
##                so the platform rim does not blow out white against the sun;
##                falls back to concrete_wall_008
##   roof_tile    dark glazed temple tiles, clearcoat gloss (monastery_stone_floor -> concrete_wall_008)
##   jade         translucent-looking stone: subsurface scatter, clearcoat, rim, backlight (marble_01 -> concrete_wall_008)
##   bronze       warm brown-gold metal: aged rusty_metal_02 normal/roughness maps, our own
##                desaturated albedo + verdigris detail (no tread plate, no rust colour)
##   iron         dark metal, rust colour lives here alone: raw rusty_metal_02 albedo,
##                mean-matched to the tint (no tread plate)
##   silk         fine woven silk, soft rim sheen (rough_linen -> cotton_jersey)
##   cloth        coarse weaves (denim_fabric -> cotton_jersey)
##   leather      straps, belts, packs: procedural grain if scans missing (brown_leather -> fabric_leather_02 -> procedural)
##   hide         spirit-beast skin, rim + backlight: procedural grain if scans missing (fabric_leather_02 -> brown_leather -> procedural)
##   bone         teeth, claws, bone ornament (marble_01 -> concrete_wall_008)
##   spirit_glow  emissive qi: emission = tint * 1.6 (cotton_jersey)
##   glass        lenses / visors: low roughness, slight emission (cotton_jersey)
##
## Name rules for kind_for() (lower-case substring match, first hit wins; a trailing
## _<hex> suffix such as gold_d8b35a is stripped before matching):
##   eyes                                                      -> spirit_glow (spirit-beast eyes glow; dark ones demote to stone in dress())
##   lens | eye | visor                                         -> glass (plural "eyes" above wins first)
##   glow | light | core | led | sign | qi | spirit | rune | talisman -> spirit_glow (dress uses stone if the colour is not bright)
##   roof | tile | shingle                                     -> roof_tile
##   bamboo | stalk | cane | reed | tube                       -> bamboo
##   jade | gem | jewel | pendant | ring                       -> jade
##   bronze | copper | brass | gold | bell | ornament | medallion | buckle | canteen -> bronze (a canteen is a bronze gourd)
##   steel | plate | armor | armour | knee | shoulder | shield | helmet | gauntlet -> iron
##   rim | vent | bolt | pipe | gun | blade | metal | grille | rivet | chain | goggle -> iron or bronze (alternates by hash of the name)
##   wood | plank | timber | lacquer | beam | door | staff | bow | handle | frame -> wood
##   stone | rock | marble | brick | wall | floor | pillar | column | statue -> stone
##   silk | robe | sash | ribbon | tassel                      -> silk
##   cloth | coat | scarf | wrap | pants | shirt | cape | trousers | canvas | tarp | bedroll | rope | thread | lace | cord | collar | herb -> cloth (herbs are leaf-like cloth)
##   strap | belt | boot | glove | pack | bag | pouch | sheath | saddle | leather | sole | welt | respirator -> leather
##   hide | skin | flesh | scale | fur | beast | hair | sinew  -> hide
##   teeth | claw | bone | horn | rib                          -> bone
##   accent (last resort: a beast's accent skin when nothing above matched) -> hide
##   anything else                                             -> cloth (dress() promotes dark desaturated unknowns to stone)

const TEX_ROOT := "res://assets/polyhaven/textures/%s/%s_%s_1k.%s"
const DETAIL_MUL := 3
const GREY_SIZE := 512

const KINDS: Dictionary = {
	"wood": {
		"slugs": ["weathered_brown_planks", "concrete_wall_008"],
		"tile": 0.55, "stretch": Vector3(2.4, 0.32, 2.4),
		"rough": 0.82, "metal": 0.0, "normal_scale": 1.6,
		"clearcoat": 0.15, "clearcoat_roughness": 0.5,
	},
	"bamboo": {
		"slugs": ["cotton_jersey", "weathered_brown_planks"],
		"tile": 0.5, "stretch": Vector3(1.6, 0.4, 1.6),
		"rough": 0.42, "metal": 0.0, "normal_scale": 1.8,
		"clearcoat": 0.3, "clearcoat_roughness": 0.25, "rim": 0.25,
	},
	"stone": {
		"slugs": ["marble_01", "monastery_stone_floor", "mossy_rock", "concrete_wall_008", "rocky_terrain_02"],
		"tile": 0.9, "scan_tile": 7.0, "rough": 0.9, "metal": 0.0, "normal_scale": 2.3,
	},
	"stone_carved": {
		"slugs": ["carved_stone", "monastery_stone_floor", "concrete_wall_008", "rocky_terrain_02"],
		"tile": 0.9, "scan_tile": 2.0, "rough": 0.92, "metal": 0.0, "normal_scale": 2.0,
		"specular": 0.3, "flat_rough": true,
		"raw_albedo": true,
	},
	"roof_tile": {
		"slugs": ["roof_tile", "monastery_stone_floor", "concrete_wall_008"],
		"tile": 0.6, "rough": 0.32, "metal": 0.12, "normal_scale": 1.5,
		"clearcoat": 0.7, "clearcoat_roughness": 0.22,
	},
	"jade": {
		"slugs": ["marble_01", "concrete_wall_008"],
		"tile": 0.35, "rough": 0.14, "metal": 0.0, "normal_scale": 0.9,
		"clearcoat": 0.85, "clearcoat_roughness": 0.08, "rim": 0.5, "rim_tint": 0.85,
		"backlight": 0.45, "subsurf": 0.7,
	},
	# No tread plate anywhere: metal_plate is a diamond tread scan (bowls/furnaces read as
	# wicker), so the metals use the plain aged rusty_metal_02 scan instead. Bronze takes its
	# normal and roughness maps but keeps our own desaturated albedo (warm, no rust colour)
	# and the verdigris detail; the rust colour belongs to iron alone (rust_albedo).
	"bronze": {
		"slugs": ["rusty_metal_02"],
		"tile": 0.6, "rough": 0.42, "metal": 1.0, "normal_scale": 1.4,
		"warm": Color(1.0, 0.62, 0.28), "verdigris": true,
	},
	"iron": {
		"slugs": ["rusty_metal_02"],
		"tile": 0.5, "rough": 0.52, "metal": 1.0, "normal_scale": 1.4, "neutral": true,
		"rust_albedo": true,
	},
	"silk": {
		"slugs": ["rough_linen", "cotton_jersey", "denim_fabric"],
		"tile": 0.3, "rough": 0.36, "metal": 0.0, "normal_scale": 1.2,
		"rim": 0.35, "rim_tint": 0.7, "clearcoat": 0.12, "clearcoat_roughness": 0.35,
	},
	"cloth": {
		"slugs": ["denim_fabric", "cotton_jersey", "fabric_pattern_07"],
		"tile": 0.28, "rough": 0.95, "metal": 0.0, "normal_scale": 1.5,
	},
	"leather": {
		"slugs": ["brown_leather", "fabric_leather_02"],
		"tile": 0.38, "rough": 0.62, "metal": 0.0, "normal_scale": 1.8,
		"clearcoat": 0.08, "clearcoat_roughness": 0.5, "procedural": true,
	},
	"hide": {
		"slugs": ["fabric_leather_02", "brown_leather"],
		"tile": 0.45, "rough": 0.75, "metal": 0.0, "normal_scale": 1.8,
		"rim": 0.28, "rim_tint": 0.65, "backlight": 0.22, "subsurf": 0.35, "procedural": true,
	},
	"bone": {
		"slugs": ["marble_01", "concrete_wall_008"],
		"tile": 0.32, "rough": 0.55, "metal": 0.0, "normal_scale": 1.5,
		"clearcoat": 0.1, "clearcoat_roughness": 0.4,
	},
	"spirit_glow": {
		"slugs": ["cotton_jersey", "concrete_wall_008"],
		"tile": 0.4, "rough": 0.45, "metal": 0.0, "normal_scale": 0.8,
		"emission": true, "emission_energy": 1.6, "rim": 0.3,
	},
	"glass": {
		"slugs": ["cotton_jersey", "concrete_wall_008"],
		"tile": 0.4, "rough": 0.05, "metal": 0.35, "normal_scale": 0.2,
		"clearcoat": 1.0, "clearcoat_roughness": 0.03, "emission": true,
		"emission_energy": 0.25, "rim": 0.5,
	},
}

const _RULES := [
	["eyes", "spirit_glow"],
	["lens", "glass"], ["eye", "glass"], ["visor", "glass"],
	["emit", "spirit_glow"],
	["glow", "spirit_glow"], ["light", "spirit_glow"], ["core", "spirit_glow"],
	["led", "spirit_glow"], ["sign", "spirit_glow"], ["qi", "spirit_glow"],
	["spirit", "spirit_glow"], ["rune", "spirit_glow"], ["talisman", "spirit_glow"],
	["roof", "roof_tile"], ["tile", "roof_tile"], ["shingle", "roof_tile"], ["glaze", "roof_tile"],
	["bamboo", "bamboo"], ["stalk", "bamboo"], ["cane", "bamboo"], ["reed", "bamboo"], ["tube", "bamboo"],
	["jade", "jade"], ["gem", "jade"], ["jewel", "jade"], ["pendant", "jade"], ["ring", "jade"],
	["bronze", "bronze"], ["copper", "bronze"], ["brass", "bronze"], ["gold", "bronze"], ["bell", "bronze"],
	["ornament", "bronze"], ["medallion", "bronze"], ["buckle", "bronze"], ["canteen", "bronze"],
	["verdigris", "bronze"],
	["iron", "iron"],
	["steel", "iron"], ["plate", "iron"], ["armor", "iron"], ["armour", "iron"], ["knee", "iron"],
	["shoulder", "iron"], ["shield", "iron"], ["helmet", "iron"], ["gauntlet", "iron"],
	["rim", "metal"], ["vent", "metal"], ["bolt", "metal"], ["pipe", "metal"], ["gun", "metal"],
	["blade", "metal"], ["metal", "metal"], ["grille", "metal"], ["rivet", "metal"],
	["chain", "metal"], ["goggle", "metal"],
	["wood", "wood"], ["plank", "wood"], ["timber", "wood"], ["lacquer", "wood"], ["beam", "wood"],
	["door", "wood"], ["staff", "wood"], ["bow", "wood"], ["handle", "wood"], ["frame", "wood"],
	["stone", "stone"], ["rock", "stone"], ["marble", "stone"], ["brick", "stone"], ["wall", "stone"],
	["floor", "stone"], ["pillar", "stone"], ["column", "stone"], ["statue", "stone"],
	["moss", "stone"], ["obsidian", "stone"],
	["silk", "silk"], ["robe", "silk"], ["sash", "silk"], ["ribbon", "silk"], ["tassel", "silk"],
	["cloth", "cloth"], ["coat", "cloth"], ["scarf", "cloth"], ["wrap", "cloth"], ["pants", "cloth"],
	["shirt", "cloth"], ["cape", "cloth"], ["trousers", "cloth"], ["canvas", "cloth"], ["tarp", "cloth"],
	["bedroll", "cloth"], ["rope", "cloth"], ["thread", "cloth"], ["lace", "cloth"],
	["cord", "cloth"], ["collar", "cloth"], ["herb", "cloth"],
	["strap", "leather"], ["belt", "leather"], ["boot", "leather"], ["glove", "leather"],
	["pack", "leather"], ["bag", "leather"], ["pouch", "leather"], ["sheath", "leather"], ["saddle", "leather"],
	["leather", "leather"], ["sole", "leather"], ["welt", "leather"], ["respirator", "leather"],
	["hide", "hide"], ["skin", "hide"], ["flesh", "hide"], ["scale", "hide"], ["fur", "hide"], ["beast", "hide"],
	["hair", "hide"], ["sinew", "hide"],
	["mane", "hide"], ["plume", "hide"], ["hoof", "hide"], ["sac", "hide"], ["leg", "hide"],
	["teeth", "bone"], ["claw", "bone"], ["bone", "bone"], ["horn", "bone"], ["rib", "bone"],
	["accent", "hide"],
]

static var _cache: Dictionary = {}
static var _slug_cache: Dictionary = {}
static var _tex_cache: Dictionary = {}
static var _mean_cache: Dictionary = {}
static var _grey_cache: Dictionary = {}
static var _proc_cache: Dictionary = {}
static var _raw_mean_cache: Dictionary = {}
static var _detail_noise: NoiseTexture2D
static var _verdigris_noise: NoiseTexture2D
static var _fallback_noise: NoiseTexture2D

## Returns a cached material (same args -> same instance). tint multiplies the desaturated
## texture (pass the model's original colour); mean colour and luminance match tint per channel.
## world: true = world-space triplanar (static props), false = object-space (characters, held weapons).
static func get_material(kind: String, tint: Color = Color(1, 1, 1), world: bool = false, scale: float = 1.0) -> Material:
	if not KINDS.has(kind):
		kind = "wood"
	var key := "%s|%.4f,%.4f,%.4f,%.4f|%s|%.4f" % [kind, tint.r, tint.g, tint.b, tint.a, world, scale]
	if _cache.has(key):
		return _cache[key]
	var cfg: Dictionary = KINDS[kind]
	var slug := _pick_slug(kind)
	_prep(slug)
	var scan := ScanLibrary.has_scan(slug)
	var diff := _tex(slug, "diff")
	var nor := _tex(slug, "nor_gl")
	var arm: Texture2D = null
	if not scan:
		arm = _tex(slug, "arm")
	var scan_rough: Texture2D = null
	if scan:
		scan_rough = ScanLibrary.texture(slug, "roughness")

	var tint_lin := tint.srgb_to_linear()
	var target_luma := _luma(tint_lin)
	var tint_eff := tint_lin
	if cfg.has("warm"):
		var w: Color = cfg["warm"]
		tint_eff = Color(tint_lin.r * w.r, tint_lin.g * w.g, tint_lin.b * w.b, tint.a)
		var wl := _luma(tint_eff)
		if wl > 0.0001:
			var k := target_luma / wl
			tint_eff = Color(tint_eff.r * k, tint_eff.g * k, tint_eff.b * k, tint.a)
	elif cfg.get("neutral", false):
		tint_eff = Color(target_luma, target_luma, target_luma, tint.a)
		target_luma = _luma(tint_eff)
	var mean := _mean_cache.get(slug, Color(0.25, 0.25, 0.25)) as Color
	if cfg.get("rust_albedo", false):
		# Iron keeps the scan's own rust colour: the raw (not desaturated) albedo is used and
		# albedo_color only rescales its mean to the tint, so brightness/hue tests still hold.
		var raw := _load_tex(slug, "diff")
		if raw != null:
			diff = raw
			mean = _raw_mean(slug, raw)
	var albedo := Color(_to_srgb(tint_eff.r / maxf(mean.r, 0.001)), _to_srgb(tint_eff.g / maxf(mean.g, 0.001)), _to_srgb(tint_eff.b / maxf(mean.b, 0.001)), 1.0)
	if cfg.get("raw_albedo", false):
		# Carved stone keeps the scan's own warm stone albedo (no desaturation, no mean
		# normalisation): the tint multiplies it directly (about 0.85 -> mean albedo 0.35-0.45).
		var raw_tex: Texture2D = ScanLibrary.texture(slug, "albedo") if scan else null
		if raw_tex == null:
			raw_tex = _load_tex(slug, "diff")
		if raw_tex != null:
			diff = raw_tex
			albedo = Color(tint.r, tint.g, tint.b, 1.0)
			if scan_rough == null:
				var arm_tex := ScanLibrary.texture(slug, "arm")
				if arm_tex != null:
					scan_rough = arm_tex

	if cfg.get("flat_rough", false):
		# Matte stone: do not multiply roughness by a scan map (its mid-grey map pulls the
		# platform rim down to a glossy blow-out against the sun); keep the flat value.
		arm = null
		scan_rough = null

	var mat: BaseMaterial3D
	if arm != null:
		var om := ORMMaterial3D.new()
		om.orm_texture = arm
		om.ao_enabled = true
		om.roughness = float(cfg["rough"])
		om.metallic = float(cfg["metal"])
		mat = om
	else:
		var sm := StandardMaterial3D.new()
		sm.roughness = float(cfg["rough"])
		sm.metallic = float(cfg["metal"])
		if scan_rough != null:
			sm.roughness_texture = scan_rough
			sm.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		mat = sm

	mat.albedo_texture = diff
	mat.albedo_color = albedo
	mat.metallic_specular = float(cfg.get("specular", 0.5))
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = world
	mat.uv1_triplanar_sharpness = 4.0
	# scan_tile: metres per texture tile when a CC0 scan is used instead of the old slug. The
	# mossy_stone_wall scan has ~25 stones across its tile, so 7 m makes stones read ~28-33 cm
	# (at the old 0.9 m they were ~1.5 cm, pebble-dash). Without a scan "tile" stays as before.
	var tile_m := float(cfg["scan_tile"]) if (scan and cfg.has("scan_tile")) else float(cfg["tile"])
	var base := scale / maxf(tile_m, 0.01)
	if cfg.has("stretch"):
		var st: Vector3 = cfg["stretch"]
		mat.uv1_scale = Vector3(base * st.x, base * st.y, base * st.z)
	else:
		mat.uv1_scale = Vector3.ONE * base
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC

	if nor != null:
		mat.normal_enabled = true
		mat.normal_texture = nor
		mat.normal_scale = float(cfg.get("normal_scale", 0.8))

	if cfg.has("rim"):
		mat.rim_enabled = true
		mat.rim = float(cfg["rim"])
		mat.rim_tint = float(cfg.get("rim_tint", 0.5))
	if cfg.has("clearcoat"):
		mat.clearcoat_enabled = true
		mat.clearcoat = float(cfg["clearcoat"])
		mat.clearcoat_roughness = float(cfg.get("clearcoat_roughness", 0.3))
	if cfg.has("backlight"):
		mat.backlight_enabled = true
		var bl := float(cfg["backlight"])
		mat.backlight = Color(_to_srgb(tint_eff.r * bl), _to_srgb(tint_eff.g * bl), _to_srgb(tint_eff.b * bl))
	if cfg.has("subsurf"):
		mat.subsurf_scatter_enabled = true
		mat.subsurf_scatter_strength = float(cfg["subsurf"])
	if cfg.get("emission", false):
		mat.emission_enabled = true
		mat.emission = Color(tint.r, tint.g, tint.b)
		mat.emission_energy_multiplier = float(cfg.get("emission_energy", 1.6))

	if cfg.get("verdigris", false):
		mat.detail_enabled = true
		mat.detail_albedo = _verdigris_texture()
		mat.detail_blend_mode = DETAIL_MUL
		mat.detail_uv_layer = BaseMaterial3D.DETAIL_UV_1
	elif not world:
		mat.detail_enabled = true
		mat.detail_albedo = _detail_texture()
		mat.detail_blend_mode = DETAIL_MUL
		mat.detail_uv_layer = BaseMaterial3D.DETAIL_UV_1

	mat.resource_name = "%s_%s" % [kind, slug]
	_cache[key] = mat
	return mat

## Walks every MeshInstance3D under node and replaces each surface's material (get_active_material)
## with a library material; the kind comes from the material name (or overrides {substring: kind}),
## the tint from the surface's original albedo colour. Uses set_surface_override_material, so the
## original mesh resource is untouched. Returns the number of surfaces changed.
static func dress(node: Node, overrides: Dictionary = {}) -> int:
	var meshes: Array = []
	if node is MeshInstance3D:
		meshes.append(node)
	for m in node.find_children("*", "MeshInstance3D", true, false):
		meshes.append(m)
	var changed := 0
	for mi in meshes:
		var mesh: Mesh = (mi as MeshInstance3D).mesh
		if mesh == null:
			continue
		for i in range(mesh.get_surface_count()):
			var src := (mi as MeshInstance3D).get_active_material(i)
			var src_name := ""
			var tint := Color(1, 1, 1)
			if src != null:
				src_name = src.resource_name
				if src is BaseMaterial3D:
					tint = (src as BaseMaterial3D).albedo_color
			var lname := src_name.to_lower()
			var kind := kind_for(src_name)
			var matched := _has_keyword(lname)
			for key in overrides:
				if String(key).to_lower() in lname:
					kind = String(overrides[key])
					matched = true
					break
			if kind == "spirit_glow" and tint.v < 0.45:
				kind = "stone"
			elif kind == "cloth" and not matched and tint.s < 0.25 and tint.v < 0.3:
				kind = "stone"
			(mi as MeshInstance3D).set_surface_override_material(i, get_material(kind, tint, false, 1.0))
			changed += 1
	return changed

## Alias for dress() (amendment API name).
static func apply(node: Node, overrides: Dictionary = {}) -> int:
	return dress(node, overrides)

## Drops a trailing _<hex> suffix (gold_d8b35a -> gold) so colour-coded export names match.
static func _base_name(material_name: String) -> String:
	var name := material_name.to_lower()
	var cut := name.rfind("_")
	if cut > 0 and name.length() - cut - 1 >= 4:
		var suffix := name.substr(cut + 1)
		var all_hex := true
		for i in suffix.length():
			var c := suffix.unicode_at(i)
			if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 102)):
				all_hex = false
				break
		if all_hex:
			name = name.substr(0, cut)
	return name

## The kind dress() would pick for a material name (lower-case substring match, first hit wins).
static func kind_for(material_name: String) -> String:
	var name := _base_name(material_name)
	for rule in _RULES:
		if name.find(rule[0]) >= 0:
			if rule[1] == "metal":
				return "iron" if _hash(name) % 2 == 0 else "bronze"
			return rule[1]
	return "cloth"

## True when no name rule matches, i.e. kind_for() falls through to its default kind ("cloth").
static func is_unmatched(material_name: String) -> bool:
	return not _has_keyword(_base_name(material_name))

## Table of kind -> {texture, tile, roughness, metallic, fallback} for docs/tests.
static func kind_table() -> Dictionary:
	var out := {}
	for kind in KINDS:
		var cfg: Dictionary = KINDS[kind]
		var slug := _pick_slug(kind)
		out[kind] = {
			"texture": slug,
			"fallback": slug != String(cfg["slugs"][0]),
			"tile": float(cfg["tile"]),
			"roughness": float(cfg["rough"]),
			"metallic": float(cfg["metal"]),
			"specular": float(cfg.get("specular", 0.5)),
		}
	return out

static func _has_keyword(lname: String) -> bool:
	for rule in _RULES:
		if lname.find(rule[0]) >= 0:
			return true
	return false

static func _hash(s: String) -> int:
	var h := 0
	for i in range(s.length()):
		h = (h * 31 + s.unicode_at(i)) & 0x7fffffff
	return h

## The slug a kind resolves to when a downloaded scan is active, else "" (no scan: old look).
static func active_scan(kind: String) -> String:
	if not KINDS.has(kind):
		return ""
	var slug := _pick_slug(kind)
	return slug if slug != "" and ScanLibrary.has_scan(slug) else ""

static func _pick_slug(kind: String) -> String:
	if _slug_cache.has(kind):
		return _slug_cache[kind]
	var cfg: Dictionary = KINDS[kind]
	var slugs: Array = cfg["slugs"]
	var picked := ""
	# A downloaded Megascans scan beats every Poly Haven slug, but only a scan that
	# actually serves a surface albedo (a model need has none and would fall to noise).
	for s in slugs:
		if ScanLibrary.has_scan(String(s)) and ScanLibrary.texture(String(s), "albedo") != null:
			picked = String(s)
			break
	if picked == "":
		for s in slugs:
			if ResourceLoader.exists(TEX_ROOT % [s, s, "diff", "jpg"]):
				picked = s
				break
	if picked == "":
		picked = ("__proc:" + kind) if cfg.get("procedural", false) else "__noise__"
	_slug_cache[kind] = picked
	return picked

static func _prep(slug: String) -> void:
	if _mean_cache.has(slug):
		return
	if slug.begins_with("__proc:"):
		var kind := slug.substr(7)
		var p := _procedural(kind, KINDS.get(kind, {}))
		_proc_cache[kind] = p
		_grey_cache[slug] = p["diff"]
		_mean_cache[slug] = p["mean"]
		_tex_cache[slug + ":nor_gl"] = p["nor"]
		if p["arm"] != null:
			_tex_cache[slug + ":arm"] = p["arm"]
		return
	if slug == "__noise__":
		_grey_cache[slug] = _noise_albedo()
		_mean_cache[slug] = Color(0.26, 0.26, 0.26)
		return
	if ScanLibrary.has_scan(slug):
		var scan_alb := ScanLibrary.texture(slug, "albedo")
		if scan_alb != null:
			var r := _desaturate(scan_alb)
			_grey_cache[slug] = r["tex"]
			_mean_cache[slug] = r["mean"]
			return
	var src := _load_tex(slug, "diff")
	if src == null:
		_grey_cache[slug] = _noise_albedo()
		_mean_cache[slug] = Color(0.26, 0.26, 0.26)
		return
	var r := _desaturate(src)
	_grey_cache[slug] = r["tex"]
	_mean_cache[slug] = r["mean"]

static func _load_tex(slug: String, kind: String) -> Texture2D:
	var key := slug + ":" + kind
	if _tex_cache.has(key):
		return _tex_cache[key]
	var path := TEX_ROOT % [slug, slug, kind, "jpg"]
	var t: Texture2D = null
	if ResourceLoader.exists(path):
		t = load(path) as Texture2D
	_tex_cache[key] = t
	return t

## Mean linear colour of a raw (not desaturated) texture, cached per slug: a kind with
## "rust_albedo" keeps the scan's own hue while albedo_color only rescales this mean to
## the tint, so the dressed mean colour still matches the tint per channel.
static func _raw_mean(slug: String, tex: Texture2D) -> Color:
	if _raw_mean_cache.has(slug):
		return _raw_mean_cache[slug]
	var m := Color(0.25, 0.25, 0.25)
	var img := tex.get_image()
	if img != null and not img.is_empty():
		if img.is_compressed():
			img.decompress()
		if img.get_width() > 32 or img.get_height() > 32:
			img.resize(32, 32, Image.INTERPOLATE_BILINEAR)
		var w := img.get_width()
		var h := img.get_height()
		var sum := Vector3.ZERO
		for y in range(h):
			for x in range(w):
				var c := img.get_pixel(x, y).srgb_to_linear()
				sum += Vector3(c.r, c.g, c.b)
		var n := float(w * h)
		m = Color(sum.x / n, sum.y / n, sum.z / n)
	_raw_mean_cache[slug] = m
	return m

static func _tex(slug: String, kind: String) -> Texture2D:
	if kind == "diff":
		return _grey_cache.get(slug) as Texture2D
	if _tex_cache.has(slug + ":" + kind):
		return _tex_cache[slug + ":" + kind]
	if slug.begins_with("__proc:") or slug == "__noise__":
		return null
	if kind == "nor_gl" and ScanLibrary.has_scan(slug):
		var t := ScanLibrary.texture(slug, "normal")
		if t != null:
			_tex_cache[slug + ":" + kind] = t
			return t
	return _load_tex(slug, kind)

static func _desaturate(src: Texture2D) -> Dictionary:
	var img := src.get_image()
	if img == null or img.is_empty():
		return {"tex": _noise_albedo(), "mean": Color(0.26, 0.26, 0.26)}
	if img.is_compressed():
		img.decompress()
	var w := img.get_width()
	var h := img.get_height()
	if w > GREY_SIZE or h > GREY_SIZE:
		var k := float(GREY_SIZE) / float(maxi(w, h))
		w = maxi(1, int(w * k))
		h = maxi(1, int(h * k))
		img.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var data := PackedByteArray()
	data.resize(w * h * 3)
	var sum := 0.0
	var idx := 0
	for y in range(h):
		for x in range(w):
			var c := img.get_pixel(x, y).srgb_to_linear()
			var l := _luma(c)
			sum += l
			var b := clampi(roundi(_to_srgb(l) * 255.0), 0, 255)
			data[idx] = b
			data[idx + 1] = b
			data[idx + 2] = b
			idx += 3
	var out := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, data)
	out.generate_mipmaps()
	var tex := ImageTexture.create_from_image(out)
	var m := sum / float(w * h)
	return {"tex": tex, "mean": Color(m, m, m)}

static func _procedural(kind: String, cfg: Dictionary) -> Dictionary:
	const SIZE := 256
	var is_hide := kind == "hide"
	var noise := FastNoiseLite.new()
	noise.seed = 7100 if is_hide else 5200
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 1.15 if is_hide else 1.9
	noise.fractal_octaves = 4
	noise.fractal_gain = 0.55
	var heights := PackedFloat32Array()
	heights.resize(SIZE * SIZE)
	var albedo_data := PackedByteArray()
	albedo_data.resize(SIZE * SIZE * 3)
	var torus_r := 0.42
	for y in range(SIZE):
		var v := float(y) / SIZE * TAU
		var cv := cos(v)
		var sv := sin(v)
		for x in range(SIZE):
			var u := float(x) / SIZE * TAU
			# Periodic torus mapping keeps the grain seamless on triplanar surfaces.
			var px := (1.0 + torus_r * cv) * cos(u)
			var py := (1.0 + torus_r * cv) * sin(u)
			var pz := torus_r * sv
			var hval := noise.get_noise_3d(px, py, pz) * 0.5 + 0.5
			hval = clampf(hval, 0.0, 1.0)
			var i := y * SIZE + x
			heights[i] = hval
			var g := 0.4 + 0.42 * hval
			var b := clampi(roundi(g * 255.0), 0, 255)
			albedo_data[i * 3] = b
			albedo_data[i * 3 + 1] = b
			albedo_data[i * 3 + 2] = b
	var albedo_img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGB8, albedo_data)
	albedo_img.generate_mipmaps()
	var mean_l := 0.0
	for i in range(SIZE * SIZE):
		var gs := float(albedo_data[i * 3]) / 255.0
		mean_l += _srgb_to_linear_1(gs)
	var mean := mean_l / float(SIZE * SIZE)

	var normal_data := PackedByteArray()
	normal_data.resize(SIZE * SIZE * 3)
	var strength := 9.0 if is_hide else 7.0
	for y in range(SIZE):
		var yu := (y + SIZE - 1) % SIZE
		var yd := (y + 1) % SIZE
		for x in range(SIZE):
			var xl := (x + SIZE - 1) % SIZE
			var xr := (x + 1) % SIZE
			var dx := heights[y * SIZE + xr] - heights[y * SIZE + xl]
			var dy := heights[yd * SIZE + x] - heights[yu * SIZE + x]
			var n := Vector3(-dx * strength, -dy * strength, 1.0).normalized()
			var i := (y * SIZE + x) * 3
			normal_data[i] = clampi(roundi((n.x * 0.5 + 0.5) * 255.0), 0, 255)
			normal_data[i + 1] = clampi(roundi((n.y * 0.5 + 0.5) * 255.0), 0, 255)
			normal_data[i + 2] = clampi(roundi((n.z * 0.5 + 0.5) * 255.0), 0, 255)
	var normal_img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGB8, normal_data)
	normal_img.generate_mipmaps()

	# Roughness variation in the ORM green channel (AO 1, metal 0).
	var arm_data := PackedByteArray()
	arm_data.resize(SIZE * SIZE * 3)
	for i in range(SIZE * SIZE):
		var hval := heights[i]
		arm_data[i * 3] = 255
		arm_data[i * 3 + 1] = clampi(roundi(clampf(1.0 + (0.5 - hval) * 0.35, 0.6, 1.0) * 255.0), 0, 255)
		arm_data[i * 3 + 2] = 0
	var arm_img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGB8, arm_data)
	arm_img.generate_mipmaps()

	return {
		"diff": ImageTexture.create_from_image(albedo_img),
		"nor": ImageTexture.create_from_image(normal_img),
		"arm": ImageTexture.create_from_image(arm_img),
		"mean": Color(mean, mean, mean),
	}

static func _srgb_to_linear_1(v: float) -> float:
	if v <= 0.04045:
		return v / 12.92
	return pow((v + 0.055) / 1.055, 2.4)

static func _to_srgb(v: float) -> float:
	if v <= 0.0:
		return 0.0
	if v <= 0.0031308:
		return v * 12.92
	return 1.055 * pow(v, 1.0 / 2.4) - 0.055

static func _luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b

static func _detail_texture() -> NoiseTexture2D:
	if _detail_noise == null:
		var g := Gradient.new()
		g.set_color(0, Color(0.78, 0.78, 0.78))
		g.set_color(1, Color(1.0, 1.0, 1.0))
		_detail_noise = _make_noise(256, 0.045, g, 1001)
	return _detail_noise

static func _verdigris_texture() -> NoiseTexture2D:
	if _verdigris_noise == null:
		var g := Gradient.new()
		g.set_color(0, Color(0.62, 0.86, 0.76))
		g.set_color(1, Color(1.0, 1.0, 1.0))
		_verdigris_noise = _make_noise(256, 0.035, g, 2002)
	return _verdigris_noise

static func _noise_albedo() -> NoiseTexture2D:
	if _fallback_noise == null:
		var g := Gradient.new()
		g.set_color(0, Color(0.42, 0.42, 0.42))
		g.set_color(1, Color(0.72, 0.72, 0.72))
		_fallback_noise = _make_noise(256, 0.03, g, 3003)
	return _fallback_noise

static func _make_noise(size: int, freq: float, ramp: Gradient, seed: int) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.seed = seed
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = freq
	n.fractal_octaves = 4
	var t := NoiseTexture2D.new()
	t.width = size
	t.height = size
	t.seamless = true
	t.generate_mipmaps = true
	t.noise = n
	t.color_ramp = ramp
	return t
