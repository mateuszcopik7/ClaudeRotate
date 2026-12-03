import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    let model = Model()
    var watch: AnyCancellable?
    var cleanup: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath.circle", accessibilityDescription: "ClaudeRotate")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.action = #selector(toggle)
        statusItem.button?.target = self
        popover.behavior = .transient
        let hosting = NSHostingController(rootView: PanelView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        model.closePanel = { [weak self] in self?.popover.performClose(nil) }
        model.openCleanup = { [weak self] in self?.showCleanup() }
        watch = model.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.updateTitle() } }
        model.reload()
        updateTitle()
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.model.reload() }
    }

    func updateTitle() {
        let value = model.current.flatMap { shownSession(model.usage[$0]) }
        statusItem.button?.title = model.busy ? " …" : value.map { " \(Int($0.rounded()))%" } ?? ""
    }

    @objc func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        guard let button = statusItem.button else { return }
        model.reload()
        if let view = popover.contentViewController?.view {
            view.layoutSubtreeIfNeeded()
            popover.contentSize = view.fittingSize
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate()
    }

    func showCleanup() {
        if cleanup == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: CleanupView(model: model)))
            window.title = "Clean up"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            cleanup = window
        }
        model.scan()
        cleanup?.center()
        cleanup?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

// `--render file.png [dark]`: saves the panel with made-up accounts, for the README.
func render(_ path: String, dark: Bool) {
    MainActor.assumeIsolated {
        let model = Model()
        model.profiles = [Profile(id: "a", name: "Personal"), Profile(id: "b", name: "Work"), Profile(id: "c", name: "Side project")]
        model.current = "a"
        model.usage = [
            "a": Limits(session: 82, week: 46, sessionReset: Date().addingTimeInterval(3600), at: Date().addingTimeInterval(-240)),
            "b": Limits(session: 12, week: 31, at: Date().addingTimeInterval(-1500)),
            "c": Limits(session: 0, week: 7, at: Date().addingTimeInterval(-5400)),
        ]
        let host = NSHostingView(rootView: PanelView(model: model).background(Color(nsColor: .windowBackgroundColor)))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
    render(args[i + 1], dark: args.contains("dark"))
    exit(0)
}
if args.contains("--list") {
    let profiles = loadProfiles(), all = limits(for: profiles), current = currentAccount()
    for p in profiles {
        let l = all[p.id]
        print("\(p.id == current ? "*" : " ") \(p.name)\t5h \(shownSession(l).map { "\(Int($0))%" } ?? "?")\tweek \(shownWeek(l).map { "\(Int($0))%" } ?? "?")\t\(l.map { age($0.at) } ?? "-")")
    }
    exit(0)
}
if args.contains("--self-test") { exit(selfTest() ? 0 : 1) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
