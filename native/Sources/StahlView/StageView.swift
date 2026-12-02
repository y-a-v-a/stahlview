// The window's content: the Metal view with the interface laid over it, and all input.
// drag = look around (with inertia) · scroll / pinch = zoom · hairline = scrub through dusk
import AppKit
import MetalKit
import SwiftUI
import Combine
import StahlCore

/// A hosting view that never takes a click (title, clock, loading line).
private final class PassiveHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The hairline at the bottom: scrub through dusk.
final class ScrubberView: NSView {
    var t = 0.0 { didSet { if t != oldValue { needsDisplay = true } } }
    var onScrub: (Double?) -> Void = { _ in }
    private(set) var scrubbing = false

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let y = bounds.midY.rounded() + 0.5
        let c = NSColor(srgbRed: 236 / 255, green: 228 / 255, blue: 214 / 255, alpha: 1)
        c.withAlphaComponent(0.18).setFill()
        NSRect(x: 0, y: y - 0.5, width: bounds.width, height: 1).fill()
        let x = bounds.width * CGFloat(t)
        c.withAlphaComponent(0.6).setFill()
        NSRect(x: 0, y: y - 0.5, width: x, height: 1).fill()
        c.withAlphaComponent(0.85).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)).fill()
    }
    private func value(_ e: NSEvent) -> Double {
        let p = convert(e.locationInWindow, from: nil)
        return Double(min(1, max(0, p.x / max(bounds.width, 1))))
    }
    override func mouseDown(with event: NSEvent) { scrubbing = true; onScrub(value(event)) }
    override func mouseDragged(with event: NSEvent) { if scrubbing { onScrub(value(event)) } }
    override func mouseUp(with event: NSEvent) { scrubbing = false; onScrub(nil) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

final class StageView: NSView {
    let engine: Engine
    let metalView: MTKView
    private let overlay: NSView
    private let scrubber = ScrubberView()
    private let menuButton: NSView
    private let panel: NSView
    private let credits: NSView
    private var link: CADisplayLink?
    private var lastActivity = CACurrentMediaTime()
    private var cursorHidden = false
    private var bag = Set<AnyCancellable>()
    private var idleTimer: Timer?

    init(engine: Engine) {
        self.engine = engine
        metalView = MTKView(frame: .zero, device: engine.device)
        let hud = engine.hud
        overlay = PassiveHostingView(rootView: PassiveOverlay(hud: hud))
        menuButton = NSHostingView(rootView: MenuButton(hud: hud))
        panel = NSHostingView(rootView: ControlsPanel(hud: hud))
        credits = NSHostingView(rootView: CreditsCard(hud: hud))
        super.init(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        metalView.colorPixelFormat = .bgra8Unorm
        metalView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        metalView.framebufferOnly = true
        metalView.isPaused = true                 // driven by our own display link
        metalView.enableSetNeedsDisplay = false
        metalView.autoResizeDrawable = true
        metalView.delegate = engine
        // the picture is authored in sRGB: say so, and wide-gamut displays show the same colors
        (metalView.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        (metalView.layer as? CAMetalLayer)?.isOpaque = true

        for v in [metalView, overlay, scrubber, menuButton, panel, credits] as [NSView] { addSubview(v) }
        for v in [scrubber, menuButton, panel, credits] { v.alphaValue = 0 }
        panel.isHidden = true; credits.isHidden = true
        if !hud.uiEnabled { scrubber.isHidden = true; menuButton.isHidden = true }
        scrubber.onScrub = { [weak self] t in self?.engine.scrub(t); self?.activity() }

        hud.$t.sink { [weak self] t in self?.scrubber.t = t }.store(in: &bag)
        hud.$panelOpen.removeDuplicates().sink { [weak self] open in self?.fade(self?.panel, visible: open, duration: 0.3); self?.activity() }.store(in: &bag)
        hud.$creditsOpen.removeDuplicates().sink { [weak self] open in self?.fade(self?.credits, visible: open, duration: 0.4); self?.activity() }.store(in: &bag)
        idleTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.updateIdle() }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { idleTimer?.invalidate(); link?.invalidate() }

    // MARK: - layout

    override func layout() {
        super.layout()
        let b = bounds
        metalView.frame = b; overlay.frame = b; credits.frame = b
        let bottom = max(30, b.height * 0.036)
        scrubber.frame = NSRect(x: b.width * 0.12, y: bottom, width: b.width * 0.76, height: 22)
        let left = max(28, b.width * 0.03)
        menuButton.frame = NSRect(x: left - 10 - 3, y: max(26, b.height * 0.032) - 11 - 3, width: 36, height: 36)
        let size = panel.fittingSize
        panel.frame = NSRect(x: left, y: bottom + 36, width: size.width, height: size.height)
    }

    // MARK: - the display link

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        guard window != nil else { return }
        let l = displayLink(target: self, selector: #selector(step(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        window?.makeFirstResponder(self)
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @objc private func step(_ link: CADisplayLink) { engine.tick(view: metalView, link: link) }

    // MARK: - idle: the interface and the cursor go away

    private func fade(_ view: NSView?, visible: Bool, duration: TimeInterval) {
        guard let view else { return }
        if visible { view.isHidden = false }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            view.animator().alphaValue = visible ? 1 : 0
        }, completionHandler: { if !visible && view.alphaValue == 0 { view.isHidden = true } })
        if view === panel { needsLayout = true }
    }

    func activity() {
        lastActivity = CACurrentMediaTime()
        if cursorHidden { NSCursor.unhide(); cursorHidden = false }
        updateIdle()
    }

    private func updateIdle() {
        let hud = engine.hud
        let idle = !hud.panelOpen && !hud.creditsOpen && !scrubber.scrubbing && CACurrentMediaTime() - lastActivity > 2.6
        hud.set(\.idle, idle)
        let shown = hud.loaded && hud.since > 3 && !idle
        if hud.uiEnabled {
            setAlpha(scrubber, hud.loaded && !idle ? 1 : 0)
            setAlpha(menuButton, shown ? 1 : 0)
        }
        let inside = window.map { $0.isKeyWindow && bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        if idle && inside && !cursorHidden { NSCursor.hide(); cursorHidden = true }
        if (!idle || !inside) && cursorHidden { NSCursor.unhide(); cursorHidden = false }
    }
    private var targets: [ObjectIdentifier: CGFloat] = [:]
    private func setAlpha(_ view: NSView, _ a: CGFloat) {
        if targets[ObjectIdentifier(view)] == a { return }
        targets[ObjectIdentifier(view)] = a
        NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.7; view.animator().alphaValue = a }
    }

    // MARK: - input

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) { activity() }

    private var lastDrag = NSPoint.zero
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if engine.hud.panelOpen, !panel.frame.contains(convert(event.locationInWindow, from: nil)) { /* a click outside leaves the panel open, as on the web */ }
        lastDrag = event.locationInWindow
        engine.controls.beginDrag(now: event.timestamp)
        NSCursor.closedHand.set()
        activity()
    }
    override func mouseDragged(with event: NSEvent) {
        let p = event.locationInWindow
        // AppKit's y points up; the controls take y pointing down, as in the browser
        engine.controls.drag(dx: Double(p.x - lastDrag.x), dy: Double(lastDrag.y - p.y), viewHeight: Double(max(bounds.height, 1)), now: event.timestamp)
        lastDrag = p
        activity()
    }
    override func mouseUp(with event: NSEvent) {
        engine.controls.endDrag(now: event.timestamp)
        NSCursor.openHand.set()
        activity()
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func scrollWheel(with event: NSEvent) {
        // a wheel notch is about 10 lines of 10 points; a trackpad reports points directly
        let dy = event.hasPreciseScrollingDeltas ? -Double(event.scrollingDeltaY) : -Double(event.scrollingDeltaY) * 33
        if dy != 0 { engine.controls.scroll(deltaY: dy) }
        activity()
    }
    override func magnify(with event: NSEvent) {
        engine.controls.magnify(Double(event.magnification))
        activity()
    }

    override func keyDown(with event: NSEvent) {
        activity()
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty, event.keyCode == 53 { // esc
            if engine.hud.creditsOpen { engine.hud.creditsOpen = false }
            else if engine.hud.panelOpen { engine.hud.panelOpen = false }
            else if window?.styleMask.contains(.fullScreen) == true { window?.toggleFullScreen(nil) }
            return
        }
        super.keyDown(with: event)
    }
}
