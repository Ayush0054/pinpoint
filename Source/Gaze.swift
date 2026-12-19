import Foundation

/// Estimate pupil displacement relative to the corners of each eye, in eye
/// widths. Face position alone is never treated as a gaze measurement.
enum PupilGeometry {
    static func offset(eye: [CGPoint], pupil: CGPoint?) -> CGPoint? {
        guard let pupil, eye.count >= 4,
              let left = eye.min(by: { $0.x < $1.x }),
              let right = eye.max(by: { $0.x < $1.x }) else { return nil }
        let dx = right.x - left.x
        let dy = right.y - left.y
        let squared = dx * dx + dy * dy
        guard squared >= 16 * 16 else { return nil }
        func relative(_ p: CGPoint) -> CGPoint {
            let x = p.x - left.x, y = p.y - left.y
            return CGPoint(x: (x * dx + y * dy) / squared - 0.5,
                           y: (y * dx - x * dy) / squared)
        }
        let heights = eye.map { relative($0).y }
        let p = relative(pupil)
        guard let low = heights.min(), let high = heights.max(),
              high - low >= 0.10, abs(p.x) <= 0.46,
              p.y >= low, p.y <= high else { return nil }
        return p
    }

    static func combine(_ left: CGPoint?, _ right: CGPoint?) -> CGPoint? {
        guard let left, let right, abs(left.x - right.x) < 0.24,
              abs(left.y - right.y) < 0.16 else { return nil }
        return CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
    }
}

/// A session-only, two-axis mapping. Opposing targets determine the sign
/// and scale of both axes, including when the camera image is mirrored.
struct GazeCalibration {
    static let targets = [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.1, y: 0.5),
                          CGPoint(x: 0.9, y: 0.5), CGPoint(x: 0.5, y: 0.9),
                          CGPoint(x: 0.5, y: 0.1)]
    enum Result { case target(Int), point(CGPoint?), failed }
    private var centers: [CGPoint] = []
    private var samples: [CGPoint] = []
    private var shownAt: TimeInterval?
    private var startedAt: TimeInterval?
    private var noise: [CGFloat] = []

    mutating func read(_ value: CGPoint?, at now: TimeInterval) -> Result {
        if centers.count < Self.targets.count {
            if startedAt == nil { startedAt = now }
            if let startedAt, now - startedAt > 30 { return .failed }
            let elapsed = now - (shownAt ?? now)
            if shownAt == nil { shownAt = now }
            if elapsed >= 0.75, let value { samples.append(value) }
            guard elapsed >= 1.5, samples.count >= 6 else { return .target(centers.count) }
            let center = CGPoint(x: median(samples.map(\.x)), y: median(samples.map(\.y)))
            let deviations: [CGFloat] = samples.map { p in CGFloat(hypot(Double(p.x - center.x), Double(p.y - center.y))) }
            noise.append(median(deviations))
            centers.append(center)
            samples.removeAll()
            shownAt = now
            if centers.count < Self.targets.count { return .target(centers.count) }
            // Do not use the final calibration sample to click or aim.
            guard mapping(center) != nil else { return .failed }
            return .point(nil)
        }
        return .point(value.flatMap(mapping))
    }

    private func median(_ values: [CGFloat]) -> CGFloat { values.sorted()[values.count / 2] }

    private func mapping(_ p: CGPoint) -> CGPoint? {
        let h = CGPoint(x: centers[2].x - centers[1].x, y: centers[2].y - centers[1].y)
        let v = CGPoint(x: centers[3].x - centers[4].x, y: centers[3].y - centers[4].y)
        let lengthH = hypot(h.x, h.y), lengthV = hypot(v.x, v.y)
        let determinant = h.x * v.y - h.y * v.x
        guard min(lengthH, lengthV) > max(0.015, median(noise) * 2.5),
              abs(determinant) > 0.35 * lengthH * lengthV else { return nil }
        let x = p.x - centers[0].x, y = p.y - centers[0].y
        return CGPoint(x: 0.5 + 0.8 * (x * v.y - y * v.x) / determinant,
                       y: 0.5 + 0.8 * (h.x * y - h.y * x) / determinant)
    }
}
