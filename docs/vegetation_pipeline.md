# Vegetation asset workflow

Choose the construction from the plant's growth habit and how close the player can get. Identify the ground contact, long-lived structural parts, living shoots and canopy before choosing the geometry budget or making variants. Botanically related species can have different construction needs when they have different mature forms.

## What the Skyrim meshes demonstrate

A read-only survey resolved the unique model paths referenced by the installed Skyrim Special Edition base master's grass, flora and tree records. The survey measured inline geometry in 197 of 239 entries across the three record categories. Skinned partitions and mesh formats outside the inline reader limits are outside the geometry statistics. The counts below describe the measured sections, including opaque surfaces.

| Record | Unique model paths | Models with measured geometry | Alpha-tested sections | Alpha-blended sections |
| --- | ---: | ---: | ---: | ---: |
| GRAS | 25 | 25 | 22 of 25 | 0 |
| FLOR | 62 | 50 | 15 of 76 | 0 |
| TREE | 152 | 122 | 140 of 169 | 0 |

Most measured cutout sections are double-sided and depth-writing. The construction varies across plants. Beach Grass has eight quad pieces, Sword Fern has eight shaped fronds, Reach Shrub has 34 shaped groups, and Tundra Shrub has 72 groups. Spiky Grass has 73 groups of several sizes. Aspen uses an opaque trunk section and separate cutout greenery. Base references guide the construction, while this project authors its own silhouettes, meshes and textures.

## Pick a construction for the plant

| Plant habit | Structural geometry | Where to use a cutout |
| --- | --- | --- |
| Fine grass and rushes | Rooted tufts, staggered narrow blades with short upright inner growth and longer leaning outer growth. Model a readable bend when the player can look down into the tuft. | Small blades or a few close blades sharing the same root. Ordinary ground cover can use a simplified shaded profile for distance. |
| Rosettes, stiff bunchgrasses and ferns | A readable center with curved radial leaves or fronds. Give fronds different inclinations, lengths and profiles. | Fine divisions and leaflet edges belonging to a single frond. |
| Open woody shrubs | Grounded woody stems and a branching structure with clear attachment points. The empty space between branches is part of the silhouette. | A short twig and its leaves, or a terminal fork. Leafless Low Scrub is an example of this pattern. |
| Leafy or compact shrubs | Connected main stems and side shoots, with leaves or compact leafy groups distributed in depth around the shoots. Give broad leaves enough surface to read from overhead. | Fine local leaf groups or edges whose attachment remains credible as the viewing angle changes. |
| Succulents and cacti | Opaque volume for bodies, ribs and arms. Attach every spine cluster, flower and fruit to the body. | Small attached details where appropriate to the species and viewing distance. |
| Trees and palms | Opaque trunks, large structure and collision where the model needs it. Branches or fronds follow the species' growth, with the crown anchored to the trunk. | Needles, leaf clusters or leaflets that retain depth and a connected crown. |

## Single-material variations

Use one visible material per plant or tree. Keep dedicated shadow-only meshes separate. **Shrub Compact Atlas** is an editable example with one visible surface, `Plant:0`. It reuses the existing albedo, normal and packed ORM maps with the two source UV transforms applied to the vertices.

The [atlas publisher](../CreationKit/bridge/foliage_atlas.gd) writes a sibling `_atlas.tres` variation and a linked Foliage material. When UV-mapped parts use different maps it packs them into separate padded tiles. The variant inherits the foliage material settings across the visible mesh. Check normal strength, opacity and bark detail, especially where a repeated UV strip has been reduced to fit a tile. The new stack starts empty. Existing per-surface paint, materials, model and placements stay on the original. Repeating the operation on the same saved model reuses its variant and keeps edits to that variant.

Use static, indexed plant parts with UVs and tangents in the same model space. Custom multi-material shaders, differently transformed parts, and incompatible vertex layouts require source preparation. The [regression test](../CreationKit/tests/foliage_atlas.gd) checks shrub, palm and cactus variants with disposable assets.

## Build and validate an asset

1. Match the silhouette, scale and attachment landmarks to the species. Lay out real support before adding leaf details, and check the ground pivot on flat ground and on a slope.
2. Keep the principal silhouette and repeated fine detail distinct. Give repeated pieces their own root or a clear attachment to support. Use an atlas for related materials when it preserves enough texel density. Align alpha, normal and packed PBR maps. Generate cutout mipmaps at the authored threshold.
3. Vary the form inside the plant's structure. Use a seed to vary controlled dimensions, directions and branching while keeping roots grounded and dependent parts attached. Group optional foliage pieces together at valid attachment points. If reducing the card budget would remove structural parts or expose a hollow crown, keep that assembly intact.
4. Compare the same camera and light on the imported mesh, a generated variant and a painted instance. Include a straight-down view, an oblique view, and eye-level views from opposite sides. Check one specimen at walking distance and a repeated group farther away. Look at the actual alpha silhouette as well as solid geometry, and compare light from the side with noon light.
5. Test the generator's default settings, its smallest enabled card budget and full budget. Compare at least three seeds and repeat one seed. Check that the variants keep ground contact and connected parts, and that repeatable seeds save and reopen the same geometry. Check wind, important shadow silhouettes and level performance on a representative cluster.

The [vegetation instructions](../vegetation/AGENTS.md) record the required fit and visual checks for project changes. The [generator guide](world_formations.md#plants) describes the saved inputs and outputs.
