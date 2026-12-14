extends RefCounted

# Editable source references and recipe live on the material. Output textures are
# losslessly embedded in the same staged resource, never written over a source.
const SETTINGS := &"dread_map_settings"
const SOURCES := &"dread_map_sources"
const PREVIEW_SIZE := 320
const COMMON := {
	"black": [0.0, 1.0], "white": [0.0, 1.0], "gamma": [0.1, 4.0],
	"contrast": [0.0, 4.0], "detail": [-1.0, 2.0], "blur": [0.0, 8.0], "invert": [],
}
const OPTIONS := {
	"albedo": {"saturation": [0.0, 2.0], "temperature": [-1.0, 1.0]},
	"normal": {"strength": [0.0, 16.0], "flip_y": []},
	"roughness": {}, "height": {},
	"ao": {"strength": [0.0, 4.0], "radius": [1.0, 16.0]},
	"metallic": {"value": [0.0, 1.0], "from_luma": []},
	"opacity": {"threshold": [0.0, 1.0], "feather": [0.0, 1.0], "grow": [-4.0, 4.0]},
}
const ORM := ["ao", "roughness", "metallic"]
const CONTROLLED := {
	"albedo": ["albedo_texture"], "opacity": ["albedo_texture", "transparency"],
	"roughness": ["roughness_texture", "roughness_texture_channel"],
	"ao": ["ao_texture", "ao_texture_channel", "ao_enabled"],
	"metallic": ["metallic_texture", "metallic_texture_channel"],
	"normal": ["normal_texture", "normal_enabled"],
	"height": ["heightmap_texture", "heightmap_enabled"],
}


static func validate(settings: Variant) -> String:
	if not settings is Dictionary:
		return "Map settings must be an object."
	for map: Variant in settings:
		if not OPTIONS.has(map) or not settings[map] is Dictionary:
			return "Unknown or invalid generated map."
		var entry: Dictionary = settings[map]
		for key: Variant in entry:
			var bounds: Variant = OPTIONS[map].get(key, COMMON.get(key))
			if bounds == null:
				return "Unsupported %s option: %s." % [map, key]
			var value: Variant = entry[key]
			if bounds.is_empty():
				if not value is bool:
					return "Turn %s on or off." % key
			elif typeof(value) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(value) or value < bounds[0] or value > bounds[1]:
				return "%s is outside its supported range." % key
		if entry.get("white", 1.0) <= entry.get("black", 0.0):
			return "White point must be above black point."
	return ""


static func sources(material: Material) -> Material:
	if not material.has_meta(SOURCES) or not material is BaseMaterial3D:
		return material
	var clean := material.duplicate() as BaseMaterial3D
	var saved: Dictionary = material.get_meta(SOURCES)
	for key: String in saved:
		if CONTROLLED.values().any(func(keys: Array) -> bool: return key in keys):
			clean.set(key, saved[key])
	clean.remove_meta(SOURCES)
	clean.remove_meta(SETTINGS)
	return clean


static func matches(draft: Material, staged: Material) -> bool:
	var settings: Dictionary = draft.get_meta(SETTINGS, {})
	if staged.get_meta(SETTINGS, {}) != settings:
		return false
	if settings.is_empty():
		return true
	if not staged.has_meta(SOURCES):
		return false
	for map: String in settings:
		var key: String = CONTROLLED[map][0]
		var saved := staged.get(key) as Texture2D
		if not saved or saved.get_size() != draft.get(key).get_size():
			return false
	return true


static func _texture(image: Image, saving: bool, normal := false) -> Texture2D:
	if not saving:
		return ImageTexture.create_from_image(image)
	image.generate_mipmaps(normal)
	var texture := PortableCompressedTexture2D.new()
	texture.keep_compressed_buffer = true
	texture.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSLESS)
	return texture


static func _smooth(data: PackedByteArray, size: Vector2i, radius: float) -> PackedByteArray:
	var image := Image.create_from_data(size.x, size.y, false, Image.FORMAT_L8, data)
	var factor := 1.0 / (1.0 + radius)
	image.resize(maxi(1, roundi(size.x * factor)), maxi(1, roundi(size.y * factor)), Image.INTERPOLATE_BILINEAR)
	image.resize(size.x, size.y, Image.INTERPOLATE_BILINEAR)
	return image.get_data()


