# Graze case study: building and debugging a texel splatting renderer

Dec 11, 2026 · @Trysten

## Summary

**Graze** is a Godot 4.7 plugin I built over five weeks (Oct 31 to Dec 3, 2026). It draws a game's static world as texel splats, so its pixels stay locked to the world while the camera moves. It started as a throwaway boss-fight sandbox, and most of the work went into bugs, not features.

| Measure | Count | Where it comes from |
| --- | --- | --- |
| Issues logged with cause and fix | about 80 | \~30 in the sandbox handoff log, 51 rows in the plugin's compatibility log |
| Real games or scenes it was tested in | 6 | demo courtyard + testbed, Kenney FPS, platformer, racing, Khronos Sponza |
| Fixes built, shipped, then removed | 6 | light rings, posterized albedo, Band Light v1, PROBE texel mode, distance-sized world texels, `probe_crossfade_near` |
| Fixes tried and rejected before shipping | 6 | 16 and 32 bands, relative bands, 1 m cells, nearest-step probe height, partial updates for moving lights |
| Known limitations still open | 13 | `docs/status.md` |
| Commits | 111 | 38 in the sandbox, 73 in the plugin (plus syncs into 4 test games) |

**Plan vs. outcome.** I planned one probe at the camera, snapped to a grid. It grew into five kinds of probe (grid, a crossfading previous probe, eye, prop and far), and the texel went from a probe texel to a fixed square in the world. Almost every change was forced by a bug the simpler design couldn't fix.

**The five hardest bugs** (deep dives below):

1. Torch light pools broke at every dirt tile. Four attempts over a week; fixed by banding the light separately from the surface colour.
2. Stripes on sloped rocks. A rock colour sat right on a band edge; fixed in three rounds by averaging before picking the band.
3. The GPU ran out of descriptors, four times. Raising the limit held only until the next feature; removing the extra viewports fixed it.
4. Ghost pillars during the probe crossfade. Fixed by measuring which probe drew each pixel, not by raising a threshold.
5. Shading that changed with the view. Four bugs in one evening, all from colour that depended on where the probe stood.

**Three lessons.**

- Diagnose before fixing. The torch-pool bug got three fixes before one measurement found the cause.
- Toggle one system at a time. Six on/off runs named the rock-stripe cause before any code changed.
- Fix the cause, not the limit. Raising a limit hid two bugs for a while; removing what caused them fixed them.

**How this was built.** I directed the project and Claude Code, Anthropic's AI coding agent, wrote the code. I set the goals, played the builds, sent F7 debug dumps of what I saw, judged each fix and set the bar for what counted as fixed. I also pushed for the method: diagnosis before fixes, real research, one toggle at a time. Claude ran the measurements and test scripts and kept the notes this study is built from.

Commit hashes in this study refer to my private git repos. They aren't public links; they're there so each fix can be traced.

## What texel splatting is

The usual way to make 3D look like pixel art is to render at a low resolution, such as 320x180, and scale it up. It breaks as soon as the camera moves: the pixel grid lands on the world at a slightly different spot each frame, so edges shimmer and textures crawl. The pixels crawl because they're attached to the screen. Texel splatting attaches them to the world instead.

A probe near the camera renders the world into a small, low-resolution cube: six faces lined up with the world's axes. Each texel (one pixel of that capture) is drawn back into the world as a small square at the 3D point it saw. The real camera then looks at those squares at full resolution.

![Texel splatting in 4 steps per probe](images/texel-splatting-steps.svg)

Two rules keep the squares still. The faces never turn with the camera, so turning can't make them crawl. The probe moves only in whole 2 m steps, so walking inside a step changes nothing, and a crossfade hides the change when the probe jumps. The method is from [Ebert 2026](https://arxiv.org/abs/2603.14587); Graze is my take on it for Godot.

![Graze running in Sponza, looking down the main hall](images/sponza-main-hall.png)

Graze in Sponza, looking down the main hall. Every blocky patch on the floor, walls and banners is a world texel: it stays in place on the surface as the camera moves, instead of sliding across it.

## How I expected it to go vs. how it went

The plan assumed one cube probe near the camera could draw the whole static world, with a crossfade and a small "eye" fill added later as polish. In practice each part of that plan met a limit it couldn't get past, and each limit added a new kind of probe or a new definition of a texel.

![How the renderer grew: 8 stages, Oct 31 to Nov 26](images/renderer-stages.svg)

Only the top box was planned. Every stage below it was added because the one above it hit a bug it couldn't fix.

### The original plan (Oct 31, `PROJECT_BRIEF.md`)

The brief staged the renderer in four steps:

1. **Pixel look v1:** render the camera at 320x180 and upscale. Pixels would crawl when moving, which was "fine for dialing in mood".
2. **Texel splatting for the static world** (Ebert 2026, arXiv 2603.14587): one cubemap probe at the camera position, snapped to a world grid. Lighting, posterize, outlines and dither all happen *in the capture*, so they are camera-independent and stable. Each texel is redrawn as a world-space quad. "Cubemap indexing = rotation stability. Grid-snapped origin = translation stability."
3. **Characters drawn live** over the splatted world, with depth.
4. **"Later":** crossfade old and new probe on a cell change; an eye probe at the camera fills disocclusion holes.

Two assumptions sat under it. One probe, up to a cell away, would see what the camera sees. And a texel captured by that probe was the right size for the pixel look.

### What actually happened

