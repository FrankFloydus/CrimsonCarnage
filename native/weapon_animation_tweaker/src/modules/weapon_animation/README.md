<!-- Copyright Francesco Di Blasi 2026 - All Rights Reserved -->

# Weapon animation resources

This module reads animation metadata and registers the native resources used by existing clips and combos. The [Weapon Animation Tweaker](../../../../../addons/weapon_animation_tweaker/plugin.cfg) owns PlayerArms authoring.

## Read animation data in gameplay

`CrimsonWeaponAnimationClip.from_player(player, key)` reads a detached clip snapshot. Use `sample_curve(name, seconds, fallback)` for authored float curves, `get_marker_time(name)` for named points, and `get_events_crossed(from_seconds, to_seconds)` to inspect the markers and notify events crossed in one step. Native Godot animation markers are stored independently.

`CrimsonWeaponAnimationTracks` stores clip markers, notify lanes, and float curves in the `weapon_tweaker_tracks` metadata field. `CrimsonWeaponAnimationCombo` stores clip order, named or numeric endpoints, blend durations, and loop behavior. The readers accept compatible fields saved by the original scripts and preserve their source library keys. Keep the old resource scripts available while existing assets reference their paths. [Runtime API and examples](../../../../../docs/weapon_animation_clip_api.md)
