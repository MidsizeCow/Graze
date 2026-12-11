extends Node
# Phase 7: characters + VFX (TexelLayers.CHARACTERS) pixelated to match the splatted world, without the probes.
# A camera copying the main camera renders the character layer into a low-res transparent colour SubViewport
# (the probes' capture environment, so lighting/tonemap match the world captures (fog is added in
# char_composite.gdshader, like the world splats) and the per-viewport
# SDFGI/SSAO/SSIL cost is skipped, ~1 ms per view; plus the capture outline quad) and a matching
# linear-depth SubViewport (reuses probe_rig's depth quad on layer 3).
# A fullscreen quad on layer 7 (only the Splat main view sees it) draws them back with nearest
# filtering, posterized like the world, writing the character depth so pillars hide the boss.
# Splat mode only: PixelV1 already pixelates characters together with the world.
# Each enemy gets its own child view (same script, `target` set) on its own layer, whose pixels
# shrink with distance so it keeps the detail it has at char_detail_dist.

var S: RenderSettings = RenderSettings.active()

const CHARACTER_LAYER := TexelLayers.CHARACTERS
const DEPTH_LAYER := TexelLayers.DEPTH         # probe_rig's linear-depth quad
const COMPOSITE_LAYER := TexelLayers.COMPOSITE # composite quad, only the Splat main view
const OUTLINE_LAYER := TexelLayers.CHAR_OUTLINE  # outline quad, only the character colour camera
const ENEMY_LAYERS := TexelLayers.ENEMY_VIEWS  # one per enemy view

var target: Node3D = null         # enemy views: the enemy drawn; null = shared view
var mask := CHARACTER_LAYER
var capture_env: Environment      # probe_rig.gd capture_env, set by TexelRenderer; null = world environment
var rig: Node                    # probe_rig.gd, set by TexelRenderer: its fog / fog_color (char_composite)
var _views := {}                  # shared view: enemy -> its view
var color: SubViewport
var depth: SubViewport
var cam_c: Camera3D
var cam_d: Camera3D
var scale := 1   # screen pixels per character pixel
var _mat := ShaderMaterial.new()
var _outline_mat := ShaderMaterial.new()
var _quads: Array[MeshInstance3D] = []
var _fill: DirectionalLight3D
var _dirty := true   # enemy views: something was added under the target since the last layer pass

var level: Node   # the game level this renders (set by TexelRenderer; null = parent)

func _ready() -> void:
	if level == null:
		level = get_parent()
	process_priority = 1000   # after the player camera has moved this frame
	color = _viewport()
	color.transparent_bg = true
	depth = _viewport()
	depth.use_hdr_2d = true   # float buffer, values stay linear
	depth.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
	depth.positional_shadow_atlas_size = 0
	cam_c = _camera(color, mask | OUTLINE_LAYER)
	cam_c.environment = capture_env
	cam_d = _camera(depth, mask | DEPTH_LAYER)
	cam_d.environment = Environment.new()   # linear, no glow/fog
	_mat.shader = load("res://addons/texel_renderer/shaders/char_composite.gdshader")
	_mat.render_priority = 127   # after the main view's silhouette ink pass (120)
	_mat.set_shader_parameter("color_tex", color.get_texture())
	_mat.set_shader_parameter("depth_tex", depth.get_texture())
	_quads = [_quad(_mat, COMPOSITE_LAYER, 2.0)]
	if target:
		get_tree().node_added.connect(_on_node_added)   # a method, so it disconnects when freed
		return   # the shared view's outline quad, lights and fill already reach every view

	# Cameras skip lights whose layers aren't in their cull mask; the level's lights are on game layers.
	for l: Light3D in level.find_children("*", "Light3D", true, false):
		l.layers |= CHARACTER_LAYER | ENEMY_LAYERS
	# Camera-facing fill so dark outfits don't posterize to black at night. Characters only.
	_fill = DirectionalLight3D.new()
	_fill.layers = CHARACTER_LAYER | ENEMY_LAYERS
	_fill.light_cull_mask = CHARACTER_LAYER | ENEMY_LAYERS
	_fill.light_bake_mode = Light3D.BAKE_DISABLED
	cam_c.add_child(_fill)

	_outline_mat.shader = load("res://addons/texel_renderer/pixel_v1/outline.gdshader")
	_outline_mat.render_priority = 127
	_quads.append(_quad(_outline_mat, OUTLINE_LAYER, 1.0))

func _on_node_added(n: Node) -> void:
	if is_instance_valid(target) and target.is_ancestor_of(n):
		_dirty = true

func _viewport() -> SubViewport:
	var v := SubViewport.new()
	v.render_target_update_mode = SubViewport.UPDATE_DISABLED
	# LOD is picked per viewport pixel; this one is ~1/7 screen res, so meshes would decimate and warp.
	v.mesh_lod_threshold = 0.0
	add_child(v)
	return v

func _camera(v: SubViewport, mask: int) -> Camera3D:
	var c := Camera3D.new()
	c.cull_mask = mask
	v.add_child(c)
	c.current = true
	return c

