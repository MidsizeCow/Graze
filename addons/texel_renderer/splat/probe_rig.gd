extends Node
# Texel splatting for the static world (Ebert 2026, "Texel Splatting", arXiv 2603.14587).
# A probe at the camera position snapped to a world grid renders a low-res cubemap: per face
# a colour SubViewport (game layers + the capture outline quad) and a linear-depth SubViewport
# (game layers + the depth quad). Each face is drawn back as res*res world-space quads (one
# MultiMesh per face, TexelLayers.SPLAT). Faces are world-aligned (rotation stable) and the origin
# only moves in whole grid steps (translation stable), so world pixels don't crawl.
# Lighting, tonemap, fog and outlines happen in the capture; posterize + dither per
# texel in texel_splat.gdshader. The main view (pixel_v1.gd in Splat mode) sees the splats + characters. The captures see
# what the game camera sees on game layers 1-20 (TexelLayers), minus characters.
# Phase 8: two grid probes ping-pong. On a cell change the old one keeps its captures and
# Bayer-crossfades out while the new one fades in. An eye probe at the camera, captured every
# frame, sits slightly behind the grid splats and only shows through disocclusion holes.

var S: RenderSettings = RenderSettings.active()

const SPLAT_LAYER := TexelLayers.SPLAT
const DEPTH_LAYER := TexelLayers.DEPTH                # depth quad, only depth probe cameras
const CAPTURE_POST_LAYER := TexelLayers.CAPTURE_POST  # outline quad, only colour probe cameras
const CHARACTER_LAYER := TexelLayers.CHARACTERS
const ENEMY_LAYERS := TexelLayers.ENEMY_VIEWS         # per-enemy character views
var _world_mask := TexelLayers.GAME   # game layers the game camera shows: what the probes capture
const VIEW_MASK := 1 | 2           # physics: world + layer 2 "view blockers" (stairs, roof, decor; characters ignore them)
# Frames a probe keeps capturing after a change. Volumetric fog in the captures has temporal
# reprojection off, so it's complete in the first frame (with it on, the probe needed 30 frames of
# capture to converge, and a fast camera captured nonstop: 13 ms avg, 67 ms worst in the fog demo).
const SETTLE_FRAMES := 4   # > FADE_DELAY_FRAMES, so the fade still waits for the capture
# Hysteresis: a camera hovering at a cell boundary (a chase camera's height sway) kept flipping the
# probe between two cells. Stay until the camera is this far (in cells) past the boundary.
# Sideways only a sway's worth: 0.25 cell put the switch 1 m apart walking in vs out, so the same
# wall changed at different spots each way. Now the crossfade follows travel, a flip from a few cm
# of sway barely starts it anyway.
const CELL_HYSTERESIS := 0.03
const HEIGHT_HYSTERESIS := 0.25
const EYE_DEPTH_BIAS := 0.03   # eye splats 3% further back than the surface, so the grid wins ties
# All probe captures (and the character views, character_layer.gd) use capture_env: a copy of the
# world environment with SDFGI off: SDFGI is per viewport and
# cost ~1 ms per eye face (6 ms total), ~18 ms for the grid probes while moving. Glow is off too:
# it's a screen blur, so a flame's halo landed on the wall behind it in the capture and was splatted
# there, tracing the flame's outline on walls from the camera. pixel_v1.gd glows the final view.
# SSAO, SSIL and SSR are off for the same reason: screen-space effects only see one face, so they
# went wrong at every face border (SSAO darkened the last pixel row/column) and differed face to
# face, which showed the cube seams on walls and floors.
# Fog is off too: a capture fogs by distance from its probe, so the grid, previous and eye probes
# fogged one wall differently and posterize turned that into band edges circling each probe, which
# jumped at every cell change and where the eye probe took over. texel_splat.gdshader fogs by
# distance from the camera instead (fog_color / fog, set from the world environment below).
const CAPTURE_OFF := [&"sdfgi_enabled", &"glow_enabled", &"ssao_enabled", &"ssil_enabled", &"ssr_enabled",
		&"fog_enabled", &"volumetric_fog_enabled"]
# Everything else follows the world environment live (mood.gd's night preset, a game's day cycle):
# changed properties are copied each frame, and the grid probes re-capture.
var _env_props: Array[StringName] = []
var _env_last := {}
# The new probe is captured in two halves over two frames during a crossfade; the fade waits for both.
const FADE_DELAY_FRAMES := 2
# [forward, up] per face. Up must not be parallel to forward (+Y/-Y).
const FACES := [
	[Vector3.RIGHT, Vector3.UP], [Vector3.LEFT, Vector3.UP],
	[Vector3.UP, Vector3.BACK], [Vector3.DOWN, Vector3.FORWARD],
	[Vector3.BACK, Vector3.UP], [Vector3.FORWARD, Vector3.UP],
]

