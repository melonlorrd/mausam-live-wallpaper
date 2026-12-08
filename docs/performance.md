# Performance and Energy

A wallpaper runs all day, so energy matters more than peak quality.

The main cost is **pixel fill** (trail fade, clouds, composite at display resolution), not particle count. A GPU can advect 100,000+ particles cheaply. Optimise resolution and passes first.

## Targets

On an Apple silicon laptop, one 4K or 5K display, Balanced quality:

| Metric | Target | Measure with |
|---|---|---|
| CPU (steady state) | within 1.5 percentage points of a bare full-screen Metal present at the same frame rate, averaged over 5 min (D34; 2.73 % at 30 fps on the reference Mac) | Activity Monitor, `top -pid` |
| Resident memory | < 200 MB (D34) | Activity Monitor (Memory column) |
| Energy Impact | "Low" while visible | Activity Monitor → Energy |
| GPU time per frame | < 4 ms at 30 fps | Instruments → Metal System Trace; debug panel GPU time (`commandBuffer.gpuEndTime - gpuStartTime`) |
| Network | < 1 MB per hour average | Logged byte counts from `URLSession` |
| Wallpaper hidden | 0 frames rendered | Frame counter in logs |

For power, use Activity Monitor (Energy tab, "Energy Impact" and "12 hr Power") and Instruments (Power Profiler or Energy Log template). Do not use `powermetrics`: it needs root. No measurement step may require `sudo`.

Record measured numbers in the change description for any performance-related work.

## Adaptive behaviour

Evaluated by `VisibilityMonitor` whenever one of the inputs changes:

