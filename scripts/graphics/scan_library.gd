class_name ScanLibrary
extends RefCounted
## Megascans scan library: what the game needs (data/scan_library.json, committed) versus
## what has actually been downloaded into assets/megascans (manifest.json, written at runtime
## by tools/import_megascans.py; assets/megascans is gitignored, no scan file is ever committed).
##
## Every call falls back silently when a scan is missing, half-listed or broken: with no
## manifest every hook returns exactly what the code used before (Poly Haven textures and
## procedural materials). At most one push_warning is issued per session.
##
## Interface (see docs/megascans/INTERFACE.md):
##   has_scan(need_or_slug) -> bool
##   texture(need_or_slug, kind) -> Texture2D or null   (albedo|normal|roughness|ao|opacity|alb_h|nrm_r)
##   size_m(need_or_slug) -> float
##   model_path(need_or_slug, lod := 0) -> String        ("" when there is no scan)
##   material(need_or_slug, fallback := null) -> Material (scan, else Poly Haven for the slug, else fallback/plain)
##   triplanar_material(need_or_slug, tint, tile_m) -> BaseMaterial3D or null (procedural meshes)
##   multimesh(need_or_slug, transforms, visibility_end := 0.0) -> Node3D or null
## Plus two helpers the world scripts hook into:
##   meshes(need_or_slug, lod := 0) -> Array of {mesh, local, material}
##   set_root(dir)  — points the manifest at another directory (tests).

const NEEDS_PATH := "res://data/scan_library.json"
const DEFAULT_ROOT := "res://assets/megascans"
const CC0_DEFAULT_ROOT := "res://assets/polyhaven"
const DEFAULT_SIZE := 2.0
const TEX_CACHE_LIMIT := 64
const DRY_ROUGHNESS := 0.85
const ROCK_WORDS := ["rock", "cliff", "stone", "boulder"]
const CC0_MODEL_PATHS := ["models/%s/%s_lite.gltf", "models/%s/%s_1k.gltf"]
const _ALIASES := {"alb_h": "albedo", "nrm_r": "normal", "albedo": "alb_h", "normal": "nrm_r"}
const _CC0_TEX_NAMES := {
	"alb_h": ["alb_h.png"],
	"nrm_r": ["nrm_r.png"],
	"albedo": ["diff_1k.jpg", "diff_1k.png", "alb_h.png"],
	"normal": ["nor_gl_1k.jpg", "nor_gl_1k.png", "nrm_r.png"],
	"arm": ["arm_1k.jpg", "arm_1k.png"],
	"roughness": [],
	"ao": [],
	"opacity": [],
}

static var root := DEFAULT_ROOT
static var cc0_root := CC0_DEFAULT_ROOT
static var _loaded := false
static var _needs: Dictionary = {}
static var _manifest: Dictionary = {}
static var _warned := false
static var _tex_cache: Dictionary = {}
static var _tex_order: Array[String] = []
static var _meshes_cache: Dictionary = {}
static var _merged_cache: Dictionary = {}
static var _mat_cache: Dictionary = {}
static var _cc0_cache: Dictionary = {}
static var _dry_cache: Dictionary = {}

static func _reset_caches() -> void:
	_loaded = false
	_manifest = {}
	_tex_cache = {}
	_tex_order = []
	_meshes_cache = {}
	_merged_cache = {}
	_mat_cache = {}
	_cc0_cache = {}
	_dry_cache = {}

## Points the manifest at another directory (tests). The needs table stays the repo's one.
static func set_root(dir: String) -> void:
	root = dir
	_reset_caches()

## Points the Poly Haven CC0 fallback root at another directory (tests).
static func set_cc0_root(dir: String) -> void:
	cc0_root = dir
	_reset_caches()

static func _warn_once(message: String) -> void:
	if not _warned:
		_warned = true
		push_warning("ScanLibrary: " + message)

