extends CharacterBody3D
## Chases the assigned player and applies damage only when the authored blade connects.

## Emitted once after the Guardian loses its final health.
signal defeated

const IDLE := &"Idle"
const WALK := &"Walk"
const RUN := &"Run"
const BACKSLASH := &"Attack_Backslash"
const HEAVY_CHOP := &"Attack_HeavyChop"
const LUNGE := &"Attack_Lunge"
const DEFAULT_GROUND_MOTION := preload("res://scenes/enemies/bonesworn_guardian/bonesworn_guardian_ground_motion.tres")
const WALK_CYCLE_SPEED := 0.67
const RUN_CYCLE_SPEED := 2.64
const APPROACH_DISTANCE := 2.45
const ATTACK_ARRIVAL_MARGIN := 0.005
const ATTACK_MAX_VERTICAL_GAP := 0.60
const GROUND_ACCELERATION := 12.0
const TURN_RESPONSE := 20.0
const TURN_ACCELERATION := 5200.0
const EYE_HEIGHT := 1.47
const LOOK_ALIGNMENT := 0.996
const MOVE_ALIGNMENT := 0.965
const REPLAN_INTERVAL := 0.18
const REPLAN_DISTANCE := 0.35
const NAV_SURFACE_MARGIN := 0.12
const MAX_WAYPOINT_HEIGHT_ERROR := 0.80
const WORLD_LAYER := 1
const ALLY_BLOCK_TIME := 0.35
const ALLY_STOP_PADDING := 0.028
const DETOUR_DISTANCE := 0.90
const DETOUR_TIME := 2.0
const GUARDIAN_GROUP := &"bonesworn_guardians"
const CUT_RADIUS := 0.065
const SWEEP_SPACING := 0.05

class Attack:
	var clip: StringName
	var distance: float
	var contact: Vector2
	var length: float

	func _init(animation_name: StringName, attack_distance: float, contact_window: Vector2) -> void:
		clip = animation_name
		distance = attack_distance
		contact = contact_window


## The player body whose live collision shape and Stats component define the attack target.
@export var target: Node3D
## Maximum horizontal distance the Guardian can sense the player and plan a route, in meters.
@export_range(0.5, 40.0, 0.1, "or_greater", "suffix:m") var awareness_distance := 14.0
## Pace near the player, in meters per second.
@export_range(0.1, 5.0, 0.01, "or_greater", "suffix:m/s") var walk_speed := WALK_CYCLE_SPEED
## Pace when chasing a distant player, in meters per second.
@export_range(0.1, 10.0, 0.01, "or_greater", "suffix:m/s") var run_speed := RUN_CYCLE_SPEED
## Maximum turn rate while following or acquiring the player, in degrees per second.
@export_range(90.0, 1080.0, 5.0, "suffix:°/s") var turn_speed := 450.0
## Grounded native Mover rules, including the maximum stair rise and floor follow distance.
@export var ground_motion: MotionRule

@export_group("Health")
## Health points available at the start of the encounter.
@export_range(1.0, 1000.0, 1.0, "or_greater", "suffix:HP") var maximum_health := 150.0

@export_group("Backslash")
## Distance at which a visible, face-on player can be attacked, in meters.
@export_range(0.65, 2.5, 0.01, "suffix:m") var attack_distance := 1.37
## Seconds from clip start to the first damaging blade sample, authored at frame 34 at 60 fps.
@export_range(0.0, 5.0, 0.0001, "suffix:s") var contact_start := 33.0 / 60.0
## Seconds from clip start to the last damaging blade sample, authored at frame 41 at 60 fps.
@export_range(0.0, 5.0, 0.0001, "suffix:s") var contact_end := 40.0 / 60.0
@export_group("Heavy Chop")
## Distance at which a visible, face-on player can be attacked with Heavy Chop, in meters.
@export_range(0.65, 2.5, 0.01, "suffix:m") var heavy_chop_attack_distance := 1.45
## Seconds from clip start to the first damaging Heavy Chop sample, authored at frame 27 at 60 fps.
@export_range(0.0, 5.0, 0.0001, "suffix:s") var heavy_chop_contact_start := 26.0 / 60.0
## Seconds from clip start to the last damaging Heavy Chop sample, authored at frame 33 at 60 fps.
@export_range(0.0, 5.0, 0.0001, "suffix:s") var heavy_chop_contact_end := 32.0 / 60.0

