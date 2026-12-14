# Dread Creation Kit

The standalone Windows application edits Dread Origin content definitions. Its source is tracked in the game's `CreationKit/` directory. Open `CreationKit/bin/DreadCreationKit.exe` after building. In the development workspace the established sibling `CreationKit` path resolves to the same directory through a local Windows junction. The app discovers the enclosing Godot project, the tracked bridge, and `DreadEngine.exe` in the project or the surrounding workspace.

[Documentation index](docs/README.md) · [Project board (Italian)](../docs/planning/README.md) · [Italian landscape tutorial](docs/region_generation_it.md) · [Architecture](docs/architecture.md) · [Verification](docs/verification.md) · [Agent instructions](AGENTS.md)

## Create your first world

**New Worldspace** opens automatically when the catalogue has no terrain levels. To create another world, choose **File → New Worldspace** or **New Worldspace** in **Cell View**. Browse existing worlds through **World → Worldspaces** or open **Cell View** with **F4**.

1. Enter a name and check the suggested **Worldspace ID**. The ID names the files and must be unique. Use up to 48 lowercase letters, digits and underscores, starting with a letter.
2. Choose the grid and cell size. The default 2 × 2 cells at 125 m give a 250 × 250 m world. **Origin and streaming → Region edge** groups cells into streaming partitions. Author surface and weather regions separately in **World → Regions**. Leave the grid centered or specify the first corner in metres. The form shows the total area and raw data estimates.
3. Choose **Terrain Quality**. At 125 m per cell, **High** gives 510 height intervals (24.5 cm) and 1,024 paint intervals (12.2 cm). **Ultra Paint** halves the paint spacing. **Custom** lets you set the two independently.
4. Choose **Base Texture Set** explicitly and check up to three other materials under **Paint**. Select at least one extra material to paint a second surface. To use an existing image, open **Object Window → Miscellaneous → Texture**, right-click the PNG and choose **Create Texture Set...**. Check **Texture Maps → Albedo** and save the set. You can also start a blank set from **Miscellaneous → Texture Set** with **Ctrl+N**. Saving a set updates the open catalogue.
5. Click **Create Worldspace**. Keep the Kit open until the initial bake completes. **Cell View** opens on the saved grid. Double-click a cell to open its terrain. A new flat world has a uniform relief map until you sculpt and save it.

The Kit writes a playable scene at `res://scenes/levels/<id>.tscn` with a player and sky. The Kit sets an empty project launch scene after successful creation if the project revision still matches. It preserves any existing launch choice. To play a particular world, open that scene in Godot and press **F6**.

## Saving the project

Press **Ctrl+S** from a Kit window or choose **File → Save All**. The Kit checks open and hidden editors, saves edited records and materials, finishes the terrain bake, saves object edits and publishes changed regions against the saved heights. Release the mouse to finish any active stroke. If a save fails, the remaining drafts stay open. Fix the reported problem and press **Ctrl+S** again. Earlier successful writes stay on disk.

When closing the Kit, choose **Save**, **Discard** or **Cancel**. **Cancel** returns to work. A separate export such as a Texture Lab image still needs an explicit choice of result. The following commands remain available for focused saves.

| Work | Command | Result |
| --- | --- | --- |
| Texture maps, scale and surface properties | **Save** in the Texture Set | Updates the material wherever it is referenced. |
| Sculpt, manual paint, local corrections to generated surfaces, palette and Edit Layers | **Save Terrain** | Publishes terrain changes. Wait for the bake before generating from new heights. |
| Region areas, rules, priorities, transitions and climate | **Save Regions** | Publishes the draft, full-resolution masks and generated objects together. Use **File → Save Regions** in the 3D Render Window to publish just the region draft. |
| New terrain heights with unchanged region rules | **Save Terrain**, then **Save Regions** | Wait for the bake. Save Regions recalculates coverage and placements even when the region draft has no edits. Manual paint stays on top. |
| Placed props and individual edits to generated objects | **Save Objects** | Saves placements, transforms and exclusions. Visibility and picking locks remain local. |

## Play from the Kit

The **Play** toolbar launches one game process. **Play Game** (F5) starts the project's main scene. **Play Current World** (F6) uses the saved level loaded in the 3D Render Window. **Restart** (Ctrl+F5) repeats the previous launch with its original settings and position. **Stop** (F8) affects only that Kit session. Use the shortcuts with a Kit window focused. In the game F8 still controls play speed. Embedded 3D previews pause drawing until the game exits.

When edits are pending, **Save & Play** runs Save All in its normal order. A conflict or new unsaved edit prevents launch. Targets already saved remain published. **Play Saved** leaves drafts open and plays the last published data. **Cancel** returns to editing. **Play Settings → Always Save Before Play** skips this prompt.

**Use Preview Time** and **Use Preview Weather** start enabled. Turn either off to use the scene value. **World** samples the starting region. A selected preset starts the simulation and regional influence returns over five seconds. **Lock Time** and **Lock Weather** independently hold the initial values. Both start off. Preview display toggles do not disable game effects.

In the 3D view, briefly right-click without modifiers for **Play from Here**, **Play from Camera** or **Copy World Coordinates**. Camera starts on the surface directly below the eye. Both starts face the horizontal camera direction and respect **Local Override** for enabled preview settings. A drag still looks around. Tool gestures take precedence. Choose a dry, walkable surface with saved collision. If a click hits a decorative mesh, the game checks for support up to 1.5 m below it at the same X and Z. A steep or submerged first hit still blocks the launch. Bake terrain before testing changed ground.

## Desktop windows

Click a column header to sort and drag its edge to resize it. The Object Window keeps widths and sorting per category. Sorting a list does not reorder the underlying rules or layers. The main toolbar offers direct access to scene commands, terrain and region saves, landscape editing, grid and region overlays, Texture Lab, validation and warnings. Actions that need an open cell become available with the preview.

