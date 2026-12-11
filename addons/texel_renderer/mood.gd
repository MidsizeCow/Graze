extends Node
# Mood pass. Always: flickers the braziers (group "brazier"), strips specular from world
# materials (view-dependent shading shimmers in pixel art) and dithers walk-around objects
# out near the camera (see-through). With drive_environment on, it also writes the night
# preset into the level's Environment, sky and "Moon" light every frame.
# Also hot-reloads the settings file when it's saved while the game runs.

# Runtime load, not a const preload: in-script consts got their own copy, so live edits were missed.
var S: RenderSettings = RenderSettings.active()

var _env: Environment
var _moon: DirectionalLight3D
var _noise := FastNoiseLite.new()
var _mtime := 0
var _reload_timer := 0.0
var _see_through := false
var _fade_mats := {}   # normal material -> its distance-fade copy
var _saved := {}       # MeshInstance3D -> its surface override materials before see-through

var level: Node   # the game level this renders (set by TexelRenderer; null = parent)

func _ready() -> void:
	if level == null:
		level = get_parent()
	var world := level
	var we := world.find_children("*", "WorldEnvironment", true, false)
	_env = we[0].environment if we else null
	var moons := world.find_children("Moon", "DirectionalLight3D", true, false)
	_moon = moons[0] if moons else null
	if _moon and S.drive_environment:
		# Default 100 m wastes cascade res: 70 m covers the 48 m courtyard corner to corner.
		_moon.directional_shadow_max_distance = 70.0
		_moon.directional_shadow_blend_splits = true
	_noise.frequency = 1.0
	_mtime = FileAccess.get_modified_time(S.resource_path)
	_matte_world(world)

func _process(delta: float) -> void:
	_hot_reload(delta)
	_update_see_through()
	_update_specular()
	if _env and S.drive_environment:
		_env.ambient_light_color = S.ambient_color
		_env.ambient_light_energy = S.ambient_energy
		_env.tonemap_exposure = S.exposure
		_env.glow_intensity = S.glow_intensity
		_env.glow_strength = S.glow_strength
		_env.volumetric_fog_density = S.fog_density
		_env.volumetric_fog_albedo = S.fog_color
		_env.sdfgi_enabled = S.sdfgi_enabled
		var sky := _env.sky.sky_material as ShaderMaterial if _env.sky else null
		if sky:
			sky.set_shader_parameter("top_color", S.sky_top_color)
			sky.set_shader_parameter("horizon_color", S.sky_horizon_color)
			sky.set_shader_parameter("star_density", S.star_density)
			sky.set_shader_parameter("moon_size", S.moon_size)
	if _moon and S.drive_environment:
		_moon.light_color = S.moon_color
		_moon.light_energy = S.moon_energy
		_moon.rotation_degrees = Vector3(S.moon_pitch, S.moon_yaw, 0)

	# Real time, so hitstop (Engine.time_scale) doesn't freeze the flames; stepped (flicker_step_fps).
	var t := S.flicker_time() * S.flicker_speed
	# Braziers flicker in every mode; in Splat the probe rig re-captures the faces in view at each
	# flicker step (probe_rig.gd `live`), so grid and eye probes show the same light.
	var i := 0
	for l: OmniLight3D in get_tree().get_nodes_in_group("brazier"):
		var n := _noise.get_noise_2d(t, i * 37.0)
		var h := _noise.get_noise_2d(t * 0.5, i * 37.0 + 100.0)
		l.light_energy = S.brazier_energy * (1.0 + S.flicker_amount * n)
		l.light_color = Color.from_hsv(fposmod(S.brazier_color.h + h * S.flicker_hue, 1.0), S.brazier_color.s, S.brazier_color.v)
		l.omni_range = S.brazier_range
		i += 1

