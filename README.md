# Crimson Carnage

Crimson Carnage is a first-person playground running on a custom Godot 4.8 build with Forward Plus and Jolt Physics. Open `project.godot` with `Godot_RPG.exe` in the parent directory and press **F5** to start the Playground. With the Playground scene open, **F6** runs it directly. The course includes a walled arena, parkour blocks, two staircases, and crouch tunnels. [Windows editor](../Godot_RPG.exe) · [Playground scene](scenes/levels/playground.tscn)

| Control | Action |
| --- | --- |
| WASD | Move |
| Mouse | Look |
| Space | Jump |
| C | Toggle crouch |
| Escape | Release the mouse |
| Left click | Recapture the mouse, or slash in Dual Swords while captured |
| Tab | Activate Spellcaster at 300 blood |
| 1–8 | Preview the directional damage HUD |
| P | Toggle the painterly post-processing preview |
| Alt+1–4 | Preview Balanced, Light Footed, Long Stride, or Heavy Braced weapon gait |

The Playground captures the mouse on startup. Press **Escape** to release it and click the viewport to recapture it.

## Fight the Bonesworn Guardian

Start the Playground with **F5**. The Guardians start ahead and slightly to the right of the player. They follow routes around obstacles, over the dunes, and up or down stairs within the Playground navigation area. They slow to a walk in range, then cycle through **Backslash**, **Heavy Chop**, and **Lunge**. Step out of the blade's path during the wind-up to evade. A Guardian blade hit removes **10 HP** and triggers the player's hit feedback. Select **BoneswornGuardian** in the Playground scene to tune awareness, speed, attack reach, damage, and recovery. [Guardian scene](scenes/enemies/bonesworn_guardian/bonesworn_guardian.tscn)

## Fight with Dual Swords and build Blood

The player starts with **100/100 health** and **0/300 Blood**. Aim at the Guardian and step into blade range. Left click alternates a descending right forehand and a quicker rising left crosscut. Click again during the return to guard to queue the other blade. Each slash that damages an enemy adds **50 Blood**. The Guardian takes **25 HP** when the moving blade connects during the strike window. Its **BloodComponent** plays the impact spray and leaves deposits on terrain. Press **Tab** at **300 Blood** to activate **Spellcaster** and hide the swords. Blood drains at **30 points per second**. At zero, the player returns to **Dual Swords**. The drain rate is exposed under **Player → Stats → Blood Drain**. [Player scene](scenes/player/player.tscn) · [Stats](scripts/player/player_stats.gd)

The saved player takes **5 HP per meter** of fall distance beyond **4 m**. The Stats script defaults are **3 m** of safe fall distance and **15 HP/m**. A fall measures from the highest point reached in the air to the landing height. Step off a ledge with a drop of more than **4 m** to test health loss and the damage vignette. Tune **Safe Distance** and **Per Meter** under **Player → Stats → Fall Damage**. [Fall damage rules](scripts/player/player_stats.gd)

## Tune the controller

The player uses Crimson Framework's native **Mover** and **Controls** components. Mover resolves locomotion, stairs, jumping, and crouch. Controls supplies the authored input layout, mouse sensitivity, and pointer capture. The player enables locomotion input while the mouse is captured. Releasing the mouse clears movement input while braking, gravity, and collision continue. [Player scene](scenes/player/player.tscn) · [Input layout](data/player/default_input_layout.tres)

| Change | Open in the editor |
| --- | --- |
| Move, aim, jump, crouch, melee, and Spellcaster bindings | **Player → Controls → Edit Input Map** |
| Crouch and mouse aim action assignments and mouse sensitivity | **Player → Controls → Player Setup** |
| Movement speed, acceleration, gravity, air control, and jump speed | **Player → Mover → Ground Movement**, **Air Movement**, and **Jumping** |
| Step height and stair camera smoothing | **Player → Mover → Stairs** |
| Crouch mode, capsule height, and eye-height transition | **Player → Mover → Crouch → Settings** |
| Pitch limit and camera roll | **Player → Look → Camera3D → Aim** and **Strafe Roll** |
| Base vertical field of view | **Player → Look → Camera3D → FOV** |
| Forward and backward field-of-view offsets and response time | **Player → Look → Camera3D → Movement FOV** |

