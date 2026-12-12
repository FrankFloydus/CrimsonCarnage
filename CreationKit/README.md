# Dread Creation Kit

The standalone Windows application edits Dread Origin content definitions. Its source is tracked in the game's `CreationKit/` directory. Open `CreationKit/bin/DreadCreationKit.exe` after building. In the development workspace the established sibling `CreationKit` path resolves to the same directory through a local Windows junction. The app discovers the enclosing Godot project, the tracked bridge, and `Godot_RPG.exe` in the project or the surrounding workspace.

## Desktop windows

The movable **Preview Weather** toolbar sets shared weather and time. Open a 3D preview to inherit the current values, or enable its local override. The Weather record editor can preview its own draft. Preview and authoring windows stay open while you use the main toolbar. Preview controls do not edit the game clock or commit Weather records.

In a perspective viewport, middle-drag to orbit, Shift + middle-drag to pan, and scroll or Ctrl + middle-drag to zoom. Click the view and use W, A, S, D to move, Q to descend, and E to rise. Hold the right mouse button to look around or press Shift + F to toggle freelook. Esc releases freelook. While freelook is active, the wheel adjusts flight speed. In model previews, Shift + right-drag rotates the active light.


- **Object Window** groups native records under **Audio**, **Miscellaneous**, **World Data**, and **World Objects**. Climate and Weather are under World Data. Flora, Grass, Static, and Tree are under World Objects. Use the text filter and **Show Edited Forms Only** above the table. Drag the divider to resize the category tree. Double-click a row to edit it or right-click for creation commands. The Kit restores the last window layout on launch and maximizes on the current monitor for a first session.
- **3D Render Window** shows terrain cells opened from **Cell View**. It is modeless and remembers its screen and position. The **View** command brings back the selected cell. Individual objects, materials, textures and Weather each show their preview in their own form. Texture Lab and Mountain Generator keep their integrated tool previews.
- **Cell View** lists the authored streaming cells and saved climate regions. Right-click a cell to give it a display name. Double-click a cell or enter grid **X** and **Z** and click **Go To** to open it in **3D Render Window**. Double-click a region to locate it in the map inside **Regions**.
- **World → Regions** opens a dedicated top-down cell map. Choose a Climate or a fixed Weather, set altitude limits, priority and falloff, then draw and save the boundary. Desert Dunes is the first level wired for region authoring.

## Project checks

**File → Validate Loaded Data** runs all checks. **File → Project Checks** runs naming and location, missing dependencies, or catalogue integrity individually. **View → Warnings** opens the latest report. Results include the affected path and the problem Godot found. Checks are read-only and use the same project and resource catalogue as the Kit.

Naming checks apply the [project conventions](../docs/naming_conventions.md). Dependency checks follow Godot resource paths and UIDs, import sidecars, glTF files, and vegetation import links. Catalogue checks load every listed record through Godot. Demo support assets and the ignored source archive stay outside the authoring catalogue.

## World and audio records

**World Data → Weather** edits native `DynamicSkyWeather` resources. Configure clouds, fog, precipitation, wind, lightning, color and thunder in the relevant tabs. Use **Inherit** to remove a color or sound override. **Live Preview** shows the draft in **Demo Valley** or in an authored gameplay cell selected under **Location**, including while the color picker is open. Use the time slider to inspect the separate sky tints. It shows when twilight contributes and when the tint reaches full strength on the scene's current date. **Valley Night Fill** keeps the Demo Valley easy to inspect at night. Gameplay cells use their own authored exposure and lighting. A running development editor or playtest that uses the same preset also receives the draft. **Cancel** restores the last saved weather, **Save** commits it and keeps the editor open, and **Reset Defaults** loads the initial values into the draft.

**World Data → Climate** edits the weather schedule, blend time, seasonal tables and optional **Monthly Forecast**. Each month has absolute Celsius ranges at 02:00, 06:00, 14:00 and 20:00, plus relative weights for cooler, typical and warmer days. Weather rows give the relative chances for the daily forecast. With the same climate seed and civil date the game selects the same day. Empty monthly weather tables use seasonal scheduling. Legacy climates keep their existing behavior until monthly forecasting is enabled.

