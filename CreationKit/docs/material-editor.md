# Material Editor

## Try a single-material plant

1. In **Object Window** open **World Objects** and search for **Shrub Compact Atlas**. Right-click it and choose **Edit Material**. You can also enter from **Open Material** in the model inspector.
2. Select **Base Material** under the stack. On models with multiple surfaces, **Surface** chooses the base material and paint focus. **Apply To** controls layer targets independently.
3. In **Texture Maps**, use the circular arrow next to Roughness. The editor places a grayscale texture below the 3D preview. Adjust black and white points, contrast, gamma, detail and blur. Keep white above black. Choose **Roughness** in the 3D channel picker to inspect the distribution on the mesh, then **Lit** to judge reflections.
4. **Reset** restores generator defaults. **Cancel** returns to the previous draft. **Apply** keeps the generator in the draft. Reopen it to continue editing or choose **Use original map** to restore the assigned texture. For opacity use the second tool beside albedo.
5. Choose **Apply Recipe** and try **Foliage Temperate** or **Rock Arctic**. A recipe replaces the stack and can replace generator settings. Apply it before individual adjustments. Use **Undo** to undo the recipe on the same surface. Check the activation of each layer and use **Simulate** to compare against weather.
6. Use **Save Material**. This publishes edits to the shared base first, then the model stack. If the second step fails, the base has already been saved. Correct the reported layer issue and retry. Other models with baked copies can be refreshed with **Rebuild Materials**.

## Update placed models

For one model, edit its maps and layers together and choose **Save Material** once. Check that publication succeeds. The model supplies the mesh, masks and material to all its ordinary managed placements. The open 3D Render Window refreshes those references after the current gesture. A newly launched game loads the published model. A game already running needs a restart to see the new assets.

Use **Save Objects** for placement changes such as moving or adding a model. You can leave existing references where they are. An explicit local override authored outside the Kit can take precedence. For a shared base used in baked stacks on other models, select the affected models in the Object Window and choose **Materials → Rebuild Materials...** to republish those stacks together.

## Surface detail in layers

Select a mask, expand **Procedural Conditions** and use **Mask** to inspect coverage. Switch to **Lit** to evaluate group opacity and weather. **Curvature** in the view picker shows the source curvature before the layer controls.

- **Noise** varies coverage. **Noise Scale** adjusts the size of two overlapping 3D patterns in model space. Start at 4 near the centre of the slider. Try 1 for broad patches or 32 for broken edges. Fine detail fades at a distance. Existing recipes retain their numbers but the pattern changes. Save Material to refresh baked masks.
- **Curvature** favours grooves below zero and ridges above zero. Increase **Curvature Contrast** to separate shallow bends from flat areas. A flat face without variation in its vertex normals has no curvature detail to amplify.
- **Ambient Occlusion** favours sheltered points above zero and open points below zero. Increase **AO Gain** to include partially sheltered points more strongly. **Exposure** tests visibility along the projection direction. Both tests sample the model itself, excluding other placed objects.
- **Edge Softness** stops at the smaller of 90° and Maximum Slope. Slopes above 90° allow coverage under overhangs. Move a relative height boundary inward to enable **Height Falloff**. Controls that depend on another setting are dimmed until it is active.

Geometric snow, dust and moss use the underlying normal map to break up coverage at ledges. The projection direction and slope work in model space. Noise shifts the edge. Height, exposure, curvature and occlusion still constrain coverage. Painted and combined masks retain their baked footprint and receive finer relief inside it. The exported mask PNG is a guide to coverage before the shader adds the fine detail. Flattened material exports retain the baked projection.

On solid surfaces **Wet Surface** derives the film from the underlying roughness, normal detail, albedo and occlusion. The mask and weather still control where water is allowed. No additional wetness texture is required. Foliage keeps its separate leaf response.

Choose **Save Material** or **Materials → Rebuild Materials...** once for stacks published before directional detail was added.

## Maps

The generator estimates surface details from the source image. Check highlights, shadows and alpha edges under several lighting conditions. The live proxy has a maximum edge of 320 pixels. Saved results use the albedo resolution. Original texture files stay intact. The saved material carries its sources, generator settings and embedded textures. Roughness, ambient occlusion and metallic share a packed texture. The generated thumbnail displays the individual channel. The metallic factor must be above zero for the metallic map to influence reflections.

Generation is available on compatible PBR materials. Custom shader uniforms retain their own authoring workflow. Layer groups support up to eight distinct material and activation combinations. For many masks of the same snow or moss, add mask operations within a group.

## Object Window batch actions

Select models with Ctrl or Shift, then right-click **Materials**. Check **Used By** before changing a shared base. Save pending edits first. Changes to base materials can affect models outside the selection.

- **Create Single Material Variant** combines visible vegetation surfaces into one atlas variation. The source and shadow geometry remain available. Existing paint stays on the original. Use the new variation for new placements. Already unified plants are reused.
- **Generate from Albedo** adds normal, roughness and AO generation to linked base materials. Existing generator settings take precedence.
- **Apply Recipe** replaces the stack, including existing paint, on each selected model. Use a recipe saved without strokes and with **Entire Mesh** targets. Included map settings apply to the editable linked bases.
- **Regenerate Maps** runs saved generators again. **Rebuild Materials** republishes saved layer stacks.

The queue handles one model at a time and skips previously processed shared bases. Stopping leaves completed publications in place. Check the detailed report for skipped or failed assets. Open older per-surface stacks once and save them in the editor before rebuilding them as a batch.