static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	if FileAccess.file_exists(NEEDS_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(NEEDS_PATH))
		if typeof(parsed) == TYPE_DICTIONARY:
			var nd: Variant = (parsed as Dictionary).get("needs", {})
			if typeof(nd) == TYPE_DICTIONARY:
				_needs = nd
		else:
			_warn_once("data/scan_library.json is not a dictionary; needs ignored")
	var mpath := root.path_join("manifest.json")
	if FileAccess.file_exists(mpath):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(mpath))
		if typeof(parsed) == TYPE_DICTIONARY:
			_manifest = parsed
		else:
			_manifest = {}
			_warn_once("%s is not a dictionary; scan library disabled" % mpath)

## True when a manifest-relative path stays inside the root (no absolute paths, drive
## letters, backslashes or ".." segments).
static func _safe_rel(rel: String) -> bool:
	if rel == "" or rel.begins_with("/") or rel.contains("\\") or rel.contains(":"):
		return false
	for part in rel.split("/"):
		if part == "..":
			return false
	return true

## The need id a key refers to: the key itself when it is a need id, else the need whose
## "replaces" is the key (a Poly Haven slug). "" when neither.
static func _need_id(key: String) -> String:
	if _needs.has(key) or _manifest.has(key):
		return key
	for id in _needs:
		var nd: Variant = _needs[id]
		if typeof(nd) == TYPE_DICTIONARY and String((nd as Dictionary).get("replaces", "")) == key:
			return String(id)
	return ""

## The manifest entry for a need id or a replaced slug; {} when the need is not downloaded.
static func _entry(key: String) -> Dictionary:
	if _manifest.is_empty():
		return {}
	var id := _need_id(key)
	if id == "":
		return {}
	var e: Variant = _manifest.get(id, {})
	if typeof(e) != TYPE_DICTIONARY:
		return {}
	return e

static func has_scan(need_or_slug: String) -> bool:
	_load()
	if not _entry(need_or_slug).is_empty():
		return true
	return _cc0_slug(need_or_slug) != ""

## The need entry for a key (need id or replaced slug); {} when unknown.
static func _need(key: String) -> Dictionary:
	var id := _need_id(key)
	if id == "" or not _needs.has(id):
		return {}
	var nd: Variant = _needs[id]
	if typeof(nd) == TYPE_DICTIONARY:
		return nd as Dictionary
	return {}

## The need's "cc0" Poly Haven slug when that asset has been fetched, else "".
static func _cc0_slug(key: String) -> String:
	var need := _need(key)
	var slug := String(need.get("cc0", ""))
	if slug == "":
		return ""
	return slug if _cc0_fetched(slug) else ""

static func _cc0_fetched(slug: String) -> bool:
	var ck := cc0_root + "|" + slug
	if _cc0_cache.has(ck):
		return bool(_cc0_cache[ck])
	var ok := _cc0_model_file(slug) != "" or _cc0_tex_file(slug, "albedo") != "" \
		or _cc0_tex_file(slug, "alb_h") != ""
	_cc0_cache[ck] = ok
	return ok

static func _cc0_model_file(slug: String) -> String:
	for pat in CC0_MODEL_PATHS:
		var p := cc0_root.path_join(String(pat) % [slug, slug])
		if FileAccess.file_exists(p) or ResourceLoader.exists(p):
			return p
	return ""

static func _cc0_tex_file(slug: String, kind: String) -> String:
	if not _CC0_TEX_NAMES.has(kind):
		return ""
	var names: Array = _CC0_TEX_NAMES[kind]
	for n in names:
		var rel := "%s_%s" % [slug, String(n)]
		# Poly Haven keeps surface textures in textures/<slug>/ and model textures in
		# models/<slug>/textures/; both are used by triplanar materials (rock_cliff, ...).
		for pattern in ["textures/%s/%s", "models/%s/textures/%s"]:
			var p := cc0_root.path_join(String(pattern) % [slug, rel])
			if FileAccess.file_exists(p) or ResourceLoader.exists(p):
				return p
	return ""