var origin := Vector3.INF   # current snapped probe position (INF = needs a capture)
var faces: Array = []       # current grid probe: 6 x {color, depth, cam_c, cam_d, mmi, mat}
var prev_faces: Array = []  # previous grid probe (fading out after a cell change)
var eye_faces: Array = []   # eye probe at the camera
var fade := 1.0             # crossfade progress, 1 = done (previous probe hidden)
var _probes: Array = []     # the two grid probes; faces/prev_faces swap between them
# Far probe (S.far_probe_start): a second pair for geometry far from the grid probe. It stays put
# while the camera is within far_probe_reach and can see it, so distant objects aren't re-sampled
# at every grid cell change (their few texels changed shading each 2 m step).
var far_faces: Array = []
var far_prev_faces: Array = []
var far_origin := Vector3.INF
var far_fade := 1.0
var _far_probes: Array = []
var _far_wait := 0
var _warm_far := true
# Prop probes (S.prop_layers): a pair at the grid probe's spot that captures only the props, while
# the grid pair captures the rest, so a prop next to the probe can't hide the world behind it (the
# eye probe filled those holes, shimmering). Swaps, captures and crossfades with the grid pair.
var prop_faces: Array = []
var prop_prev_faces: Array = []
var _prop_probes: Array = []
var _prop_mask := 0   # S.prop_layers on the layers the camera shows; 0 = no prop pair
var _res := 0
var _eye_res := 0
var _ss := 0
var _settle := 0
var _raw := Vector3.INF   # last snapped cell before the visibility nudge (for hysteresis)
var _last_cam := Vector3.INF
var _fade_travel := 0.0   # camera travel since the last cell change (crossfade)
var _fade_secs := 0.0
var _quads: Array[MeshInstance3D] = []
var _lights: Array[Node] = []
var _world_env: Environment
var capture_env: Environment   # null: the level has no WorldEnvironment
# Fog by distance from the camera, for texel_splat / char_composite (posterize.gdshaderinc
# apply_fog); the captures have none (CAPTURE_OFF). From the world environment each frame.
var fog_color := Vector3.ZERO   # linear
var fog := Vector3.ZERO         # density (0 = off), length (m; no more fog past it), sky amount
# The captures' tonemap, for the splat shader to undo before banding the light (band_light), which
# it can for linear, Reinhard, filmic and ACES. _band_light: banding light this frame.
var tonemap_mode := 0   # Environment.ToneMapper; linear without a WorldEnvironment
var tonemap_white := 1.0
var _band_light := false
# band_light on: the depth quad also writes the unlit luminance (depth_capture_alb.gdshader) and the
# depth viewports are res * ss like the colour. Off: today's depth quad at res.
var _alb_sized := false
var _depth_mats: Array[ShaderMaterial] = []   # [depth only, depth + unlit luminance]
# Volumetric fog's colour is its albedo lit by the scene; fitted to the demo's night preset (moon
# 0.5, fog density 0.015) against captures fogged by Godot: albedo x 0.15 (linear).
const VOLUMETRIC_FOG_LIGHT := 0.15
var _char_rids: Array[RID] = []   # line-of-sight rays ignore movers (they share layer 1); TexelRenderer keeps it

var level: Node   # the game level this renders (set by TexelRenderer; null = parent)

func _ready() -> void:
	if level == null:
		level = get_parent()
	add_to_group(&"texel_probe_rig")   # debug/visual_debug.gd finds it by this
	process_priority = 1000   # after the player camera has moved this frame
	S.changed.connect(request_capture)
	_lights = level.find_children("*", "Light3D", true, false)
	# A camera only uses lights (and fog volumes, decals, reflection probes) on layers it sees, and the
	# grid cameras skip the prop layers: a light on one (a lantern prop's) would be missing from the
	# world captures (the first prop pair, seeing only props, captured them unlit). Every probe
	# colour camera sees CAPTURE_POST: put all non-geometry on it.
	for v: VisualInstance3D in level.find_children("*", "VisualInstance3D", true, false):
		if not v is GeometryInstance3D:
			v.layers |= CAPTURE_POST_LAYER
	_ceiling_q.shape = SphereShape3D.new()
	_ceiling_q.shape.radius = 0.15
	_ceiling_q.collision_mask = VIEW_MASK
	_clear_q.shape = SphereShape3D.new()
	_clear_q.shape.radius = 0.1
	_clear_q.collision_mask = VIEW_MASK

	var depth_mat := ShaderMaterial.new()
	depth_mat.shader = load("res://addons/texel_renderer/shaders/depth_capture.gdshader")
	depth_mat.render_priority = 127   # after transparent VFX, which the character depth camera also sees
	var outline_mat := ShaderMaterial.new()
	outline_mat.shader = load("res://addons/texel_renderer/pixel_v1/outline.gdshader")
	outline_mat.render_priority = 127
	var depth_alb_mat := depth_mat.duplicate() as ShaderMaterial
	depth_alb_mat.shader = load("res://addons/texel_renderer/shaders/depth_capture_alb.gdshader")
	depth_alb_mat.render_priority = 126   # before the G outline below
	_depth_mats = [depth_mat, depth_alb_mat]
	var outline_g_mat := outline_mat.duplicate() as ShaderMaterial
	outline_g_mat.set_shader_parameter("g_only", true)
	# [depth, colour outline, band_light only: the same outline on the depth viewport's unlit luminance]
	_quads = [_fullscreen_quad(depth_mat, DEPTH_LAYER, 2.0), _fullscreen_quad(outline_mat, CAPTURE_POST_LAYER, 1.0),
			_fullscreen_quad(outline_g_mat, DEPTH_LAYER, 1.0)]

	_depth_env = Environment.new()   # defaults: clear colour, linear tonemap, no glow/fog/GI
	_probes = [_make_probe(), _make_probe()]
	faces = _probes[0]
	prev_faces = _probes[1]
	eye_faces = _make_probe()
	_far_probes = [_make_probe(), _make_probe()]
	far_faces = _far_probes[0]
	far_prev_faces = _far_probes[1]
	for f in _far_probes[0] + _far_probes[1]:
		f.mat.set_shader_parameter("layer", 1)
		f.mat.set_shader_parameter("agree_test", false)
	_prop_probes = [_make_probe(), _make_probe()]
	prop_faces = _prop_probes[0]
	prop_prev_faces = _prop_probes[1]
	for f in _prop_probes[0] + _prop_probes[1]:
		f.mat.set_shader_parameter("no_sky", true)
	var we := level.find_children("*", "WorldEnvironment", true, false)
	if we:
		_world_env = we[0].environment
		capture_env = _world_env.duplicate()   # shallow: shares the sky material
		for k in CAPTURE_OFF:
			capture_env.set(k, false)
		for p in _world_env.get_property_list():
			# Fog settings don't reach the captures (CAPTURE_OFF), so changing them needn't re-capture.
			var fog_prop: bool = p.name.begins_with("fog_") or p.name.begins_with("volumetric_fog_")
			if p.usage & PROPERTY_USAGE_STORAGE and not CAPTURE_OFF.has(StringName(p.name)) and not fog_prop:
				_env_props.append(StringName(p.name))
				_env_last[StringName(p.name)] = _world_env.get(p.name)
	# Grid probes too: while moving they re-capture constantly and per-viewport SDFGI cost ~18 ms.
	for p in _probes + _far_probes + _prop_probes + [eye_faces]:
		for f in p:
			f.cam_c.environment = capture_env
	var bases: Array = FACES.map(func(f): return Basis.looking_at(f[0], f[1]))
	# Each face's cone of view: the 4 edge directions (90 deg square, so forward +- right +- up).
	for b: Basis in bases:
		_face_edges.append([-b.z + b.x + b.y, -b.z + b.x - b.y, -b.z - b.x + b.y, -b.z - b.x - b.y])
	for f in eye_faces:
		f.mat.set_shader_parameter("is_eye", true)
		f.mat.set_shader_parameter("depth_bias", EYE_DEPTH_BIAS)
	for f in _probes[0] + _probes[1] + _prop_probes[0] + _prop_probes[1]:
		# Grid face axes (texel_splat.gdshader grid_texel()): the old grid probe's same-surface test
		# against the current one during a crossfade.
		f.mat.set_shader_parameter("grid_fwd", PackedVector3Array(FACES.map(func(x): return x[0])))
		f.mat.set_shader_parameter("grid_right", PackedVector3Array(bases.map(func(b): return b.x)))
		f.mat.set_shader_parameter("grid_up", PackedVector3Array(bases.map(func(b): return b.y)))

