// DS final composite pass, run over the world raster before its nearest
// upscale to presentation resolution.
// sceneColor target (the map shader's color-only output) and the same-resolution
// renderState target (map.glsl's WORLD_MRT state output: red edge polygon ID, green
// DS-quantized depth, and blue per-polygon fog gate; compact translucent
// ownership is supplied separately in exact mode. It resolves each pixel:
// scene candidate -> fog(scene) and, when marked, edge candidate
// vec4(edgeColorFor(id), scene.a) -> fog(edge candidate), then the project's
// current antialias approximation (50% mix of the two fogged candidates when
// u_antialiasEnabled, plus a 20% single-texel background contribution on
// staircase foreground corners). Fog is therefore applied per candidate before any
// mix, so fog alpha is also resolved before the AA interpolation.
//
// Both candidates share the center pixel's single depth and fog gate. A future
// exact DS path would fog distinct top and lower buffers with their own depth
// and fog state before coverage; this pass has only one depth/fog state and
// cannot model that distinction, so the limitation is documented rather than
// hidden. Exact mode uses compact state A/B to select the effective fog gate;
// edge ID/depth always remain in the immutable renderState.
//
// The color and state targets have identical bounded world-raster dimensions
// and identical screen-space coverage (see GxRenderer:_ensureTargets). The
// state texture is
// nearest-filtered; every sample snaps/clamps to a render-state pixel center
// explicitly rather than relying on the sampler's own filtering/clamp
// behavior. The neighbor probes sample at a distance of u_edgeRadiusPx
// integer render-state pixels -- the rounded field logical pixel scale
// (referenceFrame.height / 192 * camera zoom, minimum 1; see
// FieldViewport:logicalPixelScale and GxRenderer:draw) -- so DS-relative
// edge width is a sampling distance over the world-raster state, not a
// block of host pixels owned by one coarse state texel.
//
// GBATEK ("4000330h..33Fh - EDGE_COLOR") defines the edge rule: a pixel is
// marked when at least one of its four surrounding pixels (up, down, left,
// right -- no diagonals) has a different polygon ID *and* the marked pixel's
// depth is strictly less than that neighbour's, i.e. the marked pixel is in
// front. The depth condition is what suppresses coplanar boundaries: adjacent
// ground batches and flat shadow decals carry different polygon IDs but no
// depth step, so they are never marked. The edge color is chosen by the
// marked pixel's own ID, indexed as id >> 3. The depth comparison is a strict
// integer-domain inequality, never a tolerance-scaled float heuristic.
//
// The green channel holds the DS Z-buffer depth map.glsl computes (see its
// dsZbufferDepth) rather than raw window Z: the DS 24-bit Z domain preserves
// depth separation across the whole field far better than a raw 24-bit
// window-Z quantization would, so silhouette steps for short field objects
// stay well above any usable threshold and mark as they do on hardware. The
// DS field camera selects GX_BUFFERMODE_Z (HGSS Camera_ApplyPerspectiveType;
// see map.glsl's header), so the depth is the DS Z-buffer conversion of
// the host fragment's normalized window depth, evaluated exactly per the
// pinned melonDS formula (windowZ -> ndcZ = 2*windowZ - 1, ndcZ scaled by
// 0x4000 with truncation toward zero, +0x3FFF, *0x200, clamped to
// 0..0xFFFFFF). Projection, rasterization, and interpolation remain
// host-side -- only the depth-domain conversion is exact DS. Fog's depth input
// is this same DS Z depth, used
// directly without any camera-far rescaling; the density/blend
// arithmetic below is the exact melonDS sequencing, applied to that depth.
//
// Only opaque geometry participates in edge marking -- "Edge Marking is
// applied ONLY to opaque polygons (including wire-frames)". Ordinary
// translucent and mixed-translucent draws never touch renderState
// (GxRenderer's state pass only draws opaque/cutout/mixed-opaque/wireframe),
// so this pass never observes a translucent fragment's own id/depth/fog gate.
//
// Edge compositing replaces scene RGB outright (hardware behavior) rather than
// alpha-mixing with it; there is no alpha-mix uniform on this path. HGSS field
// rendering additionally enables 3D antialiasing (G3X_AntiAlias(TRUE)), which
// this project approximates as 50% coverage at a marked edge
// (3DFinalPassEdgeFS.glsl); u_antialiasEnabled selects that coverage mix vs.
// the flat replacement. This 50% mix is the project's current approximation,
// not exact DS lower-pixel coverage generation. A second, purely local step
// softens staircase corners: a marked pixel with a behind-neighbor on both a
// horizontal and a vertical side blends 20% of one fogged horizontal
// background neighbor into the resolved color. The background sample steps
// exactly one world-raster texel (never u_edgeRadiusPx, which is the
// DS-style marking width and grows with raster resolution), is fogged with
// its own gate and depth exactly once, and contributes no RGB when fully
// transparent. This is a visual approximation, not DS hardware coverage: it
// never looks past one texel, prefers the left neighbor, and misses
// polygons sharing one ID.
//
// Fog (melonDS src/GPU3D_Soft.cpp, SoftRenderer3D::CalculateFogDensity and the
// post-density blend in SoftRenderer3D::RenderPixel; see tests/support/DsFog.lua
// for the independently hand-verified pure-Lua transcription this mirrors):
// both the global gate (u_fogEnabled, DISP3DCNT) and this pixel's own
// per-polygon gate (center state's blue channel, POLYGON_ATTR FOG_ENABLE) must
// be set. The density index derives from the depth (offset by
// u_fogOffsetDepth, already converted from the raw G3X FOG_OFFSET register by
// GxRenderer -- *0x200 -- once per frame, not per pixel), shifted by the
// preset's slope (u_fogShift), and interpolated across the 32-entry density
// table with both endpoints duplicated. RGB blends in the 6-bit combiner
// domain (fogColor6/fragmentRgb6) with a truncating divide by 128 (density
// is 0..128, not 0..127). Alpha blends the same way, in the 5-bit domain
// (u_fogAlpha against the source alpha quantized to 5 bits) -- this draw's
// output alpha is real data consumed verbatim by GxRenderer's "replace"/
// "premultiplied" composite blend, not by the host's default alpha
// compositing (see GxRenderer.lua's draw path for why that blend mode is
// required once this alpha is meaningful).

