@tool
extends Node3D

const ArmRigControl = preload("res://scripts/player/arm_rig_control.gd")
const ArmHandControl = preload("res://scripts/player/arm_hand_control.gd")
const _CATALOG: ArmsPresetCatalog = preload("res://materials/player/arms_preset_catalog.tres")
const _BASE_MATERIAL: ShaderMaterial = preload("res://materials/player/arms_skin.tres")
const _NAIL_MASK: Texture2D = preload("res://materials/player/textures/skin/nail_mask.png")
const _METAHUMAN_SHADER: Shader = preload("res://materials/player/metahuman_arms_skin.gdshader")
const _TEXTURES := "res://materials/player/textures/"
const _NAIL_CUSTOM_MODE := 2
const _LEFT_HAND := ^"Controls/LeftArm/WristFollower"
const _RIGHT_HAND := ^"Controls/RightArm/WristFollower"
const _MANNY_ATLAS_PROPERTIES: Array[StringName] = [
	&"skin_tone", &"nail_tone", &"custom_nail_color", &"nail_tint_strength",
	&"left_tattoo", &"left_scar", &"left_blood",
	&"right_tattoo", &"right_scar", &"right_blood",
]

# The root Inspector uses the same stored values as the original rig tracks.
@export_group("Arm Rig")
## Restore the arm rig and skeleton to their starting pose in one undoable action.
@export_tool_button("Reset Pose") var reset_pose: Callable = _reset_pose

@export_subgroup("Left Hand", "left_")
## Use IK hand and elbow targets or rotate the left arm's FK cuffs.
@export_custom(PROPERTY_HINT_ENUM, "IK,FK", PROPERTY_USAGE_EDITOR) var left_arm_mode: int:
	get:
		var arm := get_node_or_null(^"Controls/LeftArm") as ArmRigControl
		return arm.mode if arm else ArmRigControl.Mode.IK
	set(value):
		var arm := get_node_or_null(^"Controls/LeftArm") as ArmRigControl
		if arm:
			arm.mode = value