@export_group("Lunge")
## Distance at which a visible, face-on player can be attacked with Lunge, in meters.
@export_range(0.65, 2.5, 0.01, "suffix:m") var lunge_attack_distance := 1.86
## Seconds from clip start to the first damaging Lunge sample, authored at frame 29 at 60 fps.
@export_range(0.0, 5.0, 0.0001, "suffix:s") var lunge_contact_start := 28.0 / 60.0
## Seconds from clip start to the last damaging Lunge sample, authored at frame 35 at 60 fps.
@export_range(0.0, 5.0, 0.0001, "suffix:s") var lunge_contact_end := 34.0 / 60.0

@export_group("Shared Attack Settings")
## Health points removed once when an attack connects with the player.
@export_range(0.0, 100.0, 0.1, "or_greater", "suffix:HP") var attack_damage := 10.0
## Seconds the Guardian remains planted after playing any full attack clip.
@export_range(0.0, 3.0, 0.01, "or_greater", "suffix:s") var recovery_time := 0.45

var health: float

var _animation: AnimationPlayer
var _skeleton: Skeleton3D
var _blade_bone := -1
var _blade_base := Vector3.ZERO
var _blade_tip := Vector3.ZERO
var _blade_shape := CapsuleShape3D.new()
var _blade_query := PhysicsShapeQueryParameters3D.new()
var _cover_query := PhysicsRayQueryParameters3D.new()
var _attacks: Array[Attack] = []
var _active_attack: Attack
var _next_attack := 0
var _attack_time := -1.0
var _recovery_left := 0.0
var _hit := false
var _navigation_map := RID()
var _map_iteration := 0
var _map_has_regions := false
var _route_target := Vector3.INF
var _replan_left := 0.0
var _path_height_offset := 0.0
var _step_height := 0.0
var _yaw_speed := 0.0
var _blocked_time := 0.0
var _detour_left := 0.0
var _movement_contact := KinematicCollision3D.new()
var _mover: Mover
var _stepped_this_tick := false

@onready var _navigation: NavigationAgent3D = $NavigationAgent3D


func _ready() -> void:
	add_to_group(GUARDIAN_GROUP)
	health = maximum_health
	_animation = get_node_or_null(^"Visual/AnimationPlayer") as AnimationPlayer
	_skeleton = $Visual.find_child("Skeleton3D", true, false) as Skeleton3D
	if not _bind_sword():
		push_error("Bonesworn Guardian requires one mounted sword with DamageRoot and DamageTip.")
		set_physics_process(false)
		return
	if not _configure_attacks():
		set_physics_process(false)
		return
	var locomotion := ground_motion if ground_motion != null and ground_motion.is_grounded() else DEFAULT_GROUND_MOTION
	_mover = Mover.attach(self, locomotion)
	if _mover == null:
		push_error("Bonesworn Guardian requires a grounded Mover attachment.")
		set_physics_process(false)
		return
	_step_height = locomotion.max_step_height
	_path_height_offset = _navigation.path_height_offset
	_mover.terrain_stepped.connect(_on_terrain_stepped)
	_animation.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_blade_shape.radius = CUT_RADIUS
	_blade_query.shape = _blade_shape
	_blade_query.exclude = [get_rid()]
	_change_clip(IDLE)