#ifdef PIXEL
uniform Image u_renderState;
#ifdef EXACT_FOG_STATE
uniform Image u_translucentState;
#endif
uniform highp vec2 u_stateSize; // the state target's actual width/height (not its reciprocal)
uniform int u_edgeRadiusPx; // integer sampling distance: the rounded field logical pixel scale, >= 1
uniform vec3 u_edgeColors[8];
uniform bool u_antialiasEnabled;

// HGSS's real clear/rear-plane polygon ID and the domain maximum every real
// draw's u_polygonId is normalized by (GxRenderer.CLEAR_POLYGON_ID; see
// GxRenderer.lua). Named so the encode (Lua) and decode (here) sides cannot
// silently drift apart.
const float CLEAR_POLYGON_ID = 63.0;

// Snap a color-space UV to the center of the render-state pixel it falls in,
// clamped to the state texture's edge, so the sample is exact -- the state
// raster shares the color raster's dimensions, so this is a one-to-one
// mapping that only ever adjusts for rasterization rounding, never for a
// resolution gap (sampling may derive from the color UV but must
// snap/clamp to the render-state pixel center before the neighbor probes).
vec2 statePixelCenter(vec2 uv)
{
  vec2 clamped = clamp(uv, vec2(0.0), vec2(1.0) - 0.5 / u_stateSize);
  vec2 pixel = floor(clamped * u_stateSize);
  return (pixel + vec2(0.5)) / u_stateSize;
}

// The rear-plane state (GxRenderer's state clear): polygon id 63 (the real
// HGSS clear/rear-plane id, not an out-of-domain sentinel), the farthest
// quantized depth (DS_DEPTH_MAX, the 24-bit maximum -- the clear/rear plane
// stays at 0xFFFFFF even though a geometry fragment at windowZ == 1 maps to
// 0xFFFE00 under the DS Z conversion), and no fog gate. Used for any state
// sample that falls outside the logical screen -- a neighbor probe past the
// screen edge must behave like the rear plane, not like a clamped copy of the
// center pixel (which would suppress a silhouette at the screen boundary).
// Only the RGB channels are read here (the edge/fog pass never samples the
// alpha is zero; compact translucent ownership lives in a separate target.
highp vec3 rearPlaneState()
{
  return vec3(1.0, 16777215.0, 0.0);
}

