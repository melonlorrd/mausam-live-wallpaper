// Developer views (--dev only). The wind view shows direction as hue and speed as brightness,
// bright enough to read; developer-only, so outside the luminance budget (rule 12).
#include "Common.h"

fragment float4 windDebugFragment(FullScreenVertex in [[stage_in]],
                                  constant FrameUniforms &frame [[buffer(0)]],
                                  texture2d<float> wind0 [[texture(0)]],
                                  texture2d<float> wind1 [[texture(1)]]) {
    float2 wind = sampleWind(wind0, wind1, in.uv, frame);
    float speed = length(wind);
    // Direction the air moves towards, 0 = east, anticlockwise.
    float angle = atan2(wind.y, wind.x);
    float3 hue = 0.5 + 0.5 * cos(angle + float3(0.0, 2.094, 4.189));
    float brightness = 0.08 + 0.6 * clamp(speed / 6.0, 0.0, 1.0);
    float3 colour = hue * brightness;
    colour += (interleavedGradientNoise(in.position.xy) - 0.5) / 255.0;
    return float4(colour, 1.0);
}
