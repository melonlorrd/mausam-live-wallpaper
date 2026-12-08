// Particle simulation (docs/rendering.md, 1. Advection) and, until the trail pass (task 2.4),
// a plain point view of the particles.
#include "Common.h"

kernel void advectParticles(device const Particle *in [[buffer(0)]],
                            device Particle *out [[buffer(1)]],
                            constant FrameUniforms &frame [[buffer(2)]],
                            texture2d<float> wind0 [[texture(0)]],
                            texture2d<float> wind1 [[texture(1)]],
                            uint i [[thread_position_in_grid]]) {
    if (i >= frame.particleCount) return;
    Particle p = in[i];
    float2 w = sampleWind(wind0, wind1, p.position, frame);   // m/s
    p.previous = p.position;
    p.position += w * frame.velocityScale * frame.dt;
    p.age += frame.dt;
    if (p.age > p.lifetime || any(p.position < 0.0) || any(p.position > 1.0)) {
        p.seed = pcgHash(p.seed);
        p.position = float2(rand01(p.seed), rand01(pcgHash(p.seed ^ 0x9E3779B9u)));
        p.previous = p.position;   // prevents a streak across the screen
        p.age = 0.0;
        p.lifetime = mix(4.0, 10.0, rand01(pcgHash(p.seed + 1u)));
    }
    out[i] = p;
}

struct PointVertex {
    float4 position [[position]];
    float pointSize [[point_size]];
    float alpha;
};

// Region UV to clip space; display UV equals region UV until aspect-fill arrives with the trail pass.
vertex PointVertex particlePointVertex(uint vid [[vertex_id]],
                                       device const Particle *particles [[buffer(0)]],
                                       constant FrameUniforms &frame [[buffer(1)]]) {
    Particle p = particles[vid];
    PointVertex out;
    out.position = float4(p.position.x * 2.0 - 1.0, 1.0 - p.position.y * 2.0, 0.0, 1.0);
    out.pointSize = 2.0;
    float t = p.age / p.lifetime;
    out.alpha = smoothstep(0.0, 0.15, t) * (1.0 - smoothstep(0.75, 1.0, t)) * frame.sceneFade;
    return out;
}

fragment float4 particlePointFragment(PointVertex in [[stage_in]]) {
    // Pale cyan, premultiplied for additive blending.
    return float4(float3(0.45, 0.75, 0.85) * 0.5 * in.alpha, 0.0);
}