// Sample the render-state texture at a snapped, clamped pixel center. Off-
// screen samples return the rear-plane state; only in-bounds neighbor
// positions are clamped to the state texture edge (see marked below).
highp vec3 stateSample(vec2 uv)
{
  if (uv.x < 0.0 || uv.y < 0.0 || uv.x >= 1.0 || uv.y >= 1.0) {
    return rearPlaneState();
  }
#ifdef RENDER_STATE_RGBA8
  highp vec4 raw = Texel(u_renderState, statePixelCenter(uv));
  float rb = floor(raw.r * 255.0 + 0.5);
  float polyId = mod(rb, 128.0) / 63.0;
  highp float depth = floor(raw.g * 255.0 + 0.5) * 65536.0
                    + floor(raw.b * 255.0 + 0.5) * 256.0
                    + floor(raw.a * 255.0 + 0.5);
  float fog = rb >= 127.5 ? 1.0 : 0.0;
  return vec3(polyId, depth, fog);
#else
  return Texel(u_renderState, statePixelCenter(uv)).rgb;
#endif
}

bool marked(vec2 centerUv, vec2 offset, float centerId, highp float centerDepth)
{
  highp vec3 neighborSample = stateSample(centerUv + offset);
  bool differentId = abs(neighborSample.r - centerId) > 0.5 / CLEAR_POLYGON_ID;
  // Strictly less, no tolerance -- the marked pixel must be in front.
  bool centerInFront = centerDepth < neighborSample.g;
  return differentId && centerInFront;
}

// Fog state (see file header): the global gate, the fog color (normalized
// c/31, widened to the 6-bit combiner domain like every other color), the
// 32-entry density table (raw bytes, 0..255), the depth offset already
// converted into the same domain as finalState's depth channel, and the
// preset's slope (used directly as the density shift exponent).
uniform bool u_fogEnabled;
uniform vec3 u_fogColor;
// The 32-entry density table packed as 8 distinctly-named vec4s
// (u_fogTable0..u_fogTable7), one per 4-entry group. LÖVE 11.5 fills only
// the first vec4 of a `vec4[N]` array uniform when sent a flat table, so a
// single-array delivery could never reach entries past index 0; each group
// is therefore its own named uniform, sent separately (GxRenderer:_sendFog)
// and read back out via fogTableEntry below.
uniform vec4 u_fogTable0;
uniform vec4 u_fogTable1;
uniform vec4 u_fogTable2;
uniform vec4 u_fogTable3;
uniform vec4 u_fogTable4;
uniform vec4 u_fogTable5;
uniform vec4 u_fogTable6;
uniform vec4 u_fogTable7;
uniform highp float u_fogOffsetDepth;
uniform float u_fogShift;
uniform float u_fogAlpha;

// melonDS CalculateFogDensity's numeric domain (SoftRenderer3D, GPU3D_Soft.cpp).
const float FOG_DEPTH_QUANTUM = 4.0;      // (z >> 2) before applying fogShift
const highp float FOG_INTERVAL_SPAN = 131072.0; // 0x20000: one density-table interval's width, and the interpolation-fraction domain
const float FOG_TABLE_LAST_ID = 32.0;     // out-of-range densityId clamps here (densityFrac forced to 0)
const float FOG_DENSITY_SATURATE = 127.0; // raw density >= this saturates to FOG_BLEND_DOMAIN
const float FOG_BLEND_DOMAIN = 128.0;     // density's own domain (0..128) and the blend equations' divisor

// 5-bit (0-31) color component -> the combiner's 6-bit (0-63) domain
// (melonDS GPU3D_Soft.cpp color conversion): 0 stays 0, any non-zero n
// becomes 2n+1. Mirrors map.glsl's expand5to6/expand5to6v exactly; duplicated
// here rather than shared because GLSL has no cross-shader-source include.
float expand5to6(float c5)
{
  return c5 <= 0.0 ? 0.0 : c5 * 2.0 + 1.0;
}

vec3 expand5to6v(vec3 c5)
{
  return vec3(expand5to6(c5.x), expand5to6(c5.y), expand5to6(c5.z));
}

// Index the 32-entry fog density table, duplicating both endpoints: indices
// <=0 and >=33 both collapse to entry 0/31 respectively, which is exactly the
// "expanded" 34-entry table CalculateFogDensity interpolates against (see
// tests/support/DsFog.lua's expandedEntry, the pure-Lua reference this
// mirrors) -- the raw table is 32 entries, but the interpolation lookup is
// always evaluated in the 34-entry duplicated-endpoint domain.
float fogTableEntry(int index)
{
  int clamped = index;
  if (clamped < 0) {
    clamped = 0;
  } else if (clamped > 31) {
    clamped = 31;
  }
  int group = clamped / 4;
  int component = clamped - group * 4;
  vec4 value;
  if (group == 0) {
    value = u_fogTable0;
  } else if (group == 1) {
    value = u_fogTable1;
  } else if (group == 2) {
    value = u_fogTable2;
  } else if (group == 3) {
    value = u_fogTable3;
  } else if (group == 4) {
    value = u_fogTable4;
  } else if (group == 5) {
    value = u_fogTable5;
  } else if (group == 6) {
    value = u_fogTable6;
  } else {
    value = u_fogTable7;
  }
  if (component == 0) {
    return value.x;
  } else if (component == 1) {
    return value.y;
  } else if (component == 2) {
    return value.z;
  }
  return value.w;
}