func _hot_reload(delta: float) -> void:
	_reload_timer -= delta
	if _reload_timer > 0.0:
		return
	_reload_timer = 0.5
	var m := FileAccess.get_modified_time(S.resource_path)
	if m == _mtime:
		return
	_mtime = m
	var fresh := ResourceLoader.load(S.resource_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if fresh == null:
		return
	# Copy into the shared instance so everyone holding it sees the change.
	for p in S.get_property_list():
		if p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
			S.set(p.name, fresh.get(p.name))
	S.emit_changed()
	print(S.resource_path, " reloaded")

# World meshes (game layers, not characters): no specular, fully rough, Lambert diffuse.
var _matte_cache := {}   # original material -> its matte copy
var _ours := {}          # the matte copies: not matted again

func _matte_world(world: Node) -> void:
	for mi: MeshInstance3D in world.find_children("*", "MeshInstance3D", true, false):
		matte(mi)
	for gm: GridMap in world.find_children("*", "GridMap", true, false):
		matte_gridmap(gm)

# Also called by TexelRenderer for world meshes added after the level started.
func matte(mi: MeshInstance3D) -> void:
	if mi.layers & TexelLayers.ALL_CHARACTERS or not mi.layers & TexelLayers.GAME or mi.mesh == null:
		return
	# material_override wins over surface overrides, so it gets the matte copy itself.
	var mo := mi.material_override as BaseMaterial3D
	if mo != null:
		if not _ours.has(mo):
			mi.material_override = _matte_material(mo)
		return
	for s in mi.mesh.get_surface_count():
		var m := mi.get_active_material(s) as BaseMaterial3D
		if m != null and not _ours.has(m):
			mi.set_surface_override_material(s, _matte_material(m))

# GridMap tiles aren't MeshInstance3D nodes: matte a copy of its MeshLibrary (the game's
# resource file stays as it is).
func matte_gridmap(gm: GridMap) -> void:
	var lib := gm.mesh_library
	if lib == null or lib.has_meta(&"texel_matte"):
		return
	var dup: MeshLibrary = lib.duplicate()
	dup.set_meta(&"texel_matte", true)
	for id in dup.get_item_list():
		var mesh := dup.get_item_mesh(id) as ArrayMesh
		if mesh == null:
			continue
		var m2: ArrayMesh = mesh.duplicate()
		for s in m2.get_surface_count():
			var m := m2.surface_get_material(s) as BaseMaterial3D
			if m != null:
				m2.surface_set_material(s, _matte_material(m))
		dup.set_item_mesh(id, m2)
	gm.mesh_library = dup

func _matte_material(m: BaseMaterial3D) -> BaseMaterial3D:
	if not _matte_cache.has(m):
		var d: BaseMaterial3D = m.duplicate()
		d.roughness = 1.0
		d.roughness_texture = null
		d.metallic = 0.0
		_matte_cache[m] = d
		_ours[d] = true
		_set_specular(d, m)
	return _matte_cache[m]

# Burley diffuse (Godot's default) depends on the view angle too, most at grazing angles: each probe
# saw a wall from its own spot (and the eye probe from the camera), so one wall got different
# brightness from each, and the crossfade at a cell change faded between them.
func _set_specular(d: BaseMaterial3D, m: BaseMaterial3D) -> void:
	d.specular_mode = m.specular_mode if S.world_specular else BaseMaterial3D.SPECULAR_DISABLED
	d.metallic_specular = m.metallic_specular if S.world_specular else 0.0   # 0: no sky reflection either
	d.diffuse_mode = m.diffuse_mode if S.world_specular else BaseMaterial3D.DIFFUSE_LAMBERT

var _world_specular := false

func _update_specular() -> void:
	if S.world_specular == _world_specular:
		return
	_world_specular = S.world_specular
	for m: BaseMaterial3D in _matte_cache:
		_set_specular(_matte_cache[m], m)
	for m: BaseMaterial3D in _fade_mats:   # see-through copies of matte copies
		_set_specular(_fade_mats[m], m)

# Walk-around objects (group "camera_see_through" on their StaticBody3D, visuals in the sibling
# named without "_col", as arena/build_courtyard.gd makes them) dither out near the camera.
# The fade is per rendering camera, so the probe captures (eye probe at the camera, grid probe
# within ~1.5 m) see past them and the floor behind fills in. Runs after _matte_world, so it
# fades the matte copies.
# shortcut: tagged bodies spawned while the mode is on aren't picked up until it's toggled.
func _update_see_through() -> void:
	if S.see_through_camera != _see_through:
		_see_through = S.see_through_camera
		for b in get_tree().get_nodes_in_group("camera_see_through"):
			var vis := b.get_parent().get_node_or_null(NodePath(String(b.name).trim_suffix("_col")))
			if vis == null:
				continue
			for mi: MeshInstance3D in vis.find_children("*", "MeshInstance3D", true, false):
				if _see_through:
					_saved[mi] = range(mi.mesh.get_surface_count()).map(mi.get_surface_override_material)
					for i in mi.mesh.get_surface_count():
						var m := mi.get_active_material(i) as BaseMaterial3D
						if m == null:
							continue
						if not _fade_mats.has(m):
							_fade_mats[m] = m.duplicate()
							_fade_mats[m].distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER
						mi.set_surface_override_material(i, _fade_mats[m])
				elif _saved.has(mi):
					for i in _saved[mi].size():
						mi.set_surface_override_material(i, _saved[mi][i])
		if not _see_through:
			_saved.clear()
	for m: BaseMaterial3D in _fade_mats.values():
		m.distance_fade_min_distance = S.see_through_distance         # fully gone closer than this
		m.distance_fade_max_distance = S.see_through_distance + 1.0   # solid beyond this
