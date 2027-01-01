extends Node3D

@onready var terrain: Terrain3D = $Terrain
@onready var player: CharacterBody3D = $Player

const TEX := "res://assets/polyhaven/textures/%s/%s"
const SUN_YAW := deg_to_rad(55.0)  # the low sun stands 55 degrees left of the opening view

var height_noise := FastNoiseLite.new()
var detail_noise := FastNoiseLite.new()
var ruin_rects: Array[Rect2] = []
var _terrain_tex_size := Vector2i.ZERO  # all Terrain3D texture assets share one size

func _ready() -> void:
	Dressing.rubble.clear()
	Dressing.spots = {"car": [], "barrels": []}
	var env: Environment = $WorldEnvironment.environment
	Atmosphere.install(self, env, $Sun)
	terrain.collision_mode = Terrain3DCollision.DISABLED
	terrain.clipmap_target = player
	terrain.collision_target = player
	_terrain_textures()
	height_noise.seed = 1337
	height_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	height_noise.frequency = 0.025
	height_noise.fractal_octaves = 3
	detail_noise.seed = 99
	detail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	detail_noise.frequency = 0.18
	detail_noise.fractal_octaves = 2
	# Four 64 m regions cover [-64, 64) in both axes.
	for x in range(-1, 1):
		for z in range(-1, 1):
			terrain.data.add_region_blank(Vector2i(x, z), false)
	terrain.data.update_maps()
	for x in range(-64, 64):
		for z in range(-64, 64):
			terrain.data.set_height(Vector3(x, 0, z), _ground_height(x, z))
	var layout := _layout_ruins()
	Dressing.sand_drifts(terrain, ruin_rects)
	Dressing.paint_ground(terrain, ruin_rects)
	GroundPaint.paint(terrain, ruin_rects)
	terrain.data.update_maps()
	# ClassDB: FULL_GAME=3, full collision in-game (not the editor-only mode).
	terrain.collision_mode = Terrain3DCollision.FULL_GAME
	_build_ruins(layout)
	for x in [-60.5, 60.5]:
		_box($Boundaries, Vector3(x, 4, 0), Vector3(1, 16, 122))
	for z in [-60.5, 60.5]:
		_box($Boundaries, Vector3(0, 4, z), Vector3(122, 16, 1))
	var blockers := Dressing.scatter(self, terrain, ruin_rects)
	Dressing.bake_contact_shade(terrain, ruin_rects, blockers)
	terrain.data.update_maps(Terrain3DRegion.TYPE_COLOR)
	Dressing.far_ridges(self)
	Dressing.dust(player)
	# things to scavenge, the hand that takes them, and the pack they go in
	Loot.spawn(self, terrain, ruin_rects)
	Scenery.build(self, terrain, ruin_rects)
	SectTemple.build(self, terrain, ruin_rects)
	AmbientLife.build(self)
	GraphicsOptions.install(self)
	ModelDresser.install(self)
	PhotoMode.install(self)
	GrassField.install(self)
	Spawner.spawn(self, terrain, ruin_rects)
	BeastCompare.install(self)
	Story.spawn(self, terrain, ruin_rects)
	WeaponVisuals.attach(player)
	MapUI.install(self)  # minimap and the full map (M)
	Gameplay.install(self)
	SpellCaster.attach(player)
	TechniqueScrolls.attach(player)
	if Game.state() and Game.state().has_method("attach_world"):
		Game.state().attach_world(self)  # saves, survival, respawn
	var hands := Interactor.new()
	hands.name = "Interactor"
	player.add_child(hands)
	var pack := InventoryUI.new()
	pack.interactor = hands
	add_child(pack)
	GameUI.install(self)
	add_child(Ambience.new())
	add_child(preload("res://scripts/quality.gd").new())

## Dunes, flat near the start, with fine wind ripples, and back to 0 at the edge so the
## flat world background joins without a step.
func _ground_height(x: float, z: float) -> float:
	var r := Vector2(x, z).length()
	var edge := 1.0 - smoothstep(50.0, 63.0, maxf(absf(x), absf(z)))
	var dunes := height_noise.get_noise_2d(x, z) * 1.5 * smoothstep(6.0, 14.0, r)
	var ripples := detail_noise.get_noise_2d(x, z) * 0.12
	return (dunes + ripples) * edge

const TERRAIN_TEX_MAX := 1024

