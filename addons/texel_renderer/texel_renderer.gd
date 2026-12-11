@tool
@icon("res://addons/texel_renderer/icon.svg")
extends Node
class_name TexelRenderer
# Drop one of these into a 3D level (anywhere directly under the level root). It renders that
# level with the texel look: builds the pixel view, the world probes, the character layer, the
# stepped animation and the mood pass as its own children, and sorts the level's visuals onto
# the right layers. Remove it and the level renders as before.
#
# What the level needs: a current Camera3D and collision on walls/floors (probe placement raycasts).
# Moving things are drawn live instead of baked into the world probes (which only re-capture when
# the probe moves). Found by themselves: anything under a CharacterBody3D, RigidBody3D or
# AnimatableBody3D, and any scripted node (or direct child of one) the first time it actually moves.
# Group "texel_dynamic" marks the rest (moved by an AnimationPlayer, or spawned in place like a
# hit effect).
# Static world meshes added or removed at runtime (a placed building, a broken wall) re-capture by
# themselves. Call recapture() after other static changes (hiding a mesh, swapping a material).

const CHARACTER_LAYER := TexelLayers.CHARACTERS   # drawn live by characters/character_layer.gd
const DYNAMIC_GROUP := &"texel_dynamic"

const _MOOD := preload("res://addons/texel_renderer/mood.gd")
const _PIXEL_V1 := preload("res://addons/texel_renderer/pixel_v1/pixel_v1.tscn")
const _PROBE_RIG := preload("res://addons/texel_renderer/splat/probe_rig.tscn")
const _CHARACTER_LAYER := preload("res://addons/texel_renderer/characters/character_layer.gd")
const _ANIM_STEPPER := preload("res://addons/texel_renderer/characters/anim_stepper.gd")
const _DEBUG_PANEL := preload("res://addons/texel_renderer/debug/debug_panel.gd")

# This game's tuning. Empty = project setting texel_renderer/settings, else the addon default.
@export var settings: RenderSettings
# F1 tuning panel, F4 slow-mo, F6 debug views, F7 snapshot dumps.
@export var debug_panel := true

var _rig: Node
var _mood: Node
var _level: Node
# Scripted Node3Ds in the level -> their transform when last checked. One that moves becomes a mover.
var _watch := {}
# Movers' physics bodies: the probe's line-of-sight rays ignore them (an enemy isn't a wall).
var _mover_rids: Array[RID] = []

func _ready() -> void:
	if Engine.is_editor_hint():
		return   # @tool only for the scene-tree warnings below; never renders in the editor
	RenderSettings.use(settings)
	# Our cameras follow the game camera every frame; Godot must not interpolate them again.
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var level := get_parent()
	_level = level
	# Layers first: mood.gd's matte pass and the character layer read them when they start.
	for n in level.find_children("*", "Node3D", true, false):
		_on_node_added(n)
	get_tree().node_added.connect(_on_node_added)
	get_tree().node_removed.connect(_on_node_removed)
	_mood = _add(_MOOD.new(), "Mood", level)
	_add(_PIXEL_V1.instantiate(), "PixelV1", null)
	_rig = _add(_PROBE_RIG.instantiate(), "ProbeRig", level)
	_rig._char_rids = _mover_rids   # same array: kept up to date by _on_node_added/_removed
	var chars := _CHARACTER_LAYER.new()
	chars.capture_env = _rig.capture_env
	chars.rig = _rig
	_add(chars, "CharacterLayer", level)
	_add(_ANIM_STEPPER.new(), "AnimStepper", null)
	if debug_panel:
		_add(_DEBUG_PANEL.new(), "DebugPanel", level)
	# Lights already under a mover (a torch in hand at start; the rig didn't exist in the scan above).
	for l: Light3D in level.find_children("*", "Light3D", true, false):
		if is_mover(l):
			_rig.add_moving_light(l)

func _add(n: Node, nm: String, level: Node) -> Node:
	n.name = nm
	if level:
		n.level = level
	add_child(n)
	return n

