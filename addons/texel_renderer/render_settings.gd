extends Resource
class_name RenderSettings
# Every visual tunable. One shared instance, RenderSettings.active(), is read every frame by
# the render scripts. Which file: the TexelRenderer node's `settings`, else the project setting
# texel_renderer/settings, else the addon's default_settings.tres. Give each game its own copy
# (duplicate default_settings.tres into the game) so addon updates don't overwrite its tuning.

const DEFAULT_PATH := "res://addons/texel_renderer/default_settings.tres"
const PROJECT_SETTING := "texel_renderer/settings"
static var _active: RenderSettings

static func active() -> RenderSettings:
	if _active == null:
		_active = load(ProjectSettings.get_setting(PROJECT_SETTING, DEFAULT_PATH))
	return _active

# Called by TexelRenderer before it builds the render nodes (they grab active() when created).
static func use(s: RenderSettings) -> void:
	_active = s

static var _clock_frame := -1
static var _clock := 0.0

# The flicker clock in seconds: real time (hitstop doesn't freeze the flames), stepped at
# flicker_step_fps, one value all frame long. mood.gd sets the brazier lights from it; probe_rig.gd
# re-captures the faces in view when it moves.
func flicker_time() -> float:
	var f := Engine.get_process_frames()
	if f != _clock_frame:
		_clock_frame = f
		_clock = Time.get_ticks_msec() / 1000.0
	return floorf(_clock * flicker_step_fps) / flicker_step_fps if flicker_step_fps > 0 else _clock

@export_group("Pixels")
@export var internal_resolution := Vector2i(320, 180)
@export_range(2, 16) var posterize_bands := 8
# Splat only. On: the bands cut the light, not the lit colour (light = capture / unlit surface
# colour, then times that colour again), so a torch's pool keeps one outline across surfaces of
# different colours and texture detail keeps its own shades. Off: the lit colour is cut, so a darker
# surface (a dirt tile) needs more light for each band and the pool's rings jump at its edge.
# Needs the world environment's tonemap to be Linear, Reinhard, Filmic or ACES (AgX: as off). Costs
# an unlit capture per probe face when the probe moves or the world changes.
# On by default: off, a torch pool breaks apart at every change of surface colour. Turn it off
# on GPUs with little video memory (about +2.6 GB).
@export var band_light := true
# Band Light: the surface colour's own lightness in this many steps, fixed to the texture (flat
# areas, like the lit-colour bands gave). 0 = full texture detail.
@export_range(0, 32) var albedo_bands := 8
@export_range(0.0, 2.0) var dither_strength := 0.5
# Splat only. Dither fades out where neighbouring texels differ by more than this many bands
# (texture/shape detail: dither there is just speckle). 0 = off.
@export_range(0.0, 2.0) var dither_detail_cutoff := 0.5
@export_range(0.0, 1.0) var outline_strength := 0.6
@export_range(0.01, 1.0) var outline_depth_threshold := 0.08   # relative depth jump
@export_range(0.05, 2.0) var outline_normal_threshold := 0.6
@export var use_palette_lut := false
@export var palette_lut: Texture2D   # Nx1 strip of colours (e.g. a Lospec palette PNG)

@export_group("Exposure + glow")
@export_range(0.1, 4.0) var exposure := 1.0
@export_range(0.0, 4.0) var glow_intensity := 0.8
@export_range(0.0, 2.0) var glow_strength := 1.0
# Splat mode: HDR boost drawn on each brazier/torch flame so only flames bloom (0 = no flame glow).
@export_range(0.0, 8.0) var flame_glow := 2.0

@export_group("Ambient + sky")
# On: mood.gd writes ambient, exposure, glow, fog, SDFGI, the sky shader and a DirectionalLight3D
# named "Moon" from the values below, every frame (the night preset). Off: the game's own
# Environment and lights are left alone.
@export var drive_environment := false
@export var ambient_color := Color(0.16, 0.14, 0.32)
@export_range(0.0, 2.0) var ambient_energy := 0.35
@export var sky_top_color := Color(0.01, 0.01, 0.04)
@export var sky_horizon_color := Color(0.07, 0.05, 0.14)
@export_range(0.0, 0.05) var star_density := 0.006
@export_range(1.0, 20.0) var moon_size := 6.0   # degrees
# Static world shine (light highlights + sky reflections) and Burley diffuse. Off: the world is matte
# and Lambert (lighting doesn't depend on the view angle); the probes capture view-dependent shading
# as seen from where the probe sits, so it jumped at every probe move (the wall got 3.5% brighter or
# darker) and walls brightened at grazing angles. Characters keep theirs either way.
@export var world_specular := false

@export_group("Moon")
@export var moon_color := Color(0.6, 0.68, 1.0)
@export_range(0.0, 3.0) var moon_energy := 0.5
@export_range(-89.0, -5.0) var moon_pitch := -30.0
@export_range(-180.0, 180.0) var moon_yaw := 35.0