func _terrain_textures() -> void:
	# Layer 0 fills the far world background beyond the 128 m square, so it carries the
	# grass colour and texture (same scan, tint and tile as the "grass" layer): the painted
	# ground fades to the same grass at the square's edge, and the grass continues past it.
	# Soil ("mud") is a damp umber: the leaf-litter scan is warm yellow (mean ~0.39, 0.33,
	# 0.20), so the tint only nudges the channels (blue 1.02-1.08) to keep it warm-backed
	# rather than blue-lifted, so it does not read violet under the cool ambient light.
	var layers := [
		["forest floor", "leafy_grass", 3.0, Color(0.82, 0.98, 0.82), "coast_sand_01"],
		["rocky", "rock_face_03", 4.0, Color(0.96, 1.05, 1.12), "dry_ground_rocks"],
		["grass", "leafy_grass", 3.0, Color(0.82, 0.98, 0.82), ""],
		["mud", "brown_mud_leaves_01", 3.0, Color(0.92, 0.93, 1.07), ""],
		["paving", "monastery_stone_floor", 3.0, Color(1.12, 1.18, 1.21), ""],
	]
	var missing: PackedStringArray = []
	var slot := 0
	var sources: Array = []
	for l in layers:
		var slug: String = l[1]
		var fallback: String = l[4]
		var alb_src: Texture2D = null
		var nrm_src: Texture2D = null
		var uv_scale := 1.0 / float(l[2])
		var used_scan := false
		# A Megascans scan replaces the layer when it is downloaded (uv scale from size_m).
		if ScanLibrary.has_scan(slug):
			var s_alb := ScanLibrary.texture(slug, "alb_h", TERRAIN_TEX_MAX)
			var s_nrm := ScanLibrary.texture(slug, "nrm_r", TERRAIN_TEX_MAX)
			if s_alb != null and s_nrm != null:
				alb_src = s_alb
				nrm_src = s_nrm
				uv_scale = 1.0 / ScanLibrary.size_m(slug)
				used_scan = true
		if alb_src == null:
			var alb := TEX % [slug, slug + "_alb_h.png"]
			var nrm := TEX % [slug, slug + "_nrm_r.png"]
			if not (ResourceLoader.exists(alb) and ResourceLoader.exists(nrm)) and fallback != "":
				var fb_alb := TEX % [fallback, fallback + "_alb_h.png"]
				var fb_nrm := TEX % [fallback, fallback + "_nrm_r.png"]
				if ResourceLoader.exists(fb_alb) and ResourceLoader.exists(fb_nrm):
					slug = fallback
					alb = fb_alb
					nrm = fb_nrm
			if not (ResourceLoader.exists(alb) and ResourceLoader.exists(nrm)):
				missing.append(l[1])
				continue
			alb_src = load(alb) as Texture2D
			nrm_src = load(nrm) as Texture2D
		sources.append({"layer": l, "albedo": alb_src, "normal": nrm_src, "uv_scale": uv_scale, "used_scan": used_scan})
	# Terrain3D wants every layer in one size: pick the smallest source size and downscale
	# the larger layers to it, so a 2k scan never upscales the 1k Poly Haven layers.
	var target := Vector2i.ZERO
	for src in sources:
		for tex in [src["albedo"], src["normal"]]:
			var sz: Vector2i = (tex as Texture2D).get_size()
			if sz.x > 0 and sz.y > 0:
				if target == Vector2i.ZERO or maxi(sz.x, sz.y) < maxi(target.x, target.y):
					target = sz
	_terrain_tex_size = target
	for src in sources:
		var l: Array = src["layer"]
		var t := Terrain3DTextureAsset.new()
		t.name = l[0]
		t.albedo_texture = _terrain_texture(src["albedo"] as Texture2D)
		t.normal_texture = _terrain_texture(src["normal"] as Texture2D)
		t.albedo_color = l[3]
		t.uv_scale = float(src["uv_scale"])
		t.roughness = 0.0
		# Slot 0 fills the flat world background, where detiling rotation would show as a checkerboard.
		t.detiling_rotation = 0.0 if slot == 0 else 0.36
		t.detiling_shift = 0.45
		terrain.assets.set_texture_asset(slot, t)
		slot += 1
	if missing.size() > 0:
		push_warning("Ground scans missing for %s, run tools/fetch_assets.py; skipping those layers" % ", ".join(missing))
	if slot == 0:
		var sand := Terrain3DTextureAsset.new()
		sand.name = "forest floor"
		sand.albedo_color = Color(0.61, 0.50, 0.35)
		sand.albedo_texture = _plain_texture()
		terrain.assets.set_texture_asset(0, sand)
	terrain.material.macro_variation_enabled = true
	# Beyond the 128 m square the built-in NOISE world background raises gentle relief
	# (its height fades to the terrain edge, so the seam joins without a step or wall)
	# instead of the old flat olive plane; macro variation tints it and the fog hazes it.
	terrain.material.world_background = Terrain3DMaterial.NOISE
	terrain.material.set_shader_param("world_noise_height", 0.9)
	terrain.material.set_shader_param("world_noise_scale", 13.0)
	terrain.material.set_shader_param("world_noise_max_octaves", 4)
	terrain.material.set_shader_param("world_noise_min_octaves", 2)
	terrain.material.set_shader_param("world_noise_lod_distance", 2000.0)
	# 0.85 hardened the two-texture mix into blobs; 0.55 lets the painted soft borders show.
	terrain.material.set_shader_param("blend_sharpness", 0.55)
	GroundPaint.install_quality(terrain)
	var macro_noise := FastNoiseLite.new()
	macro_noise.seed = 17
	macro_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	macro_noise.frequency = 0.012
	macro_noise.fractal_octaves = 4
	var macro_img := macro_noise.get_seamless_image(512, 512)
	macro_img.convert(Image.FORMAT_RGBA8)
	macro_img.generate_mipmaps()
	terrain.material.set_shader_param("noise_texture", ImageTexture.create_from_image(macro_img))
	terrain.material.set_shader_param("macro_variation1", Color(0.88, 0.91, 0.84))
	terrain.material.set_shader_param("macro_variation2", Color(0.95, 0.96, 0.92))
	terrain.material.set_shader_param("macro_variation_slope", 0.5)
	terrain.material.set_shader_param("noise1_scale", 0.031)
	terrain.material.set_shader_param("noise1_angle", 0.9)
	terrain.material.set_shader_param("noise1_offset", Vector2(0.37, 0.61))
	terrain.material.set_shader_param("noise2_scale", 0.095)
	terrain.material.set_shader_param("bias_distance", 0.0)
	terrain.material.set_shader_param("mipmap_bias", 1.0)
	terrain.material.set_shader_param("depth_blur", 5.0)

