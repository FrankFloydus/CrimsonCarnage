extends SceneTree

# The map uses the same revisioned worker as the 3D view, without entering
# the level into the scene tree or starting streaming, scripts or gameplay.
const Draft := preload("region_draft_preview.gd")
const Catalog := preload("terrain_catalog.gd")
var session: String
var level: String
var scene: Node
var preview: Draft
var sequence := -1
var last_input := 0

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(1)
		return
	session = args[0]
	level = args[1]
	last_input = Time.get_ticks_msec()
	Engine.max_fps = 45
	var packed := ResourceLoader.load(level,"PackedScene") as PackedScene
	if not packed:
		quit(1)
		return
	scene = packed.instantiate()
	preview = Draft.new(level,Catalog._partitions(scene))
	preview.map_only = true
	preview.status.connect(func(_text: String) -> void: _send(preview.last_status))

func _send(value: Dictionary) -> void:
	var file := FileAccess.open(session.path_join("status.tmp"),FileAccess.WRITE)
	if not file:
		return
	file.store_string(JSON.stringify(value.merged({"id":sequence})))
	file.close()
	DirAccess.rename_absolute(session.path_join("status.tmp"),session.path_join("status.json"))

func _process(_delta: float) -> bool:
	if not preview or Time.get_ticks_msec() - last_input > 300000 or not DirAccess.dir_exists_absolute(session) or FileAccess.file_exists(session.path_join("stop")):
		return true
	var path := session.path_join("request.json")
	var incoming := session.path_join("reading.json")
	if FileAccess.file_exists(path) and DirAccess.rename_absolute(path,incoming) == OK:
		last_input = Time.get_ticks_msec()
		var request: Variant = JSON.parse_string(FileAccess.get_file_as_string(incoming))
		DirAccess.remove_absolute(incoming)
		if request is Dictionary and request.id > sequence:
			sequence = int(request.id)
			var result := preview.configure(request,Vector3.ZERO)
			if not result.ok:
				_send(result)
	preview.tick()
	return false

func _finalize() -> void:
	if preview:
		preview.shutdown()
	if scene:
		scene.free()