static func _texture_path(need_or_slug: String, kind: String) -> String:
	_load()
	var entry := _entry(need_or_slug)
	if not entry.is_empty():
		var files: Variant = entry.get("files", {})
		if typeof(files) != TYPE_DICTIONARY:
			return ""
		var cands: Array = [kind]
		var alias := String(_ALIASES.get(kind, ""))
		if alias != "":
			cands.append(alias)
		for cand in cands:
			var rel := String((files as Dictionary).get(cand, ""))
			if not _safe_rel(rel):
				continue
			var p := root.path_join(rel)
			if FileAccess.file_exists(p) or ResourceLoader.exists(p):
				return p
		return ""
	var slug := _cc0_slug(need_or_slug)
	if slug == "":
		return ""
	var ck := kind
	if ck == "diff":
		ck = "albedo"
	elif ck == "nor_gl":
		ck = "normal"
	return _cc0_tex_file(slug, ck)

static func texture(need_or_slug: String, kind: String, max_size := 0) -> Texture2D:
	_load()
	var path := _texture_path(need_or_slug, kind)
	if path == "":
		return null
	return _load_texture(path, max_size)

static func _load_texture(path: String, max_size := 0) -> Texture2D:
	var limit := maxi(max_size, 0)
	var ck := path if limit <= 0 else "%s@%d" % [path, limit]
	if _tex_cache.has(ck):
		return _tex_cache[ck]
	var t: Texture2D = null
	if ResourceLoader.exists(path):
		t = ResourceLoader.load(path) as Texture2D
	if t == null and FileAccess.file_exists(path):
		# A half-written (zero-byte) file is rejected here so the image loader stays quiet.
		var f := FileAccess.open(path, FileAccess.READ)
		var whole := f != null and f.get_length() > 0
		f = null
		if whole:
			var img := Image.load_from_file(path)
			if img != null and not img.is_empty():
				t = ImageTexture.create_from_image(img)
	if t != null and limit > 0:
		var img2: Image = t.get_image()
		if img2 != null and not img2.is_empty():
			if img2.is_compressed():
				img2.decompress()
			var w := img2.get_width()
			var h := img2.get_height()
			var longer := maxi(w, h)
			if longer > limit:
				var k := float(limit) / float(longer)
				img2.resize(maxi(1, int(round(float(w) * k))), maxi(1, int(round(float(h) * k))), Image.INTERPOLATE_BILINEAR)
				t = ImageTexture.create_from_image(img2)
	if t == null:
		_warn_once("scan file missing or broken: %s" % path)
	_tex_cache[ck] = t
	_tex_order.append(ck)
	while _tex_order.size() > TEX_CACHE_LIMIT:
		var old: String = _tex_order.pop_front()
		if _tex_cache.has(old):
			_tex_cache.erase(old)
	return t

static func _uncache_texture(key: String) -> void:
	if key == "":
		return
	_tex_cache.erase(key)
	_tex_order.erase(key)

static func _positive_number(v: Variant) -> float:
	if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
		var f := float(v)
		if f > 0.0:
			return f
	return 0.0

static func size_m(need_or_slug: String) -> float:
	_load()
	var entry := _entry(need_or_slug)
	if not entry.is_empty() and entry.has("size_m"):
		var mv := _positive_number(entry.get("size_m", null))
		return mv if mv > 0.0 else DEFAULT_SIZE
	var id := _need_id(need_or_slug)
	if id != "" and _needs.has(id):
		var need: Dictionary = _needs[id]
		if entry.is_empty() and _cc0_slug(need_or_slug) != "":
			var cv := _positive_number(need.get("cc0_size_m", null))
			if cv > 0.0:
				return cv
		if need.has("size_m"):
			var nv := _positive_number(need.get("size_m", null))
			return nv if nv > 0.0 else DEFAULT_SIZE
	return DEFAULT_SIZE

