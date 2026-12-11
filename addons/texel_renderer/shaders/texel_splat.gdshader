// texel_splat.gdshader: draws one cube FACE of the probe as res*res world-space quads.
// One MultiMeshInstance3D per face (QuadMesh 1x1, instance_count = res*res). Instance
// transforms are ignored: POSITION is written directly from INSTANCE_ID + the depth texture.
// Set up and fed by render/splat/probe_rig.gd.
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
#include "res://addons/texel_renderer/shaders/posterize.gdshaderinc"
uniform vec4 debug_tint = vec4(0.0);   // debug view: rgb tint, a = amount
uniform int debug_mode = 0;            // 1 = texel grid: checker per texel, so stretched texels show as stripes

// No source_color: posterize() wants the raw sRGB-encoded (tonemapped) values.
uniform sampler2D color_tex : filter_nearest;
// R: linear depth / max_dist (1 = nothing hit = sky). G (band_light): the unlit surface colour's
// luminance, linear (depth_capture_alb.gdshader). Then it's res * ss like color_tex (depth_ss), so
// G is read at the same samples as the colour: the division never mixes two surfaces at an edge.
uniform sampler2D depth_tex : filter_nearest;
// Light bands (probe_rig.gd sets these): the bands cut the light, not the lit colour. Light =
// capture before tonemapping / unlit surface colour (depth_tex G, captured unshaded), as a
// luminance ratio (per channel, a saturated surface's empty channels made it noise). Cutting the
// lit colour instead put a darker surface's rings nearer the light, so a torch pool broke apart at
// every change of surface colour (the demo's dirt tiles).
uniform bool band_light = false;
uniform int albedo_bands = 0;   // band_light: steps of the surface's own lightness (0 = full texture detail)
uniform int tonemap_mode = 0;   // the captures' Environment.ToneMapper: 0 linear, 1 Reinhard, 2 filmic, 3 ACES
uniform float tonemap_white = 1.0;   // Environment.tonemap_white
const float ALBEDO_MIN = 0.004;   // darker unlit colour (black, unset): bands the lit colour instead
// Albedo steps: a texture whose lightness sits on a step boundary (the demo's rocks) flipped 2.4x
// along its grain: hard lines. So the step is taken from the unlit luminance averaged over
// ALB_WIN x ALB_WIN points ALB_SPACING world squares apart (15 cm: the rock's grain is ~9 cm, with
// slower waves a 10 cm window still showed as faint bands), counting only samples within ALB_KEEP of
// this one (outline ink, banner edges and wall marks stay out: no halos), and it ramps (smoothstep)
// instead of jumping. Each alone left lines: a hard step on the average, or a ramp on the raw grain
// (steep where it crosses). Dithering the step speckled every surface; a wider ALB_KEEP or
// re-centring the range (mean shift) changed nothing.
const int ALB_WIN = 4;
const float ALB_SPACING = 1.5;
const float ALB_KEEP = 0.15;

float luma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

