class_name TexelLayers
# Visual layers. 1-20 belong to the game: whatever the game camera's cull mask shows there is the
# static world (baked into the probes). The renderer only uses 21-32. A game camera or overlay
# should not see 21-32, or it redraws renderer internals.

const GAME := 0xFFFFF               # layers 1-20
const SPLAT := 1 << 20              # 21: world splat quads (main view only)
const DEPTH := 1 << 21              # 22: linear-depth quad (depth cameras only)
const CHARACTERS := 1 << 22         # 23: moving things, drawn live by characters/character_layer.gd
const POST := 1 << 23               # 24: pixel_v1 outline quad (main view only)
const CAPTURE_POST := 1 << 24       # 25: outline quad in the probe colour captures
const COMPOSITE := 1 << 25          # 26: character composite quad (main view only)
const CHAR_OUTLINE := 1 << 26       # 27: outline quad in the character colour views
const GLOW := 1 << 27               # 28: flame glow sources (Splat main view only)
const ENEMY_VIEWS := 0xF << 28      # 29-32: one per enemy with its own finer-pixel view (4 max)
const ALL_CHARACTERS := CHARACTERS | ENEMY_VIEWS
