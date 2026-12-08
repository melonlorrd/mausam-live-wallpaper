// Shared by every .metal file. ShaderLibrary inlines this file in place of `#include "Common.h"`,
// because makeLibrary(source:) cannot resolve includes. Structs here are mirrored in
// Rendering/ShaderTypes.swift (task 2.1); keep both in step.
#include <metal_stdlib>
using namespace metal;

// Interleaved gradient noise (Jimenez 2014), in [0, 1). Used for dithering (D13).
static inline float interleavedGradientNoise(float2 pixel) {
    return fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715))));
}

struct FullScreenVertex {
    float4 position [[position]];
    float2 uv;  // (0, 0) at the top-left of the screen
};

// Full-screen triangle from vertex_id 0, 1, 2; no vertex buffer.
static inline FullScreenVertex fullScreenTriangle(uint vid) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FullScreenVertex out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(p.x, 1.0 - p.y);
    return out;
}

// Shared structs (docs/rendering.md, Shared structs). Mirrored in Rendering/ShaderTypes.swift;
// ShaderTypesLayoutTests compares sizes and offsets on both sides.

struct Particle {          // 32 bytes
    float2 position;       // region UV
    float2 previous;       // region UV, last frame
    float  age;            // seconds
    float  lifetime;       // seconds
    uint   seed;
    float  _pad;
};

struct FrameUniforms {           // 88 bytes
    float  time;                 // seconds since app start
    float  dt;                   // seconds
    float  fieldBlend;           // FieldFrame.blend
    float  sceneFade;            // 0..1, region-change and startup fade
    float2 velocityScale;        // (1/(m·W), -1/(m·H)) · visualTimeScale; m = metersPerDegree
    float2 regionSize;           // (W, H) map degrees
    float2 regionCenter;         // (lat0, lon0) degrees
    float2 gridSize;             // (columns, rows)
    float  gridSpacing;          // s
    float  trailFade;            // per-frame multiplier
    float  particleAlpha;
    float  lineWidthPixels;      // in trail texture pixels
    float  sunElevation;         // degrees
    float  sunAzimuth;           // degrees
    float  cloudOpacity;         // 0 when clouds are off
    float  coastlineOpacity;     // 0 when coastlines are off
    uint   particleCount;
    uint   frameIndex;
};

struct DisplayUniforms {         // 24 bytes
    float2 regionUVScale;        // aspect-fill scale, data-model.md
    float2 drawableSize;         // pixels
    float2 trailSize;            // pixels
};

// Region UV (0,0 = north-west corner) to grid texture coordinates; texel centres sit on grid points,
// with one margin cell on every side (docs/location-and-regions.md, Sampling the grid from region UV).
static inline float2 gridTexCoord(float2 regionUV, constant FrameUniforms &frame) {
    return (regionUV * frame.regionSize / frame.gridSpacing + 1.5) / frame.gridSize;
}

constexpr sampler gridSampler(address::clamp_to_edge, filter::linear);

// Wind in m/s (u east, v north), blended between the two field hours.
static inline float2 sampleWind(texture2d<float> wind0, texture2d<float> wind1, float2 regionUV,
                                constant FrameUniforms &frame) {
    float2 tc = gridTexCoord(regionUV, frame);
    return mix(wind0.sample(gridSampler, tc).xy, wind1.sample(gridSampler, tc).xy, frame.fieldBlend);
}

// Standard 32-bit PCG hash (docs/rendering.md); ParticleMath.pcgHash is the Swift twin.
static inline uint pcgHash(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

static inline float rand01(uint x) {
    return float(x) / 4294967295.0;
}
