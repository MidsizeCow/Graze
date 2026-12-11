extends Node
# Pixel pipeline v1: a proxy camera renders the shared world into a low-res SubViewport,
# which is shown fullscreen at an integer scale with the posterize/dither shader.
# The player's own camera stays current in the root viewport (3D disabled there),
# so HUD and lock-on reticle keep working at native resolution.
# Splat render mode (Phase 6) reuses this proxy at full window resolution, seeing only the
# splatted world + the pixelated character layer (characters/), with
# no post: the probe capture already did it.

# Runtime load, not a const preload: in-script consts got their own copy, so live edits were missed.
var S: RenderSettings = RenderSettings.active()
const POST_LAYER := TexelLayers.POST   # the outline quad, only this camera sees it
const GLOW_LAYER := TexelLayers.GLOW   # flame glow sources, only the Splat main view sees them
const SPLAT_VIEW_MASK := TexelLayers.SPLAT | TexelLayers.COMPOSITE | GLOW_LAYER   # splats + pixelated characters + glow

@onready var sub: SubViewport = $SubViewport
@onready var cam: Camera3D = $SubViewport/Camera3D
@onready var outline: MeshInstance3D = $SubViewport/Camera3D/Outline
@onready var screen: TextureRect = $Display/Screen
@onready var _post: ShaderMaterial = screen.material
# Splat mode: captures are already tonemapped and the splats fog themselves (by camera distance,
# texel_splat.gdshader), so the main view must not redo either. Glow
# happens here instead (probe_rig.gd turns it off in the captures). Splat pixels are <= 1, so the
# default HDR threshold (1) only blooms the flame glow sources (glow_source.gdshader), which add
# HDR light on each flame: halos sit on the real flame and pillars in front hide them.
# Black background on purpose: anything uncovered is a disocclusion hole (Phase 8 fills them).
var _splat_env := Environment.new()
var _glow_mat := ShaderMaterial.new()

func _exit_tree() -> void:
	get_tree().root.disable_3d = false   # the next scene (a menu, another level) renders normally

func _ready() -> void:
	process_priority = 1000   # after the player camera has moved this frame
	get_tree().root.disable_3d = true
	screen.texture = sub.get_texture()
	_splat_env.background_mode = Environment.BG_COLOR
	_splat_env.background_color = Color.BLACK
	_splat_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_splat_env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	_glow_mat.shader = load("res://addons/texel_renderer/shaders/glow_source.gdshader")
	for l in get_tree().get_nodes_in_group("brazier"):
		_add_glow_source.call_deferred(l)
	get_tree().node_added.connect(_on_node_added)

# Godot draws sibling viewports in the order they entered the tree. The probe and character
# viewports come later, so the main view drew first and showed their LAST frame: strips opening
# behind a pillar while moving were covered by nothing (black). Re-entering moves it to the end.
var _draw_last_queued := false

func _on_node_added(n: Node) -> void:
	if n is SubViewport and n != sub and not _draw_last_queued:
		_draw_last_queued = true
		_draw_last.call_deferred()
	# A brazier spawned later. Deferred: its Flame child, or its group (added in _ready), may come later.
	elif n is Light3D or n is MeshInstance3D and n.name == &"Flame":
		_add_glow_source.call_deferred(n if n is Light3D else n.get_parent())

# One glow source per brazier/torch flame (arena/build_courtyard.gd puts a "Flame" under each light).
# Core only (0.85 scale) so the pixel flame's own edge still shows.
func _add_glow_source(l: Node) -> void:
	if not is_instance_valid(l) or not l.is_inside_tree() or not l.is_in_group(&"brazier"):
		return
	var flame := l.get_node_or_null("Flame") as MeshInstance3D
	if flame == null or flame.has_node("GlowSource"):
		return
	var g := MeshInstance3D.new()
	g.name = "GlowSource"
	g.mesh = flame.mesh
	g.scale = Vector3.ONE * 0.85
	g.layers = GLOW_LAYER
	g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	g.material_override = _glow_mat
	flame.add_child(g)

