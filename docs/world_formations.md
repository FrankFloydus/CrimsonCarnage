# Mountains and plant variations

The custom editor exposes **Mountain Generator** and **Plant Variations** under **Project → Tools**. Both windows provide a 3D preview, an optional 1.80 m scale figure and seeded variations.

## Mountains and rocks

Choose a terrain shape, set its dimensions and adjust the generation controls in **Mountain Generator**. Use **Base Material** to edit the stock bedrock or assign a PBR material. **Save** exports an editable scene or an ArrayMesh resource. The project includes four placeable mountain scenes and a shared bedrock material. [Mountain scenes](../models/environment/mountains/) · [Bedrock material](../world/materials/mountains/jointed_bedrock_and_packed_snow.tres)

For authoring in the 3D viewport, add **RockFormation**. The node retains the shape recipe, seed, texture density and optional collision in the saved scene. **Pick Texture Density** samples a visible reference surface. **Save Formation Scene** saves the editable formation at the origin and retains its local rotation and scale.

On a **WeatherMaterial3D**, enable **Weather → Weather Enabled** to receive Dynamic Sky snow, dust and wetness. **Authored Snow Projection** defines permanent snow using the surface slope, noise, base fade and PBR maps. **Snow Enabled** and **Snow Profile** on a rock formation control its permanent projection.

**CliffScree** and **SnowDrift** draw directly on visible mesh or Landscape geometry. A drift can also apply its footprint to an unlocked Landscape Paint layer with the Powder Snow material.

## Plants

The **Plant Variations** window selects a family, form, appearance and season from the project vegetation catalog. The catalog includes the plant and tree sources used by the desert levels plus Desert Dune Grass and Spinifex Grass. **Snowy** is available for forms with a snowy entry. The card budget selects whole foliage fragments from the seed. Solid cacti and modeled grass tufts retain their complete structure at any budget. **Reroll Seed** changes cactus proportions and crown shape as one assembly, keeping the flowers and spines attached. Height and spread scale the complete variation. Generated variants retain their authored foliage cutout materials and shadow geometry. **Receive Weather** controls Dynamic Sky deposits and **Bend in Wind** enables directional sway. **Save** exports an editable scene or a **FoliageType** resource for the Landscape palette. [Vegetation catalog](../vegetation/manifest.json)

The shared vegetation library includes coconut palms, dry scrub, shrubs, reeds and cacti. Leafless Low Scrub and Shrub use PBR atlases baked from local branches or leaf groups. Reeds use a shared atlas across their three variants. The foliage type sets the painted palms' trunk collision. Saguaro Stand and Ball and Barrel Cacti use an authored ground pivot with geometry below the contact point to seat their bases on slopes. Keep **Auto Ground Contact** off for these cacti. Desert Dune Grass and Spinifex Grass use curved, alpha-cutout meshes with two-sided lighting, root occlusion and shader-driven wind. [Vegetation assets](../models/vegetation/) · [Vegetation authoring](../vegetation/AGENTS.md) · [Coconut palm assets](../models/vegetation/trees/coconut_palm/)

Open **Tree Demo** or **Plant Demo** to see one specimen per current **Family** in **Plant Variations**. Both grids present the specimens at their native scale under clear daylight. Press **F6** and choose **Inspect family** for a close-up. Left drag orbits, middle drag pans, the wheel zooms and **Home** returns to the full grid. [Tree Demo](../scenes/demos/tree_demo.tscn) · [Plant Demo](../scenes/demos/plant_demo.tscn)

Add **PlantFormation** to author a Plant Library variation in a scene or grow cave vines from an attachment point. Cave vines extend along local negative Y. Their editable root and leaf materials use a negative wind flexibility height to bend away from the attachment. Assign a **WeatherMaterial3D** to edit surface and wind settings independently.

With **Dynamic Sky → Wind Settings → Directional Source** enabled, the active rig samples wind at the geometry's position. As local wind increases, foliage blends from its breeze motion into quicker branch sways and leaf flutter. In **WeatherMaterial3D → Foliage Wind**, the four values control root Y, signed height to full bend, displacement per m/s and flutter. Zero height or displacement disables bending. **Foliage Wind Speed** adjusts the base animation rate for the plant. [Weather material properties](../../DreadEngine/doc/classes/WeatherMaterial3D.xml) · [Directional wind settings](../../DreadEngine/modules/crimson_world/embedded/dynamic_sky/doc_classes/DynamicSkyWindSettings.xml)