// Godot 4.7's SDR tonemap curves (tonemap.glsl, white from environment_storage.cpp), and their
// inverse for colours the 8-bit capture holds. Constants as there (E is a built-in: Euler's number).
const float FA = 0.88, FB = 0.6, FC = 0.1, FD = 0.2, FE = 0.01, FF = 0.3;   // filmic, exposure bias 2 baked in
const float AA = 0.0245786, AB = 0.000090537, AC = 0.983729, AD = 0.432951, AE = 0.238081;   // ACES
const mat3 ACES_IN = mat3(vec3(0.59719, 0.35458, 0.04823), vec3(0.07600, 0.90834, 0.01566), vec3(0.02840, 0.13383, 0.83777)) * 1.8;
const mat3 ACES_OUT = mat3(vec3(1.60475, -0.53108, -0.07367), vec3(-0.10208, 1.10813, -0.00605), vec3(-0.00327, -0.07276, 1.07602));
const mat3 ACES_IN_INV = mat3(vec3(0.98041165, -0.37543204, -0.04942405), vec3(-0.08168214, 0.64458417, -0.00734648), vec3(-0.02018713, -0.09024246, 0.66598515));
const mat3 ACES_OUT_INV = mat3(vec3(0.64303825, 0.31118675, 0.04577546), vec3(0.05926869, 0.93143649, 0.00929492), vec3(0.00596190, 0.06392902, 0.93011838));
vec3 filmic_raw(vec3 x) {
	return (x * (FA * x + FC * FB) + FD * FE) / (x * (FA * x + FB) + FD * FF) - FE / FF;
}
vec3 aces_curve(vec3 c) { return (c * (c + AA) - AB) / (c * (AC * c + AD) + AE); }
vec3 tonemap(vec3 x) {
	float w = max(tonemap_white, 1.0);
	if (tonemap_mode == 1) return x * (1.0 + x / (w * w)) / (1.0 + x);
	if (tonemap_mode == 2) return filmic_raw(x) / filmic_raw(vec3(w)).x;
	if (tonemap_mode == 3) return aces_curve(x * ACES_IN) * ACES_OUT / aces_curve(vec3(w * 1.8)).x;
	return x;
}
vec3 untonemap(vec3 y) {
	y = clamp(y, vec3(0.0), vec3(0.999));
	float w = max(tonemap_white, 1.0);
	if (tonemap_mode == 1) {
		vec3 b = w * w * (1.0 - y);
		return (sqrt(b * b + 4.0 * w * w * y) - b) * 0.5;
	}
	if (tonemap_mode == 2) {
		vec3 g = y * filmic_raw(vec3(w)).x + FE / FF;
		vec3 a = FA * (g - 1.0), b = FB * (g - FC), c = FD * (g * FF - FE);
		return (-b - sqrt(max(b * b - 4.0 * a * c, vec3(0.0)))) / (2.0 * a);
	}
	if (tonemap_mode == 3) {
		vec3 q = clamp(y * aces_curve(vec3(w * 1.8)).x * ACES_OUT_INV, vec3(0.0), vec3(1.0 / AC - 1e-3));
		vec3 a = 1.0 - q * AC, b = AA - q * AD, c = AB + q * AE;
		return max((sqrt(b * b + 4.0 * a * c) - b) / (2.0 * a) * ACES_IN_INV, vec3(0.0));
	}
	return y;
}
// Light level of a texel: what the bands cut. The lightness (cube root, as OKLab) a mid-grey
// surface (LIGHT_REF) would have in this light, so the bands are as far apart as on such a surface
// before; the light alone gave 1.6x more rings on the demo's stone, and 3x the flicker at a torch.
// rad: the capture before tonemapping; alb: its unlit colour's luminance (>= ALBEDO_MIN).
const float LIGHT_REF = 0.18;
float light_level(vec3 rad, float alb) { return pow(luma(rad) / alb * LIGHT_REF, 1.0 / 3.0); }

uniform vec3 probe_origin;
uniform vec3 face_fwd;
uniform vec3 face_right;
uniform vec3 face_up;