func _configure_attacks() -> bool:
	_attacks = [
		Attack.new(BACKSLASH, attack_distance, Vector2(contact_start, contact_end)),
		Attack.new(HEAVY_CHOP, heavy_chop_attack_distance, Vector2(heavy_chop_contact_start, heavy_chop_contact_end)),
		Attack.new(LUNGE, lunge_attack_distance, Vector2(lunge_contact_start, lunge_contact_end)),
	]
	for attack in _attacks:
		if _animation == null or not _animation.has_animation(attack.clip):
			push_error("Bonesworn Guardian requires its authored %s clip." % attack.clip)
			return false
		attack.length = _animation.get_animation(attack.clip).length
		if not (0.0 <= attack.contact.x and attack.contact.x < attack.contact.y and attack.contact.y <= attack.length):
			push_error("Bonesworn Guardian contact times must fall in order within %s." % attack.clip)
			return false
	return true


## Checks whether the contacted body is one of the animated damage regions.
func can_receive_melee_hit(collider: CollisionObject3D) -> bool:
	if health <= 0.0 or not is_instance_valid(_skeleton) or not collider is AnimatableBody3D:
		return false
	var attachment := collider.get_parent() as BoneAttachment3D
	return attachment != null and attachment.get_parent() == _skeleton


## Removes health for a confirmed player blade contact and returns the actual loss.
func take_melee_damage(amount: float) -> float:
	if health <= 0.0 or not is_finite(amount) or amount <= 0.0:
		return 0.0
	var loss := minf(health, amount)
	health -= loss
	if health == 0.0:
		_defeat()
	return loss


func _defeat() -> void:
	set_physics_process(false)
	remove_from_group(GUARDIAN_GROUP)
	_active_attack = null
	_attack_time = -1.0
	_recovery_left = 0.0
	velocity = Vector3.ZERO
	if _mover != null:
		_mover.stop()
		_mover.use_rule(MotionRule.new())
	set_deferred(&"collision_layer", 0)
	set_deferred(&"collision_mask", 0)
	for body: AnimatableBody3D in $Visual.find_children("*", "AnimatableBody3D", true, false):
		body.set_deferred(&"collision_layer", 0)
	if _animation != null:
		_animation.pause()
	var visual := $Visual as Node3D
	var fall := create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	fall.tween_property(visual, ^"rotation:x", PI * 0.5, 0.38).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	fall.parallel().tween_property(visual, ^"position:y", 0.16, 0.38)
	defeated.emit()


func _physics_process(delta: float) -> void:
	var player := target as CharacterBody3D
	var stats: PlayerStats = player.get_node_or_null(^"Stats") if is_instance_valid(player) else null
	var horizontal := Vector3.ZERO
	if _attack_time >= 0.0:
		_advance_attack(delta, player, stats)
	elif _recovery_left > 0.0:
		_recovery_left = maxf(_recovery_left - delta, 0.0)
	elif stats != null and stats.health > 0.0:
		horizontal = _approach(delta, player)
	else:
		_reset_route()

	_stepped_this_tick = false
	_mover.move(horizontal)
	if _attack_time < 0.0:
		_update_gait(delta)