static func model_path(need_or_slug: String, lod := 0) -> String:
	_load()
	var entry := _entry(need_or_slug)
	if not entry.is_empty():
		var files: Variant = entry.get("files", {})
		if typeof(files) != TYPE_DICTIONARY:
			return ""
		var rel := String(files.get("lod%d" % lod, ""))
		if not _safe_rel(rel):
			return ""
		var path := root.path_join(rel)
		if not FileAccess.file_exists(path) and not ResourceLoader.exists(path):
			return ""
		return path
	var slug := _cc0_slug(need_or_slug)
	if slug == "" or lod != 0:
		return ""
	return _cc0_model_file(slug)

## True for rock scans: the key, its need id, the replaced Poly Haven slug or the CC0 slug
## contains one of ROCK_WORDS (rock, cliff, stone, boulder).
static func is_rock(need_or_slug: String) -> bool:
	_load()
	var words: Array[String] = [need_or_slug.to_lower()]
	var id := _need_id(need_or_slug)
	if id != "":
		words.append(id.to_lower())
		var need := _need(id)
		if not need.is_empty():
			words.append(String(need.get("replaces", "")).to_lower())
			words.append(String(need.get("cc0", "")).to_lower())
	for w in words:
		if w == "":
			continue
		for word in ROCK_WORDS:
			if w.contains(word):
				return true
	return false

