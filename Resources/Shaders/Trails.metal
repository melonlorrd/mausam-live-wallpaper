// Trail pass (docs/rendering.md, 2. Trail pass): fade the previous trail texture, then draw every
// particle's last movement as an anti-aliased segment, additively, in linear RGB.
#include "Common.h"

constexpr sampler trailSampler(address::clamp_to_edge, filter::linear);

fragment float4 trailFadeFragment(FullScreenVertex in [[stage_in]],
                                  constant FrameUniforms &frame [[buffer(0)]],
                                  texture2d<float> trailPrev [[texture(0)]]) {
    return trailPrev.sample(trailSampler, in.uv) * frame.trailFade;
}

struct SegmentVertex {
    float4 position [[position]];
    float2 a [[flat]];          // segment ends in trail pixels
    float2 b [[flat]];
    float halfWidth [[flat]];
    float3 colour [[flat]];     // premultiplied, linear
};

// Six vertices per particle: a quad around the segment previous -> position, (lineWidth + 2) px wide
// (1 px feather each side) and extended past each end so the caps can be round.
vertex SegmentVertex trailSegmentVertex(uint vid [[vertex_id]],
                                        uint iid [[instance_id]],
                                        device const Particle *particles [[buffer(0)]],
                                        constant FrameUniforms &frame [[buffer(1)]],
                                        constant DisplayUniforms &display [[buffer(2)]],
                                        texture2d<float> wind0 [[texture(0)]],
                                        texture2d<float> wind1 [[texture(1)]]) {
    Particle p = particles[iid];
    SegmentVertex out;
    out.halfWidth = frame.lineWidthPixels * 0.5;
    out.a = regionToDisplayUV(p.previous, display) * display.trailSize;
    out.b = regionToDisplayUV(p.position, display) * display.trailSize;
    out.colour = 0.0;

    // A jump this long is a respawn or wrap, never a movement: draw nothing.
    if (distance(p.previous, p.position) > 0.05) {
        out.position = float4(0.0, 0.0, 0.0, 1.0);
        return out;
    }

    float2 along = out.b - out.a;
    float len = length(along);
    float2 dir = len > 1e-4 ? along / len : float2(1.0, 0.0);
    float2 normal = float2(-dir.y, dir.x);
    float extent = out.halfWidth + 1.0;
    // Corners: (start or end, left or right) for two triangles.
    const float2 corners[6] = { float2(0, -1), float2(1, -1), float2(1, 1), float2(0, -1), float2(1, 1), float2(0, 1) };
    float2 c = corners[vid];
    float2 pixel = (c.x == 0.0 ? out.a - dir * extent : out.b + dir * extent) + normal * extent * c.y;

    float2 uv = pixel / display.trailSize;
    out.position = float4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.0, 1.0);

    float speed = length(sampleWind(wind0, wind1, p.position, frame));
    float weight = frame.particleAlpha * lifeEnvelope(p.age / p.lifetime) * frame.sceneFade;
    out.colour = particleColour(speed, frame.sunElevation) * weight;
    return out;
}

fragment float4 trailSegmentFragment(SegmentVertex in [[stage_in]]) {
    // Distance to the segment (not the infinite line) gives round caps.
    float2 p = in.position.xy;
    float2 ab = in.b - in.a;
    float t = dot(ab, ab) > 0.0 ? clamp(dot(p - in.a, ab) / dot(ab, ab), 0.0, 1.0) : 0.0;
    float d = distance(p, in.a + ab * t);
    float coverage = 1.0 - smoothstep(in.halfWidth - 1.0, in.halfWidth + 1.0, d);
    return float4(in.colour * coverage, 0.0);
}

// Until the composite pass (task 2.5): add the trails onto the background, converted to sRGB.
fragment float4 trailOverlayFragment(FullScreenVertex in [[stage_in]],
                                     texture2d<float> trail [[texture(0)]]) {
    return float4(linearToSrgb(trail.sample(trailSampler, in.uv).rgb), 0.0);
}
