extends Node
## Drives the first-person sword poses on the playable arms rig.

## Emitted once per slash that removes health from at least one target.
signal slash_landed

const WeaponSwaySettings := preload("res://scripts/melee/weapon_sway_settings.gd")
const BobStyleResource := preload("res://scripts/melee/weapon_bob_style.gd")
const ProceduralGripIK := preload("res://scripts/player/procedural_grip_ik.gd")
const WeaponWallClearance := preload("res://scripts/melee/weapon_wall_clearance.gd")
const PlayerMeleeContact := preload("res://scripts/melee/player_melee_contact.gd")
const MOVE_ACTION := &"move"
const IDLE := &"arms/Idle_copy"
const RIGHT_SLASH := &"arms/Attack_RightSlash"
const LEFT_SLASH := &"arms/Attack_LeftSlash"
const CONTACT_START := &"ContactStart"
const CONTACT_END := &"ContactEnd"
const CHAIN_OPEN := &"ChainOpen"

## Gameplay camera that defines the axes and origin of the procedural motion.
@export var camera: Camera3D
## First-person arms and swords, parented to the gameplay camera.
@export var viewmodel: Node3D
## Arm modifier that applies the offsets after the keyed FK or IK pose.
@export var grip_ik: ProceduralGripIK

@export_group("Weapon Sway")
## Look sway, breathing, directional carry, gait, takeoff, and landing.
@export var sway_settings: WeaponSwaySettings

@export_group("Weapon Clearance")
## Physics layers used for sword clearance. Clearing all layers disables the collision correction.
@export_flags_3d_physics var clearance_mask: int = 1
## Extra space in meters between the sword bounds and world collision.
@export_range(0.0, 0.2, 0.001, "suffix:m") var clearance_padding: float = 0.025
## Time in seconds to return from full collision fit as space opens up.
@export_range(0.0, 2.0, 0.001, "suffix:s") var clearance_recovery_time: float = 0.12
## Smallest world scale permitted when fitting the viewmodel around the camera.
## Raise this to leave more depth between the arms and the near plane.
@export_range(0.25, 1.0, 0.01, "suffix:×") var clearance_minimum_scale: float = 0.35

@export_group("Sword Attack")
## Health points removed from each target struck by the active sword.
@export_range(0.0, 150.0, 0.5, "or_greater", "suffix:HP") var slash_damage := 25.0

var _rig := CrimsonWeaponRig.new()
var _configured_sway: WeaponSwaySettings
var _preview_style: BobStyleResource
var _mover_controls: Controls
var _excluded: Array[RID]
var _clearance: Array[WeaponWallClearance]
var _viewmodel_rest: Transform3D
var _viewmodel_scale := 1.0
var _was_grounded := false
var _sword_form_active := true
var _stepped_this_tick := false
var _animation: AnimationPlayer
var _contacts: PlayerMeleeContact
var _active_sweep: MeleeSweep3D
var _next_slash := RIGHT_SLASH
var _slash_time := 0.0
var _slash_length := 0.0
var _contact_start := 0.0
var _contact_end := 0.0
var _chain_open := 0.0
var _previous_blade := Transform3D.IDENTITY
var _previous_motion_point := Vector3.ZERO
var _slash_queued := false
var _slash_hit := false
var _sway_weight := 1.0

@onready var _body := get_parent() as CharacterBody3D
@onready var _right_sweep := $RightBladeSweep as MeleeSweep3D
@onready var _left_sweep := $LeftBladeSweep as MeleeSweep3D


func _ready() -> void:
	_excluded = [_body.get_rid()]
	_viewmodel_rest = viewmodel.transform
	_animation = viewmodel.get_node(^"AnimationPlayer") as AnimationPlayer
	_animation.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_contacts = PlayerMeleeContact.new(_body, camera)
	for sweep: MeleeSweep3D in [_right_sweep, _left_sweep]:
		sweep.dispatch_hit_receivers = false
		sweep.surface_contact.connect(_receive_sword_contact)
	for grip in [grip_ik.left_grip, grip_ik.right_grip]:
		if grip != null:
			_clearance.append(WeaponWallClearance.new(grip))
	_sync_rig_settings()
	_was_grounded = _body.is_on_floor()
	grip_ik.start_gameplay()


