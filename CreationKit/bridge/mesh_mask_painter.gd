extends RefCounted

# One spatial index per atlas. A stroke applies its maximum stamp weight once
# per texel, so preview and replay do not depend on mouse event frequency.
const ALPHA_ROOT := "res://CreationKit/brushes/"
const PRESETS := ["sponge","powder","bristles","lichen"]
var _positions: PackedVector3Array
var _bins := {}
var _gutter := {}
var _cell_size: float
var _resolution: int
var _stride: int
var _size: float
var _images := {}
var _weights := PackedFloat32Array()
var _original: PackedByteArray
var _channel: int
var _tool: String
var _radius: float
var _strength: float
var _inner: float
var _alpha: Image
var _use_alpha := false
var _right: Vector3
var _up: Vector3
var pixels: PackedByteArray


static func alpha_path(id: String) -> String:
	if id in PRESETS:
		return ALPHA_ROOT + "grunge.png"
	if id.is_empty() or id != id.get_file() or id.validate_filename() != id or id.get_extension().to_lower() != "png":
		return ""
	return ALPHA_ROOT + id


func _init(positions: PackedVector3Array, extent: float, resolution: int, data: PackedByteArray,
		gutter := PackedInt32Array(), stride := 4) -> void:
	_positions = positions
	_size = extent
	_resolution = resolution
	_stride = stride
	pixels = data
	_cell_size = maxf(extent / 24.0,0.00001)
	_weights.resize(positions.size())
	for i in positions.size():
		if positions[i].is_finite():
			_bins.get_or_add(Vector3i((positions[i] / _cell_size).floor()), []).append(i)
		elif not gutter.is_empty() and gutter[i] >= 0:
			_gutter.get_or_add(gutter[i], []).append(i)


func replay(channel: int, history: Array) -> bool:
	for operation: Dictionary in history:
		var tool: String = operation.tool
		if tool in ["paint", "erase", "smooth"]:
			if not begin(channel, operation):
				return false
			for point: Array in operation.points:
				stamp(Vector3(point[0], point[1], point[2]))
			continue
		for pixel in _positions.size():
			if not _positions[pixel].is_finite():
				continue
			var index := pixel * _stride + channel
			match tool:
				"fill": pixels[index] = 255
				"clear": pixels[index] = 0
				"invert": pixels[index] = 255 - pixels[index]
	return true


func begin(channel: int, op: Dictionary) -> bool:
	_channel = channel
	_tool = op.tool
	_radius = maxf(op.get("radius",0.03) * _size,0.00001)
	_inner = _radius * (1.0 - maxf(op.get("falloff",0.5),0.001))
	_strength = op.get("strength",1.0)
	_weights.fill(0.0)
	_original = pixels.duplicate()
	_alpha = null
	var id: String = op.get("alpha","")
	if id.is_empty():
		return true
	if not _images.has(id):
		var path := alpha_path(id)
		if path.is_empty() or not FileAccess.file_exists(path):
			return false
		var img := Image.load_from_file(path)
		if not img or img.is_empty():
			return false
		var tile := PRESETS.find(id)
		if tile >= 0:
			var size := img.get_size() / 2
			img = img.get_region(Rect2i(Vector2i(tile % 2,tile / 2) * size,size))
		var use_alpha := img.detect_alpha() != Image.ALPHA_NONE
		if not use_alpha:
			img.convert(Image.FORMAT_L8)
		_images[id] = {"image":img, "transparency":use_alpha}
	_alpha = _images[id].image
	_use_alpha = _images[id].transparency
	var axes: Array = op.get("axes",[[1,0,0],[0,0,1]])
	_right = Vector3(axes[0][0],axes[0][1],axes[0][2])
	_up = Vector3(axes[1][0],axes[1][1],axes[1][2])
	return true


func stamp(point: Vector3) -> void:
	var low := Vector3i(((point - Vector3.ONE * _radius) / _cell_size).floor())
	var high := Vector3i(((point + Vector3.ONE * _radius) / _cell_size).floor())
	if high.x - low.x > 10:
		for indices: Array in _bins.values():
			_stamp_cell(indices,point)
		return
	for x in range(low.x,high.x+1):
		for y in range(low.y,high.y+1):
			for z in range(low.z,high.z+1):
				var key := Vector3i(x,y,z)
				if _bins.has(key):
					_stamp_cell(_bins[key],point)


func _stamp_cell(indices: Array, point: Vector3) -> void:
	for pixel: int in indices:
		var delta := _positions[pixel] - point
		var distance := delta.length()
		if distance >= _radius:
			continue
		var weight := _strength * (1.0 - smoothstep(_inner,_radius,distance))
		if weight <= _weights[pixel]:
			continue
		if _alpha:
			var uv := Vector2(delta.dot(_right),-delta.dot(_up)) / (2.0 * _radius) + Vector2.ONE * 0.5
			var last := _alpha.get_size() - Vector2i.ONE
			var sample := _alpha.get_pixelv(Vector2i(uv * Vector2(last)).clamp(Vector2i.ZERO,last))
			weight *= sample.a if _use_alpha else sample.r
			if weight <= _weights[pixel]:
				continue
		_weights[pixel] = weight
		var index := pixel * _stride + _channel
		var target := 255.0 if _tool == "paint" else 0.0
		if _tool == "smooth":
			target = _smooth(pixel)
		var value := roundi(lerpf(_original[index],target,weight))
		pixels[index] = value
		if _gutter.has(pixel):
			for border: int in _gutter[pixel]:
				pixels[border * _stride + _channel] = value


func _smooth(pixel: int) -> float:
	var sum := float(_original[pixel * _stride + _channel])
	var count := 1
	var center := Vector2i(pixel % _resolution,pixel / _resolution)
	for offset in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN]:
		var neighbor: Vector2i = center + offset
		if neighbor.x < 0 or neighbor.y < 0 or neighbor.x >= _resolution or neighbor.y >= _resolution:
			continue
		var i := neighbor.y * _resolution + neighbor.x
		if _positions[i].is_finite() and _positions[i].distance_to(_positions[pixel]) <= _radius:
			sum += _original[i * _stride + _channel]
			count += 1
	return sum / count
