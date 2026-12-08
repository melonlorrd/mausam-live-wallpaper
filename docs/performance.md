# Performance and Energy

A wallpaper runs all day, so energy matters more than peak quality.

The main cost is **pixel fill** (trail fade, clouds, composite at display resolution), not particle count. A GPU can advect 100,000+ particles cheaply. Optimise resolution and passes first.

## Targets

On an Apple silicon laptop, one 4K or 5K display, Balanced quality:

| Metric | Target | Measure with |
|---|---|---|
| CPU (steady state) | < 1% average over 5 min | Activity Monitor, `top -pid` |
| Resident memory | < 100 MB | Activity Monitor (Memory column) |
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

Trails and clouds at reduced resolution, upscaled in the composite. Allocate once and reuse. Triple-buffered uniforms with a semaphore; never otherwise wait on the GPU on the main thread. Pausing sets `MTKView.isPaused = true`.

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
