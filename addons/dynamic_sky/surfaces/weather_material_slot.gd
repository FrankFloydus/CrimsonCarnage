@tool
extends RefCounted
## Shares one transient ShaderMaterial per effective geometry slot across weather effects.

const WHOLE_OVERRIDE := -1
const StandardAdapter = preload("res://addons/dynamic_sky/surfaces/weather_standard_material.gd")
const TimeStyle = preload("res://addons/dynamic_sky/surfaces/material_time_style.gd")

static var _standard_slots: Dictionary[int, Dictionary]

var authored: ShaderMaterial
var local: ShaderMaterial
var _geometry: WeakRef
var _geometry_id: int
var _mesh: Mesh
var _index: int
var _previous: Material
var _users: Dictionary[int, bool]
var _standard_source: StandardMaterial3D
var _standard_owner: int


static func get_authored(geometry: MeshInstance3D, index: int) -> ShaderMaterial:
	if not _can_use(geometry, index):
		return null
	var slot := _get_registered(geometry, index)
	if slot != null:
		if slot.is_current() and not slot._users.is_empty():
			return slot.authored
		slot._restore()
	return _get_dry_material(geometry, index) as ShaderMaterial


static func acquire(geometry: MeshInstance3D, index: int, user: int) -> RefCounted:
	var material := get_authored(geometry, index)
	if material == null:
		return null
	var slot := _get_registered(geometry, index)
	if slot == null:
		# Load self by script path to keep this internal helper out of the global class list.
		slot = load("res://addons/dynamic_sky/surfaces/weather_material_slot.gd").new()
		slot._geometry = weakref(geometry)
		slot._mesh = geometry.mesh
		slot._index = index
		slot._previous = _get_assignment(geometry, index)
		slot.authored = material
		slot.local = material.duplicate() as ShaderMaterial
		geometry.set_meta(_key(index), slot)
		_set_assignment(geometry, index, slot.local)
	slot._users[user] = true
	return slot


func is_current() -> bool:
	var geometry := _geometry.get_ref() as GeometryInstance3D
	if geometry == null or not _can_use(geometry, _index):
		return false
	if _standard_source != null:
		return (
			_get_registered(geometry, _index) == self
			and _get_dry_material(geometry, _index) == _standard_source
			and (_index == WHOLE_OVERRIDE or (geometry as MeshInstance3D).mesh == _mesh)
			and StandardAdapter.needs_render_material(_standard_source)
		)
	if _get_registered(geometry, _index) != self or _get_assignment(geometry, _index) != local:
		return false
	return _index == WHOLE_OVERRIDE or (
		(geometry as MeshInstance3D).mesh == _mesh and (_previous != null or _mesh.surface_get_material(_index) == authored)
	)


func release(user: int) -> void:
	_users.erase(user)
	if _users.is_empty() or (_standard_source != null and user == _standard_owner):
		_restore()


func _restore() -> void:
	if _standard_source != null:
		_restore_standard()
		return
	var geometry := _geometry.get_ref() as MeshInstance3D
	if geometry == null or _get_registered(geometry, _index) != self:
		return
	var indexed_assignment := _index >= 0 and _index < geometry.get_surface_override_material_count()
	var still_owned := (_index == WHOLE_OVERRIDE or indexed_assignment) and _get_assignment(geometry, _index) == local
	if still_owned and indexed_assignment and geometry.mesh == null:
		# Godot retains indexed assignments while the mesh RID is empty, but cannot set one.
		if not geometry.property_list_changed.is_connected(_restore_after_mesh_change):
			geometry.property_list_changed.connect(_restore_after_mesh_change)
		return
	if geometry.property_list_changed.is_connected(_restore_after_mesh_change):
		geometry.property_list_changed.disconnect(_restore_after_mesh_change)
	geometry.remove_meta(_key(_index))
	if still_owned:
		_set_assignment(geometry, _index, _previous)


func _restore_after_mesh_change() -> void:
	_restore()


static func _can_use(geometry: GeometryInstance3D, index: int) -> bool:
	return index == WHOLE_OVERRIDE or (
		geometry is MeshInstance3D and geometry.material_override == null and geometry.mesh != null
		and index >= 0 and index < geometry.mesh.get_surface_count()
	)


static func _get_assignment(geometry: GeometryInstance3D, index: int) -> Material:
	return geometry.material_override if index == WHOLE_OVERRIDE else (geometry as MeshInstance3D).get_surface_override_material(index)


static func _get_dry_material(geometry: GeometryInstance3D, index: int) -> Material:
	return geometry.material_override if index == WHOLE_OVERRIDE else (geometry as MeshInstance3D).get_active_material(index)


## Returns the material rendered for a native weather slot, or the user's ordinary assignment.
static func get_effective(geometry: GeometryInstance3D, index: int) -> Material:
	var slot := _get_registered(geometry, index)
	if slot != null and slot._standard_source != null and slot.is_current():
		return slot.local
	return _get_dry_material(geometry, index)


