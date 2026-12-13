# Dread Origin naming conventions

Use these conventions for new first-party project files, editor-visible asset names, and editable data. Choose names that identify the asset and its role in the project. Give an authored record a readable display name such as **Desert Dunes**, and use a stable path stem such as `desert_dunes`. The display name, path and stored identifier each have their own job.

## Names by kind

Use lowercase `snake_case` for directories and first-party file stems whenever the owning tool permits it. Use specific words that a teammate can search for. Add a qualifier such as `wet`, `interior`, or `night` when it distinguishes real content. Number real variants or takes consistently within their family. Keep the variant before a texture map suffix, as in `coconut_palm_02_N.png`.

| Kind | Convention | Example |
| --- | --- | --- |
| Scene or level | Name the place, entity, or reusable interface. Use the existing domain folder under `scenes/`. | `scenes/levels/desert_dunes.tscn`, `scenes/ui/weather_widget.tscn` |
| Script | Name the behavior or responsibility. Keep Godot classes and scene nodes in `PascalCase`. | `scripts/player/first_person_explorer.gd`, `FirstPersonExplorer` |
| Shader | Name the surface or effect it owns. Give a shared include the name of the behavior it supplies. | `desert_sand.gdshader`, `foliage_lighting.gdshaderinc` |
| Material | Name the material and meaningful variant. Keep reusable material resources with the existing material family. | `materials/landscape/desert_sand.tres`, `river_stone_wet.tres` |
| Mesh, vegetation, or atlas | Name the object or species. Add the real variant, part, or LOD when the author needs to tell them apart. | `coconut_palm_02.tscn`, `coconut_palm_fronds_A.png` |
| Data or preset | Name the subject plus a distinguishing purpose where useful. Keep authored configuration in its owning data or preset folder. | `desert_climate.tres`, `windward_dunes_weather.tres` |
| Audio | Name the source or event. Suffix numbered takes within a sound family. Give reusable sound resources a readable title in the Kit. | `stone_footstep_01.ogg`, `Dungeon Stone Footsteps` |
| Test or document | Name the system or behavior the file covers. Keep each with the existing test or documentation group. | `cell_transition.gd`, `vegetation_pipeline.md` |

Examples show naming patterns for new content. The [Godot conventions](godot_conventions.md#folder-organization) describe folder ownership and code conventions.

## Texture maps

Use a shared, descriptive stem for every map in a texture set. Add the exact map suffix immediately before the file extension.

| Suffix | Map | Example |
| --- | --- | --- |
| `_A` | Albedo or base color | `dungeon_stone_A.png` |
| `_N` | Normal | `dungeon_stone_N.png` |
| `_R` | Roughness | `dungeon_stone_R.png` |
| `_AO` | Ambient occlusion | `dungeon_stone_AO.png` |
| `_M` | Metallic | `dungeon_stone_M.png` |
| `_ORM` | Packed ambient occlusion, roughness, and metallic | `dungeon_stone_ORM.png` |
| `_H` | Height | `dungeon_stone_H.png` |
| `_E` | Emission | `dungeon_stone_E.png` |
| `_Opacity` | Separate opacity mask | `coconut_palm_fronds_Opacity.png` |

In an ORM image, the red channel carries ambient occlusion, green carries roughness, and blue carries metallic. An albedo image can also carry cutout opacity in its alpha channel. Keep `_A` on that image and use `_Opacity` for a separate file. Foliage atlases keep the same UV layout across the material maps. [Godot ORM channel usage](../../DreadEngine/scene/resources/material.cpp) · [Vegetation pipeline](vegetation_pipeline.md)

During export or import, give the maps their shared stem and final suffix before wiring the material. Bind each map to its intended slot, check the normal-map import settings, and keep numeric masks and packed channels in the material's data color space. Check that opacity survives when the material uses alpha cutout. Descriptive names also apply to UI images, environment images, and effect masks that serve a purpose outside a material texture set.

## Creation Kit folders

| Record or picker | Project folder | What belongs here |
| --- | --- | --- |
| Models | `res://models/` | Renderable game assets for the Material preview. Use subfolders such as `props/furniture/`, `props/books/`, and `vegetation/`. The Kit walks subfolders for meshes, model scenes, and foliage types. |
| Vegetation | `res://models/vegetation/` | Approved plants and trees. Keep authored FoliageType variants in the family’s `variations/` folder. This is also the vegetation branch of the Foliage picker. |
| Texture | `res://textures/` | Runtime maps and textures available for material authoring. Local imports start in `textures/imported/`. Texture Lab writes to `textures/generated/`. |
| Image | `res://data/art/references/` | Art references and visual source images. These appear in Image. |
| Sound Clip | `res://data/audio/clips/` | Game recordings. Local imports start in `data/audio/clips/imported/`. The Dynamic Sky audio folder is also indexed and its upstream recordings keep their provenance label. |
| Texture Set and Material | Native material resources in the project | BaseMaterial3D resources appear under Texture Set and shader materials under Material. Keep editable files beside the owning asset or in the relevant material library. |

The default model root is declared by `dread/creation_kit/model_root` in [project.godot](../project.godot). Putting an asset under that root publishes it to the model picker. Moving it out removes it from the picker after refresh and requires updating any existing references. Godot project systems can still load their own assets from other folders.

Keep levels, test scenes, effects rigs, and tool demos with their respective systems. In particular, keep the old Flora source maps in `sources/vegetation/flora/`. Those files are retained for authoring and the Godot editor ignores the source archive. The active maps are named and published in `textures/vegetation/flora/`. Take a source map into the runtime texture library when it becomes part of an authored material. Retired vegetation prototypes are kept under `sources/vegetation/legacy/` with their material and texture relationships. Restore an asset to its published folder and reimport it before assigning it. The vegetation manifest lists source maps under `archivedTextures`.

## Checking the project

Run **File → Validate Loaded Data** in Dread Creation Kit to check the first-party file names, native record locations, dependencies, and record catalogue. Vendor assets inside their add-on folder and the existing engine-owned `vegetation/_shared/` directory keep their internal names. Reports include missing Godot paths, unresolved UIDs, import sidecars, and glTF file links. **View → Warnings** lists the results. The check leaves the original files untouched.

## Placement and asset identity

- Put standalone runtime textures under `textures/` or the established texture folder of the owning system. Put exported meshes, material resources, and scenes with their existing family. Keep generators, specialized atlases, and authored demo assets near their owning system. The Texture Lab's default save destination is `res://textures/generated/`. Name the saved PNG for its intended use. [Godot folder organization](godot_conventions.md#folder-organization) · [Texture Lab](../CreationKit/docs/texture-lab.md)
- Keep tool-required filenames such as `project.godot` and `AGENTS.md`. Keep vendor filenames within their import boundaries and preserve the names or identifiers required by importers, generated data, terrain tiles, and caches. Apply the first-party convention when authoring an independent project asset from source artwork.
- Keep stored record IDs, serialized property and type names, and referenced node names stable across a display-name change. Plan an explicit migration when a saved identifier must change. Existing assets can keep their paths until an asset migration is in scope.
- For an asset move or rename, inspect the current references before choosing its final path. Preserve the resource UID. Move the relevant `.uid` and `.import` sidecars together with the source and verify the resulting Godot import metadata. Keep the UID in scene and resource headers where present. Update path-based references in scenes, materials, scripts, exported `NodePath` values, catalogs, and custom data as applicable. Check exact casing and path collisions on disk, reimport, and reopen the affected assets through their normal authoring and runtime paths.
