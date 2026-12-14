extends RefCounted
class_name PbrTextureFactory

## Cached high-resolution procedural PBR NoiseTexture2D generator.
## Produces seamless 512x512 detail albedo & normal maps once per session
## using Godot's native C++ FastNoiseLite.

static var _cache: Dictionary = {}


static func get_asphalt_albedo_detail() -> NoiseTexture2D:
	if _cache.has("asphalt_albedo"):
		return _cache["asphalt_albedo"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260401
	noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise.frequency = 0.085
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4
	noise.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
	noise.cellular_return_type = FastNoiseLite.RETURN_CELL_VALUE

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	_cache["asphalt_albedo"] = tex
	return tex


static func get_asphalt_normal_map() -> NoiseTexture2D:
	if _cache.has("asphalt_normal"):
		return _cache["asphalt_normal"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260402
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.11
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 5
	noise.fractal_lacunarity = 2.15
	noise.fractal_gain = 0.55

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.as_normal_map = true
	tex.bump_strength = 10.0
	tex.noise = noise
	_cache["asphalt_normal"] = tex
	return tex


static func get_concrete_albedo_detail() -> NoiseTexture2D:
	if _cache.has("concrete_albedo"):
		return _cache["concrete_albedo"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260403
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.045
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	_cache["concrete_albedo"] = tex
	return tex


static func get_concrete_normal_map() -> NoiseTexture2D:
	if _cache.has("concrete_normal"):
		return _cache["concrete_normal"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260404
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.06
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.as_normal_map = true
	tex.bump_strength = 6.5
	tex.noise = noise
	_cache["concrete_normal"] = tex
	return tex


static func get_water_normal_map() -> NoiseTexture2D:
	if _cache.has("water_normal"):
		return _cache["water_normal"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260405
	noise.noise_type = FastNoiseLite.TYPE_PERLIN
	noise.frequency = 0.032
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4
	noise.fractal_lacunarity = 2.05

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.as_normal_map = true
	tex.bump_strength = 4.2
	tex.noise = noise
	_cache["water_normal"] = tex
	return tex


static func get_grass_albedo_detail() -> NoiseTexture2D:
	if _cache.has("grass_albedo"):
		return _cache["grass_albedo"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260406
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.055
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	_cache["grass_albedo"] = tex
	return tex


static func get_grass_normal_map() -> NoiseTexture2D:
	if _cache.has("grass_normal"):
		return _cache["grass_normal"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260407
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.09
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.as_normal_map = true
	tex.bump_strength = 5.5
	tex.noise = noise
	_cache["grass_normal"] = tex
	return tex


static func get_rock_albedo_detail() -> NoiseTexture2D:
	if _cache.has("rock_albedo"):
		return _cache["rock_albedo"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260408
	noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise.frequency = 0.04
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4
	noise.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	_cache["rock_albedo"] = tex
	return tex


static func get_rock_normal_map() -> NoiseTexture2D:
	if _cache.has("rock_normal"):
		return _cache["rock_normal"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260409
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.05
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 5

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.as_normal_map = true
	tex.bump_strength = 9.0
	tex.noise = noise
	_cache["rock_normal"] = tex
	return tex


static func get_stone_masonry_albedo() -> NoiseTexture2D:
	if _cache.has("stone_albedo"):
		return _cache["stone_albedo"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260410
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.065
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	_cache["stone_albedo"] = tex
	return tex


static func get_stone_masonry_normal() -> NoiseTexture2D:
	if _cache.has("stone_normal"):
		return _cache["stone_normal"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260411
	noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise.frequency = 0.075
	noise.cellular_distance_function = FastNoiseLite.DISTANCE_MANHATTAN

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.as_normal_map = true
	tex.bump_strength = 7.5
	tex.noise = noise
	_cache["stone_normal"] = tex
	return tex


static func get_bark_normal_map() -> NoiseTexture2D:
	if _cache.has("bark_normal"):
		return _cache["bark_normal"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260412
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.08
	noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	noise.fractal_octaves = 4
	noise.fractal_lacunarity = 2.2

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.as_normal_map = true
	tex.bump_strength = 8.0
	tex.noise = noise
	_cache["bark_normal"] = tex
	return tex


static func get_roof_tile_normal_map() -> NoiseTexture2D:
	if _cache.has("roof_tile_normal"):
		return _cache["roof_tile_normal"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260413
	noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise.frequency = 0.09
	noise.cellular_distance_function = FastNoiseLite.DISTANCE_MANHATTAN
	noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.as_normal_map = true
	tex.bump_strength = 6.5
	tex.noise = noise
	_cache["roof_tile_normal"] = tex
	return tex


static func get_foliage_detail() -> NoiseTexture2D:
	if _cache.has("foliage_detail"):
		return _cache["foliage_detail"] as NoiseTexture2D
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 20260414
	noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise.frequency = 0.10
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	noise.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN

	var tex: NoiseTexture2D = NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	_cache["foliage_detail"] = tex
	return tex


static func clear_cache() -> void:
	_cache.clear()
