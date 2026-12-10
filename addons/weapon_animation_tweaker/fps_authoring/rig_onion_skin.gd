@tool
extends Node3D
## Draws sampled PlayerArms poses in the orbit and first-person previews.

const ClipLibrary = preload("clip_library.gd")
const POSE_LAYER := 1 << 19
const FPS_LAYER := 1 << 18
const SAMPLE_CLIP := &"onion_sample"
const CAMERA_MOUNT := ^"Controls/Spine/Pelvis/Spine01/Spine02/Spine03/Spine04/Spine05/Head/CameraMount"
const HAND_CHANNELS := [
	"arm_mode", "grip", "thumb_opposition", "finger_spread", "thumb_curl",
	"index_curl", "middle_curl", "ring_curl", "pinky_curl",
]
const UPPER_BODY_BONES := [
	"pelvis", "spine", "neck", "head", "clavicle", "upperarm", "lowerarm", "hand",
	"thumb", "index", "middle", "ring", "pinky",
]
const JOINT_DOT_SHADER := """
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, fog_disabled;

uniform vec4 tint : source_color;

void vertex() {
	POINT_SIZE = 4.0;
}

void fragment() {
	if (distance(POINT_COORD, vec2(0.5)) > 0.5) {
		discard;
	}
	ALBEDO = tint.rgb;
	ALPHA = tint.a;
}
"""

class Ghost:
	var root: Node3D
	var skeleton: Skeleton3D
	var pose_meshes: Array[MeshInstance3D] = []
	var fps_meshes: Array[MeshInstance3D] = []
	var material: StandardMaterial3D
	var line_material: StandardMaterial3D
	var dot_material: ShaderMaterial
	var guide: MeshInstance3D


var _scene: PackedScene
var _live_rig: Node3D
var _live_mount: Node3D
var _controls: Array[Node3D] = []
var _control_paths: Array[NodePath] = []
var _hand_properties: Array[StringName] = []
var _clip: Animation
var _times := PackedFloat64Array()
var _colors := PackedColorArray()
var _differences_only := false
var _queued := false

var _sampler: Node3D
var _sample_mount: Node3D
var _player: AnimationPlayer
var _library: AnimationLibrary
var _skeleton: Skeleton3D
var _followers: Array[RemoteTransform3D] = []
var _source_meshes: Array[MeshInstance3D] = []
var _skinned_meshes := PackedByteArray()
var _guide_bones := PackedByteArray()
var _bone_poses: Array[Transform3D] = []
var _joint_points := PackedVector3Array()
var _ghosts: Array[Ghost] = []
var _dot_shader: Shader


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


## Bind the live rig and its controls so unkeyed channels match the current pose.
func configure(scene: PackedScene, live_rig: Node3D, controls: Array[Node3D]) -> void:
	clear()
	for ghost in _ghosts:
		ghost.root.queue_free()
	_ghosts.clear()
	if is_instance_valid(_sampler):
		remove_child(_sampler)
		_sampler.queue_free()
	_sampler = null
	_scene = scene
	_live_rig = live_rig
	_live_mount = live_rig.get_node_or_null(CAMERA_MOUNT) as Node3D
	_controls.clear()
	_control_paths.clear()
	for control in controls:
		if control == live_rig:
			continue
		_controls.append(control)
		_control_paths.append(live_rig.get_path_to(control))
	_hand_properties.clear()
	for side in ["left_", "right_"]:
		for channel in HAND_CHANNELS:
			_hand_properties.append(StringName(side + channel))


## Display neighboring poses in back-to-front order without seeking the live rig.
func show_samples(clip: Animation, times: PackedFloat64Array, colors: PackedColorArray,
		differences_only: bool) -> void:
	if clip == null or times.is_empty():
		clear()
		return
	_clip = clip
	_times = times.duplicate()
	_colors = colors.duplicate()
	_differences_only = differences_only
	if not _queued:
		_queued = true
		_rebuild.call_deferred()


## Remove the overlays immediately and keep the sampler ready for reuse.
func clear() -> void:
	_clip = null
	for ghost in _ghosts:
		ghost.root.hide()


