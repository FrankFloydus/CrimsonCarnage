@tool
extends EditorPlugin

const SKY_SCENE_PATH := "res://addons/dynamic_sky/dynamic_sky.tscn"
const DEMO_SCENE_PATH := "res://addons/dynamic_sky/demo/dynamic_sky_demo.tscn"
const COMPARISON_SCENE_PATH := "res://addons/dynamic_sky/demo/udw_comparison/udw_demo_map.tscn"
const ADD_SKY_MENU := "Add Dynamic Sky"
const OPEN_DEMO_MENU := "Open Dynamic Sky Demo"
const OPEN_COMPARISON_MENU := "Open UDW Comparison"
const WeatherModulesInspector = preload("res://addons/dynamic_sky/editor/weather_modules_inspector.gd")
const LiveWeatherDebugger = preload("res://addons/dynamic_sky/editor/live_weather_debugger.gd")

var _weather_preview: Button
var _weather_modules_inspector: EditorInspectorPlugin
var _live_weather_debugger := LiveWeatherDebugger.new()
var _preview_rig: DynamicSky
var _refresh_queued := false


func _enter_tree() -> void:
	_weather_modules_inspector = WeatherModulesInspector.new()
	add_inspector_plugin(_weather_modules_inspector)
	add_debugger_plugin(_live_weather_debugger)
	add_tool_menu_item(ADD_SKY_MENU, _add_dynamic_sky)
	add_tool_menu_item(OPEN_DEMO_MENU, _open_demo)
	add_tool_menu_item(OPEN_COMPARISON_MENU, _open_comparison)
	_weather_preview = Button.new()
	_weather_preview.text = "Weather Preview"
	_weather_preview.tooltip_text = "Show live weather and surface coverage from the scene's starting weather."
	_weather_preview.toggle_mode = true
	_weather_preview.button_pressed = true
	_weather_preview.hide()
	_weather_preview.toggled.connect(_on_weather_preview_toggled)
	add_control_to_container(CONTAINER_SPATIAL_EDITOR_MENU, _weather_preview)
	scene_changed.connect(_queue_preview_refresh.unbind(1))
	get_tree().tree_changed.connect(_queue_preview_refresh)
	get_undo_redo().version_changed.connect(_refresh_edited_sky)
	set_process(false)
	_queue_preview_refresh()


func _exit_tree() -> void:
	remove_inspector_plugin(_weather_modules_inspector)
	_live_weather_debugger.watch(null, null)
	remove_debugger_plugin(_live_weather_debugger)
	remove_tool_menu_item(ADD_SKY_MENU)
	remove_tool_menu_item(OPEN_DEMO_MENU)
	remove_tool_menu_item(OPEN_COMPARISON_MENU)
	scene_changed.disconnect(_queue_preview_refresh.unbind(1))
	get_tree().tree_changed.disconnect(_queue_preview_refresh)
	get_undo_redo().version_changed.disconnect(_refresh_edited_sky)
	set_process(false)
	if is_instance_valid(_preview_rig):
		_preview_rig.end_editor_weather_preview()
	remove_control_from_container(CONTAINER_SPATIAL_EDITOR_MENU, _weather_preview)
	_weather_preview.queue_free()
	_weather_preview = null


func _process(delta: float) -> void:
	if not is_instance_valid(_preview_rig) or not _preview_rig.is_inside_tree():
		return
	var viewport := EditorInterface.get_editor_viewport_3d()
	if _weather_preview.is_visible_in_tree() and viewport != null:
		var camera := viewport.get_camera_3d()
		if camera != null and camera.get_world_3d() == _preview_rig.get_world_3d():
			_preview_rig.update_editor_weather_preview(camera, delta, EditorInterface.get_edited_scene_root())
			return
	_preview_rig.end_editor_weather_preview()


func _queue_preview_refresh() -> void:
	if not _refresh_queued:
		_refresh_queued = true
		_refresh_preview_rig.call_deferred()


func _refresh_edited_sky() -> void:
	if is_instance_valid(_preview_rig) and _preview_rig.is_inside_tree():
		_preview_rig.refresh_editor_sky_authoring.call_deferred()


func _refresh_preview_rig() -> void:
	_refresh_queued = false
	if not is_instance_valid(_weather_preview):
		return
	var scene_root := EditorInterface.get_edited_scene_root()
	var next_rig := scene_root as DynamicSky
	if next_rig == null and scene_root != null:
		for node in scene_root.find_children("*", "Node3D", true, false):
			if node is DynamicSky:
				next_rig = node
				break
	if _preview_rig != next_rig:
		if is_instance_valid(_preview_rig):
			_preview_rig.end_editor_weather_preview()
		_preview_rig = next_rig
		_refresh_edited_sky()
	_live_weather_debugger.watch(scene_root, _preview_rig)
	_weather_preview.visible = _preview_rig != null
	set_process(_preview_rig != null and _weather_preview.button_pressed)


func _on_weather_preview_toggled(enabled: bool) -> void:
	if not is_instance_valid(_preview_rig):
		return
	set_process(enabled)
	if not enabled:
		_preview_rig.end_editor_weather_preview()


func _add_dynamic_sky() -> void:
	var scene_root := EditorInterface.get_edited_scene_root() as Node3D
	if scene_root == null:
		EditorInterface.get_editor_toaster().push_toast(
			"Open a scene with a Node3D root to add Dynamic Sky.",
			EditorToaster.SEVERITY_WARNING,
		)
		return
	if (
		scene_root is DirectionalLight3D
		or not scene_root.find_children("*", "WorldEnvironment", true, false).is_empty()
		or not scene_root.find_children("*", "DirectionalLight3D", true, false).is_empty()
	):
		EditorInterface.get_editor_toaster().push_toast(
			"This scene already has a world environment or directional light.",
			EditorToaster.SEVERITY_WARNING,
		)
		return

	var sky_scene := load(SKY_SCENE_PATH) as PackedScene
	if sky_scene == null:
		EditorInterface.get_editor_toaster().push_toast(
			"The Dynamic Sky scene could not be loaded.",
			EditorToaster.SEVERITY_ERROR,
		)
		return

	var sky := sky_scene.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	var selection := EditorInterface.get_selection()
	var undo_redo := get_undo_redo()
	undo_redo.create_action(ADD_SKY_MENU, UndoRedo.MERGE_DISABLE, scene_root)
	undo_redo.add_do_method(scene_root, "add_child", sky, true)
	undo_redo.add_do_method(sky, "set_owner", scene_root)
	undo_redo.add_do_method(selection, "clear")
	undo_redo.add_do_method(selection, "add_node", sky)
	undo_redo.add_do_reference(sky)
	undo_redo.add_undo_method(scene_root, "remove_child", sky)
	undo_redo.commit_action()


func _open_demo() -> void:
	EditorInterface.open_scene_from_path(DEMO_SCENE_PATH)


func _open_comparison() -> void:
	EditorInterface.open_scene_from_path(COMPARISON_SCENE_PATH)
