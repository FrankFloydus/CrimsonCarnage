@tool
extends RefCounted

# Test resources must survive a game restart without depending on user-created
# Texture Sets or Auto Materials. Only the owner process writes and removes them.
const Profiles := preload("../bridge/auto_material_store.gd")
const SURFACES := "res://world/materials/"
const ALBEDOS := [
	"dune_sand", "salt_clay", "desert_gravel", "red_sandstone",
	"powder_snow", "glacier_ice", "frost_shale", "slate_cliff",
]

var _key: String
var _files: Array[String] = []
var _folders: Array[String] = []


func _init(key: String) -> void:
	_key = key


func surface_path(image: String) -> String:
	return SURFACES + _key + "_" + image + ".tres"


func profile_path(label: String) -> String:
	return Profiles.FOLDER + _key + "_" + label + ".tres"


static func save_surface(path: String, image: String) -> bool:
	if FileAccess.file_exists(path):
		return false
	var material := WeatherMaterial3D.new()
	material.resource_name = image.capitalize()
	# Use an embedded test swatch. No demo imports are required in an empty project.
	var swatch := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	swatch.fill(Color.from_hsv(float(absi(image.hash()) % 360) / 360.0, 0.6, 0.85))
	material.albedo_texture = ImageTexture.create_from_image(swatch)
	material.roughness = 0.9
	material.uv1_scale = Vector3.ONE * 0.3
	material.uv1_triplanar = true
	return material.albedo_texture != null and ResourceSaver.save(material, path) == OK


func create(images: Array) -> bool:
	for folder: String in [SURFACES, Profiles.FOLDER]:
		if not DirAccess.dir_exists_absolute(folder):
			if DirAccess.make_dir_recursive_absolute(folder) != OK:
				return false
			_folders.append(folder)
	for image: String in images:
		var path := surface_path(image)
		if not save_surface(path, image):
			return false
		_files.append(path)
	return true


func store_profile(label: String, profile: TerrainAutoMaterial) -> bool:
	var path := profile_path(label)
	if not Profiles.is_record_path(path) or FileAccess.file_exists(path) or ResourceSaver.save(profile, path) != OK:
		return false
	_files.append(path)
	return true


func create_pair() -> bool:
	if not create(ALBEDOS):
		return false
	var desert := TerrainAutoMaterial.new()
	desert.base_material = load(surface_path("dune_sand"))
	desert.rock_material = load(surface_path("red_sandstone"))
	desert.mud_material = load(surface_path("salt_clay"))
	desert.ground_cover_material = desert.mud_material
	desert.soil_material = load(surface_path("desert_gravel"))
	desert.scree_material = desert.soil_material
	desert.slope_degrees = Vector2(28, 41)
	var frozen := TerrainAutoMaterial.new()
	frozen.base_material = load(surface_path("powder_snow"))
	frozen.snow_material = frozen.base_material
	frozen.rock_material = load(surface_path("slate_cliff"))
	frozen.mud_material = load(surface_path("glacier_ice"))
	frozen.ground_cover_material = frozen.mud_material
	frozen.rock_b_material = frozen.mud_material
	frozen.soil_material = load(surface_path("frost_shale"))
	frozen.scree_material = frozen.soil_material
	frozen.slope_degrees = Vector2(26, 40)
	var details: Dictionary = frozen.details
	details.snow_cover = 0.96
	details.snow_line = 9.0
	frozen.details = details
	return store_profile("desert", desert) and store_profile("frozen", frozen)


func cleanup() -> bool:
	var ok := true
	_files.reverse()
	for path in _files:
		if DirAccess.remove_absolute(path) != OK:
			printerr("Could not remove test resource ", path)
			ok = false
	for folder in _folders:
		if DirAccess.get_files_at(folder).is_empty() and DirAccess.get_directories_at(folder).is_empty():
			if DirAccess.remove_absolute(folder) != OK:
				ok = false
	return ok
