import AppKit
import Foundation
import CoreVideo

// This harness feeds measurements into the production pipeline. It never opens a camera.
private final class CameraStub: InputCamera {
    var granted = true
    var starts = 0
    var stops = 0
    var channel: AsyncStream<CameraEvent>.Continuation?

    func requestAccess() async -> Bool { granted }

    func open(for mode: AimMode) -> CameraFeed {
        starts += 1
        let (events, writer) = AsyncStream<CameraEvent>.makeStream()
        channel = writer
        return CameraFeed(events: events) { [self] in
            writer.finish()
            stops += 1
        }
    }

    func frames(_ point: CGPoint?, _ gaps: [CGFloat]) {
        for gap in gaps {
            channel?.yield(.frame(InputFrame(fingertip: point, gap: gap)))
        }
    }
}

@MainActor
private final class Recorder: PointerOutput {
    var events: [PointerEvent] = []
    var marks: [CGPoint] = []
    var target: CGPoint?
    var preview: CGPoint?
    func receive(_ event: PointerEvent) {
        events.append(event)
        switch event {
        case .target(let p):
            target = p
            if let p { marks.append(p) }
        case .preview(let p): preview = p
        case .calibration: break
        }
    }
}

@main @MainActor
struct PinpointTests {
    nonisolated static let a = CGPoint(x: 0.34, y: 0.54)
    static let b = CGPoint(x: 0.66, y: 0.54)
    static let pinch: [CGFloat] = [1, 1, 1, 0.18, 0.16]
    static var passed = 0

    static func check(_ condition: Bool, _ message: String, line: UInt = #line) {
        guard condition else {
            print("FAIL at line \(line): \(message)")
            exit(1)
        }
        passed += 1
        print("PASS \(message)")
    }