## A dry copy of a rock material: no roughness or metallic map, roughness 0.85, metallic 0.
## ORM materials become StandardMaterial3D, keeping albedo, normal and AO (ORM red channel).
## Cached per source material; never modifies the source.
static func dry_rock(mat: Material) -> Material:
	if mat == null:
		return null
	var key := mat.get_instance_id()
	if _dry_cache.has(key):
		var cached: Array = _dry_cache[key]
		if is_same(cached[0], mat):
			return cached[1] as Material
	var dry: Material = null
	if mat is StandardMaterial3D:
		var sm: StandardMaterial3D = (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
		sm.roughness_texture = null
		sm.roughness = DRY_ROUGHNESS
		sm.metallic = 0.0
		sm.metallic_texture = null
		dry = sm
	elif mat is ORMMaterial3D:
		dry = _dry_orm(mat as ORMMaterial3D)
	elif mat is BaseMaterial3D:
		var bm: BaseMaterial3D = (mat as BaseMaterial3D).duplicate() as BaseMaterial3D
		bm.roughness = DRY_ROUGHNESS
		bm.metallic = 0.0
		dry = bm
	else:
		dry = mat
	_dry_cache[key] = [mat, dry]
	return dry

static func _dry_orm(src: ORMMaterial3D) -> StandardMaterial3D:
	var dst := StandardMaterial3D.new()
	dst.resource_name = src.resource_name
	dst.albedo_color = src.albedo_color
	dst.albedo_texture = src.albedo_texture
	dst.vertex_color_use_as_albedo = src.vertex_color_use_as_albedo
	dst.cull_mode = src.cull_mode
	dst.transparency = src.transparency
	dst.alpha_scissor_threshold = src.alpha_scissor_threshold
	dst.normal_enabled = src.normal_enabled
	dst.normal_texture = src.normal_texture
	dst.normal_scale = src.normal_scale
	dst.uv1_triplanar = src.uv1_triplanar
	dst.uv1_world_triplanar = src.uv1_world_triplanar
	dst.uv1_triplanar_sharpness = src.uv1_triplanar_sharpness
	dst.uv1_scale = src.uv1_scale
	dst.uv1_offset = src.uv1_offset
	dst.texture_filter = src.texture_filter
	dst.shading_mode = src.shading_mode
	dst.emission_enabled = src.emission_enabled
	dst.emission = src.emission
	dst.emission_energy_multiplier = src.emission_energy_multiplier
	dst.rim_enabled = src.rim_enabled
	dst.rim = src.rim
	dst.rim_tint = src.rim_tint
	dst.clearcoat_enabled = src.clearcoat_enabled
	dst.clearcoat = src.clearcoat
	dst.clearcoat_roughness = src.clearcoat_roughness
	dst.render_priority = src.render_priority
	dst.disable_receive_shadows = src.disable_receive_shadows
	if src.orm_texture != null:
		dst.ao_enabled = true
		dst.ao_texture = src.orm_texture
		dst.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		dst.ao_light_affect = src.ao_light_affect
	else:
		dst.ao_enabled = src.ao_enabled
	dst.roughness_texture = null
	dst.roughness = DRY_ROUGHNESS
	dst.metallic_texture = null
	dst.metallic = 0.0
	return dst

## Scan material (albedo, normal, roughness, ao; an opacity map is folded into the albedo
## alpha), else today's Poly Haven textures for the replaced slug, else the fallback, else a
## plain material. Never null.
static func material(need_or_slug: String, fallback: Material = null) -> Material:
	_load()
	var ck := root + "|" + cc0_root + "|" + need_or_slug
	if _mat_cache.has(ck):
		return _mat_cache[ck]
	var entry := _entry(need_or_slug)
	if not entry.is_empty():
		var alb := texture(need_or_slug, "albedo")
		if alb != null:
			var op := texture(need_or_slug, "opacity")
			if op != null:
				var alb_path := _texture_path(need_or_slug, "albedo")
				var op_path := _texture_path(need_or_slug, "opacity")
				alb = _fold_opacity(alb, op)
				_uncache_texture(alb_path)
				_uncache_texture(op_path)
			var m := StandardMaterial3D.new()
			m.albedo_texture = alb
			if op != null:
				m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			var nor := texture(need_or_slug, "normal")
			if nor != null:
				m.normal_enabled = true
				m.normal_texture = nor
			var rough := texture(need_or_slug, "roughness")
			if rough != null:
				m.roughness_texture = rough
				m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GRAYSCALE
			var ao := texture(need_or_slug, "ao")
			if ao != null:
				m.ao_enabled = true
				m.ao_texture = ao
			m.resource_name = "scan_%s" % need_or_slug
			if is_rock(need_or_slug):
				m = dry_rock(m) as StandardMaterial3D
			_mat_cache[ck] = m
			return m
	var cc0 := _cc0_slug(need_or_slug)
	if cc0 != "":
		var alb_path := _cc0_tex_file(cc0, "albedo")
		if alb_path != "":
			var alb := _load_texture(alb_path)
			if alb != null:
				var nor_path := _cc0_tex_file(cc0, "normal")
				var arm_path := _cc0_tex_file(cc0, "arm")
				var cm: BaseMaterial3D
				if arm_path != "":
					var om := ORMMaterial3D.new()
					om.orm_texture = _load_texture(arm_path)
					cm = om
				else:
					cm = StandardMaterial3D.new()
				cm.albedo_texture = alb
				if nor_path != "":
					var nor := _load_texture(nor_path)
					if nor != null:
						cm.normal_enabled = true
						cm.normal_texture = nor
				cm.resource_name = "cc0_%s" % cc0
				var cm_out: Material = cm
				if is_rock(need_or_slug):
					cm_out = dry_rock(cm)
				_mat_cache[ck] = cm_out
				return cm_out
	var id := _need_id(need_or_slug)
	if id != "" and _needs.has(id):
		var slug := String((_needs[id] as Dictionary).get("replaces", ""))
		var base := "res://assets/polyhaven/textures/%s/%s" % [slug, slug]
		var diff := base + "_diff_1k.jpg"
		if slug != "" and ResourceLoader.exists(diff):
			var nor_path := base + "_nor_gl_1k.jpg"
			var arm_path := base + "_arm_1k.jpg"
			var m: Material
			if ResourceLoader.exists(arm_path):
				var om := ORMMaterial3D.new()
				om.orm_texture = load(arm_path)
				m = om
			else:
				m = StandardMaterial3D.new()
			(m as BaseMaterial3D).albedo_texture = load(diff)
			if ResourceLoader.exists(nor_path):
				(m as BaseMaterial3D).normal_enabled = true
				(m as BaseMaterial3D).normal_texture = load(nor_path)
			m.resource_name = "polyhaven_%s" % slug
			if is_rock(need_or_slug):
				m = dry_rock(m)
			_mat_cache[ck] = m
			return m
	if fallback != null:
		return fallback
	var plain := StandardMaterial3D.new()
	plain.resource_name = "plain_%s" % need_or_slug
	if is_rock(need_or_slug):
		plain = dry_rock(plain) as StandardMaterial3D
	return plain

## World-space triplanar scan material for procedural meshes (peaks, ridges, caps): scan
## albedo + normal (and ORM/roughness when the scan has one), tinted, tiled in metres
## (tile_m; 0 = the need's real size_m, i.e. 1 texture tile = size_m metres). Returns null
## when the need has no downloaded scan, so the caller keeps its old material untouched.
static func triplanar_material(need_or_slug: String, tint := Color(1, 1, 1), tile_m := 0.0) -> BaseMaterial3D:
	_load()
	var m: BaseMaterial3D = null
	var entry := _entry(need_or_slug)
	if not entry.is_empty():
		var alb := texture(need_or_slug, "albedo")
		if alb != null:
			var sm := StandardMaterial3D.new()
			sm.albedo_texture = alb
			var nor := texture(need_or_slug, "normal")
			if nor != null:
				sm.normal_enabled = true
				sm.normal_texture = nor
			var rough := texture(need_or_slug, "roughness")
			if rough != null:
				sm.roughness_texture = rough
				sm.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GRAYSCALE
			var ao := texture(need_or_slug, "ao")
			if ao != null:
				sm.ao_enabled = true
				sm.ao_texture = ao
			m = sm
	if m == null:
		var cc0 := _cc0_slug(need_or_slug)
		if cc0 != "":
			var alb_path := _cc0_tex_file(cc0, "albedo")
			var alb := _load_texture(alb_path) if alb_path != "" else null
			if alb != null:
				var arm_path := _cc0_tex_file(cc0, "arm")
				var nor_path := _cc0_tex_file(cc0, "normal")
				var bm: BaseMaterial3D
				if arm_path != "":
					var om := ORMMaterial3D.new()
					om.orm_texture = _load_texture(arm_path)
					bm = om
				else:
					bm = StandardMaterial3D.new()
				bm.albedo_texture = alb
				if nor_path != "":
					var nor := _load_texture(nor_path)
					if nor != null:
						bm.normal_enabled = true
						bm.normal_texture = nor
				m = bm
	if m == null:
		return null
	if is_rock(need_or_slug):
		var dry := dry_rock(m)
		if dry is BaseMaterial3D:
			m = dry as BaseMaterial3D
	var tile := tile_m if tile_m > 0.0 else size_m(need_or_slug)
	m.albedo_color = tint
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_triplanar_sharpness = 4.0
	m.uv1_scale = Vector3.ONE / maxf(tile, 0.01)
	m.resource_name = "triplanar_%s" % need_or_slug
	return m

## Folds a grayscale opacity map into an albedo's alpha channel (decals).
static func _fold_opacity(alb: Texture2D, op: Texture2D) -> Texture2D:
	var ai := alb.get_image()
	var oi := op.get_image()
	if ai == null or ai.is_empty() or oi == null or oi.is_empty():
		return alb
	if ai.is_compressed():
		ai.decompress()
	if oi.is_compressed():
		oi.decompress()
	var w := ai.get_width()
	var h := ai.get_height()
	if oi.get_size() != ai.get_size():
		oi.resize(w, h, Image.INTERPOLATE_BILINEAR)
	ai.convert(Image.FORMAT_RGBA8)
	oi.convert(Image.FORMAT_RGBA8)
	var ad := ai.get_data()
	var od := oi.get_data()
	if ad.size() < w * h * 4 or od.size() < w * h * 4:
		return alb
	for i in w * h:
		ad[i * 4 + 3] = od[i * 4]
	return ImageTexture.create_from_image(Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, ad))

