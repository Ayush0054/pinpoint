import AppKit

/// Two independent click-through panels keep the live pointer separate from
/// the single confirmed target. Only the target carries accessibility metadata.
@MainActor
final class Marker: PointerOutput {
    let preview = Spot()
    let target = Spot()

    func receive(_ event: PointerEvent) {
        switch event {
        case .preview(let p):
            if let p { preview.show(at: p, style: .pointer) } else { preview.hide() }
        case .target(let p):
            if let p { target.show(at: p, style: .mark) } else { target.hide() }
        case .calibration(let i):
            preview.show(at: GazeCalibration.targets[i], style: .calibration(i + 1))
        }
    }
}

@MainActor
final class Spot {
    enum Style: Equatable { case pointer, mark, calibration(Int) }

    private let ring = RingView(frame: NSRect(x: 0, y: 0, width: 64, height: 64))
    private(set) lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: ring.bounds, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.contentView = ring
        return panel
    }()

    func show(at point: CGPoint, style: Style) {
        guard let screen = NSScreen.screens.first else { return }
        let area = screen.frame.insetBy(dx: 24, dy: 24)
        let x = area.minX + point.x * area.width
        let y = area.minY + point.y * area.height
        if ring.style != style {
            ring.style = style
            ring.needsDisplay = true
        }
        if style == .mark {
            panel.title = "Pinpoint target"
            ring.setAccessibilityElement(true)
            ring.setAccessibilityRole(.image)
            ring.setAccessibilityIdentifier("pinpoint.target")
            ring.setAccessibilityLabel("Pinpoint target")
            ring.setAccessibilityValue("X \(Int(x.rounded())), Y \(Int(y.rounded())) in Mac screen points")
        }
        panel.setFrameOrigin(NSPoint(x: (x - ring.bounds.midX).rounded(),
                                     y: (y - ring.bounds.midY).rounded()))
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() {
        panel.orderOut(nil)
        ring.setAccessibilityElement(false)
        ring.setAccessibilityValue(nil)
        panel.title = ""
    }
}

private final class RingView: NSView {
    var style = Spot.Style.pointer

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(bounds)
        if case .calibration(let number) = style {
            let disc = NSBezierPath(ovalIn: bounds.insetBy(dx: 9, dy: 9))
            NSColor(calibratedWhite: 0.09, alpha: 1).setFill()
            disc.fill()
            NSColor.white.setStroke()
            disc.lineWidth = 3
            disc.stroke()
            let label = NSAttributedString(string: String(number), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 23, weight: .bold),
                .foregroundColor: NSColor.cyan
            ])
            let size = label.size()
            label.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
            return
        }
        let pinned = style == .mark
        let radius: CGFloat = pinned ? 19 : 10
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: bounds.midX - radius,
                                                         dy: bounds.midY - radius))
        let accent = pinned ? NSColor(srgbRed: 1, green: 0.32, blue: 0.02, alpha: 1)
                            : NSColor(srgbRed: 0, green: 0.78, blue: 1, alpha: 1)
        func stroke(_ color: NSColor, width: CGFloat) {
            color.setStroke()
            circle.lineWidth = width
            circle.stroke()
        }
        stroke(.black.withAlphaComponent(0.7), width: pinned ? 8 : 6)
        stroke(.white, width: pinned ? 6 : 4)
        stroke(accent, width: pinned ? 4 : 2.5)
        if !pinned {
            let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 29, dy: 29))
            NSColor.black.setStroke()
            dot.lineWidth = 2
            dot.stroke()
            accent.setFill()
            dot.fill()
        }
    }
}
