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

## Techniques

Trails and clouds at reduced resolution, upscaled in the composite. Allocate once and reuse. Triple-buffered uniforms with a semaphore; never otherwise wait on the GPU on the main thread. Pausing sets `MTKView.isPaused = true`.

## Reliability checks

- 24-hour run: resident memory at hour 24 within 10% of hour 1.
- 10 sleep/wake cycles.
- Displays connected and disconnected while running.
- Network off for an hour, then on.