| Stage | What I expected | What broke it | What it became |
| --- | --- | --- | --- |
| One grid probe (Phase 6, Nov 1) | Holes behind pillars would be small; a cell change would "pop once (expected until Phase 8)" | Holes were 15.6% of the screen on a pillar walk with no eye probe. The 12 probe viewports ran out D3D12's descriptor heap | Phase 8 arrived the same day: two grid probes that crossfade, plus an eye probe at the camera every frame. Holes 15.6% to 0% |
| "Later" polish (Phase 8, Nov 1) | Crossfade and eye fill as small add-ons | The eye probe was the biggest cost (1.8 to 5.7 ms). 36 viewports filled the raised heap within \~20 s of real play: the player vanished | Heap raised to 1,000,000. The eye later draws only the faces in view (\~10.6 to \~5 ms) |
| Probe near the camera (Nov 1 to 3) | A probe within a cell sees what the camera sees | The probe sits up to \~1.5 m away. It sees pillars from the side, floors at grazing angles, and sometimes sits inside a roof or wall. That caused double edges, ghosting, black smears, stretched floor texels, a smear under the colonnade | Probe placement became its own system: nearest *visible* cell, a sphere sweep for ceilings, snap up above the eye (1 m, later 0.5 m). Grazing faces go to the eye |
| Props in the world (Nov 24) | Props are just more static world | A rock within 1 m of the probe hid a big part of the room. The eye filled it with moving texels | **Prop probe pair**: props captured by their own probe at the same spot, with shadow-only twins so shadows survive |
| Distant objects (Nov 24, Sponza) | One probe covers near and far | A stone basin 19 m away was re-sampled on a new lattice at every 2 m cell change, so it changed shading as you strafed | **Far probe**: past 12 m a second probe draws, and it only moves every 8 m. The far view is rendered from a stable spot, not from the near probe |
| The texel itself (Nov 24) | A probe texel is a fine unit for the pixel look | A texel's size depends on the probe's distance to the surface. At a wall it jumped up to 5x per cell change: "like a lens refocusing", "nauseating" | **World texels**: a fixed 2.5 cm square fixed in the world, coloured by a 4x4 box filter from whichever probe draws it. Three versions in one day (below) |
| Shading baked into captures (Nov 26) | Lighting in the capture is camera-independent | Fog was captured per probe (rings around each probe). Godot's Burley diffuse changes with view angle, so two probes captured one wall at different brightness | Fog moved out of the capture into the splat shader, from the camera. World materials became Lambert. Shading must be view-independent |
| Posterize after lighting (Nov 26 to Dec 2) | Bands of albedo x light read as the pixel-art look | Torch pools broke at every change in surface colour. A darker dirt tile shifted the ring | Four attempts; Band Light v2 ships off by default. See the deep dive |

### The texel was redefined three times in one day

On Nov 24 in Sponza the texel went through four definitions in about a dozen commits:

