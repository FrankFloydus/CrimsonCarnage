@tool
extends RefCounted
## Keeps the native weather material conversions scoped to the current runtime or editor binding.

const MaterialSlot = preload("res://addons/dynamic_sky/surfaces/weather_material_slot.gd")

var _slots: Dictionary[int, Dictionary]
var _last_hour := NAN


func refresh(
	geometry: GeometryInstance3D, catalog: DynamicSkyDepositCatalog, allow_weather: bool, hour: float,
) -> void:
	var id := geometry.get_instance_id()
	var slots: Dictionary = _slots.get(id, {})
	var next: Dictionary[int, RefCounted] = {}
	var user := get_instance_id()
	var indices: Array[int] = []
	if geometry.material_override != null:
		indices.append(MaterialSlot.WHOLE_OVERRIDE)
	elif geometry is MeshInstance3D and geometry.mesh != null:
		for index in geometry.mesh.get_surface_count():
			indices.append(index)
	for index in indices:
		var slot := slots.get(index) as RefCounted
		if slot != null:
			if slot.is_current() and slot.sync_standard(catalog, allow_weather, hour):
				next[index] = slot
				continue
			slot.release(user)
			slots.erase(index)
		slot = MaterialSlot.acquire_standard(geometry, index, user, catalog, allow_weather, hour)
		if slot != null:
			next[index] = slot
	for index in slots:
		if not next.has(index):
			slots[index].release(user)
	if next.is_empty():
		_slots.erase(id)
	else:
		_slots[id] = next


func apply_time(hour: float) -> void:
	if _last_hour == hour:
		return
	_last_hour = hour
	for slots in _slots.values():
		for slot: RefCounted in slots.values():
			slot.apply_time_style(hour)


func release_geometry(id: int) -> void:
	var slots: Dictionary = _slots.get(id, {})
	for slot: RefCounted in slots.values():
		slot.release(get_instance_id())
	_slots.erase(id)


func prune(visited: Dictionary[int, bool]) -> void:
	for id in _slots.keys():
		if not visited.has(id):
			release_geometry(id)


func clear() -> void:
	for id in _slots.keys():
		release_geometry(id)
	_last_hour = NAN
