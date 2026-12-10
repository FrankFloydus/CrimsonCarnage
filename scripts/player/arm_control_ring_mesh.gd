@tool
extends TorusMesh
## A torus aligned with the control's local X axis.

const RING_TO_BONE := Transform3D(Vector3.DOWN, Vector3.RIGHT, Vector3.BACK, Vector3.ZERO)

## Signed distance along the bone's local X axis from its rotation pivot, in meters.
@export var offset: float = 0.0:
	set(value):
		offset = value
		request_update()


func _create_mesh_array() -> Array:
	var torus := TorusMesh.new()
	torus.inner_radius = inner_radius
	torus.outer_radius = outer_radius
	torus.rings = rings
	torus.ring_segments = ring_segments

	var arrays := torus.get_mesh_arrays()
	var mesh_transform := RING_TO_BONE
	mesh_transform.origin.x = offset
	arrays[Mesh.ARRAY_VERTEX] = mesh_transform * (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	arrays[Mesh.ARRAY_NORMAL] = RING_TO_BONE * (arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array)
	var tangents := arrays[Mesh.ARRAY_TANGENT] as PackedFloat32Array
	for i in range(0, tangents.size(), 4):
		var x := tangents[i]
		tangents[i] = tangents[i + 1]
		tangents[i + 1] = -x
	arrays[Mesh.ARRAY_TANGENT] = tangents
	return arrays