func _quad(mat: ShaderMaterial, layer: int, size: float) -> MeshInstance3D:
	var q := MeshInstance3D.new()
	q.mesh = QuadMesh.new()
	q.mesh.size = Vector2.ONE * size
	q.material_override = mat
	q.layers = layer
	q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	q.extra_cull_margin = 16384.0
	add_child(q)
	return q

func _process(_delta: float) -> void:
	if target == null:
		_track_enemies()
	elif not is_instance_valid(target):
		queue_free()
		return
	var src := get_tree().root.get_camera_3d()
	var on := S.render_mode == RenderSettings.RenderMode.SPLAT and src != null and S.show_characters
	for q in _quads:
		q.visible = on
	if _fill:
		_fill.visible = on
		_fill.light_energy = S.char_fill_light
	var mode := SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	color.render_target_update_mode = mode
	depth.render_target_update_mode = mode
	if not on:
		return

	# A 90 deg cube face spans probe_texel_res texels, so a world texel near the middle of the
	# view covers about win.y * 90 / (fov * res) screen pixels. Integer scale keeps pixels square.
	var win := Vector2(get_tree().root.size)
	var base := maxi(1, roundi(win.y * 90.0 / (src.fov * S.probe_texel_res) * S.char_pixel_scale))
	scale = base
	# Same size for every view at any distance: resizing reallocates the targets and flashes black.
	# Enemy views zoom instead, cropping size * scale screen px around the enemy.
	var size := Vector2i((win / base).ceil())
	var off := Vector2.ZERO   # crop centre minus screen centre, screen px (enemy views)
	if target:
		# Moves the enemy's visuals onto this view's layer; again whenever something is added under
		# it (weapons, VFX), after TexelRenderer has put the new node on CHARACTER_LAYER.
		if _dirty:
			_dirty = false
			for vi: VisualInstance3D in target.find_children("*", "VisualInstance3D", true, false):
				if vi.layers == CHARACTER_LAYER:
					vi.layers = mask
		var centre := target.global_position + Vector3.UP * 1.5
		if src.is_position_behind(centre):
			_quads[0].visible = false
			color.render_target_update_mode = SubViewport.UPDATE_DISABLED
			depth.render_target_update_mode = SubViewport.UPDATE_DISABLED
			return
		if S.char_detail_dist > 0.0:
			var d := maxf(src.global_position.distance_to(centre), 0.01)
			scale = clampi(roundi(base * S.char_detail_dist / d), 1, base)
		# Keep the crop on screen: up close it's screen-sized, and centring it on a tall boss's
		# middle cut its top off when looking up at it.
		var lim := (Vector2(size) * scale - win).abs() * 0.5
		var o := (src.unproject_position(centre) - win * 0.5).clamp(-lim, lim)
		# Whole character pixels from the screen centre (grid lines up with the shared view),
		# rounded toward 0 so it stays within lim.
		off = (o.abs() / scale).floor() * scale * o.sign()
	if color.size != size:
		color.size = size
		depth.size = size
	var u := 2.0 * src.near * tan(deg_to_rad(src.fov) * 0.5) / win.y   # near-plane units per screen px
	for c in [cam_c, cam_d]:
		c.global_transform = src.get_global_transform_interpolated()   # see pixel_v1.gd
		# far = probe_max_dist: the depth quad divides by it.
		c.set_frustum(size.y * scale * u, Vector2(off.x, -off.y) * u, src.near, S.probe_max_dist)

	_mat.set_shader_parameter("scale", scale)
	_mat.set_shader_parameter("offset", off)
	_mat.set_shader_parameter("debug_tint", Color(1, 0.9, 0, 0.6) if S.debug_view == RenderSettings.DebugView.PROBE_SOURCE else Color(0, 0, 0, 0))
	_mat.set_shader_parameter("max_dist", S.probe_max_dist)
	_mat.set_shader_parameter("bands", S.posterize_bands)
	_mat.set_shader_parameter("dither_strength", S.dither_strength)
	_mat.set_shader_parameter("use_palette", S.use_palette_lut and S.palette_lut != null)
	_mat.set_shader_parameter("palette", S.palette_lut)
	if rig:
		_mat.set_shader_parameter("fog_color", rig.fog_color)
		_mat.set_shader_parameter("fog", rig.fog)
	_outline_mat.set_shader_parameter("strength", S.outline_strength)
	_outline_mat.set_shader_parameter("depth_threshold", S.outline_depth_threshold)
	_outline_mat.set_shader_parameter("normal_threshold", S.outline_normal_threshold)

# Shared view: give each enemy its own view on a free layer. Past 4 enemies (TexelLayers.ENEMY_VIEWS), extras stay in this one.
func _track_enemies() -> void:
	for e in _views.keys():
		if not is_instance_valid(e):
			_views.erase(e)
	var used := 0
	for v in _views.values():
		used |= v.mask
	for e: Node3D in get_tree().get_nodes_in_group("enemies"):
		if _views.has(e):
			continue
		var free := ENEMY_LAYERS & ~used
		if free == 0:
			return
		var v = get_script().new()
		v.target = e
		v.capture_env = capture_env
		v.rig = rig
		v.mask = free & -free   # lowest free bit
		used |= v.mask
		_views[e] = v
		add_child(v)
