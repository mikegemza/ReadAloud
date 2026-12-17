import CoreGraphics

struct Region: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let displayName: String
    let frame: CGRect       // AppKit desktop points, bottom-left origin
    let bounds: CGRect      // Quartz desktop points, top-left origin
    let scale: CGFloat
    let selection: CGRect   // AppKit points local to this display

    init?(displayID: CGDirectDisplayID, displayName: String, frame: CGRect,
          bounds: CGRect, scale: CGFloat, drag: CGRect) {
        let local = CGRect(origin: .zero, size: frame.size)
        let rect = drag.standardized.intersection(local).integral
        guard !rect.isNull, rect.width >= 40, rect.height >= 16,
              local.contains(rect), bounds.size == frame.size, scale > 0 else { return nil }
        self.displayID = displayID
        self.displayName = displayName
        self.frame = frame
        self.bounds = bounds
        self.scale = scale
        selection = rect
    }

    var desktopRect: CGRect {
        selection.offsetBy(dx: frame.minX, dy: frame.minY)
    }

    var captureRect: CGRect {
        CGRect(x: bounds.minX + selection.minX, y: bounds.minY + frame.height - selection.maxY,
               width: selection.width, height: selection.height)
    }
}

extension Region {
    /// Pick the shortest usable move on the selected display. Never move
    /// another app's window. The monitor still checks overlap before reading.
    func placement(for window: CGRect, within visible: CGRect) -> CGPoint? {
        let area = desktopRect.insetBy(dx: -12, dy: -12)
        guard window.intersects(area), visible.width >= window.width, visible.height >= window.height
        else { return nil }
        let x = max(visible.minX, min(visible.maxX - window.width, window.minX))
        let y = max(visible.minY, min(visible.maxY - window.height, window.minY))
        let options = [
            CGPoint(x: x, y: area.minY - window.height), CGPoint(x: x, y: area.maxY),
            CGPoint(x: area.minX - window.width, y: y), CGPoint(x: area.maxX, y: y)
        ]
        func distance(_ pt: CGPoint) -> CGFloat {
            hypot(pt.x - window.minX, pt.y - window.minY)
        }
        return options.filter { visible.contains(CGRect(origin: $0, size: window.size)) }
            .min { distance($0) < distance($1) }
    }
}