func _physics_process(delta: float) -> void:
	viewmodel.transform = _viewmodel_rest
	var previous_time := _slash_time
	if _active_sweep != null:
		_slash_time = minf(_slash_time + delta, _slash_length)
		_animation.seek(_slash_time, true, true)
	else:
		_animation.advance(delta)
	var grounded := _body.is_on_floor() or _stepped_this_tick
	_stepped_this_tick = false
	if not _sword_form_active:
		grip_ik.advance_pose(delta, camera, Transform3D.IDENTITY, Transform3D.IDENTITY)
		return
	_sync_rig_settings()
	var world_velocity := _body.get_real_velocity()
	var travel := _body.get_position_delta()
	if _was_grounded and not grounded and _body.velocity.dot(_body.up_direction) > 0.0:
		_rig.play_takeoff_motion()
	_was_grounded = grounded

	var steering := _mover_controls != null and not _mover_controls.vector(MOVE_ACTION).is_zero_approx()
	if grounded:
		travel -= _body.get_platform_velocity() * delta
	var ground_travel := Vector2(travel.x, travel.z)
	var braking := _mover_controls != null and not steering and not ground_travel.is_zero_approx()
	_rig.advance(
		delta, Vector2(world_velocity.x, world_velocity.z), ground_travel, _body.global_basis,
		grounded, false, braking, Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, false
	)
	_sway_weight = move_toward(_sway_weight, 0.0 if _active_sweep != null else 1.0, delta / 0.08)
	var left := Transform3D.IDENTITY.interpolate_with(_rig.get_sway(true, false, 1.0), _sway_weight)
	var right := Transform3D.IDENTITY.interpolate_with(_rig.get_sway(false, false, 1.0), _sway_weight)
	grip_ik.advance_pose(delta, camera, left, right)
	_fit_viewmodel(delta)
	if _active_sweep != null:
		_trace_slash(previous_time)


## Receives committed movement events and observes mapped steering for braking.
func bind_mover(controls: Controls, movement: Mover) -> void:
	_mover_controls = controls
	movement.landed.connect(play_landing_motion)
	movement.terrain_stepped.connect(_on_terrain_stepped)


## Starts the next alternating slash or buffers one during the current slash's recovery.
func request_slash() -> bool:
	if not _sword_form_active:
		return false
	if _active_sweep != null:
		if _slash_time < _chain_open:
			return false
		_slash_queued = true
		return true
	if not _animation.has_animation(_next_slash):
		return false
	var attack := _animation.get_animation(_next_slash)
	var clip := WeaponAnimationClip.from_animation(attack)
	_contact_start = _marker_time(attack, clip, CONTACT_START)
	_contact_end = _marker_time(attack, clip, CONTACT_END)
	if not (0.0 <= _contact_start and _contact_start < _contact_end and _contact_end <= attack.length):
		push_error("%s needs ContactStart and ContactEnd inside the clip." % _next_slash)
		return false
	_chain_open = _marker_time(attack, clip, CHAIN_OPEN)
	_chain_open = minf(_chain_open, attack.length) if _chain_open >= 0.0 else _contact_end
	_slash_time = 0.0
	_slash_length = attack.length
	_slash_hit = false
	_active_sweep = _right_sweep if _next_slash == RIGHT_SLASH else _left_sweep
	_active_sweep.begin_swing()
	_contacts.begin_slash()
	_previous_blade = _active_sweep.sample_pose()
	_previous_motion_point = _active_sweep.sample_motion_point()
	_animation.play(_next_slash, 0.0)
	_next_slash = LEFT_SLASH if _next_slash == RIGHT_SLASH else RIGHT_SLASH
	return true


## Accumulates the pitch and yaw applied by Look between physics ticks.
func add_look_turn(angles: Vector2) -> void:
	if _sword_form_active:
		_rig.add_look_turn(angles)


## Previews a style on this player. Passing null restores the saved gait style.
func preview_bob_style(style: BobStyleResource) -> void:
	_preview_style = style
	_rig.preview_bob_style(style)


