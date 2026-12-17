import Combine
import Foundation
import Metal
import UIKit

/// Keeps the CPU (and optionally the GPU) busy with pointless math so the phone warms up.
@MainActor
final class Heater: ObservableObject {
    enum Level: String, CaseIterable, Identifiable {
        case low = "Low", medium = "Medium", high = "High"
        var id: String { rawValue }
        var detail: String {
            switch self {
            case .low: "Half the CPU cores"
            case .medium: "All CPU cores"
            case .high: "All CPU cores + GPU"
            }
        }
    }

    @Published private(set) var isRunning = false
    @Published private(set) var thermalState = ProcessInfo.processInfo.thermalState
    @Published private(set) var autoStopped = false
    @Published var level: Level = .medium {
        didSet { if isRunning && oldValue != level { stop(); start() } }
    }

    private var threads: [Thread] = []
    private let gpu = GPUBurner()

    func toggle() { isRunning ? stop() : start() }

    func start() {
        guard !isRunning else { return }
        refreshThermalState()
        // Safety: never start if iOS already says the phone is critically hot.
        guard thermalState != .critical else { autoStopped = true; return }
        autoStopped = false

        let cores = ProcessInfo.processInfo.activeProcessorCount
        let cpuThreads = level == .low ? max(1, cores / 2) : cores
        for i in 0..<cpuThreads {
            let t = Thread { CPUBurner.run() }
            t.name = "heater-cpu-\(i)"
            t.qualityOfService = .userInitiated
            threads.append(t)
        }
        if level == .high, let gpu {
            let t = Thread { gpu.run() }
            t.name = "heater-gpu"
            t.qualityOfService = .userInitiated
            threads.append(t)
        }
        threads.forEach { $0.start() }

        UIApplication.shared.isIdleTimerDisabled = true  // keep the screen on (also adds heat)
        isRunning = true
    }

    func stop() {
        threads.forEach { $0.cancel() }
        threads.removeAll()
        UIApplication.shared.isIdleTimerDisabled = false
        isRunning = false
    }

    func refreshThermalState() {
        thermalState = ProcessInfo.processInfo.thermalState
        // Safety: shut off automatically when iOS reports critical temperature.
        if isRunning && thermalState == .critical {
            stop()
            autoStopped = true
        }
    }
}

/// Busy-loop on the CPU: independent SIMD multiply-add chains keep the vector units saturated.
nonisolated enum CPUBurner {
    nonisolated(unsafe) static var sink: Float = 0  // stops the compiler from deleting the "useless" work

    static func run() {
        var a = SIMD4<Float>(1, 2, 3, 4), b = a + 1, c = a + 2, d = a + 3
        let m = SIMD4<Float>(repeating: 0.999_999)
        let k = SIMD4<Float>(repeating: 0.000_001)
        while !Thread.current.isCancelled {
            for _ in 0..<5_000_000 {
                a = a * m + k; b = b * m + k; c = c * m + k; d = d * m + k
            }
            sink = (a + b + c + d).sum()
        }
    }
}

/// Busy-loop on the GPU: repeatedly runs a pointless trig-heavy compute shader.
nonisolated final class GPUBurner: @unchecked Sendable {
    private static let count = 1 << 18
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void burn(device float *out [[buffer(0)]], uint id [[thread_position_in_grid]]) {
        float x = float(id & 1023) * 0.001 + 1.0;
        float y = x + 0.5;
        for (int i = 0; i < 4096; i++) {
            x = fma(x, 0.9999f, 0.0001f) + sin(y) * 0.0001f;
            y = fma(y, 0.9999f, 0.0001f) + cos(x) * 0.0001f;
        }
        out[id] = x + y;
    }
    """

    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let buffer: MTLBuffer

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.source, options: nil),
              let function = library.makeFunction(name: "burn"),
              let pipeline = try? device.makeComputePipelineState(function: function),
              let buffer = device.makeBuffer(length: Self.count * MemoryLayout<Float>.stride,
                                             options: .storageModePrivate)
        else { return nil }
        self.queue = queue
        self.pipeline = pipeline
        self.buffer = buffer
    }

    func run() {
        let grid = MTLSize(width: Self.count, height: 1, depth: 1)
        let group = MTLSize(width: pipeline.maxTotalThreadsPerThreadgroup, height: 1, depth: 1)
        while !Thread.current.isCancelled {
            autoreleasepool {
                guard let cmd = queue.makeCommandBuffer(),
                      let enc = cmd.makeComputeCommandEncoder() else { return }
                enc.setComputePipelineState(pipeline)
                enc.setBuffer(buffer, offset: 0, index: 0)
                enc.dispatchThreads(grid, threadsPerThreadgroup: group)
                enc.endEncoding()
                cmd.commit()
                cmd.waitUntilCompleted()
            }
        }
    }
}