var _depth_env: Environment
var _splat_shader := load("res://addons/texel_renderer/shaders/texel_splat.gdshader")
var _quad := QuadMesh.new()

func _make_probe() -> Array:
	var out := []
	for f in FACES:
		var basis := Basis.looking_at(f[0], f[1])
		var color := _viewport(Viewport.DEBUG_DRAW_DISABLED)
		var depth := _viewport(Viewport.DEBUG_DRAW_UNSHADED)
		depth.use_hdr_2d = true   # float buffer, values stay linear
		depth.positional_shadow_atlas_size = 0
		var cam_c := _camera(color, basis, _world_mask | CAPTURE_POST_LAYER)
		var cam_d := _camera(depth, basis, _world_mask | DEPTH_LAYER)
		cam_d.environment = _depth_env

		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _quad
		var mat := ShaderMaterial.new()
		mat.shader = _splat_shader
		mat.set_shader_parameter("color_tex", color.get_texture())
		mat.set_shader_parameter("depth_tex", depth.get_texture())
		mat.set_shader_parameter("face_fwd", f[0])
		mat.set_shader_parameter("face_right", basis.x)
		mat.set_shader_parameter("face_up", basis.y)
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.layers = SPLAT_LAYER
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.custom_aabb = AABB(Vector3.ONE * -1e5, Vector3.ONE * 2e5)   # vertices are placed in the shader
		add_child(mmi)
		out.append({color = color, depth = depth, cam_c = cam_c, cam_d = cam_d, mmi = mmi, mat = mat})
	return out

# Re-capture the grid probes over the next frames (settings changed, or the static world did).
# _gen also marks every capture taken before as stale (live mode skips fresh faces, see _drive).
func request_capture() -> void:
	_settle = SETTLE_FRAMES
	_gen += 1

# A light spawned after start (TexelRenderer): seen by the probe and character cameras like the rest.
func add_light(l: Light3D) -> void:
	l.layers |= CAPTURE_POST_LAYER | CHARACTER_LAYER | ENEMY_LAYERS
	_lights.append(l)
	request_capture()

# A light under a mover (a torch in the player's hand), from TexelRenderer. It keeps lighting the
# world: on every frame it moved or changed, the grid probes re-capture the faces in view (live mode,
# LIVE_FACES_PER_FRAME), as the eye probe does anyway. Following it only at flicker steps instead
# made the light pool lag the player and snap forward 12 times a second (band edges on a lit wall
# went back and forth: 2.8% of pixel-frames vs 0.5% following every frame, 0.26% without a torch).
func add_moving_light(l: Light3D) -> void:
	if _moving_lights.has(l):
		return
	l.layers |= CAPTURE_POST_LAYER | CHARACTER_LAYER | ENEMY_LAYERS
	if not _lights.has(l):
		_lights.append(l)
	_moving_lights[l] = []

# What a capture holds of a moving light; out of the tree (a dropped torch held in code) = off.
func _light_state(l: Light3D) -> Array:
	if not l.is_visible_in_tree():
		return [false]
	return [l.global_transform, l.light_energy, l.light_color, l.get(&"omni_range"), l.get(&"spot_range"), l.get(&"spot_angle")]

var _moving_lights := {}   # moving light -> its state at the last check (add_moving_light)
var _light_ver := 0        # bumped when a moving light moved or changed: faces in view re-capture
var _light_ver_seen := 0   # _light_ver at the last frame (light_moved in _process)

# Exponential fog by camera distance (see fog). Regular fog: its light colour; height fog, sun
# scatter and aerial perspective aren't modelled.
func _update_fog() -> void:
	var e := _world_env
	fog = Vector3.ZERO
	if e == null:
		return
	if e.fog_enabled:
		var c := e.fog_light_color.srgb_to_linear()
		fog_color = Vector3(c.r, c.g, c.b) * e.fog_light_energy
		fog = Vector3(e.fog_density, 1e6, e.fog_sky_affect)
	elif e.volumetric_fog_enabled:
		var a := e.volumetric_fog_albedo.srgb_to_linear()
		var m := e.volumetric_fog_emission.srgb_to_linear()
		fog_color = Vector3(a.r, a.g, a.b) * VOLUMETRIC_FOG_LIGHT + Vector3(m.r, m.g, m.b) * e.volumetric_fog_emission_energy
		# Sky 0: Godot's volumetric fog barely changed the sky in the captures (measured), and fogging
		# it at fog length turned the demo's night sky 3x brighter.
		fog = Vector3(e.volumetric_fog_density, e.volumetric_fog_length, 0.0)

func _viewport(draw: Viewport.DebugDraw) -> SubViewport:
	var v := SubViewport.new()
	v.debug_draw = draw
	v.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(v)
	return v

func _camera(v: SubViewport, basis: Basis, mask: int) -> Camera3D:
	var c := Camera3D.new()
	c.fov = 90.0   # vertical; the viewport is square, so 90 both ways
	c.cull_mask = mask
	v.add_child(c)
	c.basis = basis
	c.current = true
	return c

func _fullscreen_quad(mat: ShaderMaterial, layer: int, size: float) -> MeshInstance3D:
	var q := MeshInstance3D.new()
	q.mesh = QuadMesh.new()
	q.mesh.size = Vector2.ONE * size
	q.material_override = mat
	q.layers = layer
	q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	q.extra_cull_margin = 16384.0
	add_child(q)
	return q