uniform int res = 192;
uniform int ss = 1;   // colour_tex is res * ss per edge (supersampled), depth_tex is res * depth_ss
uniform int depth_ss = 1;   // ss while band_light is on (depth_tex G needs the colour's samples), else 1
// depth_tex pixel of probe texel t: its centre sample (for odd ss the spot a res-sized capture takes).
ivec2 dpx(ivec2 t) { return t * depth_ss + ivec2(depth_ss / 2); }
uniform float max_dist = 100.0;
uniform float expand = 1.1;   // quad growth across depth breaks (>1 narrows the cracks there)
uniform float smooth_tol = 0.02;   // relative 1/depth error still counted as the same surface
const float SKY_GROW = 24.0;       // sky texels bordering geometry reach 12 texels toward it
// Phase 8. Crossfade: the new grid probe shows where the screen Bayer value < fade, the old
// one where it's >= fade, so together they always cover each pixel exactly once.
uniform float fade = 1.0;
uniform bool fade_in = true;
// Eye probe: pushed this fraction further back (along its rays, so its screen position doesn't
// change) so grid splats win wherever both exist; the eye only fills disocclusion holes.
uniform float depth_bias = 0.0;
uniform bool is_eye = false;
// The current grid probe (origin, res, axes, depth faces), for the old grid probe: where the two
// probes see different surfaces (a near silhouette moved), the old one drops out at once instead of
// dithering a ghost. Set by probe_rig.gd.
uniform vec3 grid_origin;
uniform int grid_res = 192;
uniform vec3 grid_fwd[6];
uniform vec3 grid_right[6];
uniform vec3 grid_up[6];
uniform sampler2D grid_depth[6] : filter_nearest;
// Grid texels the probe sees this many times more edge-on than the camera does (long stripes)
// sit behind the eye probe, which sees them squarely. 0 = off.
uniform float grazing_ratio = 0.0;
const float EDGE_BIAS = 0.06;   // grid silhouette texels sit this much further back (more than the eye's)
// Dither fades out between these distances from the camera (end 0 = off).
uniform float far_fade_start = 15.0;
uniform float far_fade_end = 45.0;
// Dither fades out where neighbouring texels already differ by this many bands (0 = off):
// on busy detail (shields, carvings, edges) it only adds speckle; gradients keep it.
uniform float dither_detail = 0.5;
// Texels are world squares of world_cell metres, fixed in the world on the plane facing the
// surface's dominant axis, one colour each (BOX x BOX samples of the probe over it). Probe texels
// (as the reference draws them) change size with the probe's distance to the surface: at a cell
// change near a wall up to 5x, which flickered at a sprint, every 2 m. Also the dither anchor.
// Dither fades out where a square is under 2 px (sub-pixel Bayer = moire). Set by probe_rig.gd.
uniform float world_cell = 0.025;
// Far layer (render_settings far_probe_start; 0 = none): grid probes (layer 0) yield to the far
// probe (layer 1) past far_start metres from layer_center (the current grid probe), and the far
// probe draws nothing nearer. Set by probe_rig.gd.
uniform int layer = 0;
uniform float far_start = 0.0;
uniform vec3 layer_center;
const float FAR_BAND = 2.0;
const float FAR_YIELD = 0.015;   // grid splats out there this much further back: behind far, before the eye
// Old grid probe: drop out where the current grid probe sees a different surface (agree). Off for
// the far probes: they're compared with nothing.
uniform bool agree_test = true;
// Prop probes (render_settings prop_layers): depth has only the props (its sky is empty space, the
// world probes draw the sky), colour the whole scene. occluder_depth: the grid face captured at the
// same spot; where the world is in front, the colour is the world's, so the prop texel is dropped.
uniform bool no_sky = false;
uniform sampler2D occluder_depth : filter_nearest;

varying flat ivec2 texel;
// 1 = a neighbour is a different surface (silhouette / depth break). Such a texel's supersampled
// colour would mix in the other surface while its depth is only its own, so seen from the camera
// (not the probe) it painted a thin line of the foreground's colour across the background.
varying flat int at_break;
varying vec3 world_pos;   // far away for sky texels
varying vec3 surf_pos;    // world_pos before the depth pushes: on the surface (world texel lookup)
varying flat int sky_edge;   // 1 = sky texel bordering geometry (stretched toward it)
varying flat int agree;      // old probe: 1 = the current grid probe sees this same surface

// 1/depth (in max_dist units); 0 = sky. Out-of-face lookups clamp to the edge texel.
float inv_depth(ivec2 t) {
	float d = texelFetch(depth_tex, dpx(clamp(t, ivec2(0), ivec2(res - 1))), 0).r;
	return d >= 0.999 ? 0.0 : 1.0 / max(d, 1e-5);
}

// Neighbouring texels a, b are on one surface if they're close, or if either side's straight
// continuation predicts the other (1/depth is linear across a plane, so grazing floors join too).
// The continuation must hold over 3 texels: on a curved silhouette (pillar edge) the 1/depth steps
// grow toward the edge, so one step could "predict" a thin object behind it, and the quad bridged
// the gap (from the camera: dark dashes floating beside a pillar's sword decor).
bool joined(ivec2 a, ivec2 b) {
	ivec2 s = b - a;
	float ia = inv_depth(a), ib = inv_depth(b);
	if (ia == 0.0 || ib == 0.0) return false;
	float tol = smooth_tol * max(ia, ib);
	if (abs(ib - ia) < tol) return true;
	float ia1 = inv_depth(a - s), ib1 = inv_depth(b + s);
	return (abs(2.0 * ia - ia1 - ib) < tol && abs(2.0 * ia1 - inv_depth(a - 2 * s) - ia) < tol)
			|| (abs(2.0 * ib - ib1 - ia) < tol && abs(2.0 * ib1 - inv_depth(b + 2 * s) - ib) < tol);
}

// World point at the centre of this probe texel's surface.
vec3 texel_pos(ivec2 t) {
	t = clamp(t, ivec2(0), ivec2(res - 1));
	vec2 ndc = (vec2(t) + 0.5) / float(res) * vec2(2.0, -2.0) + vec2(-1.0, 1.0);
	return probe_origin + texelFetch(depth_tex, dpx(t), 0).r * max_dist * (face_fwd + ndc.x * face_right + ndc.y * face_up);
}