## Plays the sword landing pose for the reported pre-contact impact speed in meters per second.
func play_landing_motion(impact_speed: float) -> void:
	if _sword_form_active:
		_sync_rig_settings()
		_rig.play_landing_motion(impact_speed)


## Suspends motion and hides the wrist-mounted swords in Spellcaster form.
func set_sword_form_active(active: bool) -> void:
	if active == _sword_form_active:
		return
	_sword_form_active = active
	grip_ik.set_swords_present(active)
	if active:
		_was_grounded = _body.is_on_floor()
	else:
		if _active_sweep != null:
			_active_sweep = null
			_slash_queued = false
			_animation.play(IDLE, 0.12)
		_viewmodel_scale = 1.0
		_rig = CrimsonWeaponRig.new()
		_rig.configure(sway_settings)
		_rig.preview_bob_style(_preview_style)


func _trace_slash(previous_time: float) -> void:
	var blade := _active_sweep.sample_pose()
	var motion_point := _active_sweep.sample_motion_point()
	var elapsed := _slash_time - previous_time
	if elapsed > 0.0 and previous_time < _contact_end and _slash_time >= _contact_start:
		var from := clampf((_contact_start - previous_time) / elapsed, 0.0, 1.0)
		var to := clampf((_contact_end - previous_time) / elapsed, 0.0, 1.0)
		var direction := (motion_point - _previous_motion_point).normalized()
		if direction.is_zero_approx():
			direction = -camera.get_camera_transform().basis.z
		_active_sweep.trace_segment(_previous_blade.interpolate_with(blade, from),
				_previous_blade.interpolate_with(blade, to), _excluded, null, direction)
	_previous_blade = blade
	_previous_motion_point = motion_point
	if _slash_time >= _slash_length:
		_active_sweep = null
		var follow_up := _slash_queued
		_slash_queued = false
		if not follow_up or not request_slash():
			_animation.play(IDLE, 0.12)


func _receive_sword_contact(body: CollisionObject3D, point: Vector3, normal: Vector3, direction: Vector3) -> void:
	var cover_mask := clearance_mask | _active_sweep.collision_mask
	if _contacts.apply_contact(body, point, normal, direction, slash_damage, cover_mask) and not _slash_hit:
		_slash_hit = true
		slash_landed.emit()


func _marker_time(animation: Animation, clip: WeaponAnimationClip, name: StringName) -> float:
	var tweaker_time := clip.get_marker_time(name) if clip != null else -1.0
	if tweaker_time >= 0.0:
		return tweaker_time
	return animation.get_marker_time(name) if animation.has_marker(name) else -1.0


func _fit_viewmodel(delta: float) -> void:
	if clearance_mask == 0:
		_viewmodel_scale = 1.0
		return
	var minimum := clearance_minimum_scale
	for sword in _clearance:
		minimum = maxf(minimum, sword.get_minimum_scale(camera, clearance_padding))
	var limit := 1.0
	for sword in _clearance:
		limit = minf(limit, sword.get_scale_limit(camera, clearance_mask, clearance_padding, minimum, _excluded))
	if limit > _viewmodel_scale and clearance_recovery_time > 0.0:
		var recovery := (1.0 - clearance_minimum_scale) * delta / clearance_recovery_time
		limit = move_toward(_viewmodel_scale, limit, recovery)
	_viewmodel_scale = maxf(limit, minimum)
	if _viewmodel_scale < 1.0:
		# Scale around the eye so the rendered hands and blades keep their original proportions.
		var eye := camera.to_local(camera.get_camera_transform().origin)
		viewmodel.transform = Transform3D(
				_viewmodel_rest.basis.scaled(Vector3.ONE * _viewmodel_scale),
				eye.lerp(_viewmodel_rest.origin, _viewmodel_scale)
		)


func _on_terrain_stepped(_height_change: float) -> void:
	_stepped_this_tick = true


func _sync_rig_settings() -> void:
	if _configured_sway != sway_settings:
		_configured_sway = sway_settings
		_rig.configure(sway_settings)
