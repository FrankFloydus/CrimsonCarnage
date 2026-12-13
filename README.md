# Dread Origin

Dread Origin is a first-person environment project for authoring terrain, vegetation, water, caves, and dynamic weather. The Creation Kit edits the same native scenes and resources that the game loads. For a guided start, follow the [Italian Desert and Frozen tutorial](CreationKit/docs/region_generation_it.md). It takes you from eight source textures to a playable mountain pass.

[Project board and commands](docs/planning/README.md) · [Tasks and acceptance criteria](docs/planning/backlog.md)

## Create your first world

The project supports an empty world catalogue. To edit an existing world, launch the Kit, press **F4** for **Cell View**, select your world and continue from step 4.

1. Launch `CreationKit/bin/DreadCreationKit.exe`. **New Worldspace** opens automatically when there are no worlds. You can reopen it from **File → New Worldspace** or browse saved levels under **World → Worldspaces**.
2. Enter a name and check the generated ID. Choose the grid, cell size, streaming partition size and terrain quality. The form shows the area in km² and the sculpt and paint spacing in centimetres.
3. Choose a **Base Texture Set** and up to three additional materials for the manual **Paint** brush. Click **Create Worldspace** and wait for the bake. The Kit opens the saved grid in **Cell View**.
4. Double-click a cell. In **3D Render Window**, press **H** for **Landscape Edit Settings**. Left-drag to sculpt. Select a texture and hold **Tab** while left-dragging to paint. Tap **Tab** to switch modes. Hold **V** to choose a tool or material. Right-drag navigates. Press **Ctrl+S** to save terrain and wait for the bake. Use **View → Props** and **Save Objects** for placed models and plants.
5. For regional surfaces or weather, choose **World → Regions → New Region** and draw a boundary. Add material rules in **Landscape Textures** or assign the climate in **Climate / Weather**. Both can use the same area. **Save Regions** stores the definitions. For texture rules, follow with **Generate Now**. It reads the saved heights and preserves manual paint. Press **R** in 3D to toggle the region overlay and **B** for cell borders.
6. Open [project.godot](project.godot) with the [Windows editor](../DreadEngine.exe). The first successful creation attempts to set the main scene if none is configured. **F5** runs the main scene. Open any saved world under `res://scenes/levels/` and press **F6** to run that scene.

See the [Creation Kit documentation map](CreationKit/docs/README.md) for user and developer guides. The [landscape workflow](docs/landscape.md) covers editing, saving and synchronization. Contributors working on the Kit should start with the [project instructions](AGENTS.md) and [Kit instructions](CreationKit/AGENTS.md).

## Explore a world

| Control | Action |
| --- | --- |
| WASD | Move |
| Mouse | Look |
| Space | Jump |
| E | Use a linked [doorway](docs/interiors_it.md) in reach. The destination marker sets the view. |
| Escape | Release the mouse |
| Left click | Recapture the mouse |
| F9 | Open or close Weather Test in levels with the weather widget |
| F8 | Open Exploration Speed in debug builds |

The [developer console](docs/developer_console.md) also lets you test weather presets, time of day and movement speed in a debug build.

The explorer captures the mouse on startup. Adjust movement speed, jump speed, and mouse sensitivity on the **Player** instance. The optional [weather widget](scenes/ui/weather_widget.tscn) shows the in-world date and time, current weather, and temperature in Celsius. **Weather Test** lets you set the date, time, climate, and weather during play. Press **Apply** to hold the time and explore these conditions. **Reset** restores the pre-test clock and weather. [Explorer scene](scenes/player/player.tscn)

## Edit the environment

In the Creation Kit use **World → Environments** for a shared Dynamic Sky profile, **World Data → Climate** for seasonal weather choices and **World → Regions** for their coverage. On the main toolbar enable **Weather Effects** and choose **World**. Move the camera across a saved region edge to test the transition. [Environment editor](CreationKit/docs/environments.md) · [Weather preview](CreationKit/README.md#preview-the-worlds-weather)

In the custom Godot editor, open **Terrain** to sculpt, paint surface materials, and edit rivers. Open **Foliage** to paint vegetation or **Caves** to edit cave geometry. These workspaces use the terrain in the edited scene. Save the level with **Ctrl+S**. [Terrain, foliage, and caves](docs/landscape.md) · [Rivers, waterfalls, and foam](world/environment/water_fx/README.md) · [Mountain and vegetation tools](docs/world_formations.md)

## Tune post-processing

In the custom **3D** editor, choose **Post Processing → Preview in 3D**. Use **Post Processing → Edit Material** to open the Retro settings. To edit during play, enable **Debug → Synchronize Scene Changes** and change the material in the Inspector.

Under **Shader Parameters → Basic**, use **Pixel Size** and **Color Depth** to adjust the image. The other groups control the palette, dithering, vignette, and chromatic aberration. Instance the [post-processing scene](scenes/effects/post_processing.tscn) in the level to use the pass at runtime. Hide the instance to bypass it. [Post-processing material](materials/effects/post_processing.tres)

## Try Dynamic Sky

Open a created world. Drag **rain.tres** or **storm.tres** from the [preset folder](addons/dynamic_sky/presets) to **DynamicSky → Weather → Start Weather** before pressing **F6**. In a level with a roof, compare precipitation and audio in the open and under shelter.

In the Godot editor, choose **Project → Tools → Open Dynamic Sky Demo** and press **F6**. West Ridge Observatory has exposed, sheltered, and lakeshore viewpoints. Switch between **Rain**, **Snow**, **Storm**, and **Sandstorm** to compare precipitation, accumulation, and audio. **Trigger Lightning** previews a distant strike and its delayed thunder. **Project → Tools → Add Dynamic Sky** inserts the editable rig into a 3D scene. [Dynamic Sky guide](docs/dynamic_sky.md) · [Ultra Dynamic Sky 9.7 audit](docs/ultra_dynamic_sky_audit.md)
