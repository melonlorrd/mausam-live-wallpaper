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