1. **Probe texels** (the paper's): size set by the probe's distance. Up to 5x jumps at cell changes.
2. **World squares sized by camera distance**, in power-of-2 steps. Walking toward a wall, it snapped to half-size squares at each step.
3. **One fixed square size everywhere** (`8 / probe_texel_res` m, 2.5 cm), as an A/B option (`texel_mode`, F8) next to the reference's probe texels. Same pose from two probes: 14.6% of pixels changed with probe texels, 5.9% with world texels.
4. **World texels only**: PROBE mode and F8 were deleted. The swap pop at a wall went from 10.1% to 4.2% of pixels, for about +1 ms in Sponza.

The paper lists level of detail across probe cells as an open problem. Graze's world texels are its answer to that.

### What the plan got right

The brief's core rule held: keep the shading in the capture and make it camera-independent. Most fixes were really about enforcing it: no glow, SSAO, SSIL, SSR or fog in captures, Lambert instead of Burley, matte materials. Each was added when a bug showed a part of the shading that depended on the view.

## Deep dives: the five hardest bugs

Five bugs took the most rounds. Four of them were first "fixed" at the wrong layer.

### 1. Torch pools break at the dirt tiles (Nov 26 to Dec 2, four attempts)

**Symptom.** In the demo, a torch's light pool broke at the edge of each dirt tile, so the tile read as a raised or sunken slab. I called it "weird elevation" and "the lighting is disjointed and does not connect" (dumps 22-39-17..22-40-19).

**Hypotheses, in the order they were tried:**

| Hypothesis | Test | Result |
| --- | --- | --- |
| The tile is 5 cm lower, so it's a height or shadow step | Raise the dirt flush; torch shadows off; raise the torch 1 m; change shadow mode | No change. Killed |
| A shadow-cube seam makes the box | Shadows off | No change. Killed. "The box is one of the dirt tiles" |
| A pasted web answer: world UVs stretched, splat height thresholds | Read the meshes; turn posterize off and measure lightness across the edge | Wrong technique: that answer was about *texture* splatting on terrain. The light added by the torch is smooth across the edge (0.115 vs 0.091-0.103). Killed |
| The dirt is darker, and posterize cuts albedo x light into bands | Same measurement: dirt 0.023 darker in OKLab L; a band boundary (0.344 at 16 bands) falls exactly between stone 0.350 and dirt 0.327 | **Confirmed.** More bands only move where the step happens |

The first three rounds of fixes came before that diagnosis.

**Attempts:**

1. **Light rings + posterized albedo in the materials** (Nov 26 to 30, `matte_shader.gd`). Rings did run across tiles. But each one added another colour cut on top of the final posterize, at thresholds that don't line up. Rings pumped with the flicker (11.6% of the screen changing while standing still). Stair sides streaked. An audit against the pre-lighting commit at 7 poses found 19-44% of pixels changed. Me: "the lighting has gotten worse and worse." **Removed.**
2. **Band Light v1** (Nov 30, commit 7551687): band the light (lit capture / unlit capture), not the lit colour. Rings ran across tiles as one shape. But the unlit capture was 1 sample per texel against 3x3 for the lit one: doubled crack edges, speckled walls, a missing balustrade, 52-66% of pixels changed. Me: "so many new issues to fix this one problem." **Reverted the same day.**
3. **More bands: 32, then 16** (Dec 1 to 2). 32 is what the reference renderer uses. I liked it at first, then: "I lied 32 does not look good... barely pixelated anymore... really bad texture bugs." 16: "still happening and it introduces other visual bugs." **Reverted to 8.**
4. **Relative bands** (Dec 1): flattened and smeared the floor. Saved as a patch and dropped.

**The turn.** I pushed back twice: "We need to diagnose the issue than look into the solution", and "Did you search anything based on our problem? I have asked multiple times now." The measurement above came straight after. Claude's research then pointed to demodulation: cut bands from the light alone, as in Unreal's cel post-process.

**Fix: Band Light v2** (commit 93e1e34, off by default). It fixed v1's two failures:

- The unlit colour is now sampled at exactly the lit capture's 3x3 points. The speckle is gone.
- The texture's own lightness is banded too (`albedo_bands` 8), so the flat pixel look stays.

Result: the hand-torch pool is one ring across the dirt tile, the box is gone, and Sponza keeps its pixel look. Two follow-on bugs came from it: a descriptor-heap crash (dive 3) and stripes on rocks (dive 2).

![Torch pool over a dirt tile: before, Band Light v1, and v2 at albedo 8 and 16](images/torch-pool-dirt-tile.png)

The same hand-torch pose (audit pose 7) in four versions. Before, the ring is notched where it crosses the darker dirt tile. v1 joins the ring but brings back full texture detail and a hard tile edge. v2 at albedo 8 joins the ring and keeps the flat pixel look.

**Why it works:** the dirt tile is darker than the stone, but the torchlight landing on both is the same. The old method cut bands from colour times light, so the darker tile crossed each band edge at a different spot and broke the ring. Cutting bands from the light alone keeps the ring whole, and banding the colour separately keeps the flat pixel look.

**Still open:** +2.6 GB video memory while Band Light is on. It stays off by default.

### 2. Horizontal stripes on sloped rocks (Dec 2 to 3, three rounds)

**Symptom.** With Band Light on, hard horizontal lines on the demo's sloped rocks near braziers (dumps 17-23-49..17-24-43). Off: none.

**Toggles, one at a time, on 8 rock poses:**

| Run | Stripes? |
| --- | --- |
| Band Light off | none |
| Band Light on | yes |
| On, `albedo_bands` 0 | gone |
| On, `albedo_bands` 7 (moves the step edge) | gone |
| On, dither off | still there: not the dither |
| On, brazier shadows off | still there: not shadow acne |

**Cause.** The rock's unlit luminance (\~0.083) sits on the albedo step boundary (0.084). Its \~9 cm grain crosses the boundary every few cm, and each crossing is a 2.4x jump in brightness.

**Round 1: a soft step** (smoothstep across the boundary). Me: "still very noticeable lines." Measured: right at the edge it made the grain 3.75x *stronger*. No better than before.

**Round 2: average, then ramp.** The step is chosen from the unlit lightness averaged over a 10 cm patch, counting only samples within 15% of the texel's own (so outlines and colour edges don't bleed). Each half had failed alone: a plain average smeared a banner and blurred wall marks; a dithered step speckled everything. Line metric on two crops: 3.4% / 10.6% before, 1.9% / 5.6% after (Band Light off: 2.0% / 3.0%). My verdict: "about 80% improvement."

![Rock pose 8: Band Light off, on before the fix, round 1, round 2](images/rock-stripes.png)

Rock pose 8, cropped. With Band Light on, horizontal stripes run across the rock face (top right). Round 1's soft step leaves them visible (bottom left). Round 2 matches the Band Light off look (bottom right).

**Round 3: the last 20%.** I asked Claude for an honest assessment. Faint soft bands remained on a tall rock. A wider 15% range and re-centring changed nothing, which killed the first guess. A bigger patch faded them, which confirmed the real cause: waves in the rock's lightness larger than 10 cm. Spreading the same 16 samples over 15 cm cut the soft-line energy from 0.68 to 0.52 (Band Light off: 0.75), at the same cost.

**Why it works:** the rock's colour sat almost exactly on the line between two colour bands. Tiny grain in its texture kept flipping it from one band to the other, and each flip showed as a stripe. Picking the band from the average of a small patch means grain smaller than the patch can't flip it; only real colour changes can.

**Accepted, not fixed:** stair-step dashes at torch-ring edges. They don't change with dither off, and there are *more* of them with Band Light off. They're part of the pixel look, not this bug.

This bug is where I had Claude write the toggle-isolate method into my global `CLAUDE.md`, the standing instructions Claude Code follows in every project. The method then caught two wrong guesses in the next two rounds.

### 3. Running out of D3D12 descriptors (four times, Nov 1 to Dec 2)

The same failure came back each time the renderer added viewports.

