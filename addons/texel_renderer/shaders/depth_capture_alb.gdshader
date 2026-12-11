// depth_capture_alb.gdshader (Forward+, reverse Z): depth_capture.gdshader for band_light.
// R = linear depth / max_dist as there; G = the unlit surface colour's luminance (linear), read from
// the screen texture: the depth viewport draws the world unshaded before this quad. The splat
// shader divides the lit capture by it (texel_splat.gdshader light_level). One viewport for both:
// a separate unlit viewport per probe face ran D3D12 out of descriptors.
// probe_rig.gd puts it on the depth quad only while band_light is on.

shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_never, depth_test_disabled, shadows_disabled, cull_disabled;

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest;
uniform sampler2D screen_texture : hint_screen_texture, filter_nearest;
uniform float max_dist = 100.0;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);   // cover the whole screen
}

void fragment() {
	float raw = texture(depth_texture, SCREEN_UV).r;
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	float linear_depth = -view.z / view.w;   // raw 0 (nothing drawn) -> infinity -> 1
	vec3 unlit = texelFetch(screen_texture, ivec2(FRAGCOORD.xy), 0).rgb;
	ALBEDO = vec3(clamp(linear_depth / max_dist, 0.0, 1.0), dot(unlit, vec3(0.2126, 0.7152, 0.0722)), 0.0);
}
