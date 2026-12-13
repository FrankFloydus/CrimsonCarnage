extends VBoxContainer
## Adds temporary music and acoustic requests to the debug F9 panel.

const EXPLORATION := "res://data/audio/music_types/test_exploration.tres"
const COMBAT := "res://data/audio/music_types/test_combat.tres"
const REVERB_CUE := "res://data/audio/sound_descriptors/test_reverb_cue.tres"
const ACOUSTIC_SPACES := [
	"",
	"res://data/audio/acoustic_spaces/stone_hall.tres",
	"res://data/audio/acoustic_spaces/wood_room.tres",
	"res://data/audio/acoustic_spaces/deep_cavern.tres",
]

var _manager: Node
var _exploration_token := 0
var _combat_token := 0
var _cue_token := 0

@onready var _refresh_timer: Timer = $Refresh
@onready var _active_music: Label = $ActiveMusic
@onready var _start_button: Button = $MusicActions/StartCombat
@onready var _end_button: Button = $MusicActions/EndCombat
@onready var _stop_button: Button = $MusicActions/StopTest
@onready var _reverb: OptionButton = $ReverbActions/Room
@onready var _play_cue_button: Button = $ReverbActions/PlayCue
@onready var _active_space: Label = $ActiveSpace


func _ready() -> void:
	_manager = get_node_or_null("/root/GameAudio")
	visible = OS.is_debug_build() and _manager != null and _manager.has_method(&"get_active_music")
	if visible:
		for room in ["Original", "Stone Hall", "Wood Room", "Deep Cavern"]:
			_reverb.add_item(tr(room))
		_reverb.select(0)
		_update_status()


func _exit_tree() -> void:
	if is_instance_valid(_manager) and _manager.is_inside_tree() and _manager.has_method(&"get_active_music"):
		_clear_test()


func _visibility_changed() -> void:
	if _refresh_timer == null:
		return
	if is_visible_in_tree() and is_instance_valid(_manager):
		_update_status()
		_refresh_timer.start()
	else:
		_refresh_timer.stop()


func _configure_exploration() -> bool:
	if _exploration_token == 0:
		var music := load(EXPLORATION)
		if music != null:
			_exploration_token = int(_manager.call(&"push_music", music))
	return _exploration_token != 0


func _start_exploration() -> void:
	_end_combat()
	_configure_exploration()
	_update_status()


func _start_combat() -> void:
	if _configure_exploration() and _combat_token == 0:
		var music := load(COMBAT)
		if music != null:
			_combat_token = int(_manager.call(&"push_music", music))
	_update_status()


func _end_combat() -> void:
	if _combat_token != 0:
		_manager.call(&"pop_music", _combat_token)
		_combat_token = 0
	_update_status()


func _select_reverb(index: int) -> void:
	if index == 0:
		_manager.call(&"clear_acoustic_space", self)
	elif index > 0 and index < ACOUSTIC_SPACES.size():
		var space := load(ACOUSTIC_SPACES[index])
		if space != null:
			_manager.call(&"set_acoustic_space", self, space, 1000000)
	_update_status()


func _play_cue() -> void:
	var cue := load(REVERB_CUE)
	if cue != null and (_cue_token == 0 or not _manager.call(&"is_sound_active", _cue_token)):
		_cue_token = int(_manager.call(&"play_sound", cue))
	_update_status()


func _clear_test() -> void:
	if _combat_token != 0:
		_manager.call(&"pop_music", _combat_token)
		_combat_token = 0
	if _exploration_token != 0:
		_manager.call(&"pop_music", _exploration_token)
		_exploration_token = 0
	if _cue_token != 0:
		_manager.call(&"stop_sound", _cue_token)
		_cue_token = 0
	_manager.call(&"clear_acoustic_space", self)


func _stop_test() -> void:
	_clear_test()
	_reverb.select(0)
	_update_status()


func _update_status() -> void:
	if not is_instance_valid(_manager):
		return
	var current_music := _manager.call(&"get_active_music") as Resource
	var current_space := _manager.call(&"get_active_acoustic_space") as Resource
	_active_music.text = tr("Music: %s") % (current_music.resource_name if current_music != null else tr("None"))
	_active_space.text = tr("Acoustic space: %s") % (current_space.resource_name if current_space != null else tr("None"))
	var cue_playing := _cue_token != 0 and bool(_manager.call(&"is_sound_active", _cue_token))
	_start_button.disabled = _combat_token != 0
	_end_button.disabled = _combat_token == 0
	_stop_button.disabled = not cue_playing and _combat_token == 0 and _exploration_token == 0 and _reverb.selected <= 0
	_play_cue_button.disabled = cue_playing
