# Creation Kit UI conventions

[Documentation map](README.md) · [Window ownership](architecture.md#desktop-windows) · [UI checks](verification.md#windows-and-visibility)

## Cell selection

[Cell View](../src/CellView.cpp) and [Cell Map](../src/CellMap.cpp) share global X/Z coordinates per world. Sorting, refreshing and switching worlds must preserve the selection and current cell while the window stays open. Scope selection keys to the map and list. Keep the inspector on one current cell and reserve 3D navigation for explicit actions. See the [interaction test](../tests/cell_selection.cpp).

## Forms and tables

Before implementing or reorganizing a window, inspect the matching form in the local Skyrim Creation Kit, including dialog resources where available. Use the [environment reference](environment-reference.md) or [audio comparison](skyrim-audio-audit.md) to separate observed behavior from proposals. Follow verified grouping, order and editing workflow for settings supported by Dread Origin. Place project-specific fields next to related controls.

- Use the project's [Qt appearance](../src/Appearance.cpp), compact desktop controls and Dread Origin icons. **Fusion Dark** is the default. **Edit → Preferences** previews **Windows Light** and [3D Region Overlay](../README.md#appearance) settings. **OK** persists both. **Cancel** and close revert the preview. Inherit palette roles so open windows can switch in place.
- Read and write source text as UTF-8 explicitly, including in PowerShell scripts. Avoid round trips through the Windows default code page. The Windows build runs [the text check](../tests/check_ui_text.ps1) on Qt, bridge, asset and default text sources. Fix encoding at the source and preserve legitimate accents and units.
- For action toolbars reuse the main toolbar and Object Window SVG catalogue in `Appearance::recordIcon`. Add missing glyphs there using its category colors, fills and stroke weight. Use native auto-raised controls with 16 × 16 icons, accessible names, English tooltips, a visible selected state and separators between related groups. Keep parameter sliders compact. Wrap them together on narrow views. Avoid stretched text buttons and full-width pickers. Verify real Qt captures at wide and narrow widths, including 150% scaling.
- Inherit the Kit application icon on every top-level window. Use category icons for actions, trees and toolbars. The Windows build uses [one ICO](../assets/dread_creation_kit.ico) for the executable, the Qt fallback and the standalone `bin/DreadCreationKit.ico`. Check the [native window icons](../tests/kit_icons.cpp) after branding changes.
- Open record editors and previews modelessly. Keep the main toolbar and Object Window usable. Individual object and generator forms keep a resizable properties sidebar on the left and a real viewport on the right. Reuse the native preview when changing a model, channel or lighting.
- Put common controls first. Group related secondary settings with the shared [section chevron](../src/AuthoringSection.h). Space toggles a focused section, Right expands it and Left collapses it. Collapsing a section preserves its values. Keep the primary action and cancel or close control reachable at the minimum size. Scroll long forms vertically and test at multiple Windows display scales.
- Object Window groups include **Audio**, **Miscellaneous**, **World Data** and **World Objects**. Expose categories once their operations work. Preserve the text filter, **Show Edited Forms Only**, adjustable category divider and useful metadata. Keep internal paths out of primary columns. Use searchable, keyboard-accessible pickers for large libraries and typed references for drops.
- Use [RecordTableModel](../src/RecordTableModel.cpp) with the Object Window’s `QTableView`. Resolve actions by record identity. Delegate thumbnail work to [MaterialThumbnails](../src/MaterialThumbnails.cpp) for visible rows only. A single thumbnail click inspects the image. A double-click on the name edits the record. Keep the typed copy payload on a drag and leave the placement preview unobstructed.
- Sort by the appropriate data type, provide resizable headers and retain selection by stable identity. Display order must preserve which item a command edits and the authored order of rules, audio entries and layers. [MainWindow](../src/MainWindow.cpp) handles category state. [RegionTextureEditor](../src/RegionTextureEditor.cpp) separates sorting from **Up / Down**. Double-clicking a name or using **Open** edits a shared resource. The context menu replaces the selected rule’s reference by path. Keep rule identity and parameters across sorts and saves.
- Every editable field needs a concise English tooltip explaining behavior, units and the meaning of its default, empty or inherited state. Keep that explanation accessible when the field is disabled by another choice.

2D image inspectors use `ImagePreview`. A dedicated `TextureCanvas` host such as Texture Lab must also mount `createChannelBar`. Keep channel selection local to the preview and preserve original pixels for export and markup.

## Visual review

1. Before editing, identify the closest existing workflow. Compare the [main toolbar and Object Window](../src/MainWindow.cpp) for styling, and the matching authoring tool for hotkeys and behavior. List the shared widgets and SVG keys you will use.
2. Keep the viewport primary. Group frequent actions beside the surface they affect. Use native icon buttons for commands, visible active state for modes, and compact slider plus exact entry for tuning. Use the existing [Appearance catalogue](../src/Appearance.cpp). Add missing SVGs to its glyph table. Avoid private icon palettes, local button skins and stretched action rows.
3. Inspect real Qt captures next to the reference at minimum and wide widths and at 100% and 150% scaling. Check empty, active and disabled states, clipping, focus, spacing, text legibility and viewport area. Try the short path through the controls including cancel or undo. Follow workspace permission rules for manual desktop interaction.
4. Address mismatches before handoff. Report the actual reference, interactions checked and evidence gaps. A build verifies compilation. A layout test verifies geometry. A visual comparison verifies styling. Keep these results distinct.

For Paint Mask, [the toolbar regression](../tests/material_stack_pane.cpp) checks shared icon identity, tool selection and responsive sizing. Set `DREAD_CAPTURE_PAINT` to an absolute output filename prefix for visual inspection.

## Numeric input and preview state

- Use horizontal sliders as the primary control for every numeric parameter artists tune repeatedly, across all tools, editors and previews. Never ship a spinbox alone for tuning. Keep a compact arrow-free field for exact entry, synchronize both directions and update the preview during dragging. Reserve plain entry for exact data such as IDs. Use a practical range around common values even for unbounded shader inputs. Test mouse dragging, typing, reset and undo. Continue audition through parameter changes and effect bypass.
- Match steps and precision to runtime behavior. Show temperatures to at most one decimal place, counts and calendar fields as integers, and useful precision for weights, distances and effects. Display a decimal point even on a localized Windows install. Normalize a single typed decimal comma. Hide trailing zeros and preserve unedited stored values.
- Use the shared **Preview Weather** toolbar for weather and time. A Weather form can preview its draft. Keep preview state separate from saved game state and record identity. **Save** commits the draft, advances the revision and keeps the editor open. **Reset Defaults** restores the baseline without changing identity. **Close** is separate.
- Keep the 3D terrain surface clear. Its host supplies **File**, **Edit**, **View** and a single status line. Open **Landscape Edit Settings**, **Terrain Materials and Edit Layers**, **Props** and **Preview Environment** as movable, resizable tools. **H** toggles landscape editing and its settings together. Closing settings restores prop selection and preserves completed strokes.
- Use [the existing viewport shortcuts](../README.md#landscape-editing). Right-drag navigates. A tap of **Tab** toggles Sculpt and Paint, holding it during a left drag uses the other mode, and **V** opens the radial chooser. With **R** showing region colors, **Ctrl+right-click** picks an area for editing. **F** selects a transition while painting that boundary.

## Region map and brush controls

Keep [map brush controls](../README.md#paint-a-region-on-the-map-or-in-3d) consistent with the viewport. An area can contain several contours. Keep its name, selection and position in the area selector stable when painting islands, cutting holes or joining patches. Update the total vertex count. Both brushes affect only that area. **Add Area**, **Merge Areas** and **Remove Area** manage whole entries. An empty entry must stay selectable so the author can paint it again.

For **Merge Areas**, include the selected area automatically. Offer checkboxes for the other nonempty areas in the region. Preselect the sole candidate when there are two filled areas. Keep **Select All**, **Merge Areas** and **Cancel** available in the dialog.

With the brush off, a click selects the shape for **Edit Boundary**. Offer the adjacent arrow menu only for multi-contour areas. Mark the current contour and show the vertex count for each option. Choosing a contour starts vertex editing. The toolbar switches to vertex actions until the edit ends. Keep the active undo and redo shortcuts unambiguous. Give each icon an accessible name and a tooltip. See [area grouping and boundary edits](architecture.md#area-grouping-and-boundary-edits) for selection and history semantics.

## Embedded 3D views

Use [PreviewViewport](../src/PreviewViewport.h) as the common Qt host for interactive Godot surfaces. It centralizes Windows bounds, popup stacking and presentation. Controllers own session-specific actions and readiness. The [worker table](architecture.md#interactive-preview-sessions) identifies the protocols. The 2D relief maps are Qt widgets and thumbnail jobs can run headlessly.

1. Launch the worker with the host's native handle through `--wid`. Keep startup hidden and check the returned HWND against the worker PID. Detach when the process exits or a session changes. Keep the host alive until the worker has released its surface.
2. Keep the popup aligned with the host client rectangle in physical pixels. It belongs directly above its owner and below overlapping tools or menus. Changes in stacking alone must preserve the frame size and avoid focus activation.
3. Derive visibility through `canPresent()` and `syncNativeWindow()`. Releasing input during a focus change is independent of pausing rendering. A null foreground HWND, another application or a click into Godot must leave the visible portion painted. Suspend for genuinely hidden tabs, collapsed panels, minimized windows or explicitly disabled sessions. Send the resulting state over the appropriate worker protocol.
4. Keep camera controls in [preview_camera_navigation.gd](../bridge/preview_camera_navigation.gd). Middle-drag orbits a pivot. Right-drag looks around from the current eye. **Reset View** recovers framing. The material preview's **Plane** needs both faces for an orbit through the back without changing the saved material's culling.

For **Texture** use [ImagePreview](../src/ImagePreview.cpp) in material-map mode. Apply the draft UV transform to its frame and let **Seamless** extend the pattern for inspection. Keep this view state independent of the saved UV parameters and the separate Texture Lab generation option.

When a view goes dark, first compare host and popup geometry, owner, visibility and the worker's render state. If the surface is visible, check actual camera positions and captured frames. A model outside the frustum or a back face can expose the sky even while Godot renders normally. Run the [Win32 test and host matrix](verification.md#windows-and-visibility) and check a rendered frame before and after the operation.