func _prepare_sampler() -> bool:
	if is_instance_valid(_sampler):
		return true
	if _scene == null:
		return false
	var instance := _scene.instantiate()
	var rig := instance as Node3D
	var player := instance.get_node_or_null(^"AnimationPlayer") as AnimationPlayer
	var skeleton := instance.find_child("Skeleton3D", true, false) as Skeleton3D
	var mount := instance.get_node_or_null(CAMERA_MOUNT) as Node3D
	if rig == null or player == null or skeleton == null or mount == null:
		instance.free()
		return false
	rig.name = "OnionSampler"
	rig.hide()
	# Both the IK and CopyTransform modifiers read interpolated transforms.
	rig.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	skeleton.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for library_name in player.get_animation_library_list():
		player.remove_animation_library(library_name)
	_library = AnimationLibrary.new()
	player.add_animation_library(&"", _library)
	_followers.assign(rig.find_children("*", "RemoteTransform3D", true, false))
	add_child(rig, false, Node.INTERNAL_MODE_BACK)
	_sampler = rig
	_player = player
	_skeleton = skeleton
	_sample_mount = mount
	_skeleton.skeleton_updated.connect(_capture_bones)
	_capture_bones()
	_source_meshes.clear()
	_skinned_meshes.clear()
	for source: MeshInstance3D in rig.find_children("*", "MeshInstance3D", true, false):
		if source.mesh == null or String(rig.get_path_to(source)).begins_with("Controls/"):
			continue
		_source_meshes.append(source)
		_skinned_meshes.append(int(source.get_node_or_null(source.skeleton) == skeleton))
	_guide_bones.clear()
	for index in skeleton.get_bone_count():
		var name := String(skeleton.get_bone_name(index))
		_guide_bones.append(int(not "twist" in name and name.get_slice("_", 0) in UPPER_BODY_BONES))
	return true


func _rebuild() -> void:
	_queued = false
	if (
		_clip == null or not is_instance_valid(_live_rig) or not is_instance_valid(_live_mount)
		or not _prepare_sampler()
	):
		clear()
		return
	_copy_live_pose()
	var original_bones: Array[Transform3D] = []
	var original_points := PackedVector3Array()
	var original_meshes: Array[Transform3D] = []
	var original_visibility := PackedByteArray()
	if _differences_only:
		_evaluate_skeleton()
		original_bones = _bone_poses.duplicate()
		original_points = _joint_points.duplicate()
		for source in _source_meshes:
			original_meshes.append(source.global_transform)
			original_visibility.append(int(_is_sample_visible(source)))
	var animation := ClipLibrary.animation_for_preview(_clip)
	if not _library.has_animation(SAMPLE_CLIP) or _library.get_animation(SAMPLE_CLIP) != animation:
		_library.add_animation(SAMPLE_CLIP, animation)
	_player.play(SAMPLE_CLIP)
	_player.pause()
	for index in _times.size():
		_player.seek(_times[index], true, true)
		_evaluate_skeleton()
		var ghost := _ghost_at(index)
		var color := _colors[index] if index < _colors.size() else Color(1.0, 1.0, 1.0, 0.4)
		var model_changed := not _differences_only or not _same_bones(original_bones)
		for bone in _bone_poses.size():
			ghost.skeleton.set_bone_pose(bone, _bone_poses[bone])
		ghost.skeleton.notification(Skeleton3D.NOTIFICATION_UPDATE_SKELETON)
		ghost.material.albedo_color = color
		var alignment := (
			_live_mount.global_transform.orthonormalized()
			* _sample_mount.global_transform.orthonormalized().affine_inverse()
		)
		for mesh_index in _source_meshes.size():
			var source := _source_meshes[mesh_index]
			var pose_mesh := ghost.pose_meshes[mesh_index]
			var fps_mesh := ghost.fps_meshes[mesh_index]
			var visible_in_sample := _is_sample_visible(source)
			var can_hide := (
				_differences_only and bool(original_visibility[mesh_index])
				and not (bool(_skinned_meshes[mesh_index]) and model_changed)
			)
			pose_mesh.global_transform = source.global_transform
			fps_mesh.global_transform = alignment * source.global_transform
			pose_mesh.visible = visible_in_sample and (
				not can_hide or not pose_mesh.global_transform.is_equal_approx(original_meshes[mesh_index])
			)
			fps_mesh.visible = visible_in_sample and (
				not can_hide or not fps_mesh.global_transform.is_equal_approx(original_meshes[mesh_index])
			)
			for blend in source.mesh.get_blend_shape_count():
				var value := source.get_blend_shape_value(blend)
				pose_mesh.set_blend_shape_value(blend, value)
				fps_mesh.set_blend_shape_value(blend, value)
		_draw_guides(ghost, color, original_points)
		ghost.root.show()
	for index in range(_times.size(), _ghosts.size()):
		_ghosts[index].root.hide()


func _copy_live_pose() -> void:
	_player.stop(true)
	_sampler.global_transform = _live_rig.global_transform
	for index in _controls.size():
		var control := _controls[index]
		var sample := _sampler.get_node_or_null(_control_paths[index]) as Node3D
		if is_instance_valid(control) and sample != null:
			sample.transform = control.transform
			sample.visible = control.visible
	for property in _hand_properties:
		_sampler.set(property, _live_rig.get(property))


func _evaluate_skeleton() -> void:
	for follower in _followers:
		follower.force_update_transform()
	_skeleton.advance(0.0)
	_skeleton.notification(Skeleton3D.NOTIFICATION_UPDATE_SKELETON)


