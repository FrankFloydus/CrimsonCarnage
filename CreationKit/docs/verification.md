# Dread Creation Kit verification

[Documentation index](README.md) · [Windows build](../README.md#build-on-windows) · [Architecture](architecture.md) · [Authoring guide](../README.md)

Choose the checks that exercise the change. These are procedures and expected outcomes. Record the results of the run separately.

| Change | Evidence to collect |
| --- | --- |
| Documentation | Check links, anchors, current control names and command syntax against the sources. |
| Record or bridge | [Project checks](#headless-project-checks), draft, save, reopen, conflict and runtime consumption. |
| Qt form, table or shortcut | [Offscreen tests](#qt-layout-checks) where available and [visual inspection](#windows-and-visibility) in the installed application. |
| Rendering or native hosting | Exercise each affected host in the installed Kit. For shared `PreviewViewport` changes, cover every host and the focus matrix below. |
| Brushes, storage, regions or placement | [Terrain and regions](#terrain-and-regions) with an owned fixture, then inspect the affected view and the result in a fresh game process. |
| Terrain startup, resolution, Jolt or streaming | [Dense terrain startup](#dense-terrain-startup) and [rendered probes](#rendered-probes-and-timing). |
| Frame pacing | [Rendered probes and timing](#rendered-probes-and-timing) with repeatable input, including idle frames after release. |

## Prepare a run

Use the [PowerShell setup](../README.md#set-up-this-shell) from the tracked Kit directory. It defines `$kit`, `$kitBuild`, `$project`, `$engine`, `$qt` and `$compiler`. Confirm that `$engine` points to the installed workspace `DreadEngine.exe`. When comparing engine revisions record `Get-FileHash -LiteralPath $engine`, the build under test, renderer, GPU, scale, viewport dimensions and input fixture.

Before a writing test, record the starting repository state, level catalogue and launch scene. Use only a disposable fixture owned by the run. Keep the author's live session and unsaved content intact. A project with no levels or main scene is valid. For editor-mode fixtures, let the user finish any conflicting project work first. Stop the test's own workers before cleanup. Run the fixture's cleanup mode even after a later phase fails. If creation refuses an existing path, investigate who owns it before removing anything.

## Headless project checks

**File → Validate Loaded Data** runs the full check. **View → Warnings** shows its report. The same [bridge](../bridge/content_bridge.gd) supports a headless check without opening a Kit window.

```powershell
$job = Join-Path $kitBuild ("verify-" + [guid]::NewGuid().ToString('N'))
New-Item -Path $job -ItemType Directory | Out-Null
$request = Join-Path $job 'request.json'
$response = Join-Path $job 'response.json'
[IO.File]::WriteAllText($request, '{"action":"validate_project","check":"all"}')
& $engine --headless --path $project --script res://CreationKit/bridge/content_bridge.gd -- $request $response | Out-Host
if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $response)) {
    throw "Bridge failed. Inspect $job and the engine output."
}
$report = Get-Content -LiteralPath $response -Raw -Encoding utf8 | ConvertFrom-Json
if ($report.ok -ne $true) { throw "Validation failed. $($report.error)" }
$report.summary
$report.issues | Format-Table severity, check, path, message -Wrap
if (@($report.issues | Where-Object { $_.severity -eq 'error' }).Count) {
    throw 'Project validation reported content errors.'
}
```

[ProjectChecks](../bridge/project_checks.gd) accepts `all`, `naming`, `dependencies` and `catalogue`. The `ok` field indicates that the operation completed. Count issues by severity and report warnings separately. Inspect diagnostics even when the process exits successfully. For editor shutdown errors, compare with an empty editor-mode run on the same binary and report any remaining diagnostics.

For a record change, check catalogue discovery and the initial read, update one field and save, reopen from disk and inspect an actual consumer. Verify unaffected fields, reference types and resource identity. In a disposable record, make a second edit from the previous revision and confirm the conflict preserves the newer file. Test history and cancellation wherever the form offers them.

## Directional materials

Run [directional_material.gd](../tests/directional_material.gd) with the installed engine against the game project using `--headless --script res://CreationKit/tests/directional_material.gd`. For a rendered check use `--rendering-driver d3d12 --windowed --resolution 512x512` in place of `--headless` and append `-- --render` for Blizzard or `-- --render --rain` for Rain. Expect a green projected top beside a red uncoated top. The rain check also verifies the collision field and splash sub-emitter. Run the generated region object round trip for publication and the region object editor test for UI controls.

Use `-- --render --dust` for Sandstorm. Run `--script res://CreationKit/tests/snow_render.gd --rendering-driver d3d12 --windowed --resolution 960x512 -- --capture` to compare two generated shrubs and a synthetic path using the terrain weather shader. The test checks path contrast and remaining green foliage at 0%, 50% and 100% accumulation and writes `dread_snow_*.png` to the temporary directory. Append `--dust` for the sand deposit and `dread_dust_*.png`. With the same render options, [stair_weather.gd](../tests/stair_weather.gd) checks automatic binding of the stone shader from Clear through Sandstorm and Blizzard back to Clear.

## Mesh layer regressions

Run [material maps](../tests/material_maps.gd), [foliage atlases](../tests/foliage_atlas.gd) and [batch publication](../tests/material_batch.gd) headlessly. Use [the single-surface preview](../tests/material_atlas_preview.gd) and [the map preview](../tests/material_editor_deposit_preview.gd) with D3D12 at 960 x 512. Check generated roughness and its thumbnail are grayscale, the draft responds to gamma, and snow appears and clears on Shrub Compact Atlas. Use the Qt harness with [record_tools](../tests/record_tools.cpp), [material_types](../tests/material_types.cpp), [material_stack_pane](../tests/material_stack_pane.cpp) and [terrain_windows](../tests/terrain_windows.cpp). Set DREAD_CAPTURE_TOOLS, DREAD_CAPTURE_PAINT or DREAD_CAPTURE_PANELS to an absolute filename prefix to capture layouts. [Mesh paint latency](../tests/mesh_paint_latency.gd) runs on Horn at 960 × 512 in Forward+ D3D12. Compare the same camera and machine with a 256-pixel mask. Exclude 12 warm-up frames and one stroke. The sample measures simulated input through the next drawn frame, excluding Qt and disk publication. Require visible pixel changes, wheel and Shift shortcuts and identical mask bytes after a JSON round trip with the four grunge alphas.

Run [mask baking](../tests/mesh_layer_baker.gd), [publication](../tests/mesh_layer_save.gd), [slot assignments](../tests/model_material_slots.gd) and [catalogue](../tests/material_library.gd) as separate headless scripts. Check the publication fixture removes its PNG export and temporary model. Run [mesh rendering](../tests/mesh_layer_render.gd) with Forward+ D3D12 at 960 × 512. Repeat with `-- --recipe` for Alpine Rock and the second RGBA mask, and `-- --wet` for live accumulation. Run `-- --leaves` on Shrub Compact from Wood and stems with Entire Mesh and Auto to compare the visible Foliage slot in Clear before, during and after a full Wetness override. Append `--retro --capture` to compare dry and wet leaves through the project post-processing material. Check for preserved veins and no regular bright dots. The baker test checks roughness against dark and light albedo patches. The wood, shadow cards and leafless shrub cannot stand in for the visible leaves. On Horn 1 under Clear skies, verify that Dust appears with Simulate off and disappears when switched back on. Check that Sandstorm adds dust gradually, Clear reduces it across a mask edit and removes it within two seconds. Verify rain washes dust away, residual wetness dries and Blizzard snow melts in Clear. The publication test exercises 22 mask operations in the eighth group, a shared stack across 25 surfaces, selective masks, automatic wood and leaf projection, stale targets, rollback and restoration of base materials. Require all four clear/snow/clear comparisons, an actual camera-to-mesh brush hit and the reopened permanent coating. Shader diagnostics are failures even on exit code zero.

## Qt layout checks

[CMake](../CMakeLists.txt) builds the application. The following standalone harnesses link to the same application objects. Use PowerShell 7. The native window checks create private Windows desktops. The remaining GUI tests use the offscreen platform.

| Harness | Scope |
| --- | --- |
| [material_stack_pane](../tests/material_stack_pane.cpp) | Layer order and surface selection, preset and weather controls, stroke history, discard and export draft state. |
| [material_types](../tests/material_types.cpp) | Exercise all material types through the real content bridge. Pass project and engine paths. |
| [worldspace_layout](../tests/worldspace_layout.cpp) | Empty and populated catalogues, explicit base choice, catalogue refresh and usable paint rows. |
| [region_map_paint](../tests/region_map_paint.cpp) | Pick an area, queue detached stamps, cut a hole, change the selection after polygon indices shift and undo through the headless geometry worker. Assert stable area counts and unchanged neighboring areas. |
| [image_preview](../tests/image_preview.cpp) | Pan, zoom, seamless repetition, UV axes, offsets, rotation, switching images and safe closure. |
| [material_thumbnails](../tests/material_thumbnails.cpp) | Optional shared worker test with the tutorial Arenaria and its expected albedo. For another project set the two resource paths below to a known pair. |
| [object_thumbnails](../tests/object_thumbnails.cpp) | Exercise the virtualized Object Window with 50,000 synthetic rows. Check which thumbnails are requested on first display and after scrolling. |
| [region_map](../tests/region_map.cpp) | Relief, polygons, handles, closure, grouped selection, borders between areas, zoom, pan and resize. |
| [cell_selection](../tests/cell_selection.cpp) | On a 60 × 60 world check 4 → 3,596 → 4, map and table gestures, zoom, sorting, refresh, sparse grids and separate worlds. Check focus bounds, expansion and disabled commands. With a simulated preview compare isolation with Load, Invert and Unload, clear the last cell and exit isolation with an empty selection. Selection alone must never open the 3D view. |
| [terrain_windows](../tests/terrain_windows.cpp) | Cell View, brush controls, props, layer and palette ordering. |
| [unified_regions](../tests/unified_regions.cpp) | Search across 300 records, linked Texture Set, stable sorting, draft coalescing, differential requests, stale responses, restore, picker, object and seed undo/redo, close guard and published mask and object paths. |
| [save_all](../tests/save_all.cpp) | Global Ctrl+S with pending fields, asynchronous completion, error and close handling. |
| [project_record_saves](../tests/project_record_saves.cpp) | Unsaved assets, conflicts and record editor completion. |
| [prop_brush](../tests/prop_brush.cpp) | Generated selection and exceptions, brush modes, density and radius, command routing, disabled controls and compact layout. |
| [region_object_editor](../tests/region_object_editor.cpp) | Filter and drop published models, build nested rules, change parents, replace an asset under sorting, test fractional density, surface and footprint choices, compact controls and the 32-rule limit. |
| [region_texture_actions](../tests/region_texture_actions.cpp) | Open and replace a reference under sorting, duplicate names, keyboard navigation, cancellation, stale selection and compact layouts. |
| [appearance](../tests/appearance.cpp) | Native title bars and icons, Fusion Dark and Windows Light, preview, cancel and persist in isolated settings. |
| [world_weather_toolbar](../tests/world_weather_toolbar.cpp) | Global and local weather options, forced preset and time controls. |
| [environment_dialog](../tests/environment_dialog.cpp) | Worldspace profile selection, property groups and the native bridge. |
| [object_import](../tests/object_import.cpp) | Reuse an existing imported project PNG, exercise both entry points and verify selection after a filter and refresh. Requires an imported texture. |
| [asset_import](../tests/asset_import.cpp) | Cold and repeat import with the installed engine, a disposable project and a test validator, including missing sidecars and cancellation. |
| [texture_lab](../tests/texture_lab.cpp) | Concurrent tab sessions with a simulated CLI, save target, tile coverage, markings and active image protection. |
| [texture_lab_storage](../tests/texture_lab_storage.cpp) | Temporary history, cleanup, progress filtering and simulated weekly quota. |
| [kit_icons](../tests/kit_icons.cpp) | Installed ICO, Qt resource, nine sizes and the actual small and large Windows icons of the Kit and its detached windows. |
| [prop_drop](../tests/prop_drop.cpp) and [preview_viewport](../tests/preview_viewport.cpp) | Win32 target and drag messages, hosting, focus and visibility. |

Use the current **Release MinGW/Ninja** build and matching Qt Test headers and libraries. Read the current link rule from Ninja to avoid linking stale objects or a second app entry point. The harnesses that inject replies use `-fno-access-control` for their translation unit. Keep that flag out of the application build.

```powershell
$ninjaFile = Join-Path $kitBuild 'build.ninja'
$link = Select-String -LiteralPath $ninjaFile -Pattern '^build .*DreadCreationKit\.exe: CXX_EXECUTABLE_LINKER' |
    Select-Object -First 1
if (!$link) { throw 'Expected the DreadCreationKit executable rule in build.ninja.' }
$objects = @([regex]::Matches($link.Line, 'CMakeFiles/DreadCreationKit\.dir/[^ ]+\.obj') |
    ForEach-Object { $_.Value } |
    Where-Object { $_ -notmatch '/main\.cpp\.obj$' } |
    ForEach-Object { (Resolve-Path -LiteralPath (Join-Path $kitBuild $_)).Path })
if (!$objects.Count) { throw 'Build the Kit first.' }
$flags = @('-std=c++17', '-DQT_WIDGETS_LIB', '-DQT_GUI_LIB', '-DQT_NO_DEBUG',
    "-I$kit\src", "-I$qt\include", "-I$qt\include\QtCore", "-I$qt\include\QtGui",
    "-I$qt\include\QtWidgets", "-I$qt\include\QtTest")
$libs = @("-L$qt\lib", '-ldwmapi', '-lshell32', '-lQt6Svg', '-lQt6Test',
    '-lQt6Widgets', '-lQt6Gui', '-lQt6Core')
$priorPlatform = $env:QT_QPA_PLATFORM
$priorScale = $env:QT_SCALE_FACTOR
$priorPlugins = $env:QT_PLUGIN_PATH
try {
    $env:QT_PLUGIN_PATH = "$qt\plugins"
    $suite = @('material_types','material_stack_pane','record_tools','worldspace_layout','region_map','terrain_windows','cell_selection','unified_regions',
        'world_weather_toolbar','texture_lab','environment_dialog','object_import',
        'asset_import','texture_lab_storage','kit_icons','prop_drop','preview_viewport',
        'appearance','region_texture_actions','region_object_editor','prop_brush','save_all','project_record_saves','image_preview',
        'region_map_paint','object_thumbnails')
    $testSet = "res://materials/arenaria.tres"
    $testAlbedo = "res://textures/landscape/tutorial/red_sandstone_A.png"
    if ((Test-Path -LiteralPath (Join-Path $project $testSet.Substring(6))) -and
        (Test-Path -LiteralPath (Join-Path $project $testAlbedo.Substring(6)))) {
        $suite += 'material_thumbnails'
    }
    foreach ($case in $suite) {
        $extra = @()
        if ($case -notin 'worldspace_layout','region_map','preview_viewport','asset_import') {
            $extra = @('-fno-access-control')
        }
        $env:QT_QPA_PLATFORM = if ($case -in 'kit_icons','prop_drop','preview_viewport','appearance') { 'windows' } else { 'offscreen' }
        $scales = '1','1.25','1.5','2'
        if ($case -in 'asset_import','texture_lab_storage','object_import') { $scales = @('1') }
        $testExe = Join-Path $kitBuild ("$case-" + [guid]::NewGuid().ToString('N') + '.exe')
        try {
            & "$compiler\g++.exe" @flags @extra "$kit\tests\$case.cpp" @objects @libs -o $testExe
            if ($LASTEXITCODE -ne 0) { throw "Cannot link $case." }
            $start = [Diagnostics.ProcessStartInfo]::new($testExe)
            $start.UseShellExecute = $false
            $start.CreateNoWindow = $true
            $start.RedirectStandardError = $true
            $start.RedirectStandardOutput = $true
            if ($case -in 'material_types','environment_dialog','object_import','region_map_paint','object_thumbnails','kit_icons') { $start.ArgumentList.Add($project) }
            if ($case -in 'material_types','environment_dialog','object_import','region_map_paint','object_thumbnails','asset_import','kit_icons') { $start.ArgumentList.Add($engine) }
            if ($case -eq 'material_thumbnails') {
                foreach ($argument in @($project, $engine, $testSet, $testAlbedo)) { $start.ArgumentList.Add($argument) }
            }
            foreach ($scale in $scales) {
                $env:QT_SCALE_FACTOR = $scale
                "Testing $case at $scale"
                $test = [Diagnostics.Process]::Start($start)
                try {
                    $outLog = $test.StandardOutput.ReadToEndAsync()
                    $errLog = $test.StandardError.ReadToEndAsync()
                    $test.WaitForExit()
                    $outLog.Result
                    $errLog.Result
                    if ($test.ExitCode -ne 0) { throw "$case failed at scale $scale." }
                } finally { $test.Dispose() }
            }
        } finally {
            if (Test-Path -LiteralPath $testExe) { Remove-Item -LiteralPath $testExe }
        }
    }
} finally {
    $env:QT_QPA_PLATFORM = $priorPlatform
    $env:QT_SCALE_FACTOR = $priorScale
    $env:QT_PLUGIN_PATH = $priorPlugins
}
```

The offscreen tests exercise widget geometry, bindings and simulated messages. Verify real Windows controls and Godot rendering separately. When toolchains or targets change, compare the compile and link options with the current CMake build.

## Windows and visibility

The [native viewport test](../tests/preview_viewport.cpp) uses Qt Widgets and a Win32 popup on a private desktop that it never activates. It checks visibility, stacking, geometry, tab switches, minimize/restore and reattachment. Run it on Windows after the [shell setup](../README.md#set-up-this-shell) with an existing build directory. It requires the Windows platform plugin. A successful result covers the native host logic. Godot frame delivery still needs the checks below.

```powershell
$priorPlatform = $env:QT_QPA_PLATFORM
$priorPlugins = $env:QT_PLUGIN_PATH
$hostTest = Join-Path $kitBuild ('viewport-' + [guid]::NewGuid().ToString('N') + '.exe')
try {
    $env:QT_QPA_PLATFORM = 'windows'
    $env:QT_PLUGIN_PATH = "$qt\plugins"
    $hostFlags = @('-std=c++17', '-DQT_WIDGETS_LIB', '-DQT_GUI_LIB', '-DQT_NO_DEBUG',
        "-I$kit\src", "-I$qt\include", "-I$qt\include\QtCore",
        "-I$qt\include\QtWidgets", "-I$qt\include\QtGui")
    & "$compiler\g++.exe" @hostFlags "$kit\tests\preview_viewport.cpp" "-L$qt\lib" -lQt6Widgets -lQt6Gui -lQt6Core -o $hostTest
    if ($LASTEXITCODE -ne 0) { throw 'Cannot link the Windows viewport test.' }
    & $hostTest
    if ($LASTEXITCODE -ne 0) { throw 'Check the Windows viewport test diagnostics.' }
} finally {
    $env:QT_QPA_PLATFORM = $priorPlatform
    $env:QT_PLUGIN_PATH = $priorPlugins
    if (Test-Path -LiteralPath $hostTest) { Remove-Item -LiteralPath $hostTest }
}
```

### Focus, visibility and rendering

Check [model_lighting_cycle.gd](../tests/model_lighting_cycle.gd) and [material_editor_deposit_preview.gd](../tests/material_editor_deposit_preview.gd) with D3D12 at 960×512. Switching to Studio Lighting and back must retain layer shaders and the unsaved material preview. Keep Dynamic Sky in the tree because its exit unbinds surface materials.

Run [model_time_scrub.gd](../tests/model_time_scrub.gd) in D3D12 for right-button gesture ownership, crossing midnight, restoring the celestial path and independent studio lighting. Pair it with `project_record_saves` to verify the local time slider and HH:mm display follow drag snapshots without changing global time. Use `material_stack_pane` to check slider feedback and one undo per drag, including Patina and Moss placement under snow.

Run [mountain_generator_render.gd](../tests/mountain_generator_render.gd) with D3D12 at 960×512 to check clean bedrock, summit and dust previews, patina with baked and runtime masks, snow over moss in either input order, brush hit, map export, staged scene and mesh publication, UV2 after loading in the tree and removal of layers. The offscreen Qt tests `project_record_saves` and `object_thumbnails` cover the generator request and catalogue selection respectively.

Check each affected host in the installed application. For a common [PreviewViewport](../src/PreviewViewport.h) change, run the sequence for **3D Render Window**, **Weather → Live Preview**, **Texture Set** and **Material → 3D Preview**, **Static**, **Flora**, **Grass**, **Tree** and **Mountain Generator**. Use an actual loaded world or record and inspect the rendered content. Record missing assets or unavailable hosts as untested.

| Action | Expected behavior |
| --- | --- |
| Load the view, move or resize its host, move across monitors and change display scale | The render surface tracks the client rectangle without a stale strip, black frame or displacement. Change the camera, channel or time to verify the image is live. |
| Open a menu, picker or modeless tool over part of the view | Controls remain above the surface and accept input. The exposed area stays drawn. Closing a menu preserves the camera and draft. |
| Focus a different Kit window, then another application while part of the preview remains exposed. Return focus and repeat. | Losing foreground focus, including a transient null foreground HWND, leaves a visible host rendering. Check that the host sends no hide command solely for focus loss. |
| Switch from a material's **3D Preview** to **Texture** or **Used By**, collapse the Weather live preview, minimize or hide the owner | A genuinely hidden surface leaves no popup over the new tab, other applications or desktop. Returning to the view restores the correct image and interaction. |
| Close and reopen the same preview. Switch to another record. | Query the current host and worker HWNDs again. The old popup is gone, input goes to the current view and a fresh frame appears. |

The terrain, weather and material workers use visibility requests. The [generator and object host](../src/GeneratorDialog.cpp) writes `viewport_visibility.json`. Check the corresponding channel when diagnosing a transition. A thumbnail-only job may deliberately keep its renderer hidden.

### Other window checks

- **Main shell, Object Window and Warnings**. Check toolbar enablement, global weather and time, filtering, sorting numbers and text, column resizing, retained selection and per-category state. Reopen after saving the layout. Use a known project check to verify the Warnings row and path.
- **New Worldspace, Cell View and Regions**. At the smallest supported window size, check the last paint row, explicit base choice and a catalogue refresh with an unsaved selection. Zoom and pan the 2D maps, select matching cells or areas in the tables and confirm that sorting preserves rule precedence. Test a hidden Regions editor with a dirty boundary when closing the Kit.
- **Landscape Edit Settings, Terrain Materials and Edit Layers, Props and Preview Environment**. Overlap the terrain with floating tools. Adjust a number, undo, resize and collapse sections. Right-drag must navigate without painting. Hold Tab and left-drag on exposed terrain, then undo. Compare local lighting with the shared toolbar.
- **Weather and Climate**. Change a draft under a color picker. Compare Demo Valley with an authored cell if available. Confirm that Close restores the saved preset. Check monthly and seasonal tables for scrolling, ordering, numeric entry and retained assignments.
- **Sound Clip, Sound Sets, Sound Descriptor, Music Type, Reverb Parameters, Acoustic Space and Weather Sound Layers**. Check pickers, playback, live knob changes, bypass and relevant simulation controls. Confirm sorting retains row bindings and authored order. Report listening separately from layout checks.
- **Texture Lab and Image Inspector**. Open an existing image, zoom and pan. Verify that Repeat and Marker affect the display and that a saved, explicitly requested generated PNG excludes marks. Use existing results when available. Starting an external generation requires a task that calls for it.
- **Object, material and generator forms**. Confirm that a model reload, material channel change and lighting edits leave the preview usable. Use a disposable native model for collision writes or generator export. Reopen the result and inspect its downstream use.

Check compact and expanded states, focus order, labels, tooltips, scrollability and clipping at applicable scaling factors. Inspect visual details directly. Report any surface you could only test offscreen.

## Terrain and regions

Use separate engine processes for each phase. Run these commands in the same PowerShell session as the [setup](../README.md#set-up-this-shell). The helper passes test arguments after Godot's `--` separator. A pipeline waits for the Windows executable to finish.

```powershell
function Invoke-DreadKitFixture {
    param([string]$ScriptName, [string[]]$Steps = @(), [switch]$Editor)
    $scriptPath = "res://CreationKit/tests/$ScriptName.gd"
    $options = @('--headless', '--path', $project)
    if ($Editor) { $options += '--editor' }
    $options += @('--script', $scriptPath)
    if ($Steps.Count) { $options += @('--') + $Steps }
    & $engine @options | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Failed $ScriptName $Steps" }
}
```

[Region brush](../tests/region_brush.gd) exercises polygon edits and the selected area's remaining contour budget. [Region generation](../tests/region_generation.gd) creates its own uniquely named two-partition fixture and runs paint, generate, preview and verify in separate headless workers. It checks climate projection, mask continuity, generation from saved data, stale revisions, selective replacement and preservation of manual paint after reopen. Check that invalid `area_groups` counts are rejected, all-one counts are omitted and grouped polygons survive publication and reopen with the same mask references. Check each phase's PASS message and verify fixture cleanup. Its preview phase checks bindings in headless mode.

```powershell
Invoke-DreadKitFixture -ScriptName region_brush
Invoke-DreadKitFixture -ScriptName region_overlay_style
Invoke-DreadKitFixture -ScriptName region_generation
```

### Rule diagnostics

Run [the Windows commit tests](../tests/test_windows_commit.py) from the game checkout with `python -B CreationKit/tests/test_windows_commit.py -v` for publication changes. They use disposable files to check transient and persistent locks, a revision change during retry and a create conflict.

For falloff edits, run the native `*Region generation*` cases, `region_condition_guides`, `region_draft_preview` and the Qt `region_texture_actions` and `unified_regions` tests. In the [ice example](region_generation_it.md#conservare-il-ghiaccio-sul-piano-e-sfumarlo-sulla-riva), check the three threshold positions with Edge Softness off. Then enable 0.75 m with Inside and check both sides of a partition boundary. Reopen after Save Regions and compare the actual ground with the draft.

From the workspace root use the installed engine. Keep captures outside the project. The render probe creates a disposable level, compares the standalone map with the linked view, captures three modes and checks camera stability and overlay removal after rapid changes.

```powershell
$env:DREAD_PROBE_OUTPUT = (New-Item -ItemType Directory -Path ".codex/logs/rules-$([guid]::NewGuid().ToString('N'))").FullName
foreach ($case in 'region_condition_guides','region_spacing','region_objects_preview','region_paint_retouch','region_rule_probe') {
    & .\DreadEngine.exe --headless --path DreadOrigin --script "res://CreationKit/tests/$case.gd"
    if ($LASTEXITCODE) { throw "$case failed" }
}
```

Set `$env:DREAD_PROBE_MATRIX = "1"` for nine conditions and eight numeric influences. Set `$env:DREAD_PROBE_CORNER = "1"` for a fixed origin with two rings. Set `$env:DREAD_PROBE_DENSE = "1"` to repeat the render probe with dense grass. Use a fresh output folder for each run. Record the seed, spacing counters, shared border samples, renderer, resolution, payload and frame percentiles. Worker timings exclude Qt input and debounce. Check the [interactive exercise](region_generation_it.md#prova-condizioni) separately. Run the region round trip and editor publication checks serially.

### Generated region objects

From the workspace root use `.\dread.ps1 check kit-region-round-trip kit-editor-publication` to inspect the plan. Append `--run` to run the two fixtures sequentially when the project editor is closed. The second check starts its own headless editor, checks the publication report and closes the test session. Its runner restores the open tabs, active scene and recent scenes when the only differences in those entries come from the disposable fixture. A concurrent editor session or unexpected change stops that cleanup. Leave an author's open editor untouched. A skipped or blocked run provides no new verification. For a manual reproduction use the fixtures below.

Run the [Qt checks](#qt-layout-checks) for `region_object_editor` and `unified_regions`. Then use the helper above with the custom editor binary.

```powershell
Invoke-DreadKitFixture -ScriptName region_object_records
Invoke-DreadKitFixture -ScriptName region_object_generation
Invoke-DreadKitFixture -ScriptName region_paint_retouch
try {
    Invoke-DreadKitFixture -ScriptName generated_prop_edits -Steps edit
    Invoke-DreadKitFixture -ScriptName generated_prop_edits -Steps reopen
} finally {
    Invoke-DreadKitFixture -ScriptName generated_prop_edits -Steps cleanup
}
Invoke-DreadKitFixture -ScriptName region_generated_objects
Invoke-DreadKitFixture -ScriptName region_generated_wind
Invoke-DreadKitFixture -ScriptName region_objects_preview
Invoke-DreadKitFixture -ScriptName region_objects_round_trip
```

- [Records](../tests/region_object_records.gd) validates published meshes, scenes, foliage types, Texture Set references, parent indices, numeric ranges and legacy edits using a process-local model root.
- [Surface retouch](../tests/region_paint_retouch.gd) uses temporary materials and a generated footprint. Check pickup, negative and positive passes, regenerated weights, palette history, Base, Restore, a bake and reopening from disk.
- [Generated edits](../tests/generated_prop_edits.gd) uses the same guarded location as the gizmo probe. Run serially. Check transforms across a partition, hiding, thinning, restoring, conflicts and colliders in a fresh game process.
- [Wind](../tests/region_generated_wind.gd) checks shader binding, wind velocity and toggles on generated vegetation. Check the motion visually in a rendered view with Weather Effects enabled.
- [Distribution](../tests/region_object_generation.gd) checks reproducible placement, partition boundaries, sparse density, priority, hierarchy, terrain filters, ground footprints and work limits.
- [Runtime](../tests/region_generated_objects.gd) checks MultiMesh transforms, contact offsets, shadows, game collisions, cell unloading, rebasing and removal. Add `-Steps @('--profile')` to this invocation for a headless update measurement with 32,768 boxes. Measure rendered frame times separately.
- [Live preview](../tests/region_objects_preview.gd) changes a surface filter to one with no coverage, checks a zero count, adds a footprint and switches to objects alone. Check that editing a child keeps the parent’s original masks and GPU texture array. It exercises discard, supersession by a save and restoration of the published batches. The inherited fixture compares file hashes and manual paint before and after the draft.
- [Publication and reopen](../tests/region_objects_round_trip.gd) uses two disposable partitions and retains the embedded palm scene in memory across a reload of its parent FoliageType. Verify that the scene keeps exactly one root and one mesh. The native regression lives in `DreadEngine/tests/scene/test_packed_scene.cpp`. Check failure before map replacement, then generation without masks, weather refresh, reload and removal. Verify that generated resources retire and both the manually placed copy of the rock and the manual brush stroke survive.

For a real editor session, run the following variant with the project editor closed. The [editor test](../tests/editor_publication.gd) opens the disposable level before a separate worker publishes the regions. Check for `Editor publication PASS` and the final round trip result. Two deliberate conflict warnings are expected for the level and the material. The test verifies both partitions, the manual rock, FileSystem indexing, material replacement, image import, deletion and recovery after an unsaved edit. The parent owns cleanup.

```powershell
$env:DREAD_TEST_EDITOR_PUBLICATION = '1'
try {
    Invoke-DreadKitFixture -ScriptName region_objects_round_trip
} finally {
    Remove-Item Env:DREAD_TEST_EDITOR_PUBLICATION
}
```

For a rendered check use the [palm exercise](region_generation_it.md#oggetti-regionali) in a disposable world. Compare branch toggles, **Ctrl+Z** and **Ctrl+Y**, surface filtering and ground footprints in the same camera view. Publish, reopen and check trunk collisions in a separate game process. Disable **Enable Objects**, publish again and confirm that only the generated placements and their footprints disappear.

### Cross-cell persistence

[Terrain round trip](../tests/terrain_round_trip.gd) owns `res://scenes/levels/terrain_seam_test.tscn`, three temporary material files, a marked storage folder and two 128 m cells. Start with a free fixture path. The following sequence covers controls, cross-border sculpt, cancel, undo/redo, paint, bake and reload. The fresh paint verification checks both streamed tiles, 390 shared mask texels including padding, shader roughness 0.24, metallic 0.88, LOD weights and heights.

```powershell
Invoke-DreadKitFixture -ScriptName terrain_round_trip -Steps create -Editor
try {
    Invoke-DreadKitFixture -ScriptName terrain_brush_options
    foreach ($phase in 'controls','baseline','stroke','verify','paint','verify_paint') {
        Invoke-DreadKitFixture -ScriptName terrain_round_trip -Steps $phase
    }
} finally {
    Invoke-DreadKitFixture -ScriptName terrain_round_trip -Steps cleanup
}
```

For failure handling add `failure`, `corrupt` and `interrupted` after `baseline`. For editor interoperability run `inspect` and optionally `editor_save` with `-Editor` after `verify`. Run `verify_editor` in game mode after `editor_save`. Inspect the script header and the actual diagnostics before reporting success.

For the Qt save regression replace `stroke` with a manual height edit. Open the test level in Cell View, press **H**, drag across the world origin, type a radius without pressing Enter, click **Save Terrain** and immediately close the render window. Expect the window to wait for the bake, then close without a second prompt. Run `verify` to check publication. In a separate attempt edit again, choose **Cancel** when closing, then choose **Save** on the next close. A real failure should leave the draft available.

### Focused test sequences

Each row starts with a fresh fixture. Run modes from left to right with the helper. **Editor** marks only the modes that require `-Editor`. Keep cleanup with the fixture owner. Run no parallel tests against the same paths.

| Test | Sequence |
| --- | --- |
| [Brush options](../tests/terrain_brush_options.gd) | Use the round-trip create and cleanup above. The brush script takes no arguments and leaves the baseline flat. |
| [Palette](../tests/terrain_palette.gd) | Round-trip `create` **Editor**, palette `edit`, `verify`, `named`, `verify_named`, then round-trip `cleanup`. Check revisions, coverage, shaders and the fourth paint target. |
| [Layers](../tests/terrain_layers.gd) | Round-trip `create` **Editor**, layers `edit`, `reopen`, then round-trip `cleanup`. Check layer history, merging and metadata-only publication. |
| [Partition history](../tests/terrain_partition_history.gd) | `create` **Editor**, `edit`, `reopen`, `cleanup`. Check grouped saves, shared samples and independent assignments. |
| [Paint resolution](../tests/terrain_paint_resolution.gd) | `probe` tests intervals. `partitions` **Editor** checks gutters. The independent persistent sequence is `create` **Editor**, `paint`, `verify`, `cleanup`. Repeat with `-Steps @('create','2048') -Editor` for Ultra Paint. |
| [Paint blending](../tests/terrain_paint_blend_preview.gd) and [paint strength](../tests/terrain_paint_strength.gd) | Pass a saved disposable `res://scenes/levels/<id>.tscn` as the sole argument to each script. Its first partition needs at least 2 × 2 cells and 1,024 paint intervals per cell. Both scripts use unsaved instance changes. |
| [World weather](../tests/world_weather_preview.gd) | Run headless without arguments. For the D3D12 emitter test, replace `--headless` with `--rendering-driver d3d12` and append `-- --render` after the script path. Check regions, overrides, live updates and snow emission before and after disabling effects. |
| [Environment records](../tests/environment_records.gd) | No arguments. Create and reopen unique records, exercise nested fields and assignment, then check fixture cleanup. |
| [Prop placement](../tests/prop_placement_probe.gd) | Run `edit`, `reopen` and `cleanup` serially. Shares the gizmo fixture. Check group transforms and four saved placements. |
| [Prop gizmo](../tests/prop_gizmo_probe.gd) | `edit`, `reopen`, `cleanup`. The probe creates a marked temporary level and object scene. Check the stone bench source exists before running. |
| [Placed model materials](../tests/placed_model_material.gd) | Run headless without arguments. Check two saves, a same-path mesh and material update across 170 references, selection and transform preservation, explicit overrides and fixture cleanup. |

For scene transitions, run `& $engine --headless --path $project --script res://tests/doorway_transition.gd | Out-Host`. Check the return direction in the [yard and room](../../docs/interiors_it.md).

In the installed Kit, place and transform a prop. Test Undo/Redo, **Save Objects**, then reopen. Cycle visibility with **1**, lock the instance and use **Alt+1** to restore visibility while preserving the lock. Visibility alone should leave the save state clean. Check a publication with a clean Godot editor tab and a separate one with a local unsaved change. The clean scene should refresh and the edited scene should retain the change with a warning.

For a region change, use the [snow patch exercise](region_generation_it.md#fai-una-chiazza-di-neve-con-paint-map) on a disposable level.

1. Paint two detached stamps and cut a hole with **Shift** in **Area 1**. Confirm that the area name, selection and number of selector entries stay stable. Turn the brush off and click a patch. Edit its outline, add a vertex and snap it to the edge. Use the arrow beside **Edit Boundary** to edit a different contour. Check that **Finish** changes only that contour.
2. Use **Add Area** to create **Area 2**. Paint it, then drag the eraser across a patch belonging exclusively to **Area 1**. Confirm that the first area's coverage is unchanged. Repeat in 3D with **R** and **Ctrl+right-click** while Regions is closed. Reopen Regions and check that the correct area is selected even after the earlier area's contour count changes.
3. Erase every patch in the second area and verify that saving the empty area is blocked. Repaint it, remove it with **Remove Area**, then undo and redo. Remove the last area and verify that a single empty entry remains. Restore a complete area before saving. Check the close guard with an unsaved change.
4. Check the [overlay style](../tests/region_overlay_style.gd) in headless mode, then inspect opacity, outlines and transition presets in the renderer. Shared edges inside an area should disappear while adjacent areas retain their border. With **B** enabled compare the visible X, Z labels with Cell View.
5. Hide the overlay and change slope, texture and outline separately. Check the draft on the open terrain before saving. Confirm that discarding restores the saved surface. Use **Save Regions**, reopen the grouped areas and compare the published surface with a fresh game process. Check that manual paint survived. Repeat **Save Regions** after saving a sculpt with unchanged rules. Check that the warning clears only on a successful response.

Test **Merge Areas** with two filled areas. Check the preselection and cancel without changing the draft. Then merge the third and first of three separated areas. The result should occupy the first position and the middle area's geometry should be unchanged. Verify the gap between patches, the original contour count, individual contour editing, one-step undo and redo, and grouping after **Save Regions** and reopen. Check **Select All** separately.

Run the additional checks below in sequence. The last case uses 300 and 512 regions on two small partitions. Its 128-contour case stores three areas with counts `[1, 126, 1]`. These are capacity checks. Large worlds need separate timing measurements.

```powershell
Invoke-DreadKitFixture -ScriptName region_draft_preview
Invoke-DreadKitFixture -ScriptName region_generation -Steps many
```

### Compatibility with earlier worlds

Run these scripts with `Invoke-DreadKitFixture -ScriptName <name>` in headless game mode when touching legacy profile readers or old map serialization. The UI for new worlds uses unified regions.

- [auto_material_records](../tests/auto_material_records.gd) and [auto_material_regions](../tests/auto_material_regions.gd) cover native records and map revisions.
- [auto_material_palette](../tests/auto_material_palette.gd), [terrain_default_profile](../tests/terrain_default_profile.gd) and [auto_material_round_trip](../tests/auto_material_round_trip.gd) cover older palette data, initial bakes and runtime reopen.
- The [sample](../tests/auto_material_sample_probe.gd) and [live preview](../tests/auto_material_preview_probe.gd) probes depend on the retired Desert profile. Mark those runs as unavailable if the required assets are absent.

## Game launch

Run the [Save All harness](../tests/save_all.cpp) with the Qt checks above. It exercises a child process, pending drafts, launch cancellation, save failure, restart, stop and the Warnings report. With the installed engine use headless mode and [play_spawn.gd](../tests/play_spawn.gd) for mesh collision, a visible point 0.998 m above a walkable surface, yaw, partition and legacy coordinates. Run [game_launch_environment.gd](../tests/game_launch_environment.gd) at 30 fixed FPS for time, weather and locks. Use [play_viewport.gd](../tests/play_viewport.gd) with the Passo Nord session described below for the terrain detail probe. Verify that the frame counter stops while hidden and resumes without moving the camera.

In the Kit compare F5 and F6, test [Play from Here](../README.md#play-from-the-kit) on terrain and a platform, then restart. Close the game and check camera, selection, tools and panels. An independently launched game must remain open after Stop. Verify that a missing bake or collision error appears in **View → Warnings** and **Copy Report**.

## Dense terrain startup

Use the helper in [Terrain and regions](#terrain-and-regions) with the installed engine and project Jolt settings. Run serially with other paint resolution checks. The [fixture](../tests/terrain_paint_resolution.gd) owns a temporary two-cell landscape. It needs no production level.

```powershell
Invoke-DreadKitFixture -ScriptName terrain_paint_resolution -Editor -Steps @('create_dense')
try {
    Invoke-DreadKitFixture -ScriptName terrain_paint_resolution -Steps @('startup')
} finally {
    Invoke-DreadKitFixture -ScriptName terrain_paint_resolution -Steps @('cleanup')
}
Invoke-DreadKitFixture -ScriptName play_spawn
```

Expect two active cells, two cached collisions, full 510-segment geometry and a ground hit on both cells. A zero count can hide behind correct physics because the synchronous fallback still builds collision. Check the [two Jolt paths](../../docs/landscape.md#terrain-collision-at-startup-and-during-movement) before changing any limits.

## Rendered probes and timing

Use the installed engine in graphical game mode and a fresh, absolute session directory for each run. These workers need a real renderer. Use an isolated host when the author's desktop is in use. For the following probes the argument pattern is `--script res://CreationKit/tests/<probe>.gd -- <absolute-session> res://scenes/levels/<id>.tscn scene`. For cell selection, place a `preview_environment.json` in the session with a point inside the requested cell, for example `{"cell":{"world_x":-62.5,"world_z":-62.5}}`. These are world coordinates in metres.

- [Preview startup](../tests/preview_startup_probe.gd) logs initialization, ready and frames through full cell residency. [Game startup](../tests/startup_timing.gd) runs against the project main terrain scene with no session arguments and logs dependency load, tree entry, first frame and ground hits. Run both with `--verbose` in fresh processes. Record the first run separately from repeats on the same renderer, cell and resolution. A long first draw with fast tree entry needs renderer investigation. A long tree entry with no collision prebuilds warrants the dense test above.
- [Cell coordinates](../tests/cell_coordinates.gd) needs a 2 × 2 world. Check the four labels against Cell View, the close-up hover badge, signed indices on simulated partitions, hiding with **B**, and the layout timings.
- [Brush overlay](../tests/brush_overlay_probe.gd) uses a 1152 × 648 view, a saved level with `layer_1` and a cell covering X/Z (-62.5, -62.5). The probe explicitly focuses this point. Inspect the captured images and `overlay.txt`.
- [Streaming](../tests/preview_motion_probe.gd) also runs without an authored world. Use `--headless --path DreadOrigin --script res://CreationKit/tests/preview_motion_probe.gd -- --streaming` to check two partitions, selection framing across the seam, a full turn, seam travel, outer edges and the return to orbit.
- [Terrain detail during free look](../tests/lod_preview_probe.gd) reproduces the Passo Nord fly path. Use the session pattern above with `{"cell":{"cell_size":125,"world_x":63,"world_z":-63}}` on the 2 × 2 level. Compare the front, back and return images. Expect four detailed cells and no unloads when the virtual pivot crosses the world edge. The headless run checks residency without writing images.
- [Motion](../tests/preview_motion_probe.gd) needs a flat 8 × 8 partition with 125 m cells and `layer_1`. Select the first cell. Inspect the snapshots and `frames.txt` for loading, navigation, paint and history separately. Per-frame columns include phase, sample, wall/input/render CPU/render GPU milliseconds, cumulative loads, live cells, local cell X/Z and primitive count. The first idle sample has no previous frame.
- [Smooth CPU](../tests/terrain_smooth_perf.gd) and [rendered Smooth](../tests/smooth_preview_probe.gd) measure different paths. Follow the [historical report and updated run instructions](smooth_performance_it.md#come-ripetere-la-verifica). Confirm the paint phase actually ran before reporting its timing.
- [Region overlay](../tests/region_overlay_probe.gd) has hard-coded dependencies on the retired Frontiera level, map, sandstone record and area ID. Treat it as a historical probe until adapted to an owned fixture. Use the live checks above for the current overlay.

After the run, check for leftover workers, owned test worlds, changed launch settings and unexpected resource edits. Report the exact scope, any skipped phases, captured evidence and remaining failures.