// Which grid probe texel (and face f) world point p falls in (inverse of the dir mapping in vertex()).
ivec2 grid_texel(vec3 p, vec3 o, out int f) {
	vec3 d = p - o;
	f = 0;
	float best = -1e9;
	for (int i = 0; i < 6; i++) {
		float k = dot(d, grid_fwd[i]);
		if (k > best) { best = k; f = i; }
	}
	vec2 ndc = vec2(dot(d, grid_right[f]), dot(d, grid_up[f])) / max(best, 1e-5);
	return ivec2(floor(vec2(ndc.x + 1.0, 1.0 - ndc.y) * 0.5 * float(grid_res)));
}

// Constant sampler indices only: a per-vertex index into a sampler array is undefined on some GPUs.
float grid_depth01(int f, ivec2 t) {
	t = dpx(clamp(t, ivec2(0), ivec2(grid_res - 1)));   // the grid probe's depth is sized like this one's
	if (f == 0) return texelFetch(grid_depth[0], t, 0).r;
	if (f == 1) return texelFetch(grid_depth[1], t, 0).r;
	if (f == 2) return texelFetch(grid_depth[2], t, 0).r;
	if (f == 3) return texelFetch(grid_depth[3], t, 0).r;
	if (f == 4) return texelFetch(grid_depth[4], t, 0).r;
	return texelFetch(grid_depth[5], t, 0).r;
}

// This probe face's supersample (colour_tex pixel) that sees world point c, or (-1, -1) where it
// sees another surface there or c is outside this face. Up to 1.5 texels past the face border
// clamps to the border: a world texel straddling the border takes its colour from either side.
// edges: give the texel's centre supersample (where its depth was taken). A texel at a depth break
// can see the surface in front in its other supersamples, so a wall behind a doorway's edge (seen
// from the probe) got a dotted dark line of the edge's colour, tracing the edge's curve where the
// eye probe's area began.
ivec2 supersample_at(vec3 c, bool edges) {
	vec3 d = c - probe_origin;
	float k = dot(d, face_fwd);
	if (k <= 0.0) return ivec2(-1);
	vec2 ndc = vec2(dot(d, face_right), dot(d, face_up)) / k;
	if (max(abs(ndc.x), abs(ndc.y)) > 1.0 + 3.0 / float(res)) return ivec2(-1);
	vec2 f = clamp(vec2(ndc.x + 1.0, 1.0 - ndc.y) * 0.5 * float(res), vec2(0.0), vec2(float(res) - 1e-3));
	ivec2 t = ivec2(f);
	float r = length(d);
	if (abs(distance(texel_pos(t), probe_origin) - r) >= 0.05 * r + 0.02) return ivec2(-1);
	return edges ? t * ss + ivec2(ss / 2) : ivec2(f * float(ss));
}

// World texels: colour = mean of BOX x BOX points over the square, each the supersample that sees
// it (a box filter, whatever the probe's texel size there). One sample at the centre picked fine
// texture detail (mortar lines) by chance near the probe and averaged it far from it.
const int BOX = 4;

// p moved by d2 along the two in-plane axes of dominant axis ax, then back onto the surface (normal
// nu) along ax.
vec3 on_surface(vec3 p, vec3 nu, int ax, vec2 d2) {
	vec3 off = ax == 0 ? vec3(0.0, d2.y, d2.x) : ax == 1 ? vec3(d2.x, 0.0, d2.y) : vec3(d2.x, d2.y, 0.0);
	off[ax] = -dot(nu, off) / nu[ax];
	return p + off;
}

// Probe sees the surface with normal n at p this many times more edge-on than the camera does.
bool grazing(vec3 n, vec3 p, vec3 from, vec3 cam) {
	float cg = abs(dot(n, normalize(p - from)));
	float cc = abs(dot(n, normalize(p - cam)));
	return cc > grazing_ratio * cg;
}