# The static world changed in a way the plugin can't see (a mesh hidden, a material swapped):
# re-capture the world probes.
func recapture() -> void:
	if is_instance_valid(_rig):
		_rig.request_capture()

# Moving visuals go on the character layer. Visuals inside a SubViewport (a game's own gun or
# overlay view) are left alone.
func _on_node_added(node: Node) -> void:
	if not is_inside_tree():
		return
	# Each SubViewport turns interpolation back on for its contents; ours hold cameras we move every frame.
	if node is Viewport and is_ancestor_of(node):
		node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		return
	if not (node is Node3D and node.get_viewport() == get_tree().root):
		return
	# Scripted level nodes might move (a car, an enemy, a coin), and so might their direct children
	# (Kenney Racing's script moves its "Container" child, not itself): watched, see _process().
	var scripted: bool = node.get_script() != null or (node.get_parent() != null and node.get_parent().get_script() != null and node.get_parent() != _level)
	if scripted and _level.is_ancestor_of(node) and not is_ancestor_of(node) and not is_mover(node):
		_watch[node] = null   # recorded on the next _process, after its own _ready placed it
	if node is CollisionObject3D and is_mover(node):
		_mover_rids.append(node.get_rid())
	if node is GridMap and _rig:   # tiles added after start (a track or level piece)
		_mood.matte_gridmap(node)
		recapture()
	if not node is VisualInstance3D:
		return
	if is_mover(node):
		_to_characters(node)
	elif _rig and node.layers & TexelLayers.GAME:   # static world grew after start
		if node is MeshInstance3D:
			_mood.matte(node)
		if node is Light3D:
			_rig.add_light(node)
		recapture()

func _on_node_removed(node: Node) -> void:
	_watch.erase(node)
	if node is CollisionObject3D:
		_mover_rids.erase(node.get_rid())
	# Not while the level (or the game) is being torn down: this node may already be out of the tree.
	if is_inside_tree() and is_instance_valid(_rig) and _rig.is_inside_tree() and node is VisualInstance3D and node.layers & TexelLayers.GAME and node.get_viewport() == get_tree().root:
		recapture()   # static world lost something (a broken wall, a collected pickup)

# The one mover rule: drawn live, ignored by the probe's sight rays, skeleton stepped (anim_stepper.gd).
static func is_mover(node: Node) -> bool:
	var p := node
	while p:
		if p is CharacterBody3D or p is RigidBody3D or p is AnimatableBody3D or p.is_in_group(DYNAMIC_GROUP):
			return true
		p = p.get_parent()
	return false

# A watched node moved: it and everything under it are movers from now on.
func _process(_delta: float) -> void:
	if Engine.is_editor_hint():
		return
	for n in _watch.keys():
		if not _watch.has(n):
			continue   # dropped by a parent promoted earlier in this loop
		if not is_instance_valid(n):
			_watch.erase(n)
		elif _watch[n] == null:
			_watch[n] = n.global_transform
		elif not n.global_transform.is_equal_approx(_watch[n]):
			_watch.erase(n)
			_promote(n)

func _promote(n: Node3D) -> void:
	n.add_to_group(DYNAMIC_GROUP)   # visuals added under it later are movers too
	var was_world := false
	for v in n.find_children("*", "VisualInstance3D", true, false) + ([n] if n is VisualInstance3D else []):
		if v.get_viewport() == get_tree().root and v.layers & TexelLayers.GAME:
			_to_characters(v)
			was_world = true
	for c in n.find_children("*", "Node3D", true, false):
		_watch.erase(c)
	if was_world:
		recapture()   # the probes still hold it where it was