@export_group("Braziers")
@export var brazier_color := Color("ff8a3c")
@export_range(0.0, 10.0) var brazier_energy := 2.5
@export_range(2.0, 15.0) var brazier_range := 8.0
# Splat: while > 0 (or flicker_hue > 0) and the level has braziers, the grid probes re-capture the
# faces in view at each flicker step (see flicker_step_fps). 0 = steady light, no extra captures.
# Each step moves the edges between posterize bands in a torch's light: at 0.25, 4-12% of the
# screen near a torch changed while standing still; at 0.1, 3-6%.
@export_range(0.0, 1.0) var flicker_amount := 0.2
@export_range(0.0, 20.0) var flicker_speed := 6.0
@export_range(0.0, 0.1) var flicker_hue := 0.02
# Flicker steps this many times a second (0 = every frame). In Splat each step re-captures the probe
# faces in view, so fewer steps cost less (12 = the character animation stepping, anim_step_fps).
@export_range(0, 60) var flicker_step_fps := 12

@export_group("Fog + GI")
# Volumetric fog (Drive Environment). Splat: the probes capture without fog and the splats are
# fogged by distance from the camera (colour = fog_color x 0.15, exponential, after posterize, no lit fog around lights).
@export_range(0.0, 0.1) var fog_density := 0.015
@export var fog_color := Color(0.25, 0.25, 0.4)
@export var sdfgi_enabled := true

@export_group("Time of day")
# 0 = dusk, 0.5 = night (the defaults above), 1 = deep night. apply_time_of_day() writes
# the blended palette into the vars above, so their sliders still tune on top of it.
@export_range(0.0, 1.0) var time_of_day := 0.5

@export_group("Texel splat")
enum RenderMode { PIXEL_V1, SPLAT }
# PIXEL_V1 = low-res screen + post (Phase 4). SPLAT = world drawn from a grid-snapped cube probe (Phase 6).
@export var render_mode := RenderMode.SPLAT
@export_range(64, 512, 32) var probe_texel_res := 320   # texels per cube face edge (lower = chunkier)
# Colour captures render at res * this and average each block into one texel (anti-aliasing:
# thin floor grout lines stop breaking into dashes and specks). 1 = one raw sample per texel.
@export_range(1, 4) var probe_supersample := 3
@export_range(0.5, 8.0) var probe_cell_size := 2.0      # metres; the probe moves in these steps
# Vertical step. The probe snaps UP to the next multiple above the camera (never below it,
# never in the floor): a probe below the eye sees the floor flatter than the eye and its
# texels look stretched, worst in diagonal views. 0.5 keeps it within 0.5 m of the eye, so it
# still sees arch undersides and doorway sides (1 m left more of them to the eye probe).
@export_range(0.25, 4.0) var probe_cell_height := 0.5
@export_range(1.0, 2.0) var probe_expand := 1.1         # quad size per texel, >1 closes cracks
# Probe far plane (sight distance); beyond it = sky. Settable from code at runtime: the captures store
# depth / this, so a change re-captures them. Volumetric fog stops thickening at its fog length (64 m
# default): raise that too or the edge to sky shows.
@export_range(10.0, 300.0) var probe_max_dist := 200.0:
	set(v):
		probe_max_dist = v
		emit_changed()
# Visual layers (of your 1-20) that hold props: rocks, rubble, foliage, barrels. Props get their own
# probe pair at the same spot, so a prop next to the probe no longer hides the walls and floor
# behind it from the world probes (the eye probe filled those holes, shimmering). Both pairs draw
# into one depth buffer, so on screen props still hide what's behind them. Costs a second grid
# probe pair's captures. 0 = no props.
@export_flags_3d_render var prop_layers := 0
# Metres from the camera. Dither and capture outlines fade out between these (far geometry has
# few texels, so dither + outlines turned it into speckle). End 0 = off.
@export_range(0.0, 100.0, 1.0) var far_fade_start := 15.0
@export_range(0.0, 150.0, 1.0) var far_fade_end := 45.0
# Silhouette lines drawn in the final view from the depth on screen, so they sit on the edge you
# see whichever probe drew it (probes see edges from up to ~1.5 m away and fringe there).
# Captures then only draw crease lines. Width = texels on EACH side of the edge.
@export var silhouette_outline := true
@export_range(0.5, 3.0, 0.25) var silhouette_width := 1.0
@export_range(0.0, 1.0) var silhouette_strength := 0.0   # off by default; 0.8 = bold ink edges
# Off: re-capture when the probe moves or a setting changes, plus the faces in view every frame while
# braziers flicker (flicker_amount/flicker_hue > 0). On: all faces every frame and characters cast
# shadows on the world (costs FPS).
@export var probe_capture_every_frame := false
# Phase 8. The old probe dithers out as the camera moves on after a cell change: done after
# probe_crossfade_distance metres of travel (at most half a cell, so it ends before the next
# change), or after probe_crossfade_time seconds standing still, whichever comes first. A fixed
# 0.4 s made a 5 cm step past a cell edge one fast jump; at full speed it looked right. Time 0 = hard cut.
# 0.5 (was 1.5): tapping across a cell edge and stopping showed the lighting slowly dissolving.
@export_range(0.0, 20.0, 0.1) var probe_crossfade_time := 0.5   # 8 s: still dissolving long after stopping
@export_range(0.1, 4.0, 0.1) var probe_crossfade_distance := 1.0
# Surfaces the grid probe sees this many times more edge-on than the camera (long stripes) are
# drawn by the eye probe instead. Lower = more eye (may shimmer a little), 0 = off.
@export_range(0.0, 6.0, 0.25) var grazing_eye_ratio := 2.5
# Eye probe: a cube probe exactly at the camera, captured every frame, that fills the holes
# the grid probe can't see (behind pillars). These spots may shimmer.
@export var eye_probe_enabled := true
# Same as probe_texel_res, so eye-filled spots aren't coarser ("out of focus") than the rest.
# Res barely costs anything (96 vs 192 measured the same); the cost is per viewport.
@export_range(32, 512, 16) var eye_probe_res := 320
# Far probe: geometry this far (metres) from the grid probe is drawn by a second probe that stays put
# until the camera is far_probe_reach away (or loses sight of it). The grid probe re-samples
# everything at each 2 m cell change, so small distant objects (a basin 16 m away is ~8 texels)
# changed shading at every step; the far probe re-samples them once per reach instead. 0 = off.
@export_range(0.0, 50.0, 1.0) var far_probe_start := 12.0
@export_range(4.0, 30.0, 1.0) var far_probe_reach := 8.0