void vertex() {
	texel = ivec2(INSTANCE_ID % res, INSTANCE_ID / res);
	float d01 = texelFetch(depth_tex, dpx(texel), 0).r;
	// Far probe: only geometry past far_start from the grid probe (sky and nearer geometry are the
	// grid probe's). Prop probes: only props the world doesn't hide (see no_sky). Such a quad
	// collapses outside the clip volume, skipping the rest.
	if (d01 >= 0.999 && (no_sky || layer == 1) || layer == 1 && distance(texel_pos(texel), layer_center) < far_start
			|| no_sky && texelFetch(occluder_depth, dpx(texel), 0).r < d01 * 0.98) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	} else {
		bool jr = joined(texel, texel + ivec2(1, 0)), jl = joined(texel, texel - ivec2(1, 0));
		bool jd = joined(texel, texel + ivec2(0, 1)), ju = joined(texel, texel - ivec2(0, 1));
		at_break = jr && jl && jd && ju ? 0 : 1;

		// Corner depth = average 1/depth of the texels around this corner that share our surface,
		// so smooth surfaces become one seamless mesh (exact for planes) and edges stay sharp.
		// QuadMesh corners are +-0.5; texture rows go down, so flip y.
		vec2 c = vec2(VERTEX.x, -VERTEX.y);
		ivec2 s = ivec2(c.x > 0.0 ? 1 : -1, c.y > 0.0 ? 1 : -1);
		ivec2 tx = texel + ivec2(s.x, 0), ty = texel + ivec2(0, s.y);
		bool jx = s.x > 0 ? jr : jl, jy = s.y > 0 ? jd : ju;
		float inv_sum = inv_depth(texel), n = 1.0;
		if (jx) { inv_sum += inv_depth(tx); n += 1.0; }
		if (jy) { inv_sum += inv_depth(ty); n += 1.0; }
		if (jx && jy && joined(tx, texel + s) && joined(ty, texel + s)) { inv_sum += inv_depth(texel + s); n += 1.0; }
		float corner_depth = n / max(inv_sum, 1e-5);

		bool sky = d01 >= 0.999;
		if (sky) {
			// Sky next to sky tiles exactly (no overlap, so stars can't z-fight). Sky next to
			// geometry stretches toward it to fill the sliver the eye sees past the probe's edge.
			jx = inv_depth(tx) == 0.0;
			jy = inv_depth(ty) == 0.0;
			c *= vec2(jx ? 1.0 : SKY_GROW, jy ? 1.0 : SKY_GROW);
		} else {
			// Grow only across depth breaks: overlapping joined neighbours would z-fight.
			c *= vec2(jx ? 1.0 : expand, jy ? 1.0 : expand);
		}
		vec2 uv = (vec2(texel) + 0.5 + c) / float(res);
		vec2 ndc = vec2(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0);
		// For a 90 deg face camera, linear view depth == distance along face_fwd.
		vec3 dir = face_fwd + ndc.x * face_right + ndc.y * face_up;

		if (sky) {
			// Sky texel: centred on the eye and pinned to the far plane (reverse Z: 0 = far),
			// so it sits behind everything and never parallaxes. Directions come from the cube
			// grid, so stars don't crawl when the camera turns. Stretched edge texels sit a hair
			// further back so they only show where nothing else is.
			POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(CAMERA_POSITION_WORLD + dir, 1.0));
			// Any real sky beats any stretched sky: grid 1e-6 > eye 5e-7 > grid stretched 2e-7 > eye
			// stretched 1e-7. Decided per texel, not per corner: per corner, a stretched quad's inner
			// corners sat in front of the eye's sky and smeared the moon/stars down to wall tops.
			bool edge = inv_depth(texel + ivec2(1, 0)) != 0.0 || inv_depth(texel - ivec2(1, 0)) != 0.0
					|| inv_depth(texel + ivec2(0, 1)) != 0.0 || inv_depth(texel - ivec2(0, 1)) != 0.0;
			POSITION.z = POSITION.w * (edge ? (is_eye ? 1e-7 : 2e-7) : (is_eye ? 5e-7 : 1e-6));
			world_pos = vec3(1e6);
			surf_pos = world_pos;
			sky_edge = edge ? 1 : 0;
			agree = 1;
		} else {
			sky_edge = 0;
			agree = 1;
			// Not while fade is 0: the new probe draws nothing yet, and its faces not captured yet still
			// hold an older spot's depth, so props (seen from there in another place, or not at all)
			// dropped out for a frame at each cell change and the eye filled them in (flicker).
			if (fade > 0.0 && fade < 1.0 && !fade_in && agree_test) {
				// Ghost if the current probe sees past this texel's centre at that spot (its texel + 4
				// neighbours all further, 2% slack; sky counts as further): a stretched silhouette texel
				// or a surface that isn't there any more. Something in front of it there is fine: that
				// only hides it from the new probe, the camera may still see it.
				vec3 p = texel_pos(texel);
				int gf;
				ivec2 g = grid_texel(p, grid_origin, gf);
				float k = dot(p - grid_origin, grid_fwd[gf]) / max_dist;
				float lo = 1e9;
				for (int i = 0; i < 5; i++) {
					ivec2 o = i == 0 ? ivec2(0) : i == 1 ? ivec2(1, 0) : i == 2 ? ivec2(-1, 0) : i == 3 ? ivec2(0, 1) : ivec2(0, -1);
					float gd = grid_depth01(gf, g + o);
					if (gd < 0.999) lo = min(lo, gd);
				}
				agree = k * 1.02 >= lo ? 1 : 0;
			}
			surf_pos = probe_origin + corner_depth * max_dist * dir;
			world_pos = probe_origin + corner_depth * max_dist * (1.0 + depth_bias) * dir;
			// A grid texel on the near side of a depth break is its silhouette (and carries its outline).
			// Seen from the camera that edge sits inside the real one, where the eye probe fills the
			// rest with its own outline: a double edge. Push grid edge texels back along the CAMERA ray
			// (same screen spot) behind the eye's 3%, so the eye's edge wins wherever it has one.
			if (!is_eye) {
				float own = inv_depth(texel);
				bool edge = false;
				for (int k = 0; k < 4; k++) {
					ivec2 o = k == 0 ? ivec2(1, 0) : k == 1 ? ivec2(-1, 0) : k == 2 ? ivec2(0, 1) : ivec2(0, -1);
					edge = edge || (inv_depth(texel + o) < own && !joined(texel, texel + o));
				}
				// Edge-on from the probe but not from the camera: one texel is a long stripe on screen.
				// Same push, so the eye probe draws it (at_break 0 = all 4 neighbours on this surface).
				if (grazing_ratio > 0.0 && at_break == 0 && !edge) {
					vec3 n = cross(texel_pos(texel + ivec2(1, 0)) - texel_pos(texel - ivec2(1, 0)),
							texel_pos(texel + ivec2(0, 1)) - texel_pos(texel - ivec2(0, 1)));
					edge = dot(n, n) > 0.0 && grazing(normalize(n), texel_pos(texel), probe_origin, CAMERA_POSITION_WORLD);
				}
				float push = 1.0 + (edge ? EDGE_BIAS : 0.0);
				// Far layer: the grid probes yield to the far probe out there (still filling where it
				// sees nothing), in front of the eye.
				if (layer == 0 && far_start > 0.0 && distance(texel_pos(texel), layer_center) > far_start) {
					push *= 1.0 + FAR_YIELD;
				}
				world_pos = CAMERA_POSITION_WORLD + (world_pos - CAMERA_POSITION_WORLD) * push;
			}
			POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(world_pos, 1.0));
		}
	}
}