func _process(delta: float) -> void:
	var on := S.render_mode == RenderSettings.RenderMode.SPLAT
	for q in _quads:
		q.visible = on
	_quads[2].visible = on and _alb_sized
	_poll_lights(on)
	# Flickering braziers: the grid re-captures the faces in view at each flicker step, or it froze
	# the flicker while the eye probe (every frame) showed it, and eye-filled patches flickered alone.
	# Moving lights the same, on frames where one moved or changed.
	var every_frame := S.probe_capture_every_frame or S.char_shadows_on_world
	var flicker := every_frame or ((S.flicker_amount > 0.0 or S.flicker_hue > 0.0) and get_tree().has_group(&"brazier"))
	var live := flicker or not _moving_lights.is_empty()
	if _was_live and not live:
		request_capture()   # faces out of view weren't captured at this cell: capture all 6 again
	_was_live = live
	# What a capture taken now holds (_drive skip_fresh): the world as of the last request_capture(),
	# and in live mode this flicker step and these moving-light states.
	var ver := Vector3(_gen, S.flicker_time() if flicker else 0.0, _light_ver)
	var cam := get_viewport().get_camera_3d()
	if not on or cam == null:
		for p in [faces, prev_faces, eye_faces, far_faces, far_prev_faces, prop_faces, prop_prev_faces]:
			_drive(p, false, false)
		origin = Vector3.INF
		far_origin = Vector3.INF
		fade = 1.0
		far_fade = 1.0
		return

	_sync_layers(cam)
	_sync_res()
	_sync_env()
	var cam_xf := cam.get_global_transform_interpolated()   # see pixel_v1.gd
	var cam_pos := cam_xf.origin
	var fade_step := _step_cell(cam_pos, delta)
	var far_on := _step_far(cam_pos, fade_step)

	# Amortize: the old probe only re-captures in live mode (on-change it's frozen anyway);
	# when both grid probes want a capture they take turns, but not before the fade starts: taking
	# turns doubled the capture delay to 4 frames, and a sprint toward a wall showed the old probe's
	# blurry far-away texels for 4 of every 8 frames, then cut to sharp (flicker).
	var grid_wants := live or _settle > 0
	var prev_wants := fade < 1.0 and live and _settle <= SETTLE_FRAMES - FADE_DELAY_FRAMES
	var light_moved := _light_ver != _light_ver_seen   # a moving light changed this frame (see the budget below)
	_light_ver_seen = _light_ver
	var grid_now := grid_wants and not (prev_wants and Engine.get_process_frames() % 2 == 1 and not light_moved)
	if grid_now:
		_settle -= 1

	_sync_capture_quads()
	# Debug show_* flags only hide the splats; captures carry on so toggling back is instant.
	# While the old probe still covers the screen (crossfading), capture the new one in two halves
	# over two frames instead of all 6 faces at once: a full capture was a 25 ms hitch at every cell
	# crossing of a fast camera. The fade waits FADE_DELAY_FRAMES for both halves.
	var mask := 0x3F
	if grid_now and fade < 1.0 and not live:
		mask = 0b010101 if _settle % 2 == 1 else 0b101010   # _settle was just decremented
	# Warm-up: a viewport makes its render buffers on its first render (~140 MB for a grid probe).
	# The other grid probe renders once with the first capture, or the first cell crossing hitched
	# 25-30 ms (two frames).
	var warm_prev := _warm_grid and grid_now and fade >= 1.0
	if warm_prev:
		_warm_grid = false
	# Only faces whose splats can land on screen are drawn. On-change and every-frame, grid probes
	# capture all 6 (turning the camera must not re-capture); flicker-live and the eye probe only
	# capture those, and flicker-live only the ones not captured here since the last flicker step.
	var planes := _view_planes(cam_xf, cam.fov)
	# Not on the warm-up frame: every face renders once there, or a face first turning into view
	# allocated its buffers then (a 20 ms frame).
	var cull := live and not every_frame and not warm_prev
	# A flicker step makes every face in view stale at once: 5-6 captures in one frame were 20+ ms
	# frames in Sponza. Spread them over frames (budget, see _drive); for a frame some faces show the
	# previous step. Not while a light moves (stale every frame): a face waiting its turn showed the
	# light behind, and the light pool's edge jumped back and forth across face seams.
	var budget := 12 if light_moved else LIVE_FACES_PER_FRAME
	# The old probe of a pair (grid, prop) captures on the same schedule: its own live turn, or with
	# the new one while a light moves, or its warm-up render (then at the current spot).
	var prev_now := prev_wants and (not grid_now or light_moved) or warm_prev
	var prev_pos := origin if warm_prev else Vector3.INF
	budget = _drive(faces, S.show_grid_probe, grid_now, origin, _res, fade, true, Color(0, 1, 0, 0.6), mask, planes, cull, cull, ver, budget)
	budget = _drive(prev_faces, fade < 1.0 and S.show_prev_probe, prev_now, prev_pos, _res, fade, false, Color(0.2, 0.4, 1, 0.6), 0x3F, planes, cull, cull, ver, budget)
	# Prop pair: same spot, schedule and fade as the grid pair, with its own live budget.
	var props := _prop_mask != 0
	if props:
		budget = 12 if light_moved else LIVE_FACES_PER_FRAME
	budget = _drive(prop_faces, props and S.show_grid_probe, props and grid_now, origin, _res, fade, true, Color(1, 0.5, 0, 0.6), mask, planes, cull, cull, ver, budget)
	budget = _drive(prop_prev_faces, props and fade < 1.0 and S.show_prev_probe, props and prev_now, prev_pos, _res, fade, false, Color(0.5, 0.25, 0, 0.6), 0x3F, planes, cull, cull, ver, budget)
	_drive(eye_faces, S.eye_probe_enabled and S.show_eye_probe, S.eye_probe_enabled, cam_pos, _eye_res, 1.0, true, Color(1, 0, 0, 0.6), 0x3F, planes, true)
	# Far pair: the far probe captures its stale faces (moved, request_capture(), live flicker step)
	# out of what's left of the budget, in live mode only those in view; the old one stays frozen.
	# Warm-up like the grid pair: both render all 6 faces once, at the first spot.
	var warm_far := far_on and _warm_far and far_origin != Vector3.INF
	if warm_far:
		_warm_far = false
	# Moving lights don't re-capture it (ver without the light state): its geometry starts at
	# far_probe_start, beyond a hand light.
	var far_ver := Vector3(ver.x, ver.y, 0.0)
	_drive(far_faces, far_on and S.show_grid_probe, far_on, far_origin if far_on else Vector3.INF, _res, far_fade, true, Color(0, 0.9, 0.9, 0.6), 0x3F, planes, live and not warm_far, far_on and not warm_far, far_ver, budget)
	_drive(far_prev_faces, far_on and far_fade < 1.0 and S.show_prev_probe, warm_far, far_origin if warm_far else Vector3.INF, _res, far_fade, false, Color(0, 0.45, 0.6, 0.6), 0x3F, planes)
	_wire_probes(S.far_probe_start if far_on else 0.0)

