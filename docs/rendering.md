# Rendering

Everything per frame runs on the GPU. Particle state never travels between CPU and GPU after setup. What the result should look like is in [visual-design.md](visual-design.md); coordinate spaces are in [data-model.md](data-model.md).

## Objects

| Object | Count | Notes |
|---|---|---|
| `MTLDevice`, `MTLCommandQueue` | 1 | `MTLCreateSystemDefaultDevice()` |
| Particle buffers A/B | 1 pair, shared | `.storageModePrivate`, ping-pong |
| Wind/cloud textures `t0`/`t1` | shared | From the field builder |
| Static textures | shared | `land_sdf`, `night_lights`; see [assets.md](assets.md) |
| `MTKView` | 1 per display | `colorPixelFormat = .bgra8Unorm`, `framebufferOnly = true` |
| Trail textures A/B | 1 pair per display | `.rgba16Float`, size = drawable × `trailScale` |
| Cloud texture | 1 per display | `.rgba8Unorm_srgb` (premultiplied linear, sRGB-encoded storage), size = drawable × 0.25 (task 6.2) |
| Glow textures | 2 per display | `.rg11b10Float`, size = drawable × 0.25 (task 6.2) |

## Per-frame order

Every display's `MTKView` draws on its own; the **first display to draw in a frame steps the simulation** (`ParticleSystem.stepIfNeeded`: calls closer than half a frame apart share one step), so it steps exactly once per frame. All displays and the wallpaper mirror share **one command queue**, so that step runs before any later display reads the particles. (Decided 2026-12-08 instead of driving from the primary display: occluded displays pause individually, and a covered primary would otherwise stop the simulation on a visible secondary.) Uniforms go in with `setBytes` per encoder (88 bytes, no buffer or semaphore needed).

```text
1. Update uniforms (`setBytes`; see above).
2. Compute: advect particles A → B (once per frame, by the first display to draw).
For each display:
3. Trail pass:  trailPrev × fade → trailNext; then draw particle segments into trailNext.
4. Cloud pass:  render clouds into the cloud texture.
5. Glow pass:   blur trailNext horizontally into glow at quarter size (downsampling as it reads), then vertically.
6. Composite:   draw into the drawable.
7. Swap particle buffers and per-display trail textures.
```

`Δt` = clamp(actual frame time, 0, 0.1 s), so a stall never makes particles jump.

## Shared structs (`Common.h`)

Mirror these exactly in Swift. Use `SIMD2<Float>` / `SIMD4<Float>` and check sizes in a unit test: `MemoryLayout<Particle>.stride == 32`, `MemoryLayout<FrameUniforms>.stride == 88`, `MemoryLayout<DisplayUniforms>.stride == 24`.

```metal
struct Particle {          // 32 bytes
    float2 position;       // region UV
    float2 previous;       // region UV, last frame
    float  age;            // seconds
    float  lifetime;       // seconds
    uint   seed;
    float  _pad;
};

struct FrameUniforms {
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

struct DisplayUniforms {
    float2 regionUVScale;        // aspect-fill scale, data-model.md
    float2 drawableSize;         // pixels
    float2 trailSize;            // pixels
};
```

## Constants

| Name | Value | Notes |
|---|---|---|
| `particleCount` | low 2,400 / balanced 6,000 / high 12,000 | D32 (was 8,000 / 20,000 / 40,000) |
| `lifetime` | uniform random in [4, 10] s | per particle, from its seed |
| `referenceSpeed` | 10 m/s | |
| `crossingSeconds` | 30 s | a `referenceSpeed` wind crosses the region width in this time |
| `visualTimeScale` | `W · metersPerDegree / (referenceSpeed · crossingSeconds)` | ≈ 8,900 at W=24 |
| `trailHalfLife` | 1.2 s | D32 (was 0.6 s) |
| `trailFade` | `pow(0.5, dt / trailHalfLife)` | frame-rate independent |
| `trailScale` | low 0.33 / balanced 0.5 / high 0.75 | |
| `lineWidth` | 1.0 pt × backing scale × `trailScale` pixels | D32 (was 1.25 pt) |
| `particleAlpha` | 0.30 | D32 (was 0.35) |
| `cloudSpeedFactor` | 0.3 | clouds drift at 30% of particle speed |
| `glowStrength` | 0.25 | |
| `sceneFade` duration | 1.5 s out, 1.5 s in; 3 s fade-in on launch | |

## 1. Advection (compute kernel `advectParticles`)

