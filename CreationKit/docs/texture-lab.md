# Texture Lab

Open **Art → Texture Lab**, describe one material, and select **Send**. Every turn reads the installed Dark Fantasy Game Art skill. Material names can also select one matching reference from the skill. **Seamless texture** asks Codex to produce one tile with matching opposite edges.

- **Attach References** adds selected local image files to the next turn. Choose **Use as Reference** from an image or texture in the Object Window to bring it into the lab.
- Drag the image to pan and use the mouse wheel to zoom around the cursor. **Fit** restores the whole view. Enable **Tiling Preview** to look across all tile seams in a 3×3 repeat. Inspect the result because the generation request does not guarantee a seamless tile.
- Enable **Marker** to paint over the area you want revised. Choose **Use Marked Reference**, then describe the change in chat. The marked image carries a guide for the edit. The original image remains in the output history. **File → Save Texture** writes the selected result without the marker overlay.
- **Save Texture** writes a PNG into the project. Its default folder is `res://textures/generated/`. **Images** in the Object Window contains project reference files. **Textures** contains game textures and saved results. **Texture Sets** contains editable base material maps, and **Materials** contains shader-based resources.
- **File → New Conversation** starts a fresh Codex thread. The image selector still lets you use prior results from this window as references.
- **Edit → Edit Art Direction** opens the installed skill in VS Code. The next request picks up saved changes. The progress bar is indeterminate while Codex is generating. **Cancel** remains available.

## Local integration

The Kit starts the official Codex CLI using the existing ChatGPT sign-in and the built-in image generation feature. The child runs read-only and receives the current brief and selected references. The Kit reads the thread's verified image output and keeps the original in Codex's generated image library. Texture revisions resume the same CLI thread. Closing the window stops work in progress and removes its temporary marked references. No API credentials are required by the Kit.

The app reads the installed `dark-fantasy-game-art/SKILL.md` instead of maintaining a separate editable copy. The texture prompt adds instructions for an orthographic albedo, even lighting, full-bleed framing and the selected wrap behavior. Optional material references supply visual treatment without copying their subject.

- [Codex CLI](https://developers.openai.com/codex/cli/)
- [Codex CLI reference](https://developers.openai.com/codex/cli/reference/)