# Lights under movers (add_moving_light): any change since last frame makes the faces in view stale.
# Freed lights leave the lists; lights stop characters casting shadows on the world unless it's
# captured every frame (captures can't hold moving shadows).
func _poll_lights(on: bool) -> void:
	for l in _moving_lights.keys():
		if not is_instance_valid(l):
			_moving_lights.erase(l)
			_light_ver += 1
			continue
		var st := _light_state(l)
		if st != _moving_lights[l]:
			_moving_lights[l] = st
			_light_ver += 1
	# Freed lights (a dropped torch, a removed lamp) leave the list: erase() can't match a freed one,
	# and the typed loop below errors on it.
	if _lights.any(func(x): return not is_instance_valid(x)):
		_lights.assign(_lights.filter(func(x): return is_instance_valid(x)))
	var every_frame := S.probe_capture_every_frame or S.char_shadows_on_world
	for l: Light3D in _lights:
		l.shadow_caster_mask = 0xFFFFFFFF if not on or every_frame else ~(CHARACTER_LAYER | ENEMY_LAYERS) & 0xFFFFFFFF

# The game camera's game layers decide what the probes capture; prop_layers splits off the prop pair.
func _sync_layers(cam: Camera3D) -> void:
	var wm := cam.cull_mask & TexelLayers.GAME
	var pm := S.prop_layers & wm
	if wm == _world_mask and pm == _prop_mask:
		return
	_world_mask = wm
	_prop_mask = pm
	# Grid pair: the world without the props. Prop pair: colour sees everything (so props get
	# the world's shadows, fog and lights), depth only the props, so only prop texels splat.
	# Far and eye probes: all. [probes, colour layers, depth layers]
	for pm_set in [[_probes, wm & ~pm, wm & ~pm], [_prop_probes, wm, pm], [_far_probes, wm, wm], [[eye_faces], wm, wm]]:
		for p in pm_set[0]:
			for f in p:
				f.cam_c.cull_mask = pm_set[1] | CAPTURE_POST_LAYER
				f.cam_d.cull_mask = pm_set[2] | DEPTH_LAYER
	_shadow_twins(pm)
	if pm != 0 and _res != 0:
		for p in _prop_probes:
			_resize(p, _res)
	_warm_grid = true   # a prop pair switched on warms up like the grid pair
	request_capture()

# Texel res / supersample / eye res from the settings: reallocates the viewports and quads.
func _sync_res() -> void:
	if S.probe_supersample != _ss:
		_ss = S.probe_supersample
		_res = 0   # forces the resizes below
		_eye_res = 0
	# band_light: only the depth viewports change (size and quad). An extra unlit viewport per face
	# instead ran D3D12 out of descriptors with a torch in hand.
	if S.band_light != _alb_sized:
		_alb_sized = S.band_light
		_quads[0].material_override = _depth_mats[int(_alb_sized)]
		if _res != 0:
			for p in _probes + _far_probes + (_prop_probes if _prop_mask != 0 else []):
				_size_depth(p, _res)
			_size_depth(eye_faces, _eye_res)
			request_capture()
			fade = 1.0   # the old probe's depth is gone
			far_fade = 1.0
			_warm_grid = true
			_warm_far = true
	if S.probe_texel_res != _res:
		_res = S.probe_texel_res
		# Prop pair only when used: each probe's splat quads are ~30 MB of MultiMesh buffers (320 res).
		for p in _probes + _far_probes + (_prop_probes if _prop_mask != 0 else []):
			_resize(p, _res)
		request_capture()
		fade = 1.0   # the old probe's captures no longer match its quad count
		far_fade = 1.0
		_warm_grid = true
		_warm_far = true
	if S.eye_probe_res != _eye_res:
		_eye_res = S.eye_probe_res
		_resize(eye_faces, _eye_res)

# The world environment changed (any stored property but fog): copy it into capture_env, re-capture.
func _sync_env() -> void:
	if capture_env:
		var env_changed := false
		for k in _env_props:
			var v = _world_env.get(k)
			if v != _env_last[k]:
				_env_last[k] = v
				capture_env.set(k, v)
				env_changed = true
		if env_changed:
			request_capture()
	_update_fog()
	if capture_env:
		tonemap_mode = capture_env.tonemap_mode
		tonemap_white = capture_env.tonemap_white
	_band_light = S.band_light and tonemap_mode <= Environment.TONE_MAPPER_ACES

# Grid cell: snap, swap the pair on a cell change, advance the crossfade. Returns this frame's fade
# step (the far pair fades at the same rate).
func _step_cell(cam_pos: Vector3, delta: float) -> float:
	var c := S.probe_cell_size
	var moved := 0.0 if _last_cam == Vector3.INF else _last_cam.distance_to(cam_pos)
	_last_cam = cam_pos
	# Crossfade (see render_settings probe_crossfade_distance): by distance moved, ending within half a
	# cell so it's done before the next change, or slowly by time when standing still.
	var fade_dist := minf(S.probe_crossfade_distance, 0.5 * c)
	var fade_step := maxf(moved / fade_dist, delta / maxf(S.probe_crossfade_time, 0.001))
	_fade_travel += moved
	_fade_secs += delta
	_raw = _snap_cell(cam_pos, _raw)
	var o := _visible_cell(cam_pos, _raw, c, origin)
	if o != origin:
		# Swap: the old grid probe keeps its textures, cameras and probe_origin and fades out.
		# Crossing again before the fade is halfway: keep the old probe (it still covers most
		# pixels) and just move the new one, so fast running never shows a half-made probe.
		# But only while the old one is still next to the new cell: sprinting crosses cells faster
		# than the fade reaches 0.5, so it was never retired and drifted 10-24 m behind.
		# A jump (restart, free cam) cuts instead: a far-away old probe is all parallax error.
		var near := c * 1.6   # one cell, incl. diagonal + one height step
		var crossfade := origin != Vector3.INF and S.probe_crossfade_time > 0.0 and origin.distance_to(o) <= near
		var old_near: bool = prev_faces[0].cam_c.position.distance_to(o) <= near
		if crossfade and (fade >= 0.5 or not old_near):
			var t = faces
			faces = prev_faces
			prev_faces = t
			t = prop_faces
			prop_faces = prop_prev_faces
			prop_prev_faces = t
		fade = 0.0 if crossfade else 1.0
		_fade_travel = 0.0
		_fade_secs = 0.0
		origin = o
		_settle = SETTLE_FRAMES
	elif _settle <= SETTLE_FRAMES - FADE_DELAY_FRAMES + 1:   # +1: this frame's capture (the last) is drawn this frame
		# Counted from the crossing (travel and time add up), so travel during the capture delay isn't
		# lost: at a sprint those frames were ~1 m, the fade never finished before the next crossing
		# and the old probe's last 20% popped off there.
		fade = maxf(fade, minf(1.0, _fade_travel / fade_dist + _fade_secs / maxf(S.probe_crossfade_time, 0.001)))
	return fade_step