static func _levels(data: PackedByteArray, size: Vector2i, options: Dictionary) -> PackedByteArray:
	var blur: float = options.get("blur", 0.0)
	var detail: float = options.get("detail", 0.0)
	var low: float = options.get("black", 0.0)
	var span: float = options.get("white", 1.0) - low
	var contrast: float = options.get("contrast", 1.0)
	var power := 1.0 / float(options.get("gamma", 1.0))
	var invert: bool = options.get("invert", false)
	var lut := PackedByteArray()
	for i in 256:
		var v := clampf((i / 255.0 - low) / span, 0.0, 1.0)
		v = clampf((pow(v, power) - 0.5) * contrast + 0.5, 0.0, 1.0)
		lut.append(roundi(255.0 * (1.0 - v if invert else v)))
	var result := _smooth(data, size, blur) if blur > 0 else data.duplicate()
	if not is_zero_approx(detail):
		var average := _smooth(result, size, 2)
		for i in result.size():
			result[i] = lut[clampi(roundi(result[i] + detail * (result[i] - average[i])), 0, 255)]
	else:
		for i in result.size():
			result[i] = lut[result[i]]
	return result


static func _normal(data: PackedByteArray, size: Vector2i, options: Dictionary) -> Image:
	var rgb := PackedByteArray()
	rgb.resize(data.size() * 3)
	var strength := float(options.get("strength", 1.0)) / 255.0
	var y_sign := -1.0 if options.get("flip_y", false) else 1.0
	for y in size.y:
		var up := maxi(0, y - 1) * size.x
		var down := mini(size.y - 1, y + 1) * size.x
		for x in size.x:
			var i := y * size.x + x
			var dx := data[i - 1 if x else i] - data[i + 1 if x < size.x - 1 else i]
			var dy := data[down + x] - data[up + x]
			var n := Vector3(dx * strength, dy * strength * y_sign, 1.0).normalized()
			rgb[i * 3] = roundi(127.5 * (1.0 + n.x))
			rgb[i * 3 + 1] = roundi(127.5 * (1.0 + n.y))
			rgb[i * 3 + 2] = roundi(127.5 * (1.0 + n.z))
	return Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGB8, rgb)


static func _opacity(pixels: PackedByteArray, size: Vector2i, options: Dictionary) -> PackedByteArray:
	var alpha := PackedByteArray()
	alpha.resize(size.x * size.y)
	for i in alpha.size():
		alpha[i] = pixels[4 * i + 3]
	var grow := roundi(options.get("grow", 0))
	for step in absi(grow):
		var prev := alpha.duplicate()
		for y in size.y:
			var row := y * size.x
			for x in size.x:
				var i := row + x
				var left := prev[maxi(i - 1, row)]
				var right := prev[mini(i + 1, row + size.x - 1)]
				var up := prev[maxi(0, y - 1) * size.x + x]
				var down := prev[mini(size.y - 1, y + 1) * size.x + x]
				if grow > 0:
					alpha[i] = maxi(prev[i], maxi(maxi(left, right), maxi(up, down)))
				else:
					alpha[i] = mini(prev[i], mini(mini(left, right), mini(up, down)))
	alpha = _levels(alpha, size, options)
	var cutoff: float = options.get("threshold", 0.5)
	var width := maxf(options.get("feather", 0.1), 0.001) * 0.5
	for i in alpha.size():
		alpha[i] = roundi(255.0 * smoothstep(cutoff - width, cutoff + width, alpha[i] / 255.0))
	return alpha


static func _recolor(pixels: PackedByteArray, luma: PackedByteArray, size: Vector2i, options: Dictionary) -> void:
	var adjusted := _levels(luma, size, options)
	var saturation: float = options.get("saturation", 1.0)
	var temperature := float(options.get("temperature", 0.0)) * 48.0
	for i in luma.size():
		for channel in 3:
			var index := 4 * i + channel
			var value := adjusted[i] + (pixels[index] - luma[i]) * saturation + temperature * (1 - channel)
			pixels[index] = clampi(roundi(value), 0, 255)


