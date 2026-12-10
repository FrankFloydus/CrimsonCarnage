@tool
extends Tree
## Lists the rig's pose handles and the source skeleton in their own hierarchies.

signal controls_selected(controls: Array[Node3D], active: Node3D)
signal bone_selected(index: int)

const FingerControl = preload("res://scripts/player/arm_finger_control.gd")

var skeleton: Skeleton3D

var _control_items: Dictionary[Node3D, TreeItem] = {}
var _node_items: Dictionary[Node, TreeItem] = {}
var _bone_controls: Dictionary[int, Array] = {}
var _syncing_selection := false
var _selection_queued := false
var _mouse_item: TreeItem
var _active_control: Node3D


## Format an authored node name while preserving the literal side suffix.
static func format_node_name(node_name: String) -> String:
	var side := node_name.right(2)
	if side in ["_L", "_R"]:
		return node_name.trim_suffix(side).capitalize() + side
	return node_name.capitalize()


func _ready() -> void:
	select_mode = Tree.SELECT_MULTI
	multi_selected.connect(_queue_selection.unbind(3))
	cell_selected.connect(_queue_selection)
	item_mouse_selected.connect(_queue_selection.unbind(2))
	gui_input.connect(_capture_mouse_item)
	nothing_selected.connect(_on_empty_clicked)


## Fill both branches from the preview rig instance and its registered controls.
func setup(rig: Node3D, controls: Array[Node3D], labels: PackedStringArray) -> void:
	_selection_queued = false
	_mouse_item = null
	_active_control = null
	clear()
	_control_items.clear()
	_node_items.clear()
	_bone_controls.clear()
	hide_root = true
	var root := create_item()
	var control_branch := _add_row(root, "Controls")
	control_branch.set_selectable(0, false)
	_node_items[rig] = control_branch
	var control_root := rig.get_node_or_null(^"Controls")
	if control_root:
		_node_items[control_root] = control_branch

	for index in controls.size():
		var control := controls[index]
		var item := _add_row(control_branch, "Hand Controls") if control == rig else _node_item(control)
		var label := labels[index] if index < labels.size() else format_node_name(String(control.name))
		if control != rig and not label.is_empty():
			item.set_text(0, label.get_slice(" · ", 1) if " · " in label else label)
		item.set_metadata(0, control)
		item.set_selectable(0, true)
		item.set_tooltip_text(0, String(rig.get_path_to(control)))
		_control_items[control] = item

	skeleton = rig.find_child("Skeleton3D", true, false) as Skeleton3D
	if skeleton:
		_add_skeleton(root)
		_map_bone_controls(controls)


## Match the viewport selection while preserving selected bone rows for the same controls.
func set_selected_controls(controls: Array[Node3D], active: Node3D) -> void:
	if _syncing_selection:
		return
	_selection_queued = false
	_mouse_item = null
	_active_control = active
	var previous_cursor := get_selected()
	var active_item: TreeItem
	var represented: Dictionary[Node3D, bool] = {}
	var item := get_next_selected(null)
	while item:
		var next := get_next_selected(item)
		var control := _control_for_item(item)
		if control and control in controls:
			represented[control] = true
			if control == active and (active_item == null or item == previous_cursor):
				active_item = item
		else:
			item.deselect(0)
		item = next

	for control in controls:
		if not represented.has(control) and _control_items.has(control):
			item = _control_items[control]
			_expand_ancestors(item)
			item.select(0, false)
			if control == active:
				active_item = item

	if active_item:
		_expand_ancestors(active_item)
		active_item.select(0)
		if active_item != previous_cursor:
			_scroll_to_cursor.call_deferred()
	elif represented.is_empty() and controls.is_empty():
		deselect_all()


func _expand_ancestors(item: TreeItem) -> void:
	var ancestor := item.get_parent()
	while ancestor:
		ancestor.collapsed = false
		ancestor = ancestor.get_parent()


func _scroll_to_cursor() -> void:
	var cursor := get_selected()
	if cursor and cursor.is_selected(0):
		scroll_to_item(cursor)