void fragment() {
	// Before any discard: derivatives need all pixels. Also the dither gate below.
	vec3 sdx = dFdx(surf_pos);
	vec3 sdy = dFdy(surf_pos);
	vec3 n = cross(sdx, sdy);
	// World square this spot is in (see world_cell). Sky: its probe texel.
	ivec2 cell = texel;
	vec3 nu = vec3(0.0);
	int ax = 0;
	bool surface = world_pos.x < 1e5 && dot(n, n) > 0.0;
	if (surface) {
		nu = normalize(n);
		vec3 an = abs(nu);
		ax = an.x > an.y && an.x > an.z ? 0 : an.y > an.z ? 1 : 2;
		cell = ivec2(floor((ax == 0 ? surf_pos.zy : ax == 1 ? surf_pos.xz : surf_pos.xy) / world_cell));
	}
	if (fade < 1.0) {
		// Grid crossfade: each world square belongs to one grid probe (Bayer value < fade = new, else
		// old), so it switches whole instead of speckling in two colours; the eye probe fills whatever
		// that probe can't see. So surfaces only one probe sees (or only the eye) blend over too,
		// instead of switching on the cell change.
		// The old probe also drops out where the new one sees a different surface (agree).
		if (!fade_in && agree == 0) discard;
		ivec2 p = cell & ivec2(3);
		if (((BAYER[p.y * 4 + p.x] + 0.5) / 16.0 < fade) != fade_in) discard;
	}
	if (layer == 1) {
		// The far probe dithers in over FAR_BAND metres, per world square; the grid probe shows
		// through where it's discarded.
		float k = smoothstep(far_start, far_start + FAR_BAND, distance(world_pos, layer_center));
		ivec2 a = cell & ivec2(3);
		if ((BAYER[a.y * 4 + a.x] + 0.5) / 16.0 >= k) discard;
	}
	ivec2 ct = texel;   // the texel whose colour this pixel shows
	vec3 box = vec3(0.0);
	float abox = 0.0;   // unlit luminance of the same samples (band_light)
	float box_n = 0.0;
	vec2 uv = ax == 0 ? surf_pos.zy : ax == 1 ? surf_pos.xz : surf_pos.xy;
	vec2 cid = vec2(cell);
	if (surface) {
		ivec2 sc = supersample_at(on_surface(surf_pos, nu, ax, (cid + 0.5) * world_cell - uv), false);
		if (sc.x >= 0) ct = sc / ss;   // for dither_detail below
		bool edges = at_break == 1;   // this quad's texel borders a depth break (see supersample_at)
		for (int y = 0; y < BOX; y++) {
			for (int x = 0; x < BOX; x++) {
				ivec2 sp = supersample_at(on_surface(surf_pos, nu, ax, (cid + (vec2(float(x), float(y)) + 0.5) / float(BOX)) * world_cell - uv), edges);
				if (sp.x >= 0) {
					box += to_linear(texelFetch(color_tex, sp, 0).rgb);
					if (band_light) abox += texelFetch(depth_tex, sp, 0).g;
					box_n += 1.0;
				}
			}
		}
	}
	// Colour is captured at res * ss: average the ss x ss block (in linear) so sub-texel detail
	// like floor grout blends in instead of aliasing into dashes and specks.
	vec3 sum = vec3(0.0);
	float asum = 0.0;
	if (box_n > 0.0) {
		sum = box / box_n * float(ss * ss);
		asum = abox / box_n * float(ss * ss);
	} else if (at_break == 1 && ct == texel) {
		// Silhouette: only the centre sample, the spot the depth was taken at (see at_break).
		sum = to_linear(texelFetch(color_tex, ct * ss + ivec2(ss / 2), 0).rgb) * float(ss * ss);
		if (band_light) asum = texelFetch(depth_tex, ct * ss + ivec2(ss / 2), 0).g * float(ss * ss);
	} else {
		for (int y = 0; y < ss; y++) {
			for (int x = 0; x < ss; x++) {
				sum += to_linear(texelFetch(color_tex, ct * ss + ivec2(x, y), 0).rgb);
				if (band_light) asum += texelFetch(depth_tex, ct * ss + ivec2(x, y), 0).g;
			}
		}
	}
	vec3 col = sum / float(ss * ss);
	float alb = asum / float(ss * ss);
	bool lit_bands = band_light && world_pos.x < 1e5 && sky_edge == 0 && alb >= ALBEDO_MIN;
	if (sky_edge == 1) {
		// Stretched sky fills the sliver beside a silhouette, so a star on it smeared into a grey
		// line tracing the edge. Take the darkest sky around it instead: stars are tiny, so it drops them.
		vec3 lo = vec3(1e9);
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				ivec2 t = clamp(texel + ivec2(x, y), ivec2(0), ivec2(res - 1));
				if (texelFetch(depth_tex, dpx(t), 0).r >= 0.999) {
					lo = min(lo, to_linear(texelFetch(color_tex, t * ss + ivec2(ss / 2), 0).rgb));
				}
			}
		}
		col = lo;
	}
	// Dither anchored to the world square (sky: the probe texel): camera and probe independent.
	// Far geometry loses its dither (few texels + dither = speckle); sky (world_pos 1e6) keeps it
	// for the moon halo. Squares under 2 px on screen lose it too (Bayer at sub-pixel = moire), in
	// their most squashed direction: by distance alone, a floor or wall seen at a grazing angle kept
	// it, and the Bayer pattern collapsed into horizontal lines across a lit zone.
	float ds = dither_strength;
	if (far_fade_end > 0.0 && world_pos.x < 1e5) {
		ds *= 1.0 - smoothstep(far_fade_start, far_fade_end, distance(world_pos, CAMERA_POSITION_WORLD));
	}
	if (world_pos.x < 1e5) {
		float px = world_cell * VIEWPORT_SIZE.y * PROJECTION_MATRIX[1][1] * 0.5 / max(-(VIEW_MATRIX * vec4(world_pos, 1.0)).z, 1e-3);
		float ldx = length(sdx);
		float ldy = length(sdy);
		px *= min(ldx, ldy) / max(max(ldx, ldy), 1e-9);   // face-on 1; a grazing floor's rows much less
		ds *= smoothstep(1.0, 2.0, px);
	}
	if (dither_detail > 0.0 && world_pos.x < 1e5) {
		// Range of what the bands cut (lightness, or the light level) over this texel + its 4
		// neighbours (centre samples), in bands.
		float lo = 1e9, hi = -1e9;
		for (int k = 0; k < 5; k++) {
			ivec2 o = k == 0 ? ivec2(0) : k == 1 ? ivec2(1, 0) : k == 2 ? ivec2(-1, 0) : k == 3 ? ivec2(0, 1) : ivec2(0, -1);
			ivec2 c = clamp((ct + o) * ss + ivec2(ss / 2), ivec2(0), ivec2(res * ss - 1));
			vec3 cc = to_linear(texelFetch(color_tex, c, 0).rgb);
			float l = oklab(cc).x;
			if (lit_bands) {
				float ca = texelFetch(depth_tex, c, 0).g;
				if (ca < ALBEDO_MIN) continue;
				l = light_level(untonemap(cc), ca);
			}
			lo = min(lo, l);
			hi = max(hi, l);
		}
		ds *= 1.0 - smoothstep(dither_detail * 0.5, dither_detail, max(hi - lo, 0.0) * float(bands));
	}
	if (lit_bands) {
		// Light level cut into bands, then the capture scaled to that light (keeps its hue), and
		// tonemapped again. albedo_bands > 0 also cuts the surface's own lightness into steps fixed to
		// the texture, so texture detail is flattened as the old look did, but light doesn't move it.
		vec3 rad = untonemap(col);
		float s = light_level(rad, alb);
		float n = float(bands);
		float l = max(floor(s * n + bayer(cell & ivec2(3)) * ds + 0.5) / n, 0.0);
		float k = pow(l / max(s, 1e-4), 3.0);
		if (albedo_bands > 0) {
			float la = pow(alb, 1.0 / 3.0);
			float na = float(albedo_bands);
			float alb_w = alb;
			if (surface) {
				float wsum = 0.0, wn = 0.0;
				for (int y = 0; y < ALB_WIN; y++) {
					for (int x = 0; x < ALB_WIN; x++) {
						vec2 wo = (vec2(float(x), float(y)) - float(ALB_WIN - 1) * 0.5) * ALB_SPACING;
						ivec2 wp = supersample_at(on_surface(surf_pos, nu, ax, (cid + 0.5 + wo) * world_cell - uv), false);
						float g = wp.x >= 0 ? texelFetch(depth_tex, wp, 0).g : -1.0;
						if (abs(g / alb - 1.0) < ALB_KEEP) { wsum += g; wn += 1.0; }
					}
				}
				if (wn > 0.0) alb_w = wsum / wn;
			}
			float x = pow(alb_w, 1.0 / 3.0) * na;
			float q = floor(x) + smoothstep(0.0, 1.0, fract(x));
			k *= pow(max(q, 1.0) / na / la, 3.0);
		}
		vec3 c = clamp(tonemap(rad * k), vec3(0.0), vec3(1.0));
		ALBEDO = palette_snap(c, oklab(c));
	} else {
		ALBEDO = posterize_ds(to_srgb(col), cell & ivec2(3), ds);
	}
	// Fog after posterize, as a smooth haze: before it, the fog's slow gradient across a wall near a
	// band threshold became a hard-edged disc of the lighter band around the camera.
	ALBEDO = apply_fog(ALBEDO, distance(surf_pos, CAMERA_POSITION_WORLD), world_pos.x >= 1e5, ivec2(FRAGCOORD.xy));
	ALBEDO = mix(ALBEDO, debug_tint.rgb, debug_tint.a);
	if (debug_mode == 1) {
		ivec2 g = cell;
		ALBEDO = (g.x + g.y) % 2 == 0 ? vec3(0.9, 0.9, 0.9) : vec3(0.05, 0.25, 0.6);
	}
}