One thread per particle, threadgroup size 256.

```text
p = in[i]
w = mix(sample(wind0, p.position), sample(wind1, p.position), fieldBlend)    // m/s
p.previous = p.position
p.position += w * velocityScale * dt
p.age += dt
if p.age > p.lifetime || any(p.position < 0) || any(p.position > 1):
    p.seed     = pcgHash(p.seed)
    p.position = (rand01(p.seed), rand01(pcgHash(p.seed ^ 0x9E3779B9)))
    p.previous = p.position          // prevents a streak across the screen
    p.age      = 0
    p.lifetime = mix(4, 10, rand01(pcgHash(p.seed + 1)))
out[i] = p
```

`sample(wind, uv)` converts region UV to grid texture coordinates as in [location-and-regions.md](location-and-regions.md#sampling-the-grid-from-region-uv).

Initial state (CPU, once, then copied to private storage): random positions, `previous = position`, **random `age` in [0, lifetime)** so respawns are staggered from the first frame.

`pcgHash`: the standard 32-bit PCG hash (`state = v * 747796405u + 2891336453u; word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u; return (word >> 22u) ^ word;`). `rand01(x) = float(x) / 4294967295.0`.

## 2. Trail pass

1. Render pass into `trailNext` with `loadAction = .dontCare`: full-screen triangle sampling `trailPrev`, output `prev * trailFade`.
2. In the same pass, draw particles with **additive blending** (`source = .one`, `destination = .one`):
   - Instanced draw: 6 vertices × `particleCount` instances.
   - Vertex shader maps `previous` and `position` from region UV to display UV (inverse of the aspect-fill transform), then to trail pixels, and expands the segment into a quad `lineWidth + 2` pixels wide (1 px feather each side), with round-ish caps by extending each end by half the width.
   - Skip (output degenerate triangles) when the segment length in region UV > 0.05.
   - Fragment: `coverage = 1 - smoothstep(halfWidth - 1, halfWidth + 1, distanceToCentreLine)`.
   - Colour: `particleColour(speed) * particleAlpha * coverage * envelope(age/lifetime) * sceneFade`, premultiplied.
   - `envelope(t) = smoothstep(0, 0.15, t) * (1 - smoothstep(0.75, 1, t))`.
   - `particleColour(speed)`: `k = pow(clamp(speed / 20, 0, 1), 0.7)`; mix palette stops `windLow → windMid` for `k < 0.5`, `windMid → windHigh` above (see [visual-design.md](visual-design.md)).

Clear both trail textures to zero when created and on region change.

Implementation notes (2026-12-08): `lineWidthPixels` depends on each display's backing scale, so each display overrides it in its copy of `FrameUniforms` (uniforms are set per encoder). The segment speed for `particleColour` is the blended wind sampled at `position`. Until `SolarPosition` (task 3.2) `sunElevation` is −90, i.e. the Night palette column. Until the composite (task 2.5) the trail texture is added onto the placeholder gradient after `linearToSrgb`; measured mean luminance in the calm mood 0.218 (limit 0.25), stable to ±0.001 over 20 frames.

## 3. Cloud pass

Fragment shader over the cloud texture. For each pixel's region UV:

```text
cover   = mix(sample(cloud0, uv), sample(cloud1, uv), fieldBlend)        // low, mid, high, precip
wind    = mix(sample(wind0,  uv), sample(wind1,  uv), fieldBlend)
flowUV  = wind * velocityScale * cloudSpeedFactor                         // UV per second

// Flow map with two phases, period T = 8 s
phaseA  = fract(time / T);  phaseB = fract(time / T + 0.5)
uvA     = uv - flowUV * phaseA * T
uvB     = uv - flowUV * phaseB * T
weightA = 1 - abs(2 * phaseA - 1)
n(uvX)  = weightA * N(uvA) + (1 - weightA) * N(uvB)      // N is the layer's noise

density(layer) = smoothstep(1 - c - 0.15, 1 - c + 0.15, n) * c^0.5    // c = layer cover
```

Layer noise `N` (all in map-space units so features keep their size at any region width; `mapUV = uv * regionSize`):

| Layer | Noise | Base frequency (cycles per map degree) | Octaves | Notes |
|---|---|---|---|---|
| Low | Domain-warped fBm (simplex), warp strength 0.6 | 0.35 | 5 | Puffy |
| Mid | fBm | 0.2 | 4 | Softer, density × 0.7 |
| High | fBm, coordinates stretched ×4 along the wind direction | 0.25 | 3 | Streaky, density × 0.5 |

Each layer uses a different constant offset added to its coordinates so they do not line up.

Lighting:

```text
sunDir2D = (sin(azimuth), -cos(azimuth)) in display orientation (north up)
lit      = clamp(0.6 + 4.0 * (density(uv) - density(uv + sunDir2D * 0.004)), 0, 1)
colour   = mix(cloudShade, cloudLit, lit)       // palette colours by sun elevation
alpha    = density
```

Combine layers back to front (high, mid, low) with premultiplied "over". Output premultiplied RGBA.

As built (task 5.1, 2026-12-09): simplex noise and fBm live in `Common.h`; the per-display cloud texture is cleared and redrawn each frame, and the pass is skipped while `cloudOpacity` is 0 (`showClouds` fades it over 1.5 s like coastlines). The high layer streaks along one direction per frame, the region's average wind (3 × 3 samples): stretching along each pixel's own wind drew radial lines out of every vortex. The flow map is as specified; verified with trails hidden that shapes stay coherent over 4–8 s with no rings or smearing (windy mood, noon). Clouds are composited over land, coast and lights and under the trails. Brightness is far over the limit in cloudy daylight (windy noon 0.53, monsoon noon 0.71) and the lit/shaded edges look embossed; both are tuned in task 5.4.

**Cloud shadows** are computed in the composite without recomputing noise: sample the cloud texture's alpha at a UV offset away from the sun:

```text
shadow = sunElevation > 0 ? 0.35 * cloudTexture.sample(displayUV - sunDir2D * 0.01).a : 0
```

This is an approximation and is good enough.

As built (task 5.2, 2026-12-09): the shadow samples **towards** the sun (`displayUV + sunDir2D * 0.01`): a ground point is shaded by cloud between it and the sun; the original "away from the sun" put shadows on the sunlit side. Shadows and the city-light dimming are scaled by `cloudOpacity`. Measured: live Bengaluru night, city-light (amber) signal 8.39 with clouds off, 6.75 on; windy noon, shadows darken 0.4 % of pixels by about 3/255. They are subtle by design (a 0.01-wide strip beside each cloud; under the cloud itself the cloud hides them).

## 4. Glow pass

Downsample `trailNext` to quarter resolution (bilinear), then a separable 9-tap Gaussian (σ ≈ 2 texels) horizontally then vertically.

## 5. Composite

Full-screen triangle into the drawable. For each pixel: display UV → region UV → `(lat, lon)` (for static textures).

```text
colour  = background gradient (palette, vertical: top → bottom)
land    = smoothstep(0.48, 0.52, landSDF(lat, lon))
colour  = mix(colour, colour * landTint, land)
coast   = (1 - smoothstep(0.0, 0.03, abs(landSDF - 0.5))) * coastlineOpacity
colour += coastGlow * coast
lights  = nightLights(lat, lon) * nightFactor * (1 - cloud.a * 0.8)
colour += cityLight * lights
colour *= 1 - shadow
colour  = colour * (1 - cloud.a * cloudOpacity) + cloud.rgb * cloudOpacity
colour += trail.rgb                            // upscaled with linear sampling
colour += glow.rgb * glowStrength
colour *= vignette(displayUV)                  // 1 at centre, 0.85 at corners
colour  = mix(backgroundGradient, colour, sceneFade)
colour += (ign(pixel, frameIndex) - 0.5) / 255 // dithering, applied last
```

- `nightFactor = 1 - smoothstep(-6, 0, sunElevation)`.
- `ign` is interleaved gradient noise: `fract(52.9829189 * fract(dot(pixel + 5.588238 * (frameIndex % 64), float2(0.06711056, 0.00583715))))`.
- Static textures use a sampler with `sAddressMode = .repeat`, `tAddressMode = .clampToEdge`, linear filtering; global texture coordinates are `((lon + 180) / 360, (90 - lat) / 180)`.
- The overlay (text) is **not** drawn in Metal. It is a separate transparent `NSView` layer above the `MTKView` in the same window.
- Land, coast and lights as built (task 3.6, 2026-12-09): display UV → region UV (aspect-fill) → map space → (lat, lon) with `lon = lon0 + x / cos(lat0)` left unwrapped (the static sampler repeats horizontally, so ±180° has no seam); `land_sdf` and `night_lights` load through `MTKTextureLoader` into `.r8Unorm` with 1 × 1 placeholders when missing. `cityLight` at twilight scales the sRGB token by 0.6 before linearising. The sun is computed at the region centre once a minute (Night palette without a location); `coastlineOpacity` fades over 1.5 s when `showCoastlines` changes. Shader lookup agrees with `Region.coordinate(map:)` (`MapLookupTests`). Verified on hardware for Bengaluru, Lisbon, Mid-Pacific, Tromsø and Suva (night and day palettes, lights over cities, no seam at Suva); mean luminance 0.136–0.150 at night, **0.248 Mid-Pacific and 0.252 Suva in daylight** (task 5.4).
- Implementation (2026-12-08): the composite works in linear RGB (palette tokens converted from sRGB) and encodes to sRGB once, before dithering, so the dither acts on the final 8-bit values. Background = vertical mix of `bgTop`/`bgBottom` in display UV. `vignette(uv) = 1 − 0.15·d²`, `d` = distance from the centre normalised to 1 at the corners. Glow: `glowA` (drawable × 0.25) ← trail, blur H into `glowB`, blur V back into `glowA`; weights `exp(−i²/8)` normalised. Land, coast, lights, clouds and shadow join in Milestones 3 and 5. Startup: `sceneFade` rises linearly over 3 s from when the pipelines are first ready; the launch wallpaper still is taken 5 s after that. Measured: calm mood mean luminance 0.204; `CompositeTests` renders the night background and checks dithering and the absence of bands.

## Debug overrides

The Debug Panel (menu item shown only with `--dev`) can override:

| Override | Effect |
|---|---|
| Time of day | Replaces `sunElevation`/`sunAzimuth` with a slider over 0–24 h for today at the region centre (local solar time from longitude, no time-zone data; 0,0 without a region) |
| Mood: live / calm / windy / monsoon / clear night | Live shows the forecast; the others replace wind and cloud textures with synthetic fields (below) |
| Forecast clock | Shifts the clock used for forecast hours ("Next hour - 10 s", Reset) to test hour boundaries (task 4.5) |
| Location | Uses a test location instead of the config location, without changing the config file (picker of the test locations in location-and-regions.md) |
| Show FPS and GPU time | Draws them in the overlay view |
| Simulate offline | Every weather request fails like a lost network, to watch the retry schedule (task 4.4) |
| Freeze simulation | Sets `dt = 0` |

Synthetic fields (also used before any real data exists):

- **Wind:** sum of 3 Rankine-like vortices drifting slowly, plus a uniform 3 m/s westerly. Calm scales the result by 0.4, windy by 2.0.
- **Clouds:** calm/clear night = 0.1 everywhere; monsoon = low 0.9, mid 0.7, high 0.5; windy = 0.4 each.
- **Vortices** (`SyntheticField`): sizes and positions are fractions of the region, so the pattern is the same at any width. Anchors (−0.25, 0.10), (0.25, −0.15), (0.05, 0.30) × (W, H) from the centre; core radius 0.12, 0.10, 0.08 × W; peak speed 6, 5, 4 m/s; turn anticlockwise, clockwise, anticlockwise; each anchor drifts on a circle of 0.05, 0.05, 0.04 × W every 20, 25, 30 min. Monsoon and clear night use wind scale 1.
- **Timeline:** a new synthetic "hour" every 60 s: hour k in `wind0/cloud0`, hour k + 1 in `wind1/cloud1`, `fieldBlend` = fraction of the minute, advanced by a timer (not the render loop). This uses the same blend path as real forecast hours.
- **Default mood** until real data and the Debug Panel exist: calm.
- **Developer view** ("Show wind field" in the Debug Panel): `windDebugFragment` shows the blended wind, direction as hue and speed as brightness; outside the luminance budget.

Debug Panel as built (task 2.6, SwiftUI window from the `--dev` menu item "Debug Panel..."): mood, "Override sun elevation" (slider −20…+30°, standing in for time of day until `SolarPosition` and a region exist in Milestone 3; the test-location override also arrives then), freeze, show wind field, and frame rate and GPU time read-outs (shown in the panel until the overlay view, task 5.3). GPU time is measured only while the panel is open. Freeze skips the trail pass and keeps compositing the last trail, so the image holds exactly (stepping with `dt = 0` would keep adding the same segments and brighten the trails).

## Resource lifetime

- Allocate once; reallocate per-display textures only when the drawable size or quality changes (`mtkView(_:drawableSizeWillChange:)`).
- On `MTLDevice` removal (`MTLCopyAllDevicesWithObserver`), tear down and rebuild the renderer.
- Never allocate buffers or textures inside `tick`.
