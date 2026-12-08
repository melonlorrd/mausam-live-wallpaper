// Particle simulation (docs/rendering.md, 1. Advection).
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

