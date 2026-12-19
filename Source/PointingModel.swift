import Foundation
import Combine

@MainActor
final class PointingModel: ObservableObject {
    enum Phase: Equatable {
        case idle, starting, calibrating(Int), waiting, aiming, ready, failed(String)
        var active: Bool {
            switch self {
            case .idle, .failed: return false
            default: return true
            }
        }
        var title: String {
            switch self {
            case .idle: return "Pinpoint"
            case .starting: return "Starting…"
            case .calibrating(let i): return "Look at \(i + 1)/5"
            case .waiting: return "Pinpoint • On"
            case .aiming: return "Open hand"
            case .ready: return "Pinch to mark"
            case .failed: return "Pinpoint !"
            }
        }
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var hasMark = false
    @Published var mode = AimMode.hand
    private let camera: InputCamera
    private let outputs: [PointerOutput]
    private let lifetime: Duration
    private var tracking: Task<Void, Never>?
    private var expiry: Task<Void, Never>?

    init(camera: InputCamera, outputs: [PointerOutput], lifetime: Duration = .seconds(8)) {
        self.camera = camera
        self.outputs = outputs
        self.lifetime = lifetime
    }

    func start() {
        guard !phase.active else { return }
        phase = .starting
        tracking = Task { [mode] in
            let granted = await camera.requestAccess()
            guard !Task.isCancelled else { return }
            guard granted else {
                phase = .failed("Allow Pinpoint in System Settings → Privacy & Security → Camera.")
                return
            }
            var input = PhysicalInputLayer(mode: mode)
            let feed = camera.open(for: mode)
            defer { feed.stop() }
            phase = .waiting
            for await event in feed.events {
                guard !Task.isCancelled else { return }
                switch event {
                case .frame(let frame):
                    let action = input.process(frame, at: ProcessInfo.processInfo.systemUptime)
                    if case .unavailable(let reason) = action {
                        stop(error: reason)
                        return
                    }
                    update(action)
                case .failure(let reason):
                    stop(error: reason)
                    return
                }
            }
            if !Task.isCancelled { stop(error: "Camera stream ended. Start pointing again.") }
        }
    }

    private func update(_ action: PhysicalInputLayer.Action) {
        switch action {
        case .calibrate(let index):
            if phase != .calibrating(index) {
                phase = .calibrating(index)
                send(.calibration(index))
            }
        case .waiting:
            if phase != .waiting {
                phase = .waiting
                send(.preview(nil))
            }
        case .aim(let point, let armed):
            let next: Phase = armed ? .ready : .aiming
            if phase != next { phase = next }
            send(.preview(point))
        case .mark(let point):
            phase = .waiting
            send(.preview(nil))
            expiry?.cancel()
            send(.target(point))
            hasMark = true
            // A deliberate replacement starts a fresh lifetime. This clock
            // measures overlay visibility only, independently of any agent.
            expiry = Task {
                do { try await Task.sleep(for: lifetime) } catch { return }
                guard !Task.isCancelled else { return }
                clearMark()
            }
        case .unavailable: break
        }
    }

    func clearMark() {
        expiry?.cancel()
        expiry = nil
        if hasMark {
            send(.target(nil))
            hasMark = false
        }
    }

    func stop(error: String? = nil) {
        tracking?.cancel()
        tracking = nil
        clearMark()
        send(.preview(nil))
        phase = error.map(Phase.failed) ?? .idle
    }

    private func send(_ event: PointerEvent) {
        for output in outputs { output.receive(event) }
    }
}
