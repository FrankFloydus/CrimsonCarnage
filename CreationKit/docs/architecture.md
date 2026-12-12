# Dread Creation Kit architecture

Dread Creation Kit is the Creation Kit for our game. It follows the world authoring workflow of Skyrim Creation Kit for scene records, cells, region maps and 3D inspection. Qt Widgets supplies native Windows Vista-style controls in light mode and Dread Origin SVG icons. The custom Godot executable loads, validates, previews and writes the native project data. See the [environment reference](environment-reference.md) for the Skyrim workflows and file formats that informed the design.

## Desktop windows

The desktop windows have separate responsibilities.

| Window | Responsibility |
| --- | --- |
| Main shell | Project and tool commands, current project and operation status, and access to the other windows. |
| Object Window | Browse author-facing properties and search records by name or metadata. The resource path is available on request from the row. Open record forms or drag a sound reference into an open form. |
| Cell View | Locate and name authored cells by stable grid coordinates. Double-click a cell or use signed X and Z with Go To to open it in 3D Render Window. Open regional records in the Regions form. |
| 3D Render Window | Modeless Godot surface for the authored terrain cell selected in Cell View. Cell changes within the loaded level keep the worker and camera host. |
| World → Regions | Author climate boundaries in the integrated 2D cell map. Set altitude limits, falloff, priority and the Climate or Weather used inside the region. |
| Record forms | Keep each preview beside its record properties. Static and vegetation forms render the selected model, Weather renders its draft, Texture Sets and Materials offer 2D and 3D views, and individual Images and Textures use a Qt canvas. |

Climate edits the weather schedule, four independent seasonal tables and an optional monthly forecast. Weather edits an individual preset, its recording for each of the seven base audio roles, procedural shelter settings and optional additional layers. A Sound Set groups clips into one reusable audio source. Weather's live demo shows changes independently of the saved preset. The Vegetation catalogue previews authored plant and tree variants. It shares a native Dynamic Sky preview environment with Mountain Generator, including manual sun direction, fog, precipitation, wind and deposition. Mountain Generator can save the selected output as a project asset. Terrain sculpting, material painting, foliage painting, caves and rivers remain Godot authoring tools.

## Audio records

The Audio Object Window lists imported clips, Sound Sets and the native world audio records. Choose **New** from the table's context menu. A **Sound Descriptor** references a clip or Sound Set and adds mixer, pitch, loop and spatial settings. A **Music Type** selects between weighted descriptors and controls priority, fades, background level and pauses. A **Reverb Profile** defines the room response. Its preview can loop an imported clip or Sound Set, update the effect live and bypass it during the same playback. An **Acoustic Space** pairs that response with optional ambience. A **Weather Sound Layer** links a descriptor to a weather driver and sets activation thresholds, levels under shelter and one-shot timing. Its simulator passes the unsaved record and test conditions to the native weather mixer and one-shot scheduler. The source picker auditions the selected recording independently. The simulation process and its session files are removed when the editor closes.

An Acoustic Space is the reusable audio definition. Place its acoustic volume in Godot to give it a shape and position, for example along a cave passage. The cave mesh supplies the visible geometry. Assign Weather Sound Layers to the appropriate conditions in the Weather editor.

## Ownership and persistence