| When | Trigger | Symptom | Fix |
| --- | --- | --- | --- |
| Nov 1, Phase 6 | 12 probe viewports, each with SDFGI and fog | "not enough room in the RESOURCES descriptor heap" spam | `max_resource_descriptors` 262144 |
| Nov 1, after Phase 8 | 36 probe viewports; real play filled the heap in \~20 s | The player vanished mid-fight: skipped draws | 1,000,000 (D3D12's max). Scripted repro: 1945 errors and 9/600 frames without the player before, 0 after |
| Nov 1 | Texel res 256 to 320 | One res change hit the SAMPLERS heap | `max_sampler_descriptors` 2048 |
| Dec 2, Band Light v2 | A third viewport per probe face (\~42 more); 1x1 copies existed even with it off | Black and garbled frames after a few minutes; 124 MB log with \~700k errors; sky smeared over walls, a doubled moon | The unlit luminance rides in the depth viewport's spare G channel: **zero extra viewports** |

![The Dec 2 playtest dumps: a doubled moon, a black frame, sky drawn over the walls](images/descriptor-heap-dumps.png)

Three of my F7 dumps from the Dec 2 Band Light v2 playtest, 26 seconds apart. Draws that lost their textures produced each of these.

**Why it works:** the GPU keeps a fixed-size table of slots for the textures being drawn, and every extra render view takes more of them. When the table fills, draws quietly lose their textures: black frames, missing objects. A bigger table only delays that. Carrying the extra data inside a view that already existed needs no new slots at all.

**Lesson.** The first three fixes raised a limit. The fourth removed the cause. A Godot forum thread showed the same failure from many SubViewports, and Godot's descriptor pooling still grows with viewport count. So raising the cap again would not have held. The Dec 2 plan also corrected an earlier claim: Band Light off was *not* "untouched", because its 1x1 viewports still existed.

### 4. Ghost pillars and the crossfade (Nov 1 to 3, then deleted Nov 30)

**Symptom.** Blur and double edges beside pillars, and a pillar "appearing in the wrong spot for a moment". It was worst when running circles and cleared when standing still.

**Cause, found over four rounds:** every pillar dump was mid-crossfade. Running round a pillar crosses a 2 m cell every \~0.4 s. The old probe, 2 m away, sees the pillar from a very different angle, and the dither mix shows two offset copies.

**What was tried:**

1. `probe_crossfade_near` 3 m: skip the crossfade for geometry near the camera. It hid the ghost but made a hard cut.
2. Raised to 5 m, then 8 m, as more ghosting showed.
3. Root causes found by measurement instead: near geometry used the stale probe while the fade waited; the snapped probe often sat *inside* the pillar; probes splatted from where their cameras had just moved, a frame ahead of the capture. Eye share of the frame on probe moves: 51% to 4%.
4. Nov 3: the old probe now drops out wherever the current probe sees past its texel. `probe_crossfade_near` went to 0. Biggest single-frame change at my pose: 14.0% to 3.0%, spread over 17 frames.
5. Nov 30 audit: the setting, uniform and shader branch were deleted as dead code.

**Why it works:** the old and new probes stand 2 m apart, so near a pillar they see it from very different angles. Blending them during the crossfade shows two copies side by side. Letting the new probe take over wherever it sees clearly, instead of blending, leaves one copy.

**Lesson.** The distance threshold was turned up three times to hide a symptom. The fix came from measuring which probe drew each pixel (the F6 probe-source view), not from a bigger threshold.

### 5. "I am a light source": shading that depended on the view (Nov 26)

The brief said shading in the capture is camera-independent. Four bugs in one evening on the testbed showed where it wasn't.

| Dump | Symptom | Cause | Fix |
| --- | --- | --- | --- |
| 21-00-37 | A curved lighter region on flat walls; a disc that grows and shrinks | Volumetric fog captured per probe, by distance from *that* probe; posterize turned it into a ring around each probe | No fog in captures. The splat shader fogs from the camera |
| 21-28-20 | Big lighter discs following the player | Camera fog applied *before* posterize: a slow gradient across a wall on a band edge | Fog after posterize |
| 21-36-24 | The far end of a wall lighter; lighting dissolves 1.5 s after a cell step | Godot's Burley diffuse changes with view angle, so each probe captured the wall at a different brightness | Lambert diffuse in matte copies. Crossfade 1.5 s to 0.5 s |
| 21-47-17 | "I am a light source": a lighter spot on the wall that follows the player | Fog darkened the wall by \~1 of 255 levels; 8-bit rounding made a round step (37 to 38) | One 8-bit step of ordered dither after fog |

**Why it works:** each probe captures the walls from its own spot. If anything in that capture depends on where the probe stood (fog by distance, shading by angle, rounding), the colour changes whenever the probe moves, and it reads as a light following you. Each fix either moved that effect out of the capture or made it the same from every spot.

**Lesson.** Each fix exposed the next layer. Every one came from the same check: does this pixel's colour depend on where it was captured from?

## Process lessons

The bug-fixing method in my global `CLAUDE.md` came out of this project. It was written on Dec 2, in the middle of the rock-stripe bug, after weeks of fixes that landed at the wrong layer.

1. **Diagnose before fixing.** The torch-pool bug got three renderer fixes before anyone measured lightness across the tile edge. That one measurement killed the height, shadow and UV theories in a single run. I had to ask for it: "We need to diagnose the issue than look into the solution."
2. **Toggle one system at a time.** On the rocks, six on/off runs named the cause (`albedo_bands`) and ruled out dither and shadows before any code changed. The same loop then caught two wrong guesses in rounds 2 and 3.
3. **Research the actual problem.** A pasted web answer was about texture splatting on terrain, a different technique with the same name. Useful research came from searching the measured cause (posterize of albedo x light) and reading the reference renderer's code: 32 bands, no dither.
4. **Fix the cause, not the limit.** The descriptor heap was raised three times before the fourth fix removed the extra viewports. `probe_crossfade_near` was raised three times before measurement found why the probes disagreed.
5. **Evidence comes from the player's own pose.** Almost every fix began with an F7 dump: screen, camera pose and every probe face. Scratch scripts replayed the pose, and the F6 probe-source view showed which probe drew each pixel. Fixes were judged by numbers: share of pixels changed, eye-filled share, ms per frame.
6. **A fix that breaks a working system isn't a fix.** Light rings and Band Light v1 each fixed the pools and changed 19-66% of the image. My bar became "get the bands connected without adding texture glitches to working systems." Band Light v2 ships off by default until it clears that bar.
7. **Build a safety net before the next big change.** On Nov 30 I said "any major change causes great influx in bugs." The audit found the code wasn't broken, but the checks were manual and the logic was tangled. It added `tests/run_all.sh` (one command, ALL PASS or what failed), committed look baselines that fail above 2% changed pixels, one shared mover rule, and a split `_process`. Every later change ran the suite before and after.
8. **Real games find what the test scene can't.** The courtyard never had a gun overlay, physics interpolation, a GridMap, a car moved by a child node or a 20 m/s camera. Each Kenney kit broke a different assumption within hours.
9. **Write down what was tried, including failures.** `compatibility.md` logs symptom, cause, fix and side for every player-visible bug, and `status.md` lists each rejected approach with its numbers. That's why this case study could be written at all.
10. **Watch for the editor.** On Nov 1 I had two Godot editors open, and one saved a stale `player.gd` over the file while Claude was editing it. The jump tuning was lost; Claude restored it from its own earlier copy. It's now a standing rule: check that Godot isn't running before big edits.

One honest caution: several "fixed" rows were confirmed only by scripted replays, not by hand play. The record marks those ("not hand-played", "awaiting replay").

## Appendix

The long tables behind the story: the timeline, the approaches I dropped, every logged issue, the limitations still open, and the sources.

### A. Timeline by phase

The project moved through seven phases. Each one began when the last one hit a problem it couldn't solve where it was. Rows run oldest first, so they read as a story.

| Dates | Phase | Where | What happened |
| --- | --- | --- | --- |
| Oct 31 to Nov 1 | Sandbox build-out | Shatter-the-Texel-Ring | Phases 1 to 9 in two days: souls-like controller, boss, courtyard, pixel look v1, tuning panel, texel splatting, characters, crossfade + eye probe, juice. First commit was made only after a test script deleted the project's root files (recovered with winfr) |
| Nov 1 to 3 | Bug hunt in the courtyard | Sandbox | About 25 fixes driven by my F7 dumps: descriptor heap, pillar ghosting, black smear, sky streaks, star lines, flame halos on walls, colonnade smear. Two code audits. Gameplay stripped to a visual-only baseline |
| Nov 3 | Plugin split | texel-splatting-plugin | Renderer moved into an addon: one `TexelRenderer` node, layers 21-32 reserved. Tested the same day in Kenney's FPS, platformer and racing kits |
| Nov 3 | Real games break the assumptions | 3 Kenney test games | Gun overlay painted the world over the screen; movers frozen into the world; physics interpolation doubled; racing at 33-45 fps from capture cost |
| Nov 24 | Sponza | texel-test-sponza | 32 commits in one day: old probe splatted from the wrong spot, stepped flicker, far probe, prop probes, the texel redefined three times |
| Nov 26 to Dec 2 | Lighting | Plugin demo + testbed | Fog and diffuse made view-independent. Torch pools break at dirt tiles: light rings, Band Light v1, 16/32 bands, relative bands, Band Light v2 |
| Nov 30 to Dec 1 | Audit and safety net | Plugin | Me: "any major change causes great influx in bugs". `run_all.sh`, look baselines, one mover rule, `_process` split |
| Dec 2 to 3 | Polish and name | Plugin | Rock stripes fixed in three rounds. Named Graze. Sight distance 200 m. Docs gathered into `docs/` and pushed |

Nov 4 to 23 has no commits: the work paused between the plugin split and Sponza.

### B. What was abandoned and why

Thirteen approaches were built or tested and then dropped. Six shipped to master first. Most failed for the same reason: they fixed one spot and changed the look everywhere else.

| Approach | Lived | Why it went | Commit / source |
| --- | --- | --- | --- |
| Light rings in world materials (`light_bands`) | Nov 26 to 30 | Two extra colour cuts on top of the final posterize; rings pumped with flicker; 19-44% of pixels changed vs before | c803238, removed ff237fa |
| Posterized albedo in materials | Nov 26 to 30 | Flattened texture detail in lit areas; added to the double cut above | removed ff237fa |
| Band Light v1 | Nov 30, hours | Unlit capture at 1 sample vs 3x3 lit: doubled edges, speckle; full-res fix cost +1.4 GB and +1.5 ms | 7551687, reverted 1d93231 |
| PROBE texel mode (F8) | Nov 24, hours | Texel size jumped up to 5x at cell changes | 6131277, removed 6f83072 |
| World texels sized by camera distance | Nov 24, hours | Squares snapped to half size as you walked closer | replaced 2567a25 |
| `probe_crossfade_near` | Nov 1 to 30 | Hid ghosting with a hard cut; real causes fixed elsewhere | deleted 40f3326 |
| 32 posterize bands | Dec 2 | Lost the pixel look; texture glitches | status.md lim. 13 |
| 16 posterize bands | Dec 2 | Didn't fix the pools; new visual bugs | status.md lim. 13 |
| Relative bands | Dec 1 | Floor smeared and dappled | `.captures/relative_bands.patch` |
| 1 m probe cells | Nov 24 | Sponza 9 to 14 ms walking, 37 ms spikes | status.md |
| Probe Y rounded to the nearest step | Nov 26 | More eye-filled area: a probe below the eye sees floors at grazing angles | status.md |
| Moving lights on a 3-face budget or at flicker steps | Nov 26 | A straight seam where the 4th face kept the old light; the pool lagged and snapped | compatibility.md |
| Gameplay (player, boss, combat, juice) | Oct 31 to Nov 3 | The sandbox's goal changed to a visual-only renderer baseline | ad3b204 |

My own rule came out of this list: a fix that adds texture glitches to working systems is not a fix. It's why Band Light v2 ships switched off.

### C. Issue ledger

Every renderer issue on record: 82 rows, oldest first. Gameplay-only fixes from the sandbox (knockback, hitstop, controls) are left out. Ref is a commit hash in my private repos (not a public link), or the doc that logs it: NOTES = `docs/history/NOTES.md`, compat = `docs/compatibility.md`.

| # | Date | Where | Symptom | Cause, then fix | Ref |
| --- | --- | --- | --- | --- | --- |
| 1 | Nov 1 | Sandbox | Descriptor-heap error spam | 12 probe viewports with SDFGI/fog; heap 262144 | NOTES Phase 6 |
| 2 | Nov 1 | Sandbox | Characters near-black | Cameras skip lights not on their layers; lights get layer 4 | NOTES Phase 7 |
| 3 | Nov 1 | Sandbox | Test script deleted the project's root files | Empty path = project folder; cleanup limited to dumps; recovered, repo created | a10a9a8 |
| 4 | Nov 1 | Sandbox | Camera snapped onto the player's head | Spring arm hit characters; excluded | 73b6b07 |
| 5 | Nov 1 | Sandbox | Player vanished mid-fight, lag | 36 viewports filled the heap in \~20 s; heap 1,000,000 | 0bacbb8 |
| 6 | Nov 1 | Sandbox | Floor see-through when looking up | Probe snapped inside the floor; Y to cell centres | 73b6b07 |
| 7 | Nov 1 | Sandbox | Dark floor looking up or diagonally | Outline marked grazing floors as edges; plane-aware test | 4f134dd |
| 8 | Nov 1 | Sandbox | Stretched floor texels at low views | Probe below the eye; snap up | e9e5516 |
| 9 | Nov 1 | Sandbox | Blur beside pillars | Crossfade double image; near-skip (later deleted) | e88fd25 |
| 10 | Nov 1 | Sandbox | Blur while circling a pillar | Stale probe in fade delay, probe inside pillar, splat a frame ahead; visible cell + capture spot | NOTES |
| 11 | Nov 1 | Sandbox | Glitchy cuts near torches | Torch models cast shadows; off | e88fd25 |
| 12 | Nov 1 | Sandbox | "Out of focus" patches | Eye probe res 96; 192 | NOTES |
| 13 | Nov 1 | Sandbox | Stale probe from 24 m back while sprinting | Old probe kept only within 1.6 cells | NOTES |
| 14 | Nov 1 | Sandbox | Ground blurry and messy | One sample per texel; 2x supersample | ea4074a |
| 15 | Nov 1 | Sandbox | Moon smeared down a wall | Stretched sky depth set per corner; per texel | f942077 |
| 16 | Nov 1 | Sandbox | Far away noisy, too few pixels | Far dither fade; res 320, 3x supersample | f942077 |
| 17 | Nov 1 | Sandbox | Sampler heap full on a res change | `max_sampler_descriptors` 2048 | NOTES |
| 18 | Nov 1 | Sandbox | Double pillar edges | Grid and eye each outlined their own silhouette; EDGE\_BIAS | e88fd25 |
| 19 | Nov 1 | Sandbox | Small edge artifacts on pillars | Ink lines from the final screen depth | f942077 |
| 20 | Nov 2 | Sandbox | Smear under the colonnade roof | Probe inside the roof slab; sphere sweep | d056479 |
| 21 | Nov 2 | Sandbox | One-texel lines at the roof edge | View-blocker colliders on physics layer 2 | 64cabff |
| 22 | Nov 2 | Sandbox | Pillar-coloured line across a ceiling | 3x3 average mixed in foreground; centre sample at breaks | 8de5b31 |
| 23 | Nov 2 | Sandbox | Dither checker on detailed pillars | Detail-aware dither | 353afed |
| 24 | Nov 2 | Sandbox | Black smear on pillar edges | Main view drew last frame's captures; drawn last now | b1a26f2 |
| 25 | Nov 2 | Sandbox | Grey lines along silhouettes | Stars on stretched sky texels; darkest neighbour | 562f068 |
| 26 | Nov 2 | Sandbox | Boss's top cut off up close | Crop offset slid off screen; clamped | f4023a9 |
| 27 | Nov 2 | Sandbox | Orange halos traced on walls | Glow ran inside captures; removed | 4b47ae5 |
| 28 | Nov 2 | Sandbox | No flame halo after that | HDR glow sources only the main view sees | 115bd6d |
| 29 | Nov 3 | Sandbox | Pillar sides as long stripes; jump at cell change | Grazing faces to the eye; per-pixel crossfade | d4c8c7f |
| 30 | Nov 3 | Sandbox | Flickering lantern-shaped patch | Eye showed flicker, grid froze it; steady light | 6774b73 |
| 31 | Nov 3 | Sandbox | Sword decor broken into dashes | `joined()` bridged a curved silhouette; 3-texel rule | 6774b73 |
| 32 | Nov 3 | FPS | Giant copy of the world over the screen | Gun camera saw layer 2; renderer layers 21-32 | 06e3a9e |
| 33 | Nov 3 | FPS | Enemies, clouds, sparks frozen | Movers baked into probes; `texel_dynamic` (game side) | compat |
| 34 | Nov 3 | FPS | Daytime scene turned night | Mood wrote its preset; `drive_environment` off | 06e3a9e |
| 35 | Nov 3 | FPS | Thin lines on cube-face borders | Outline read off-image; SSAO/SSIL/SSR out of captures | 27a06c3, a1af223 |
| 36 | Nov 3 | FPS | Gun stays full-res | Own SubViewport, left alone; game-side shrink | compat |
| 37 | Nov 3 | Platformer | Broken bricks and coins stay visible | No runtime re-capture; added | 6a5fb87 |
| 38 | Nov 3 | Platformer | Coins, platforms, clouds frozen | Movers not tagged (later found automatically) | compat |
| 39 | Nov 3 | Platformer | Pixels twice as chunky | 40° FOV; by design | compat |
| 40 | Nov 3 | Platformer | Edges lag and ghost when moving | Raw camera + double interpolation; interpolated transform | 0714050 |
| 41 | Nov 3 | Racing | Car frozen into the world | Visuals under a scripted Node3D; movers found by themselves | 9be3b21 |
| 42 | Nov 3 | Racing | Crates moved by physics | Bodies moved by physics count as movers | 9be3b21 |
| 43 | Nov 3 | Racing | Shiny track | GridMap missed by the matte pass | 9be3b21 |
| 44 | Nov 3 | Racing | 33-45 fps driving | 30-frame settle every cell; 4 frames, split captures | 7d7606f |
| 45 | Nov 3 | Racing | Probe hops between heights | Camera sway; cell hysteresis | 7d7606f |
| 46 | Nov 3 | Racing | Doubled curb edges | Fade never finished; speed-capped | 7d7606f |
| 47 | Nov 3 | Racing | Car drawn by the world probes | Script moved a child; direct children watched | 1108b92 |
| 48 | Nov 24 | Platformer | Clouds drawn over bricks | Alpha movers wrote no depth; depth pre-pass | b40ee52 |
| 49 | Nov 24 | Platformer | Bricks change shape at cell changes | 18 m/s orbit; accepted | compat |
| 50 | Nov 24 | FPS | Dither turned at cube-face borders | Each face's own lattice; head-on face's lattice | d696b1e |
| 51 | Nov 24 | Demo | Braziers only flickered in eye patches | Grid froze flicker; faces in view re-capture | c941e04 |
| 52 | Nov 24 | Demo | 20 ms frame after start | Faces made buffers on first view; warm-up | b18a408 |
| 53 | Nov 24 | Sponza | Lion relief standing on the floor | Old probe splatted from the wrong spot | 73ff13e |
| 54 | Nov 24 | Sponza | Torch flicker 9-12 ms | Every face every frame; stepped at 12 Hz, 3 faces a frame | 4d56285 |
| 55 | Nov 24 | Sponza | Bricks in high res at some angles | Eye texels finer than grid; one colour per grid texel | 353b999 |
| 56 | Nov 24 | Sponza | Basin 19 m away changes shading | Re-sampled each cell; far probe | cb03d43 |
| 57 | Nov 24 | Sponza | Round window flips shading | Hysteresis skipped; probe kept | d4780f4 |
| 58 | Nov 24 | Sponza | Cell change like a lens refocusing | Texel size per probe; world texels | 48516a5 |
| 59 | Nov 24 | Sponza | Texels snap walking to a wall | Distance-sized squares; one size | 2567a25 |
| 60 | Nov 24 | Sponza | Still shifts each cell change | Detail, shine, Bayer per probe; `texel_mode` A/B | 6131277 |
| 61 | Nov 24 | Sponza | 5 cm step plays the whole fade | Fade by time; fade by travel | 5177a6d |
| 62 | Nov 24 | Sponza | Switch point differs in vs out | 0.25-cell hysteresis; 0.03 sideways | 69aea1b |
| 63 | Nov 24 | Sponza | Glitch at 16 m/s | Fade started after capture delay; counts from crossing | ff2476f |
| 64 | Nov 24 | Sponza | Flicker sprinting at walls | Old probe 4 frames; new captures every frame | a3bf62e |
| 65 | Nov 24 | Sponza | Slight flicker remains | Probe texel size jumps; world texels only | 6f83072 |
| 66 | Nov 24 | Demo | Smear behind the rubble | Rock hid world from probe; prop probe pair | 429ca59 |
| 67 | Nov 24 | Demo | Props rendered black | Prop cameras saw no lights; lights on CAPTURE\_POST | 269bb08 |
| 68 | Nov 24 | Demo | Flicker at the rock's base | Shadows culled with the prop; shadow twins | 7d8e8f0 |
| 69 | Nov 24 | Demo | Dotted curve on the alcove wall | Edge colour in box filter; centre sample at breaks | e7bcd3d |
| 70 | Nov 26 | Demo | Arch underside eye-filled, shimmers | Probe 1 m above eye; 0.5 m | d3fcc4a |
| 71 | Nov 26 | Testbed | Curved lighter regions on walls | Fog captured per probe; fog from camera | 5335394 |
| 72 | Nov 26 | Testbed | Discs following the player | Fog before posterize; after | 95513ee |
| 73 | Nov 26 | Testbed | Wall brighter at one end; fade dissolves | Burley diffuse; Lambert | 26f7ec8 |
| 74 | Nov 26 | Testbed | "I am a light source" | 8-bit rounding of fog; one-step dither | 8993ba9 |
| 75 | Nov 26 | Demo | Hand torch lit only characters | Light moved to character layer; moving lights | 8d7aae4 |
| 76 | Nov 26 | Demo | Torch pools break at dirt tiles | Posterize of albedo x light; light rings (removed) | 02cfeb8 |
| 77 | Nov 30 | Demo | Streaks on the stair side | Texture at a band edge; posterized albedo (removed) | c803238 |
| 78 | Nov 30 | Demo | Rings pump while standing still | Rounded brightness; rounded falloff (removed) | 2dbe061 |
| 79 | Nov 30 | Demo | "Lighting has gotten worse and worse" | Three stacked colour cuts; rings removed | ff237fa |
| 80 | Nov 30 | Demo | Doubled cracks, speckle, balusters gone | Band Light v1 sampling mismatch; reverted | 1d93231 |
| 81 | Dec 2 | Demo | Black, garbled frames with torch | Band Light v2 viewports filled heap; luma in depth G | 93e1e34 |
| 82 | Dec 2 | Demo | Horizontal stripes on rocks | Rock luma on albedo step; averaged, ramped step | 93e1e34 |

### D. Known limitations still open

`docs/status.md` (Nov 26, updated Dec 2) lists 13 limitations. Most are the price of the design: 2 m cells, a probe that is never exactly at the eye, and bands cut after lighting.

| # | Limitation | Why it stays |
| --- | --- | --- |
| 1 | Arch and doorway undersides partly eye-filled; can shimmer | Probe sits up to 0.5 m above the eye. Eye share at the doorway 14% to 9% after the 0.5 m step |
| 2 | Sideways disocclusion | Inherent with 2 m cells; 1 m cells cost 9 to 14 ms |
| 3 | Props added after `prop_layers` get no shadow twin | `shortcut:` in `_shadow_twins` |
| 4 | Moving lights cost \~+5 ms while they move | Every face in view re-captures; partial updates made seams or lag |
| 5 | See-through bodies spawned while on aren't picked up | `shortcut:` in `mood.gd` |
| 6 | A rare faint dot at a doorway edge | Box filter's depth-break test uses the quad's texel |
| 7 | Seam where the far probe takes over (\~12 m) | Two probes meet there |
| 8 | Hard band edges beyond \~6 m (a flickering disc on a wall) | Dither cells under 2 px fade out; left as is |
| 9 | Occasional 14-21 ms frames in the demo chase | Not investigated |
| 10 | Kenney games and Sponza don't set `prop_layers` | Not needed yet |
| 11 | Probe sweep still tolerates some spots per level | Listed in `probe_sweep_check.gd` |
| 12 | Splat fog is plain distance fog | No lit fog, height fog or sun scatter |
| 13 | Torch pools break at colour changes (with Band Light off); +2.6 GB video memory with it on | Band Light v2 fixes the pools but ships off until the memory is cut |

The Kenney games (FPS, platformer, racing) are no longer synced or tested. They still run an older copy of the addon under its old name.

### E. Sources and gaps

This study was built from these files, all read-only. Paths are inside my project folders; the repos are private.

| Source | Covers | Where |
| --- | --- | --- |
| Project brief + handoff kit | The original plan, Oct 31 | `texel-splatting-plugin/docs/history/PROJECT_BRIEF.md`, `Pixel Boss Sandbox — Agent Handoff Kit.md` |
| Sandbox handoff log | \~35 dated entries, Oct 31 to Nov 3 | `texel-splatting-plugin/docs/history/NOTES.md` |
| Sandbox git | 38 commits | `Shatter-the-Texel-Ring/shatter-the-texel-ring/` |
| Plugin git | 73 commits, Nov 3 to Dec 2 | `texel-splatting-plugin/` (plus sync commits in the 4 `texel-test-*` / `texel-fps-test` repos) |
| Compatibility log | Symptom / cause / fix per game | `texel-splatting-plugin/docs/compatibility.md` |
| Status + known limitations | Design, costs, rejected approaches | `texel-splatting-plugin/docs/status.md` |
| Session transcripts | Dec 1 to 3, 5 sessions | Claude Code session logs (local, not published) |
| Plans | Audit follow-up, Band Light v2 crash, torch-pool bands, sight distance, naming | Claude Code plan files (local, not published) |
| Evidence captures | A/B screenshots and scratch scripts (git-ignored) | `texel-splatting-plugin/.captures/` (1,255 files), `texel-test-sponza/.captures/` |
| Technique explainer | How texel splatting works | `texel-splatting-plugin/docs/Texel Splatting, Inside Out.html` |
| Reference paper and code | Ebert 2026 | [arXiv 2603.14587](https://arxiv.org/abs/2603.14587), [github.com/dylanebert/texel-splatting](https://github.com/dylanebert/texel-splatting) |

**Gaps in the record:**

- The Claude Code transcripts from Oct 31 to Nov 30 are gone. That stretch is told from git, `NOTES.md` and `compatibility.md`, which record outcomes and measurements but not every abandoned idea.
- No commits exist between Nov 4 and Nov 23.
- Two sessions (Dec 1 and Dec 2) ran out of context and were continued from summaries. Details from before the summary come from the summary, not the verbatim exchange.
