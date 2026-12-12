# Landscape and world streaming

The [world module in Dread Engine](../../godot/modules/crimson_world) contains the Landscape editor and terrain runtime. Use the project's `Godot_RPG.exe` to open scenes with these native classes.

## Authoring terrain

Open **Terrain** or **Foliage** in the main editor tabs to work on the current scene's landscape in the shared 3D viewport. The workspace uses the scene terrain when the selection is empty or points to a different object. **Manage** creates the heightfield, imports height and paint maps, and lets you add, remove, or move terrain components. **Sculpt** edits heights, ramps, erosion, holes, and region selections. **Paint** uses named material targets and edit layers. **Rivers** also live in **Terrain**.

Manage the cell size and sampling resolution when creating or importing terrain. Terrain samples use the local X/Z plane in metres, starting at the positive-facing corner of the heightfield. Heightmap import and export preserve grayscale 16-bit samples. Shift + mouse wheel changes the Sculpt and Paint brush size. Ctrl + mouse wheel changes Sculpt strength.

Save the scene normally with **Ctrl+S**. Godot stores the editable height, paint, foliage, and component data and bakes the terrain render geometry, collision, and distant terrain. Keep the scene and its terrain storage directory together. To edit a shared landscape, open its source scene. A parent scene with **Editable Children** stores terrain overrides in its own directory. **Save As**, **Save Branch as Scene**, and scene duplication in the FileSystem create an independent storage directory for terrain owned by the copied scene.

Edit the dunes directly in [Desert Dunes](../scenes/levels/desert_dunes.tscn). The Playground has its own terrain and storage. Painted palms use the trunk capsule set on their foliage type.

Dynamic Sky uses fixed-width PCF for the sun and moon. The sun's **Angular Distance** is 0°, which selects PCF while the time of day continues to update the light direction. The Desert Dunes sun uses an 80 m pancake size and a 100 m directional shadow range to retain long shadows at low sun angles. The cascades blend near their boundaries, and a margin keeps nearby off-screen casters available to the filter when the camera turns.

Forward+ can resolve directional shadows into a separate screen-space mask using 16 fixed depth comparisons and the 4096 × 4096 directional shadow atlas. With **Blend Splits** enabled, the resolved mask and direct fixed filter blend each adjacent pair near the far edge of the finer cascade. The **Screen Space Resolve Temporal** setting stabilizes only shadow visibility by reprojecting the previous mask. Newly visible surfaces and camera cuts use the current frame. The terrain reads the mask where its opaque fragments match the depth prepass, including around the visibility cutouts used for cave entrances. Transparent water and alpha-cutout foliage sample the shadow atlas directly. The temporal mask works independently of scene antialiasing and preserves the terrain's texture. Verify changes in Desert Dunes at 07:00 and 11:00 with both stationary and moving cameras, including the point where palm shadows meet the ground.

**Basis Update Interval** samples the directional shadow orientation every 0.1 seconds while the camera is stationary. Camera movement, camera cuts and large light direction changes refresh the orientation immediately. The sky, lighting, and moving shadow casters continue to update at their regular rates. Set the interval to `0.0` and restart the project to sample the light direction every frame.

Desert Dunes uses **Balanced** volumetric clouds. The cloud pass runs at half resolution and keeps the existing weather profiles and cloud shadow projection. In the Dynamic Sky node, choose **High** for a full-resolution cloud pass.

## Painting foliage

See the [vegetation authoring instructions](../vegetation/AGENTS.md) for branch fragments, PBR atlas baking, and shadow verification.

Open **Foliage** to show the palette in the Inspector column. **+ Foliage** opens a searchable catalogue with thumbnails. Use the palette search and tag filter to narrow the visible tiles. Check a tile to include that type in brush operations. Click a tile to open its properties below the palette, including density, variation, tags, alignment, spacing, and collision. Hover over a property name for its description.

The catalogue lists foliage presets and scans the configured asset folders recursively for meshes and scenes. The defaults are `res://models/` and `res://world/foliage/`. Put other paintable props in subfolders such as `res://models/environment/rocks/`, or add another root under **Project Settings → Dread → Foliage → Asset Folders**. **Browse Project Files** and drag-and-drop also accept assets elsewhere in the project. Click a property group heading to collapse or expand its fields. Thumbnails frame visible geometry and hide the shadow-only meshes.

Right-click a palette tile for **Replace With…**, activation, saving, removal, and type-specific selection. Replacement preserves the painted instance transforms and is undoable. **Select All Instances** and **Deselect All Instances** act on the tile's type. **Select Invalid Instances** finds placements that fail the active placement filters. In **Select** mode click an instance in the 3D viewport to reveal the move, rotate, and scale gizmo. Hold **Ctrl** to toggle individual instances in the selection. The selected meshes follow the gizmo during a drag. Release to record one undoable edit, or right-click during the drag to restore the original positions. Save the scene to keep manual transforms.

Each foliage type sets its **Density** per 100 m². **Paint Density** multiplies that density and sets the target within the brush radius. The viewport draws a dome aligned to the surface under the cursor. **Erase Density** uses the same base density to set how many instances to keep. Set it to zero to clear the brush volume. Hold Shift while painting to erase. **Paint On** restricts the brush to terrain, meshes, or both.