func _capture_bones() -> void:
	# This signal runs before the engine restores the unmodified bone poses.
	_bone_poses.resize(_skeleton.get_bone_count())
	_joint_points.resize(_bone_poses.size())
	for bone in _bone_poses.size():
		_bone_poses[bone] = _skeleton.get_bone_pose(bone)
		_joint_points[bone] = _skeleton.to_global(_skeleton.get_bone_global_pose(bone).origin)


func _same_bones(reference: Array[Transform3D]) -> bool:
	for bone in _bone_poses.size():
		if not _bone_poses[bone].is_equal_approx(reference[bone]):
			return false
	return true


func _is_sample_visible(mesh: MeshInstance3D) -> bool:
	var ancestor: Node3D = mesh
	while ancestor != null and ancestor != _sampler:
		if not ancestor.visible:
			return false
		ancestor = ancestor.get_parent_node_3d()
	return true


func _ghost_at(index: int) -> Ghost:
	if index < _ghosts.size():
		return _ghosts[index]
	var ghost := Ghost.new()
	ghost.root = Node3D.new()
	ghost.root.name = "OnionGhost%d" % (index + 1)
	add_child(ghost.root, false, Node.INTERNAL_MODE_BACK)
	ghost.root.hide()
	ghost.skeleton = Skeleton3D.new()
	ghost.root.add_child(ghost.skeleton)
	for bone in _skeleton.get_bone_count():
		ghost.skeleton.add_bone(_skeleton.get_bone_name(bone))
	for bone in _skeleton.get_bone_count():
		ghost.skeleton.set_bone_parent(bone, _skeleton.get_bone_parent(bone))
		ghost.skeleton.set_bone_rest(bone, _skeleton.get_bone_rest(bone))
	ghost.material = _ghost_material(-12 + index)
	for mesh_index in _source_meshes.size():
		var source := _source_meshes[mesh_index]
		var skinned := bool(_skinned_meshes[mesh_index])
		ghost.pose_meshes.append(_copy_mesh(ghost, source, skinned, POSE_LAYER))
		ghost.fps_meshes.append(_copy_mesh(ghost, source, skinned, FPS_LAYER))
	ghost.guide = _new_visual(ghost.root, POSE_LAYER)
	ghost.line_material = _ghost_material(110 + index)
	ghost.line_material.no_depth_test = true
	if _dot_shader == null:
		_dot_shader = Shader.new()
		_dot_shader.code = JOINT_DOT_SHADER
	ghost.dot_material = ShaderMaterial.new()
	ghost.dot_material.shader = _dot_shader
	ghost.dot_material.render_priority = 116 + index
	_ghosts.append(ghost)
	return ghost


static func _ghost_material(priority: int) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.disable_fog = true
	material.render_priority = priority
	return material


static func _new_visual(parent: Node3D, layer: int) -> MeshInstance3D:
	var visual := MeshInstance3D.new()
	visual.layers = layer
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visual.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	parent.add_child(visual)
	return visual


static func _copy_mesh(ghost: Ghost, source: MeshInstance3D, skinned: bool, layer: int) -> MeshInstance3D:
	var copy := _new_visual(ghost.root, layer)
	copy.mesh = source.mesh
	copy.material_override = ghost.material
	if skinned:
		copy.skin = source.skin
		copy.skeleton = copy.get_path_to(ghost.skeleton)
	else:
		copy.skeleton = NodePath()
	return copy


func _draw_guides(ghost: Ghost, color: Color, original_points: PackedVector3Array) -> void:
	var lines := PackedVector3Array()
	var dots := PackedVector3Array()
	for bone in _joint_points.size():
		if not bool(_guide_bones[bone]):
			continue
		var point := _joint_points[bone]
		var changed := not _differences_only or not point.is_equal_approx(original_points[bone])
		if changed:
			dots.append(ghost.guide.to_local(point))
		var parent := _skeleton.get_bone_parent(bone)
		if parent >= 0 and bool(_guide_bones[parent]) and (
			changed or not _joint_points[parent].is_equal_approx(original_points[parent])
		):
			lines.append(ghost.guide.to_local(_joint_points[parent]))
			lines.append(ghost.guide.to_local(point))
	if lines.is_empty() and dots.is_empty():
		ghost.guide.mesh = null
		return
	var mesh := ImmediateMesh.new()
	if not lines.is_empty():
		ghost.line_material.albedo_color = color
		mesh.surface_begin(Mesh.PRIMITIVE_LINES, ghost.line_material)
		for point in lines:
			mesh.surface_add_vertex(point)
		mesh.surface_end()
	if not dots.is_empty():
		ghost.dot_material.set_shader_parameter(&"tint", color)
		mesh.surface_begin(Mesh.PRIMITIVE_POINTS, ghost.dot_material)
		for point in dots:
			mesh.surface_add_vertex(point)
		mesh.surface_end()
	ghost.guide.mesh = mesh
