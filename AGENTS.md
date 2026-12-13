# Dread Origin project instructions

These instructions apply throughout this Godot project. Follow the user's current instructions and keep all work within the requested scope.

Dread Origin is checked out at `C:\Users\Drako\Desktop\Dread Origin Dev\DreadOrigin`. It uses a custom Godot 4.8 beta editor built from the sibling Godot checkout. The engine includes Terrain, Foliage, Caves, Rivers, Dynamic Sky, and the post-processing preview. Scenes, materials, and presets are authored in the project. An empty world catalogue and no main scene are valid before the first world is created. Discover authored levels from the current project. Desert Dunes and Playground have been retired. Use the [README](README.md) for controls and [architecture](docs/architecture.md) for scene wiring and responsibilities. Resolve the intended `project.godot` before editing when more than one checkout is available.

The project can modify and rebuild the engine in `C:\Users\Drako\Desktop\Dread Origin Dev\DreadEngine`. Make needed engine changes in that checkout. After verification, always install the rebuilt editor as `C:\Users\Drako\Desktop\Dread Origin Dev\DreadEngine.exe`, replacing the existing launch executable. Verify this root executable as well as the build output. A successful build left only in `DreadEngine\bin` does not complete engine delivery. The Dynamic Sky parity goal includes authorization for the engine changes it needs. [Engine conventions](docs/godot_conventions.md#engine-references)

## Creation Kit and world authoring

- In this two-repository workspace, read the surrounding `../AGENTS.md` for working copies, build paths and delivery when present. A session opened at the game Git root may not include it automatically. Check `git status` here and in the sibling `DreadEngine` checkout when a change spans both.
- For Kit work, including bridge scripts, tests and documentation, read [CreationKit/AGENTS.md](CreationKit/AGENTS.md) before editing. Choose the relevant route in the [Kit documentation map](CreationKit/docs/README.md). The workspace-level `CreationKit` junction and this directory's `CreationKit/` are the same source. Keep `CreationKit/.gdignore` and leave `build/` and `bin/` local.
- Discover existing levels and materials. An empty world catalogue is valid. [World creation](CreationKit/README.md#create-your-first-world) starts from an explicit Texture Set. Preserve the author's sources, worlds and material library. Use disposable fixtures for tests.
- A continuous world is partitioned for streaming. A named region can cross partitions or contain several polygons. Keep authored heights, paint, layers and foliage separate from generated masks, baked cells and LODs. See [landscape ownership](docs/landscape.md) and [region generation](CreationKit/docs/architecture.md#region-generation-and-landscape-textures).
- Terrain, object placements, regions and shared records have separate save paths. Keep the [editor sync plugin](addons/creation_kit_sync/creation_kit_sync.gd) enabled. Notify after successful publication and protect unsaved editor work. In Godot, use the native Terrain, Foliage and Caves tools for scene authoring, vegetation brushes, rivers and cave geometry.
- The [world authoring plan](CreationKit/docs/terrain_status_it.md) tracks P0–P9, cell isolation, live preview and surface falloff.
- The [terrain migration handoff](docs/terrain-creation-kit-handoff.md) records earlier slices and regression criteria. Consult it for migration history or when the user explicitly refers to a slice.

## Scope and collaboration

- Implement only what the user explicitly requests. Never add unsolicited features, content, systems, unrelated refactors, or speculative infrastructure.
- Think critically before implementing a proposed solution. If a materially better approach exists, explain the reasoning and tradeoffs openly so the user can discuss it. A suggestion does not authorize changing the requested design or expanding the scope.
- Resolve routine implementation choices with the simplest approach that satisfies the request and these instructions.
- Treat chats described as "brainstorming," "let's think together," or similar as design discussions. Do not implement changes unless the user explicitly switches to implementation. Write design documents only when requested.
- Use subagents only when work can be efficiently parallelized and there is a clear reason to expect a time saving. If the user explicitly requests subagents, using them is mandatory.

## Architecture and authoring

- Balance sound architecture with simplicity. Introduce a pattern or abstraction only when its benefits fit the current task. Avoid overengineering and speculative generalization.
- **Prefer composition over inheritance.** Assemble entities from focused components; keep coordinating entities simple and avoid deep gameplay inheritance hierarchies or oversized base classes.
- **Scene components must provide meaningful editor authoring or tuning value.** Keep components without that value internal to their owning entity or component, using a focused helper such as `RefCounted` when separate code is useful. Composition does not require extra scene nodes. Follow the [component authoring conventions](docs/godot_conventions.md#scene-components-and-internal-helpers), including a single clear Inspector owner for each tuning concern.
- Prefer event-driven communication where appropriate, using Godot signals for meaningful events. Keep continuous simulation in the callbacks that suit it.
- **Use a data-driven approach for all data-related concerns.** Keep authored content, configuration, and tuning values in editable data rather than embedding them in behavior code. Choose the simplest suitable Godot resource or data format.
- **Deliver physical, editable Godot assets.** Requested scenes, UI, and resources must exist as saved project files that the user can inspect, change, delete, and improve in the editor. Do not replace them with code that constructs everything at startup.
- Runtime construction is appropriate for genuinely algorithmic, randomized, or runtime-only needs. Instantiating an existing saved scene at runtime is also appropriate.
- Use the [Dread Origin naming conventions](docs/naming_conventions.md) for all new project assets, scenes, scripts, and authored data. Keep related assets together and preserve existing resource identities when moving files.
- For computationally heavy logic, propose moving the relevant work into a C++ plugin and exposing only what GDScript needs. **Always ask the user before implementing that native code or integration.**

## Godot coding requirements

- Follow the official [GDScript style guide](https://docs.godotengine.org/en/stable/tutorials/scripting/gdscript/gdscript_styleguide.html) for naming, formatting, and code organization.
- **Every Inspector-exposed exported property must have a meaningful `##` documentation comment** so the editor can display its hover tooltip. This applies to `@export` and specialized export annotations.
- Use `#` for ordinary GDScript comments and `##` for documentation. Never use Python-style triple-quoted strings for documentation or comments.
- In native editor labels, tooltips, and property hints, use ASCII punctuation or decode intentional Unicode with `String::utf8()` or a UTF-32 literal. Godot interprets narrow `const char *` strings as Latin-1 even when the compiler reads the source as UTF-8. Audit changed labels for misdecoded punctuation and units.
- Apply the detailed [Godot conventions](docs/godot_conventions.md) when writing scripts, scenes, resources, or organizing project files. That document also records the local Godot source reference.

## Verification and handoff

- Use judgment when testing. Keep automated tests focused on meaningful gameplay behavior and math-heavy logic. Avoid low-value tests that slow development without useful confidence.
- **Behavior tests own their tuning.** Set editable movement values on in-memory fixtures. Separate saved-asset checks from behavior checks. Verify saved assets have valid references, wiring, and supported ranges. Keep fixture edits in the test process and exercise the same runtime entry points used by the game.
- **Never write tests that require UI elements to have a particular color or font size.** Use visual inspection when presentation needs checking.
- Match verification to the change. For documentation, check the claims and links against the project. For movement changes, use the explorer and a suitable test level to verify the affected input and physics behavior. Use disposable fixtures for persistent edits and leave a previously empty project empty after testing.
- When a fix names another game or source implementation as its reference, identify the mechanism that produces the requested behavior, implement it in the affected project path, and compare the result against the reference under matching conditions. Report the concrete mechanism, the observed result, and any behavior still unverified.
- At completion, give a brief summary of what changed and what was checked. If the change can be tested manually, provide brief steps and the expected result. State clearly when a relevant check could not be performed.

## Documentation and instruction scope

- [Architecture](docs/architecture.md) is the master reference for the project's code architecture. Consult it when creating or changing systems, responsibilities, dependencies, data ownership, or the project structure.
- Read [First-person exploration](docs/architecture.md#first-person-exploration) before changing the explorer controller or camera.
- Read the [Vegetation instructions](vegetation/AGENTS.md) before authoring plant meshes, alpha-cutout materials, or vegetation shadow geometry.
- Keep this root file focused on project-wide rules. As substantial systems are introduced, place a scoped `AGENTS.md` in the relevant directory when it needs specific instructions, and link it from the relevant documentation.
- Put detailed system explanations in focused Markdown files and reference them from the architecture document or the nearest `AGENTS.md`. Read only the supporting documents relevant to the task.
- Before editing a directory, check for applicable nested `AGENTS.md` files. Codex discovers instructions on the path to its initial working directory. Check deeper scopes explicitly when entering them.
- Scoped instructions specialize the root guidance for their directory. Do not use them to silently weaken project-wide requirements; discuss a conflicting rule with the user.
- **Before every final handoff, verify that the AI-facing instructions, architecture, system documents, and links describe the saved project and runtime behavior.** Keep implemented facts distinct from proposals.

The instruction layout follows OpenAI’s [AGENTS.md discovery guide](https://learn.chatgpt.com/docs/agent-configuration/agents-md) and [best practices for reusable instructions](https://learn.chatgpt.com/guides/best-practices).
