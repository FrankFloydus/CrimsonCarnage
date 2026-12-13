# Environments and Dynamic Sky

[Documentation index](README.md) · [Authoring guide](../README.md) · [Dynamic Sky runtime](../../docs/dynamic_sky.md) · [Verification](verification.md)

An **Environment** is a reusable `DynamicSkyConfiguration` for a world. It supplies the sky, clock, lighting, atmosphere, effect settings, starting Weather and default Climate. A **Weather** record defines one condition, such as Light Snow. A **Climate** defines how conditions can change over time. **Regions** give specific parts of a world their own weather or climate. For a snowy valley in an otherwise clear world, put Light Snow on that region and keep the world's starting weather clear.

## Create and assign

1. Choose **World → Environments…** or **Object Window → World Data → Environment**. Choose **New Environment…** to start from the project's factory configuration, or double-click a shared record to edit it.
2. To keep the current look of an existing world, select its **Worldspace** and click **Create from World**. This reads the saved Dynamic Sky configuration, including a world whose rig still stores its settings directly. It starts an unsaved draft. Selecting a world by itself makes no changes.
3. Enter a **Name** such as `Northern Coast`. The generated **ID** becomes the filename. A new ID must start with a lowercase letter, use lowercase letters, digits and underscores, and fit in 63 characters. Existing record IDs are fixed.
4. Set **Clock and Location → Time of Day** to 9.5 for 09:30. Choose **Weather → Start Weather → Light Snow** and adjust **Directional Lighting → Sun Energy**. Watch the draft in **Live Preview**. Use **Climate and Automation → Climate** to choose a default climate if the game should cycle through weather.
5. Click **Save** or press **Ctrl+S**. This writes `res://data/environments/<id>.tres`. A new record can exist before any world is created.
6. For an existing world, select its **Worldspace**, click **Assign to World**, and confirm. Assignment becomes available once the draft is saved and the world has a different profile. The Kit can ask you to resolve active world edits before it updates the scene. The world must have a top-level `DynamicSky` rig.
7. For a new world, select the saved **Environment** in the world creation form. **New…** and **Edit…** open the same editor. Saving a record there selects it for creation. **World Default** keeps the original clear sky at 11:00 without a shared Environment.

**Used by** counts saved worlds referencing the current record. Hover to see their names. Saving edits to a shared Environment affects all of them. To change only one, click **Make Unique**, give the copy a new ID, **Save** and **Assign to World**. Weather, Climate and asset references remain shared. Edit those records separately if their definitions should change.

## Preview a draft or travel through regions

- In the form, use **Location → Demo Valley** for a fixed comparison. The cell picker also supports baked gameplay cells in levels with one streaming world and one Dynamic Sky rig. The terrain and camera come from that location. Choosing a preview location leaves the assignment target unchanged.
- Choose **Start Weather** for the draft or **Global Weather** to compare a named preset chosen in the Kit's **Preview Weather** toolbar. With the global choice set to **World**, this standalone comparison uses Clear.
- **Local Time** starts at the Environment's authored time. Adjusting the preview clock only changes the view. To change game startup, edit **Time of Day** in the settings. Clear **Local Time** to follow the shared preview clock.
- Middle-drag to orbit, Shift+middle-drag to pan, right-drag to look, or scroll to zoom. Click the view, then use **WASD** and **Q/E** to fly. **Reset View** restores the starting camera. Collapse **Live Preview** for additional form space.
- To check saved regional weather, open the world in the **3D Render Window**, enable **Weather Effects**, choose **World**, and fly the camera across a saved region boundary. A named preset on the toolbar overrides geographic weather. Disable **Weather Effects** for clear working conditions. These toolbar controls affect previews only.

The form holds the selected time and weather steady. It suspends climate scheduling, radial storm spawning, system time and camera shake. Check automatic changes, weather audio, player interactions, interior responses and final camera exposure in the game.

## Where settings live

**Find a setting** filters groups and their controls. Expand a section to see nested values. **Use** attaches the optional settings block to this profile. Clearing it lets the rig fall back to its own behavior. Some blocks have a separate **Enabled** switch for the feature itself. Use **+** and **−** to append or remove the last list item. The color picker covers ordinary colors and the numeric channels allow HDR values above one.

| Group | Typical settings |
| --- | --- |
| Clock and Location | Start hour, day length, time scale, system time, latitude, north and astronomy |
| Weather | Starting preset, overrides and preset list |
| Climate and Automation | Climate and radial storm spawning |
| Shared Weather Effects | Particles, wind, airborne effects, debris, rain, snow, contact, sound and lightning strikes |
| Material Effects | Weather response and surface deposit resources |
| Cloud Shadows | Shadow coverage and map resolution |
| Sky and Clouds | Cloud mode, color mode, drift and cloud settings |
| Temperature | Day and night temperature |
| Celestial Appearance | Celestial settings and extra planets |
| Directional Lighting | Sun and moon energy, daylight, moonlight and sunset colors |
| Sky Look | Intensity, contrast and saturation |
| Weather Fog | Weather-driven height fog and fog colors |
| Volumetric Fog | Density and visibility distance |
| Lightning Illumination | Flash energy and duration |
| Rendering and Camera Weather | Rainbow and exposure settings |
| Interior Adjustments | Interior detection and response |
| Render Quality | Volumetric quality, engine Environment and screen effects |

**Undo** and **Redo** work on draft settings with **Ctrl+Z** and **Ctrl+Y**. The reset arrow beside a value restores its loaded value. **Reset Defaults** loads factory settings into the draft and keeps the record's name and ID. It can be undone before saving. **Reload** reads the latest saved source and world assignments after confirming any discarded edits. If another tool changed a file, review that new version before reapplying your edits.

## Implementation and checks

The [field adapter](../bridge/environment_fields.gd) reads the installed engine's storage metadata. The current [native schema](../../../DreadEngine/modules/crimson_world/embedded/dynamic_sky/src/dynamic_sky_configuration_fields.inc) has 56 top-level properties in 17 groups. The [store](../bridge/environment_store.gd) copies modified settings, validates resource classes, reopens staged resources and checks revisions before publication. Assigning a profile updates the rig's configuration reference in the level scene. It leaves terrain cells and the factory resources intact.

After the [PowerShell setup](../README.md#set-up-this-shell), run the [native regression](../tests/environment_records.gd).

```powershell
& $engine --headless --path $project --script res://CreationKit/tests/environment_records.gd 2>&1 |
    ForEach-Object { $_.ToString() }
if ($LASTEXITCODE -ne 0) { throw 'Environment regression failed.' }
```

The test creates and removes uniquely named fixtures, changes a representative value in every group, reopens the record, checks identity, conflicts and scene preservation, starts the assigned rig, swaps its Environment and bakes a separate one-cell world carrying that profile. Debug builds can report instantiated class defaults for resources such as start weather, rain layers and frost texture when saving. Check the exit code and the saved values. The [Qt form test](../tests/environment_dialog.cpp) exercises group navigation, bindings, undo and world selection. For a rendered check, compare a clear and a snowy draft at the same hour, change the time, then orbit and resize the preview before closing.
