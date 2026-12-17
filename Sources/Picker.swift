import AppKit

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

extension Region {
    @MainActor var currentScreen: NSScreen? {
        NSScreen.screens.first {
            $0.displayID == displayID && $0.frame == frame &&
            $0.backingScaleFactor == scale && CGDisplayBounds(displayID) == bounds
        }
    }
}

/// Plain transparent AppKit panels. Drawing the selection requires no capture.
@MainActor
final class RegionPicker {
    private var panels: [SelectionPanel] = []
    private var completion: ((Region?) -> Void)?

    func present(_ completion: @escaping (Region?) -> Void) {
        guard panels.isEmpty else { return }
        self.completion = completion
        for screen in NSScreen.screens {
            let panel = SelectionPanel(contentRect: screen.frame, styleMask: .borderless,
                                       backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.hidesOnDeactivate = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isReleasedWhenClosed = false
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.display = screen
            view.finish = { [weak self] in self?.finish($0) }
            panel.contentView = view
            panel.makeFirstResponder(view)
            panel.setFrame(screen.frame, display: true)
            panels.append(panel)
            panel.orderFrontRegardless()
        }
        guard let first = panels.first else { finish(nil); return }
        first.makeKey()
    }

    func finish(_ region: Region? = nil) {
        guard let callback = completion else { return }
        completion = nil
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        callback(region)
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class SelectionView: NSView {
    var display: NSScreen?
    var finish: ((Region?) -> Void)?
    private var anchor: CGPoint?
    private var rect: CGRect = .zero
    private(set) var drawnSelection: CGRect?
    private var tip = "Drag over the reply    ·    Esc to cancel"

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func rightMouseDown(with event: NSEvent) { finish?(nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish?(nil) }
    }

    override func mouseDown(with event: NSEvent) {
        anchor = convert(event.locationInWindow, from: nil)
        rect = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let point = convert(event.locationInWindow, from: nil)
        rect = CGRect(x: anchor.x, y: anchor.y, width: point.x - anchor.x,
                      height: point.y - anchor.y).standardized.intersection(bounds).integral
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard anchor != nil else { return }
        mouseDragged(with: event)
        anchor = nil
        guard let screen = display, let id = screen.displayID else { finish?(nil); return }
        if rect.width < 40 || rect.height < 16 {
            rect = .zero
            tip = "Drag a larger area    ·    Esc to cancel"
            needsDisplay = true
            return
        }
        finish?(Region(displayID: id, displayName: screen.localizedName, frame: screen.frame,
                       bounds: CGDisplayBounds(id), scale: screen.backingScaleFactor, drag: rect))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill(using: .copy)
        let shade = NSBezierPath(rect: bounds)
        if !rect.isEmpty { shade.appendRect(rect) }
        shade.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.34).setFill()
        shade.fill()
        let label: String
        let y: CGFloat
        if !rect.isEmpty {
            let outline = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
            outline.lineWidth = 2
            NSColor.white.setStroke()
            outline.stroke()
            label = "\(Int(rect.width)) × \(Int(rect.height)) pt"
            y = rect.minY > 48 ? rect.minY - 40 : min(bounds.height - 44, rect.maxY + 8)
        } else {
            label = tip
            y = bounds.midY - 18
        }
        let text = NSAttributedString(string: label, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.white
        ])
        let size = text.size()
        let mid = rect.isEmpty ? bounds.midX : rect.midX
        let x = max(8, min(bounds.width - size.width - 40, mid - size.width / 2 - 16))
        let box = CGRect(x: x, y: y, width: size.width + 32, height: size.height + 16)
        NSColor(white: 0.08, alpha: 0.94).setFill()
        NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
        text.draw(at: CGPoint(x: x + 16, y: y + 8))
        drawnSelection = rect
    }
}
