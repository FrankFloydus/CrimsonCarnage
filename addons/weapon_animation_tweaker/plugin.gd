@tool
extends EditorPlugin

const Workspace = preload("fps_authoring/authoring_workspace.gd")
const WORKSPACE_SCENE := preload("fps_authoring/authoring_workspace.tscn")
const WINDOW_TITLE := "Weapon Animation Tweaker"
const INITIAL_SIZE := Vector2i(1400, 850)

var _window: Window
var _workspace: Workspace
var _opened := false


func _enter_tree() -> void:
	_workspace = WORKSPACE_SCENE.instantiate() as Workspace
	_window = Window.new()
	_window.hide()
	_window.name = "WeaponAnimationTweakerWindow"
	_window.title = WINDOW_TITLE
	_window.force_native = true
	_window.wrap_controls = true
	_window.add_child(_workspace)
	_workspace.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_window.close_requested.connect(_window.hide)
	EditorInterface.get_base_control().add_child(_window)
	add_tool_menu_item(WINDOW_TITLE, _open_workspace)


func _exit_tree() -> void:
	remove_tool_menu_item(WINDOW_TITLE)
	_window.queue_free()


func _open_workspace() -> void:
	if not _opened:
		_opened = true
		_window.popup_centered_clamped(INITIAL_SIZE, 0.95)
	else:
		_window.show()
	_window.grab_focus()


func _get_unsaved_status(for_scene: String) -> String:
	if for_scene.is_empty() and is_instance_valid(_workspace) and _workspace.has_library_changes():
		return "The PlayerArms animation library has unsaved changes."
	return ""


func _save_external_data() -> void:
	if is_instance_valid(_workspace) and _workspace.has_library_changes():
		_workspace.save_library()
