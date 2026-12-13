extends SceneTree

# The map and the 3D editor share exactly one geometry implementation. No
# scene, renderer, terrain resource or saved region map is needed here.
const Brush := preload("region_brush.gd")
const Store := preload("region_store.gd")

var _directory: String
var _brush := Brush.new()
var _last_id := -1


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if DisplayServer.get_name() != "headless" or args.size() != 1 or not args[0].is_absolute_path() \
			or not DirAccess.dir_exists_absolute(args[0]):
		printerr("Usage: --headless --script region_map_brush.gd -- <session directory>")
		quit(2)
		return
	_directory = args[0]
	Engine.max_fps = 60


func _process(_delta: float) -> bool:
	if not DirAccess.dir_exists_absolute(_directory) or FileAccess.file_exists(_directory.path_join("close")):
		return true
	var path := _directory.path_join("request.json")
	if not FileAccess.file_exists(path):
		return false
	var payload := FileAccess.get_file_as_string(path)
	# Qt queues the next request only after this response. Avoid reading
	# a large stroke again on every idle tick.
	DirAccess.remove_absolute(path)
	if payload.is_empty():
		return false
	var request: Variant = JSON.parse_string(payload)
	if not request is Dictionary or not Store.Unified._integer(request.get("id"), 0, 9007199254740991):
		return false
	var id := int(request.id)
	if id <= _last_id:
		return false
	_last_id = id
	var result := stroke(request, _brush)
	result.id = id
	var temporary := _directory.path_join("response.part")
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if not file:
		return true
	file.store_string(JSON.stringify(result, "", false, true))
	file.close()
	if DirAccess.rename_absolute(temporary, _directory.path_join("response.json")) != OK:
		printerr("Could not publish the map brush response.")
		return true
	return false


static func stroke(request: Dictionary, brush := Brush.new()) -> Dictionary:
	var shapes: Variant = request.get("polygons")
	var path: Variant = request.get("stroke")
	var limit: Variant = request.get("limit", Brush.AREA_LIMIT)
	if not Store.Unified._integer(limit, 1, Brush.AREA_LIMIT) or not shapes is Array or shapes.is_empty() or shapes.size() > limit \
			or not Store.Unified._integer(request.get("index"), 0, shapes.size() - 1) \
			or not shapes.all(func(ring: Variant) -> bool: return ring is Array) \
			or not path is Array or path.is_empty() or not Store._metres(request.get("radius")) \
			or not request.get("erase") is bool:
		return {"ok": false, "error": "Invalid map brush settings."}
	brush.terrain_bounds = Rect2()
	if request.has("bounds"):
		var box: Variant = request.bounds
		if not box is Array or box.size() != 4 or not box.all(func(n: Variant) -> bool: return Store._metres(n)) or box[2] <= 0 or box[3] <= 0:
			return {"ok":false,"error":"Invalid terrain limits."}
		brush.terrain_bounds = Rect2(box[0],box[1],box[2],box[3])
	for i in path.size():
		var pair: Variant = path[i]
		if not pair is Array or pair.size() != 2 or not Store._metres(pair[0]) or not Store._metres(pair[1]):
			return {"ok": false, "error": "Invalid map brush coordinates."}
		var at := Vector2(pair[0], pair[1])
		if i == 0:
			if not brush.begin_areas(shapes, at, request.radius, request.erase, int(limit)):
				break
		else:
			brush.drag(at)
	var result := brush.finish()
	if not result.ok:
		return result
	return {"ok": true, "polygons": result.polygons,
			"index": int(request.index) if result.polygons == shapes else result.selected}
