# Vegetation authoring

These rules cover published models under `models/vegetation/` and their textures under `textures/vegetation/`. Follow the [project naming conventions](../docs/naming_conventions.md).

Read [Landscape authoring](../docs/landscape.md#painting-foliage) for the editor and import workflow and [Plant Variations](../docs/world_formations.md) for generator inputs.

## Authoring ownership

- In Godot, use **Terrain** for the surface and **Foliage** to paint, replace and transform foliage instances. Save through the owning scene. For Kit workflows follow [Kit instructions](../CreationKit/AGENTS.md). Individually placed plants in [Props](../CreationKit/README.md#props-and-history) are managed world references saved with **Save Objects**. Preserve both kinds of placement.
- In the Creation Kit, open native surface materials under **Miscellaneous → Texture Set**. Open **World Objects → Flora**, **Grass**, **Tree**, or **Static** to inspect a published model. These modeless forms keep the preview with the record. The Kit's shared **3D Render Window** shows terrain cells from **Cell View**.
- Use the current [landscape workflow](../docs/landscape.md) for ownership. Preserve painted transforms, asset paths and resource UIDs when revising a plant. If an asset move is requested, update the saved references and keep its UID. Keep the existing visual meshes, shadow meshes, and foliage collision setup unless the asset itself is being revised. Verify painted trees retain trunk collision and their authored ground contact in the level.

## Choose the construction

Use the [vegetation asset workflow](../docs/vegetation_pipeline.md) to choose a construction for the plant's growth habit. Ground cover, leafy shrubs, cacti and trees use different structural parts, levels of thickness and cutout groupings. Maintain that structure when creating variants.

- Inspect the existing mesh and its alpha coverage from straight above, oblique and ground-level views. Check painted examples at both walking distance and the distance where their shapes reduce to a few pixels.
- For open dry shrubs, Leafless Low Scrub is a reference for local branch fragments. For leafy shrubs, verify the continuity of stems, offshoots and leaves. For tussock grasses, inspect the center and the roots of the outward growth. For cacti, check the volume and attachment of solid parts.
- Bake the project's own branch art onto those fragments. Keep albedo and alpha, tangent-space normals, and occlusion, roughness, and metallic maps aligned in a compact atlas. Verify tangents after triangulation and use coverage-preserving mipmaps at the material's alpha cutoff. Check that the silhouette retains open gaps and enough visible mass at distance.
- Preserve the ground pivot, the asset's scale and bounds, painted transforms, and wind weights. Inspect solid bodies such as cactus barrels and trunks in three dimensions. Use cutouts for details or branches where their silhouette and lighting benefit from them.
- Compare visible cost and overdraw in a dense painted area when choosing a triangle or texture budget for a family. Validate default and minimum card budgets and several seeds so that generated variants preserve the authored support and canopy structure.

## Shadow checks

- Compare the before and after in the actual level with identical camera, framing, exposure, wind, and weather. Include a clear morning with side lighting and a clear midday view. In Desert Dunes the reference hours are 07:00 and 12:00. Inspect a close plant, a dense group, and the distant slope. Use moving captures to judge shadow flicker.
- Check the visible plant and the shadow it projects on the ground. A plant can receive its own directional shadow and shadows from nearby plants. To diagnose mutual shadowing, hide the shadow-only batches of one variant in a test capture, then inspect other plants that remain visible and keep casting. Use the same lighting to distinguish the effect from shading along a card.
- Preserve contact, the cast footprint, and wind behavior when changing a visible mesh. A separate caster can reduce shadow raster cost. Check its silhouette against the new visible branches from low and high sun angles. Use the installed editor to verify both imported assets and the painted scene.
