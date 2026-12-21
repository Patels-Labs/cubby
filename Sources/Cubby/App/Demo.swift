import AppKit

/// `Cubby --demo…`: opens one surface on sample clips, for working on the UI. Demo runs use a throwaway store in a
/// temporary folder and start no clipboard watcher, hotkey, menu bar item, timers or updater, so they can run next to
/// the real Cubby without touching its history.
///
/// `--demo` (drawer), `--demo-hover` (drawer, second card hovered), `--demo-colors` (a pinboard's colour choices), `--demo-filters`, `--demo-preview` (drawer + preview), `--demo-secret` (preview of a secret), `--demo-rename`, `--demo-reorder`, `--demo-newtext`,
/// `--demo-toast`, `--demo-settings [page name]`.
/// Add `--backdrop` for a white window behind the drawer, `-showDuringSharing YES` to make the drawer visible to screenshots, and `--light` for light mode.
@MainActor enum Demo {
    nonisolated static let isOn = CommandLine.arguments.contains { $0.hasPrefix("--demo") }
    nonisolated static let dir = FileManager.default.temporaryDirectory.appending(path: "cubby-demo-\(ProcessInfo.processInfo.processIdentifier)")

    static func launch(_ args: [String]) {
        func after(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        seed(Store.shared)
        if args.contains("--backdrop") { backdrop() }
        if args.contains("--demo-settings") {
            CubbySettings.show(pane: after("--demo-settings"))
        } else if args.contains("--demo-newtext") {
            NewTextWindow.shared.show()
        } else if args.contains("--demo-toast") {
            let area = NSScreen.main!.visibleFrame.insetBy(dx: 400, dy: 100)
            Toast.shared.show("Deleted 2 clips", action: ("Undo", { Toast.shared.show("Undone", in: area) }), in: area) // Undo answers
        } else {
            PanelController.shared.show()
            if args.contains("--demo-colors") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { PanelController.shared.demoColors() }
            }
            if args.contains("--demo-reorder") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { PanelController.shared.demoReorder() }
            }
            if args.contains("--demo-filters") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { PanelController.shared.demoFilters() }
            }
            if args.contains("--demo-hover") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { PanelController.shared.demoHover() }
            }
            if args.contains("--demo-rename") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { PanelController.shared.demoRename() }
            }
            if args.contains("--demo-secret") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { PanelController.shared.demoSecret() }
            }
            if args.contains("--demo-preview") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { PanelController.shared.demoPreview() }
            }
        }
    }

    /// `--backdrop`: a plain white window behind the drawer, to check the glass over a light app.
    private static var backdropWindow: NSWindow?
    private static func backdrop() {
        let f = NSScreen.main!.visibleFrame
        let w = NSWindow(contentRect: NSRect(x: f.maxX - 900, y: f.minY, width: 900, height: f.height), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        w.backgroundColor = .white
        w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
        w.orderFrontRegardless()
        backdropWindow = w
    }

    /// One clip of each kind, a secret, and two pinboards (one following an app).
    static func seed(_ store: Store) {
        func add(_ type: String, _ data: Data, app: String, _ name: String, ago minutes: Double) -> Int64? {
            ClipboardWatcher.ingest([PayloadItem(types: [type], data: [type: data])], bundleID: app, appName: name,
                                    date: Date(timeIntervalSinceNow: -minutes * 60), store: store, latePreviews: false)
        }
        let text = "public.utf8-plain-text"
        _ = add(text, Data("Let's move the review to Thursday at 3pm, and bring the updated onboarding flow so we can walk through it together.".utf8),
                app: "com.apple.mail", "Mail", ago: 2)
        let link = add(text, Data("https://developer.apple.com/documentation/appkit/nsglasseffectview".utf8), app: "com.apple.Safari", "Safari", ago: 9)
        _ = add(text, Data("#2F4BFF".utf8), app: "com.apple.DigitalColorMeter", "Digital Color Meter", ago: 30)
        _ = add("public.png", sampleImage(), app: "com.apple.Preview", "Preview", ago: 55)
        let code = add(text, Data("func greet(_ name: String) -> String {\n    \"Hello, \\(name)!\"\n}".utf8), app: "com.apple.dt.Xcode", "Xcode", ago: 70)
        _ = add(text, Data("AKIAIOSFODNN7EXAMPLE".utf8), app: "com.apple.Terminal", "Terminal", ago: 4)
        _ = add("public.file-url", Data("file:///Applications/Safari.app/".utf8), app: "com.apple.finder", "Finder", ago: 60 * 26)
        _ = add(text, Data("Meeting notes: ship the glass redesign, then write the release notes.".utf8), app: "com.apple.Notes", "Notes", ago: 60 * 50)
        let boards = store.pinboards()
        if let work = boards.first { store.pin([link, code].compactMap { $0 }, to: work.id) }
        if boards.count > 1 { store.bindApp("com.apple.dt.Xcode", to: boards[1].id) }
    }

    /// A small gradient "screenshot" for the image clip.
    private static func sampleImage() -> Data {
        let img = NSImage(size: NSSize(width: 640, height: 400), flipped: false) { r in
            NSGradient(colors: [NSColor(srgbRed: 0.18, green: 0.29, blue: 1, alpha: 1), NSColor(srgbRed: 0.94, green: 0.22, blue: 0.1, alpha: 1)])!
                .draw(in: r, angle: -30)
            NSColor(white: 1, alpha: 0.85).setFill()
            NSBezierPath(roundedRect: r.insetBy(dx: 120, dy: 90), xRadius: 18, yRadius: 18).fill()
            return true
        }
        let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
        return rep.representation(using: .png, properties: [:])!
    }
}