## Curl the left fingers from their authored pose (0) to full grip (1).
@export_custom(PROPERTY_HINT_RANGE, "0.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var left_grip: float:
	get:
		return _get_hand_value(_LEFT_HAND, &"grip")
	set(value):
		_set_hand_value(_LEFT_HAND, &"grip", value)
## Set the left Grip to 1 and retain the hand's individual joint rotations.
@export_tool_button("Make Fist") var left_make_fist: Callable = _make_fist.bind(&"left_grip")
## Bring the left thumb across the palm, from its authored pose (0) to full opposition (1).
@export_custom(PROPERTY_HINT_RANGE, "0.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var left_thumb_opposition: float:
	get:
		return _get_hand_value(_LEFT_HAND, &"thumb_opposition")
	set(value):
		_set_hand_value(_LEFT_HAND, &"thumb_opposition", value)
## Fan the four left fingers from their authored pose (0) to full spread (1).
@export_custom(PROPERTY_HINT_RANGE, "0.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var left_finger_spread: float:
	get:
		return _get_hand_value(_LEFT_HAND, &"finger_spread")
	set(value):
		_set_hand_value(_LEFT_HAND, &"finger_spread", value)
## Adjust the left thumb curl from Grip. Negative values open it and positive values curl it.
@export_custom(PROPERTY_HINT_RANGE, "-1.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var left_thumb_curl: float:
	get:
		return _get_hand_value(_LEFT_HAND, &"thumb_curl")
	set(value):
		_set_hand_value(_LEFT_HAND, &"thumb_curl", value)
## Adjust the left index curl from Grip. Negative values open it and positive values curl it.
@export_custom(PROPERTY_HINT_RANGE, "-1.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var left_index_curl: float:
	get:
		return _get_hand_value(_LEFT_HAND, &"index_curl")
	set(value):
		_set_hand_value(_LEFT_HAND, &"index_curl", value)
## Adjust the left middle curl from Grip. Negative values open it and positive values curl it.
@export_custom(PROPERTY_HINT_RANGE, "-1.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var left_middle_curl: float:
	get:
		return _get_hand_value(_LEFT_HAND, &"middle_curl")
	set(value):
		_set_hand_value(_LEFT_HAND, &"middle_curl", value)
## Adjust the left ring curl from Grip. Negative values open it and positive values curl it.
@export_custom(PROPERTY_HINT_RANGE, "-1.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var left_ring_curl: float:
	get:
		return _get_hand_value(_LEFT_HAND, &"ring_curl")
	set(value):
		_set_hand_value(_LEFT_HAND, &"ring_curl", value)
## Adjust the left pinky curl from Grip. Negative values open it and positive values curl it.
@export_custom(PROPERTY_HINT_RANGE, "-1.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var left_pinky_curl: float:
	get:
		return _get_hand_value(_LEFT_HAND, &"pinky_curl")
	set(value):
		_set_hand_value(_LEFT_HAND, &"pinky_curl", value)

@export_subgroup("Right Hand", "right_")
## Use IK hand and elbow targets or rotate the right arm's FK cuffs.
@export_custom(PROPERTY_HINT_ENUM, "IK,FK", PROPERTY_USAGE_EDITOR) var right_arm_mode: int:
	get:
		var arm := get_node_or_null(^"Controls/RightArm") as ArmRigControl
		return arm.mode if arm else ArmRigControl.Mode.IK
	set(value):
		var arm := get_node_or_null(^"Controls/RightArm") as ArmRigControl
		if arm:
			arm.mode = value
## Curl the right fingers from their authored pose (0) to full grip (1).
@export_custom(PROPERTY_HINT_RANGE, "0.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var right_grip: float:
	get:
		return _get_hand_value(_RIGHT_HAND, &"grip")
	set(value):
		_set_hand_value(_RIGHT_HAND, &"grip", value)
## Set the right Grip to 1 and retain the hand's individual joint rotations.
@export_tool_button("Make Fist") var right_make_fist: Callable = _make_fist.bind(&"right_grip")
## Bring the right thumb across the palm, from its authored pose (0) to full opposition (1).
@export_custom(PROPERTY_HINT_RANGE, "0.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var right_thumb_opposition: float:
	get:
		return _get_hand_value(_RIGHT_HAND, &"thumb_opposition")
	set(value):
		_set_hand_value(_RIGHT_HAND, &"thumb_opposition", value)
## Fan the four right fingers from their authored pose (0) to full spread (1).
@export_custom(PROPERTY_HINT_RANGE, "0.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var right_finger_spread: float:
	get:
		return _get_hand_value(_RIGHT_HAND, &"finger_spread")
	set(value):
		_set_hand_value(_RIGHT_HAND, &"finger_spread", value)
## Adjust the right thumb curl from Grip. Negative values open it and positive values curl it.
@export_custom(PROPERTY_HINT_RANGE, "-1.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var right_thumb_curl: float:
	get:
		return _get_hand_value(_RIGHT_HAND, &"thumb_curl")
	set(value):
		_set_hand_value(_RIGHT_HAND, &"thumb_curl", value)
## Adjust the right index curl from Grip. Negative values open it and positive values curl it.
@export_custom(PROPERTY_HINT_RANGE, "-1.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var right_index_curl: float:
	get:
		return _get_hand_value(_RIGHT_HAND, &"index_curl")
	set(value):
		_set_hand_value(_RIGHT_HAND, &"index_curl", value)
## Adjust the right middle curl from Grip. Negative values open it and positive values curl it.
@export_custom(PROPERTY_HINT_RANGE, "-1.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var right_middle_curl: float:
	get:
		return _get_hand_value(_RIGHT_HAND, &"middle_curl")
	set(value):
		_set_hand_value(_RIGHT_HAND, &"middle_curl", value)
## Adjust the right ring curl from Grip. Negative values open it and positive values curl it.
@export_custom(PROPERTY_HINT_RANGE, "-1.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var right_ring_curl: float:
	get:
		return _get_hand_value(_RIGHT_HAND, &"ring_curl")
	set(value):
		_set_hand_value(_RIGHT_HAND, &"ring_curl", value)
## Adjust the right pinky curl from Grip. Negative values open it and positive values curl it.
@export_custom(PROPERTY_HINT_RANGE, "-1.0,1.0,0.01", PROPERTY_USAGE_EDITOR) var right_pinky_curl: float:
	get:
		return _get_hand_value(_RIGHT_HAND, &"pinky_curl")
	set(value):
		_set_hand_value(_RIGHT_HAND, &"pinky_curl", value)

@export_group("")
## Skin albedo and scar pigment palette for both arms.
@export var skin_tone: int = 2:
	set(value):
		skin_tone = value
		_apply_skin_tone()

@export_group("Skin Surface")
## Skinned mesh relative to this rig. The material is instanced locally on this mesh.
@export_node_path("MeshInstance3D") var arms_mesh_path: NodePath = ^"Manny_Simple_Textured_Rig/Skeleton3D/SKM_Arms_Manny_Textured"
## Source skin for the assigned mesh. Manny's atlas material also enables its authored overlay presets.
@export var skin_material: ShaderMaterial = _BASE_MATERIAL:
	set(value):
		skin_material = value
		notify_property_list_changed()
		if is_node_ready():
			_apply_skin_material()
## Base skin and nail normal strength on both arms. 0 flattens the detail, 1 uses the authored relief, and 2 doubles its strength.
@export_range(0.0, 2.0, 0.01) var skin_normal_strength: float = 1.0:
	set(value):
		skin_normal_strength = value
		_apply_skin_surface()
## Base skin roughness on both arms. 0 is smooth, 1 uses the material's base roughness, and 2 is fully matte.
@export_range(0.0, 2.0, 0.01) var skin_roughness_strength: float = 1.0:
	set(value):
		skin_roughness_strength = value
		_apply_skin_surface()

@export_group("Nails")
## Nail color for both hands. Natural uses the color baked into the selected skin tone.
@export var nail_tone: int = 0:
	set(value):
		nail_tone = value
		notify_property_list_changed()
		_apply_nails()
## Nail color used by the Custom preset. Local highlights and shading are retained.
@export_color_no_alpha var custom_nail_color: Color = Color(0.55, 0.32, 0.34):
	set(value):
		custom_nail_color = value
		_apply_nails()
## How strongly the selected nail color blends with the original nail texture on both hands.
@export_range(0.0, 1.0, 0.01) var nail_tint_strength: float = 1.0:
	set(value):
		nail_tint_strength = value
		_apply_nails()

@export_group("Left Arm", "left_")
## Tattoo design for the left arm. None hides the ink.
@export var left_tattoo: int = 8:
	set(value):
		left_tattoo = value
		_apply_left()
## Scar design for the left arm. None hides the scar.
@export var left_scar: int = 0:
	set(value):
		left_scar = value
		_apply_left()
## Grime coverage for the left arm. Heavy reaches the forearm.
@export var left_grime: int = 0:
	set(value):
		left_grime = value
		notify_property_list_changed()
		_apply_left()
## Soil color for MetaHuman's left arm when its Grime preset is active.
@export_color_no_alpha var left_grime_tint: Color = Color(0.26, 0.195, 0.135):
	set(value):
		left_grime_tint = value
		_apply_left()
## Grime opacity on MetaHuman's left arm. 0 clears it and 1 uses the full mask.
@export_range(0.0, 1.0, 0.01) var left_grime_strength: float = 1.0:
	set(value):
		left_grime_strength = value
		_apply_left()
## Blood coverage for the left arm. Heavy reaches the forearm.
@export var left_blood: int = 0:
	set(value):
		left_blood = value
		_apply_left()

@export_group("Right Arm", "right_")
## Tattoo design for the right arm. None hides the ink.
@export var right_tattoo: int = 8:
	set(value):
		right_tattoo = value
		_apply_right()
## Scar design for the right arm. None hides the scar.
@export var right_scar: int = 0:
	set(value):
		right_scar = value
		_apply_right()
## Grime coverage for the right arm. Heavy reaches the forearm.
@export var right_grime: int = 0:
	set(value):
		right_grime = value
		notify_property_list_changed()
		_apply_right()
## Soil color for MetaHuman's right arm when its Grime preset is active.
@export_color_no_alpha var right_grime_tint: Color = Color(0.26, 0.195, 0.135):
	set(value):
		right_grime_tint = value
		_apply_right()
## Grime opacity on MetaHuman's right arm. 0 clears it and 1 uses the full mask.
@export_range(0.0, 1.0, 0.01) var right_grime_strength: float = 1.0:
	set(value):
		right_grime_strength = value
		_apply_right()
## Blood coverage for the right arm. Heavy reaches the forearm.
@export var right_blood: int = 0:
	set(value):
		right_blood = value
		_apply_right()

var _material: ShaderMaterial


func _ready() -> void:
	_apply_skin_material()


func _apply_skin_material() -> void:
	var arms_mesh := get_node_or_null(arms_mesh_path) as MeshInstance3D
	if arms_mesh == null:
		push_warning("Arms Appearance could not find a skinned mesh at %s." % arms_mesh_path)
		return
	if skin_material == null:
		_material = null
		arms_mesh.material_override = null
		return

	# Each scene instance owns its selected textures and shader parameters.
	_material = skin_material.duplicate() as ShaderMaterial
	_material.resource_local_to_scene = true
	_apply_skin_tone()
	_apply_skin_surface()
	_apply_nails()
	_apply_left()
	_apply_right()
	arms_mesh.material_override = _material


func _validate_property(property: Dictionary) -> void:
	if property.name in _MANNY_ATLAS_PROPERTIES and not _uses_manny_atlas():
		property.usage &= ~PROPERTY_USAGE_EDITOR
		return

	var entries: Array[Dictionary]
	match property.name:
		&"skin_tone":
			entries = _CATALOG.skin_tones
		&"nail_tone":
			entries = _CATALOG.nail_tones
		&"custom_nail_color":
			if _layer(_CATALOG.nail_tones, nail_tone)["mode"] != _NAIL_CUSTOM_MODE:
				property.usage &= ~PROPERTY_USAGE_EDITOR
			return
		&"left_tattoo", &"right_tattoo":
			entries = _CATALOG.tattoos
		&"left_scar", &"right_scar":
			entries = _CATALOG.scars
		&"left_grime", &"right_grime":
			if not _uses_metahuman_atlas() and not _uses_manny_atlas():
				property.usage &= ~PROPERTY_USAGE_EDITOR
				return
			entries = _CATALOG.surface_levels
		&"left_grime_tint", &"left_grime_strength":
			if not _uses_metahuman_atlas() or left_grime == 0:
				property.usage &= ~PROPERTY_USAGE_EDITOR
			return
		&"right_grime_tint", &"right_grime_strength":
			if not _uses_metahuman_atlas() or right_grime == 0:
				property.usage &= ~PROPERTY_USAGE_EDITOR
			return
		&"left_blood", &"right_blood":
			entries = _CATALOG.surface_levels
		_:
			return
	property.hint = PROPERTY_HINT_ENUM
	property.hint_string = _CATALOG.get_hint(entries)


func _uses_manny_atlas() -> bool:
	return skin_material != null and skin_material.shader == _BASE_MATERIAL.shader


func _uses_metahuman_atlas() -> bool:
	return skin_material != null and skin_material.shader == _METAHUMAN_SHADER


func _get_hand_value(hand_path: NodePath, property: StringName) -> float:
	var hand := get_node_or_null(hand_path) as ArmHandControl
	return hand.get(property) if hand else 0.0


func _set_hand_value(hand_path: NodePath, property: StringName, value: float) -> void:
	var hand := get_node_or_null(hand_path) as ArmHandControl
	if hand:
		hand.set(property, value)


func _reset_pose() -> void:
	var rig := get_node_or_null(^"Controls")
	if rig:
		rig.reset_pose()


func _make_fist(grip_property: StringName) -> void:
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return
	var grip: float = get(grip_property)
	if is_equal_approx(grip, 1.0):
		return
	var undo_redo = Engine.get_singleton(&"EditorInterface").get_editor_undo_redo()
	undo_redo.create_action("Make Fist")
	undo_redo.add_do_property(self, grip_property, 1.0)
	undo_redo.add_undo_property(self, grip_property, grip)
	undo_redo.commit_action()


func _apply_skin_tone() -> void:
	if _material == null or not _uses_manny_atlas():
		return
	var tone := _CATALOG.skin_tones[clampi(skin_tone, 0, _CATALOG.skin_tones.size() - 1)]
	_material.set_shader_parameter(&"skin_albedo", _load_map("skin/skin_" + str(tone["key"])))
	_material.set_shader_parameter(&"scar_light_pigment", tone["light_pigment"])
	_material.set_shader_parameter(&"nail_reference_luminance", tone["nail_reference_luminance"])
	_material.set_shader_parameter(&"left_scar_dark_pigment", tone["dark_pigment"])
	_material.set_shader_parameter(&"right_scar_dark_pigment", tone["dark_pigment"])


func _apply_skin_surface() -> void:
	if _material == null:
		return
	_material.set_shader_parameter(&"skin_normal_strength", skin_normal_strength)
	_material.set_shader_parameter(&"skin_roughness_strength", skin_roughness_strength)


func _apply_nails() -> void:
	if _material == null or not _uses_manny_atlas():
		return
	_material.set_shader_parameter(&"nail_mask", _NAIL_MASK)
	var preset := _layer(_CATALOG.nail_tones, nail_tone)
	var mode: int = preset["mode"]
	var color: Color = custom_nail_color if mode == _NAIL_CUSTOM_MODE else preset.get("color", Color.WHITE)
	_material.set_shader_parameter(&"nail_color_mode", mode)
	_material.set_shader_parameter(&"nail_color", color)
	_material.set_shader_parameter(&"nail_tint_strength", nail_tint_strength)


func _apply_left() -> void:
	if _uses_metahuman_atlas():
		_apply_metahuman_grime("left_", left_grime, left_grime_tint, left_grime_strength)
		return
	_apply_arm("left_", left_tattoo, left_scar, left_grime, left_blood)


func _apply_right() -> void:
	if _uses_metahuman_atlas():
		_apply_metahuman_grime("right_", right_grime, right_grime_tint, right_grime_strength)
		return
	_apply_arm("right_", right_tattoo, right_scar, right_grime, right_blood)


func _apply_metahuman_grime(prefix: String, level: int, tint: Color, strength: float) -> void:
	if _material == null:
		return
	var key: String = _layer(_CATALOG.surface_levels, level)["key"]
	var mask := _load_layer_map("metahuman/grime_", key)
	_material.set_shader_parameter(prefix + "grime_mask", mask)
	_material.set_shader_parameter(prefix + "grime_tint", tint)
	_material.set_shader_parameter(prefix + "grime_strength", strength if mask else 0.0)


func _apply_arm(prefix: String, tattoo_id: int, scar_id: int, grime_id: int, blood_id: int) -> void:
	if _material == null or not _uses_manny_atlas():
		return

	var tattoo := _layer(_CATALOG.tattoos, tattoo_id)
	var tattoo_key: String = tattoo["key"]
	var ink := _load_layer_map("tattoos/tattoo_", tattoo_key, "_ink")
	var ink_mask := _load_layer_map("tattoos/tattoo_", tattoo_key, "_mask")
	_material.set_shader_parameter(prefix + "tattoo_ink", ink)
	_material.set_shader_parameter(prefix + "tattoo_mask", ink_mask)
	_material.set_shader_parameter(prefix + "tattoo_type", tattoo_id if ink and ink_mask else 0)
	var ink_scale := float(tattoo.get("ink_strength_scale", 1.0))
	var base_tattoo_id := int(_BASE_MATERIAL.get_shader_parameter(prefix + "tattoo_type"))
	var base_tattoo := _layer(_CATALOG.tattoos, base_tattoo_id)
	var base_scale := float(base_tattoo.get("ink_strength_scale", 1.0))
	var base_strength := float(_BASE_MATERIAL.get_shader_parameter(prefix + "tattoo_ink_strength"))
	_material.set_shader_parameter(prefix + "tattoo_ink_strength", base_strength * ink_scale / base_scale)

	var scar := _layer(_CATALOG.scars, scar_id)
	var scar_key: String = scar["key"]
	var scar_mask := _load_layer_map("scars/scar_", scar_key, "_mask")
	var scar_normal := _load_layer_map("scars/scar_", scar_key, "_normal")
	_material.set_shader_parameter(prefix + "scar_mask", scar_mask)
	_material.set_shader_parameter(prefix + "scar_normal_map", scar_normal)
	_material.set_shader_parameter(prefix + "scar_finish", scar.get("finish", Vector3.ZERO))
	_material.set_shader_parameter(prefix + "scar_type", scar_id if scar_mask and scar_normal else 0)

	var grime_key: String = _layer(_CATALOG.surface_levels, grime_id)["key"]
	var grime_color := _load_layer_map("surface_layers/grime_", grime_key, "_color")
	var grime_finish := _load_layer_map("surface_layers/grime_", grime_key, "_finish")
	_material.set_shader_parameter(prefix + "grime_color", grime_color)
	_material.set_shader_parameter(prefix + "grime_finish", grime_finish)
	_material.set_shader_parameter(prefix + "grime_level", grime_id if grime_color and grime_finish else 0)

	var blood_key: String = _layer(_CATALOG.surface_levels, blood_id)["key"]
	var blood_data := _load_layer_map("surface_layers/blood_", blood_key)
	_material.set_shader_parameter(prefix + "blood_data", blood_data)
	_material.set_shader_parameter(prefix + "blood_level", blood_id if blood_data else 0)


func _layer(entries: Array[Dictionary], id: int) -> Dictionary:
	return entries[id] if id > 0 and id < entries.size() else entries[0]


func _load_layer_map(prefix: String, key: String, suffix: String = "") -> Texture2D:
	return null if key.is_empty() else _load_map(prefix + key + suffix)


func _load_map(path: String) -> Texture2D:
	return load(_TEXTURES + path + ".png") as Texture2D
