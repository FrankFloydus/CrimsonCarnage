@tool
extends Node
## Gives native water surfaces a transient weather receiver when a scene does not supply one.

const WATER_WEATHER_SCENE = preload("res://world/environment/water_fx/water_weather.tscn")
const WaterWeather = preload("res://world/environment/water_fx/water_weather.gd")
const AUTOMATIC_TARGET := &"_water_weather_target"
const CLAIM_UPDATE_INTERVAL := 0.1

var _edited_scene: Node
var _editor_registry := false
var _scene_tree: SceneTree
var _targets: Dictionary[int, Node3D]
var _manual: Dictionary[int, WaterWeather]
var _automatic: Dictionary[int, WaterWeather]
var _claimed: Dictionary[int, bool]
var _rescan_pending := true
var _reconcile_pending := false
var _claim_elapsed := 0.0


func _enter_tree() -> void:
	if Engine.is_editor_hint() and not _editor_registry:
		# Godot can instantiate tool autoloads in the editor. The Terrain editor activates the subscription for the edited scene.
		set_process(false)
		return
	_scene_tree = get_tree()
	_scene_tree.node_added.connect(_on_node_added)
	_scene_tree.node_removed.connect(_on_node_removed)
	_rescan_pending = true
	_queue_reconcile()


func _exit_tree() -> void:
	if _scene_tree == null:
		return
	_scene_tree.node_added.disconnect(_on_node_added)
	_scene_tree.node_removed.disconnect(_on_node_removed)
	_scene_tree = null
	for receiver in _automatic.values():
		if is_instance_valid(receiver):
			receiver.set_process(false)
			receiver.queue_free()
	_targets.clear()
	_manual.clear()
	_automatic.clear()
	_claimed.clear()
	_reconcile_pending = false


## Limits an editor registry to the currently edited scene, including its authored subviewports.
func set_edited_scene(scene: Node) -> void:
	_editor_registry = true
	if _edited_scene == scene:
		return
	_edited_scene = scene
	_rescan_pending = true
	_queue_reconcile()


func _process(delta: float) -> void:
	_claim_elapsed += delta
	if _claim_elapsed < CLAIM_UPDATE_INTERVAL:
		return
	_claim_elapsed = 0.0
	# Explicit receiver targets can change through the Inspector or through gameplay.
	# Only check tracked receivers here. SceneTree notifications find new nodes.
	var next_claims := _collect_claims()
	if next_claims != _claimed:
		_claimed = next_claims
		_queue_reconcile()


func _on_node_added(node: Node) -> void:
	if _in_scope(node) and _track(node):
		_queue_reconcile()


func _on_node_removed(node: Node) -> void:
	var identifier := node.get_instance_id()
	var removed_target := _targets.erase(identifier)
	var removed_manual := _manual.erase(identifier)
	if node.has_meta(AUTOMATIC_TARGET):
		var target_id: int = node.get_meta(AUTOMATIC_TARGET)
		if _automatic.get(target_id) == node:
			_queue_reconcile()
	if removed_target or removed_manual:
		_queue_reconcile()


func _in_scope(node: Node) -> bool:
	return (
		is_instance_valid(node) and node.is_inside_tree() and not node.is_queued_for_deletion()
		and (
			not Engine.is_editor_hint()
			or (is_instance_valid(_edited_scene) and (_edited_scene == node or _edited_scene.is_ancestor_of(node)))
		)
	)


func _track(node: Node) -> bool:
	if node is Terrain or node is River:
		_targets[node.get_instance_id()] = node
		return true
	if node is WaterWeather and not node.has_meta(AUTOMATIC_TARGET):
		_manual[node.get_instance_id()] = node
		return true
	return false


func _queue_reconcile() -> void:
	if _scene_tree == null or _reconcile_pending:
		return
	_reconcile_pending = true
	_reconcile.call_deferred()


func _scan_active_scene() -> void:
	_targets.clear()
	_manual.clear()
	var root: Node = _edited_scene if Engine.is_editor_hint() else _scene_tree.root
	if not _in_scope(root):
		return
	var pending: Array[Node] = [root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		_track(node)
		pending.append_array(node.get_children(true))


func _collect_claims() -> Dictionary[int, bool]:
	var claimed: Dictionary[int, bool]
	for receiver in _manual.values():
		if not _in_scope(receiver):
			continue
		var target: Node3D = receiver.water if is_instance_valid(receiver.water) else receiver.get_parent_node_3d()
		if target != null and target.has_method(&"get_river_surface"):
			target = target.call(&"get_river_surface") as River
		if _in_scope(target) and receiver.get_world_3d() == target.get_world_3d():
			# A deliberately disabled authored receiver also takes precedence.
			claimed[target.get_instance_id()] = true
	return claimed


func _reconcile() -> void:
	_reconcile_pending = false
	if _scene_tree == null:
		return
	if _rescan_pending:
		_rescan_pending = false
		_scan_active_scene()
	_claimed = _collect_claims()
	for identifier in _automatic.keys():
		var target: Node3D = _targets.get(identifier)
		var receiver := _automatic[identifier]
		if _claimed.has(identifier) or not _in_scope(target) or not _in_scope(receiver) or receiver.get_parent() != target:
			_remove_automatic(identifier)
	for identifier in _targets:
		var target := _targets[identifier]
		if not _in_scope(target) or _claimed.has(identifier) or is_instance_valid(_automatic.get(identifier)):
			continue
		var receiver := WATER_WEATHER_SCENE.instantiate() as WaterWeather
		receiver.set_meta(AUTOMATIC_TARGET, identifier)
		_automatic[identifier] = receiver
		target.add_child(receiver, false, Node.INTERNAL_MODE_BACK)
	set_process(not _manual.is_empty())


func _remove_automatic(identifier: int) -> void:
	var receiver: WaterWeather = _automatic[identifier]
	_automatic.erase(identifier)
	if not is_instance_valid(receiver):
		return
	receiver.set_process(false)
	var parent := receiver.get_parent()
	if parent != null:
		parent.remove_child(receiver)
	receiver.queue_free()
