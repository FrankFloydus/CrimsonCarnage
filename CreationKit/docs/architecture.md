# Dread Creation Kit architecture

[Documentation map](README.md) · [User guide](../README.md) · [Kit instructions](../AGENTS.md) · [Game architecture](../../docs/architecture.md)

Qt Widgets owns the desktop workflow, selection, drafts and worker lifetime. The custom Godot executable loads, validates, previews and writes native project data. The game consumes those published assets directly. The [environment reference](environment-reference.md) records Skyrim workflows and formats that informed the design.

For an integration change, trace the [window](#desktop-windows), [owner of the saved data](#ownership-and-persistence) and [bridge operation](#bridge-operations) before choosing a [verification path](verification.md).

## Desktop windows

The [main window](../src/MainWindow.cpp) builds the menu and toolbar, routes selections and remembers the workspace layout. Keep the stable record path or authored ID when a table is sorted or refreshed.

| Window | Responsibility |
| --- | --- |
| Main shell | Project and tool commands, current project and operation status, and access to the other windows. |
| Object Window | Browse author-facing properties and search records by name or metadata. The resource path is available on request from the row. Open record forms or drag typed references to compatible fields. The Object Window keeps sort order and column widths per category. |
| File → New Worldspace / World → Worldspaces | Create a streaming world, assign its initial palette or open a saved world in Cell View. An empty initial catalogue opens the creation form. |
| Cell View | Navigate the relief map and linked table. Locate and name authored cells by stable grid coordinates. Double-click a cell or use signed X and Z with Go To to open it in 3D Render Window. Open the selected region in the Regions form. |
| 3D Render Window | Modeless Godot surface with File, Edit and View menus and one status line. Changing cells on the same Terrain retains the worker, camera host and edit session. The owned Godot popup stays immediately above the host and below floating tools. Its visibility follows the host through focus changes. Minimizing suspends rendering. Closing detaches the popup before the worker exits. |
| Render tools | View opens Landscape Edit Settings, Props and Preview Environment as independent modeless windows. The shell saves their geometry. Local time and weather overrides affect this preview only. |
| World → Regions | Edit polygons on the relief map or paint them on the map and terrain. Configure climate and landscape texture rules. **Save Regions** publishes the shared draft and coverage from saved heights. |
| Record forms | Keep each preview beside its record properties. Static and vegetation forms render the selected model, Weather renders its draft, Texture Sets and Materials offer 2D and 3D views, and individual Images and Textures use a Qt canvas. |

Climate edits the weather schedule, four independent seasonal tables and an optional monthly forecast. Weather edits an individual preset, its recording for each of the seven base audio roles, procedural shelter settings and optional additional layers. A Sound Set groups clips into one reusable audio source. Weather's live demo shows changes independently of the saved preset. The Vegetation catalogue previews authored plant and tree variants. It shares a native Dynamic Sky preview environment with Mountain Generator, including manual sun direction, fog, precipitation, wind and deposition. Mountain Generator can save the selected output as a project asset. The Kit shares native height and material brushes with Godot. Use Godot to paint foliage or author caves and rivers.

## Object Window and material previews

The [Object Window](../src/MainWindow.cpp) uses a `QTableView` backed by [RecordTableModel](../src/RecordTableModel.cpp). Filtering and sorting change the indices into the catalogue. Column roles expose the source record, type and path. Resolve commands and restore selection by identity. The preview delegate draws a square thumbnail only for the Image, Texture, Texture Set and Material categories.

[MaterialThumbnails](../src/MaterialThumbnails.cpp) shares a bounded metadata and icon cache between these lists, [region rules](../src/RegionTextureEditor.cpp) and [terrain texture controls](../src/TerrainTextureThumbnail.h). Each visible owner submits its latest paths and withdraws them when hidden. The service prioritizes explicit requests and sends up to 64 material paths at a time to the headless [material thumbnail worker](../bridge/material_thumbnails.gd). The worker returns the albedo path and base color if available. Qt decodes images off the UI thread, with up to two jobs in flight. Invalidate affected entries after edits and ignore stale results. A thumbnail click opens [ImagePreview](../src/ImagePreview.cpp) for the full image or a color swatch.

[MaterialEditorDialog](../src/MaterialEditorDialog.cpp) sends the selected map’s draft UV scale, offset and rotation to [TextureCanvas](../src/TextureCanvas.cpp). Its 2D view uses X/Y for ordinary UVs and X/Z for the upward face of an unrotated triplanar material. **Seamless** extends that sampling across the canvas. View zoom, pan and repeat stay local. The [3D Preview](../src/MaterialPreviewPane.cpp) uses the material worker for the rendered result.

## Audio records

**Object Window → Audio** maps display labels to internal record types in [MainWindow.cpp](../src/MainWindow.cpp). Use the JSON `type` and the asset path for dispatch. The distinction matters most when choosing a sound source. A Sound Set serializes as `Sound Descriptor` on the bridge, while the UI entry labeled Sound Descriptor uses `World Sound Descriptor`.

| Object Window label | JSON `type` | Godot resource | Folder under `res://data/audio/` |
| --- | --- | --- | --- |
| Sound Clip | `Sound Clip` | Imported WAV, OGG or MP3 stream | `clips/`, also discovered in `res://addons/dynamic_sky/audio/clips/` |
| Sound Sets | `Sound Descriptor` | `AudioStreamRandomizer` | `descriptors/` |
| Sound Descriptor | `World Sound Descriptor` | `WorldSoundDescriptor` | `sound_descriptors/` |
| Music Type | `Music Type` | `WorldMusicType` | `music_types/` |
| Reverb Parameters | `Reverb Profile` | `WorldReverbProfile` | `reverb_profiles/` |
| Acoustic Space | `Acoustic Space` | `WorldAcousticSpaceProfile` | `acoustic_spaces/` |
| Weather Sound Layers | `Weather Sound Layer` | `WorldWeatherSoundLayer` | `weather_layers/` |

[SoundStore](../bridge/sound_store.gd) discovers clips and manages Sound Sets. [AudioRecordStore](../bridge/audio_record_store.gd) manages the other five types. Its `available_types()` result reaches Qt as `audio_types`, so check the installed engine's available classes if a category is missing.

Choose **New** on a supported record category. A **Sound Descriptor** references a clip or Sound Set and adds mixer, pitch, loop and spatial settings. A **Music Type** selects between weighted descriptors and controls priority, fades, background level and pauses. The **Reverb Parameters** form edits the room response. Its preview can loop an imported clip or Sound Set, update the effect live and bypass it during the same playback. An **Acoustic Space** pairs that response with optional ambience. A **Weather Sound Layer** links a descriptor to a weather driver and sets activation thresholds, levels under shelter and one-shot timing. Its simulator passes the unsaved record and test conditions to the native weather mixer and one-shot scheduler. The source picker auditions the selected recording independently. The simulation process and its session files are removed when the editor closes.

An Acoustic Space is the reusable audio definition. Place its acoustic volume in Godot to give it a shape and position, for example along a cave passage. The cave mesh supplies the visible geometry. Assign Weather Sound Layers to the appropriate conditions in the Weather editor.

## Ownership and persistence

| File or directory | Responsibility |
| --- | --- |
| [`src/`](../src/) | Qt windows, commands, controls, presentation and process lifecycle. [`ContentBridge`](../src/ContentBridge.cpp) runs a headless Godot command and returns its response to the caller. |
| [`bridge/content_bridge.gd`](../bridge/content_bridge.gd) | Dispatch the Object Window catalogue, record edits and project checks. Manage `DynamicSkyWeather` and `DynamicSkyClimate` presets under `res://addons/dynamic_sky/presets/`. |
| [`bridge/published_models.gd`](../bridge/published_models.gd) | Shared model library for Static records, asset inspection, Material model picking and Used By lookup. The configured model folder owns publication. |
| [`bridge/static_collision.gd`](../bridge/static_collision.gd) | Revision-checked collision operations on editable native Static scenes in the published model root. Generated shapes belong to the scene and authored shapes can be disabled or restored without changing their definitions. The object viewport refreshes only the edited asset. |
| [`bridge/project_checks.gd`](../bridge/project_checks.gd) | Read-only checks backed by the native resource loader. Reports naming and placement, missing references, import configuration and catalogued resources. Sidecar and glTF links supplement native dependencies. |
| [`src/WorldspaceDialog.cpp`](../src/WorldspaceDialog.cpp) and [`bridge/worldspace_store.gd`](../bridge/worldspace_store.gd) | Present dimensions, sample spacing and size estimates. The store validates the request, creates the partitions and publishes the playable level after the bake. |
| [`bridge/terrain_catalog.gd`](../bridge/terrain_catalog.gd) and [`src/CellMap.cpp`](../src/CellMap.cpp) | Discover saved grids, combine partition heightfields into a shaded map and identify actual material coverage per cell. Coverage comes from source assignments, paint weights and generated region masks. Derived mesh and bake dependencies alone do not establish ownership. |
| [`src/LandscapeToolOptions.cpp`](../src/LandscapeToolOptions.cpp) and [`bridge/terrain_preview.gd`](../bridge/terrain_preview.gd) | Collect per-tool settings, apply validated material drafts and route cursor input to the native Terrain session. |
| [`bridge/prop_preview.gd`](../bridge/prop_preview.gd) and [`bridge/world_object_store.gd`](../bridge/world_object_store.gd) | Manage object references, transforms, picking and visibility. The store validates published asset references and commits the managed placement subscene. |
| [`bridge/terrain_view_history.gd`](../bridge/terrain_view_history.gd) | Order native terrain strokes and prop state snapshots in one session history. Terrain data stays in the engine. |
| [`src/RegionTextureEditor.cpp`](../src/RegionTextureEditor.cpp) and [`bridge/unified_region_data.gd`](../bridge/unified_region_data.gd) | Edit and validate saved areas and ordered parent and child texture rules. |
| [`bridge/region_store.gd`](../bridge/region_store.gd) | Dispatch world creation, cell and region requests. Save shared region data and publish generated paint per streaming partition. |
| [`bridge/region_preview.gd`](../bridge/region_preview.gd) and [`bridge/generator_preview.gd`](../bridge/generator_preview.gd) | Interactive Godot sessions for the 3D terrain cell and native generator previews. The scene worker only accepts the scene view. Regional edits enter the project through the region store. The object form sends asset paths into its open worker and swaps the loaded model while keeping the engine, native viewport and preview environment. |
| [`src/RenderWindow.cpp`](../src/RenderWindow.cpp) and [`src/RegionDialog.cpp`](../src/RegionDialog.cpp) | RenderWindow owns the stable native host, menu bar and status area. RegionDialog supplies the actions, tool windows, session queue and close checks. Other viewport hosts belong to their forms. Hidden native previews suspend rendering. |
| [`src/PreviewViewport.h`](../src/PreviewViewport.h) and [`bridge/model_preview_environment.gd`](../bridge/model_preview_environment.gd) | Shared native window hosting and model preview lighting. Static, Material, Vegetation and Mountain previews use Dynamic Sky or Studio Lighting. The shared channel renderer reads the active material and its maps. The shared perspective camera handles orbit, pan, fly and zoom independently of the scene and releases input when the native window loses focus. Weather and terrain cell previews use the lighting of the selected environment. The Regions map uses Qt painting. |
| [`src/MaterialEditorDialog.cpp`](../src/MaterialEditorDialog.cpp) and [`bridge/material_store.gd`](../bridge/material_store.gd) | Read and save editable Texture Sets and Materials, bind texture slots and preserve native resource properties outside the edited fields. |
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

## Bridge operations

### One request per headless job

[Workspace discovery](../src/main.cpp) resolves the Godot project, the custom engine and `bridge/content_bridge.gd` independently. The matching overrides are `--project`, `--godot` and `--bridge`. Qt locates sibling scripts such as `region_store.gd` relative to the configured content bridge. When pointing at another installation, keep all three paths together.

[ContentBridge::submit](../src/ContentBridge.cpp) accepts one job per bridge instance. It writes one UTF-8 JSON object to a temporary directory, runs the selected script with the project as its working directory and reads a separate response file. The invocation takes this form.

```text
DreadEngine.exe --headless --path <project> --script <script> -- <request.json> <response.json>
```

Every request has an `action`. A response must contain a boolean `ok`. A successful job needs a normal exit with code zero. A structured failure can return a nonzero exit and an `error` message. A missing or malformed response, process crash or timeout is a transport failure. Qt allows one hour for `create_worldspace`, `region_publish` and `region_generate`, and one minute for other requests. After an interrupted write, inspect the saved state and revisions before retrying.

| Script | Actions | Caller and data contract |
| --- | --- | --- |
| [content_bridge.gd](../bridge/content_bridge.gd) | `catalog` | Object Window reads `records` and `audio_types`. Each record carries its type, name, project path and optional metadata. |
| Content | `read`, `save`, `restore`, `defaults`, `use_info` | Record forms read a native resource, retain its revision and send the relevant data when saving. Undo and redo submit snapshots against the latest known revision. `use_info` resolves references and terrain owners. |
| Content | `material_read`, `material_save`, `static_collision_read`, `static_collision_save` | Texture Sets, Materials and published Static scenes use dedicated handlers. Existing assets keep their project path. Static collision edits affect all instances of the source scene. |
| Content | `validate_imports`, `validate_project` | Validate selected imported paths or run project checks. For `validate_project`, choose `all`, `naming`, `dependencies` or `catalogue` in `check`. Even with `ok` true, inspect `issues` for `severity` equal to `error`. |
| [region_store.gd](../bridge/region_store.gd) | `cell_catalog`, `catalog` | Both return `levels`. Cell View uses `cell_catalog` for terrain levels and their `has_regions` flag. Regions uses `catalog` for managed levels with a region scene. |
| Region store | `cell_read`, `cell_layers`, `rename_cell` | Supply the level scene path as `level`. Read the grid, query material coverage with signed `x` and `z`, or rename a cell using those coordinates, `name` and the current map `revision`. |
| Region store | `create_worldspace` | [WorldspaceDialog](../src/WorldspaceDialog.cpp) supplies the ID, name, dimensions, origin, resolution and materials. The response includes the saved `level` and any launch-scene `warning`. |
| Region store | `read`, `region_publish` | [RegionDialog](../src/RegionDialog.cpp) owns the live draft. Both return the current revision, `texture_sets`, `unified_regions` and `generated_paths`. |

Read the managed `level` first. Every **Save Regions** submits `region_publish` with `level`, `revision` and the complete `unified_regions` draft, even if the rules are unchanged. This allows a new height bake to drive generation. The store rejects mixed legacy `regions` or `auto_regions` payloads. Use the revision returned by a successful publication. If the map has changed on disk, reload it before reapplying local edits.

The bridge retains two low-level operations for compatibility. With a unified draft, `save` retains existing coverage. `region_generate` takes the level and revision, reads definitions from disk and rejects a supplied draft. The desktop has a single [region publication workflow](#region-generation-and-landscape-textures).

### Interactive preview sessions

[PreviewViewport](../src/PreviewViewport.h) hosts every embedded Godot window. It determines visibility from the Qt widget and its top-level window. When Windows changes focus during camera movement, the foreground handle can briefly be null. Keep the surface visible during that transition. See [embedded 3D views](ui.md#embedded-3d-views) for the stacking, suspension and input rules.

Each 3D form starts a long-lived Godot worker in a separate session directory. The worker publishes `ready.json` with its startup result and, on success, its native `window` handle. Qt exchanges `request.json` and `response.json` with that worker. Requests carry `action` and an increasing `id`. The worker ignores previously processed IDs and replies with the matching ID. Other files carry input and state updates on their own schedules. Keep request IDs, event sequence numbers, draft revisions and disk revisions distinct.

| Qt controller | Worker | Session-specific traffic |
| --- | --- | --- |
| [MaterialPreviewPane](../src/MaterialPreviewPane.cpp) | [material_preview.gd](../bridge/material_preview.gd) | `preview` for draft maps and surfaces, `catalogue` for preview models, `environment` and `visibility` for presentation. Lighting changes can also arrive through `lighting_input.json`. |
| [WeatherPreviewPane](../src/WeatherPreviewPane.cpp) | [weather_preview.gd](../bridge/weather_preview.gd) | `preview_environment.json` initializes the session. `scene` changes location, `preview` applies the draft, `environment` adjusts the preview and `visibility` controls rendering. |
| [GeneratorDialog](../src/GeneratorDialog.cpp) | [generator_preview.gd](../bridge/generator_preview.gd) | Mountain and model previews share the generator worker implementation. `asset` switches models. The separate `viewport_visibility.json` file carries a boolean `rendering` value. |
| [RegionDialog](../src/RegionDialog.cpp) | [region_preview.gd](../bridge/region_preview.gd) | The terrain cell session accepts `visibility`, `focus_cell`, `sculpt`, `props` and region updates. [Terrain sessions](#terrain-sessions) describes brush state, history, shortcuts and bake completion. |

In the cell session, `region_open.json` carries the region command and its sequence. Qt sends `region_overlay` with one record per contour, the selection, brush settings and the [appearance preferences](../src/Appearance.cpp) for `opacity`, `borders` and `border_width`. Each contour ID uses `region/index` with its zero-based position in the flat polygon list. The separate `area_index` identifies the editable area within that region. A pick on any of its contours selects that area. Keep the display name tied to the area because a cut can shift every subsequent polygon index.

The [3D brush](../bridge/region_view_edit.gd) sends picks and completed strokes through `region_stroke.json`. For a grouped record, `id` identifies the contour selected before the stroke and `selected` identifies the contour selected afterwards. Both IDs address the full region's flat polygon list. The integer `area_index` identifies the logical area. Only that area's replacement polygons travel in `area_polygons`. The worker emits `polygons` for legacy snapshots without area indices.

Qt checks the sequence, level, revision, region ID and selected area. Subtract the area's starting offset from the flat index in `selected` to get the local contour index. Validate it against `area_polygons` and check the whole region's contour limit before replacing only that area. The other areas stay in the Qt draft. The worker retains the latest unacknowledged geometry per area and replays it over delayed settings updates until `ack_sequence` catches up. A pick sequence protects the most recent sampled selection. See [area grouping](#area-grouping-and-boundary-edits) for the selector and persistence rules.

After publication, `region_generated` sends the saved partition paths to the worker. It validates the resources before replacement and clears previous generated coverage for partitions omitted from the new result. Only the region store publishes the map.

[RegionDraft](../bridge/region_draft_preview.gd) runs independently of the overlay. Qt coalesces changes over 16 ms initially and 60 ms while editing and sends `region_draft` with the active level, `active`, `unified_regions` and initially `saved_regions`. Subsequent messages can replace changed rows using `base_id` and `region_changes` keyed by index and checked against the region ID. List changes send the full array. The engine compares bytes before reparsing the single request file. Each worker reads an immutable snapshot. Qt accepts `region_draft_status.json` only for the current request ID. Sending `active: false` restores published masks. A new publication replaces the baseline. Saving a shared Texture Set sends `region_material_saved` to refresh its references in memory.

A background thread projects bounds, prioritizes affected partitions near the camera and prepares native masks from saved heights with a 96 MiB height cache and up to 512 intervals per partition axis. The scene thread applies completed current results. Matching palettes reuse the saved material order. Older worlds with legacy automatic profiles require a first generation. A terrain save invalidates cached heights. The draft never publishes files or records terrain undo commands.

## Art authoring

[TextureLabDialog](../src/TextureLabDialog.cpp) owns the tab bar and global actions. Each [TextureLabPane](../src/TextureLabPane.cpp) owns one conversation, images, annotations, session toolbar and CLI job. [TextureCanvas](../src/TextureCanvas.cpp) repeats visible tiles across the canvas and marks the original tile. [TextureLabStorage](../src/TextureLabStorage.cpp) reads Codex weekly limits and checks the origin and integrity of eligible temporary images. Keep active session paths protected and require confirmation for deletion. [Texture Lab](texture-lab.md)

[AssetImport](../src/AssetImport.cpp) stages files on a worker thread under the matching [published asset root](../../docs/naming_conventions.md#creation-kit-folders). An identical named source can reuse an existing project path. Source digest, sidecar and compiled outputs determine whether to start a fresh engine import. The independent job requests `validate_imports` on the batch and merges the resulting rows by record type and path. This avoids rereading the entire catalogue. Texture Sets already open receive new texture paths. Confirm `material_read` with an imported albedo before saving a Texture Set.

## Environment and regional preview

[EnvironmentStore](../bridge/environment_store.gd) publishes DynamicSkyConfiguration resources under `res://data/environments/`. The `environment` action handles drafts, capture, saving and assignment. [EnvironmentDialog](../src/EnvironmentDialog.cpp) uses the Weather preview for live edits. Saving the profile updates the linked working view in place. Assigning a different resource changes the world scene revision. Suspend only the matching terrain session after it resolves pending edits, then reopen its cell on completion. [Profile guide](environments.md)

[PreviewWeatherState](../src/PreviewWeatherState.h) carries the time, mode and revision changes. [World weather preview](../bridge/world_weather_preview.gd) uses the active terrain camera, supports fixed or advancing time, reloads saved weather regions independently of terrain and isolates explicit overrides. World and fixed presets have separate semantics in the [user workflow](../README.md#preview-the-worlds-weather).

## Calendar and gameplay

The native clock starts on January 1 of year 0 by default. Keep month lengths, leap days and date conversions in the same game calendar. Monthly forecasts use one weighted temperature rank per climate and date, plus an independent weighted weather selection. Phase temperatures interpolate through midnight and the boundaries between adjoining months. The simple lunar mode advances over a mean synodic period of about 29.53 in-game days from the same clock. [NASA reference for the synodic period](https://eclipse.gsfc.nasa.gov/SEhelp/moonorbit.html)

In levels with the weather test controls, **F9** opens Weather Test. Choose a calendar date, time, climate and optional Weather. Apply keeps the selected time for the test. Reset resumes the prior simulation and weather. The test panel and HUD use the native script API.

| Script API on `DynamicSky` | Purpose |
| --- | --- |
| `get_civil_date()`, `get_time_of_day_minutes()` | Current game date and minute of day. |
| `set_calendar_date(year, month, day)` | Validate a civil date and move the simulated calendar to it. |
| `get_temperature_at(position)` | Local temperature in Celsius for any world position. |
| `get_weather_snapshot_at(position)` | One read for local conditions, temperature, dominant preset and blend weights. |
| `civil_minute_changed`, `civil_hour_changed`, `civil_date_changed` | Observe changes to the game clock. |
| `local_weather_changed`, `local_temperature_changed` | Observe local weather and meaningful temperature changes at the active camera. Systems tied to other positions can query at their own position. |

## Application branding

The Kit embeds the [nine-size Windows icon](../assets/dread_creation_kit.ico) in the executable and Qt resources. The [transparent ImageGen master](../assets/dread_creation_kit.png) uses polished metal dividers and a turquoise crystal. The engine retains the original red emblem. Rebuild the Qt target when the icon changes.

## Extending a workflow

1. Identify the existing native source of truth and the point where Godot consumes it. Define which resources or scenes the new workflow owns.
2. Connect catalogue, validation and persistence to the appropriate bridge. Define when it can write, which fields it owns and what a revision conflict reports to the user.
3. Expose the operation in the window that owns it. Supply meaningful English tooltips and show enough status to distinguish loading, previewing, unsaved edits and save failures.
4. Verify using the installed Kit and the installed custom Godot executable. Reopen a saved record, check it through the game or normal Godot authoring entry point, and exercise revision conflicts before delivery. Verify an interactive preview using the project's renderer and materials.

## Worldspace creation

[Create your first world](../README.md#create-your-first-world) describes the authoring workflow. The project can start with an empty catalogue and no launch scene. `create_worldspace` validates the ID, display name, dimensions, origin and compatible texture sets. The form requires an explicit base texture set and accepts up to three distinct paint layers. It rejects existing level or data paths.

Each `res://scenes/levels/<id>.tscn` owns the player, sky and a set of `StreamingWorld` nodes. Each node has a global `cell_offset`, a direct `Terrain` and its own `res://data/landscape/<id>/region_<x>_<z>` storage. A partition covers up to 8 × 8 cells. The outer partitions can be smaller. The form limits a world to 16,384 cells across 256 partitions. These are input limits, with no performance guarantee at the maximum. A single named region can cross these partition boundaries and supply both climate and landscape textures.

Each partition bakes during creation. The store releases its full authoring buffers before creating the next partition. After checking the staged grid it publishes the level, then sets `run/main_scene` only if unset and the project revision still matches. A warning about the launch scene leaves the saved world accessible directly. The level instances `res://world/<id>/regions.tscn` as `ClimateRegions` and `res://world/<id>/world_objects.tscn` as `WorldObjects`. Their save operations have independent revisions.

## Region generation and landscape textures

The [Italian walkthrough](region_generation_it.md) starts from an empty world catalogue. A worldspace requires an explicit base Texture Set. An author may choose up to three additional manual paint targets. Legacy profile resources remain readable for compatibility. The Kit no longer offers a profile editor or a world default profile.

[RegionDialog](../src/RegionDialog.cpp) owns the shared map and 3D draft. [RegionTextureEditor](../src/RegionTextureEditor.cpp) keeps the authored order separate from display sorting. A world supports up to 512 regions. Each region has its own priority, map color, transition and up to 16 texture rules. A `parent` of −1 identifies a top-level rule. A child points to the zero-based index of an earlier parent. Climate and landscape generation can be enabled independently.

### Area grouping and boundary edits

An **area** is one entry in the selector. A **contour** is one simple polygon of 3 to 512 vertices. A single area can own several contours. The store advertises `max_regions` and `max_areas`. The latter limits the total number of contours in the region to 128, counting every polygon used to represent a hole. The selector shows the sum of the vertices for each area. The per-contour limit applies to the individual polygons listed under **Edit Boundary**.

[RegionMap](../src/RegionMap.cpp) draws the relief, editable polygons and temporary strokes with QPainter. With the brush off, clicking a shape selects its area and contour. The arrow beside **Edit Boundary** provides direct access to the other contours. Vertex history is local to the chosen outline until **Finish**. The map and 3D brushes share [region_brush.gd](../bridge/region_brush.gd). A detached patch appends geometry to the selected area. An interior cut can divide the shape into simple polygons around an uncovered space. Their union represents the painted footprint. The overlay suppresses shared edges within one area and retains the border between distinct areas.

**Add Area** allocates a new selector entry. **Remove Area** drops all the selected area's contours together. Removing the last entry leaves a single empty area. Erasing all coverage with the brush also leaves the selected entry empty. Qt can hold that state in the draft and the author must fill or remove the empty entry before publication. Undo and redo retain the grouping alongside the geometry and selection.

**Merge Areas** groups the active area with the checked nonempty areas of the same region. Place the result at the first participating position and preserve the other groups in their existing order. Keep the original vertices and gaps. The total contour count stays unchanged. Record the regrouping and selection as one undoable edit and persist it through **Save Regions**.

[RegionBrushSession](../src/RegionBrushSession.cpp) queues completed map strokes for a long-lived [headless geometry worker](../bridge/region_map_brush.gd). Its separate request protocol sends X/Z points, radius, erase mode, the selected area's `polygons` and a local contour `index`. The `limit` field reserves capacity for the other areas by subtracting their contour count from the region maximum. Each response supplies the next stroke's starting polygons. The map needs no open 3D scene. **Save Regions** waits for pending operations. A brush error cancels the queued save.

### Region records and publication

**Save Regions** stores native records in `_creation_kit_regions` on the region map. The flat polygon sequence starts with `points` followed by the entries of `areas` in order. The optional `area_groups` array gives the number of consecutive polygons owned by each selector entry. [Unified region validation](../bridge/unified_region_data.gd) requires positive integers summing to `1 + areas.size()`. For example, `area_groups = [2, 1]` assigns `points` and `areas[0]` to Area 1, then `areas[1]` to Area 2. A missing field means one area per polygon. The writer omits the field when every count is one, preserving the original format.

The runtime consumes the flat polygons. For a climate-enabled region, each polygon projects to a `DynamicSkyWeatherZone` keyed by the region ID and its flat index. Merging nonadjacent groups can shift those flat indices when their contours become consecutive. The map commit retains cell names and publishes mask references alongside definitions and weather zones.

`region_publish` validates the draft and reads saved heights and neighboring samples from disk. [RegionGeneration](../bridge/region_generation.gd) skips partitions outside the active footprints and their transitions, calls `StreamingWorld.generate_region_textures` on matching partitions and rechecks the level and source hashes. Native code evaluates world-space slopes, heights, overlapping areas, transitions and seeded coverage. Later parents take precedence. The first parent fills eligible gaps at any positive density. A child only draws from its own parent's contribution.

Each nonempty material gets an R8 weight mask. Resolution follows the partition's paint grid up to 4,096 intervals per axis plus the shared endpoint. The bridge hashes material paths, UVs, dimensions and weights, stages and verifies immutable `res://world/<id>/generated/paint_<sha256>.res` files and publishes the resulting partition references in `terrain_generated_paint`. The map keys this dictionary by `Terrain.storage_path`. Manual paint remains separate above the generated result. The preview loads the updated references without restarting the 3D scene.

The region map commit publishes the new resource references. Multiple partitions can share a file. On failure, generation discards only resources it created. After a successful commit, `_retire_generated` considers only files owned by the previous revision, skips hashes still in use and stops if the map revision changes again. Never clear the generated folder as a cleanup shortcut.

The [map and 3D controls](../README.md#paint-a-region-on-the-map-or-in-3d) use the same sampling rule. **Ctrl+right-click** picks the enabled area with the strongest contribution after applying priorities and transition weights. The 3D region overlay shows draft boundaries. The [live terrain preview](#interactive-preview-sessions) evaluates the draft independently of overlay visibility. The game reads the last published masks.

Run [region_generation.gd](../tests/region_generation.gd) headlessly to exercise neighboring partitions, climate projection, manual paint, undo/redo, bake, repeat generation, stale revisions, selective replacement and runtime reload. [unified_regions.cpp](../tests/unified_regions.cpp) exercises the Qt side of the preview protocol.

## Terrain sessions

Cell View requests `cell_catalog`, `cell_read` and `cell_layers` from the region store. The catalogue checks common cell size and origin, downsamples heights one partition at a time and sends the shaded map as `map_png`. A `generated_<index>` target is read-only and appears in a cell only where its generated mask contributes. A manual palette target can exist with no painted weight in that cell. Cell coordinates refer to the full grid. The bridge subtracts `cell_offset` to query a partition. Material `use_info.terrain_owners` rows identify the level, world and terrain node paths, grid indices, target key and scene/heightfield revision. Editable external base and paint materials use `MaterialStore.preview_draft`. Closing the draft restores the saved assignment. Saving reloads the committed shared material.

`sculpt_resolution` and `paint_resolution` count intervals along a cell edge. Divide cell size by the relevant count for the spacing in metres. A zero paint resolution follows the height grid for legacy data. Named layer weights use sparse blocks. The terrain source owns the paint pitch and weights. Baked mask textures include shared edge data and padding. Texture set image resolution is independent.

The [scene worker](../bridge/region_preview.gd) marks its in-memory streaming worlds with `creation_kit_preview` before they enter the tree. Each partition queues one detailed tile at a time and keeps the distant surface until the replacement is ready. The preview omits the terrain physics body. Prop placement and occlusion trace the authored triangles, including visibility holes. The game still uses the baked collision shapes. The selected partition opens its native edit session during view setup so enabling a brush can reuse the checked revision. The visible scene runs up to 120 FPS.

When a Kit preview loads a regular landscape grid without legacy holes or missing components, it selects the editable grid path in StreamingWorldTerrainLOD::setup. It retains the full baked mesh on detailed cells, uses stitched coarse proxies at a distance and leaves the published fractional LOD data intact for the game. Fractional rendering and the live shader both use terrain_lod_heightmap, with different formats. Choosing the path before mounting tiles keeps those bindings consistent. The live shader receives edited float heights with a one-sample border, reconstructs the triangle normals, and updates culling bounds. A topology mismatch falls back to mesh generation and clears the previous displacement. A brush inside a detailed tile can skip distant patch invalidation when all edge heights and normals match.

A session retains up to four CPU slope sources and their R8 masks. A row comparison including the derivative and filter neighbourhood identifies the affected samples, including cross-cell, undo and discard writes. The update runs the original filter and interpolation on only the affected rectangle. Texture uploads are still cell-sized. The renderer can upload four-channel paint masks directly while the bake keeps RGB masks. Closing a managed partition releases its preview cache.

The worker updates history for every stroke and immediately writes the first dirty status. Further successful idle dirty snapshots in the same frame can share a deferred write. Newer immediate statuses supersede pending snapshots. Baking, failures, save completion and undo replies keep their own sequencing.

Use [terrain_smooth_perf.gd](../tests/terrain_smooth_perf.gd) for CPU and deferred-queue timings and [smooth_preview_probe.gd](../tests/smooth_preview_probe.gd) for the rendered worker, history, input bursts and post-release frames. Check whether the paint phase actually ran on the chosen fixture. The [historical measurements](smooth_performance_it.md) used a retired world. The per-sample timer alone excludes deferred cell work.

For a rendered regression run, use [preview_motion_probe.gd](../tests/preview_motion_probe.gd) as the scene worker on a flat 8 × 8 grid with 125 m cells and a material assigned to `layer_1`. Pass a fresh session directory, the project level path and `scene` after `--`. Select cell (0, 0) in the session's `preview_environment.json`. The probe discards its edits and writes four snapshots and `frames.txt` in the session directory. Per-frame columns are phase, sample number, wall time, input time, render CPU time, render GPU time (all in ms), cumulative loads, live cells, local cell X and Z, and rendered primitive count. Evaluate loading, navigation, painting and history separately. The first idle sample has no previous frame.

**H** toggles Landscape Edit Settings and editing together. The scene worker receives `terrain_material`, `terrain_restore`, `sculpt` and `props` requests. Left-drag uses the current tool. Tap **Tab** to switch modes or hold it during a left drag for the opposite mode. Right-drag navigates. Hold **V** to open the [radial chooser](../bridge/landscape_radial.gd). Ctrl + right-click samples the terrain while region colors are off. With the colored overlay active, it picks a region area. The worker publishes the palette, target, brush settings and paint toggle in `landscape.json`. See the [tool and shortcut list](../README.md#landscape-editing).

The [native session](../../../DreadEngine/modules/crimson_world/crimson_terrain_sculpt_session.cpp) records height and foliage patches, paint weights, visibility or selection state. Ramp and Ridge apply on release. The temporary Edit Mask limits terrain strokes and has its own entries in terrain history. The [stroke coordinator](../bridge/partition_strokes.gd) sends a common hit to intersecting partitions, groups their native undo entries and requests a single publication. The engine retains the previous sidecars until all participating bakes pass. At release, shared samples agree, while filter neighborhoods remain local to each partition. Selecting another partition requires finishing the stroke and saving or discarding edits. Closing that terrain session clears its history and retains prop entries.

**View → Cell Borders** and **B** control the same local preference, off by default. Qt supplies `cell_borders` in the initial environment and sends a `cell_borders` request with a boolean `enabled` when the preference changes. The worker applies it to every streaming partition. [CellCoordinates](../bridge/cell_coordinates.gd) draws Kit labels with the same X/Z grid indices as Cell View, including the partition’s cell offset. It spaces labels apart at a distance and shows the pointed cell in the lower right when its center is off screen. Only the Kit preview uses the ground shader variant that draws borders from partition-local X/Z coordinates and cell size. A toggle changes a uniform on resident detail and distant materials. It does not rebuild terrain, write a record or enter history.

**View → Brush Overlay** stores a local Qt preference. The worker receives `brush_overlay` with the initial environment or as a display-only request with a `mode` field. [BrushOverlay](../bridge/brush_overlay.gd) reads cached brush, texture and layer data. Navigation and the radial menu suppress its drawing. Idle feedback expires on a frame tick even with the mouse stationary. No palette or brush command is required to change this preference.

With landscape editing off, visible placement meshes are picked by triangle intersection with an occlusion check. A scene and its nested instances form one entry. Runtime streaming nodes and engine systems are excluded. [WorldObjectPanel](../src/WorldObjectPanel.cpp) edits managed references in `world_objects.tscn`. **Save Objects** checks level and subscene revisions and verifies staged references and transforms before replacement. Unmanaged instances lack placement controls. Visibility, ghosting and picking locks remain in memory. Selection and framing alone do not add history. Terrain and prop commands share Undo and Redo ordering. Terrain Discard removes only the terrain entries.

[RecordTableModel](../src/RecordTableModel.cpp) starts a copy drag with a typed asset payload, a project path and a transparent pixmap so no table image covers the cursor. [RenderWindow](../src/RenderWindow.cpp) forwards the pointer in viewport coordinates to the terrain session, including through the owned Godot popup. The placement preview caps opacity at 82%. A valid drop creates a reference with its original material. **Ghost** on an existing placement uses a separate 30% opacity cap. Group edits and duplication are single history operations. [Prop controls](../README.md#props-and-history)

[PropGizmo](../bridge/prop_gizmo.gd) projects world axes and rings at a fixed screen size. [PropPreview](../bridge/prop_preview.gd) hit-tests handles before mesh picking, checks revisions at both ends of a drag and restores the original local transform on cancellation. Mode changes use the `gizmo` prop command. The worker publishes `gizmo_mode`, `gizmo_available` and `gizmo_dragging` with prop status. Mouse motion during a drag only changes the preview transform and requests redraw. [TerrainViewHistory](../bridge/terrain_view_history.gd) records a placement path and two local transforms per completed edit. Undo and redo check the object store revision again.

With the region brush active, Ctrl+S sends the region save command through the stroke queue after the current stroke ends. Qt drains all pending strokes before publishing the regions. Outside region painting, the worker publishes numbered viewport shortcuts in `landscape_toggle.json` (independent `sequence` for H and `borders` for B, each applied by parity), `history_shortcut.json` (Ctrl+Z/Y) and `save_shortcut.json` (Ctrl+S). Qt routes them through the same controls as the menus and queues **Save Terrain** while the renderer finishes a brush or preview update. The worker rejects baking with a live terrain material draft. Sculpt replies carry the state sequence from `sculpt.json`, which also reports sample cost and bake progress. Qt takes the newest state and completes a pending close only after a successful save reply and a clean session. A transient file replacement failure retries the reply without replaying the bake.

[TerrainLayerPanel](../src/TerrainLayerPanel.cpp) sends flat sculpt requests with command **palette** or **layers** and an operation in **op**. Layer operations identify the layer with **layer_id**. The [palette](../../../DreadEngine/modules/crimson_world/crimson_terrain_palette_session.cpp) and [edit layer](../../../DreadEngine/modules/crimson_world/crimson_terrain_layer_session.cpp) implementations use native snapshots. History keeps the sparse stroke changes between snapshots, so Discard can cross a deletion even after a redo branch changes. A paint stroke across partitions requires the same target assignment on both sides.

A palette save stages a fresh copy of the saved level, applies the authored terrain properties and validates the reopened references, node count and revision before replacement. The worker advances the level revision for both terrain and object editing. A metadata-only layer save can update the heightfield without rebaking any cells.

Editing requires an existing bake and a directly owned Terrain. Locked layers can be unlocked in the Kit. Brush operations require an editable layer. The Kit rejects ambiguous ownership among sibling levels and leaves shared or inherited scene storage to the Godot editor. The [native bake](../../../DreadEngine/modules/crimson_world/crimson_terrain_bake.cpp) stages changed tiles, collision, source data and LOD, validates staged resources and their on-disk UIDs, then checks the level and storage revisions again before replacement. Terrain publication keeps the level and shared material definitions separate from generated data. A failed operation retains the draft. After an interrupted replacement with `previous_*` files, opening the edit session stops and identifies the recovery directory. Inspect those files before resolving the interruption. There is no automatic recovery of a partially replaced set.

### Editor refresh

After a successful world, terrain, region or placement commit the worker calls [`Publication.notify_saved`](../../addons/creation_kit_sync/publication.gd). A marker in `.godot/creation_kit/publications` identifies the level and optional changed subscene. [Creation Kit Sync](../../addons/creation_kit_sync/creation_kit_sync.gd) collects new markers, waits for the editor to be idle and refreshes affected subscenes before their parent. It skips dirty scenes or unsaved native terrain edits and warns instead. Resolve local changes before manually reloading in that case. The Kit refreshes its open cell map after a terrain save.

### Terrain verification

Use the [verification guide](verification.md) for fixture ownership, separate editor and game processes, cross-border undo and bake checks, preview regressions and cleanup. The [region generation test](../tests/region_generation.gd) also checks that manual paint survives a new generation and game reload.