| File or directory | Responsibility |
| --- | --- |
| [`src/`](../src/) | Qt windows, commands, controls, presentation and process lifecycle. [`ContentBridge`](../src/ContentBridge.cpp) runs a headless Godot command and returns its response to the caller. |
| [`bridge/content_bridge.gd`](../bridge/content_bridge.gd) | Catalogue, native read and save, and revision-checked history for `DynamicSkyWeather` and `DynamicSkyClimate` presets under `res://addons/dynamic_sky/presets/`. |
| [`bridge/published_models.gd`](../bridge/published_models.gd) | Shared model library for Static records, asset inspection, Material model picking and Used By lookup. The configured model folder owns publication. |
| [`bridge/static_collision.gd`](../bridge/static_collision.gd) | Revision-checked collision operations on editable native Static scenes in the published model root. Generated shapes belong to the scene and authored shapes can be disabled or restored without changing their definitions. The object viewport refreshes only the edited asset. |
| [`bridge/project_checks.gd`](../bridge/project_checks.gd) | Read-only checks backed by the native resource loader. Reports naming and placement, missing references, import configuration and catalogued resources. Sidecar and glTF links supplement native dependencies. |
| [`bridge/region_store.gd`](../bridge/region_store.gd) | Climate Region catalogue, read and save. Desert Dunes stores the map in `res://scenes/levels/desert_dunes_regions.tscn` and instances it in the level. Each region is a native `DynamicSkyWeatherZone` with a closed `Path3D` polygon in world X/Z meters, elevation bounds, priority, falloff and Climate or Weather references. Optional Cell View names are saved as metadata keyed by baked grid coordinates in this same level attachment. |
| [`bridge/region_preview.gd`](../bridge/region_preview.gd) and [`bridge/generator_preview.gd`](../bridge/generator_preview.gd) | Interactive Godot sessions for level visual context, polygon authoring and native generator previews. Regional edits enter the project through the region store. The object form sends asset paths into its open worker and swaps the loaded model while keeping the engine, native viewport and preview environment. |
| [`src/RenderWindow.cpp`](../src/RenderWindow.cpp) | Owns the terrain cell window and its stable native host handle. Other native viewport hosts belong to the forms that use them. Hidden native previews suspend rendering. |
| [`src/PreviewViewport.h`](../src/PreviewViewport.h) and [`bridge/model_preview_environment.gd`](../bridge/model_preview_environment.gd) | Shared native window hosting and model preview lighting. Static, Material, Vegetation and Mountain previews use Dynamic Sky or Studio Lighting. The shared channel renderer reads the active material and its maps. The shared perspective camera handles orbit, pan, fly and zoom independently of the scene and releases input when the native window loses focus. Region, Weather and Render Window previews use the authored world lighting. |
| [`bridge/material_preview.gd`](../bridge/material_preview.gd) | A native Godot studio for material drafts. It renders a primitive or published model, returns thumbnails of assigned texture slots, and keeps drafts in memory. |
| [`bridge/weather_preview.gd`](../bridge/weather_preview.gd) and [`bridge/weather_cell_stage.gd`](../bridge/weather_cell_stage.gd) | Render a weather draft in the Demo Valley or an authored gameplay cell using the same native sky rig and renderer. The Location picker reads the shared cell catalogue. One preview process holds the draft and time across location changes. |
| [`bridge/sound_store.gd`](../bridge/sound_store.gd) and [`bridge/audio_preview.gd`](../bridge/audio_preview.gd) | Author Sound Sets and audition native imported streams. Multiple plays of a sequential Sound Set retain the sequence while the same player remains open. |
| [`bridge/audio_record_store.gd`](../bridge/audio_record_store.gd) | Catalogue, native field definitions and type-checked saves for Sound Descriptors, Music Types, Reverb Profiles, Acoustic Spaces and Weather Sound Layers under `res://data/audio/`. Supplies the schema to the Qt record form and shares revision-checked history and Reset Defaults with Weather and Climate. |
| [`bridge/weather_sound_preview.gd`](../bridge/weather_sound_preview.gd) | Runs a minimal headless Godot audio scene with the game's mixer, spatial voices and shelter processing. Qt streams test conditions and authoring changes in memory via the preview session protocol. |
| `CreationKit/bin/` | Launch executable and deployed Qt libraries. Build directly from the permanent `CreationKit/build` directory. [Windows build instructions](../README.md#build-on-windows) |
| `CreationKit/defaults/presets/` | Native factory defaults for bundled Weather and Climate records. Cloudy's default coverage comes from the original tracked preset. Custom records use a compact initial authoring baseline under `res://data/creation_kit/defaults/`. Reset loads these values into the draft. |

JSON files exchange requests and responses in temporary job or preview directories. Project files are the authoritative data. Qt submits the revision it loaded. The bridge validates record types and fields, stages and reads the native result, then publishes the change. Climate, Weather, Sound Set and native audio history in the current app session restores original saved bytes under the same revision check. If another editor changed a record, refresh or reopen it before applying further edits. Godot sees the same saved `.tres` and `.tscn` files the Kit writes.

The Weather form defaults to the original Dynamic Sky Demo valley. A selected cell loads the authored level with its terrain streaming, environment, camera exposure, and screen effects. The isolated observer applies the draft weather at the selected time. The Demo Valley can inherit the game's histogram exposure and boost its native night irradiance while retaining Dynamic 2D clouds. The time control displays the current phase and samples the actual celestial rig in civil minutes for the sky shader's twilight tint ranges. The worker validates the draft against the native resource schema and sends its typed weather values to the Kit. The modeless color picker updates the draft while leaving the preview visible.

The Kit publishes draft, cancellation and commit messages atomically under the project's `.godot/creation_kit/live_weather` directory. Each running development engine reads the message independently. A draft overlays the matching preset for the current editing session. Closing the form, canceling or letting the session expire restores its saved state. Save and history operations publish revision changes and the engine reloads the authored `.tres`. The receiver keeps the current clock, regional effects and any weather unrelated to that preset.

## Art authoring

`TextureLabDialog` owns the interactive chat and image history. `TextureCanvas` owns pan, zoom, tile inspection and edit marks. `TextureAuthoring` reads the installed art direction and prepares the texture brief. `CodexImageSession` streams responses from the configured Codex CLI, tracks the conversation and validates the generated PNG. `art_catalog.gd` finds images, textures and native materials in the project during Object Window catalogue refresh. Base 3D materials appear as Texture Sets. Shader materials appear as Materials. The Object Window and its reference fields exchange a typed resource path. The file import action copies selected local files into the published root for the selected category and verifies the native import before adding the result to the catalog. [Published asset roots](../../docs/naming_conventions.md#creation-kit-folders) The Godot material store preserves native texture bindings and other authored properties on revision-checked saves. Image generation runs independently of the Godot renderer. [Texture Lab guide](texture-lab.md)

## Calendar and gameplay

The native clock starts on January 1 of year 0 by default. Keep month lengths, leap days and date conversions in the same game calendar. Monthly forecasts use one weighted temperature rank per climate and date, plus an independent weighted weather selection. Phase temperatures interpolate through midnight and the boundaries between adjoining months. The simple lunar mode advances over a mean synodic period of about 29.53 in-game days from the same clock. [NASA reference for the synodic period](https://eclipse.gsfc.nasa.gov/SEhelp/moonorbit.html)

In-game **F9** opens Weather Test. Choose a calendar date, time, climate and optional Weather. Apply keeps the selected time for the test. Reset resumes the prior simulation and weather. The test panel and HUD use the native script API.

| Script API on `DynamicSky` | Purpose |
| --- | --- |
| `get_civil_date()`, `get_time_of_day_minutes()` | Current game date and minute of day. |
| `set_calendar_date(year, month, day)` | Validate a civil date and move the simulated calendar to it. |
| `get_temperature_at(position)` | Local temperature in Celsius for any world position. |
| `get_weather_snapshot_at(position)` | One read for local conditions, temperature, dominant preset and blend weights. |
| `civil_minute_changed`, `civil_hour_changed`, `civil_date_changed` | Observe changes to the game clock. |
| `local_weather_changed`, `local_temperature_changed` | Observe local weather and meaningful temperature changes at the active camera. Systems tied to other positions can query at their own position. |

## Application branding

The Windows Kit embeds an [ICO with nine sizes](../assets/dread_creation_kit.ico). Dread Engine and the game project use the same emblem. The original was generated in built-in ImageGen mode with this prompt.

```text
Use case: logo-brand. Design a single original Windows app icon for Dread Creation Kit, a dark fantasy world editor for Dread Origin. Create a compact gothic crown-shaped sigil from one sharp pale silver arch and two thorn-like charcoal points, with a single deep crimson enamel lozenge glowing in its open center. Chunky legible shapes, strong outer silhouette, controlled blackened-steel bevels, subtle old-metal patina visible only at large sizes. Aggressive and finely crafted, readable as one distinct glyph at 16 pixels. Center on a 1:1 square and fill about 82 percent of the canvas with even clear margin. Transparent outside the emblem, actual alpha. No lettering, no typography, no frame, no surrounding scene, no fine filigree, no disembodied particles, no existing game brand imagery.
```

## Extending a workflow

1. Identify the existing native source of truth and the point where Godot consumes it. Define which resources or scenes the new workflow owns.
2. Connect catalogue, validation and persistence to the appropriate bridge. Define when it can write, which fields it owns and what a revision conflict reports to the user.
3. Expose the operation in the window that owns it. Supply meaningful English tooltips and show enough status to distinguish loading, previewing, unsaved edits and save failures.
4. Verify using the installed Kit and the installed custom Godot executable. Reopen a saved record, check it through the game or normal Godot authoring entry point, and exercise revision conflicts before delivery. Verify an interactive preview using the project's renderer and materials.