@export_group("Characters")
# Visual pose updates per second (0 = smooth). Gameplay (hitboxes, i-frames, movement) never steps.
@export_range(0, 30) var anim_step_fps := 12
# Splat mode: size of a character pixel relative to a world texel on screen (1 = match).
@export_range(0.5, 4.0) var char_pixel_scale := 1.0
# Splat mode: camera-facing light that only lights characters, so they read against the night.
@export_range(0.0, 2.0) var char_fill_light := 0.5
# Splat mode: enemies farther than this from the camera (metres) get finer pixels, keeping the
# detail they have here. 7.5 ~ a close-up fight (target ~3 m from the camera). 0 = off.
@export_range(0.0, 30.0, 0.5) var char_detail_dist := 7.5
# Splat mode: characters cast shadows on the captured world. Forces probe capture every frame.
@export var char_shadows_on_world := false

@export_group("Camera")
# Walk-around objects (group "camera_see_through", see render/mood.gd) dither out near the camera
# (Godot distance fade, per rendering camera, so the probe captures at/near the camera see past
# them; no holes).
@export var see_through_camera := true
@export_range(0.5, 6.0, 0.25) var see_through_distance := 3.0   # metres: gone closer than this, solid 1 m further

@export_group("Debug")
enum DebugView { OFF, PROBE_SOURCE, HOLES, TEXEL_GRID }
# PROBE_SOURCE tints who drew each pixel: grid probe green, previous probe blue, prop probe orange
# (its previous one brown), far probe cyan, eye probe red, characters yellow. TEXEL_GRID draws each
# world texel as a checker square, so stretched texels show as long stripes. Any debug view shows
# uncovered pixels (holes) magenta. F6 cycles.
@export var debug_view := DebugView.OFF
@export var show_grid_probe := true
@export var show_prev_probe := true
@export var show_eye_probe := true
@export var show_characters := true
@export var debug_overlay := false   # probe/camera readout + probe origin markers (F7 dumps a snapshot)

const _DUSK := {
	ambient_color = Color(0.32, 0.22, 0.34), ambient_energy = 0.6,
	sky_top_color = Color(0.07, 0.07, 0.2), sky_horizon_color = Color(0.45, 0.2, 0.24),
	moon_color = Color(0.9, 0.8, 0.8), moon_energy = 0.3, moon_pitch = -10.0,
	fog_color = Color(0.42, 0.3, 0.4), fog_density = 0.02,
}
const _NIGHT := {   # = the defaults
	ambient_color = Color(0.16, 0.14, 0.32), ambient_energy = 0.35,
	sky_top_color = Color(0.01, 0.01, 0.04), sky_horizon_color = Color(0.07, 0.05, 0.14),
	moon_color = Color(0.6, 0.68, 1.0), moon_energy = 0.5, moon_pitch = -30.0,
	fog_color = Color(0.25, 0.25, 0.4), fog_density = 0.015,
}
const _DEEP := {
	ambient_color = Color(0.06, 0.06, 0.16), ambient_energy = 0.2,
	sky_top_color = Color(0.0, 0.0, 0.015), sky_horizon_color = Color(0.03, 0.02, 0.07),
	moon_color = Color(0.5, 0.58, 1.0), moon_energy = 0.35, moon_pitch = -55.0,
	fog_color = Color(0.12, 0.12, 0.22), fog_density = 0.01,
}

func apply_time_of_day() -> void:
	var a := _DUSK if time_of_day < 0.5 else _NIGHT
	var b := _NIGHT if time_of_day < 0.5 else _DEEP
	var t := fmod(time_of_day, 0.5) * 2.0 if time_of_day < 1.0 else 1.0
	for k in a:
		set(k, lerp(a[k], b[k], t))