The movable **Preview Weather** toolbar sets shared weather and time. See [Preview the world’s weather](#preview-the-worlds-weather) for the controls. The Weather editor can also preview its own draft. Preview controls do not edit the game clock or commit Weather records.

In a perspective viewport, middle-drag to orbit, Shift + middle-drag to pan, and scroll or Ctrl + middle-drag to zoom. Click the view and use W, A, S, D to move, Q to descend, and E to rise. Hold the right mouse button to look around or press Shift + F to toggle freelook. Esc releases freelook. While freelook is active, the wheel adjusts flight speed. In model and material previews, hold Shift before pressing the right button to scrub local time. Drag right to advance, left to rewind, or vertically for fine adjustment. This selects Override and clears Manual Sun. Studio Lighting rotates the studio light instead. Start flying before pressing Shift to accelerate without changing time. In terrain cells, Shift + F frames a selected prop when landscape editing is off.

- **Object Window** (F2) groups native records under **Audio**, **Miscellaneous**, **World Data**, and **World Objects**. Climate, Environment and Weather are under World Data. Flora, Grass, Static, and Tree are under World Objects. Use the text filter and **Show Edited Forms Only** above the table. Drag the divider to resize the category tree. Double-click the name to edit a record or right-click for creation commands. For textures and materials, click the [Preview thumbnail](#inspect-textures-and-materials) to inspect the image. The Kit restores the last window layout on launch and maximizes on the current monitor for a first session.
- **3D Render Window** (F3) shows the selected terrain cell. Its **File**, **Edit** and **View** menus leave the viewport clear. **View** opens movable, resizable tool windows and offers **Reset View**. In **View → Preview Environment**, choose **Follow Global** or **Local Override** for weather and time. Individual records, Texture Lab and Mountain Generator keep their own previews.
- **Cell View** (F4) pairs a shaded height map with the cell list. Click a cell to inspect it. Drag a rectangle to select several cells. **Shift+click** toggles one cell, **Shift+drag** adds and **Alt+drag** subtracts. On the map or list, **Ctrl+A** selects the world, **Ctrl+I** inverts and **Esc** clears. The count shows selected and total cells. The selection stays with its world while Cell View remains open. Selection alone leaves 3D loading unchanged. Wheel to zoom, middle-drag to pan and press **Home** to fit the grid. Press **F** to frame the selection in 3D. Right-click the map or list for **Expand Selection** (one ring including diagonals) or **Invert Selection**. **Rename Cell** requires one selected cell and a region map. Load, Unload, Isolate and Restore Automatic Streaming are disabled while the preview supports only automatic streaming. Double-click a cell or enter grid **X** and **Z** and click **Go To** to open it. Double-click a region to locate it in **Regions**.

### Preview the world's weather

1. Open a terrain cell, choose **View → Preview Environment → Follow Global** in the Render Window and enable **Weather Effects** in the main toolbar.
2. Select **World**. Fly the camera into a saved weather region. Look at the status line for the active weather, temperature and time. An overhead view from outside the region samples the weather at the camera. Near a saved boundary the local influence changes with its falloff. **Save Regions** refreshes these zones in the active view.
3. Pick a named preset to replace the regional weather for this preview. Turn off **Weather Effects** to clear dynamic snow and dust from the preview immediately. Painted surfaces and permanent directional materials remain visible. Choose **World** and enable effects to return to the saved regions.
4. The clock starts paused. Use **Time** to compare locations at a fixed hour or **Play** to advance one game hour every ten real seconds. Pause to freeze the clock while particles keep moving. **Local Override** gives the terrain preview its own fixed time and weather. The effects switch still applies.
5. In **View → Preview Environment → Accumulation**, choose **Fast** (default) for quick feedback or **Game** to use the world's settings for snow, dust and wetness, including melting, clearing and drying. Switch during a storm to change the rate while keeping existing deposits. To compare from a clean surface, turn **Weather Effects** off, select **Clear**, turn effects back on and then choose **Snow**. The Kit remembers the choice for the 3D Render Window in both **Follow Global** and **Local Override**. The clock and standalone previews keep their own timing.

The terrain preview suppresses sound, random radial storm spawning and wind shake. Standalone asset previews use Clear when linked to World. Check the full simulation in game.

### Appearance

The Kit starts in **Fusion Dark**. In the main window choose **Edit → Preferences… → Theme → Windows Light** for the previous Windows appearance.

In **3D Region Overlay**, **Color opacity** starts at 70%. **Show borders** starts enabled with a **Border width** of 0.75 m, adjustable from 0.1 to 10 m. To see only outlines, keep borders enabled and set the color opacity to 0%. Border width controls the visible line. The region’s **Transition** controls the blend between areas.

Changes preview immediately in open windows. **OK** saves your preferences across restarts. **Cancel** or closing Preferences restores the previous settings.

### Regions and generated surfaces

[The Italian landscape tutorial](docs/region_generation_it.md) starts with eight albedo PNGs and builds a pass between desert and snow.

Choose **World → Regions** in the main window or **View → Regions…** in the 3D Render Window. Use **Ctrl+F** to filter up to 512 regions by name. In **General**, set the region's priority, map color and transition. These settings apply to all its areas. Enable **Landscape Textures**, **Objects** and **Climate / Weather** independently.

#### Draw and edit boundaries

The area selector above the map chooses which part of the region you can change. One area can include several separate patches and holes. For example, paint three snow patches in **Area 1** to edit them together. Use **Add Area** only when you want a separate entry you can select and edit independently.

To paint several existing areas as one, select a filled area and click **Merge Areas** beside **Add Area** and **Remove Area**. Check other filled areas in the same region or use **Select All**. With only two filled areas, the other one is already checked. Choose **Merge Areas** to confirm or **Cancel** to leave the draft unchanged. The result occupies the earliest selected position. Gaps remain open and each contour stays editable. **Ctrl+Z** and **Ctrl+Y** undo and redo the entire merge in one step. Use **Save Regions** to publish it.

**Remove Area** deletes every patch in the selected area. If it is the only area, the selector keeps one empty entry. Before saving, draw or paint each empty area, or remove it if another area remains. Each region needs at least one complete area.

- **Draw Boundary** places one vertex per click. After three vertices, press **Enter**, click the first point, right-click, double-click or use **Finish** to close the polygon.
- To adjust one outline, turn off the brush, click the shape on the map and choose **Edit Boundary**. If the area has several outlines, use the arrow next to **Edit Boundary** to choose one. Drag a vertex, click a segment to add a vertex or press **Delete** to remove the selected vertex. Points snap near the world edge. Hold **Alt** to disable snapping inside the terrain. New points and brush strokes stop at the world edge. To trim an older outline, open the arrow beside **Edit Boundary** and select **Fit Area to Terrain**. This clips the selected area in the draft and supports undo. Check fixed corners after trimming.
- **Ctrl+Z** or **Backspace** undoes a vertex edit. **Ctrl+Y** redoes it. **Clear** lets you redraw the outline. **Finish** applies it to the region draft and **Esc** cancels the outline edit.
- Scroll to zoom, drag with the middle or right button to pan, and press **Home** or click **Fit Map** to recenter.

#### Paint a region on the map or in 3D

- **Map** — Select an enabled region, choose an area and click **Paint Map**. You can also **Ctrl+right-click** to pick an area under the pointer and start painting.
- **3D** — Open a cell and press **R** or click **3D** on the map toolbar to show the overlay. With **Colors** on, **Ctrl+right-click** picks the area under the pointer. This works with the Regions window closed. To use the map's selected area instead, click **Paint in 3D**. Adjust [overlay appearance](#appearance) independently of the terrain.

Both brushes clip the painted footprint to the terrain perimeter, including at corners. They affect only the selected area. Painting across another area of the same region leaves that area's geometry intact. The area names and selection stay the same as you add, cut or reconnect patches.

| Input | Effect |
| --- | --- |
| Left-click or drag | Add coverage to the selected area, even far from its current outline. |
| Shift + left-click or drag | Cut a hole, split a patch or erase coverage within the selected area. Erasing all its coverage leaves an empty entry. |
| Shift + wheel | Change the brush radius in metres. |
| Ctrl + wheel | Change the region transition. In 3D, hold **F** and release over 0, 10, 30 or 100 metres for a preset. |
| Esc | Cancel the current stroke or exit painting when idle. |
| Ctrl+Z / Ctrl+Y | Undo or redo a completed edit in this region. |

A region can contain up to **128 contours in total**, including the pieces needed to represent holes. Each contour allows **3 to 512 vertices**. The selector shows the total vertex count for the area. Use the arrow beside **Edit Boundary** to see each contour's count. If a stroke exceeds the limit, simplify an outline or reconnect nearby patches in the same area.

#### Preview and publish the surface

**Slope Falloff** (degrees) and **Height Falloff** (metres) soften each parent or child over the entered width. Choose **Inside** to reach zero at the limit, **Centered** to put half the fade on either side, or **Outside** to start fading at the limit. Zero keeps the original comparison. Existing rules default to **Centered**.

Use **Edge Softness** (0–10 m) on the texture that takes coverage from another layer. It smooths the shape of the patches in world space. Zero keeps the original edges. For ice on snow, try **0.75 m** on the ice child. Use **Inside** with a positive falloff for a strict cutoff. See the [worked example](docs/region_generation_it.md#sfumare-il-ghiaccio-in-base-alla-pendenza).

In **Landscape Textures**, click a thumbnail to inspect the albedo. Double-click a rule name or click **Open** to edit the shared Texture Set. To change just the selected rule, right-click → **Replace Texture Set…**, filter by name or path and confirm. Its hierarchy, density, slope and height stay intact.

Open a cell from the same world in 3D. Adjust a slope threshold, density, transition or boundary. Turn off the color overlay to judge the surface directly. The draft reads saved heights. Ordinary drafts use up to 512 intervals per partition axis. A generated object rule with an **On surface** filter uses the publication grid for the affected partition. Discarding restores the published surface. Later parents take precedence, children replace parts of their parent and manual paint stays on top.

Save sculpt changes with **Save Terrain** first. Then use **Save Regions** even if you changed only the terrain heights. It waits for queued map strokes, validates the region draft and publishes the definitions and full-resolution coverage together. The open view receives the new coverage without restarting.

See [how the game reads generated coverage](../docs/landscape.md#generate-landscape-textures).

#### Preview a rule

In **World → Regions** select a rule under **Landscape Textures** or **Objects**. Start with the existing height, slope and surface controls. Keep the seed fixed. Use the preview selector above the map or **View → Preview Rule** in the linked 3D window.

- **Selected** isolates the chosen term. **Combined** shows the weight before selection. **Result** shows the resulting rule coverage or placements. Two rules can contribute to one material. Use **Inspect** on the map and hover over the readout for the individual contribution and composite. The linked 3D view also reports manual cover and the remaining generated contribution.
- Open **Additional Conditions** and press **+**. Choose **Context**. Open the **Function** dropdown or type a name, alias or keywords into it. Use the arrow keys and **Enter** to choose, then set the comparison and its arguments. The **Preview** checkbox in the item controls both views. It starts in **Selected**. Uncheck it to stop previewing the pending edit. Closing the item restores the previous preview mode. Change the parameters before pressing **OK** and watch the Regions map and the linked 3D terrain. Purple means zero and gold means full weight. Right-click a condition to group it with **All** or **Any**. **Esc** drops the pending edit. **OK** applies it to the draft.
- For numeric lower limits, upper limits and **Between**, set **Falloff** in the function's units and choose **Falloff Mode**. **All** multiplies weights and **Any** uses the strongest match. Boolean tests, equality and inequality remain exact.
- Use **Influences** for gradual changes. Try a decreasing **GetDistanceToRegionCorner** curve. Choose **Distribution → Patches**, vary **Patch Size** in metres and adjust **Aggregation** and **Irregularity**. **Legacy** retains the original clustering algorithm.
- Wait for **Full Quality** on saved heights. Hold **Compare** in Regions to see the last published result in the linked 3D view. Release it to restore the draft. Use **Save Regions** to publish. Preview and inspection alone do not change the record.

See the [guided comparison](docs/region_generation_it.md#prova-condizioni) for a repeatable test.

#### Read a live guide

Use **Selected** with opacity at 100% to isolate the current measurement from the ground material. Cyan marks the lower threshold or Start. White marks End. The legend gives the response at both ends, including direction and intensity. Hover the map or the terrain. Use **Inspect** on the map to pin a point in both views. **Combined** shows the overall weight. **Result** hides the measurement guides in 3D.

| Function | What to look for |
| --- | --- |
| GetDistanceToRegionCorner | Orange traces the chosen region’s drawn perimeter. Shift-click a marked turn on the map or linked 3D terrain, or select **Region outline corner** by X/Z. In 3D the dashed outline and orange markers beyond the terrain remain selectable at their original X/Z. New rules start with the lowest X, then Z. The highlighted centre stays fixed while Start and End move. Existing rules without a choice use **Nearest**, which can give several peaks. |
| GetDistanceToRegionBoundary | Orange shows the merged outline. The line ends at the closest edge. Cyan and white trace equal distances. |
| IsInsideRegion | The outline separates inside and outside, including holes. This Boolean function is available only for conditions. |
| GetSlope and GetTerrainHeight | The lines trace threshold values in degrees and metres on saved heights. |
| GetLandscapeTextureWeight | Percentages refer to the chosen generated surface before stamps and manual paint. |
| GetDistanceToParent | A line joins a sampled child to its immediate parent. Circles around the parent show the chosen distances. |
| GetDistanceToObject | The orange circle is the search radius. The line points to an accepted instance of the source rule within that radius. |
| GetNoiseValue | The bar shows the world-space scale. Thresholds refer to the noise percentage. |

An approximate reading uses the display grid. Pin the point to inspect the evaluated term. If you remove a fixed corner, choose a replacement before publishing.

#### Generate objects in a region

1. Open a cell in 3D, select its region and choose **Objects → Enable Objects**. **Add Parent** finds a published model by name or path. Alternatively, drag a Static or Vegetation record from the Object Window onto empty space in **Generated Objects**.
2. Set **Radius** in metres and **Density** as a percentage of placement attempts. Increase Radius for fewer, more widely spaced objects. Use **On surface** to limit placement to a generated Texture Set. **Any surface** works without landscape rules. The filter uses the generated weights before manual painting.
3. Select a row and click **Add Child**, or drop another asset onto it. **Parent radius** limits how far a child can grow from an accepted parent. The generator processes a branch before the next parent. **Up** and **Down** move the branch. Sorting a column only changes the display. **Replace…** keeps the settings and children.
4. To change the ground beneath each object, open **Ground Texture**, pick a **Texture Set** and adjust **Paint radius**. Inspect the 3D draft with the region overlay off. The preview count covers the world, including unloaded placements. The **Seed** is shared with Landscape Textures. **Ctrl+Z** and **Ctrl+Y** in Regions undo and redo rule edits.
5. For a permanent surface finish, open **Directional Material** on the object rule. Pick or drop a PBR **Texture Set** and choose **Snow**, **Ice**, **Sand**, **Moss** or **Ash**. The Texture Set supplies the appearance. The profile controls the direction and spread. **Coverage** starts at 75%. **Variation** adds or subtracts up to 20 percentage points by default. Set it to zero for a uniform setting. Choose **None** to clear the finish. Inspect the result with a Dynamic Sky in the level. Custom shader surfaces keep their own shader.
6. Use **Save Regions** to publish. To remove the generated objects for this region while keeping its rules, clear **Enable Objects** and save again. **Remove** deletes the selected rule and its children. Manual props and painted foliage remain separate.

In **Ground Texture**, **Radius Variation** changes the size of each patch and **Offset Variation** shifts its centre by a percentage of its radius. **Opacity** limits coverage. **Falloff** sets how much of the radius fades out, from a hard edge at 0% to a fade from the centre at 100%. Raise **Edge Noise** to break up circles, then increase **Noise Scale** for broader shapes. These controls leave the placements unchanged. **Patch diameter** shows the range before edge noise. A 64 m radius means a 128 m disk. Inspect a single tree first. Nearby trees can cover the entire area and hide the edges. **Noise Scale** only affects a nonzero **Edge Noise**.

For root objects **Clustering** groups candidates into patches in world space. Raising it leaves larger clearings even at 100% density. This can reduce the total count because the minimum spacing still applies. Child objects cluster around their own parent. Enable **Weather Effects** in the 3D preview to see generated vegetation respond to wind.

A region accepts 32 object rules. Use [Props](#props-and-history) to adjust individual placements or [Paint](#retouch-a-generated-surface) to change the ground beneath them. See the [Italian palm and grass exercise](docs/region_generation_it.md#oggetti-regionali).

## Terrain cells and materials

In **Cell View**, select a row to inspect **Base**, **Generated**, **Painted** and **Palette only**. A **Palette only** entry has no composed weight in that cell. Older levels may also show **Automatic** entries from legacy profiles. Double-click an editable material, or select a terrain reference in a material’s **Used By** tab and choose **Open Cell**. The draft affects every visible use of that target on the same Terrain. Closing the form restores the saved assignment. **Save** in the form updates the shared material asset. Edit generated rules in **World → Regions → Landscape Textures**. Embedded materials are read-only here.

### Landscape editing

Open a cell and press **H** or choose **View → Landscape Edit Settings**. The left button applies the active tool and starts in Sculpt. Right-drag navigates in both modes. Press **H** again or close the settings to resume selecting props. **Esc** cancels a stroke.

| Control | Effect |
| --- | --- |
| Left-drag | Apply Raise, Lower, Smooth, Flatten, Ramp, Erosion, Hydro Erosion, Noise, Visibility, Ridge, Erase or Edit Mask. Shift reverses Raise and Lower. Drag a Ramp between endpoints or draw a Ridge path and release to apply. |
| **Texture** list | Choose a material or **Restore**. **None (paint disabled)** disables painting. |
| Tap **Tab** | Switch the left button between Sculpt and Paint. Paint includes Smooth, Flatten, Noise, Visibility and Edit Mask. |
| **Ctrl + right-click** with the region overlay off | Sample the dominant surface, including a generated Texture Set, and switch to Paint. |
| Hold **Tab** and left-drag | Temporarily use the other mode. Releasing Tab first ends the stroke. Releasing the mouse first lets you make another temporary stroke. |
| Hold **V** | Point to Sculpt on the outside, Paint in the middle or a material on the inside. Scroll for more materials. Release V to choose. Release at the center or press Esc to cancel. |
| Ctrl + Shift + left-drag | Move right to enlarge the brush or left to shrink it. |
| Shift + wheel / Ctrl + wheel | Change radius / strength, including during a stroke. **[** and **]** adjust radius, Ctrl with the brackets changes strength and Ctrl + Shift with the brackets changes falloff. |
| Ctrl + Alt + right-drag | Adjust radius horizontally or falloff vertically. **Show Edit Radius** toggles the outline. |
| **Edit Mask** | Paint a temporary mask, Shift to subtract. **Protect painted area** applies edits outside the selection. **Clear Selection** removes the mask. |
| **Visibility** | Cut terrain holes. Shift restores the surface. |
| **Edit Radius (m)** | The slider gives small brushes more room on a logarithmic scale from 0.10 to 128 m. Type a value for 0.01 m precision. |
| **Strength** | In Paint, each stroke adds at most this much coverage at the center with the default gamma of 1.0. Overlap within a stroke keeps the strongest contribution. Release and press again to build up paint. Shift switches to erasing. |
| **Strength gamma** | Values above 1 soften light strokes. Values below 1 increase their effect. The default 1.0 is linear. Target weight mode moves toward a specific weight. Material blending and edit layer alpha determine the final appearance. |
| **Max Opacity** | Cap weight added by Paint while preserving stronger existing coverage. Erasing and Restore ignore the cap. |

In the **3D Render Window**, press **B** or choose **View → Cell Borders** to show dashed yellow borders and X/Z labels for cells in view. The labels use the same grid indices as **Cell View → Go To**. At a distance, fewer labels appear to avoid overlaps. If the center of the cell under your pointer is off screen, read **Cell X, Z** at the bottom right. The lines follow the ground as you sculpt. Press **B** again to hide both. The Kit remembers the choice locally and starts with borders off. Toggling them leaves the world and undo history unchanged.

**View → Brush Overlay** remembers your display preference. **Compact** starts with a tool icon, name and strength percentage beside the cursor. Paint adds a texture preview. The current edit layer appears at the top left. **Full** adds the radius, strength bar and material name. **Minimal** shows changes briefly. **Off** hides the labels. **Show Edit Radius** controls the outline independently.

When adjusting radius, strength or falloff, watch the temporary value and bar beside the cursor. Shift shows the actual operation, including Lower and Erase. Navigation and the V menu hide the overlay.

#### Retouch a generated surface

1. For a world generated before footprint restoration was available, use **Save Regions** once to record the surface beneath each patch. Turn off the region overlay with **R** if visible.
2. Press **H** to enable landscape editing. Tap **Tab** for Paint or **Ctrl + right-click** a patch of gravel beneath a tree. Sampling also selects Paint.
3. **Shift + left-drag** reduces that material locally. On a gravel footprint this reveals the original surface. Left-drag extends the sampled material, adding it to the palette on first use if needed.
4. Choose the **Texture** row marked **base** to cover the generated surface with the base material. Brush with **Restore · original surface** to clear local paint and reductions, revealing the current generated result. Use **Save Terrain** to keep your corrections.

### Materials and edit layers

Open **View → Terrain Materials and Edit Layers** or click **Materials and Edit Layers** in Landscape Edit Settings. Changes apply to the selected terrain partition. Use **Ctrl+Z** and **Ctrl+Y** to step through changes alongside strokes and props. **Save Terrain** publishes the result. **Discard** restores the published terrain.

- In **Materials**, compare **Assigned** and **Candidate**. **Use for Paint** opens Landscape Edit Settings with the selected target and paint brush. A locked or hidden layer keeps the swatches inspectable. **Show Active Layer** jumps to its settings. Add a target, replace its material while keeping the painted weights, or move it in the list. Removing a target clears its coverage. The base stays in the palette. Set hardness, blend method and group for the selected target.
- In **Edit Layers**, select or create a layer. Rename, reorder, lock, hide or delete it. Height and paint have independent contribution sliders. Choose a paint target for subtractive blending. **Collapse All** combines compatible visible, unlocked additive layers and rejects changes that would alter coverage.
- Select a circle, stamp, repeating pattern or whole cells in the tool settings. Image masks support channel selection and rotation. Paint can restrict coverage by cell, layer count or an allow list. Removing a layer from the allow list also removes its coverage in the affected cells.

### Props and history

Turn off landscape editing and region painting. Drag a **Static**, **Flora**, **Grass** or **Tree** record from **Object Window → World Objects** onto visible terrain. The temporary model follows the pointer without a table row covering the view. Opaque models preview at 82% opacity. More transparent materials keep their existing transparency. Release over the surface to place it or cancel the drag to leave the world unchanged. Placement restores the model’s original materials and leaves the new reference selected.

To place the same asset repeatedly, enable **View → Props → Repeat placement** before you drag or click **Place**. **Esc** ends placement. Enable **Align to slope** to follow the surface normal. **Ctrl+click** adds or removes a reference from the selection. Transform a group around the last selected reference. **Ctrl+D** duplicates the selection in place and switches to Move. **F** drops each selected prop onto the terrain at its own X/Z position. **Shift+F** frames the selection. Use **File → Save Objects** to publish your changes.

For placement through the panel, choose **View → Props**. Search **Base Object** for a published model or plant, click **Place**, then click the terrain. **Esc** cancels placement. Select an instance to set its position, rotation and uniform scale, then click **Apply Transform**. Use **Move to Ground** to pick another point. **Delete** removes the instance. **Save Objects** publishes placements and transforms for that world.

To edit directly, click an unlocked prop or generated object in the 3D view. Press **2**, **3** or **4** or use the transform buttons in Props. Drag with the left button and release to commit one edit. Use **Esc** to cancel. Right-drag returns to navigation. The readout shows the change during the drag.

For snapping, press **Ctrl** after starting the drag. Holding **Ctrl** before the initial click changes the selection.

| Mode | Drag | Ctrl snap |
| --- | --- | --- |
| **2 Move** | Colored arrows follow world axes. Squares constrain movement to a plane. The center follows XZ or the screen plane when looking nearly horizontally. | 0.5 m |
| **3 Rotate** | Drag a colored ring around the corresponding world axis. | 15° |
| **4 Scale** | Drag a handle outward, or drag the center right or up to grow the prop uniformly. | 0.1 units of scale |

Double-click a row or press **Shift+F** to frame the selection. **1** cycles visible, ghosted and hidden. **Hide** hides immediately, **Isolate** hides other props and **Alt+1** shows all. **Lock** prevents viewport picking. Use the list to select locked props or reveal hidden ones. Visibility and picking settings last for the preview session.

**Edit → Undo** (Ctrl+Z) and **Redo** (Ctrl+Y) follow the combined order of terrain strokes, object edits, visibility and locks. **Discard** in Landscape Edit Settings restores the last published terrain and clears terrain history while keeping object changes and their history.

#### Brush objects and revert regional edits

Open **View → Props**. Select a brush and left-drag on the terrain. Use **Ctrl + wheel** between strokes to adjust the radius and **Esc** to stop.

- **Add** places manual copies of the selected **Base Object**, up to 256 per stroke.
- **Thin / Exclude** removes a fraction of generated objects across all models. At 100% density it removes all eligible instances under the brush. Manual objects stay in place.
- **Restore** brings back excluded objects, keeping previous transforms. Hold **Shift** to swap Thin / Exclude and Restore for one stroke.

To undo all local changes to one generated instance, find it by name or X/Z in **Region edits** and click **Revert**. Use **Save Objects** to publish. Edits follow the original model and placement within its partition. Changing the seed or replacing a model can remove the match. Moving or deleting an object leaves its ground texture in place. [Retouch it separately](#retouch-a-generated-surface) and use **Save Terrain**.

### Saving terrain

Choose **File → Save Terrain** to bake just terrain edits and keep the history open. Finish any live material preview first, or use **Ctrl+S** to save the edited assets together. **Terrain up to date** confirms success. Closing during a bake waits for confirmation. A failed save shows the reason and keeps the draft open.

A stroke can cross cell and partition edges. The Kit groups the changes for undo and saves the touched partitions together. Before selecting a cell in a different partition, finish the stroke and save or discard terrain changes. Changing partitions resets terrain history. The map refreshes after saving. The **Creation Kit Sync** plugin refreshes clean scenes in an open Godot editor. If Godot has local edits, the plugin warns and preserves them. Review those edits before reloading. To read changes made in Godot, resolve any Kit drafts, refresh **Cell View** and use **File → Reload** in the render window. See [terrain storage and verification](docs/architecture.md#terrain-sessions).

## Project checks

**File → Validate Loaded Data** runs all checks. **File → Project Checks** runs naming and location, missing dependencies, or catalogue integrity individually. **View → Warnings** lists session errors from game launches and previews alongside the latest report. Open it even before running validation. **Copy Report** includes diagnostic text and script locations. Session errors remain until the project changes or the Kit closes. Results include the affected path and the problem Godot found. Checks are read-only and use the same project and resource catalogue as the Kit. Inspect the error and warning counts even when the check completes successfully.

Naming checks apply the [project conventions](../docs/naming_conventions.md). Dependency checks follow Godot resource paths and UIDs, import sidecars, glTF files, and vegetation import links. Catalogue checks load every listed record through Godot. Demo support assets and the ignored source archive stay outside the authoring catalogue.

## World and audio records

### Environment

Choose **World → Environments** or **Object Window → World Data → Environment**. Choose **New Environment** for a new profile or **Create from World** in the form to capture the saved settings of an existing world. **Save** publishes the shared record. **Assign to World** changes the selected world's reference. Resolve any pending terrain and object edits before assignment. Use **Make Unique** to work on a separate copy. New Worldspace can also select, create or edit an Environment. [Dynamic Sky controls and ownership](docs/environments.md)

### Weather and climate

Use **Ctrl+F** in Weather to find a parameter, jump to its tab and expand its section without enabling it. **World Data → Weather** edits native `DynamicSkyWeather` resources. Configure clouds, fog, precipitation, wind, lightning, color and thunder in the relevant tabs. Use **Inherit** to remove a color or sound override. **Live Preview** shows the draft in **Demo Valley** or in an authored gameplay cell selected under **Location**, including while the color picker is open. Use the time slider to inspect the separate sky tints. It shows when twilight contributes and when the tint reaches full strength on the scene's current date. **Valley Night Fill** keeps the Demo Valley easy to inspect at night. Gameplay cells use their own authored exposure and lighting. A running development editor or playtest that uses the same preset also receives the draft. **Close** discards the unsaved draft and restores the last saved weather, **Save** commits it and keeps the editor open, and **Reset Defaults** loads the initial values into the draft.

**World Data → Climate** edits the weather schedule, blend time, seasonal tables and optional **Monthly Forecast**. Each month has absolute Celsius ranges at 02:00, 06:00, 14:00 and 20:00, plus relative weights for cooler, typical and warmer days. Weather rows give the relative chances for the daily forecast. With the same climate seed and civil date the game selects the same day. Empty monthly weather tables use seasonal scheduling. Legacy climates keep their existing behavior until monthly forecasting is enabled.

### Audio

**Audio → Sound Clip** auditions an imported WAV, OGG or MP3. Its Source column identifies known Ultra Dynamic Sky imports. Right-click the corresponding table for **Import Sound Clips**, **Import Images** or **Import Textures**. You can also drop local files onto the table. The Kit reuses files already in the appropriate [project folder](../docs/naming_conventions.md#creation-kit-folders), copies outside files into the import folder and starts an engine import when cached output is missing or stale.

**Audio → Sound Sets** creates reusable `AudioStreamRandomizer` resources with clip weights, sequence mode, pitch and volume variation. Double-click a result to audition it in the picker. **Use** assigns the result and **Clear** restores inheritance in a Weather sound slot. Weather uses one recording per role. The **Shelter** controls preview and tune the filter and attenuation applied to that recording under cover. **Audio Layers** adds wind-driven or weather-driven loops and one-shots. Open a layer from **Audio → Weather Sound Layers** and select **Simulate** to listen to its draft with adjustable wind, rain, snow, dust and shelter. The response meter measures activation against the layer thresholds. A one-shot plays after its scheduled wait. Use **Play** in **Choose Audio Resource** to hear the recording immediately.

Use **Sound Descriptor** for a clip or Sound Set with playback, routing and distance settings. Configure **Reverb Parameters** for a reusable room response and **Acoustic Space** for local ambience and reverb. Place its acoustic volume in Godot. **Music Type** selects between weighted descriptors. See [audio records](docs/architecture.md#audio-records) for the corresponding resources.

### Objects and generators

Double-click **World Objects → Flora, Grass, Tree, or Static** to open the object form with the model rendered on the right. Opening another object while the form is open reuses its native Godot process. Use **Reload Model** to read an edited source scene again in that same viewport. **World Objects → Static** lists meshes and scenes published under the configured model root. Its sidebar displays model and collision information and provides collision visualization and editing for supported native scenes. It shares the time, sun, weather and wind preview controls with **Tools → Mountain Generator**. New mountains start with an external bedrock material free of the stock snow projection. In **Material Editor → Layer Preview**, leave **Simulate** off to set Rain, Snow and Dust directly, even under Clear skies. Use **Isolate Selected Group** to inspect overlapping layers. Enable **Simulate** to drive active channels from live deposits. Turning it off restores the slider values. These controls never change Activation or the saved recipe. Material and model previews use the native accumulation simulation with shorter timings on an editor-only copy. The [3D Render Window](#preview-the-worlds-weather) uses these timings in **Fast** mode. At full intensity, deposits build in 1.5 seconds. Switch from Sandstorm to Clear to remove full dust coverage in two seconds even without wind, or choose Rain to wash it away. Full wetness dries in two seconds. Snow still needs thawing conditions. Game timings are unchanged. Editing a mask on the same model carries the current deposits forward. Preview accumulation is local to the preview session and is never baked into the recipe. For rain, add **Wet Surface** in the Material Editor and keep **Wetness** as its activation. The mask and opacity control the wet finish. For a whole shrub set Wet Surface to Entire Mesh and Auto. To wet only leaves select the visible Foliage slot under Selected Surfaces. Wetness estimates roughness from linear leaf albedo, keeping bright veins more matte. Export Maps writes this estimate into ORM green at full activation and preserves the original normal, occlusion and metalness. Snow and dust retain directional edge weighting. Save Material again to refresh older baked masks. Meshes without an active Wetness layer and landscape paint keep their dry finish. Use Godot for foliage brushes and cave and river geometry. Use Terrain Materials and Edit Layers for the terrain palette.

In **Tools → Mountain Generator**, choose a shape, then open **Material Layers** and select **Summit Snow → Add Group** for a permanent snow line. Adjust height, slope and noise or brush corrections on the model. Choose **Snow Patina** for a permanent dusting on steep faces and deeper snow on ledges. The **Patina** slider sets a geometric minimum before height, grain, texture masks and paint. It fades beneath overhangs. Add **Fresh Snow** or **Desert Dust** for weather-driven cover. Use Baked Masks or Runtime for dynamic layers. New Moss layers start below snow. Permanent layers follow the visible stack order. Weather-driven layers settle over the completed surface, retaining their order relative to one another. The Rain, Snow and Dust sliders scale the corresponding live surface amounts for preview. At 100% a dry surface stays dry. The sliders do not save a weather state. Changing the shape after painting prompts you to keep or reset strokes.

### Material groups and recipes

1. Right-click a model in the Object Window and choose **Edit Material**. From the model inspector use **Material Slots** and **Open Material**. Both routes open the same workspace. Select **Base Material** below the layer list for the shared PBR properties. See [map generation, recipes and batch actions](docs/material-editor.md).
2. Choose **Apply Recipe → Alpine Rock** for moss, a permanent snow patina, wetness, dust and fresh snow. Applying a recipe replaces the shared mesh draft. Use **Apply To → Entire Mesh** for all supported visible surfaces, or **Selected Surfaces** to check individual targets for each group. Recipes preserve target IDs. If a target is missing on another model, choose its replacement before saving. Older per-surface layers start restricted to their original slots. **Undo** restores the previous draft. Choose **Add Group** to build your own stack of up to eight materials and activations.
3. Pick a group and edit **Initial Mask**. **Projection → Auto** checks surface names, shader and material type. On Shrub Compact it selects Geometric for Wood and stems and Foliage for leaves. Choose a specific projection to override the result. **Surface** selects which slot you paint or inspect. Changing it keeps the draft and undo history. New strokes are local to that slot. The **Base Material** row follows the selected surface. Use **Surface** there to switch between linked materials such as Wood and stems and Foliage. Save, discard or cancel if the current base has edits. Switching does not change **Apply To**. Use **Save Material** to save base edits and rebuild affected layers on this model. Use **+** beside **Mask** to add more operations. Each operation has its own rules, paint, strength and blend. Add and Subtract clamp the result to the 0–1 range. Multiply, Minimum, Maximum and Replace blend towards the chosen result. Operations run in list order before group opacity and weather activation. An extra operation uses no additional shader slot. A group with multiple operations uses its baked combined mask even in Runtime Procedural mode.
4. Choose **Layer Preview → View → Mask** to inspect the combined mask. Use **Lit** and select a weather preset to check the surface. Within each phase the bottom group is applied first and the top group last. Weather groups run after permanent groups regardless of list position. While brushing a multi-operation group, the active operation is shown until release.
5. The disk icon **Save Recipe** stores reusable JSON in `res://data/creation_kit/material_recipes/` by default. Include strokes only for compatible local coordinates. The folder icon also opens recipes saved elsewhere and previous version 1 presets.
6. **Save Material** saves the edited shared base first, then saves the shared recipe on the model and publishes a separate material for each targeted surface in `res://materials/generated/mesh_layers/` and one grayscale PNG per assigned group in `res://textures/generated/mesh_layers/`. Saving an older embedded stack here converts it. Choose a targeted surface, select a saved group and click **Open mask** for its texture. **Export Maps** exports the focused surface only. Reopening the generated material from the Object Window returns to its model and surface. Subsequent saves replace the same numbered outputs. Copy files before editing them externally. PNGs use generated UV2, while **Mask Texture** samples the model’s original UVs. The shader uses packed copies built from the recipe, so editing output PNGs externally does not change it.

### Paint Mask

Select a mask operation in **Material Editor** or the generator’s **Material Layers** tab. The **Paint Mask** toolbar sits above the 3D view in both the asset inspector and Mountain Generator. The first four icons select **Navigate**, **Paint**, **Erase** and **Smooth**. Choose a tool and drag with the left button. Hover over an icon for its name and shortcuts. Hold **Shift** to temporarily swap Paint and Erase. Use the wheel with **Shift** for radius, **Ctrl** for strength or **Ctrl + Shift** for falloff. The bracket keys also adjust radius, with Ctrl for strength or Ctrl + Shift for falloff. A completed drag is one undo step. Fill, Clear and Invert affect the selected mask operation. Reset Paint returns it to its procedural mask.

Click the brush thumbnail beside Smooth to choose Round, Sponge, Powder, Bristles or Lichen. The adjacent folder icon (**Import Alpha…**) accepts a PNG up to 2048 × 2048. For opaque masks white paints and black skips. For transparent PNGs opacity controls strength. Share the corresponding files under `CreationKit/brushes/` with the project so other authors can replay the strokes. The game uses the baked maps. Painting uses a 256-pixel preview atlas. Publication replays strokes at the chosen resolution.

Enter a name and choose **Scene** for a procedural formation with optional collision or **Mesh** for geometry alone. **Save Asset** publishes into the model root under `environment/mountains/`, adds a suffix for a duplicate name and selects the result in **World Objects → Static**. Reopen that model to edit layers. The underlying Material shows bedrock alone. **Export Maps** writes the UV2 masks and compatible PBR maps at full activation into `res://textures/generated/mesh_layers/` independently of Save Asset.

**Show Collision** draws the saved physics shapes in the object viewport. Generate a box, convex hull or triangle-mesh collision, or remove a generated collision. Existing native authored shapes can be disabled and restored. A saved change applies to each scene instance of the model. Imported content inherits collision from its source.

After a successful save, [Creation Kit Sync](docs/architecture.md#editor-refresh) refreshes clean Godot editor tabs and imported assets. If a local edit conflicts, review the warning and resolve that edit. Pending refreshes resume automatically. Reload the level to see updated placements in an already running game.

The app validates and saves native Godot resources through an asynchronous bridge. The save operation compares the revision on disk and stages the resource before replacing the old version. Use **View → Refresh** after authoring records directly in Godot. See the [architecture](docs/architecture.md), the [environment reference](docs/environment-reference.md) and the [authoring rules](AGENTS.md).

## Art

**Art → Texture Lab** supports independent conversations in tabs. **Ctrl+T** opens a conversation and **Ctrl+W** closes one. **Save** and **Ctrl+Shift+S** export the selected image on the active tab. **Ctrl+S** saves project edits. Fit shows the image in the canvas. Repeat fills the canvas and marks the original tile with a red outline. The weekly indicator uses the signed-in Codex allowance when available. **Tools → Clean Up Temporary Images** reviews eligible results across sessions before confirmation. [Sessions, image safety and storage](docs/texture-lab.md)

**Object Window imports** accept drops and the matching import command. Importing the same named source with identical bytes reuses the existing resource. A different file with a conflicting name gets a distinct filename. Imported records appear in the selected category after verification. A conflicting search or edited-only filter clears if needed to show the first result. Texture Lab saves inside `textures/` also use this path.

### Inspect textures and materials

Under **Object Window → Miscellaneous**, the **Image**, **Texture**, **Texture Set** and **Material** lists load previews as rows come into view. Click a thumbnail to open the image, the material’s albedo or its base color. Scroll to zoom, drag to pan and double-click the canvas to fit. In 2D image views and Texture Lab, toggle **R**, **G**, **B** and **A** to inspect channels. **Ctrl+click** one channel to isolate it in grayscale. Repeat or use **Show all channels** to reset. For an ORM texture use R for occlusion, G for roughness and B for metallic. These controls affect only the preview and leave exported images and marker references intact. Double-click a name to open the record. Right-click a texture to create a Texture Set or attach the image to Texture Lab from its inspector.

In a Texture Set or Material, select a slot under **Texture Maps** and open the **Texture** tab. Changing **UV scale** updates repetition in the preview. For example, a scale of 2 on both visible axes shows two repeats in each direction inside the UV frame. **Fit** and **100%** change the view while preserving that scale. Enable **Seamless** to extend the pattern across the canvas and inspect seams. This switch leaves the saved material unchanged.

Use **3D Preview** to inspect the material on a sphere, plane, cube, rounded cube, cylinder or published model. **Used By** lists linked records and model scenes. Use **Lighting** to switch between **Weather System** and **Studio Lighting**, and **Shift + right drag** to rotate the light. The channel picker isolates Albedo, Normal, Roughness, Metallic or Ambient Occlusion. Drag a record from the Object Window onto a compatible reference field. **Close** discards unsaved edits.

## Build on Windows

The [CMake target](CMakeLists.txt) uses C++17 and Qt 6.5 or later with Widgets and Svg. The development workspace uses Qt 6.11.1, MinGW 13.1.0, CMake and Ninja. Start PowerShell in the tracked `DreadOrigin/CreationKit/` directory. Adjust the tool locations to match the installed Qt kit. The PowerShell variables below also work for the [verification commands](docs/verification.md).

### Set up this shell

```powershell
$ErrorActionPreference = 'Stop'
$kit = (Get-Location).Path
$project = (Resolve-Path -LiteralPath (Join-Path $kit '..')).Path
if (!(Test-Path -LiteralPath (Join-Path $project 'project.godot'))) {
    throw 'Start in the tracked DreadOrigin/CreationKit directory.'
}
$workspace = Split-Path -Parent $project
$engine = Join-Path $workspace 'DreadEngine.exe'
$qt = 'C:\Qt\6.11.1\mingw_64'
$compiler = 'C:\Qt\Tools\mingw1310_64\bin'
$env:PATH = "$qt\bin;$compiler;$env:PATH"
$kitBuild = Join-Path $kit 'build'
$kitBin = Join-Path $kit 'bin'
$kitExe = Join-Path $kitBin 'DreadCreationKit.exe'
$cache = Join-Path $kitBuild 'CMakeCache.txt'
```

### Configure and build

For an existing build, confirm that the cached source refers to this Kit and the runtime output points to its `bin` directory. The workstation cache may use the workspace-level `CreationKit` junction for both paths. Keep those paths intact. If you need to reconfigure, use the exact cached `CMAKE_HOME_DIRECTORY`. The branch below configures only a new build tree.

```powershell
if (Test-Path -LiteralPath $cache) {
    Select-String -LiteralPath $cache -Pattern '^CMAKE_(HOME_DIRECTORY|RUNTIME_OUTPUT_DIRECTORY|GENERATOR|CXX_COMPILER):'
} else {
    $configure = @(
        '-S', $kit, '-B', $kitBuild, '-G', 'Ninja',
        '-DCMAKE_BUILD_TYPE=Release', "-DCMAKE_PREFIX_PATH=$qt",
        "-DCMAKE_CXX_COMPILER=$compiler\g++.exe",
        "-DCMAKE_RUNTIME_OUTPUT_DIRECTORY=$kitBin"
    )
    cmake @configure
    if ($LASTEXITCODE -ne 0) { throw 'Kit configuration failed.' }
}
```

When ready to replace the executable, check whether this Kit is running. If it holds the output open, let the author save and close it before building. Keep the existing tree for incremental builds.

```powershell
cmake --build $kitBuild --target DreadCreationKit --parallel 4
if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $kitExe)) {
    throw 'Kit build failed or output is missing. Check the cache paths.'
}
Get-Item -LiteralPath $kitExe | Select-Object FullName, Length, LastWriteTime
```

### Deploy and launch

Deploy the matching runtime for a first build or when Qt dependencies change. Keep the build cache, executable and Qt runtime local.

```powershell
& "$qt\bin\windeployqt.exe" --release --no-translations --no-opengl-sw --no-system-d3d-compiler --no-system-dxc-compiler $kitExe
if ($LASTEXITCODE -ne 0) { throw 'Qt deployment failed.' }
```

[Startup](src/main.cpp) searches near the executable for a project and its bridge, preferring a project-local engine if present. To explicitly select a checkout, supply **all three** independent overrides. Use this command when you intend to open the desktop application.

```powershell
$bridge = Join-Path $kit 'bridge\content_bridge.gd'
& $kitExe --project $project --godot $engine --bridge $bridge
```

Use the [verification guide](docs/verification.md) to check the affected workflow with the installed engine. Record which windows, rendering paths and saved assets you actually exercised.
