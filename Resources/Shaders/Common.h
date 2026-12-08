// Shared by every .metal file. ShaderLibrary inlines this file in place of `#include "Common.h"`,
// because makeLibrary(source:) cannot resolve includes. Structs here are mirrored in
// Rendering/ShaderTypes.swift (task 2.1); keep both in step.
#include <metal_stdlib>
using namespace metal;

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

// Colour spaces: palette tokens are sRGB hex (docs/visual-design.md); blending happens in linear RGB.
static inline float3 srgbToLinear(float3 c) {
    return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045);
}

static inline float3 linearToSrgb(float3 c) {
    c = max(c, 0.0);
    return select(1.055 * pow(c, 1.0 / 2.4) - 0.055, c * 12.92, c <= 0.0031308);
}

// Palette keys at sun elevations -12 (night), -4 (twilight), +4 (golden), +15 (day), as sRGB 0-255.
constant float paletteElevations[4] = { -12.0, -4.0, 4.0, 15.0 };
constant float3 windLowKeys[4]  = { float3(0x0E, 0x4A, 0x55), float3(0x2A, 0x45, 0x60), float3(0x5A, 0x4A, 0x55), float3(0x4C, 0x6E, 0x85) };
constant float3 windMidKeys[4]  = { float3(0x4F, 0xB3, 0xC8), float3(0x8A, 0xA6, 0xD0), float3(0xE0, 0xB4, 0x8A), float3(0xA9, 0xCC, 0xE0) };
constant float3 windHighKeys[4] = { float3(0xD8, 0xF4, 0xFF), float3(0xE8, 0xE4, 0xFF), float3(0xFF, 0xE6, 0xC8), float3(0xF2, 0xFA, 0xFF) };

// A palette token at the given sun elevation, interpolated linearly in linear RGB between keys and
// held constant below the first key and above the last.
static inline float3 paletteColour(constant float3 keys[4], float elevation) {
    if (elevation <= paletteElevations[0]) return srgbToLinear(keys[0] / 255.0);
    for (int i = 0; i < 3; i++) {
        if (elevation <= paletteElevations[i + 1]) {
            float t = (elevation - paletteElevations[i]) / (paletteElevations[i + 1] - paletteElevations[i]);
            return mix(srgbToLinear(keys[i] / 255.0), srgbToLinear(keys[i + 1] / 255.0), t);
        }
    }
    return srgbToLinear(keys[3] / 255.0);
}

// Particle colour by wind speed in m/s (docs/rendering.md, 2. Trail pass), linear RGB.
static inline float3 particleColour(float speed, float elevation) {
    float k = pow(clamp(speed / 20.0, 0.0, 1.0), 0.7);
    float3 low = paletteColour(windLowKeys, elevation);
    float3 mid = paletteColour(windMidKeys, elevation);
    float3 high = paletteColour(windHighKeys, elevation);
    return k < 0.5 ? mix(low, mid, k * 2.0) : mix(mid, high, (k - 0.5) * 2.0);
}

// Fade in over the first 15% of a particle's life and out over the last 25%.
static inline float lifeEnvelope(float t) {
    return smoothstep(0.0, 0.15, t) * (1.0 - smoothstep(0.75, 1.0, t));
}

// Aspect-fill between display UV and region UV (docs/data-model.md, Display UV).
static inline float2 displayToRegionUV(float2 displayUV, constant DisplayUniforms &display) {
    return 0.5 + (displayUV - 0.5) * display.regionUVScale;
}

static inline float2 regionToDisplayUV(float2 regionUV, constant DisplayUniforms &display) {
    return 0.5 + (regionUV - 0.5) / display.regionUVScale;
}

constant float3 bgTopKeys[4]    = { float3(0x05, 0x08, 0x0F), float3(0x0B, 0x10, 0x20), float3(0x1A, 0x1F, 0x33), float3(0x1B, 0x2A, 0x3D) };
constant float3 bgBottomKeys[4] = { float3(0x0A, 0x13, 0x24), float3(0x1A, 0x1A, 0x33), float3(0x2E, 0x2A, 0x3A), float3(0x24, 0x38, 0x4F) };

// Interleaved gradient noise animated over 64 frames (docs/rendering.md, 5. Composite), in [0, 1).
static inline float ign(float2 pixel, uint frameIndex) {
    return fract(52.9829189 * fract(dot(pixel + 5.588238 * float(frameIndex % 64u), float2(0.06711056, 0.00583715))));
}

// Land, coast and city-light tokens (docs/visual-design.md, Palette).
constant float landTintKeys[4]  = { 1.15, 1.12, 1.10, 1.08 };
constant float3 coastGlowKeys[4] = { float3(0x1B, 0x3A, 0x4A), float3(0x2A, 0x35, 0x50), float3(0x4A, 0x40, 0x48), float3(0x3A, 0x54, 0x68) };
// cityLight: #FFB866 at night, x 0.6 at twilight, none from golden hour on (sRGB 0-255 before scaling).
constant float3 cityLightKeys[4] = { float3(0xFF, 0xB8, 0x66), float3(0xFF, 0xB8, 0x66) * 0.6, float3(0.0), float3(0.0) };

