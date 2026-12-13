# Water authoring

Open **Terrain → Rivers** in a scene with terrain. Use **Draw New** or **Extend** to edit the river. Use **Standalone Effects** to place waterfalls and rock foam. Use Undo and Redo to revise placement, and save the scene with **Ctrl+S**.

## Draw a river

1. Select **Draw New**. Click the upstream start, then keep clicking downstream. The river surface follows the spline and uses the current direction along it. Press **Enter**, **Escape**, or **Finish Drawing** to stop placing points.
2. Select the river or one of its point markers. The marker positions, tangent handles, and widths define the banks. Use **Extend** to add points downstream.
3. Set **Flow Speed** and **Water Profile** on the river. Use **Make Unique** if you want a profile for this river alone. To author a river using standard Godot **Path3D** controls, instance **Spline River** and set its **Width**, **Control Point Widths**, and **Flow Speed** in the Inspector.

**Draw Offset** sets the height above the terrain hit. **Carve Channel** cuts the bed and blends the banks into the surrounding terrain.

## Place a waterfall

1. Open **Standalone Effects → Place Waterfall**. Click the crest and then the lower toe where the water lands. **Snap to Surface** uses the terrain and scene colliders. **Surface Offset** sets height above the hit. Turn snapping off and set **Plane Y** before each click to place on a horizontal plane.
2. Set **Width**, **Drop**, **Run**, **Entry Flow Speed**, and **Flow Acceleration** in the Inspector. Enable **Editable Children** to move the **Crest** and **Toe** markers or adjust the approach, falling water, foam, mist, and splash individually.
3. Align the upstream river's last spline point with the crest and the downstream river's first point with the toe. Match their water heights and widths. If the adjoining river supplies either surface, hide **UpperWater** or **LowerWater** on the waterfall.

[Waterfall controls](waterfall/README.md)

## Add foam at a rock

1. Select the river and choose **Place Rock Foam**, then click the rock. The effect uses the local water height and downstream direction. You can also place one independently and rotate its local **+Z** downstream.
2. Set **Rock Size**, **Wake Length**, **Flow Speed**, foam opacity, and airborne splash settings in the Rock Contact Inspector. Adjust each instance to its rock and current.

[Rock contact controls](river/README.md)

## Standalone scenes

| Scene | Use |
| --- | --- |
| [Spline River](../water_fx/river/spline_river.tscn) | A live water surface driven by an ordinary editable Godot Path3D. |
| [Waterfall Starter](../water_fx/waterfall/waterfall_starter.tscn) | A waterfall with independent approach, face, and impact components. |
| [Rock Contact](../water_fx/river/rock_contact.tscn) | Waterline foam, downstream wake, and airborne spray. |

All three scenes can also be dragged from the FileSystem dock into a level.

## Standing water and Dynamic Sky

Set standing water on a Terrain in **Terrain → Manage**. Assign [Coast Water](../coast_water.tres) for broad standing surfaces or [Inland River](../inland_river_water.tres) for a freshwater reach. A water profile controls shallow and deep colors, reflection and refraction, Fresnel reflectance, and solar glints. The water renderer handles the wet camera transition and wakes on the standing water surface.

Terrain water and native rivers connect to the Dynamic Sky rig in the same World3D automatically, both in the editor and during play. The supplied standalone river and waterfall scenes include [Water Weather](../water_fx/water_weather.tscn). It supplies local rainfall and solar radiance and lights the waterfall's foam layers with the scene's daylight, moonlight and ambient lighting.

Add a Dynamic Sky [Water Region](../../../addons/dynamic_sky/weather/exposure/water_region.tscn) over a pool or level reach to suppress the rig's atmospheric particles and lens effects below that surface.

[River Gravel](../../materials/river_gravel.tres), [Wet River Stone](../../materials/river_stone_wet.tres) and [Mossy River Stone](../../materials/river_stone_wet_moss.tres) are WeatherMaterial3D resources for submerged beds and banks. Use the mossy material on the intended moss-covered rock surface. Solid materials receive the active sky's PBR surface deposits. Liquid and foam use their own water optics and effect shaders.