## The meshes of a scan model with their transform inside the scan and their surface material;
## cached per root+need+lod. Empty when the need has no loadable model. Only Resources (mesh,
## local transform, material) are kept: the instantiated glTF node is freed straight away.
static func meshes(need_or_slug: String, lod := 0) -> Array:
	_load()
	var key := "%s|%s|%s|lod%d" % [root, cc0_root, need_or_slug, lod]
	if _meshes_cache.has(key):
		return _meshes_cache[key]
	var out: Array = []
	var path := model_path(need_or_slug, lod)
	if path != "":
		var node := _load_gltf(path)
		if node != null:
			if node is Node3D:
				for m in (node as Node3D).find_children("*", "MeshInstance3D", true, false):
					var x := Transform3D.IDENTITY
					var n: Node = m
					while n != node:
						x = (n as Node3D).transform * x
						n = n.get_parent()
					var mesh: Mesh = (m as MeshInstance3D).mesh
					if mesh != null and mesh.get_surface_count() > 0:
						var mats: Array = []
						for s in mesh.get_surface_count():
							mats.append((m as MeshInstance3D).get_active_material(s))
						if is_rock(need_or_slug):
							for s in mats.size():
								if mats[s] != null:
									mats[s] = dry_rock(mats[s] as Material)
							var dry_mesh: Mesh = mesh.duplicate() as Mesh
							if dry_mesh != null:
								for s in dry_mesh.get_surface_count():
									if s < mats.size() and mats[s] != null:
										dry_mesh.surface_set_material(s, mats[s] as Material)
								mesh = dry_mesh
						var first: Material = mats[0] as Material if not mats.is_empty() else null
						out.append({"mesh": mesh, "local": x, "material": first, "materials": mats})
			if node is Node:
				(node as Node).free()
	_meshes_cache[key] = out
	return out