// A scalar palette token (no colour conversion), interpolated like paletteColour.
static inline float paletteScalar(constant float keys[4], float elevation) {
    if (elevation <= paletteElevations[0]) return keys[0];
    for (int i = 0; i < 3; i++) {
        if (elevation <= paletteElevations[i + 1]) {
            float t = (elevation - paletteElevations[i]) / (paletteElevations[i + 1] - paletteElevations[i]);
            return mix(keys[i], keys[i + 1], t);
        }
    }
    return keys[3];
}

// Region UV to (latitude, longitude) in degrees (docs/data-model.md, Coordinate spaces).
// Longitude may leave [-180, 180); the static-texture sampler repeats horizontally, so no wrap is needed.
static inline float2 regionUVToLatLon(float2 regionUV, constant FrameUniforms &frame) {
    float x = (regionUV.x - 0.5) * frame.regionSize.x;   // map degrees, east positive
    float y = (0.5 - regionUV.y) * frame.regionSize.y;   // map degrees, north positive
    float lat0 = frame.regionCenter.x;
    float lon0 = frame.regionCenter.y;
    return float2(lat0 + y, lon0 + x / cos(lat0 * M_PI_F / 180.0));
}

// Global equirectangular texture coordinates for (lat, lon) (docs/rendering.md, 5. Composite).
static inline float2 globalTexCoord(float2 latLon) {
    return float2((latLon.y + 180.0) / 360.0, (90.0 - latLon.x) / 180.0);
}

constexpr sampler globalSampler(s_address::repeat, t_address::clamp_to_edge, filter::linear);

// 2D simplex noise in [-1, 1] (Ashima Arts / Stefan Gustavson, MIT; the standard GLSL formulation).
static inline float3 permute289(float3 x) { return fmod(((x * 34.0) + 1.0) * x, 289.0); }

static inline float simplexNoise(float2 v) {
    const float4 C = float4(0.211324865405187, 0.366025403784439, -0.577350269189626, 0.024390243902439);
    float2 i = floor(v + dot(v, C.yy));
    float2 x0 = v - i + dot(i, C.xx);
    float2 i1 = (x0.x > x0.y) ? float2(1.0, 0.0) : float2(0.0, 1.0);
    float4 x12 = x0.xyxy + C.xxzz;
    x12.xy -= i1;
    i = fmod(i, 289.0);
    float3 p = permute289(permute289(i.y + float3(0.0, i1.y, 1.0)) + i.x + float3(0.0, i1.x, 1.0));
    float3 m = max(0.5 - float3(dot(x0, x0), dot(x12.xy, x12.xy), dot(x12.zw, x12.zw)), 0.0);
    m = m * m;
    m = m * m;
    float3 x = 2.0 * fract(p * C.www) - 1.0;
    float3 h = abs(x) - 0.5;
    float3 ox = floor(x + 0.5);
    float3 a0 = x - ox;
    m *= 1.79284291400159 - 0.85373472095314 * (a0 * a0 + h * h);
    float3 g = float3(a0.x * x0.x + h.x * x0.y, a0.y * x12.x + h.y * x12.y, a0.z * x12.z + h.z * x12.w);
    return 130.0 * dot(m, g);
}

// Fractal Brownian motion in [0, 1]: `octaves` of simplex noise, frequency x2 and amplitude x0.5 each.
static inline float fbm(float2 p, int octaves) {
    float sum = 0.0, amplitude = 0.5, norm = 0.0;
    for (int i = 0; i < octaves; i++) {
        sum += amplitude * simplexNoise(p);
        norm += amplitude;
        p = p * 2.0 + float2(17.3, 9.1);
        amplitude *= 0.5;
    }
    return 0.5 + 0.5 * sum / norm;
}

constant float3 cloudLitKeys[4]   = { float3(0x3A, 0x46, 0x58), float3(0xB8, 0x9A, 0xA8), float3(0xF2, 0xC8, 0xA0), float3(0xC8, 0xD2, 0xDC) };
constant float3 cloudShadeKeys[4] = { float3(0x14, 0x1B, 0x26), float3(0x2A, 0x24, 0x38), float3(0x4A, 0x3A, 0x44), float3(0x5A, 0x68, 0x78) };

// Sun direction on screen (north up), from azimuth in degrees clockwise from north.
static inline float2 sunDirection2D(float azimuthDegrees) {
    float a = azimuthDegrees * M_PI_F / 180.0;
    return float2(sin(a), -cos(a));
}