static func _orm(images: Dictionary, luma: PackedByteArray, size: Vector2i, settings: Dictionary) -> Image:
	var rgb := PackedByteArray()
	rgb.resize(luma.size() * 3)
	for channel in 3:
		var key: String = ORM[channel]
		if not settings.has(key):
			continue
		var options: Dictionary = settings[key]
		var values := _levels(luma, size, options)
		if key == "ao":
			var average := _smooth(values, size, options.get("radius", 4))
			var amount: float = options.get("strength", 1.0)
			for i in luma.size():
				values[i] = clampi(255 - roundi((average[i] - values[i]) * amount), 0, 255)
		elif key == "metallic" and not options.get("from_luma", false):
			values.fill(roundi(float(options.get("value", 0.0)) * 255))
		images[key] = Image.create_from_data(size.x, size.y, false, Image.FORMAT_L8, values)
		for i in luma.size():
			rgb[i * 3 + channel] = values[i]
	return Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGB8, rgb)


static func generate(material: BaseMaterial3D, settings: Dictionary, saving: bool) -> Dictionary:
	if material.albedo_texture == null:
		return {"ok": false, "error": "Choose an albedo texture before generating maps."}
	var source := material.albedo_texture.get_image()
	var image := source.duplicate() as Image if source else null
	if image == null or image.is_empty() or (image.is_compressed() and image.decompress() != OK):
		return {"ok": false, "error": "The original albedo could not be decoded."}
	image.clear_mipmaps()
	if not saving:
		var scale := minf(1.0, float(PREVIEW_SIZE) / maxi(image.get_width(), image.get_height()))
		if scale < 1:
			image.resize(maxi(1, roundi(image.get_width() * scale)), maxi(1, roundi(image.get_height() * scale)), Image.INTERPOLATE_BILINEAR)
	image.convert(Image.FORMAT_RGBA8)
	# Dilate color into transparent texels before measuring detail on leaf cutouts.
	image.fix_alpha_edges()
	var size := image.get_size()
	var pixels := image.get_data()
	image.convert(Image.FORMAT_L8)
	var luma := image.get_data()
	var originals := {}
	for key: String in settings:
		for property: String in CONTROLLED[key]:
			originals[property] = material.get(property)
	var outputs := {}
	if settings.has("albedo") or settings.has("opacity"):
		if settings.has("albedo"):
			_recolor(pixels, luma, size, settings.albedo)
		if settings.has("opacity"):
			var alpha := _opacity(pixels, size, settings.opacity)
			outputs.opacity = Image.create_from_data(size.x, size.y, false, Image.FORMAT_L8, alpha)
			for i in alpha.size():
				pixels[4 * i + 3] = alpha[i]
			if material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
				material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		outputs.albedo = Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, pixels)
		material.albedo_texture = _texture(outputs.albedo, saving)
	if settings.has("normal"):
		outputs.normal = _normal(_levels(luma, size, settings.normal), size, settings.normal)
		material.normal_texture = _texture(outputs.normal, saving, true)
		material.normal_enabled = true
	if settings.has("height"):
		outputs.height = Image.create_from_data(size.x, size.y, false, Image.FORMAT_L8, _levels(luma, size, settings.height))
		material.heightmap_texture = _texture(outputs.height, saving)
		material.heightmap_enabled = true
	if settings.has("roughness") or settings.has("ao") or settings.has("metallic"):
		var packed := _texture(_orm(outputs, luma, size, settings), saving)
		for channel in 3:
			var key: String = ORM[channel]
			if settings.has(key):
				material.set(key + "_texture", packed)
				material.set(key + "_texture_channel", channel)
		if settings.has("ao"):
			material.ao_enabled = true
	material.set_meta(SETTINGS, settings.duplicate(true))
	material.set_meta(SOURCES, originals)
	return {"ok": true, "material": material, "maps": outputs}
