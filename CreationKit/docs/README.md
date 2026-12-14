# Dread Creation Kit documentation

[Authoring guide](../README.md) · [Agent instructions](../AGENTS.md) · [Game project](../../README.md) · [Architecture](architecture.md) · [Verification](verification.md)

Open these documents through `DreadOrigin/CreationKit/` in the game repository. The Windows junction named `CreationKit` points at the same files, but resolving `..` from that alias can take you outside the game repository.

[Board e comandi](../../docs/planning/README.md) · [Piano e verifiche](../../docs/planning/backlog.md) · [Archivio P0–P9 e A–C](terrain_status_it.md)

## Use the Kit

[Native playback, cell preview and parity checks](native-runtime.md) covers the experimental Crimson runtime and its current limits.

| Goal | Start here | Check your result |
| --- | --- | --- |
| Create a world or open an existing one | [New Worldspace](../README.md#create-your-first-world) and [Cell View](../README.md#desktop-windows) | Open a cell and inspect the saved grid, base and paint targets. |
| Build a playable desert and snow pass from PNGs | [Tutorial in Italian with eight original texture maps](region_generation_it.md) | Generate both regions, move their boundary and reopen the hand-painted path in game. |
| Sculpt, paint or change edit layers | [Controls](../README.md#landscape-editing) and [layers](../README.md#materials-and-edit-layers) | **Save Terrain** completes the bake. Reopen the cell to check the result. |
| Edit region areas, climate and generated surfaces | [Map, brush and 3D controls](../README.md#regions-and-generated-surfaces) | **Save Regions** publishes the draft and coverage together. After a new terrain bake, use the same command to refresh the surface. |
| Generate objects near a surface or a parent | [Region object rules](../README.md#generate-objects-in-a-region) and [Italian exercise](region_generation_it.md#oggetti-regionali) | **Save Regions** publishes the placements. [Check streaming and removal](verification.md#generated-region-objects) separately from manual props. |
| Place a model or individual plant | [Props and history](../README.md#props-and-history) | **Save Objects** persists the placement. Hiding or locking stays local. |
| Paint foliage or edit caves and rivers | [Landscape in Godot](../../docs/landscape.md#edit-in-godot) and [vegetation](../../vegetation/AGENTS.md) | Inspect the owning scene, terrain data and foliage instances. |
| Make a texture or inspect its material | [Texture Lab](texture-lab.md) and [material previews](../README.md#inspect-textures-and-materials) | Check the albedo, UV repetition and seams. Inspect **Used By** before changing a shared Texture Set. |
| Tune a world’s sky and lighting | [Environment](environments.md) and [weather preview](../README.md#preview-the-worlds-weather) | Capture an existing world, preview the profile, then save and explicitly assign it. Check a boundary in World mode. |
| Connect two doors | [Interior passages and sound](../../docs/interiors_it.md) | Enter and leave the test room. The door should be behind the player after each crossing. |
| Edit weather, climate or sound | [World and audio records](../README.md#world-and-audio-records) and [audio record types](architecture.md#audio-records) | Confirm which record changed, then check its runtime consumer. |
| Check a project or a failed operation | [Project checks](../README.md#project-checks) | Read **View → Warnings** and the affected resource path. |

## Work on the Kit

1. Locate the [responsible window](architecture.md#desktop-windows) and [owner of the saved data](architecture.md#ownership-and-persistence). Check the [game architecture](../../docs/architecture.md#scenes-and-ownership) if a change spans the editor and runtime.
2. Follow the [UI conventions](ui.md) for forms and embedded views. For data changes use [bridge operations](architecture.md#bridge-operations), [project paths](../../docs/naming_conventions.md#creation-kit-folders) and [Godot conventions](../../docs/godot_conventions.md).
3. Use the existing [Windows build](../README.md#build-on-windows) when changing Qt. Run the [checks for the affected behavior](verification.md). For new or changed workflows, update the relevant guide and link it here.

| Investigate | Source and contract | Regression check |
| --- | --- | --- |
| Wrong catalogue or stale record | [One-shot jobs and revisions](architecture.md#one-request-per-headless-job) | [Headless project checks](verification.md#headless-project-checks) |
| Missing image or slow catalogue scroll | [Object Window and material previews](architecture.md#object-window-and-material-previews) | [Qt checks](verification.md#qt-layout-checks) |
| [Play from the Kit](../README.md#play-from-the-kit) | [Game launch](architecture.md#game-launch) | [Launch checks](verification.md#game-launch) |
| Empty or covered 3D surface, camera or input | [Shared viewport](ui.md#embedded-3d-views) and [worker traffic](architecture.md#interactive-preview-sessions) | [Windows and visibility](verification.md#windows-and-visibility) |
| Clipped controls or wrong item after sorting | [Forms and tables](ui.md#forms-and-tables) | [Qt layout checks](verification.md#qt-layout-checks) |
| Missing cell, terrain save or stale Godot tab | [Terrain sessions](architecture.md#terrain-sessions) and [editor refresh](architecture.md#editor-refresh) | [Cross-cell persistence](verification.md#cross-cell-persistence) |
| Wrong surface at a biome boundary | [Region generation](architecture.md#region-generation-and-landscape-textures) | [Terrain and regions](verification.md#terrain-and-regions) |
| Stalls during or after a stroke | [Live terrain path](architecture.md#terrain-sessions) | [Rendered probes and timing](verification.md#rendered-probes-and-timing) |

## Reference and history

These records explain design decisions or capture earlier results. Check the current guides above for supported features, commands and test fixtures.

- [Skyrim environment reference](environment-reference.md) and [audio comparison](skyrim-audio-audit.md) document reference behavior. Proposals there do not imply feature parity.
- [Skyrim SE weather transitions](skyrim-weather-transitions.md) covers regional selection, timing, returning across a boundary and the separate Dread Origin proposals.
- [Terrain port handoff](../../docs/terrain-creation-kit-handoff.md) and [original audit](terrain-authoring-audit.md) describe the migration, earlier data and regression criteria.
- [Automatic Materials tutorial](automatic_materials_it.md) covers the retired profile editor. Use **World → Regions → Landscape Textures** for current work.
- [Smooth measurements](smooth_performance_it.md) record a previous engine build and the retired Frontiera scene. Establish a new baseline for a new build or world.