func _approach(delta: float, player: CharacterBody3D) -> Vector3:
	var offset := player.global_position - global_position
	var toward := offset.slide(Vector3.UP)
	var distance := toward.length()
	if distance > awareness_distance:
		_reset_route()
		return Vector3.ZERO
	if not _has_navigation_map() or (not is_on_floor() and not _stepped_this_tick):
		return Vector3.ZERO
	var attack := _attacks[_next_attack]
	var in_close_range := distance <= attack.distance + ATTACK_ARRIVAL_MARGIN
	var visible := distance <= maxf(attack.distance + ATTACK_ARRIVAL_MARGIN, APPROACH_DISTANCE) and _can_see(player)
	if in_close_range and visible and absf(offset.y) <= ATTACK_MAX_VERTICAL_GAP:
		var heading := toward.normalized()
		var forward := _turn_to(heading, delta)
		if is_on_floor() and forward.dot(heading) >= LOOK_ALIGNMENT and velocity.slide(Vector3.UP).length_squared() < 0.01:
			_start_attack(attack)
		return Vector3.ZERO

	_replan_left = maxf(_replan_left - delta, 0.0)
	_update_detour(delta)
	_update_navigation_target(player.global_position)
	_align_waypoint_height()
	if not _route_target.is_finite() or _navigation.is_navigation_finished():
		if visible:
			_turn_to(toward.normalized(), delta)
		else:
			_yaw_speed = 0.0
		return Vector3.ZERO
	var waypoint := _navigation.get_next_path_position()
	var next_step := (waypoint - global_position).slide(Vector3.UP)
	if next_step.length_squared() <= 0.0004:
		return Vector3.ZERO
	var heading := next_step.normalized()
	var forward := _turn_to(heading, delta)
	var alignment := forward.dot(heading)
	if alignment < MOVE_ALIGNMENT:
		_blocked_time = 0.0
		return Vector3.ZERO
	var pace := 1.0
	if visible and absf(offset.y) <= ATTACK_MAX_VERTICAL_GAP:
		pace = smoothstep(attack.distance, maxf(attack.distance + 0.01, APPROACH_DISTANCE), distance)
	var speed := minf(lerpf(walk_speed, run_speed, pace), next_step.length() / delta)
	var current_speed := maxf(velocity.dot(forward), 0.0)
	var forward_speed := minf(move_toward(current_speed, speed, GROUND_ACCELERATION * delta), speed)
	if _route_around_ally(forward, toward, forward_speed, delta):
		return Vector3.ZERO
	return forward * forward_speed


func _has_navigation_map() -> bool:
	var map := _navigation.get_navigation_map()
	var iteration := NavigationServer3D.map_get_iteration_id(map) if map.is_valid() else 0
	if iteration == 0:
		return false
	if map != _navigation_map or iteration != _map_iteration:
		_navigation_map = map
		_map_iteration = iteration
		_map_has_regions = not NavigationServer3D.map_get_regions(map).is_empty()
		_reset_route()
	return _map_has_regions


func _update_navigation_target(target_position: Vector3) -> void:
	if _detour_left > 0.0 or (_route_target.is_finite() and (_replan_left > 0.0
			or _route_target.distance_squared_to(target_position) < REPLAN_DISTANCE ** 2)):
		return
	_route_target = target_position
	_replan_left = REPLAN_INTERVAL
	# Reaching an isolated platform ends at the path's reachable endpoint.
	# Use the live player position separately when deciding whether to attack.
	_navigation.target_position = NavigationServer3D.map_get_closest_point(_navigation_map, target_position)


func _align_waypoint_height() -> void:
	var height_offset := _path_height_offset
	var path := _navigation.get_current_navigation_path()
	var index := _navigation.get_current_navigation_path_index()
	if index >= 0 and index < path.size() - 1:
		var offset := path[index] - global_position
		var vertical_gap := absf(offset.y - _path_height_offset)
		var tolerance := _navigation.path_desired_distance
		# The mesh can sit above the physical tread or dune. Consume a nearby route point
		# at foot level without widening the horizontal tolerance around corners.
		if (offset.slide(Vector3.UP).length_squared() <= (tolerance * 0.75) ** 2
				and vertical_gap > tolerance * 0.60 and vertical_gap <= MAX_WAYPOINT_HEIGHT_ERROR
				and (vertical_gap <= _step_height + NAV_SURFACE_MARGIN or _has_waypoint_support(path[index]))):
			height_offset = offset.y
	_navigation.path_height_offset = height_offset


func _has_waypoint_support(waypoint: Vector3) -> bool:
	# A coarse contour can float over the grounded capsule. An actual upper landing
	# at this waypoint must keep its height so it cannot be consumed from below.
	var foot_height := global_position.y
	var above := Vector3(waypoint.x, maxf(waypoint.y, foot_height) + 0.06, waypoint.z)
	var below := Vector3(waypoint.x, minf(waypoint.y, foot_height) - 0.10, waypoint.z)
	var exclude: Array[RID] = [get_rid()]
	if is_instance_valid(target) and target is CollisionObject3D:
		exclude.append(target.get_rid())
	var ray := PhysicsRayQueryParameters3D.create(above, below, WORLD_LAYER, exclude)
	var support := get_world_3d().direct_space_state.intersect_ray(ray)
	return (not support.is_empty() and absf(support.position.y - foot_height) <= _step_height
		and support.normal.dot(Vector3.UP) >= cos(floor_max_angle))


