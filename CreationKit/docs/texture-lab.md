# Texture Lab

[Documentation index](README.md) · [Authoring guide](../README.md#art) · [Architecture](architecture.md#art-authoring) · [Verification](verification.md#windows-and-visibility)

Use **Art → Texture Lab** to generate or revise an image. If the PNG already exists in **Miscellaneous → Texture**, go straight to [Create a Texture Set](#create-a-texture-set). The [Italian terrain walkthrough](region_generation_it.md) uses the eight existing landscape images.

## Generate and inspect

1. Open **Art → Texture Lab**. The first tab starts with an empty conversation. Use **+**, **Ctrl+T** or **File → New Conversation Tab** to open another. Each tab keeps its own Codex thread, prompt, references, generated images, marks, zoom and settings. You can run requests concurrently.
2. In the active tab, describe one material, including the scale of its features, surface condition and color variation. For terrain, leave **Seamless** on in the conversation toolbar. It asks for matching opposite edges.
3. Choose **Attach…** for PNG, JPEG or WebP references. You can also right-click an Image or Texture in the Object Window and choose **Use As Reference**. If the active tab is generating, that command opens another tab. Check **Queued References** before sending. Select a reference and use **Remove** to exclude it from the next message.
4. Choose **Send** or press **Ctrl+Enter**. The progress bar and tab icon indicate activity. The conversation keeps your instructions, useful replies and errors. **Cancel** stops only that tab's request. Switch tabs while waiting. A completed image appears in its own tab without changing your selection in another tab.
5. The image controls sit above the canvas. Drag to pan, use the wheel to zoom around the pointer and click **Fit** or double-click the preview to recenter. **Repeat** fills the entire canvas at any zoom. The red rectangle identifies the original tile. Inspect all four seams and recurring patterns even when you requested seamless generation.
6. Close an individual tab with its **×** or **Ctrl+W**. Closing a running tab asks for confirmation. Closing the last tab opens an empty conversation. **File → Close Texture Lab**, **Esc** and the window close button ask for confirmation before cancelling running jobs across all tabs.

## Revise an image

- Select an earlier result from the image list in its tab. Changing the image clears the current marks.
- **Use Clean** queues the generated image as a reference without annotations.
- Enable **Marker** to draw instructions. Hold **Space** and drag to pan. With **Repeat** on, drawing on any copy updates the original tile's annotations and strokes wrap across edges.
- **Undo** removes one mark. **Clear Marks** removes all marks. Choose **Use Marked** to queue a snapshot of the current annotations. Describe the desired change and send. The red tile guide stays out of that snapshot.

## Weekly limit and temporary images

The weekly indicator in the menu bar reads the remaining Codex usage for the signed-in account. Click it to refresh. Hover for the local reset time when reported. The Kit also checks on opening the lab and when a request finishes. **Weekly unavailable** means the CLI did not return a seven-day usage window. Refreshing this counter does not start a generation.

Generated PNGs stay under `$CODEX_HOME/generated_images/<thread-id>/`, normally `%USERPROFILE%\.codex\generated_images` on Windows. The image list in each tab is temporary. **Save…** any results you want to keep in the project before closing the tab. Marked reference snapshots live in a separate temporary directory that is removed when the tab closes.

Use **Tools → Clean Up Temporary Images…** after requests finish. The scan covers previous Texture Lab sessions in the same Codex home, including recognized older outputs. Review the count, size and folder before confirming permanent removal. The Kit protects open tabs and references, checks PNG ownership and contents again, and skips changed, locked or unrecognized files. Cleanup leaves the project copies, other Codex conversations and session logs in place. Close the relevant tab before cleaning up an image still in its history.

## Save and import

Select the generated result in the current tab. **Save…** on its toolbar or **Ctrl+S** writes the original pixels as a PNG, excluding annotations and preview guides. The action is available when generation has finished and a generated result is selected. The default destination is `res://textures/generated/`. Choose a [project texture name](../../docs/naming_conventions.md#creation-kit-folders) such as `basalt_ridge_A.png` for an albedo map.

Saving under `res://textures/`, including subdirectories, automatically imports the texture and selects it in the Object Window. Wait for the import to finish. Saving elsewhere in the project writes the PNG and refreshes the catalogue. To import a texture later, right-click in **Miscellaneous → Texture**, choose **Import Textures…** and select the PNG. The importer and drag-and-drop reuse matching sources. Files in `res://textures/` can be registered in place. External textures are staged under `res://textures/imported/`.

| Object Window category | Use |
| --- | --- |
| **Image** | Project reference pictures under `res://data/art/references/`. |
| **Texture** | Game texture maps under `res://textures/`. |
| **Texture Set** | A saved BaseMaterial3D resource with map slots and surface parameters. |
| **Material** | A shader-based material with its supported parameters. |

## Create a Texture Set

1. Open **View → Object Window** (**F2**). Choose **Miscellaneous → Texture** and clear **Show Edited Forms Only** if the image is missing. Filter by part of the path to distinguish matching filenames.
2. Right-click the image and choose **Create Texture Set...**. Check **Texture Maps → Albedo**. For an existing set, open it and use **Choose…** on the appropriate slot.
3. Set **Name** and check **File name** before the first save. Use a lowercase file stem with underscores and no extension. Keep the albedo tint white for the original colors. Use the actual normal and roughness maps if available. Adjust **Surface Properties → UV scale** and inspect **3D Preview** with **Plane**, **Sphere**, **Albedo** and **Lit**.
4. **Save** publishes the shared material. Wait for its saved path, then choose **Close**. Clear the texture path filter and reopen the saved set under **Texture Set**. Check the assigned maps and use **Used By** before changing a shared resource.

## Local integration

[TextureAuthoring](../src/TextureAuthoring.cpp) reads the installed `skills/dark-fantasy-game-art/SKILL.md` on each request. It looks under `CODEX_HOME` first and falls back to the user's `.codex` directory. **Tools → Edit Art Direction** opens the installed file in Visual Studio Code. Changes apply to the next request. The brief asks for an orthographic albedo with even lighting, full-bleed framing and the selected wrap behavior. A material name can select a matching reference supplied by the skill.

[CodexImageSession](../src/CodexImageSession.cpp) runs the signed-in Codex CLI in read-only mode with image generation enabled. Follow-up turns resume the same thread. The Kit checks the thread's new PNG under the Codex home `generated_images` directory. The Kit requires no separate API credentials. [Texture Lab](../src/TextureLabDialog.cpp) hosts independent [conversation tabs](../src/TextureLabPane.cpp). [TextureCanvas](../src/TextureCanvas.cpp) manages the preview and annotations. [TextureLabStorage](../src/TextureLabStorage.cpp) reads the account limit and tracks temporary PNGs. The [standalone regression test](../tests/texture_lab.cpp) uses an isolated CLI fixture to exercise simultaneous requests, editing, tab-scoped save and cleanup protection without generating real images.

For troubleshooting, distinguish image generation, [file import](../src/AssetImport.cpp), [catalogue discovery](../bridge/art_catalog.gd) and [material binding](../bridge/material_store.gd). Each has its own success condition. See the [Codex CLI](https://developers.openai.com/codex/cli/) and [CLI reference](https://developers.openai.com/codex/cli/reference/) for the installed tool's options.
