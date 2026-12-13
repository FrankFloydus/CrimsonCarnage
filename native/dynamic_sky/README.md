# Dynamic Sky tests and authoring tools

Dynamic Sky's C++ runtime and editor tools are built into the custom Godot executable. The rig, scenes, presets, and other editable assets live under `addons/dynamic_sky/` in the project. Build the editor from the sibling `DreadEngine` checkout. Build export templates from this same engine checkout. [Engine source](../../../DreadEngine/modules/crimson_world/embedded/dynamic_sky/) · [Dynamic Sky assets](../../addons/dynamic_sky/) · [Authoring guide](../../docs/dynamic_sky.md) · [Engine conventions](../../docs/godot_conventions.md#engine-references)

The project retains `tools/` for offline asset generation. After the editor has imported the project, run the runtime smoke script from the `DreadOrigin` project root with the console executable from the same engine build.

```powershell
& ..\DreadEngine\bin\godot.windows.editor.x86_64.exposed_nodes.console.exe --headless --path . --fixed-fps 60 --script res://native/dynamic_sky/tests/runtime.gd
```

The smoke exercises date-based astronomy, time progression, weather transitions, snapshots, local weather zones, and precipitation. [Runtime smoke script](tests/runtime.gd) · [Authoring tools](tools/)