func _update_detour(delta: float) -> void:
	if _detour_left <= 0.0:
		return
	_detour_left = maxf(_detour_left - delta, 0.0)
	if _detour_left == 0.0 or _navigation.is_navigation_finished():
		_detour_left = 0.0
		_route_target = Vector3.INF


func _route_around_ally(forward: Vector3, toward: Vector3, speed: float, delta: float) -> bool:
	var step := forward * (speed * delta + ALLY_STOP_PADDING)
	if not test_move(global_transform, step, _movement_contact, safe_margin, false, 4):
		_blocked_time = 0.0
		return false
	for index in _movement_contact.get_collision_count():
		var blocker := _movement_contact.get_collider(index) as Node3D
		if (blocker == null or not blocker.is_in_group(GUARDIAN_GROUP)
				or _movement_contact.get_normal(index).dot(forward) > -0.2):
			continue
		_blocked_time += delta
		if _detour_left > 0.0 or _blocked_time < ALLY_BLOCK_TIME:
			return true
		_blocked_time = 0.0
		var side := forward.cross(Vector3.UP)
		if side.dot(toward) < 0.0:
			side = -side
		for direction: Vector3 in [side, -side]:
			var candidate := global_position + direction * DETOUR_DISTANCE + forward * 0.10
			var projected := NavigationServer3D.map_get_closest_point(_navigation_map, candidate)
			var detour_step := (projected - global_position).slide(Vector3.UP)
			if projected.distance_to(candidate) <= 0.25 and not test_move(global_transform, detour_step):
				_detour_left = DETOUR_TIME
				_navigation.target_position = projected
				break
		return true
	_blocked_time = 0.0
	return false


func _reset_route() -> void:
	_route_target = Vector3.INF
	_replan_left = 0.0
	_yaw_speed = 0.0
	_blocked_time = 0.0
	_detour_left = 0.0


func _turn_to(heading: Vector3, delta: float) -> Vector3:
	if heading.is_zero_approx():
		_yaw_speed = 0.0
		return -global_basis.z.normalized()
	var error := angle_difference(global_rotation.y, atan2(-heading.x, -heading.z))
	var limit := deg_to_rad(turn_speed)
	var desired_speed := clampf(error * TURN_RESPONSE, -limit, limit)
	var max_change := deg_to_rad(TURN_ACCELERATION) * delta
	var step_limit := absf(error / delta)
	_yaw_speed = move_toward(_yaw_speed, clampf(desired_speed, -step_limit, step_limit), max_change)
	global_rotation.y = wrapf(global_rotation.y + _yaw_speed * delta, -PI, PI)
	return -global_basis.z.normalized()


func _update_gait(delta: float) -> void:
	var speed := _mover.get_velocity().slide(Vector3.UP).length()
	if speed < 0.12:
		_change_clip(IDLE)
		_animation.advance(delta)
	elif speed < (WALK_CYCLE_SPEED + RUN_CYCLE_SPEED) * 0.5:
		_change_clip(WALK)
		_animation.advance(delta * speed / WALK_CYCLE_SPEED)
	else:
		_change_clip(RUN)
		_animation.advance(delta * speed / RUN_CYCLE_SPEED)


func _change_clip(clip: StringName) -> void:
	if _animation.current_animation != clip:
		_animation.play(clip, 0.12)


func _on_terrain_stepped(_height_change: float) -> void:
	_stepped_this_tick = true


func _start_attack(attack: Attack) -> void:
	_active_attack = attack
	_reset_route()
	_next_attack = (_next_attack + 1) % _attacks.size()
	_attack_time = 0.0
	_hit = false
	_animation.play(attack.clip, 0.0)
	_animation.advance(0.0)


