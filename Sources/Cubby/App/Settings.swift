import AppKit
import SwiftUI
import NightKit
import Carbon.HIToolbox

/// UserDefaults-backed preferences (the SwiftUI views bind the same keys with @AppStorage).
enum Settings {
    static let d = UserDefaults.standard
    static let hotkeyChanged = Notification.Name("CubbyHotkeyChanged")

    static func register() {
        d.register(defaults: [
            "historyDays": 30, "soundEffects": false, "directPaste": true, "alwaysPlain": false,
            "ignoreConfidential": true, "cleanLinks": true, "detectSecrets": true, "secretMinutes": 10, "clearExpiredSecrets": true, "ignoreTransient": true, "linkPreviews": true, "showDuringSharing": false,
            "ignoredApps": "", "hotkeyCode": kVK_ANSI_V, "hotkeyMods": cmdKey | shiftKey, "hotkeyLabel": "⇧⌘V", "pausedUntil": 0.0,
        ])
    }

    static var historyDays: Int { d.integer(forKey: "historyDays") }    // 0 = forever
    static var soundEffects: Bool { d.bool(forKey: "soundEffects") }
    static var directPaste: Bool { d.bool(forKey: "directPaste") }
    static var alwaysPlain: Bool { d.bool(forKey: "alwaysPlain") }
    static var ignoreConfidential: Bool { d.bool(forKey: "ignoreConfidential") }
    static var ignoreTransient: Bool { d.bool(forKey: "ignoreTransient") }
    static var linkPreviews: Bool { d.bool(forKey: "linkPreviews") }
    static var cleanLinks: Bool { d.bool(forKey: "cleanLinks") }
    static var detectSecrets: Bool { d.bool(forKey: "detectSecrets") }
    /// nil = secrets are blurred but never deleted.
    static var secretLifetime: TimeInterval? { let m = d.integer(forKey: "secretMinutes"); return m > 0 ? Double(m) * 60 : nil }
    static var clearExpiredSecrets: Bool { d.bool(forKey: "clearExpiredSecrets") }
    static var sharing: NSWindow.SharingType { d.bool(forKey: "showDuringSharing") ? .readOnly : .none }
    static var ignoredApps: [String] {
        get { d.string(forKey: "ignoredApps")!.split(separator: "\n").map(String.init) }
        set { d.set(newValue.joined(separator: "\n"), forKey: "ignoredApps") }
    }
    static var hotkey: (code: UInt32, mods: UInt32, label: String) {
        (UInt32(d.integer(forKey: "hotkeyCode")), UInt32(d.integer(forKey: "hotkeyMods")), d.string(forKey: "hotkeyLabel")!)
    }

    /// Capture pause: 0 = running, `.infinity` = until resumed.
    static var pausedUntil: Double {
        get { d.double(forKey: "pausedUntil") }
        set { d.set(newValue, forKey: "pausedUntil") }
    }
    static var isPaused: Bool { pausedUntil > Date().timeIntervalSince1970 }

    static let historyChoices: [(String, Int)] = [("Day", 1), ("Week", 7), ("Month", 30), ("Year", 365), ("Forever", 0)]
}

// MARK: window

/// Brings one of our ordinary windows forward. An accessory app may not take focus from a keypress
/// (only from a click), so we become a regular app while such a window is open and go back when it closes.
enum Foreground {
    static func show(_ w: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        // Cooperative activation can refuse a keypress-driven activate(); LaunchServices ("open -a") is always allowed.
        if !NSApp.isActive {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, _ in
                DispatchQueue.main.async { w.makeKeyAndOrderFront(nil) }
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            DispatchQueue.main.async {
                if !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) { NSApp.setActivationPolicy(.accessory) }
            }
        }
    }
}

// MARK: new text clip (⌘N)

@MainActor final class NewTextWindow {
    static let shared = NewTextWindow()
    private var window: NSWindow?
    private let model = NewTextModel()

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 280), styleMask: [.titled, .closable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "New Text Clip"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: NewTextView(model: model) { [weak self] in self?.add() })
            w.center()
            window = w
        }
        model.text = ""
        window.map(Foreground.show)
    }

    private func add() {
        let s = model.text
        guard !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return NSSound.beep() }
        let items = [PayloadItem(types: ["public.utf8-plain-text"], data: ["public.utf8-plain-text": Data(s.utf8)])]
        DispatchQueue.global(qos: .userInitiated).async {
            ClipboardWatcher.ingest(items, bundleID: Bundle.main.bundleIdentifier, appName: "Cubby", date: Date(), store: .shared)
        }
        window?.close()
    }
}