**Audio → Sound Clip** auditions an imported WAV, OGG or MP3. Its Source column identifies known Ultra Dynamic Sky imports. Right-click the table in **Sound Clip**, **Image**, or **Texture** and choose **Import**. You can also drop local files onto the table. The Kit copies the originals into the corresponding [project folder](../docs/naming_conventions.md#creation-kit-folders), runs the Godot import and selects the imported records. **Audio → Sound Sets** creates reusable `AudioStreamRandomizer` resources with clip weights, sequence mode, pitch and volume variation. Double-click a result to audition it in the picker. **Use** assigns the result and **Clear** restores inheritance in a Weather sound slot. Weather uses one recording per role. The **Shelter** controls preview and tune the filter and attenuation applied to that recording under cover. **Audio Layers** adds wind-driven or weather-driven loops and one-shots. Open a layer from **Audio → Weather Sound Layers** and select **Simulate** to listen to its draft with adjustable wind, rain, snow, dust and shelter. The response meter measures activation against the layer thresholds. A one-shot plays after its scheduled wait. Use **Play** in **Choose Audio Resource** to hear the recording immediately.

Double-click **World Objects → Flora, Grass, Tree, or Static** to open the object form with the model rendered on the right. Opening another object while the form is open reuses its native Godot process. Use **Reload Model** to read an edited source scene again in that same viewport. **World Objects → Static** lists meshes and scenes published under the configured model root. Its sidebar displays model and collision information and provides collision visualization and editing for supported native scenes. The current library includes Waystation furniture, the rock stair, and the published mountain scenes. It shares the time, sun, weather and wind preview controls with **Tools → Mountain Generator**. Mountain Generator exports a scene or mesh and uses Dynamic Sky for weather deposits. Terrain sculpting, terrain-material painting, foliage placement, cave and river geometry remain in Godot.

**Show Collision** draws the saved physics shapes in the object viewport. Generate a box, convex hull or triangle-mesh collision, or remove a generated collision. Existing native authored shapes can be disabled and restored. A saved change applies to each scene instance of the model. Imported content inherits collision from its source.

The app validates and saves native Godot resources through an asynchronous bridge. The save operation compares the revision on disk and stages the resource before replacing the old version. Use **View → Refresh** after authoring records directly in Godot. See the [architecture](docs/architecture.md), the [environment reference](docs/environment-reference.md) and the [authoring rules](AGENTS.md).

## Art

**Art → Texture Lab** generates and revises textures through the locally signed-in Codex CLI. Pan, zoom, annotate and inspect 3×3 tiling before saving a clean PNG. **Miscellaneous** in the Object Window lists Images, Textures, Texture Sets and Materials. Double-click an Image or Texture to inspect it in its own zoomable 2D form. Right-click a texture to create a Texture Set or use the image inspector to attach it to the lab. A Texture Set shows its map slots and thumbnails side by side with the selected image or a 3D preview. Material previews use the Godot material from the record and include a sphere, plane, cube, rounded cube, cylinder, and the project's published models. The **Used By** section lists linked records and published model scenes. Use **Lighting** to switch between **Weather System** and **Studio Lighting**, and **Shift + right drag** to rotate the active light around the model. The channel picker isolates Albedo, Normal, Roughness, Metallic or Ambient Occlusion. Drag a record from the Object Window onto a compatible reference field. Close discards unsaved edits. See the [Texture Lab guide](docs/texture-lab.md).

## Build on Windows

The current workspace uses Qt 6.11.1 Widgets, MinGW 13.1.0, CMake and Ninja. From this directory in PowerShell:

```powershell
$qt = 'C:\Qt\6.11.1\mingw_64'
$compiler = 'C:\Qt\Tools\mingw1310_64\bin'
$kitBuild = Join-Path (Get-Location) 'build'
$kitBin = Join-Path (Get-Location) 'bin'
$env:PATH = "$qt\bin;$compiler;$env:PATH"
cmake -S . -B $kitBuild -G Ninja -DCMAKE_BUILD_TYPE=Release "-DCMAKE_PREFIX_PATH=$qt" "-DCMAKE_CXX_COMPILER=$compiler\g++.exe" "-DCMAKE_RUNTIME_OUTPUT_DIRECTORY=$kitBin"
cmake --build $kitBuild --parallel
& "$qt\bin\windeployqt.exe" --release --no-translations --no-opengl-sw --no-system-d3d-compiler --no-system-dxc-compiler .\bin\DreadCreationKit.exe
```

For an existing build, use the source path recorded as `CMAKE_HOME_DIRECTORY` in `build/CMakeCache.txt`. A clean checkout can configure from its tracked `CreationKit/` directory. Supply the matching custom Dread Engine executable. Use `--project <directory>`, `--godot <executable>` and `--bridge <script>` to override the discovered paths. The executable, deployed Qt libraries, and build cache are local outputs.
