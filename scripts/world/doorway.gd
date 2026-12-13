extends StaticBody3D
## Paired door. The destination's Arrival marker places the explorer on the walkable side.

## Optional level to load. Leave empty when the paired door is in the current level.
@export_file("*.tscn") var destination_scene: String

## Path to the other Doorway. Relative to this door locally, or to the root of Destination Scene.
@export_node_path("StaticBody3D") var destination_door: NodePath


## Validate both ends before abandoning the current level.
func traverse(explorer: CharacterBody3D) -> bool:
	if destination_door.is_empty() or destination_door.is_absolute():
		return false
	if destination_scene.is_empty():
		var paired := get_node_or_null(destination_door)
		if not _valid_destination(paired, explorer):
			return false
		return paired._place_explorer(explorer)

	if not ResourceLoader.exists(destination_scene, "PackedScene"):
		return false
	var packed := load(destination_scene) as PackedScene
	if packed == null or not packed.can_instantiate():
		return false
	var level := packed.instantiate()
	if level == null:
		return false
	var other := level.get_node_or_null(destination_door)
	var player := level.get_node_or_null("Player") as CharacterBody3D
	if not _valid_destination(other, player):
		level.free()
		return false

	# All destination nodes have entered the tree before the new player's first physics tick.
	player.ready.connect(other._place_explorer.bind(player), CONNECT_ONE_SHOT)
	if get_tree().change_scene_to_node(level) != OK:
		level.free()
		return false
	return true


func _valid_destination(door: Node, player: CharacterBody3D) -> bool:
	if door == null or door == self or door.get_script() != get_script():
		return false
	if player == null or not player.has_method(&"arrive_at_door"):
		return false
	var marker := door.get_node_or_null("Arrival") as Marker3D
	return marker != null and not Vector2(marker.position.x, marker.position.z).is_zero_approx()


func _place_explorer(player: CharacterBody3D) -> bool:
	var marker: Marker3D = $Arrival
	var away := marker.global_position - global_position
	away.y = 0.0
	if away.is_zero_approx():
		return false
	# Respect hand-authored headings, but never let a reversed marker face the door.
	var forward := -marker.global_basis.z
	forward.y = 0.0
	if forward.dot(away) <= 0.0:
		forward = away
	player.arrive_at_door(marker.global_position, forward)
	return true