func _advance_attack(delta: float, player: CharacterBody3D, stats: PlayerStats) -> void:
	var previous_time := _attack_time
	var contact := _active_attack.contact
	var length := _active_attack.length
	_attack_time = minf(_attack_time + delta, length)
	if not _hit and stats != null and stats.health > 0.0 and previous_time <= contact.y and _attack_time >= contact.x:
		if _can_see(player) and _sweep_player(player, maxf(previous_time, contact.x), minf(_attack_time, contact.y)):
			_hit = true
			if stats.apply_damage(attack_damage) > 0.0:
				var presentation := player.get_node_or_null(^"PlayerPresentation") as PlayerPresentation
				if presentation != null:
					presentation.show_incoming_hit(global_position)
	_animation.seek(_attack_time, true, true)
	if _attack_time >= length:
		_active_attack = null
		_attack_time = -1.0
		_recovery_left = recovery_time


func _bind_sword() -> bool:
	var root := $Visual.find_child("DamageRoot", true, false) as Marker3D
	var tip := $Visual.find_child("DamageTip", true, false) as Marker3D
	if root == null or tip == null or _skeleton == null:
		return false
	var bone_mount := root.get_parent()
	while bone_mount != null and not bone_mount is BoneAttachment3D:
		bone_mount = bone_mount.get_parent()
	if not (bone_mount is BoneAttachment3D and bone_mount.is_ancestor_of(tip)):
		return false
	var attachment := bone_mount as BoneAttachment3D
	_blade_bone = _skeleton.find_bone(attachment.bone_name)
	_blade_base = attachment.to_local(root.global_position)
	_blade_tip = attachment.to_local(tip.global_position)
	return _blade_bone >= 0 and not _blade_base.is_equal_approx(_blade_tip)


func _blade_pose(time: float) -> Transform3D:
	_animation.seek(time, true, true)
	# Evaluate the hand directly so physics and the visible blade sample the same pose.
	_skeleton.force_update_all_bone_transforms()
	return _skeleton.global_transform * _skeleton.get_bone_global_pose(_blade_bone)


func _sweep_player(player: CharacterBody3D, start: float, end: float) -> bool:
	var previous := _blade_pose(start)
	var current := _blade_pose(end)
	var base_from := previous * _blade_base
	var base_to := current * _blade_base
	var tip_from := previous * _blade_tip
	var tip_to := current * _blade_tip
	var steps := maxi(1, ceili(maxf(base_from.distance_to(base_to), tip_from.distance_to(tip_to)) / SWEEP_SPACING))
	var space := get_world_3d().direct_space_state
	_blade_query.collision_mask = player.collision_layer
	for index in range(steps + 1):
		var fraction := float(index) / steps
		var base := base_from.lerp(base_to, fraction)
		var tip := tip_from.lerp(tip_to, fraction)
		var span := tip - base
		if span.is_zero_approx():
			continue
		_blade_shape.height = span.length() + CUT_RADIUS * 2.0
		_blade_query.transform = Transform3D(Basis(Quaternion(Vector3.UP, span.normalized())), (base + tip) * 0.5)
		for hit in space.intersect_shape(_blade_query):
			if hit.get("collider") == player:
				var near_target := Geometry3D.get_closest_point_to_segment(_body_center(player), base, tip)
				if _clear_ray(base, near_target, player):
					return true
	return false


func _can_see(player: CharacterBody3D) -> bool:
	return _clear_ray(global_position + Vector3.UP * EYE_HEIGHT, _body_center(player), player)


func _clear_ray(from: Vector3, to: Vector3, player: CharacterBody3D) -> bool:
	if from.is_equal_approx(to):
		return true
	_cover_query.from = from
	_cover_query.to = to
	_cover_query.exclude = [get_rid(), player.get_rid()]
	_cover_query.collision_mask = collision_mask
	return get_world_3d().direct_space_state.intersect_ray(_cover_query).is_empty()


func _body_center(player: CharacterBody3D) -> Vector3:
	var body := player.get_node_or_null(^"CollisionShape3D") as CollisionShape3D
	return body.global_position if body != null else player.global_position + Vector3.UP
