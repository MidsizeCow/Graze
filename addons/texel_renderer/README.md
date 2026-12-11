# Graze

Lazy texel splatting. (Folder `addons/texel_renderer/` and node `TexelRenderer` keep their old names.)

A stable 3D pixel-art look for Godot 4.7 (Forward+). The static world is drawn with texel splatting
(Ebert 2026, arXiv 2603.14587): it's captured into a low-res cube probe snapped to a world grid and
redrawn as world-space quads, so pixels don't crawl when the camera moves or turns. Characters and
anything else that moves are pixelated live and composited over it with correct depth.

## Install
1. Copy `addons/texel_renderer/` into your project (same path).
2. Project > Project Settings > Plugins: enable **Graze**. This also raises the D3D12
   descriptor heaps the probes need. It doesn't change your rendering driver.
3. Add a **TexelRenderer** node to each 3D level that should get the look, directly under the level root.
   Run. Remove the node and the level renders as before.

## Tuning
- Duplicate `default_settings.tres` into your project and assign it to the node's **Settings**
  (or set Project Settings > texel_renderer/settings). Addon updates then don't touch your values.
- In game: **F1** tuning panel (Save as defaults writes the active settings file), F4 slow-mo,
  F6 debug views, F7 snapshot dump to user://debug_dumps/. Turn the panel off with the node's
  **Debug Panel** toggle.
- **Drive Environment** (Ambient + sky): off keeps your Environment and lights. On applies the
  built-in night preset every frame (ambient, exposure, glow, fog, SDFGI, a `night_sky.gdshader`
  sky and a DirectionalLight3D named `Moon`).
- Render Mode (Texel splat): Splat = the stable look; PixelV1 = plain low-res screen + post, cheaper.
- Texels are squares fixed in the world (8 / Probe Texel Res metres), so they keep their size when
  the probe moves. **World Specular** (Ambient + sky) off keeps the static world matte (no shine,
  Lambert diffuse), so lighting doesn't change with the view angle or jump when the probe moves.
- **Band Light** (Pixels, Splat only, default on): the colour bands cut the light, not the lit
  colour, so a light's rings sit at the same distance on every surface and textures keep their
  shades. Needs the WorldEnvironment tonemap to be Linear, Reinhard, Filmic or ACES (AgX: as off).
  Costs about +1 ms while moving (an unlit capture per probe face, every frame for the eye probe).

## What your level must do
- **Moving things** are drawn live; everything else is static world, baked into the probes (which
  only re-capture when the probe moves), so an undetected mover freezes or smears. Found by
  themselves: anything under a CharacterBody3D, RigidBody3D or AnimatableBody3D, and any node with a
  script (or direct child of one) the first time it actually moves (it and everything under it from then on). Put the rest in
  group `texel_dynamic`, set in the scene, not in code at _ready: things moved by an AnimationPlayer
  or a parent without a script, and effects that animate in place (hit sparks, flipbook sprites).
- **Changing the static world**: static meshes added or removed at runtime (a placed building, a
  broken wall, a streamed chunk) and changes to the WorldEnvironment's Environment (a day cycle)
  re-capture the probes by themselves. For other changes (hiding a mesh, swapping a material,
  moving a static object) call `recapture()` on the TexelRenderer node.
- **Moving lights** (a torch in hand, a lantern on a cart): a light under a mover (found as above)
  keeps lighting the world. On each frame it moves or changes, the probes re-capture every face in
  view, so it costs ~+5 ms while it moves (testbed corridor, walking with a 6 m torch; 6.4 -> 11.9 ms)
  and nothing while it stands still. Keep its range short and its shadow off. Lights spawned later
  are picked up too. Demo: T on the fly camera.
- **Layers**: visual layers 1-20 are yours. The renderer uses 21-32. Your cameras and overlays
  should not see 21-32 (the node shows a warning if one does). What your current camera's cull
  mask shows on 1-20 is what the world probes capture.
- **Props** (rocks, rubble, foliage, barrels): put them on their own visual layer(s) and set
  `prop_layers` to those. They get their own probe pair, so a prop next to the probe no longer hides
  the world behind it (that area was filled by the shimmering eye probe). Walls, floors and big
  architecture stay on the other layers. ~+0.5-1.1 ms in the demo.
- **Camera**: whatever Camera3D is current in the root viewport. The renderer turns off root 3D and
  draws through its own camera, so your UI stays at native resolution. A gun/overlay view you render
  in your own SubViewport is left alone (pixelate it yourself with SubViewportContainer
  `stretch_shrink` + nearest filter).
- **Collision**: probe placement raycasts physics layers 1-2. Walls and floors need colliders.
- Optional: torches = OmniLight3D in group `brazier` with a child MeshInstance3D `Flame`, also when spawned later
  (flicker + flame glow). See-through = a StaticBody3D in group `camera_see_through` named
  `<visual>_col` next to its visual node; it dithers out near the camera.
- Group `enemies` gives up to 4 characters their own finer-pixel view at a distance.

## Cost
Measured on an RX 6800 XT at 1280x720 (vsync off): Splat ~5 ms/frame standing still and ~7 ms in a
20 m/s chase camera in the demo courtyard (props on, braziers flickering), worst frame ~9-13 ms;
PixelV1 ~1.5 ms. Khronos Sponza with 4 torches: 8.6-9.6 ms, worst ~14 ms.
Flickering braziers re-capture the probe faces in view at each flicker step (`flicker_step_fps`,
12 a second; `flicker_amount` and `flicker_hue` 0 turn that off). The far probe
(`far_probe_start`, 0 = off) costs ~0.5-1 ms. 60 probe viewports (84 with props) + the character views. Most of the
cost is per viewport rendered (shadows, fog, culling), not resolution: the eye probe only renders
the cube faces in view, and probe faces out of view aren't drawn. In long sessions on D3D12 the raised descriptor
heaps are required (the plugin sets them).
