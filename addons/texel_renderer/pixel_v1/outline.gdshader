shader_type spatial;
// Fullscreen quad: darkens depth/normal edges by multiplying the framebuffer.
// Multiply blend (no screen-texture copy) so transparent VFX drawn earlier survive.
render_mode unshaded, blend_mul, fog_disabled, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D normal_tex : hint_normal_roughness_texture, filter_nearest;
uniform float strength = 0.6;
uniform float depth_threshold = 0.08;
uniform float normal_threshold = 0.6;
uniform float step_px = 1.0;   // neighbour distance in pixels; probe captures use the supersample factor
uniform float fade_start = 0.0;   // outlines fade out between these depths (end 0 = off, PixelV1)
uniform float fade_end = 0.0;
uniform bool depth_edges = true;   // off in probe captures when the screen silhouette pass draws them
uniform bool both_sides = false;   // also mark the far side, so the line straddles the edge
// Probe depth viewports with band_light: darken only G, the unlit luminance (depth_capture_alb), as
// the colour is, so ink stays in the surface colour and the light bands don't round it away.
uniform bool g_only = false;

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);   // QuadMesh is 1x1, cover the screen
}

float lin_depth(vec2 uv, mat4 inv_proj) {
	float z = texture(depth_tex, uv).r;   // Forward+: reverse Z, NDC z = raw depth
	vec4 v = inv_proj * vec4(uv * 2.0 - 1.0, z, 1.0);
	return -v.z / v.w;
}

bool inside(vec2 uv) {
	return all(greaterThanEqual(uv, vec2(0.0))) && all(lessThanEqual(uv, vec2(1.0)));
}

vec3 nrm(vec2 uv) {
	return texture(normal_tex, uv).xyz * 2.0 - 1.0;
}

void fragment() {
	vec2 px = step_px / VIEWPORT_SIZE;
	float d = lin_depth(SCREEN_UV, INV_PROJECTION_MATRIX);
	vec3 n = nrm(SCREEN_UV);
	float edge = 0.0;
	float dmin = d;   // far-side pixels (sky) fade by the near neighbour's depth
	for (int axis = 0; axis < 2; axis++) {
		vec2 o = axis == 0 ? vec2(px.x, 0.0) : vec2(0.0, px.y);
		float dp = lin_depth(SCREEN_UV + o, INV_PROJECTION_MATRIX);
		float dm = lin_depth(SCREEN_UV - o, INV_PROJECTION_MATRIX);
		for (int side = 0; side < 2; side++) {
			vec2 so = side == 0 ? o : -o;
			// A neighbour off the image (cube-face or screen border) isn't a surface: skip it.
			// Testing it drew every probe face's border as a line on flat floors.
			if (!inside(SCREEN_UV + so)) continue;
			float dn = side == 0 ? dp : dm;
			float dopp = side == 0 ? dm : dp;
			// Only mark the pixel on the near side of a depth jump, so lines stay 1 px thick.
			// A flat surface seen at a grazing angle (low probe, diagonal view) also jumps in
			// depth row to row; 1/depth is linear across a plane, so skip jumps the opposite
			// neighbour predicts (same test as texel_splat's joined()). With the opposite one
			// off the image, predict from the next pixel on this side instead (mean of 1/d, 1/dn2).
			float inv_pred = 2.0 / d - 1.0 / dopp;
			if (!inside(SCREEN_UV - so)) {
				float dn2 = lin_depth(SCREEN_UV + 2.0 * so, INV_PROJECTION_MATRIX);
				inv_pred = 0.5 * (1.0 / d + 1.0 / dn2);
			}
			bool planar = abs(1.0 / dn - inv_pred) * d < depth_threshold;
			if (depth_edges && (dn - d) / d > depth_threshold && !planar) edge = 1.0;
			if (depth_edges && both_sides && (d - dn) / dn > depth_threshold && !planar) {
				edge = 1.0;
				dmin = min(dmin, dn);
			}
			if (dn >= d && distance(n, nrm(SCREEN_UV + so)) > normal_threshold) edge = max(edge, 0.5);
		}
	}
	// Straddling lines: also test every pixel out to step_px, so a dithered crossfade fringe
	// (pillar/background alternating per pixel) is covered, not sampled through.
	if (both_sides && depth_edges) {
		for (int k = 1; k < int(step_px); k++) {
			for (int j = 0; j < 4; j++) {
				vec2 o = float(k) / VIEWPORT_SIZE * (j == 0 ? vec2(1, 0) : j == 1 ? vec2(-1, 0) : j == 2 ? vec2(0, 1) : vec2(0, -1));
				if (!inside(SCREEN_UV + o)) continue;
				float dn = lin_depth(SCREEN_UV + o, INV_PROJECTION_MATRIX);
				if (abs(dn - d) / min(d, dn) > depth_threshold * 4.0) {   // 4x: only real breaks, no grazing floors
					edge = 1.0;
					dmin = min(dmin, dn);
				}
			}
		}
	}
	if (fade_end > 0.0) {
		edge *= 1.0 - smoothstep(fade_start, fade_end, dmin);
	}
	ALBEDO = g_only ? vec3(1.0, 1.0 - edge * strength, 1.0) : vec3(1.0 - edge * strength);
}