| Condition | Frame rate | Quality |
|---|---|---|
| Normal, on power | 30 | configured |
| On battery (`IOPSCopyPowerSourcesInfo` / `IOPSGetProvidingPowerSourceType` ≠ AC) | 20 | configured |
| Low Power Mode (`ProcessInfo.isLowPowerModeEnabled`, `NSProcessInfoPowerStateDidChange`) | 15 | Low |
| `thermalState == .serious` | 15 | Low |
| `thermalState == .critical` | paused (`.thermalCritical`) | |
| Any pause reason in [desktop-integration.md](desktop-integration.md#visibility) | paused | |

`"batterySaver": false` in the config disables the battery and Low Power Mode rows.

Changing quality reallocates per-display textures and changes particle count (re-seed particles; that is acceptable).

As built (task 6.1, 2026-12-09): `VisibilityModel` holds the power inputs and config (pure, table tested); `VisibilityMonitor` reads them at launch (so the first allocation already uses the adapted quality) and follows `IOPSNotificationCreateRunLoopSource`, `NSProcessInfoPowerStateDidChange` and `thermalStateDidChangeNotification`. A quality change fades the scene out (up to 1.5 s), reallocates particle buffers and per-display textures outside the render loop, re-seeds, and fades back in; `quality` and `batterySaver` apply live from the config. Verified on hardware (MacBook Pro 14", dev log): AC 30 fps (61–64 frames / 2 s); unplugged 20 fps (41); Low Power Mode 15 fps (31) at Low, 2,400 particles, Metal 96 MB; back to Balanced 110 MB and 30 fps on the way back. Config switches high / low / balanced: Metal 142 / 96 / 110 MB. Thermal rows are table-tested only (cannot be induced without load).

## Techniques

Trails and clouds at reduced resolution, upscaled in the composite. Allocate once and reuse. Triple-buffered uniforms with a semaphore; never otherwise wait on the GPU on the main thread. Pausing stops the display link (docs/desktop-integration.md).

## Reliability checks

- 24-hour run: resident memory at hour 24 within 10% of hour 1.
- 10 sleep/wake cycles.
- Displays connected and disconnected while running.
- Network off for an hour, then on.

## Measurements

### 2026-12-08, task 2.7 (first check)

MacBook Pro 14" (Apple M5, 3024×1964 built-in display), macOS 27.2, on battery, installed release build, Balanced quality, D32 look (6,000 particles), synthetic calm field, 30 fps (battery adaptation is task 6.1). Tools need no admin: `top` and several `ps` fields refuse to sample without root on macOS 27, so CPU time, energy and footprint come from `proc_pid_rusage` (same-user process), memory breakdown from `footprint -p`, GPU time from the Debug Panel, Energy Impact and network from Activity Monitor.

| Metric | Target | Before | After descriptor reuse + 2 drawables | Status |
|---|---|---|---|---|
| CPU, 5 min average | < 1% | 3.72% | 3.78% | **Not met** |
| Resident memory (phys_footprint) | < 100 MB | 240 MB (peak 291) | 213 MB (peak 267) | **Not met** |
| Energy | "Low" | 7.3 mW (rusage) | 7.0 mW; Activity Monitor Energy Impact 3.5 | Low relative to other apps; recheck in 6.2 |
| GPU time per frame | < 4 ms at 30 fps | 2.20 ms (20,000 particles) | 2.22–2.27 ms (6,000) | Met |
| Network | < 1 MB/h | 0 bytes | 0 bytes | Met (no weather code yet) |
| Wallpaper hidden | 0 frames | 0 (tasks 1.4, 1.8) | 0 | Met |

Findings for task 6.2:

- **CPU:** the main thread spends about 1–2% encoding passes (`sample`), the rest is Metal, Core Animation and frame-pacing threads. Particle count does not matter. Candidates: fewer render passes per frame (merge the trail fade into the segment pass, fold the downsample into the first blur), and frame-rate adaptation (6.1).
- **Memory:** Metal reports 80 MB allocated (two drawables about 46 MB, trail and glow textures about 30 MB, buffers); the footprint adds about 108 MB of driver-owned graphics memory and a 23 MB malloc block present from launch. Candidates: `.rg11b10Float` trails (half the size), a lower `trailScale`, finding the 23 MB block.
- GPU time does not change between 20,000 and 6,000 particles: the cost is fill (trail, glow and composite at display resolution), as predicted above.

### 2026-12-09, task 6.2 (profiling pass)

Same Mac on AC, installed release build, Balanced, live Bengaluru data, all layers on, mirror on, 30 fps. CPU and footprint from `proc_pid_rusage` over 5 min, per-thread CPU from `proc_pidinfo`, categories from `footprint -p`.

| Metric | Target | Before (M5 build) | After | Status |
|---|---|---|---|---|
| CPU, 5 min | ≤ floor + 1.5 = 4.23 % | 4.36 % | 3.87 % | Met (D34) |
| Footprint | < 200 MB | 255 MB (peak 303) | 209 MB (peak 259) | **Not met** by 9 MB |
| Energy (rusage) | | 4.5–7.3 mW | 3.1–6.9 mW | |

Floor: a bare app clearing and presenting one full-screen `CAMetalLayer` at 30 fps uses 2.73 % CPU and 105 MB (46 MB drawables, 39 MB driver memory); six extra empty render passes add 0.86 % and 13 MB. Our own encoding is about 0.18 ms per frame on the main thread; the rest is Metal and Core Animation threads.

Changes:

- Frames come from `NSView.displayLink` limited to the frame rate instead of `MTKView`'s link, which fired at 120 Hz on ProMotion and skipped to 30: −0.5 % CPU, −38 % energy.
- Wallpaper still encoded straight from the Metal readback buffer: the 24 MB `Data` copy stayed in the footprint as cached free malloc memory (`malloc_zone_pressure_relief` does not return it): −32 MB.
- Static maps decoded straight into a shared buffer used as a linear texture (`StaticTextures.loadGrey`, byte-identical to `MTKTextureLoader`, tested); the loader left ~40 MB of decode and staging memory.
- Glow textures `.rg11b10Float`, cloud texture `.rgba8Unorm_srgb` at 0.25 of the drawable (was `.rgba16Float` at 0.5; no visible difference at windy noon); trails stay `.rgba16Float` (the per-frame fade needs the precision).
- Glow downsample folded into the horizontal blur: one render pass fewer.

Remaining memory: drawables 47 MB, Metal resources ~70 MB (trails 24, maps 17), plus driver memory per render target and pass. Further cuts would change the look (trail scale, drawable resolution) and need a decision.
