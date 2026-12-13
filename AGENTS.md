# Dread Origin project instructions

Work only on the current request. Confirm the intended `project.godot` when several checkouts exist. This game uses the custom Godot 4.8 beta in the sibling `DreadEngine` checkout. In the shared workspace, read `../AGENTS.md` once if missing for collaboration, builds and delivery. A session at the Git root may omit it. Check both repositories for changes spanning them.

Use [controls](README.md) as needed. Discover current levels and materials. An empty catalogue and no main scene are valid. Desert Dunes and Playground are retired. Author scenes, materials and presets here. Native Terrain, Foliage, Caves, Rivers, Dynamic Sky and post-processing preview live in the engine. Needed engine changes and rebuilds, including Dynamic Sky parity, belong in that checkout. Install and verify the tested root `DreadEngine.exe` after rebuilding. See [engine references](docs/godot_conventions.md#engine-references).

## Creation Kit and world authoring

- For Kit work including bridge scripts, tests and docs, read [Kit instructions](CreationKit/AGENTS.md) if missing before editing. The external junction points to this same tree. Keep `CreationKit/.gdignore` and local build outputs. Start [new worlds](CreationKit/README.md#create-your-first-world) with an explicit Texture Set. Preserve sources, worlds and material libraries.
- Partitions stream a continuous world. Regions may span partitions and polygons. Separate authored heights, paint, layers and foliage from generated masks, baked cells and LODs. See [landscape](docs/landscape.md) and [region generation](CreationKit/docs/architecture.md#region-generation-and-landscape-textures) for ownership changes.
- Terrain, placements, regions and shared records save separately. Keep [editor sync](addons/creation_kit_sync/creation_kit_sync.gd) enabled. Notify after successful publication and protect unsaved work. Use native Godot Terrain, Foliage and Caves tools for scene authoring, brushes, rivers and cave geometry.
- For status and handoffs use the [project board](docs/planning/README.md) and its [backlog](docs/planning/backlog.md). Refer to the [old plan](CreationKit/docs/terrain_status_it.md) or [Slice handoff](docs/terrain-creation-kit-handoff.md) for historical decisions only.

## Scope and collaboration

- Before each manual verification session with Computer Use, describe the application and checks and wait for explicit user approval before launching, inspecting or controlling the app. Ask again after an interruption.
- If an open application blocks delivery, finish preparation and ask the user during the active turn to save and close only that application. Explain the blocker, keep the turn open, recheck the lock and resume delivery when it clears.

- Implement only requested changes. Resolve routine choices simply. Explain material alternatives and tradeoffs before departing from the requested design. Suggestions and brainstorming authorize discussion only. Write design documents when requested.
- Keep localized tasks with one agent. Delegate when explicitly requested or when independent work clearly saves time. Reuse previous results and avoid duplicate investigation, builds and reviews.

## Architecture and authoring

- Prefer simple composition over deep inheritance. Add scene components only for meaningful editor authoring or tuning. Keep other helpers internal, using `RefCounted` where useful. Give each tuning concern one Inspector owner. See [component conventions](docs/godot_conventions.md#scene-components-and-internal-helpers).
- Use signals for events and appropriate callbacks for continuous simulation. Keep authored data and tuning in editable resources or suitable data files.
- Deliver physical, editable scenes, UI and resources. Instantiate saved scenes as needed. Reserve runtime construction for procedural, randomized or runtime-only content.
- Follow [naming conventions](docs/naming_conventions.md) for new assets, scenes, scripts and data. Group related assets and preserve resource identities on moves.
- For compute-heavy logic, propose a C++ plugin with a minimal GDScript API. **Ask the user before implementing that native code or integration.**

## Godot coding requirements

- Follow [GDScript style](https://docs.godotengine.org/en/stable/tutorials/scripting/gdscript/gdscript_styleguide.html) and relevant [Godot conventions](docs/godot_conventions.md) for scripts, scenes, resources and file organization.
- Document every Inspector export, including specialized annotations, with a meaningful `##` tooltip. Use `#` for ordinary comments. Never use Python-style triple-quoted strings for comments or docs.
- Use ASCII punctuation or decode intentional Unicode with `String::utf8()` or UTF-32 literals in native labels, tooltips and hints. Godot interprets narrow strings as Latin-1. Check altered punctuation and units.

## Verification and handoff

- Verify the changed behavior. Focus tests on meaningful gameplay and math. For movement, exercise the explorer's inputs and physics in a suitable level. Use disposable fixtures for persistent edits and leave a previously empty project empty.
- Set editable movement tuning on in-memory behavior fixtures and use runtime entry points. Check saved assets separately for references, wiring and supported ranges. Inspect presentation visually. Never assert a particular UI color or font size.
- When a fix names another game or implementation, identify the mechanism, implement it on the affected path and compare under matching conditions. Report the mechanism, observations and gaps.
- Briefly report the outcome, checks, limitations and any manual steps with expected results.

## Documentation and instruction scope

- Consult the affected [architecture](docs/architecture.md) sections for changes to systems, responsibilities, dependencies, ownership or structure. Read [first-person exploration](docs/architecture.md#first-person-exploration) before changing controller or camera and [vegetation instructions](vegetation/AGENTS.md) before authoring plants, cutouts or shadow geometry.
- Check for nested `AGENTS.md` when entering a deeper scope. Reuse loaded instructions and inspect only relevant supporting sections. Recheck when changed or missing from context. Discuss conflicting rules with the user.
- Keep global rules here. Link domain rules from the nearest guide or architecture. Place substantial explanations in focused docs. Distinguish implemented facts from plans.
- Before handoff, check instructions, guides, architecture and links affected by the change against the saved project and behavior. Include downstream consumers of changed contracts. Reserve full documentation audits for explicit requests.
