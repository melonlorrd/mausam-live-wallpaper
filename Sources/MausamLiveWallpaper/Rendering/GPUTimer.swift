import Metal
import os

/// `--dev` GPU time per frame (docs/performance.md): `gpuEndTime - gpuStartTime` of each display's
/// command buffer, averaged. Completion handlers run off the main thread, hence the lock. Attached only
/// while the Debug Panel is open, so the normal app does no extra work.
final class GPUTimer: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (total: 0.0, count: 0))

    func attach(to commandBuffer: MTLCommandBuffer) {
        commandBuffer.addCompletedHandler { [state] buffer in
            let seconds = buffer.gpuEndTime - buffer.gpuStartTime
            guard seconds > 0 else { return }
            state.withLock { $0 = ($0.total + seconds, $0.count + 1) }
        }
    }

    /// Mean GPU milliseconds per command buffer since the last call, or nil if none completed.
    func takeAverageMilliseconds() -> Double? {
        state.withLock { value in
            defer { value = (0, 0) }
            return value.count > 0 ? value.total / Double(value.count) * 1000 : nil
        }
    }
}
