// char_composite.gdshader: draws the low-res character layer (render/characters/character_layer.gd)
// over the splatted world in the full-res main view. Fullscreen quad on layer 7, transparent pass
// (ALPHA 1) after the silhouette ink pass: that pass reads the opaque depth, so it never inks
// characters (they have their own outline; a line on both sides blacked out thin swords).
// Each character pixel covers scale x scale screen pixels. It writes the character's own depth,
// so splats in front of a character (pillars) hide it through the normal depth test.
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_draw_always;
#include "res://addons/texel_renderer/shaders/posterize.gdshaderinc"
uniform vec4 debug_tint = vec4(0.0);   // debug view: rgb tint, a = amount

uniform sampler2D color_tex : filter_nearest;   // tonemapped sRGB, alpha 0 = no character
uniform sampler2D depth_tex : filter_nearest;   // linear depth / max_dist (1 = nothing opaque)
uniform int scale = 4;
uniform vec2 offset = vec2(0.0);   // enemy views: crop centre minus screen centre, screen px
uniform float max_dist = 100.0;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);   // QuadMesh 2x2 covers the screen
}

void fragment() {
	ivec2 size = textureSize(color_tex, 0);
	// Shared view: centred, slightly larger than the screen. Enemy views: a crop around the enemy.
	ivec2 p = ivec2(floor((FRAGCOORD.xy - VIEWPORT_SIZE * 0.5 - offset) / float(scale) + vec2(size) * 0.5));
	if (any(lessThan(p, ivec2(0))) || any(greaterThanEqual(p, size))) discard;
	vec4 c = texelFetch(color_tex, p, 0);
	// Semi-transparent VFX become an ordered dither, anchored to character pixels.
	if (c.a < (BAYER[(p.y % 4) * 4 + (p.x % 4)] + 0.5) / 16.0) discard;
	float d01 = texelFetch(depth_tex, p, 0).r;
	// Transparent VFX write no depth; with nothing opaque behind them they draw on top (reverse Z: 1 = near).
	vec4 clip = PROJECTION_MATRIX * vec4(0.0, 0.0, -d01 * max_dist, 1.0);
	DEPTH = d01 >= 0.999 ? 1.0 : clip.z / clip.w;
	ALBEDO = posterize(c.rgb / c.a, p);   // un-premultiply (blended over a transparent clear)
	// Fog as on the world splats (apply_fog, after posterize): the character views render without it.
	if (d01 < 0.999) {
		vec4 r = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, 1.0, 1.0);
		ALBEDO = apply_fog(ALBEDO, d01 * max_dist * length(r.xyz / r.z), false, ivec2(FRAGCOORD.xy));
	}
	ALBEDO = mix(ALBEDO, debug_tint.rgb, debug_tint.a);
	ALPHA = 1.0;
}
