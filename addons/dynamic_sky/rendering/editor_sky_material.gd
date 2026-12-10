@tool
extends RefCounted
## Gives the editor a render-only material while keeping the Sky resource's authored material intact.

const PARAMETER_PREFIX := "shader_parameter/"

var _sky: Sky
var _authored_material: ShaderMaterial
var _authored_shader: Shader
var _preview_material: ShaderMaterial
var _authored_values: Dictionary[StringName, Variant] = {}


## Binds an unsaved material copy to the renderer. The original shader and textures remain shared.
func bind(sky: Sky, author_material: ShaderMaterial) -> ShaderMaterial:
	if not Engine.is_editor_hint():
		return null
	if _preview_material != null and _sky == sky and _authored_material == author_material and not requires_rebind():
		return _preview_material
	clear()
	if sky == null or author_material == null or sky.sky_material != author_material or author_material.shader == null:
		return null

	_sky = sky
	_authored_material = author_material
	_authored_shader = author_material.shader
	_preview_material = author_material.duplicate() as ShaderMaterial
	_authored_values = _read_authored_values()
	RenderingServer.sky_set_material(_sky.get_rid(), _preview_material.get_rid())
	return _preview_material


## Detects a replaced material or shader before a refresh reads the old parameter layout.
func requires_rebind() -> bool:
	return _preview_material != null and (
		_sky.sky_material != _authored_material or _authored_material.shader != _authored_shader
	)


## Returns new base values from authored edits. Removed uniforms return null so old overrides can be reset.
func refresh() -> Dictionary[StringName, Variant]:
	var changed: Dictionary[StringName, Variant] = {}
	if _preview_material == null or requires_rebind():
		return changed

	var current := _read_authored_values()
	for parameter in current:
		if not _authored_values.has(parameter) or current[parameter] != _authored_values[parameter]:
			changed[parameter] = current[parameter]
	for parameter in _authored_values:
		if not current.has(parameter):
			changed[parameter] = null
	_authored_values = current
	return changed


## Restores the currently authored material before releasing the temporary renderer material.
func clear() -> void:
	if _sky != null and _preview_material != null:
		var current := _sky.sky_material
		RenderingServer.sky_set_material(_sky.get_rid(), current.get_rid() if current != null else RID())
	_preview_material = null
	_sky = null
	_authored_material = null
	_authored_shader = null
	_authored_values.clear()


func _read_authored_values() -> Dictionary[StringName, Variant]:
	var values: Dictionary[StringName, Variant] = {}
	for property in _authored_material.get_property_list():
		var path: String = property.name
		if path.begins_with(PARAMETER_PREFIX):
			var name := StringName(path.trim_prefix(PARAMETER_PREFIX))
			values[name] = _authored_material.get_shader_parameter(name)
	return values
