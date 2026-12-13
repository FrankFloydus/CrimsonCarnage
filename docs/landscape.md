# Landscape and world streaming

The [world module in Dread Engine](../../DreadEngine/modules/crimson_world) contains the Landscape editor and terrain runtime. Use the project's `DreadEngine.exe` to open scenes with these native classes.

## Create a worldspace

The [Dread Creation Kit](../CreationKit/README.md) opens **New Worldspace** automatically when the catalogue is empty. Choose **File → New Worldspace** to create another world or **World → Worldspaces** to browse the saved list. Enter a name, check the proposed ID and choose a grid. The ID determines the level and storage paths. Use a unique lowercase ID starting with a letter, with digits and underscores allowed after the first character.

| Setting | Meaning |
| --- | --- |
| **Cells X / Z** and **Cell size (m)** | Each axis is the cell count times the cell width. The default 2 × 2 grid at 125 m covers 250 × 250 m. A 64 × 56 grid at 125 m covers 8 × 7 km, or 56 km². |
| **Region edge** | A rectangular partition groups up to 8 × 8 cells. Edge partitions shrink to fit. The creator accepts up to 256 partitions and 16,384 cells. These are input limits. Rendering, baking and editing costs depend on the chosen density. |
| **Center grid on world origin** | When enabled, the creator centres the grid around X/Z zero to whole metres. Otherwise **Origin X / Z** specify the first cell corner in metres. |
| **Sculpt** | Height intervals per cell side. At 125 m and 510 intervals the mesh has 511 vertices per side, spaced about 24.5 cm apart. |
| **Paint** | Material mask intervals per side. At 125 m, 1,024 intervals give 12.2 cm spacing and 2,048 give 6.1 cm. The texture's UV scale still controls how often its artwork repeats. |
| **Landscape Materials** | Choose a base and up to three distinct paint targets. A world created with the base alone has no extra texture to paint until you add a target. |

