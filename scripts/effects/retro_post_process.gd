@tool
extends ColorRect

var _screen_is_linear := false


func _ready() -> void:
	var supports_hdr_2d := RenderingServer.get_current_rendering_method() != &"gl_compatibility"
	set_process(supports_hdr_2d)
	if supports_hdr_2d:
		_update_screen_encoding()


func _process(_delta: float) -> void:
	_update_screen_encoding()


func _update_screen_encoding() -> void:
	var linear := get_viewport().use_hdr_2d
	if linear != _screen_is_linear:
		_screen_is_linear = linear
		set_instance_shader_parameter(&"screen_is_linear", linear)