    static func waitUntil(_ test: () -> Bool) async {
        for _ in 0..<200 {
            if test() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    static func handTests() {
        var input = PhysicalInputLayer(mode: .hand)
        var t: TimeInterval = 0
        func read(_ gaps: [CGFloat], at point: CGPoint = a) -> [CGPoint] {
            var hits: [CGPoint] = []
            for gap in gaps {
                t += 0.04
                if case .mark(let p) = input.process(InputFrame(fingertip: point, gap: gap), at: t) {
                    hits.append(p)
                }
            }
            return hits
        }
        check(read([0.1, 0.1, 0.1, 0.1]).isEmpty, "Closed startup cannot mark")
        check(read([1, 1, 0.1, 0.1, 1, 1, 0.1]).isEmpty, "Two-frame release noise cannot arm")
        check(read([1, 1, 1, 0.1, 0.46, 0.1]).isEmpty, "Close samples must be consecutive")
        let hit = read([0.1], at: b)
        check(hit.count == 1 && abs(hit[0].x - 0.25) < 0.001, "Anchor stays at last open aim")
        check(read(Array(repeating: 0.1, count: 240)).isEmpty, "Held pinch cannot repeat after expiry")
        check(read(pinch, at: b).count == 1, "New release and pinch rearm")
        _ = read([1, 1, 1])
        _ = input.process(InputFrame(), at: t + 0.01)
        check(read([0.1, 0.1]).isEmpty, "Missing hand cancels stale aim")
        _ = read([1, 1, 1])
        t += 1
        check(read([0.1, 0.1]).isEmpty, "Camera stall cannot re-use a previous release")
        check(read(pinch, at: CGPoint(x: 0.98, y: 0.02)) == [CGPoint(x: 1, y: 0)], "Screen bounds clamp")
    }

    static func bodyTests() {
        var input = PhysicalInputLayer(mode: .body)
        let center = CGPoint(x: 0.5, y: 0.4)
        check(input.process(InputFrame(shoulders: center), at: 0) == .aim(CGPoint(x: 0.5, y: 0.5), armed: false), "Shoulder origin centers the pointer")
        var last = PhysicalInputLayer.Action.waiting
        for (i, gap) in pinch.enumerated() {
            last = input.process(InputFrame(gap: gap, shoulders: CGPoint(x: 0.59, y: 0.44)), at: Double(i+1)/25)
        }
        if case .mark(let p) = last { check(p.x > 0.7 && p.y > 0.6, "Shoulders aim and pinch confirms") }
        else { check(false, "Missing body mark") }
        check(input.process(InputFrame(fingertip: a, gap: 0.1), at: 0.4) == .waiting, "No silent fallback when shoulders are lost")
    }

    static func eyeTests() {
        let eye = [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 6),
                   CGPoint(x: 40, y: 0), CGPoint(x: 20, y: -6)]
        let offset = PupilGeometry.offset(eye: eye, pupil: CGPoint(x: 24, y: 2))
        check(abs((offset?.x ?? 0) - 0.1) < 0.001 && offset?.y == 0.05, "Pupil measured in eye widths")
        check(PupilGeometry.offset(eye: eye.map { CGPoint(x: $0.x, y: 0) }, pupil: .zero) == nil, "Closed eye rejected")
        check(PupilGeometry.combine(offset, nil) == nil, "Both eyes required")
        func observation(_ p: CGPoint) -> CGPoint {
            CGPoint(x: 0.02 - (p.x - 0.5) * 0.18 + (p.y - 0.5) * 0.02,
                    y: 0.01 + (p.y - 0.5) * 0.12 + (p.x - 0.5) * 0.01)
        }
        var input = PhysicalInputLayer(mode: .eyes)
        var bad = PhysicalInputLayer(mode: .eyes)
        var last = PhysicalInputLayer.Action.waiting
        var invalid = PhysicalInputLayer.Action.waiting
        var shown = Set<Int>()
        for i in 0...150 {
            let time = Double(i)/20
            let goal = GazeCalibration.targets[max(0, i - 1)/30]
            last = input.process(InputFrame(gap: i % 6 > 2 ? 0.1 : 1, pupils: observation(goal)), at: time)
            if case .calibrate(let index) = last { shown.insert(index) }
            if case .mark = last { check(false, "Never mark in calibration") }
            invalid = bad.process(InputFrame(pupils: .zero), at: time)
        }
        check(shown.count == 5 && last == .waiting, "Five calibration points with no automatic mark")
        if case .unavailable = invalid { check(true, "Flat pupil signal fails calibration") }
        else { check(false, "Must reject flat signal") }
        let goal = CGPoint(x: 0.76, y: 0.24)
        let pupils = observation(goal)
        last = input.process(InputFrame(pupils: pupils), at: 7.55)
        if case .aim(let p, false) = last {
            check(abs(p.x - goal.x) < 0.001 && abs(p.y - goal.y) < 0.001, "Mirrored gaze maps correctly without marking")
        } else { check(false, "Gaze preview missing") }
        for (i, gap) in pinch.enumerated() {
            last = input.process(InputFrame(gap: gap, pupils: pupils), at: 7.6 + Double(i)/25)
        }
        if case .mark(let p) = last { check(abs(p.x - goal.x) < 0.001, "Pinch confirms gaze aim") }
        else { check(false, "Missing eye mark") }
        check(input.process(InputFrame(fingertip: a, gap: 1), at: 8) == .waiting, "Missing eyes cannot produce a hand mark")
        var timeout = PhysicalInputLayer(mode: .eyes)
        _ = timeout.process(InputFrame(), at: 0)
        if case .unavailable = timeout.process(InputFrame(), at: 31) { check(true, "No pupils times out safely") }
        else { check(false, "Timeout missing") }
    }

    static func sessionTests() async {
        let camera = CameraStub(), recorder = Recorder(), second = Recorder()
        let model = PointingModel(camera: camera, outputs: [recorder, second])
        model.start()
        model.start()
        await waitUntil { camera.starts == 1 }
        check(camera.starts == 1, "Only one feed per session")
        camera.frames(a, pinch)
        await waitUntil { recorder.marks.count == 1 }
        check(model.hasMark && model.phase.active && camera.stops == 0, "Mark leaves camera running")
        let first = recorder.target
        camera.frames(nil, [0])
        camera.frames(b, [1, 1, 1])
        await waitUntil { recorder.preview != nil }
        check(recorder.target == first && recorder.preview != first, "New aim does not move the fixed mark")
        try? await Task.sleep(for: .seconds(1))
        camera.frames(b, pinch)
        await waitUntil { recorder.marks.count == 2 }
        check(recorder.marks.count == 2 && recorder.target != first && camera.starts == 1, "Deliberate replacement without a menu restart")
        check(!recorder.events.contains(.target(nil)), "Replace without a visible clear")
        camera.frames(nil, [0])
        try? await Task.sleep(for: .milliseconds(7350))
        check(model.hasMark && recorder.target != nil, "Replacement survives original eight-second deadline")
        await waitUntil { !model.hasMark }
        check(!model.hasMark && recorder.target == nil && model.phase.active, "Replacement expires on its own eight-second deadline without further frames")
        camera.frames(b, [0.1, 0.1, 0.1])
        camera.frames(a, pinch)
        await waitUntil { recorder.marks.count >= 3 }
        check(recorder.marks.count == 3 && model.hasMark, "Next mark after expiry")
        model.clearMark()
        check(recorder.target == nil && camera.stops == 0, "Optional clear preserves tracking")
        camera.frames(a, pinch)
        await waitUntil { model.hasMark }
        camera.frames(b, [1, 1, 1])
        await waitUntil { recorder.preview != nil }
        model.stop()
        await waitUntil { camera.stops == 1 }
        check(model.phase == .idle && recorder.target == nil && recorder.preview == nil && camera.stops == 1, "Stop removes both overlays and closes feed")
        check(recorder.events == second.events, "Independent consumers receive the same pointer events")
        let old = camera.channel
        model.start()
        await waitUntil { camera.starts == 2 }
        old?.yield(.failure("Stale feed"))
        camera.frames(a, pinch)
        await waitUntil { model.hasMark }
        check(model.hasMark && model.phase.active, "Restart ignores old feed")
        camera.channel?.yield(.failure("Disconnected"))
        await waitUntil { camera.stops == 2 }
        check(model.phase == .failed("Disconnected") && !model.hasMark && camera.stops == 2, "Camera error clears output and closes feed")
        camera.granted = false
        model.start()
        await waitUntil { !model.phase.active }
        check(camera.starts == 2 && !model.phase.active, "Denied permission never starts capture")
        camera.granted = true
        model.start()
        model.stop()
        try? await Task.sleep(for: .milliseconds(40))
        check(camera.starts == 2 && model.phase == .idle, "Stop during permission check prevents camera startup")
        model.start()
        await waitUntil { camera.starts == 3 }
        camera.channel?.finish()
        await waitUntil { !model.phase.active }
        check(camera.stops == 3 && !model.phase.active, "Unexpected stream termination is cleaned up")
    }

    static func visionTests() {
        for mode in AimMode.allCases {
            var buffer: CVPixelBuffer?
            let size = mode == .eyes ? (1280, 720) : (640, 480)
            CVPixelBufferCreate(nil, size.0, size.1, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { check(false, "Pixel buffer creation"); return }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), 0, CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            do {
                let frame = try VisionMeasurements(mode: mode).read(buffer, mirrored: false)
                check(frame.gap == nil && frame.shoulders == nil && frame.pupils == nil,
                      "Vision processed an empty frame without a false detection in \(mode.rawValue)")
            } catch { check(false, "Vision processing error: \(error)") }
        }
    }

    static func panelTests() {
        _ = NSApplication.shared
        let marker = Marker()
        marker.receive(.calibration(2))
        check(marker.preview.panel.isVisible, "Calibration target is visible")
        marker.receive(.target(a))
        let pinned = marker.target.panel.frame
        marker.receive(.preview(b))
        check(marker.target.panel.frame == pinned && marker.target.panel.isVisible && marker.preview.panel.isVisible, "Live preview and confirmed mark coexist in AppKit")
        check(marker.target.panel.ignoresMouseEvents && marker.preview.panel.ignoresMouseEvents && !marker.target.panel.isKeyWindow, "Panels ignore clicks and do not take focus")
        check(marker.target.panel.contentView?.accessibilityIdentifier() == "pinpoint.target", "Confirmed marker is labeled for accessibility")
        marker.receive(.target(b))
        check(marker.target.panel.frame != pinned, "Second target moves the same panel")
        marker.receive(.target(nil))
        marker.receive(.preview(nil))
        check(!marker.target.panel.isVisible && !marker.preview.panel.isVisible, "Stop hides both panels")
    }

    static func main() async {
        if CommandLine.arguments.contains("--panels") {
            panelTests()
        } else if CommandLine.arguments.contains("--vision") {
            visionTests()
        } else {
            handTests()
            bodyTests()
            eyeTests()
            await sessionTests()
        }
        print("\(passed) checks passed")
    }
}
