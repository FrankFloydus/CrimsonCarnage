# Developer console

The console and speed panel are available in debug builds. Press the physical key immediately left of **1** to open or close the console. That key is **\** on an Italian keyboard and **`** on a US keyboard. **F8** opens **Exploration Speed**. **Escape** closes the current panel and restores the previous pointer mode. [Godot physical key events](https://docs.godotengine.org/en/stable/classes/class_inputeventkey.html) · [Windows physical key mapping](../../DreadEngine/platform/windows/key_mapping_windows.cpp#L276)

Type `set w` and press **Tab** to complete `set weather`. Suggestions include the weather presets available in the project. Use **Up** and **Down** to navigate suggestions or command history. **Enter** runs the command. The registered command list follows the completion pattern documented by Unreal. The dedicated console key follows Skyrim's PC convention. [Unreal console commands](https://dev.epicgames.com/documentation/unreal-engine/console-variables-cplusplus-in-unreal-engine) · [Skyrim PC console reference](https://www.pcgamer.com/skyrim-console-commands-let-you-cheat-and-do-other-stuff/)

| Command | Effect |
| --- | --- |
| `set weather Sandstorm` | Apply an authored weather preset to the current Dynamic Sky rig. Any active local climate can contribute its own weather. |
| `set weather auto` | Restore the level's automatic weather or its configured starting weather when no automatic climate is assigned. |
| `set time 18:25` | Change the time on the active rig. The simulated clock continues at its configured rate. |
| `set speed 2` | Double the current explorer's horizontal speed. The speed panel changes the same multiplier and shows the resulting speed in m/s. |
| `help` | List the registered commands. |
| `clear` | Clear the visible scrollback. |

The overlay leaves the world simulation running. **F9** opens Weather Test through the same pointer handoff. The speed multiplier lives on the active explorer for its lifetime, and **Reset** returns it to **1×**. [Console scene](../scenes/ui/developer_console.tscn) · [First-person explorer](../scripts/player/first_person_explorer.gd)

Game systems can extend the console through `DeveloperConsole.register_command(name, usage, handler, completion)`. The handler receives the command's argument text and can return a message. The optional completion callback returns a `PackedStringArray` of values. Release scene-owned commands with `unregister_command(name)` when the owning system exits. [Console script](../scripts/ui/developer_console.gd)
