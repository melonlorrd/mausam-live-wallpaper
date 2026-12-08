// Cloud pass (docs/rendering.md, 3. Cloud pass): three noise layers whose coverage follows the forecast,
// drifting with the wind through a two-phase flow map, lit from the sun's direction. Output is
// premultiplied linear RGBA in the per-display cloud texture.
#include "Common.h"

constant float cloudSpeedFactor = 0.3;  // clouds drift at 30% of particle speed
constant float flowPeriod = 8.0;        // seconds

struct LayerShape {
    float frequency;   // cycles per map degree
    int octaves;
    float scale;       // density multiplier
    float2 offset;     // so layers do not line up
    bool warp;         // low layer: domain-warped
    bool stretch;      // high layer: stretched x4 along the wind
};

constant LayerShape layers[3] = {
    { 0.35, 5, 1.0, float2(0.0, 0.0), true, false },     // low: puffy
    { 0.20, 4, 0.7, float2(31.7, 11.3), false, false },  // mid: softer
    { 0.25, 3, 0.5, float2(-47.1, 23.9), false, true },  // high: streaky
};

static inline float layerNoise(float2 mapUV, constant LayerShape &layer, float2 windDir) {
    float2 p = mapUV * layer.frequency + layer.offset;
    if (layer.stretch) {
        // Compress along the wind by 4 so features stretch x4 in that direction.
        float2 along = windDir * dot(p, windDir);
        p = (p - along) + along * 0.25;
    }
    if (layer.warp) {
        float2 q = float2(fbm(p + float2(5.2, 1.3), 2), fbm(p + float2(1.7, 9.2), 2));
        p += 0.6 * (q * 2.0 - 1.0);
    }
    return fbm(p, layer.octaves);
}

// The region's average wind (3 x 3 samples): one streak direction for the whole high layer.
static inline float2 averageWind(texture2d<float> wind0, texture2d<float> wind1, constant FrameUniforms &frame) {
    float2 sum = float2(0.0);
    for (int y = 0; y < 3; y++) {
        for (int x = 0; x < 3; x++) {
            sum += sampleWind(wind0, wind1, float2(0.2 + 0.3 * float(x), 0.2 + 0.3 * float(y)), frame);
        }
    }
    return sum / 9.0;
}

// Flow-mapped noise: two copies pushed along the flow, each restarting every period, cross-faded so the
// restart is never visible.
static inline float flowNoise(float2 uv, float2 flowUV, float time, float2 regionSize,
                              constant LayerShape &layer, float2 windDir) {
    float phaseA = fract(time / flowPeriod);
    float phaseB = fract(time / flowPeriod + 0.5);
    float2 uvA = uv - flowUV * phaseA * flowPeriod;
    float2 uvB = uv - flowUV * phaseB * flowPeriod;
    float weightA = 1.0 - abs(2.0 * phaseA - 1.0);
    return weightA * layerNoise(uvA * regionSize, layer, windDir) + (1.0 - weightA) * layerNoise(uvB * regionSize, layer, windDir);
}

static inline float layerDensity(float n, float cover, float scale) {
    return smoothstep(1.0 - cover - 0.15, 1.0 - cover + 0.15, n) * sqrt(max(cover, 0.0)) * scale;
}

fragment float4 cloudFragment(FullScreenVertex in [[stage_in]],
                              constant FrameUniforms &frame [[buffer(0)]],
                              constant DisplayUniforms &display [[buffer(1)]],
                              texture2d<float> wind0 [[texture(0)]],
                              texture2d<float> wind1 [[texture(1)]],
                              texture2d<float> cloud0 [[texture(2)]],
                              texture2d<float> cloud1 [[texture(3)]]) {
    float2 uv = displayToRegionUV(in.uv, display);
    float2 tc = gridTexCoord(uv, frame);
    float4 cover = mix(cloud0.sample(gridSampler, tc), cloud1.sample(gridSampler, tc), frame.fieldBlend);
    float2 flowUV = sampleWind(wind0, wind1, uv, frame) * frame.velocityScale * cloudSpeedFactor;  // UV per second
    // The high layer streaks along one direction for the whole frame (on screen, UV y down). Stretching along
    // each pixel's own wind made neighbouring pixels jump between distant noise coordinates wherever the wind
    // turns, drawing radial lines out of every vortex.
    float2 screenWind = averageWind(wind0, wind1, frame) * float2(1.0, -1.0);
    float2 windDir = length(screenWind) > 1e-3 ? normalize(screenWind) : float2(1.0, 0.0);
    float2 sunDir = sunDirection2D(frame.sunAzimuth);
    float3 lit = paletteColour(cloudLitKeys, frame.sunElevation);
    float3 shade = paletteColour(cloudShadeKeys, frame.sunElevation);

    // Back to front: high, mid, low; premultiplied "over".
    float4 result = float4(0.0);
    float covers[3] = { cover.x, cover.y, cover.z };
    for (int i = 2; i >= 0; i--) {
        if (covers[i] <= 0.001) continue;
        float n = flowNoise(uv, flowUV, frame.time, frame.regionSize, layers[i], windDir);
        float density = layerDensity(n, covers[i], layers[i].scale);
        if (density <= 0.0) continue;
        // Light: brighter where density falls off towards the sun.
        float nSun = flowNoise(uv + sunDir * 0.004, flowUV, frame.time, frame.regionSize, layers[i], windDir);
        float towardsSun = layerDensity(nSun, covers[i], layers[i].scale);
        float light = clamp(0.6 + 4.0 * (density - towardsSun), 0.0, 1.0);
        float3 colour = mix(shade, lit, light);
        result = float4(colour * density, density) + result * (1.0 - density);
    }
    return result;
}
