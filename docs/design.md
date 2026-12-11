# Graze design doc

Dec 11, 2026 · @Trysten

Graze is a Godot 4.7 plugin that draws a game's static world as texel splats, so 3D pixel art stays locked to the world while the camera moves instead of crawling across the screen. It's based on Ebert 2026 (arXiv 2603.14587). This is the one-page overview; the case study covers every bug in depth.

## How it works

Probes render the world into small, low-resolution cubes whose faces stay lined up with the world's axes. Each captured texel is drawn back into the world as a small square, and the real camera looks at those squares at full resolution. Five kinds of probe split the work:

| Probe | What it draws | When it moves or updates |
| --- | --- | --- |
| Grid probe | The static world near the player | Snaps to 2 m cells; up to 0.5 m above the eye, at the nearest cell it can see from |
| Previous grid probe | The old view during a cell change | Crossfades out by distance travelled; drops out wherever the new probe sees clearly |
| Eye probe | Holes the grid probe can't see (behind pillars, grazing floors) | At the camera, every frame, only the faces in view |
| Prop probe pair | Props, with shadow-only twins so their shadows survive | Same spot as the grid probe |
| Far probe | Everything past 12 m | Moves only every 8 m, so distant objects don't reshade as you strafe |

**World texels.** Every texel is a fixed 2.5 cm square in the world, coloured by a 4x4 box filter from whichever probe draws it. Its size never depends on how far the probe is from the surface.

## Design rules

The core rule: **a pixel's colour must not depend on where it was captured from.** Every rule below enforces it.

- **Cube faces never turn with the camera**, so turning can't make pixels crawl.
- **Probes move only in whole 2 m steps**, with hysteresis so the switch point is the same walking in or out.
- **No view-dependent effects in captures:** no glow, SSAO, SSIL, SSR or fog. World materials use Lambert diffuse instead of Burley, and stay matte.
- **Fog is applied in the splat shader**, from the camera, after posterize, with one 8-bit step of ordered dither.
- **Posterize at 8 bands.** More bands lose the pixel look.
- **Band Light v2 (on by default)** bands the light separately from the surface colour, so torch pools stay whole across darker tiles. The surface colour is banded too (`albedo_bands` 8) to keep the flat look.

## Using it in a project

- **One node.** Add a `TexelRenderer` node to the scene. Render layers 21-32 are reserved for Graze.
- **Movers are found automatically.** Bodies moved by physics, and nodes whose direct children are moved by script, are drawn live instead of being baked into the probes. Tag anything else with `texel_dynamic`.
- **Props** go on `prop_layers` to get their own probe pair and shadow twins.
- **Characters** are drawn live over the splatted world, with depth.
- **Physics interpolation** is supported; Graze uses the interpolated camera transform.
- **Environment:** turn off `drive_environment` if your scene sets its own lighting mood.
- **Best start:** a new project or the demo project. Existing projects may need tuning.

## Costs and limits

| Item | Number | Why it matters |
| --- | --- | --- |
| Probe cell size | 2 m | 1 m cells cost 9 to 14 ms walking in some tests |
| Band Light v2 | +2.6 GB video memory | Turn it off on GPUs with little video memory |
| Moving lights | About +5 ms while they move | Every face in view re-captures |
| Eye probe | About 5 ms | Draws only the faces in view |
| D3D12 descriptors | Resources 1,000,000; samplers 2048 | Each extra viewport eats into these; Graze avoids adding viewports |

Main open limitations (13 in total, listed in the case study, appendix D):

- Arch and doorway undersides are partly eye-filled and can shimmer.
- Sideways disocclusion, inherent with 2 m cells.
- A seam where the far probe takes over, around 12 m.
- Hard band edges beyond about 6 m.
- Splat fog is plain distance fog: no lit fog, height fog or sun scatter.
- With Band Light off, torch pools still break at colour changes.

## Testing

- **`tests/run_all.sh`** runs every check in one command and prints ALL PASS or what failed. Run it before and after every change.
- **Look baselines** compare fixed camera poses against committed screenshots and fail above 2% changed pixels.
- **F7 dump** saves the screen, camera pose and every probe face, so a bug can be replayed exactly.
- **F6 probe-source view** colours each pixel by the probe that drew it.

For every bug behind these rules, with measurements, see the [Graze case study](case-study.md).