**Single** uses the hit under the small marker. **All Enabled** places one of each eligible checked type per click. **Cycle Through** advances through the checked types as each placement succeeds. Single placement still observes the type's spacing and surface rules. Save the foliage with the scene.

The two **Leafless Low Scrub** variants painted in Desert Dunes use 38 small alpha-cutout branch fragments and 180 visible triangles per model. The curved fragments use a PBR atlas baked from the project's original branches. Their separate 40-triangle shadow meshes retain the previous alpha mask and wind settings. The plants retain their authored ground pivot. The nearby **Shrub** uses 13 rooted stems, 52 attached branchlets and 208 folded leaves, with separate low-detail stem and crown shadow meshes. **Desert Dune Grass** and **Spinifex Grass** use rooted, folded blades that fill the entire clump and keep their authored footprint. The three **Reeds** variants use 36 triangles per model across three groups of stalks with a shared PBR atlas. The card textures generate mipmaps at their authored alpha-test thresholds to preserve coverage at distance. In Desert Dunes the Sun uses a depth bias of `0.04` to maintain contact in low-angle light.

Single-surface plants can declare a local `castShadowMesh` resource in their glTF wind metadata. The importer adds it as a shadow-only mesh for painted foliage and scene instances. Keep its AABB and contact footprint aligned to the visible mesh. A plant can also declare `castShadowAlpha` to use a dedicated alpha map on the same UVs.

The two Leafless variants opt into the vegetation lighting shader through their glTF `vegetationLighting` profile. That profile uses pigment-tinted diffuse fill in backlight and reduces hard highlights in direct sun. The material still receives Dynamic Sky wind, wetness and deposits. Its shadow-only material keeps the separate alpha map.

Trees can specify `castShadowRole` and a local `castShadowAlpha` to change the cutout used by a shadow-only part. Coconut Palm uses a simpler frond mask with coverage-preserving mipmaps. Its cast silhouette is held in light wind and regains full deformation as wind speed reaches 6 m/s. Forward+ also anchors the closest directional cascade to the ground during daylight to keep the sampling grid stable as the Sun moves.

## Paint and weather

The [stock palette](../world/materials/landscape/) supplies `WeatherMaterial3D` resources for the Paint panel and `TerrainAutoMaterial`. The terrain shader blends albedo, normals, roughness, metallic and occlusion from manual paint and the automatic slope, elevation, shore, and ground-cover rules. The portion painted with weather-enabled surfaces receives Dynamic Sky deposits. The base terrain material controls the shared deposit profile. [Terrain weather shader](../shaders/landscape/terrain_weather.gdshaderinc)

Use roughness maps and the material's **Metallic Specular** slider to tune the palette. The imported stock maps translate the former shininess values into perceptual roughness. For desert terrain, use the saved sand material and dune scene as an authoring reference.

## Water and weather

Enable water in **Terrain → Manage** or create a river from **Terrain → Rivers**. In a scene with Dynamic Sky, terrain water and rivers automatically receive weather in the editor and during play. The sky in the same 3D world supplies rain, wind and the dominant directional light. The renderer supplies the sky reflections, and waterfall foam and spray follow the scene lighting. Terrain water uses a built-in optical profile until you assign a **Water Profile**. **Rivers → Standalone Effects** places waterfalls and foam around rocks in the edited scene. [Water authoring](../world/environment/water_fx/README.md)

In Forward+, standing terrain water matches its screen-space reflections to the camera pose that produced them. A newly rebuilt reflection texture fades in once it is available. Views with a different camera can use the fallback reflection. The local reflection probe stays over the authored water coverage as the camera moves. Significant changes in sky or lighting can still refresh the probe.

## Streaming

Place a terrain directly under `StreamingWorld`, giving the world and terrain the same cell size. Set the world's bounds in metres and assign a `Node3D` as its streaming source. Baked cells near the source load geometry, collision, foliage, and authored content. Distant landscape tiles and landmarks maintain the surrounding view. The streaming origin follows the source by whole cells and the terrain projection remains anchored to the authored world.

During play with Jolt, the world prepares the collision shape of a nearby baked terrain cell before it enters the active range. When a cell is needed before its collision is ready, it loads the collision immediately with the rest of the cell.

Authored 3D children of the terrain, such as rock formations and rivers, stay aligned with the ground when the streaming origin shifts during play or when starting from **Play from Here**.

`StreamingWorldCell` resources assign content to cells. Use the 3D editor's **World Streaming** controls to inspect cells and set a playtest start. **Show Runtime Debug** sets the initial minimap visibility at runtime. Press F3 to toggle it during play. After copying or moving a baked world, check the scene's terrain storage path and each external cell resource under the streaming node.

## Cave authoring

Open **Caves** and choose **New Cave Workshop** to draw passages and shape them with adders and cutters. **New Cave Graph** creates a waypoint-based cave for paths, chambers, stairs and modules. Save scene-owned caves with **Ctrl+S**. The custom editor includes the cave tools. The stone surfaces use albedo, normal, and packed PBR maps. [Native Cave source](../../godot/modules/crimson_world/embedded/cave/src/) · [Cave assets](../world/caves/)