func _draw_last() -> void:
	_draw_last_queued = false
	remove_child(sub)
	add_child(sub)
	move_child(sub, 0)

func _process(_delta: float) -> void:
	var splat := S.render_mode == RenderSettings.RenderMode.SPLAT
	var src := get_tree().root.get_camera_3d()
	if src:
		# Interpolated: with physics interpolation on, a camera moved in _physics_process is drawn
		# between ticks; the raw transform lags up to a tick and steps at the physics rate.
		cam.global_transform = src.get_global_transform_interpolated()
		cam.fov = src.fov
		cam.near = src.near
		cam.far = src.far
		var ink := S.silhouette_outline and S.debug_view == RenderSettings.DebugView.OFF   # debug tints/hole counts stay clean
		cam.cull_mask = (SPLAT_VIEW_MASK | (POST_LAYER if ink else 0)) if splat else (src.cull_mask & TexelLayers.GAME) | TexelLayers.ALL_CHARACTERS | POST_LAYER
	cam.environment = _splat_env if splat else null
	_splat_env.background_color = Color.MAGENTA if S.debug_view != RenderSettings.DebugView.OFF else Color.BLACK   # holes
	_splat_env.ambient_light_color = S.ambient_color
	_splat_env.ambient_light_energy = S.ambient_energy
	_splat_env.glow_enabled = S.debug_view == RenderSettings.DebugView.OFF   # debug tints/hole counts stay clean
	_splat_env.glow_intensity = S.glow_intensity
	_splat_env.glow_strength = S.glow_strength
	_glow_mat.set_shader_parameter("color", S.brazier_color)
	_glow_mat.set_shader_parameter("energy", S.flame_glow)
	screen.material = null if splat else _post

	var win := Vector2(get_tree().root.size)
	var res := win if splat else Vector2(S.internal_resolution)
	if sub.size != Vector2i(res):
		sub.size = Vector2i(res)
	var om := outline.material_override as ShaderMaterial
	om.set_shader_parameter("depth_threshold", S.outline_depth_threshold)
	if splat:
		# Silhouettes only, straddling the edge, about one world texel per side (same texel size as
		# character_layer.gd's char pixel scale).
		var texel_px := win.y * 90.0 / (cam.fov * S.probe_texel_res)
		om.set_shader_parameter("strength", S.silhouette_strength)
		om.set_shader_parameter("step_px", maxf(1.0, roundf(texel_px * S.silhouette_width)))
		om.set_shader_parameter("both_sides", true)
		om.set_shader_parameter("normal_threshold", 100.0)   # off: unshaded splats have no useful normals
		om.set_shader_parameter("fade_start", S.far_fade_start)
		om.set_shader_parameter("fade_end", S.far_fade_end)
	else:
		om.set_shader_parameter("strength", S.outline_strength)
		om.set_shader_parameter("step_px", 1.0)
		om.set_shader_parameter("both_sides", false)
		om.set_shader_parameter("normal_threshold", S.outline_normal_threshold)
		om.set_shader_parameter("fade_end", 0.0)
	var pm := _post
	pm.set_shader_parameter("bands", S.posterize_bands)
	pm.set_shader_parameter("dither_strength", S.dither_strength)
	pm.set_shader_parameter("use_palette", S.use_palette_lut and S.palette_lut != null)
	pm.set_shader_parameter("palette", S.palette_lut)

	# Integer scale in physical pixels, centered (letterbox), mapped back to canvas units.
	var k := maxf(1.0, floorf(minf(win.x / res.x, win.y / res.y)))
	var inv := get_tree().root.get_final_transform().affine_inverse()
	var top_left := inv * ((win - res * k) * 0.5)
	screen.position = top_left
	screen.size = inv.basis_xform(res * k)