The saved crouch uses a **1.10 m** capsule, a **0.95 m** eye height, and a **0.20 s** transition. The saved camera has a **55°** base vertical FOV. Movement adds **1.5°** at full forward speed and subtracts **0.1°** at full backward speed, with a **0.24 s** response time. The offsets follow actual movement speed. [Crouch settings](data/player/default_crouch_settings.tres) · [Camera architecture](docs/architecture.md#crouch-and-camera)

## Preview and author weapons

The saved player instances **PlayerArms** under **Look → Camera3D** with a fitted Guardian sword at each wrist. The **arms/Idle** clip is editable in FK. In play, a second arm solve adds procedural motion to the posed wrists and keeps the fingers and swords aligned. Open **PlayerArms → Skin Surface** to tune the normal and roughness response of the exported body maps. [Player scene](scenes/player/player.tscn) · [Arms rig](scenes/player/player_arms.tscn) · [Weapon presentation](docs/architecture.md#procedural-weapon-motion)

Open **Player → WeaponMotion → Weapon Sway → Sway Settings** for breathing, mouse sway, directional carry, gait, and jump and landing. **WeaponMotion → Weapon Clearance** owns the collision layers, padding, recovery, and minimum scale for the first-person arms and swords. [Default motion resource](data/player/default_weapon_motion.tres) · [Editable gait styles](data/melee/bob_styles)

In the Playground, compare **W**, **D**, **W+D**, and **S**, then release movement and watch the hands settle. Press **Alt+1–4** to blend between the gait styles at the current stride phase. Jump or step off a parkour block to see the takeoff and landing reactions. Walk up to a wall and check that the hands and blades keep their on-screen proportions as clearance fits them in front of the wall.

For jump and landing curves, the horizontal axis runs from the trigger at **0** to the end of **Duration** at **1**. Curve height multiplies position or rotation. Landing speed scales the result. Start and end each curve at zero to ease back to the carry pose. [Air motion settings](scripts/melee/weapon_air_motion.gd)

## Animate the first-person rig

Choose **Project → Tools → Weapon Animation Tweaker** in Godot to open the floating workspace. Click **New** to name a clip, or pose first and click **Key All Controls** to create and key your first clip. Use the animation picker to switch clips and **Rename**, **Duplicate**, or **Delete** to manage them.

1. Click the rig shapes directly in **Pose** or choose them in the **Rig Outliner**. Shift-click adds a shape, Ctrl-click toggles it, and dragging from empty space draws a selection box. In the Outliner, Shift-click selects a range. Press **W** for Move, **R** for Rotate, or **T** to switch both tools between Local and World axes. Use **Frame** to center the Pose camera. Open **Controls → Hand Controls** and select **Make Fist** on either side to close that hand around its sword. **Reset Pose** returns both hands to the imported A-pose.
2. Click or drag across the **30 FPS** ruler to scrub while keeping the selected keys. Hold **Shift** while scrubbing to snap to nearby keys. In the diamond row, Ctrl-click toggles a key and Shift-click extends the selection. Press **B** and drag to box-select, or drag from empty space in the diamond row. Drag a selected diamond to move the group, or press **Delete** to remove it. Controls whose last key is deleted hold their current pose in the preview.
3. Press **Shift+D** to preview a duplicate group under the cursor. Click to place it, or press **Escape** to cancel. **Ctrl+C** copies the selected diamonds and **Ctrl+V** pastes them from the playhead. Use **Blend Neighbor** to move selected key values toward earlier or later neighbors while keeping their timing. Use a property key button, **Key Selected**, or **Key All Controls** to record at the playhead. Enable **Auto Key** to record changed channels while posing.
4. Enter a frame number in **Frame** to jump to it. Use the wheel or zoom buttons and **Fit** to view the clip. Choose **Loop Range** to set playback In and Out in frames. Change **Duration** in frames to retime the clip. Select a weapon socket under **Controls → Weapon Sockets** and use **Socket Path** in either viewport to see its trajectory and keyed positions. Each viewport has its own toggle. **FPS Preview** follows the head-mounted camera in a **16:9** frame. Its **FOV** field sets the vertical field of view for both the editable and reference cameras, starting at **55°**. Raise the wrists into the frame from the saved neutral pose to check first-person placement.
5. Use **+ Marker** or press **M** to mark the playhead. Choose **+ Track → Notify Track** and right-click the lane to add a one-shot notify, a notify state, or a **MeleeTrace** state. Switch to **Curves** and use **+ Curve** to add a float curve. The graph supports key editing, interpolation and weighted tangents, axis locks, **Blend Neighbor**, and curve presets.
6. Turn on **Onion Skin** in the Pose toolbar to see sampled poses while paused. Open its arrow menu for **Past**, **Future**, one to three steps, **Clip step**, **1/60 s**, **1/30 s**, **1/15 s**, and **Hide Unchanged Elements**. Past ghosts are red, future ghosts are green, and Pose adds joint guides. Enable **Future** to see later poses at frame zero of a non-looping clip.

**Undo** and **Redo** cover pose and timeline edits. Click **Save Library** to write the clips to the shared PlayerArms animation library. They appear under `arms` on the rig's **AnimationPlayer**. [Animation library](data/player/arms_animations.tres) · [Workspace architecture](docs/architecture.md#weapon-animation-tweaker)

To rotate the shoulders independently of the FPS camera, select **Left Clavicle_L** or **Right Clavicle_R** under **Spine05** in the Rig Outliner, press **R**, and rotate the control. **Key Selected** records that shoulder pose in the current clip.

Use **Mirror Pose** and choose **Left → Right** or **Right → Left** to reflect the current pose onto the other side. With **Auto Key** on, the changed destination channels are keyed at the playhead. **Undo** reverts the mirror in one step.

### Compare a Vermintide reference

In Vermintide Viewer, right-click a compatible clip and choose **Export Visual Reference…**. In **Weapon Animation Tweaker**, click **Import Reference…** and pick the `.vt2ref.zip`. The translucent arms and sword appear in **Pose** and **FPS Preview**. Use the reference scrubber or time field below the animation transport to line up the two poses.

**Source Camera** switches **FPS Preview** to the textured reference through its recovered camera motion. **Pose** keeps the translucent reference beside the editable PlayerArms rig. **Clear** releases the session's reference.

**Socket Paths** shows the reference's available weapon sockets in both previews. Pink marks the right socket, violet marks the left, and white dots follow the reference playhead. The smaller dots mark 30 FPS timing intervals and the end of the clip. In **Pose**, the same toggle shows the green reference camera guide and its trajectory. The guide turns and translates as you scrub.

The main transport shows elapsed seconds to three decimal places beside **30 FPS**. The reference scrubber snaps to that frame grid and includes the exact end of the reference clip.

## Tune damage feedback

Actual health loss plays a red hit vignette. The saved player uses **1.0 peak opacity**, a **0.015 s rise**, and a **1.0 s fade**. Tune the pulse under **PlayerPresentation → ScreenEffects → DamageVignette** and use its **Material → Shader Parameters** to edit the hit tint and mask. [Player presentation](scenes/player/player_presentation.tscn)

The saved player also enables **Low Health Pulse** with a **100%** threshold. The warning repeats below full health and stops when health reaches the threshold. The standalone effect defaults to disabled with a **25%** threshold. Under **Low Health Pulse → Appearance**, set **Color**, **Brightness**, minimum and peak opacity, and mask size. A smaller mask brings the edge farther into the image. Under **Timing**, set the overall **Speed**, or tune rise, hold, fade, and rest individually. The warning draws over the post-processing pass and beneath the immediate hit effect. The HUD draws above both. [Damage vignette scene](scenes/effects/damage_vignette.tscn)

Press **1** for front, **3** for right, **5** for rear, and **7** for left. The even-numbered keys through **8** preview the diagonals. These shortcuts display a directional marker without removing health. Turn while a marker is visible to see it track the test point in world space. Nearby bearings refresh one marker, and the HUD shows up to three. In the standalone **DamageIndicator** scene, turn on **Editor Preview → Preview Enabled** and set **Preview Marker Count** to inspect up to eight directions. Under **Glow**, use **Glow Enabled**, **Glow Intensity**, and **Glow Spread** to tune the marker's halo. [Damage indicator](scenes/ui/damage_indicator.tscn) · [Style textures](textures/ui)

To reuse the halo, assign **Soft Glow 2D** under **Material** on a textured **Sprite2D** or **TextureRect**. Leave transparent padding around the artwork so the halo fits inside the drawn rectangle. For a wide halo, generate mipmaps on import and use **Linear Mipmap** texture filtering so thin features blur smoothly. Under **Shader Parameters**, tune **Glow Color**, **Glow Intensity**, and **Glow Radius**. The radius is measured in rendered pixels. Enable **Glow Only** when artwork is drawn separately. A node's modulate tint and opacity affect both the artwork and its halo. Use **Make Unique** when nodes in the same scene need different material settings. [Soft Glow 2D material](materials/ui/soft_glow_2d.tres)

## Configure blood impacts

To add blood to a hittable scene, add **BloodComponent** to its root and route hit data to `receive_hit()`. A rigid prop can receive a decal on its own surface and spray blood into the surrounding world. For multipart props, use **Body Stain Mesh → Surface** to choose a mesh explicitly. **Blood Profile** falls back to **Humanoid Blood**. Enable **Blood Profile → Debug → Show Droplet Wires** to inspect the moving collision spheres. Tune the separate lens overlay under **PlayerPresentation → ScreenEffects → LensBlood**. [Blood effects architecture](docs/architecture.md#blood-impacts) · [Component scene](scenes/effects/blood_component.tscn) · [Default blood profile](data/effects/humanoid_blood_profile.tres)

## Tune post-processing

In the **3D** editor with the Playground open, choose **Post Processing → Preview in 3D**. Use **Post Processing → Edit Material** to open the settings in the Inspector. The preview applies the painterly filter, vignette, dithering, and posterization to the editor camera.

Press **F5** to play. With **Debug → Synchronize Scene Changes** enabled, edit the **Post Processing** material in the local Inspector while the game runs. Open it from the toolbar or double-click `materials/effects/post_processing.tres` in the FileSystem dock. Tap **P** in-game to bypass the painterly filter or restore it with the latest material settings. [Post-processing material](materials/effects/post_processing.tres)

Under **Shader Parameters → Painterly**, increase **Brush Stroke Strength** to bring out the elongated marks and **Edge Sharpness** to retain more original detail along high-contrast edges. **Brush Radius** sets the size of the color patches and strokes in render pixels. **Painterly Strength** sets the overall blend, and **Paper Grain Strength** sets the fine texture. Set an effect's strength to zero to disable it, or hide **PlayerPresentation → ScreenEffects → PostProcessing** to bypass the full pass. [Post-processing scene](scenes/effects/post_processing.tscn)

## Try Dynamic Sky

In **Playground**, set **DynamicSky → Weather → Start Weather** to **Rain** or **Storm** before pressing **F6**. Compare the open path at spawn, the roof on four posts to the left, and the room with the open doorway to the right. Pause briefly at each spot to hear the weather mix settle and watch how the roof shelters the particles. [Weather test buildings](scenes/levels/weather_test_buildings.tscn)

In the Godot editor, choose **Project → Tools → Open Dynamic Sky Demo** and press **F6**. West Ridge Observatory has exposed, sheltered, and lakeshore viewpoints. Switch between **Rain**, **Snow**, **Storm**, and **Sandstorm** to compare precipitation, accumulation, and audio. **Trigger Lightning** previews a distant strike and its delayed thunder. **Project → Tools → Add Dynamic Sky** inserts the editable rig into a 3D scene. [Addon guide](docs/dynamic_sky.md) · [Ultra Dynamic Sky 9.7 audit](docs/ultra_dynamic_sky_audit.md)
