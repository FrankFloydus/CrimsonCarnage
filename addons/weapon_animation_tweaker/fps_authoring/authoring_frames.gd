@tool
extends RefCounted
## Converts the Tweaker's frame grid to the seconds stored by Godot animations.

const FPS := 30
const STEP := 1.0 / FPS


static func to_frame(seconds: float) -> int:
	return roundi(seconds * FPS)


static func to_seconds(frame: int) -> float:
	return frame * STEP


static func snap(seconds: float) -> float:
	return to_seconds(to_frame(seconds))


static func last_frame(duration: float) -> int:
	# Animation track times can round trip through 32-bit floats.
	return maxi(0, floori(duration * FPS + 0.00001))


static func snap_in_clip(seconds: float, duration: float) -> float:
	return to_seconds(clampi(to_frame(seconds), 0, last_frame(duration)))
