import AppKit

/// A drag over any display picks a rectangle. Each command gives the rectangle a border of its own, so the
/// border shows which command is active. Escape, a right click or a click with no drag cancels.
@MainActor
final class RegionSelector {
    enum Border { case solid, dashed }

    private var windows: [NSWindow] = []
    private var pointerTimer: Timer?
    private var done: ((CGRect?) -> Void)?

    /// `done` gets the rectangle in the coordinates of screencapture -R (points, origin at the top left
    /// of the main display), or nil after a cancel. The windows are off the screen before `done` runs.
    func begin(border: Border, color: NSColor, done: @escaping (CGRect?) -> Void) {
        guard windows.isEmpty else { return }
        self.done = done
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        for screen in NSScreen.screens {
            let frame = screen.frame
            let view = RegionView(frame: NSRect(origin: .zero, size: frame.size))
            view.border = border
            view.color = color
            view.finish = { [weak self] rect in
                self?.end(rect.map {
                    CGRect(x: frame.minX + $0.minX, y: top - (frame.minY + $0.maxY), width: $0.width, height: $0.height)
                })
            }
            let window = RegionWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isOpaque = false
            // Almost clear: a fully clear window lets the clicks through to the windows below.
            window.backgroundColor = NSColor(white: 0, alpha: 0.01)
            window.hasShadow = false
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.setFrame(frame, display: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            windows.append(window)
        }

        // Nonactivating panels may never receive cursor events. Draw from the
        // global pointer position, including before the first move and during drags.
        updatePointer()
        NSCursor.hide()
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePointer() }
        }
        pointerTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func updatePointer() {
        let point = NSEvent.mouseLocation
        for window in windows {
            guard let view = window.contentView as? RegionView else { continue }
            view.pointer = window.frame.contains(point)
                ? view.convert(window.convertPoint(fromScreen: point), from: nil) : nil
        }
    }

    private func end(_ rect: CGRect?) {
        guard let done else { return }
        self.done = nil
        pointerTimer?.invalidate()
        pointerTimer = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
        NSCursor.unhide()
        done(rect)
    }
}

private final class RegionWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class RegionView: NSView {
    var border = RegionSelector.Border.solid
    var color = NSColor.white
    var finish: ((NSRect?) -> Void)?
    private var origin: NSPoint?
    private var selection = NSRect.zero

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var pointer: NSPoint? {
        didSet {
            guard pointer != oldValue else { return }
            for point in [oldValue, pointer].compactMap({ $0 }) {
                setNeedsDisplay(NSRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24))
            }
        }
    }

    private func drawPointer() {
        guard let p = pointer else { return }
        let cross = NSBezierPath()
        cross.move(to: NSPoint(x: p.x - 8, y: p.y))
        cross.line(to: NSPoint(x: p.x + 8, y: p.y))
        cross.move(to: NSPoint(x: p.x, y: p.y - 8))
        cross.line(to: NSPoint(x: p.x, y: p.y + 8))
        cross.lineCapStyle = .round
        NSColor.black.setStroke()
        cross.lineWidth = 3
        cross.stroke()
        NSColor.white.setStroke()
        cross.lineWidth = 1
        cross.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        origin = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin else { return }
        var p = convert(event.locationInWindow, from: nil)
        p.x = min(max(p.x, bounds.minX), bounds.maxX)
        p.y = min(max(p.y, bounds.minY), bounds.maxY)
        selection = NSRect(x: min(origin.x, p.x), y: min(origin.y, p.y), width: abs(p.x - origin.x), height: abs(p.y - origin.y))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let rect = selection.integral
        finish?(rect.width >= 3 && rect.height >= 3 ? rect : nil)
    }

    override func rightMouseDown(with event: NSEvent) { finish?(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish?(nil) } // Escape
    }

    override func draw(_ dirtyRect: NSRect) {
        defer { drawPointer() }
        guard selection.width > 0, selection.height > 0 else { return }
        color.withAlphaComponent(0.08).setFill()
        selection.fill()
        // A dark line below the colored one, so the border shows on light and on dark content.
        let path = NSBezierPath(rect: selection.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 2
        NSColor(white: 0, alpha: 0.5).setStroke()
        path.stroke()
        path.lineWidth = 1
        if border == .dashed { path.setLineDash([6, 4], count: 2, phase: 0) }
        color.withAlphaComponent(1).setStroke()
        path.stroke()
    }
}
