import Foundation

enum AimMode: String, CaseIterable {
    case hand = "Index finger"
    case eyes = "Eyes (experimental)"
    case body = "Shoulders"

    var hint: String {
        switch self {
        case .hand: return "Point with your index finger. Keep your wrist visible."
        case .eyes: return "Keep your head still. Look at each numbered dot."
        case .body: return "Start centered, then move both shoulders to aim."
        }
    }
}

/// One frame of local measurements. No image buffers cross this boundary.
struct InputFrame {
    var fingertip: CGPoint?
    var gap: CGFloat?
    var pupils: CGPoint?
    var shoulders: CGPoint?
}

enum CameraEvent {
    case frame(InputFrame)
    case failure(String)
}

/// All clients see the same coordinates, measured from the bottom left of
/// the usable area of the primary display. Previews never move a saved mark.
enum PointerEvent: Equatable {
    case preview(CGPoint?)
    case target(CGPoint?)
    case calibration(Int)
}

@MainActor
protocol PointerOutput: AnyObject {
    func receive(_ event: PointerEvent)
}

/// Each session uses one aim source. A hand pinch confirms for all three.
struct PhysicalInputLayer {
    enum Action: Equatable {
        case calibrate(Int), unavailable(String), waiting
        case aim(CGPoint, armed: Bool)
        case mark(CGPoint)
    }

    let mode: AimMode
    private var pinch = Pinch()
    private var previous: CGPoint?
    private var lastTime: TimeInterval?
    private var bodyCenter: CGPoint?
    private var gaze = GazeCalibration()

    init(mode: AimMode) { self.mode = mode }

    mutating func process(_ frame: InputFrame, at now: TimeInterval) -> Action {
        if let lastTime, now - lastTime > 0.35 { resetAim() }
        lastTime = now

        let raw: CGPoint?
        switch mode {
        case .hand:
            // Use the central part of the image so the screen edges are within reach.
            raw = frame.fingertip.map { CGPoint(x: ($0.x - 0.18) / 0.64, y: ($0.y - 0.23) / 0.62) }
        case .body:
            if bodyCenter == nil { bodyCenter = frame.shoulders }
            if let current = frame.shoulders, let center = bodyCenter {
                raw = CGPoint(x: 0.5 + (current.x - center.x) / 0.34,
                              y: 0.5 + (current.y - center.y) / 0.28)
            } else { raw = nil }
        case .eyes:
            switch gaze.read(frame.pupils, at: now) {
            case .target(let i): return .calibrate(i)
            case .failed: return .unavailable("Couldn’t calibrate. Improve lighting or choose Index finger.")
            case .point(let p): raw = p
            }
        }

        guard let raw, raw.x.isFinite, raw.y.isFinite else {
            resetAim()
            return .waiting
        }
        let point = CGPoint(x: min(1, max(0, raw.x)), y: min(1, max(0, raw.y)))
        let prior = previous ?? point
        let dx = point.x - prior.x
        let dy = point.y - prior.y
        let weight = mode == .eyes ? 0.22 : min(0.92, 0.20 + 10 * hypot(dx, dy))
        let aim = CGPoint(x: prior.x + dx * weight, y: prior.y + dy * weight)
        if let hit = pinch.update(gap: frame.gap, aim: aim) {
            previous = nil
            return .mark(hit)
        }
        // Freeze the visible pointer as the fingers come together.
        if pinch.isArmed, let gap = frame.gap, gap < 0.72 {
            return .aim(prior, armed: true)
        }
        if mode == .hand && !pinch.isArmed {
            previous = nil
            return .waiting
        }
        previous = aim
        return .aim(aim, armed: pinch.isArmed)
    }

    private mutating func resetAim() {
        previous = nil
        pinch = Pinch()
    }
}