## Loads a .gltf/.glb robustly: the imported resource when the editor has it, else
## GLTFDocument from the raw file. The caller owns the returned node and must free it.
static func _load_gltf(path: String) -> Node:
	var node: Node = null
	if ResourceLoader.exists(path):
		var res: Variant = ResourceLoader.load(path)
		if res is PackedScene:
			node = (res as PackedScene).instantiate()
		elif res is Node:
			node = res
	if node == null and FileAccess.file_exists(path):
		# Only hand real glTF to the parser: a JSON file starts with '{', a GLB with the
		# "glTF" magic. Anything else is a broken download and falls back without noise.
		var hf := FileAccess.open(path, FileAccess.READ)
		var magic := hf.get_buffer(4) if hf != null else PackedByteArray()
		hf = null
		if magic.size() == 4 and (magic[0] == 0x7b or magic == PackedByteArray("glTF".to_utf8_buffer())):
			var doc := GLTFDocument.new()
			var state := GLTFState.new()
			if doc.append_from_file(path, state, 0, path.get_base_dir()) == OK:
				node = doc.generate_scene(state)
	if node == null:
		_warn_once("scan model missing or broken: %s" % path)
	return node

## A Node3D holding one MultiMeshInstance3D per LOD ("lod0", "lod1") with every transform in
## it; the scan sits at the origin of each instance (centred, bottom on y=0). When the scan
## has a lod1 and visibility_end > 0, lod0 covers 0..end and lod1 end..2*end; with
## visibility_end <= 0 only lod0 is used, always visible. Null when there is no model.
static func multimesh(need_or_slug: String, transforms: Array[Transform3D], visibility_end := 0.0) -> Node3D:
	_load()
	if transforms.is_empty():
		return null
	var lods: Array = []
	var lod0 := meshes(need_or_slug, 0)
	if lod0.is_empty():
		return null
	lods.append(lod0)
	# A second LOD only makes sense with a visibility range; without one lod0 stays alone.
	if visibility_end > 0.0:
		var lod1 := meshes(need_or_slug, 1)
		if not lod1.is_empty():
			lods.append(lod1)
	var container := Node3D.new()
	container.name = String(need_or_slug)
	for li in lods.size():
		var merge_key := "%s|%s|%s|lod%d" % [root, cc0_root, need_or_slug, li]
		var merged: Dictionary
		if _merged_cache.has(merge_key):
			merged = _merged_cache[merge_key]
		else:
			merged = _merge(lods[li])
			_merged_cache[merge_key] = merged
		if merged.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.instance_count = transforms.size()
		for j in transforms.size():
			mm.set_instance_transform(j, transforms[j])
		mm.mesh = merged["mesh"]
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "lod%d" % li
		mmi.multimesh = mm
		var has_surface_mat := false
		for s in mm.mesh.get_surface_count():
			if mm.mesh.surface_get_material(s) != null:
				has_surface_mat = true
				break
		if not has_surface_mat:
			var mat: Material = merged["material"]
			if mat == null:
				mat = material(need_or_slug)
			mmi.material_override = mat
		if visibility_end > 0.0:
			mmi.visibility_range_begin = visibility_end * float(li)
			mmi.visibility_range_end = visibility_end * float(li + 1)
		container.add_child(mmi)
	return container

