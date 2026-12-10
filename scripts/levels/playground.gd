extends Node3D
## Previews the player's screen effects, directional damage HUD, and weapon gait styles.

const DAMAGE_PREVIEW_DISTANCE := 8.0
const BOB_STYLES := [
	preload("res://data/melee/bob_styles/balanced.tres"),
	preload("res://data/melee/bob_styles/light_footed.tres"),
	preload("res://data/melee/bob_styles/long_stride.tres"),
	preload("res://data/melee/bob_styles/heavy_braced.tres"),
]

@onready var _player: Node3D = $Player
@onready var _weapon_motion := $Player/WeaponMotion
@onready var _presentation: PlayerPresentation = $Player/PlayerPresentation


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	var code := key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode
	if code == KEY_P:
		_presentation.toggle_painterly_preview()
		get_viewport().set_input_as_handled()
		return
	var style_index := code - KEY_1
	if key.alt_pressed and style_index >= 0 and style_index < BOB_STYLES.size():
		_weapon_motion.preview_bob_style(BOB_STYLES[style_index])
		get_viewport().set_input_as_handled()
		return
	if code < KEY_1 or code > KEY_8:
		return

	var angle := float(code - KEY_1) * PI / 4.0
	var local_direction := Vector3(sin(angle), 0.0, -cos(angle))
	var world_offset := _player.global_basis * local_direction * DAMAGE_PREVIEW_DISTANCE
	_presentation.show_incoming_hit(_player.global_position + world_offset)
	get_viewport().set_input_as_handled()