# Far probe: moves only when the camera is far_probe_reach away or can't see it, to the grid
# probe's spot (which the camera can see), and crossfades like the grid pair. Returns whether it's on.
func _step_far(cam_pos: Vector3, fade_step: float) -> bool:
	var far_on := S.far_probe_start > 0.0
	if not far_on:
		far_origin = Vector3.INF
		far_fade = 1.0
	elif origin != far_origin and (far_origin == Vector3.INF or far_origin.distance_to(cam_pos) > S.far_probe_reach or not _sees(cam_pos, far_origin)):
		var far_cross := far_origin != Vector3.INF and S.probe_crossfade_time > 0.0
		if far_cross:
			var t = far_faces
			far_faces = far_prev_faces
			far_prev_faces = t
		far_fade = 0.0 if far_cross else 1.0
		far_origin = origin
		_far_wait = FADE_DELAY_FRAMES
	elif _far_wait > 0:
		_far_wait -= 1
	else:
		far_fade = minf(1.0, far_fade + fade_step)
	return far_on

# The depth and capture-outline quads every probe camera sees.
func _sync_capture_quads() -> void:
	for m in _depth_mats:
		m.set_shader_parameter("max_dist", S.probe_max_dist)
	for q in [_quads[1], _quads[2]]:
		var om := q.material_override as ShaderMaterial
		om.set_shader_parameter("strength", S.outline_strength)
		om.set_shader_parameter("depth_threshold", S.outline_depth_threshold)
		om.set_shader_parameter("normal_threshold", S.outline_normal_threshold)
		om.set_shader_parameter("step_px", float(_ss))   # outlines one texel thick, not one supersample
		om.set_shader_parameter("fade_start", S.far_fade_start)
		om.set_shader_parameter("fade_end", S.far_fade_end)
		om.set_shader_parameter("depth_edges", not S.silhouette_outline)   # the main view draws silhouettes then

# Cross-probe shader inputs: far layer split, each old probe's view of the current one (same-surface
# test), and the prop faces' occluders.
func _wire_probes(far_start: float) -> void:
	for f in _probes[0] + _probes[1] + _prop_probes[0] + _prop_probes[1] + _far_probes[0] + _far_probes[1]:
		f.mat.set_shader_parameter("layer_center", origin)
		f.mat.set_shader_parameter("far_start", far_start)
	# The current grid probe, as the old probe (same-surface test) sees it, and the same for the prop
	# pair. Set every frame: the two probes of a pair swap roles on each cell change.
	for pair in [[faces, prev_faces], [prop_faces, prop_prev_faces]]:
		var grid_depth: Array = pair[0].map(func(g): return g.depth.get_texture())
		for f in pair[1]:
			# Where the probe sits: every face in view was captured there (live mode leaves faces out
			# of view from older spots, so face 0's capture spot could be anywhere).
			f.mat.set_shader_parameter("grid_origin", pair[0][0].cam_c.position)
			f.mat.set_shader_parameter("grid_res", _res)
			f.mat.set_shader_parameter("grid_depth", grid_depth)
	# Prop texels the world hides from the probe (a pillar in between) would take the full-scene
	# colour there: the pillar's. Each prop face tests against the grid face of the same spot.
	if _prop_mask != 0:
		for i in 6:
			prop_faces[i].mat.set_shader_parameter("occluder_depth", faces[i].depth.get_texture())
			prop_prev_faces[i].mat.set_shader_parameter("occluder_depth", prev_faces[i].depth.get_texture())

