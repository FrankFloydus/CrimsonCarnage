extends RefCounted
## Validates the player's swept blade contacts before damage and gore presentation.

const DAMAGE_METHOD := &"take_melee_damage"
const FILTER_METHOD := &"can_receive_melee_hit"

var _owner: CharacterBody3D
var _camera: Camera3D
var _source_exclusions: Array[RID]
var _hit_targets: Dictionary[int, bool] = {}
var _ray := PhysicsRayQueryParameters3D.new()


func _init(owner: CharacterBody3D, camera: Camera3D) -> void:
	_owner = owner
	_camera = camera
	_source_exclusions = [owner.get_rid()]
	_ray.hit_from_inside = true


func begin_slash() -> void:
	_hit_targets.clear()


func apply_contact(
		body: CollisionObject3D, point: Vector3, normal: Vector3, direction: Vector3,
		damage: float, cover_mask: int
) -> bool:
	var receiver: Node
	var blood: BloodComponent
	var node: Node = body
	while node != null and (receiver == null or blood == null):
		if receiver == null and node.has_method(DAMAGE_METHOD):
			receiver = node
		if blood == null:
			for child in node.get_children():
				if child is BloodComponent:
					blood = child
					break
		node = node.get_parent()
	if receiver == null and blood == null:
		return false
	if receiver != null and receiver.has_method(FILTER_METHOD) and not receiver.call(FILTER_METHOD, body):
		return false
	var target := receiver if receiver != null else blood.get_parent()
	var target_id := target.get_instance_id()
	if _hit_targets.has(target_id) or not _has_clear_contact(target, point, cover_mask):
		return false
	_hit_targets[target_id] = true
	var lost_health := float(receiver.call(DAMAGE_METHOD, damage)) if receiver != null else 0.0
	if is_instance_valid(blood) and is_instance_valid(body) and (lost_health > 0.0 or receiver == null):
		blood.receive_hit(body, point, normal, direction, _source_exclusions)
	return lost_health > 0.0


func _has_clear_contact(target: Node, point: Vector3, cover_mask: int) -> bool:
	var view := _camera.get_camera_transform()
	if -view.basis.z.dot(point - view.origin) <= 0.0:
		return false
	_ray.from = view.origin
	_ray.to = point
	_ray.collision_mask = cover_mask
	var excluded := _source_exclusions.duplicate()
	if target is CollisionObject3D:
		excluded.append(target.get_rid())
	for child in target.find_children("*", "CollisionObject3D", true, false):
		excluded.append((child as CollisionObject3D).get_rid())
	_ray.exclude = excluded
	return _owner.get_world_3d().direct_space_state.intersect_ray(_ray).is_empty()
