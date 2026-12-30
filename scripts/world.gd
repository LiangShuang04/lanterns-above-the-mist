extends Node3D

@onready var terrain: Terrain3D = $Terrain
@onready var player: CharacterBody3D = $Player

func _ready() -> void:
	terrain.collision_mode = Terrain3DCollision.DISABLED
	terrain.clipmap_target = player
	terrain.collision_target = player
	var sand := Terrain3DTextureAsset.new()
	sand.name = "Dusty sand"
	sand.albedo_color = Color(0.61, 0.50, 0.35)
	sand.albedo_texture = _sand_texture()
	sand.uv_scale = 0.1
	sand.roughness = 1.0
	terrain.assets.set_texture_asset(0, sand)
	var noise := FastNoiseLite.new()
	noise.seed = 1337
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.025
	noise.fractal_octaves = 3
	# Four 64 m regions cover [-64, 64) in both axes.
	for x in range(-1, 1):
		for z in range(-1, 1):
			terrain.data.add_region_blank(Vector2i(x, z), false)
	terrain.data.update_maps()
	for x in range(-64, 64):
		for z in range(-64, 64):
			var fade := smoothstep(6.0, 14.0, Vector2(x, z).length())
			terrain.data.set_height(Vector3(x, 0, z), noise.get_noise_2d(x, z) * 1.5 * fade)
	terrain.data.update_maps()
	# ClassDB: FULL_GAME=3, full collision in-game (not the editor-only mode).
	terrain.collision_mode = Terrain3DCollision.FULL_GAME
	_build_ruins()
	for x in [-60.5, 60.5]:
		_box($Boundaries, Vector3(x, 4, 0), Vector3(1, 16, 122))
	for z in [-60.5, 60.5]:
		_box($Boundaries, Vector3(0, 4, z), Vector3(122, 16, 1))

func _build_ruins() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1337
	var occupied: Array[Rect2] = []
	var materials: Array[StandardMaterial3D] = []
	for color in [Color(0.46, 0.45, 0.42), Color(0.38, 0.38, 0.36), Color(0.59, 0.34, 0.20)]:
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		material.roughness = 0.95
		materials.append(material)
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
			for other in occupied:
				if bounds.grow(0.5).intersects(other):
					overlap = true
					break
			if not overlap:
				break
		occupied.append(bounds)
		var position_on_ground := Vector3(center.x, 0, center.y)
		# Sink 0.3 m so edges on sloped dunes don't hover.
		position_on_ground.y = terrain.data.get_height(position_on_ground) - 0.3 + size.y * 0.5
		var body := _box($Ruins, position_on_ground, size, materials[i % materials.size()])
		body.name = "Ruin%02d" % i
		body.rotation.y = PI * 0.5 if turn else 0.0

# Terrain3D shows its checker placeholder unless a texture asset has an albedo texture.
func _sand_texture() -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.seed = 7
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.02
	noise.fractal_octaves = 4
	var img := noise.get_seamless_image(512, 512)
	img.convert(Image.FORMAT_RGBA8)
	var dark := Color(0.80, 0.78, 0.74)
	var light := Color(1.0, 1.0, 1.0)
	for y in img.get_height():
		for x in img.get_width():
			img.set_pixel(x, y, dark.lerp(light, img.get_pixel(x, y).r))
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