// SoftRenderer3D::CalculateFogDensity's exact integer sequencing, evaluated
// in floats (every intermediate is an exact integer within float32's 24-bit
// mantissa for this pipeline's depth/table domains).
float fogDensity(float depthValue)
{
  float fogDensityId;
  float fogDensityFraction;
  if (depthValue < u_fogOffsetDepth) {
    fogDensityId = 0.0;
    fogDensityFraction = 0.0;
  } else {
    float shifted = floor((depthValue - u_fogOffsetDepth) / FOG_DEPTH_QUANTUM) * pow(2.0, u_fogShift);
    fogDensityId = floor(shifted / FOG_INTERVAL_SPAN);
    if (fogDensityId >= FOG_TABLE_LAST_ID) {
      fogDensityId = FOG_TABLE_LAST_ID;
      fogDensityFraction = 0.0;
    } else {
      fogDensityFraction = shifted - fogDensityId * FOG_INTERVAL_SPAN;
    }
  }
  int fogDensityIdInt = int(fogDensityId);
  float lo = fogTableEntry(fogDensityIdInt);
  float hi = fogTableEntry(fogDensityIdInt + 1);
  float density = floor((lo * (FOG_INTERVAL_SPAN - fogDensityFraction) + hi * fogDensityFraction) / FOG_INTERVAL_SPAN);
  if (density >= FOG_DENSITY_SATURATE) {
    density = FOG_BLEND_DOMAIN;
  }
  return density;
}

// One RGB component's fog blend (6-bit combiner domain),
// SoftRenderer3D::RenderPixel's post-density step: a truncating divide by
// 128 (density is 0..128), not 127.
float fogBlendComponent(float component, float fogComponent, float density)
{
  return floor((fogComponent * density + component * (FOG_BLEND_DOMAIN - density)) / FOG_BLEND_DOMAIN);
}

// Fog a single candidate with the center state's depth and fog gate. Keeps
// the existing integer RGB6/alpha5 conversion, density interpolation,
// color-mode gate, alpha fog, and /128 arithmetic exactly -- only the
// candidate's own RGB/alpha inputs vary. Both the scene and edge candidates
// are fogged with the same center state; there is no per-candidate depth or
// per-candidate fog gate in this single-buffer approximation. State A is not
// read.
vec4 applyFog(vec4 src, float fogGate, float depth)
{
  if (!u_fogEnabled || fogGate <= 0.5) {
    return src;
  }
  float density = fogDensity(depth);
  vec3 fogColor6 = expand5to6v(floor(u_fogColor * 31.0 + 0.5));
  vec3 srcRgb6 = floor(src.rgb * 63.0 + 0.5);
  vec3 blendedRgb6 = vec3(
    fogBlendComponent(srcRgb6.x, fogColor6.x, density),
    fogBlendComponent(srcRgb6.y, fogColor6.y, density),
    fogBlendComponent(srcRgb6.z, fogColor6.z, density)
  );
  vec3 outRgb = blendedRgb6 / 63.0;
  float srcAlpha5 = floor(src.a * 31.0 + 0.5);
  float blendedAlpha5 = fogBlendComponent(srcAlpha5, u_fogAlpha, density);
  float outA = blendedAlpha5 / 31.0;
  return vec4(outRgb, outA);
}

vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen_coords)
{
  vec4 scene = Texel(tex, uv);
  highp vec3 center = stateSample(uv);
  float centerId = center.r;
  highp float centerDepth = center.g;
#ifdef EXACT_FOG_STATE
  vec4 translucent = Texel(u_translucentState, statePixelCenter(uv));
  float centerFogGate = translucent.a > 0.0 ? translucent.b : center.b;
#else
  float centerFogGate = center.b;
#endif
  int centerPolygonId = int(floor(centerId * CLEAR_POLYGON_ID + 0.5));

  // Every legitimately encoded id (real draws and the clear/rear-plane entry
  // alike) decodes into 0..63; this is a cheap defensive guard against
  // malformed upstream data, not a sentinel check -- well-formed input can
  // never reach it. Malformed data skips both edge marking and fog.
  if (centerPolygonId > int(CLEAR_POLYGON_ID)) {
    return scene;
  }

  vec2 stateTexel = 1.0 / u_stateSize;
  float radius = float(u_edgeRadiusPx);
  vec2 dx = vec2(radius * stateTexel.x, 0.0);
  vec2 dy = vec2(0.0, radius * stateTexel.y);
  // The four orthogonal neighbor probes at one integer edge radius, never
  // diagonals. In-bounds neighbor positions clamp to the state texture
  // edge (the state sample itself snaps to the clamped pixel center);
  // probes past the logical screen edge fall back to the rear-plane state
  // in stateSample.
  bool isMarked =
    marked(uv, dx, centerId, centerDepth)
    || marked(uv, -dx, centerId, centerDepth)
    || marked(uv, dy, centerId, centerDepth)
    || marked(uv, -dy, centerId, centerDepth);

  // Candidate-based resolve: fog each candidate with the center state's
  // single depth/fog gate, then mix the fogged candidates. No-edge pixels
  // receive only the fogged scene; edge pixels with AA disabled receive the
  // fogged edge candidate; edge pixels with AA enabled receive 50% of each
  // fogged candidate. The 50% step is the project's current approximation,
  // not exact hardware lower-pixel coverage; both candidates share the
  // center depth/fog state, and fog alpha is resolved before the mix.
  //
  // Geometry-aware corner smoothing continues below for AA-enabled marked
  // pixels only: staircase corners blend 20% of one fogged single-texel
  // background neighbor into the resolved color. Straight silhouettes,
  // coplanar boundaries, background pixels, and interior pixels all return
  // above or at the gate below with no extra sampling.
  vec4 sceneFogged = applyFog(scene, centerFogGate, centerDepth);
  vec4 resolved = sceneFogged;
  if (isMarked) {
    vec3 edgeColor = u_edgeColors[centerPolygonId / 8];
    vec4 edgeCandidate = vec4(edgeColor, scene.a);
    vec4 edgeFogged = applyFog(edgeCandidate, centerFogGate, centerDepth);
    resolved = u_antialiasEnabled
      ? mix(sceneFogged, edgeFogged, 0.5)
      : edgeFogged;
  }

  // Most pixels finish here: no additional state or color texture samples
  // for interior pixels.
  if (!u_antialiasEnabled || !isMarked) {
    return resolved;
  }

  // Single-texel corner probes: one actual world-raster pixel, NOT
  // u_edgeRadiusPx. The edge radius is the DS-style marking width, which
  // grows with raster resolution; reusing it for the color sample would
  // smooth whole neighborhoods at high raster scales instead of one texel.
  vec2 pixelUv = statePixelCenter(uv);
  vec2 pixelStep = 1.0 / u_stateSize;
  bool left = marked(pixelUv, vec2(-pixelStep.x, 0.0), centerId, centerDepth);
  bool right = marked(pixelUv, vec2(pixelStep.x, 0.0), centerId, centerDepth);
  bool up = marked(pixelUv, vec2(0.0, -pixelStep.y), centerId, centerDepth);
  bool down = marked(pixelUv, vec2(0.0, pixelStep.y), centerId, centerDepth);

  // Only soften staircase corners, not straight boundaries.
  if (!(left || right) || !(up || down)) {
    return resolved;
  }

  // One qualifying horizontal background neighbor. This is intentionally
  // minimal: no multi-tap filter, no directional weighting.
  vec2 backgroundUv = pixelUv + (left ? vec2(-pixelStep.x, 0.0) : vec2(pixelStep.x, 0.0));

  // Never sample scene color outside the render target.
  if (backgroundUv.x < 0.0 || backgroundUv.y < 0.0 || backgroundUv.x >= 1.0 || backgroundUv.y >= 1.0) {
    return resolved;
  }

  // Scene and state are sampled at the same pixel; the background candidate
  // is fogged with its own gate and depth, exactly once.
  highp vec3 backgroundState = stateSample(backgroundUv);
  vec4 background = Texel(tex, backgroundUv);
  vec4 backgroundFogged = applyFog(background, backgroundState.b, backgroundState.g);

  const float CORNER_BLEND = 0.20;

  // Approximate the DS coverage rule: transparent background does not inject
  // arbitrary RGB, but alpha still blends.
  if (backgroundFogged.a > 0.0) {
    resolved.rgb = mix(resolved.rgb, backgroundFogged.rgb, CORNER_BLEND);
  }
  resolved.a = mix(resolved.a, backgroundFogged.a, CORNER_BLEND);

  return resolved;
}
#endif