# Terrain3D wants every layer in one size and format with mipmaps; scans come in capped at
# TERRAIN_TEX_MAX and every layer is downscaled to the shared target size.
func _terrain_texture(tex: Texture2D) -> ImageTexture:
	var img: Image = tex.get_image()
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	if _terrain_tex_size != Vector2i.ZERO and img.get_size() != _terrain_tex_size:
		img.resize(_terrain_tex_size.x, _terrain_tex_size.y, Image.INTERPOLATE_BILINEAR)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

## Same seed and the same order of random draws as before: ruin sizes and places are part
## of the game and must not move.
func _layout_ruins() -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1337
	var layout := []
	for i in range(20):
		var pillar := i % 3 == 0
		var size := Vector3(rng.randf_range(0.8, 1.8) if pillar else rng.randf_range(2, 6), rng.randf_range(1, 5), rng.randf_range(0.8, 1.8) if pillar else rng.randf_range(0.6, 2.1))
		var turn := rng.randi_range(0, 1) == 1
		var footprint := Vector2(size.z, size.x) if turn else Vector2(size.x, size.z)
		var center := Vector2.ZERO
		var bounds := Rect2()
		while true:
			center = Vector2(rng.randf_range(-42, 42), rng.randf_range(-42, 42))
			bounds = Rect2(center - footprint * 0.5, footprint)
			var closest := Vector2(clampf(0, bounds.position.x, bounds.end.x), clampf(0, bounds.position.y, bounds.end.y))
			if closest.length() < 6.0:
				continue
			var overlap := false
			for other in ruin_rects:
				if bounds.grow(0.5).intersects(other):
					overlap = true
					break
			if not overlap:
				break
		ruin_rects.append(bounds)
		var position_on_ground := Vector3(center.x, 0, center.y)
		# Sink 0.3 m so edges on sloped dunes don't hover.
		position_on_ground.y = terrain.data.get_height(position_on_ground) - 0.3 + size.y * 0.5
		layout.append([position_on_ground, size, turn, pillar])
	return layout

func _build_ruins(layout: Array) -> void:
	var concrete := Dressing.ruin_material()
	for i in layout.size():
		var l: Array = layout[i]
		var body := _box($Ruins, l[0], l[1])
		body.name = "Ruin%02d" % i
		body.rotation.y = PI * 0.5 if l[2] else 0.0
		Dressing.dress_ruin(body, l[1], l[3], concrete, i, terrain)

func _plain_texture() -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.seed = 7
	noise.frequency = 0.02
	var img := noise.get_seamless_image(512, 512)
	img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _box(parent: Node3D, center: Vector3, size: Vector3, material: Material = null) -> StaticBody3D:
	var body := StaticBody3D.new()
	parent.add_child(body)
	body.position = center
	var collider := CollisionShape3D.new()
	collider.name = "CollisionShape3D"
	var shape := BoxShape3D.new()
	shape.size = size
	collider.shape = shape
	body.add_child(collider)
	if material != null:
		var visual := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = size
		visual.mesh = mesh
		visual.material_override = material
		body.add_child(visual)
	return body
