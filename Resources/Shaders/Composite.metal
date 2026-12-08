// Glow (docs/rendering.md, 4. Glow pass) and the final composite into the drawable (5. Composite).
// Colour is combined in linear RGB and encoded to sRGB once, before dithering.
#include "Common.h"

constexpr sampler linearClamp(address::clamp_to_edge, filter::linear);

constant float glowStrength = 0.25;

vertex FullScreenVertex fullScreenVertex(uint vid [[vertex_id]]) {
    return fullScreenTriangle(vid);
}

// Quarter-resolution copy of the trails; bilinear sampling averages the texels it covers.
fragment float4 glowDownsampleFragment(FullScreenVertex in [[stage_in]], texture2d<float> source [[texture(0)]]) {
    return source.sample(linearClamp, in.uv);
}

// Separable 9-tap Gaussian, sigma = 2 texels; `direction` is (1, 0) or (0, 1).
fragment float4 glowBlurFragment(FullScreenVertex in [[stage_in]],
                                 constant float2 &direction [[buffer(0)]],
                                 texture2d<float> source [[texture(0)]]) {
    // exp(-i^2 / 8) for i = 0...4, normalised over -4...4.
    const float weights[5] = { 0.2042, 0.1802, 0.1238, 0.0663, 0.0276 };
    float2 texel = direction / float2(source.get_width(), source.get_height());
    float4 sum = source.sample(linearClamp, in.uv) * weights[0];
    for (int i = 1; i < 5; i++) {
        sum += source.sample(linearClamp, in.uv + texel * float(i)) * weights[i];
        sum += source.sample(linearClamp, in.uv - texel * float(i)) * weights[i];
    }
    return sum;
}

// 1 at the centre, 0.85 in the corners.
static inline float vignette(float2 displayUV) {
    float d = length(displayUV - 0.5) / length(float2(0.5));
    return 1.0 - 0.15 * d * d;
}

fragment float4 compositeFragment(FullScreenVertex in [[stage_in]],
                                  constant FrameUniforms &frame [[buffer(0)]],
                                  texture2d<float> trail [[texture(0)]],
                                  texture2d<float> glow [[texture(1)]]) {
    float elevation = frame.sunElevation;
    float3 background = mix(paletteColour(bgTopKeys, elevation), paletteColour(bgBottomKeys, elevation), in.uv.y);
    float3 colour = background;
    colour += trail.sample(linearClamp, in.uv).rgb;
    colour += glow.sample(linearClamp, in.uv).rgb * glowStrength;
    colour *= vignette(in.uv);
    colour = mix(background, colour, frame.sceneFade);
    float3 encoded = linearToSrgb(colour);
    encoded += (ign(in.position.xy, frame.frameIndex) - 0.5) / 255.0;  // dithering, applied last
    return float4(encoded, 1.0);
}