## Merges one LOD's meshes into one ArrayMesh: each mesh's own transform and the scan
## centring (bottom on y=0, footprint centred) are baked into the vertices. {} when unusable.
static func _merge(list: Array) -> Dictionary:
	var aabb := AABB()
	var first := true
	for e in list:
		var m: Mesh = e["mesh"]
		var a: AABB = (e["local"] as Transform3D) * m.get_aabb()
		if first:
			aabb = a
			first = false
		else:
			aabb = aabb.merge(a)
	if aabb.size == Vector3.ZERO:
		return {}
	var centre := Transform3D(Basis(), Vector3(-aabb.get_center().x, -aabb.position.y, -aabb.get_center().z))
	var am := ArrayMesh.new()
	var mat: Material = null
	for e in list:
		var m: Mesh = e["mesh"]
		var xform: Transform3D = centre * (e["local"] as Transform3D)
		var emats: Array = e.get("materials", [])
		for s in m.get_surface_count():
			var arr := m.surface_get_arrays(s)
			if arr[Mesh.ARRAY_VERTEX] == null:
				continue
			_transform(arr, xform)
			am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			var smat: Material = null
			if s < emats.size():
				smat = emats[s] as Material
			if smat == null:
				smat = m.surface_get_material(s)
			if smat != null:
				am.surface_set_material(am.get_surface_count() - 1, smat)
				if mat == null:
					mat = smat
	return {"mesh": am, "material": mat}

static func _transform(arr: Array, x: Transform3D) -> void:
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	for i in verts.size():
		verts[i] = x * verts[i]
	arr[Mesh.ARRAY_VERTEX] = verts
	if arr[Mesh.ARRAY_NORMAL] != null:
		var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		for i in norms.size():
			norms[i] = (x.basis * norms[i]).normalized()
		arr[Mesh.ARRAY_NORMAL] = norms
	if arr[Mesh.ARRAY_TANGENT] != null:
		var tans: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
		for i in range(0, tans.size() - 3, 4):
			var t := (x.basis * Vector3(tans[i], tans[i + 1], tans[i + 2])).normalized()
			tans[i] = t.x
			tans[i + 1] = t.y
			tans[i + 2] = t.z
		arr[Mesh.ARRAY_TANGENT] = tans