## Return the handle for a driven bone, preferring the currently visible arm mode.
func control_for_bone(index: int) -> Node3D:
	var controls: Array = _bone_controls.get(index, [])
	for control: Node3D in controls:
		if control.is_visible_in_tree():
			return control
	return controls.front() if not controls.is_empty() else null


func _node_item(node: Node) -> TreeItem:
	if _node_items.has(node):
		return _node_items[node]
	var parent := _node_item(node.get_parent())
	if node is BoneAttachment3D or node.name == &"GripSpace" or node.has_meta(&"_finger_joint_frame"):
		return parent
	var item := _add_row(parent, format_node_name(String(node.name)))
	item.set_selectable(0, false)
	item.collapsed = true
	_node_items[node] = item
	return item


func _add_skeleton(root: TreeItem) -> void:
	var branch := _add_row(root, "Skeleton")
	branch.set_selectable(0, false)
	branch.collapsed = true
	var items: Array[TreeItem] = []
	for index in skeleton.get_bone_count():
		var parent_index := skeleton.get_bone_parent(index)
		var parent := branch if parent_index == -1 else items[parent_index]
		var item := _add_row(parent, skeleton.get_bone_name(index))
		item.set_metadata(0, index)
		items.append(item)


func _map_bone_controls(controls: Array[Node3D]) -> void:
	for control in controls:
		if control is FingerControl:
			_register_bone_control(skeleton.find_bone(control.bone_name), control)
	for modifier in skeleton.get_children():
		if modifier is CopyTransformModifier3D:
			for index in modifier.setting_count:
				if modifier.get_reference_type(index) == BoneConstraint3D.REFERENCE_TYPE_NODE:
					var control := modifier.get_node_or_null(modifier.get_reference_node(index)) as Node3D
					_register_bone_control(modifier.get_apply_bone(index), control)
		elif modifier is TwoBoneIK3D:
			for index in modifier.setting_count:
				var target := modifier.get_node_or_null(modifier.get_target_node(index)) as Node3D
				var pole := modifier.get_node_or_null(modifier.get_pole_node(index)) as Node3D
				_register_bone_control(modifier.get_root_bone(index), target)
				_register_bone_control(modifier.get_middle_bone(index), pole)
				_register_bone_control(modifier.get_end_bone(index), target)


func _register_bone_control(index: int, control: Node3D) -> void:
	if index < 0 or not _control_items.has(control):
		return
	var controls := _bone_controls.get_or_add(index, []) as Array
	if control not in controls:
		controls.append(control)


func _add_row(parent: TreeItem, label: String) -> TreeItem:
	var item := create_item(parent)
	item.set_text(0, label)
	return item


func _control_for_item(item: TreeItem) -> Node3D:
	var metadata: Variant = item.get_metadata(0)
	if metadata is Node3D:
		return metadata
	if metadata is int:
		return control_for_bone(metadata)
	return null


func _capture_mouse_item(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_mouse_item = get_item_at_position(event.position)
	elif event is InputEventKey:
		_mouse_item = null


func _on_empty_clicked() -> void:
	deselect_all()
	_queue_selection()


func _queue_selection() -> void:
	if _syncing_selection or _selection_queued:
		return
	# A range selection emits per-row signals while the Tree is updating its cursor.
	_selection_queued = true
	_emit_selection.call_deferred()


func _emit_selection() -> void:
	if not _selection_queued:
		return
	_selection_queued = false
	var cursor := _mouse_item if _mouse_item and _mouse_item.is_selected(0) else get_selected()
	_mouse_item = null
	var controls: Array[Node3D] = []
	var item := get_next_selected(null)
	while item:
		var control := _control_for_item(item)
		if control and control not in controls:
			controls.append(control)
		item = get_next_selected(item)

	var active: Node3D
	var raw_bone := -1
	if cursor and cursor.is_selected(0):
		active = _control_for_item(cursor)
		var metadata: Variant = cursor.get_metadata(0)
		if not active and metadata is int:
			raw_bone = metadata
	if not active and not controls.is_empty():
		active = _active_control if _active_control in controls else controls.back()

	_active_control = active
	_syncing_selection = true
	controls_selected.emit(controls, active)
	if raw_bone != -1 and controls.is_empty():
		bone_selected.emit(raw_bone)
	_syncing_selection = false