# Line of sight between two points: world colliders (VIEW_MASK), characters ignored.
func _sees(a: Vector3, b: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(a, b, VIEW_MASK, _char_rids)
	q.hit_back_faces = false
	return get_viewport().find_world_3d().direct_space_state.intersect_ray(q).is_empty()

# A probe inside (or behind) a pillar can't see it, so the pillar came only from the low-res eye
# probe: smeared while moving, fine when standing still. Of the 4 grid points around the camera,
# take the nearest one the camera can see. Unblocked, that's the same point as plain rounding.
# keep = the current probe: kept while the camera is within CELL_HYSTERESIS past the cell boundary
# and still sees it. Without it the nearest point flipped as the camera swayed a few cm across a
# boundary, and each flip re-sampled everything near (a window lining 1 m away changed shading).
func _visible_cell(cam_pos: Vector3, o: Vector3, c: float, keep := Vector3.INF) -> Vector3:
	var space := get_viewport().find_world_3d().direct_space_state
	var reach := c * (0.5 + CELL_HYSTERESIS)
	if keep != Vector3.INF and absf(cam_pos.x - keep.x) <= reach and absf(cam_pos.z - keep.z) <= reach \
			and _below_ceiling(Vector3(keep.x, o.y, keep.z), cam_pos.y, space) == keep and _probe_spot_ok(keep, cam_pos, space):
		return keep
	var base := (cam_pos / c).floor() * c
	var cands := []
	for dx in [0.0, c]:
		for dz in [0.0, c]:
			cands.append(Vector3(base.x + dx, o.y, base.z + dz))
	# All 4 corners blocked (a 2 m corridor on the 2 m grid has its walls on the grid lines, so every
	# corner sits on a wall): fall back to the cell's centre and edge midpoints, a 1 m grid, still fixed.
	var halves := []
	for dx in [0.0, c * 0.5, c]:
		for dz in [0.0, c * 0.5, c]:
			if dx == c * 0.5 or dz == c * 0.5:
				halves.append(Vector3(base.x + dx, o.y, base.z + dz))
	for group in [cands, halves]:
		group.sort_custom(func(a, b): return a.distance_squared_to(cam_pos) < b.distance_squared_to(cam_pos))
		for p: Vector3 in group:
			p = _below_ceiling(p, cam_pos.y, space)
			if _probe_spot_ok(p, cam_pos, space):
				return p
	return _below_ceiling(o, cam_pos.y, space)   # all blocked: plain rounding

# Level pieces sit on the same 2 m grid, so a probe can land exactly on a face or a box corner: it
# needs 0.1 m clearance as well as a clear line from the camera.
func _probe_spot_ok(p: Vector3, cam_pos: Vector3, space: PhysicsDirectSpaceState3D) -> bool:
	_clear_q.transform = Transform3D(Basis(), p)
	_clear_q.exclude = _char_rids
	if not space.intersect_shape(_clear_q, 1).is_empty():
		return false
	var q := PhysicsRayQueryParameters3D.create(cam_pos, p, VIEW_MASK, _char_rids)
	q.hit_back_faces = false   # a camera inside a pillar (see-through mode) can still see out
	return space.intersect_ray(q).is_empty()

# Snapping up can put the probe inside a ceiling or ledge top (colonnade roof at 4 m), where it can't
# see the underside and the eye probe smears it in. Cast down from just above the point to camera
# height: any hit drops it one step. Colliders only; collide = false meshes don't count.
# A small sphere, not a ray: grid points sit exactly on the 2 m tile grout seams, and rays slip through.
func _below_ceiling(p: Vector3, cam_y: float, space: PhysicsDirectSpaceState3D) -> Vector3:
	var hy := S.probe_cell_height
	if p.y > hy:
		var top := p.y + hy * 0.5
		var low := minf(cam_y, p.y)
		_ceiling_q.exclude = _char_rids
		# Down from above catches top faces (stairs mesh, roof top); up from camera height catches the
		# underside of a thick slab (a cast that starts inside a solid reports nothing in Jolt).
		for seg in [[top, low], [low, top]]:
			_ceiling_q.transform = Transform3D(Basis(), Vector3(p.x, seg[0], p.z))
			_ceiling_q.motion = Vector3(0, seg[1] - seg[0], 0)
			if space.cast_motion(_ceiling_q)[1] < 1.0:
				p.y -= hy
				break
	return p

var _ceiling_q := PhysicsShapeQueryParameters3D.new()   # shapes set in _ready
var _clear_q := PhysicsShapeQueryParameters3D.new()

# Where the grid probe goes for this camera position (called each frame; also by probe_sweep_check).
func snap_origin(cam_pos: Vector3) -> Vector3:
	return _visible_cell(cam_pos, _snap_cell(cam_pos), S.probe_cell_size)

# keep = the current cell: stay in it until the camera is CELL_HYSTERESIS past its boundary.
func _snap_cell(cam_pos: Vector3, keep := Vector3.INF) -> Vector3:
	var c := S.probe_cell_size
	var o := (cam_pos / c).round() * c
	# Y snaps UP to the next step above the camera, at least one step off the floor.
	# Below the eye the probe sees the floor flatter than the eye (stretched texels, worst
	# diagonally); at y = 0 it sat in the floor and couldn't see it at all.
	var hy := S.probe_cell_height
	o.y = maxf(ceilf(cam_pos.y / hy) * hy, hy)
	if keep != Vector3.INF:
		var reach := c * (0.5 + CELL_HYSTERESIS)
		if absf(cam_pos.x - keep.x) <= reach:
			o.x = keep.x
		if absf(cam_pos.z - keep.z) <= reach:
			o.z = keep.z
		# Up is immediate (the probe never sits below the camera); down waits a bit.
		if o.y < keep.y and cam_pos.y > keep.y - hy * (1.0 + HEIGHT_HYSTERESIS):
			o.y = keep.y
	return o

# The main view's frustum (pixel_v1.gd copies only the game camera's transform and fov; Camera3D keeps
# the height, so fov is vertical) as outward planes through the camera, plus the plane through the
# camera facing backwards. Widened a little: splat quads overhang their texel (probe_expand).
func _view_planes(xf: Transform3D, fov: float) -> Array[Plane]:
	var win := Vector2(get_tree().root.size)
	var tv := tan(deg_to_rad(minf(fov * 1.1, 170.0)) * 0.5)
	var th := tv * win.x / maxf(win.y, 1.0)
	var b := xf.basis.orthonormalized()
	var fwd := -b.z
	var corners := [fwd - b.x * th - b.y * tv, fwd + b.x * th - b.y * tv, fwd + b.x * th + b.y * tv, fwd - b.x * th + b.y * tv]
	var out: Array[Plane] = [Plane(-fwd, xf.origin)]
	for i in 4:
		var n: Vector3 = (corners[i] as Vector3).cross(corners[(i + 1) % 4]).normalized()
		out.append(Plane(-n if n.dot(fwd) > 0.0 else n, xf.origin))
	return out

var _face_edges: Array = []   # per face: its 4 edge directions (set in _ready)

# Can anything a probe at apex sees through face i be inside the view? Conservative: no only when
# the whole cone (apex + every edge direction) is outside one plane.
func _face_in_view(apex: Vector3, i: int, planes: Array[Plane]) -> bool:
	for p in planes:
		if p.distance_to(apex) < -1e-4:
			continue
		var out := true
		for e: Vector3 in _face_edges[i]:
			if p.normal.dot(e) < 0.0:
				out = false
				break
		if out:
			return false
	return true

var _warm_grid := true   # see _process: the other grid probe renders once up front
var _was_live := false   # see _process: leaving live capture re-captures all 6 faces
var _gen := 0   # see request_capture
const LIVE_FACES_PER_FRAME := 3
var _twins: Array[RID] = []   # see _shadow_twins

# Shadows only fall from what the capturing camera sees, so the grid pair (props culled) lost the
# props' shadows: the floor at a rock's base was lit there and in shadow where the eye probe (which
# sees the rock) filled it, swapping as the camera circled. Shadow-only twins of the props on
# CAPTURE_POST, which every probe colour camera sees.
# shortcut: props added after prop_layers was set have no twin; set it again to rebuild them.
func _shadow_twins(pm: int) -> void:
	for t in _twins:
		RenderingServer.free_rid(t)
	_twins.clear()
	if pm == 0:
		return
	var scenario := get_viewport().find_world_3d().scenario
	for mi: MeshInstance3D in level.find_children("*", "MeshInstance3D", true, false):
		if mi.layers & pm == 0 or mi.mesh == null or not mi.is_visible_in_tree() \
				or mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			continue
		var t := RenderingServer.instance_create2(mi.mesh.get_rid(), scenario)
		RenderingServer.instance_set_transform(t, mi.global_transform)
		RenderingServer.instance_set_layer_mask(t, CAPTURE_POST_LAYER)
		RenderingServer.instance_geometry_set_cast_shadows_setting(t, RenderingServer.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		for i in mi.mesh.get_surface_count():   # alpha-cut leaves cast leaf-shaped shadows
			var m := mi.get_active_material(i)
			if m:
				RenderingServer.instance_set_surface_override_material(t, i, m.get_rid())
		_twins.append(t)

func _exit_tree() -> void:
	_shadow_twins(0)

func _resize(probe: Array, r: int) -> void:
	for f in probe:
		f.color.size = Vector2i(r, r) * _ss
		f.mat.set_shader_parameter("ss", _ss)
		f.mmi.multimesh.instance_count = r * r
	_size_depth(probe, r)

# band_light: as the colour, so the unlit luminance (G) is read at the colour's samples.
func _size_depth(probe: Array, r: int) -> void:
	var dss := _ss if _alb_sized else 1
	for f in probe:
		f.depth.size = Vector2i(r, r) * dss
		f.mat.set_shader_parameter("depth_ss", dss)

# pos = INF keeps the probe where it was (the fading-out probe must not move).
# mask: which faces capture this frame (bit per face).
# planes: the view (_view_planes); faces out of it aren't drawn, and with cull_capture not captured.
# skip_fresh: a face already captured at its spot with this ver (flicker step) isn't captured again,
# and at most budget stale faces capture per frame (the rest next frame; returns what's left), the longest-uncaptured
# first: in face order, a moving light (stale every frame) starved the 4th and 5th face in view, which
# kept its old light (a straight edge where the light pool ended at the face seam).
func _drive(probe: Array, show: bool, capture: bool, pos := Vector3.INF, r := 0, f_amount := 1.0, f_in := true, tint := Color(0, 0, 0, 0), mask := 0x3F, planes: Array[Plane] = [], cull_capture := false, skip_fresh := false, ver := Vector3.ZERO, budget := 0) -> int:
	var order := range(probe.size())
	if skip_fresh:
		order.sort_custom(func(a, b): return probe[a].get("cap_frame", -1) < probe[b].get("cap_frame", -1))
	for i: int in order:
		var f: Dictionary = probe[i]
		for c: Camera3D in [f.cam_c, f.cam_d]:
			if pos != Vector3.INF:
				c.position = pos
			c.far = S.probe_max_dist
		# A capture is taken where the face's cameras are. For a probe that stays put that can differ
		# from where its last capture was (faces out of view in live mode aren't re-captured when the
		# probe moves), so the old probe's live captures were splatted from that older spot.
		var cam_at: Vector3 = f.cam_c.position
		var cap := capture and (mask >> i) & 1 == 1
		var culled := cull_capture and not _face_in_view(cam_at, i, planes)
		if culled or skip_fresh and f.get("ver") == ver and f.get("captured_at") == cam_at:
			cap = false
		if cap and skip_fresh:
			cap = budget > 0
			budget -= 1
		var mode := SubViewport.UPDATE_ALWAYS if cap else SubViewport.UPDATE_DISABLED
		f.color.render_target_update_mode = mode
		f.depth.render_target_update_mode = mode
		# Splat from where the texture was captured: a capture taken now is drawn this frame
		# (pixel_v1.gd draws the main view last); a probe not capturing keeps its old spot.
		if cap:
			f["captured_at"] = cam_at
			f["ver"] = ver
			f["cap_frame"] = Engine.get_process_frames()
		# Culled by where its splats are: a face not captured yet this cell still draws the old spot.
		# A capture-culled face's texture is from some earlier view: never drawn.
		var at: Vector3 = f.get("captured_at", pos)
		var draw := show and not culled and (at == Vector3.INF or _face_in_view(at, i, planes))
		f.mmi.visible = draw
		if not draw:
			continue
		var m: ShaderMaterial = f.mat
		# Every time, also for a probe that stays put: a face captured while out of view and first
		# drawn as the old probe kept the shader's default origin (0,0,0), so whole walls showed up
		# metres away for the fade.
		if at != Vector3.INF:
			m.set_shader_parameter("probe_origin", at)
		m.set_shader_parameter("res", r)
		m.set_shader_parameter("fade", f_amount)
		m.set_shader_parameter("fade_in", f_in)
		m.set_shader_parameter("grazing_ratio", S.grazing_eye_ratio if S.eye_probe_enabled else 0.0)
		# World squares (texel_splat.gdshader world_cell): one probe texel 4 m from the probe, so lower
		# probe_texel_res is still chunkier.
		m.set_shader_parameter("world_cell", 8.0 / S.probe_texel_res)
		m.set_shader_parameter("debug_tint", tint if S.debug_view == RenderSettings.DebugView.PROBE_SOURCE else Color(0, 0, 0, 0))
		m.set_shader_parameter("debug_mode", 1 if S.debug_view == RenderSettings.DebugView.TEXEL_GRID else 0)
		m.set_shader_parameter("max_dist", S.probe_max_dist)
		m.set_shader_parameter("expand", S.probe_expand)
		m.set_shader_parameter("bands", S.posterize_bands)
		m.set_shader_parameter("band_light", _band_light)
		m.set_shader_parameter("albedo_bands", S.albedo_bands)
		m.set_shader_parameter("tonemap_mode", tonemap_mode)
		m.set_shader_parameter("tonemap_white", tonemap_white)
		m.set_shader_parameter("dither_strength", S.dither_strength)
		m.set_shader_parameter("dither_detail", S.dither_detail_cutoff)
		m.set_shader_parameter("far_fade_start", S.far_fade_start)
		m.set_shader_parameter("far_fade_end", S.far_fade_end)
		m.set_shader_parameter("fog_color", fog_color)
		m.set_shader_parameter("fog", fog)
		m.set_shader_parameter("use_palette", S.use_palette_lut and S.palette_lut != null)
		m.set_shader_parameter("palette", S.palette_lut)
	return budget