func _to_characters(v: VisualInstance3D) -> void:
	# A moving light still lights the world: the rig re-captures what it lights as it moves
	# (probe_rig add_moving_light). Before the rig exists, _ready hands it over.
	if v is Light3D:
		if _rig:
			_rig.add_moving_light(v)
		return
	v.layers = CHARACTER_LAYER
	# Alpha-blended surfaces write no depth, so the character depth view had nothing there and the
	# composite drew them over everything (Kenney Platformer's clouds covered the bricks in front of
	# them). With a depth pre-pass the opaque part writes depth; faded parts still blend.
	# Particle VFX keep drawing on top (char_composite.gdshader).
	if v is MeshInstance3D:
		var mi := v as MeshInstance3D
		if mi.material_override:
			mi.material_override = _depth_prepass(mi.material_override)
		if mi.mesh:
			for i in mi.mesh.get_surface_count():
				var m := mi.get_active_material(i)
				var p := _depth_prepass(m)
				if p != m and mi.material_override == null:
					mi.set_surface_override_material(i, p)

var _prepass_copies := {}   # blended material -> its depth pre-pass copy
var _prepass_shaders := {}  # spatial shader -> its depth_prepass_alpha copy, or null if it doesn't blend

func _depth_prepass(m: Material) -> Material:
	if not _prepass_copies.has(m):
		var c: Material = null
		if m is BaseMaterial3D and (m as BaseMaterial3D).transparency == BaseMaterial3D.TRANSPARENCY_ALPHA:
			c = m.duplicate()
			c.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
		elif m is ShaderMaterial and (m as ShaderMaterial).shader:
			var s := _prepass_shader((m as ShaderMaterial).shader)
			if s:
				c = m.duplicate()   # keeps the shader parameters
				c.shader = s
		_prepass_copies[m] = c
	return _prepass_copies[m] if _prepass_copies[m] else m

# A spatial shader blends when it writes ALPHA, unless it already writes depth for that
# (depth_prepass_alpha, alpha scissor/hash), opts out (depth_draw_never), or isn't a mix blend
# (additive/subtractive/multiply glows stay on top like particles).
func _prepass_shader(s: Shader) -> Shader:
	if not _prepass_shaders.has(s):
		var out: Shader = null
		# Comments stripped for the tests only (the copy keeps the code as it was: includes have "//").
		var code := RegEx.create_from_string("(?s)//[^\\n]*|/\\*.*?\\*/").sub(s.code, "", true)
		var mode_re := RegEx.create_from_string("(?m)^\\s*render_mode\\s+([^;]*);")
		var mode := mode_re.search(code)
		var modes := mode.get_string(1) if mode else ""
		if s.get_mode() == Shader.MODE_SPATIAL \
				and RegEx.create_from_string("\\bALPHA\\s*[-+*/]?=(?!=)").search(code) \
				and not RegEx.create_from_string("\\bALPHA_(SCISSOR_THRESHOLD|HASH_SCALE)\\b").search(code) \
				and not RegEx.create_from_string("\\b(depth_prepass_alpha|depth_draw_never|depth_draw_always|blend_add|blend_sub|blend_mul)\\b").search(modes):
			out = Shader.new()
			if mode:
				out.code = mode_re.sub(s.code, "render_mode $1, depth_prepass_alpha;")
			else:
				out.code = RegEx.create_from_string("(shader_type\\s+spatial\\s*;)").sub(s.code, "$1\nrender_mode depth_prepass_alpha;")
		_prepass_shaders[s] = out
	return _prepass_shaders[s]

# Scene-tree warnings for the common setup mistakes.
func _get_configuration_warnings() -> PackedStringArray:
	var out := PackedStringArray()
	var level := get_parent()
	if level == null:
		return out
	var cams := level.find_children("*", "Camera3D", true, false)
	if cams.is_empty():
		out.append("No Camera3D in this scene. The renderer follows whichever camera is current; ignore this if yours is spawned at runtime.")
	for c: Camera3D in cams:
		if c.cull_mask & ~TexelLayers.GAME & 0xFFFFFFFF:
			out.append("Camera '%s' sees visual layers 21-32, which the renderer uses internally. Limit its cull mask to layers 1-20." % c.name)
	for v: VisualInstance3D in level.find_children("*", "VisualInstance3D", true, false):
		if v.layers & ~TexelLayers.GAME & 0xFFFFFFFF:
			out.append("'%s' is on visual layers 21-32, which the renderer uses internally. Move it to layers 1-20." % v.name)
			break
	return out
