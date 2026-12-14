# Native playback and cell preview

The migration branch adds an x64 MSVC DLL to the MinGW Qt application. The C boundary in [Api.h](../runtime/Api.h) passes values and opaque native window handles. Crimson owns the D3D12 device. The old Crimson application is never launched. Qt still owns the windows, input and weather controls.

## Try a saved export

- **Native Play (F7)** opens the exported level selected in the Render Window. If the project has one level, the Kit can select it automatically. Click for mouse look, move with WASD, jump with Space, release the pointer with Esc and stop with F8 in the play window. Select a weather preset or change time in the shared toolbar.
- **View → Crimson Cell Preview** opens Cell View. Choose a cell for a read-only fly camera in the 3D Render Window. Use WASD and Q/E for elevation. Disable this option to return to the existing terrain and object editors. F5 and F6 retain the reference game launches.
- **bin/player/DreadPlayer.exe** runs the installable test set with no Qt or Godot process. Click for mouse look. Esc releases the pointer and a second Esc exits.

The prototype reads the last offline export. It does not reflect unsaved drafts. Export again after saving changes. It assumes one project per Kit bin directory and a matching scene basename. World weather currently falls back to Clear. The standalone player starts at 11 in clear weather.

## Build and verify

Use the regular Kit build for DreadCreationKit and NativePlayCheck. Use a Visual Studio 2026 x64 developer PowerShell in the canonical CreationKit directory for the commands below. Set CRIMSON_ROOT to the original crimson-engine checkout with its Release libraries and vcpkg installation. The tested renderer revision is 2500750e6436c1ee04f68e755dfbc23739312e46. The old checkout contains local changes. Keep headers and compiled libraries in sync.

```powershell
cmake -S runtime -B build/runtime -G Ninja -DCMAKE_BUILD_TYPE=Release "-DCRIMSON_ROOT=$env:CRIMSON_ROOT"
cmake --build build/runtime
& ../../DreadEngine.exe --headless --path .. --script res://CreationKit/runtime/export_world.gd -- res://scenes/levels/test.tscn "$pwd/bin/test.dworld"
Push-Location bin
./DreadRuntimeCheck.exe test.dworld
./NativePlayCheck.exe
Pop-Location
cmake --install build/runtime --prefix "$pwd/bin/player"
```

DreadRuntimeCheck targets the saved test level. It exercises movement, jumping, grounding, mesh residency in both directions, local Recast/Detour queries and stationary GPU image comparison. Captures are written in the current directory. NativePlayCheck opens two play sessions and a fly preview. Use DreadPlayer.exe test.dworld --check from the install directory for a 45-frame startup and grounding probe. The system needs the x64 MSVC runtime.

## Parity checks

Every Kit window with 3D content must eventually share Crimson. Keep normal Qt controls in Qt. For every row compare the reference and native version on the same machine and assets. Record action to window shown, first useful rendered frame and input to visible change. Separate cold launch from repeated opens in the same process, log median and p95 with sample counts, and check simultaneous windows, focus loss, resize, closing and reopening. A successful launch does not prove a speedup.

| Surface | Native coverage and remaining work |
| --- | --- |
| RenderWindow and RegionDialog | Optional saved cell view. Still needs editing, picking, tools, regions, vegetation and publication. |
| MaterialPreviewPane | Material Editor and Auto Material terrain preview still use Godot. |
| GeneratorDialog | Object Window model preview, embedded material workflows, generators and mesh paint still use Godot. |
| WeatherPreviewPane | Weather and Environment dialogs still use Godot. |
| Game | First person, static meshes, Jolt, local path queries, weather subset and standalone startup. Compare authored controller, audio, effects and world behavior. |

DRW2 includes spawn, float height images, a first terrain palette entry, mesh positions, normals, triangles and albedo mip chains. All heights remain resident. Mesh and collision tiles load and retire synchronously. The current reader does not reconstruct full material stacks, painted layers, authored collision rules, regional climate or generated instances. The current device owner is single-session. Multiple live previews require shared device lifetime and separate targets.

## Shadow reference

DreadOrigin project.godot enables a fixed sample mask, screen-space directional resolve and temporal filtering, a 0.1 second basis interval, near cascade stabilization, TAA and debanding. Inspect DreadEngine servers/rendering/directional_shadow_basis.h, renderer_scene_cull.cpp and renderer_rd/shaders/effects/directional_shadow_{resolve,temporal}.glsl. The fork refreshes on camera or light cuts, stabilizes the near grid and rejects unrelated history using depth and neighborhood bounds.

Crimson DirectionalShadowMath.cpp snaps the projected centers to texels. Its directional_shadow.sh uses a fixed disk. Native playback currently holds the light direction for up to 100 ms and refreshes on changes above one degree. It uses SMAA. The temporal resolve and the fork's anchored near grid remain outstanding. Compare static frames, slow pans, changing time, camera cuts and weather changes at matching exposure and resolution. A stationary match within Crimson alone cannot establish parity with the reference.
