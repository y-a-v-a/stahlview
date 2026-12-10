// The application: one window, a menu bar, full screen.
import AppKit
import MetalKit
import StahlCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let args: Arguments
    var window: NSWindow!
    var engine: Engine!
    var stage: StageView!
    private var awake: NSObjectProtocol?
    private let defaults = UserDefaults.standard

    init(args: Arguments) { self.args = args }

    func applicationDidFinishLaunching(_ note: Notification) {
        guard let engine = Engine(args: args) else {
            let a = NSAlert(); a.messageText = "This Mac has no Metal device."; a.runModal()
            NSApp.terminate(nil); return
        }
        self.engine = engine
        stage = StageView(engine: engine)

        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(1440, screen.width * 0.8), h = min(screen.height * 0.8, w * 9 / 16)
        window = NSWindow(contentRect: NSRect(x: screen.midX - w / 2, y: screen.midY - h / 2, width: w, height: h),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Case Study House Nº 22"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentMinSize = NSSize(width: 480, height: 300)
        window.isReleasedWhenClosed = false
        window.contentView = stage
        window.delegate = self
        window.setFrameAutosaveName("stage")
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(stage)
        NSApp.activate(ignoringOtherApps: true)

        engine.hud.onAction = { [weak self] a in self?.engine.perform(a) }
        engine.hud.onFullscreen = { [weak self] in self?.window.toggleFullScreen(nil) }
        engine.hud.onSaveStill = { [weak self] in self?.saveStill(nil) }
        buildMenu()

        // a picture to sit in front of: keep the display awake
        awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Showing the view")

        let full = args.fullscreen ?? defaults.bool(forKey: "fullscreen")
        engine.load { [weak self] in
            if self?.args.showPanel == true { self?.engine.hud.panelOpen = true }
            if self?.args.showCredits == true { self?.engine.hud.creditsOpen = true }
            if let s = self?.args.exitAfter { DispatchQueue.main.asyncAfter(deadline: .now() + s) { NSApp.terminate(nil) } }
        }
        if full { DispatchQueue.main.async { self.window.toggleFullScreen(nil) } }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ note: Notification) { if let awake { ProcessInfo.processInfo.endActivity(awake) } }

    // MARK: window

    func windowDidEnterFullScreen(_ n: Notification) { defaults.set(true, forKey: "fullscreen"); engine.surfaceChanged() }
    func windowDidExitFullScreen(_ n: Notification) { defaults.set(false, forKey: "fullscreen"); engine.surfaceChanged() }
    func windowDidChangeOcclusionState(_ n: Notification) { engine.setHidden(!window.occlusionState.contains(.visible)) }
    func windowDidChangeScreen(_ n: Notification) { engine.surfaceChanged() }
    func windowDidMiniaturize(_ n: Notification) { engine.setHidden(true) }
    func windowDidDeminiaturize(_ n: Notification) { engine.setHidden(false) }
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposed: NSApplication.PresentationOptions = []) -> NSApplication.PresentationOptions {
        [.fullScreen, .autoHideMenuBar, .autoHideDock, .autoHideToolbar]
    }

    // MARK: menu

    private func item(_ title: String, _ sel: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = []) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = self
        return i
    }

    private func buildMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: title); m.autoenablesItems = true
            items.forEach(m.addItem)
            let top = NSMenuItem(title: title, action: nil, keyEquivalent: ""); top.submenu = m
            main.addItem(top)
        }
        let name = "Stahl View"
        let about = item("About \(name)", #selector(showCredits(_:)))
        let hide = NSMenuItem(title: "Hide \(name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"); hide.keyEquivalentModifierMask = .command
        let others = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h"); others.keyEquivalentModifierMask = [.command, .option]
        let quit = NSMenuItem(title: "Quit \(name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); quit.keyEquivalentModifierMask = .command
        add(name, [about, .separator(), hide, others, .separator(), quit])

        let close = NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"); close.keyEquivalentModifierMask = .command
        add("File", [item("Save Still…", #selector(saveStill(_:)), "s"), .separator(), close])

        var speeds: [NSMenuItem] = []
        for (i, label) in Timeline.speedLabels.enumerated() {
            let s = item(label == "real" ? "Real Time" : label, #selector(setSpeed(_:))); s.tag = i; speeds.append(s)
        }
        let speedMenu = NSMenu(title: "Speed"); speeds.forEach(speedMenu.addItem)
        let speedItem = NSMenuItem(title: "Speed", action: nil, keyEquivalent: ""); speedItem.submenu = speedMenu
        add("Sunset", [item("Play / Pause", #selector(play(_:)), " "), item("Replay", #selector(replay(_:)), "r"), .separator(),
                       speedItem, item("Slower", #selector(slower(_:)), "-"), item("Faster", #selector(faster(_:)), "="), ])

        let fs = NSMenuItem(title: "Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"); fs.keyEquivalentModifierMask = []
        let fs2 = NSMenuItem(title: "Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"); fs2.keyEquivalentModifierMask = [.command, .control]
        fs2.isAlternate = false; fs2.isHidden = true; fs2.allowsKeyEquivalentWhenHidden = true
        add("View", [item("Drift", #selector(drift(_:)), "d"), .separator(),
                     item("House", #selector(house(_:)), "h"), item("Buildings", #selector(buildings(_:)), "b"), item("Reflections", #selector(reflections(_:)), "l"), .separator(),
                     item("Steady Frames", #selector(steady(_:))), item("Controls", #selector(controls(_:)), "c"), item("Credits", #selector(showCredits(_:)), "i"),
                     .separator(), fs, fs2])
        let mini = NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"); mini.keyEquivalentModifierMask = .command
        add("Window", [mini])
        NSApp.mainMenu = main
    }

    @objc func play(_ s: Any?) { engine.perform(.play); stage.activity() }
    @objc func replay(_ s: Any?) { engine.perform(.replay); stage.activity() }
    @objc func slower(_ s: Any?) { engine.perform(.slower); stage.activity() }
    @objc func faster(_ s: Any?) { engine.perform(.faster); stage.activity() }
    @objc func setSpeed(_ s: NSMenuItem) { engine.perform(.speed(s.tag)) }
    @objc func drift(_ s: Any?) { engine.perform(.drift) }
    @objc func house(_ s: Any?) { engine.perform(.house) }
    @objc func buildings(_ s: Any?) { engine.perform(.buildings) }
    @objc func reflections(_ s: Any?) { engine.perform(.reflections) }
    @objc func steady(_ s: Any?) { engine.perform(.steady) }
    @objc func controls(_ s: Any?) { engine.hud.panelOpen.toggle() }
    @objc func showCredits(_ s: Any?) { engine.hud.creditsOpen.toggle() }

    @objc func saveStill(_ s: Any?) {
        guard engine.hud.loaded, engine.renderer != nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        panel.nameFieldStringValue = "Stahl View \(f.string(from: Date())).png"
        panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        let aspect = Double(stage.bounds.width / max(stage.bounds.height, 1))
        panel.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, let url = panel.url, let self else { return }
            do { try self.engine.saveStill(aspect: aspect, to: url) }
            catch { NSAlert(error: error).beginSheetModal(for: self.window) }
        }
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ m: NSMenuItem) -> Bool {
        let hud = engine.hud
        switch m.action {
        case #selector(drift(_:)): m.state = hud.drift ? .on : .off
        case #selector(house(_:)): m.state = hud.house ? .on : .off
        case #selector(buildings(_:)): m.state = hud.buildings ? .on : .off; return args.buildings
        case #selector(reflections(_:)): m.state = hud.reflections ? .on : .off; return args.reflections
        case #selector(steady(_:)): m.state = hud.steady ? .on : .off
        case #selector(setSpeed(_:)): m.state = hud.speedIndex == m.tag ? .on : .off
        case #selector(play(_:)): m.title = hud.playing ? "Pause" : "Play"
        case #selector(saveStill(_:)): return hud.loaded
        default: break
        }
        return true
    }
}

func runApp(_ args: Arguments) -> Never {
    let app = NSApplication.shared
    let delegate = AppDelegate(args: args)
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
    exit(0)
}
