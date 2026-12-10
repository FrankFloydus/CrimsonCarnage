<!-- Copyright Francesco Di Blasi 2026 - All Rights Reserved -->

# Weapon animation resource extension

Carnage installs the [GDExtension](../../addons/weapon_animation_native/weapon_animation_tweaker.gdextension) to register its native clip, track, and combo resource classes. Author first-person animations in **Project → Tools → Weapon Animation Tweaker**, supplied by the [GDScript addon](../../addons/weapon_animation_tweaker/plugin.cfg).

[Runtime clip API](../../docs/weapon_animation_clip_api.md) · [Clip and combo resources](src/modules/weapon_animation/README.md)

## Build and install on Windows

Use a Windows x86-64 MSVC and CMake toolchain with Python. Run the commands from this directory. Point `GODOT_CPP_DIR` at a godot-cpp source checkout that supplies the pinned Godot 4.7 API. This checkout was verified at `507ed9d840c01a3c5b2a39af8bb4000bfac30bf5`.

Build each target in its own build directory. Install both into the same addon directory. The debug target supplies native resources in the editor and adds their Help entries. The release target supplies the native resources in exported games.

```powershell
$sdk = 'C:/path/to/godot-cpp'
$addon = '../../addons/weapon_animation_native'
foreach ($target in @('template_debug', 'template_release')) {
    $buildDir = Join-Path $env:TEMP "CrimsonTweaker-$target"
    cmake -S . -B $buildDir -A x64 -DGODOT_CPP_DIR="$sdk" -DGODOTCPP_TARGET="$target"
    cmake --build $buildDir --config Release
    cmake --install $buildDir --config Release --prefix "$addon"
}
```

Restart Godot after replacing the installed DLLs. The initial Framework build bundled the native Tweaker. Upgrading a checkout from that historical build also calls for the current Framework DLLs, which no longer register the Tweaker classes.

## Test the standalone addon

Copy the installed addon and the [runtime fixture](tests/runtime.gd) into an isolated Godot project, import the project, then run the script with Godot's headless console. The fixture covers native and legacy track data, weighted curve sampling, notify order, and combo saves.

For a fresh headless project, start the editor with `--headless --editor --path <project> --quit-after 250` to populate the extension cache. The tested Godot builds can crash when a cold `--import` discovers a new native extension and immediately exits.
