// Placeholder background for Milestone 1: a dark vertical gradient that drifts slowly.
// Replaced by the composite pass in task 2.5.
#include "Common.h"

vertex FullScreenVertex gradientVertex(uint vid [[vertex_id]]) {
    return fullScreenTriangle(vid);
}

fragment float4 gradientFragment(FullScreenVertex in [[stage_in]], constant float &time [[buffer(0)]]) {
    // One full colour cycle takes about two minutes.
    float phase = 0.5 + 0.5 * sin(time * 0.05);
    float3 top = mix(float3(0.02, 0.04, 0.10), float3(0.05, 0.03, 0.10), phase);
    float3 bottom = mix(float3(0.05, 0.09, 0.15), float3(0.04, 0.12, 0.13), phase);
    float3 colour = mix(top, bottom, in.uv.y);
    colour += (interleavedGradientNoise(in.position.xy) - 0.5) / 255.0;
    return float4(colour, 1.0);
}