The raw height and mask sizes in the form estimate the sample data. They exclude mesh, collision, undo, rendering resources and compression. **Create Worldspace** bakes the partitions, publishes the level and opens its map. The first creation sets the project main scene if it was unset and the project file still matches the expected revision. [Scene and storage ownership](architecture.md#scenes-and-ownership)

## Authoring terrain

Select a cell on the relief map or in the **Cell View** list to inspect its coordinates and materials. The map shows saved heights, so a new flat surface starts with a uniform background. X increases to the right and Z downward. Use the wheel to zoom, middle-drag to pan and **Home** or **Fit Map** to reset the view. Right-click a cell to rename it. Double-click a cell or enter its indices in **Go To** to open **3D Render Window**.

The main **Tools** toolbar includes world creation and shortcuts to the object browser, render window and cell map. **Preview Weather** changes the weather and time for linked previews only. The render window keeps its controls in menus and separate tool windows. Use **H** to toggle **Landscape Edit Settings** and the brush together.

| Input in the 3D view | Action |
| --- | --- |
| Left-drag | Apply the active Sculpt or Paint tool. Shift reverses Raise and Lower. |
| Right-drag | Navigate in both modes. |
| **Ctrl + right-click** | Sample the terrain texture. You can also choose it in the Texture list. |
| Hold **V** | Choose a material or tool, then release V to activate it. |
| **Ctrl + Shift + left-drag** | Change the brush radius horizontally. |
| **Tab** | Tap to switch modes or hold and left-drag to use the other mode temporarily. In Paint, **Ctrl+right-click** picks the visible surface. **Shift+left-drag** removes that material, including generated coverage. **Base** paints the ground material. **Restore** removes local edits on the active layer and reveals the generation. |
| **Shift + wheel** / **Ctrl + wheel** | Adjust radius / strength. |
| **Esc** / **Ctrl+Z** / **Ctrl+Y** | Cancel the current stroke / undo / redo. |

Sculpt offers Raise, Lower, Smooth, Flatten, Ramp, Erosion, Hydro Erosion, Noise, Visibility, Ridge, Erase and Edit Mask. Paint offers Paint, Smooth, Flatten, Noise, Visibility and Edit Mask. A stroke can cross cell and partition edges. Each touched partition contributes to a single undo action and a coordinated save. **Save Terrain** bakes affected cells, collision and distant data. Changes to the [terrain palette](../CreationKit/README.md#materials-and-edit-layers) also update the level. Layer visibility, locks and contributions persist in the heightfield. Finish the stroke and save or discard terrain changes before switching to another partition. A partition boundary changes the active Terrain and its undo history.

In **View → Brush Overlay**, **Compact** displays the active tool and strength by the brush. **Full** adds a radius and material name. **Minimal** briefly shows changes. **Off** hides the labels. The active layer appears in the upper left in Compact and Full.

## Generate landscape textures

In **World → Regions**, create a record with one or more areas. **General** sets its color, priority and transition. Enable **Landscape Textures** to generate surfaces and **Climate / Weather** for a climate or fixed weather within the same areas. The region edge setting in New Worldspace controls streaming partition size independently of these shapes.

Use **Ctrl+F** to search up to 512 regions per world. [Drawing](../CreationKit/README.md#draw-and-edit-boundaries) and [painting](../CreationKit/README.md#paint-a-region-on-the-map-or-in-3d) in the map and 3D view share one draft. Both brushes change only the selected area. A detached patch, a cut or a hole stays in that area. With the brush off, click a shape and choose **Edit Boundary**, or use its arrow to pick another outline in the area.

Use **Add Area** to create a separate entry. Use **Merge Areas** to edit several filled areas of the same region together while preserving individual contours and gaps. **Remove Area** deletes all patches of the selected area and leaves an empty entry if it was the last area. Draw or repaint empty areas before saving, or remove them while keeping one complete area. The region allows 128 outlines in total, counting the pieces around holes. Each outline has 3 to 512 vertices.

In **Landscape Textures**, click a thumbnail to inspect its albedo. Double-click the name to edit the shared Texture Set. Right-click → **Replace Texture Set…** changes the reference on that rule. With a matching cell open in 3D, the terrain previews changes in memory from saved heights at up to 512 intervals per partition axis. **R** toggles the colored overlay. [Overlay preferences](../CreationKit/README.md#appearance) change the display independently of the blend distance.

Use **Ctrl+S** in the Kit to save all edited records and bake terrain before publishing edited regions. To recalculate coverage separately, choose **Save Regions** in Regions or under **File** in the 3D Render Window. It publishes the draft and full-resolution masks together. Use it again after a new height bake even if the rules are unchanged. The masks belong to the region map, with one result per covered terrain partition and a limit of 4,096 intervals per axis. The result sits above the base and below manual paint. **Generated** entries in Cell View report this coverage. Discarding draft changes restores the published surface.

See the [walkthrough in Italian](../CreationKit/docs/region_generation_it.md) and [generation and persistence](../CreationKit/docs/architecture.md#region-generation-and-landscape-textures).

## Place objects

Turn off landscape editing with **H**. In **View → Props**, choose a published model or plant, click **Place** and click on the terrain. Select an existing reference to use **Move to Ground**, edit position, rotation and scale with **Apply Transform**, or **Delete** it. **Save Objects** publishes those edits separately. For painting under a building, select it in the 3D view and press **1** twice to hide it. Press **Alt+1** to reveal the props again. Visibility and picking locks last for the preview session.

Select an unlocked managed reference and press **2** to move, **3** to rotate or **4** to scale uniformly. Drag an arrow, plane, ring or handle with the left button. Hold **Ctrl** for increments of 0.5 m, 15° or 0.1 respectively. **Esc** cancels a drag. **Ctrl+Z** and **Ctrl+Y** undo and redo a completed drag. **Props → Reference** exposes the same three modes. Use **Save Objects** to keep the result.

The [editor sync plugin](../addons/creation_kit_sync/plugin.cfg) refreshes clean Godot scene tabs after Kit saves. A warning means the editor retained a local edit. Review the two versions before saving or reloading. The [pending refresh](../CreationKit/docs/architecture.md#editor-refresh) resumes when the edit is resolved. A running game reads new placements when the level next loads. The editor can also prompt about a main scene change in **project.godot** on first creation.

## Edit in Godot

Open **Terrain** or **Foliage** in the main editor tabs to work on the current scene's landscape in the shared 3D viewport. The workspace uses the scene terrain when the selection is empty or points to a different object. **Manage** creates the heightfield, imports height and paint maps, and lets you add, remove, or move terrain components. **Sculpt** edits heights, ramps, erosion, holes, and region selections. **Paint** uses named material targets and edit layers. **Rivers** also live in **Terrain**.

Manage the cell size and sampling resolution when creating or importing terrain. Terrain samples use the local X/Z plane in metres, starting at the positive-facing corner of the heightfield. Heightmap import and export preserve grayscale 16-bit samples. Shift + mouse wheel changes the Sculpt and Paint brush size. Ctrl + mouse wheel changes Sculpt strength.

Save the scene normally with **Ctrl+S**. Godot stores the editable height, paint, foliage, and component data and bakes the terrain render geometry, collision, and distant terrain. Keep the scene and its terrain storage directory together. To edit a shared landscape, open its source scene. A parent scene with **Editable Children** stores terrain overrides in its own directory. **Save As**, **Save Branch as Scene**, and scene duplication in the FileSystem create an independent storage directory for terrain owned by the copied scene.

## Terrain lighting

Dynamic Sky uses fixed-width PCF for the sun and moon. The sun's **Angular Distance** is 0°, which selects PCF while the time of day continues to update the light direction. The former Desert Dunes level used an 80 m pancake size and a 100 m directional shadow range to retain long shadows at low sun angles. The cascades blend near their boundaries, and a margin keeps nearby off-screen casters available to the filter when the camera turns.

Forward+ can resolve directional shadows into a separate screen-space mask using 16 fixed depth comparisons and the 4096 × 4096 directional shadow atlas. With **Blend Splits** enabled, the resolved mask and direct fixed filter blend each adjacent pair near the far edge of the finer cascade. The **Screen Space Resolve Temporal** setting stabilizes only shadow visibility by reprojecting the previous mask. Newly visible surfaces and camera cuts use the current frame. The terrain reads the mask where its opaque fragments match the depth prepass, including around the visibility cutouts used for cave entrances. Transparent water and alpha-cutout foliage sample the shadow atlas directly. The temporal mask works independently of scene antialiasing and preserves the terrain's texture. Verify changes at 07:00 and 11:00 in a level with foliage. Compare stationary and moving cameras, including the point where plant shadows meet the ground.

**Basis Update Interval** samples the directional shadow orientation every 0.1 seconds while the camera is stationary. Camera movement, camera cuts and large light direction changes refresh the orientation immediately. The sky, lighting, and moving shadow casters continue to update at their regular rates. Set the interval to `0.0` and restart the project to sample the light direction every frame.

With **Balanced** volumetric clouds the cloud pass runs at half resolution and keeps the existing weather profiles and cloud shadow projection. In the Dynamic Sky node, choose **High** for a full-resolution cloud pass.

## Painting foliage

See the [vegetation authoring instructions](../vegetation/AGENTS.md) for branch fragments, PBR atlas baking, and shadow verification.

Open **Foliage** to show the palette in the Inspector column. **+ Foliage** opens a searchable catalogue with thumbnails. Use the palette search and tag filter to narrow the visible tiles. Check a tile to include that type in brush operations. Click a tile to open its properties below the palette, including density, variation, tags, alignment, spacing, and collision. Hover over a property name for its description.

The catalogue lists foliage presets and scans the configured asset folders recursively for meshes and scenes. The defaults are `res://models/` and `res://world/foliage/`. Put other paintable props in subfolders such as `res://models/environment/rocks/`, or add another root under **Project Settings → Dread → Foliage → Asset Folders**. **Browse Project Files** and drag-and-drop also accept assets elsewhere in the project. Click a property group heading to collapse or expand its fields. Thumbnails frame visible geometry and hide the shadow-only meshes.

Right-click a palette tile for **Replace With…**, activation, saving, removal, and type-specific selection. Replacement preserves the painted instance transforms and is undoable. **Select All Instances** and **Deselect All Instances** act on the tile's type. **Select Invalid Instances** finds placements that fail the active placement filters. In **Select** mode click an instance in the 3D viewport to reveal the move, rotate, and scale gizmo. Hold **Ctrl** to toggle individual instances in the selection. The selected meshes follow the gizmo during a drag. Release to record one undoable edit, or right-click during the drag to restore the original positions. Save the scene to keep manual transforms.

Each foliage type sets its **Density** per 100 m². **Paint Density** multiplies that density and sets the target within the brush radius. The viewport draws a dome aligned to the surface under the cursor. **Erase Density** uses the same base density to set how many instances to keep. Set it to zero to clear the brush volume. Hold Shift while painting to erase. **Paint On** restricts the brush to terrain, meshes, or both.

**Single** uses the hit under the small marker. **All Enabled** places one of each eligible checked type per click. **Cycle Through** advances through the checked types as each placement succeeds. Single placement still observes the type's spacing and surface rules. Save the foliage with the scene.

The two **Leafless Low Scrub** variants from the former Desert Dunes level use 38 small alpha-cutout branch fragments and 180 visible triangles per model. The curved fragments use a PBR atlas baked from the project's original branches. Their separate 40-triangle shadow meshes retain the previous alpha mask and wind settings. The plants retain their authored ground pivot. The **Shrub** asset uses 13 rooted stems, 52 attached branchlets and 208 folded leaves, with separate low-detail stem and crown shadow meshes. **Desert Dune Grass** and **Spinifex Grass** use rooted, folded blades that fill the entire clump and keep their authored footprint. The three **Reeds** variants use 36 triangles per model across three groups of stalks with a shared PBR atlas. The card textures generate mipmaps at their authored alpha-test thresholds to preserve coverage at distance. In Desert Dunes the Sun used a depth bias of `0.04` to maintain contact in low-angle light.

Single-surface plants can declare a local `castShadowMesh` resource in their glTF wind metadata. The importer adds it as a shadow-only mesh for painted foliage and scene instances. Keep its AABB and contact footprint aligned to the visible mesh. A plant can also declare `castShadowAlpha` to use a dedicated alpha map on the same UVs.

The two Leafless variants opt into the vegetation lighting shader through their glTF `vegetationLighting` profile. That profile uses pigment-tinted diffuse fill in backlight and reduces hard highlights in direct sun. The material still receives Dynamic Sky wind, wetness and deposits. Its shadow-only material keeps the separate alpha map.

Trees can specify `castShadowRole` and a local `castShadowAlpha` to change the cutout used by a shadow-only part. Coconut Palm uses a simpler frond mask with coverage-preserving mipmaps. Its cast silhouette is held in light wind and regains full deformation as wind speed reaches 6 m/s. Forward+ also anchors the closest directional cascade to the ground during daylight to keep the sampling grid stable as the Sun moves.

## Paint and weather

The [stock palette](../world/materials/landscape/) supplies `WeatherMaterial3D` resources for manual paint and region generation. The terrain shader blends albedo, normals, roughness, metallic and occlusion. Existing Godot resources can still use the legacy `TerrainAutoMaterial` rules. Dynamic Sky adds snow and dust. Snow retains some of the painted color and relief even at maximum accumulation so paths remain distinguishable. [Directional materials on generated objects](../CreationKit/README.md#generate-objects-in-a-region) leave ground paint intact. [Terrain weather shader](../shaders/landscape/terrain_weather.gdshaderinc)

Use roughness maps and the material's **Metallic Specular** slider to tune the palette. The imported stock maps translate the former shininess values into perceptual roughness. For a rough rock surface, see [Coastal Rock](../world/materials/landscape/coastal_rock.tres).

## Water and weather

Enable water in **Terrain → Manage** or create a river from **Terrain → Rivers**. In a scene with Dynamic Sky, terrain water and rivers automatically receive weather in the editor and during play. The sky in the same 3D world supplies rain, wind and the dominant directional light. The renderer supplies the sky reflections, and waterfall foam and spray follow the scene lighting. Terrain water uses a built-in optical profile until you assign a **Water Profile**. **Rivers → Standalone Effects** places waterfalls and foam around rocks in the edited scene. [Water authoring](../world/environment/water_fx/README.md)

In Forward+, standing terrain water matches its screen-space reflections to the camera pose that produced them. A newly rebuilt reflection texture fades in once it is available. Views with a different camera can use the fallback reflection. The local reflection probe stays over the authored water coverage as the camera moves. Significant changes in sky or lighting can still refresh the probe.

## Streaming

Place a terrain directly under `StreamingWorld`, giving the world and terrain the same cell size. Set the world's bounds in metres and assign a `Node3D` as its streaming source. Baked cells near the source load geometry, collision, foliage, and authored content. Distant landscape tiles and landmarks maintain the surrounding view. The streaming origin follows the source by whole cells and the terrain projection remains anchored to the authored world.

### Terrain collision at startup and during movement

[StreamingWorld](../../DreadEngine/modules/crimson_world/streaming_world.cpp) has two different Jolt paths. Check both when changing sculpt resolution, collision baking, spawn, cell attachment or prefetch. A successful movement test alone can miss serial collision builds at spawn.

- **Game startup.** With 2–8 desired cells on the first attachment, the engine queues up to four baked collisions per partition. The [Jolt worker](../../DreadEngine/modules/jolt_physics/shapes/jolt_concave_polygon_shape_3d.cpp) accepts up to `6 × 512 × 512` face vertices per startup job. It uses immutable face data. The main thread waits for the batch, checks that the shape still matches, then attaches cells in their usual order. Ground must support the player on the first physics tick. `get_diagnostics().startup_collision_prebuilds` counts cached results.
- **Movement.** The speculative queue prepares one nearby collision at a time. Its smaller limits are 16,384 mesh vertices and `6 × 128 × 128` face vertices. A full 510-segment grid contains 520,200 triangles, beyond both movement limits. Removing the startup path would make those cells build synchronously again. Cells outside either budget or needed before a usable result exists fall back to normal physics construction. A separate physics thread disables the Jolt prebuild path.
- **Kit Render Window.** The preview removes the terrain physics body before mounting each cell. It uses the grid for picking. Measure dependency loading and first rendered frames separately from gameplay collision work.

Run the [dense terrain startup regression](../CreationKit/docs/verification.md#dense-terrain-startup) after changes to these paths. Keep the fixture representative when raising terrain resolution. Check both memory and first-frame time before increasing concurrency.

Authored 3D children of the terrain, such as rock formations and rivers, stay aligned with the ground when the streaming origin shifts during play or when starting from **Play from Here**.

`StreamingWorldCell` resources assign content to cells. Use the 3D editor's **World Streaming** controls to inspect cells and set a playtest start. **Show Runtime Debug** sets the initial minimap visibility at runtime. Press F3 to toggle it during play. After copying or moving a baked world, check the scene's terrain storage path and each external cell resource under the streaming node.

## Cave authoring

Open **Caves** and choose **New Cave Workshop** to draw passages and shape them with adders and cutters. **New Cave Graph** creates a waypoint-based cave for paths, chambers, stairs and modules. Save scene-owned caves with **Ctrl+S**. The custom editor includes the cave tools. The stone surfaces use albedo, normal, and packed PBR maps. [Native Cave source](../../DreadEngine/modules/crimson_world/embedded/cave/src/) · [Cave assets](../world/caves/)