static func _set_assignment(geometry: GeometryInstance3D, index: int, material: Material) -> void:
	if index == WHOLE_OVERRIDE:
		geometry.material_override = material
	else:
		(geometry as MeshInstance3D).set_surface_override_material(index, material)


static func _get_registered(geometry: GeometryInstance3D, index: int) -> RefCounted:
	var slots: Dictionary = _standard_slots.get(geometry.get_instance_id(), {})
	if slots.has(index):
		return slots[index]
	var key := _key(index)
	return geometry.get_meta(key) as RefCounted if geometry.has_meta(key) else null


static func _key(index: int) -> StringName:
	return &"_dynamic_sky_weather_material_slot_override" if index == WHOLE_OVERRIDE else StringName("_dynamic_sky_weather_material_slot_%d" % index)


## Uses a renderer assignment so the node's serialized material slot keeps the StandardMaterial3D.
static func acquire_standard(
	geometry: GeometryInstance3D, index: int, user: int, catalog: DynamicSkyDepositCatalog,
	allow_weather: bool, hour: float,
) -> RefCounted:
	if not _can_use(geometry, index):
		return null
	var source := _get_dry_material(geometry, index) as StandardMaterial3D
	if not _needs_standard_slot(source, allow_weather):
		return null
	var previous := _get_registered(geometry, index)
	if previous != null:
		if previous.is_current():
			return previous if previous._standard_owner == user else null
		previous._restore()

	var material := StandardAdapter.create_render_material(source, catalog)
	if material == null:
		return null
	var slot: RefCounted = load("res://addons/dynamic_sky/surfaces/weather_material_slot.gd").new()
	slot._geometry = weakref(geometry)
	slot._geometry_id = geometry.get_instance_id()
	slot._mesh = (geometry as MeshInstance3D).mesh if geometry is MeshInstance3D else null
	slot._index = index
	slot._standard_source = source
	slot._standard_owner = user
	slot.authored = material
	slot.local = material.duplicate() as ShaderMaterial
	slot._users[user] = true
	if not _standard_slots.has(slot._geometry_id):
		_standard_slots[slot._geometry_id] = {}
	_standard_slots[slot._geometry_id][index] = slot
	geometry.tree_exiting.connect(slot._restore_standard)
	slot._set_standard_weather_enabled(allow_weather)
	slot.apply_time_style(hour)
	_set_renderer_assignment(geometry, index, slot.local)
	return slot


## Updates only the StandardMaterial and deposit inputs, leaving active weather fields on the render copy.
func sync_standard(catalog: DynamicSkyDepositCatalog, allow_weather: bool, hour: float) -> bool:
	if (
		not _needs_standard_slot(_standard_source, allow_weather)
		or not StandardAdapter.sync_render_material(_standard_source, local, catalog)
	):
		return false
	# Radial and rain overlays need only the unmodified shader and weather marker.
	if authored.shader != local.shader:
		authored.shader = local.shader
	_set_standard_weather_enabled(allow_weather)
	apply_time_style(hour)
	# Assigning the same authored material again can reset its renderer slot.
	_set_renderer_assignment(_geometry.get_ref() as GeometryInstance3D, _index, local)
	return true


func apply_time_style(hour: float) -> void:
	if _standard_source != null:
		TimeStyle.apply_to(_standard_source, local, hour)


func _set_standard_weather_enabled(allow_weather: bool) -> void:
	var enabled := allow_weather and bool(_standard_source.get(&"weather_enabled"))
	for material in [authored, local]:
		if material.get_shader_parameter(&"dynamic_sky_weather_enabled") != enabled:
			material.set_shader_parameter(&"dynamic_sky_weather_enabled", enabled)


static func _needs_standard_slot(source: StandardMaterial3D, allow_weather: bool) -> bool:
	return StandardAdapter.needs_render_material(source) and (
		allow_weather or source.get(&"time_of_day_style") != null
	)


func _restore_standard() -> void:
	var slots: Dictionary = _standard_slots.get(_geometry_id, {})
	if slots.get(_index) != self:
		return
	slots.erase(_index)
	if slots.is_empty():
		_standard_slots.erase(_geometry_id)
	var geometry := _geometry.get_ref() as GeometryInstance3D
	if geometry == null:
		return
	if geometry.tree_exiting.is_connected(_restore_standard):
		geometry.tree_exiting.disconnect(_restore_standard)
	var mesh_instance := geometry as MeshInstance3D
	var indexed_assignment := mesh_instance != null and mesh_instance.mesh != null and (
		_index >= 0 and _index < mesh_instance.mesh.get_surface_count()
	)
	if _index == WHOLE_OVERRIDE or indexed_assignment:
		_set_renderer_assignment(geometry, _index, _get_assignment(geometry, _index))


static func _set_renderer_assignment(geometry: GeometryInstance3D, index: int, material: Material) -> void:
	var rid := material.get_rid() if material != null else RID()
	if index == WHOLE_OVERRIDE:
		RenderingServer.instance_geometry_set_material_override(geometry.get_instance(), rid)
	else:
		RenderingServer.instance_set_surface_override_material(geometry.get_instance(), index, rid)
