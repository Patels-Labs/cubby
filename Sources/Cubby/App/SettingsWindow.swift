import AppKit
import Carbon.HIToolbox
import NightKit
import ServiceManagement
import SwiftUI

/// Cubby's Settings: NightKit's glass Settings window (sidebar of coloured tiles, pages of grouped rows).
enum CubbySettings {
    /// `pane` picks the page it opens on (for `Cubby --demo-settings Privacy`).
    static func show(pane: String? = nil) {
        MainActor.assumeIsolated { open(pane: pane) } // every caller is on the main thread (menus, the drawer, launch)
    }

    @MainActor private static func open(pane: String?) {
        if let pane, let p = SettingsPane(rawValue: pane) { SettingsNav.shared.page = p }
        // An accessory app may not take focus from a keypress, so it's a regular app while Settings is open.
        NSApp.setActivationPolicy(.regular)
        SettingsWindow.show(title: "Cubby Settings") { SettingsView() }
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "settings" }) { Foreground.show(w); pauseHotkeyWhileKey(w) }
    }

    private static var watching = false

    /// While Settings is frontmost the drawer's hotkey is off, so the shortcut recorder can take the current keys.
    @MainActor private static func pauseHotkeyWhileKey(_ w: NSWindow) {
        guard !watching else { return }
        watching = true
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: w, queue: .main) { _ in Hotkeys.shared.unregisterAll() }
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            nc.addObserver(forName: name, object: w, queue: .main) { _ in nc.post(name: Settings.hotkeyChanged, object: nil) }
        }
        if w.isKeyWindow { Hotkeys.shared.unregisterAll() }
    }
}

enum SettingsPane: String, SettingsPage {
    case general = "General", privacy = "Privacy", shortcuts = "Shortcuts", about = "About"
    var title: String { rawValue }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .privacy: "hand.raised.fill"
        case .shortcuts: "command"
        case .about: "info.circle"
        }
    }
    var tile: Color {
        switch self {
        case .general: Color(nsColor: .systemGray)
        case .privacy: Color(nsColor: .systemBlue)
        case .shortcuts: Color(nsColor: .systemPink)
        case .about: Color(nsColor: .systemIndigo)
        }
    }
}

@MainActor @Observable final class SettingsNav {
    static let shared = SettingsNav()
    var page = SettingsPane.general
}

private struct SettingsView: View {
    @State private var nav = SettingsNav.shared

    var body: some View {
        SettingsLayout(selection: $nav.page) { p in
            VStack(alignment: .leading, spacing: 18) {
                SettingsTitle(p.rawValue)
                switch p {
                case .general: GeneralPage()
                case .privacy: PrivacyPage()
                case .shortcuts: ShortcutsPage().disabled(nav.page != .shortcuts) // a hidden page stops listening
                case .about: AboutPage()
                }
            }
        }
    }
}

/// A short list of choices as a NightKit menu picker, for any value that has a text id.
@MainActor private func picker<V: Hashable & CustomStringConvertible>(_ title: String, _ options: [(String, V)], _ value: V,
                                                                      _ set: @escaping (V) -> Void) -> some View {
    MenuPicker(title, options: options.map { .init(id: $0.1.description, name: $0.0) }, chosen: value.description) { id in
        if let v = options.first(where: { $0.1.description == id })?.1 { set(v) }
    }
}

// MARK: - General

private struct GeneralPage: View {
    @AppStorage("soundEffects") private var sound = false
    @AppStorage("directPaste") private var direct = true
    @AppStorage("alwaysPlain") private var plain = false
    @AppStorage("historyDays") private var days = 30
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var loginError = ""
    @State private var trusted = AXIsProcessTrusted()
    @State private var pendingDays: Int?
    @State private var confirmErase = false

    var body: some View {
        SettingsGroup(title: "Appearance") {
            SettingsRow(label: "Accent colour") { AccentPicker() }
        }
        SettingsGroup(title: "Startup", foot: loginError) {
            SettingsRow(label: "Open at login") { NightSwitch("Open at login", isOn: Binding(get: { login }, set: setLogin)) }
            SettingsRow(label: "Play a sound when something is copied") { NightSwitch("Sound", isOn: $sound) }
        }
        SettingsGroup(title: "Pasting", foot: direct && !trusted ? "Pasting into other apps needs Accessibility permission." : "") {
            SettingsRow(label: "Paste clips") {
                picker("Paste clips", [("Into the app you were in", true), ("To the clipboard only", false)], direct) { direct = $0 }
            }
            if direct && !trusted {
                SettingsRow(label: "Accessibility") { Button("Grant…") { PasteboardWriter.askForDirectPaste() }.quietButton(small: true) }
            }
            SettingsRow(label: "Always paste as plain text") { NightSwitch("Plain text", isOn: $plain) }
        }
        SettingsGroup(title: "History", foot: "Pinned clips are always kept.") {
            SettingsRow(label: "Keep history for") {
                picker("Keep history for", Settings.historyChoices, days) { new in
                    if new != 0 && (days == 0 || new < days) { pendingDays = new } else { days = new }
                }
            }
            SettingsRow(label: "Erase all history") { Button("Erase…", role: .destructive) { confirmErase = true }.destructiveButton(small: true) }
        }
        .confirmationDialog("Clips older than this will be deleted now. Pinned clips are kept.",
                            isPresented: Binding(get: { pendingDays != nil }, set: { if !$0 { pendingDays = nil } })) {
            Button("Delete Older Clips", role: .destructive) {
                if let n = pendingDays { days = n; Store.shared.trim(before: Date(timeIntervalSinceNow: -Double(n) * 86400)) }
                pendingDays = nil
            }
        }
        .confirmationDialog("Erase all history? Pinned clips are kept.", isPresented: $confirmErase) {
            Button("Erase History", role: .destructive) { Store.shared.eraseHistory() }
        }
        .onReceive(SettingsWindow.reopened) { _ in // pages are built once: re-read live state when Settings reopens
            login = SMAppService.mainApp.status == .enabled
            trusted = AXIsProcessTrusted()
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = ""
        } catch { loginError = error.localizedDescription; log("login item: \(error)") }
        login = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Privacy

private struct PrivacyPage: View {
    @AppStorage("ignoreConfidential") private var confidential = true
    @AppStorage("ignoreTransient") private var transient = true
    @AppStorage("linkPreviews") private var previews = true
    @AppStorage("cleanLinks") private var cleanLinks = true
    @AppStorage("detectSecrets") private var detectSecrets = true
    @AppStorage("secretMinutes") private var secretMinutes = 10
    @AppStorage("clearExpiredSecrets") private var clearExpired = true
    @AppStorage("showDuringSharing") private var sharing = false
    @AppStorage("ignoredApps") private var ignored = ""

    private var apps: [String] { ignored.split(separator: "\n").map(String.init) }

    var body: some View {
        SettingsGroup(title: "Copies to skip") {
            SettingsRow(label: "Passwords and other confidential copies") { NightSwitch("Confidential copies", isOn: $confidential) }
            SettingsRow(label: "Temporary copies made by apps") { NightSwitch("Temporary copies", isOn: $transient) }
        }
        SettingsGroup(title: "Secrets", foot: "API keys, card numbers and one-time codes are blurred until you hover them or hold ⌥.") {
            SettingsRow(label: "Blur and delete secrets") { NightSwitch("Secrets", isOn: $detectSecrets) }
            if detectSecrets {
                SettingsRow(label: "Delete them after") {
                    picker("Delete secrets after", [1, 5, 10, 30].map { ("\($0) min", $0) } + [("Never", 0)], secretMinutes) { secretMinutes = $0 }
                }
                SettingsRow(label: "Also clear them from the clipboard") { NightSwitch("Clear from clipboard", isOn: $clearExpired) }
                    .disabled(secretMinutes == 0)
            }
        }
        SettingsGroup(title: "Links") {
            SettingsRow(label: "Remove tracking (utm_, fbclid, …)") { NightSwitch("Remove tracking", isOn: $cleanLinks) }
            SettingsRow(label: "Fetch titles and images") { NightSwitch("Link previews", isOn: $previews) }
        }
        SettingsGroup(title: "Screen sharing", foot: "When off, the drawer is hidden from screen sharing and recordings.") {
            SettingsRow(label: "Show the drawer while sharing") { NightSwitch("Show while sharing", isOn: $sharing) }
        }
        SettingsGroup(title: "Never save copies from") {
            ForEach(apps, id: \.self) { bundleID in
                IgnoredAppRow(bundleID: bundleID) { ignored = apps.filter { $0 != bundleID }.joined(separator: "\n") }
            }
            SettingsRow(label: apps.isEmpty ? "No apps yet" : "Add another") { Button("Add App…") { addApp() }.quietButton(small: true) }
        }
    }

    private func addApp() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        let ids = p.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }.filter { !apps.contains($0) }
        ignored = (apps + ids).joined(separator: "\n")
    }
}

/// An ignored app: its icon and name, and a button to stop ignoring it.
private struct IgnoredAppRow: View {
    let bundleID: String
    let remove: () -> Void

    var body: some View {
        let name = AppInfo.name(bundleID)
        HStack(spacing: Space.s8) {
            Image(nsImage: AppInfo.icon(bundleID, size: 16) ?? NSImage()).resizable().frame(width: 16, height: 16)
            Text(name).frame(maxWidth: .infinity, alignment: .leading)
            NightKit.IconButton("minus", help: "Stop ignoring \(name)", small: true, action: remove)
        }
        .padding(.horizontal, Space.s12)
        .frame(minHeight: 34)
    }
}

// MARK: - Shortcuts

private struct ShortcutsPage: View {
    @AppStorage("hotkeyLabel") private var label = "⇧⌘V"

    static let keys: [(String, [String])] = [
        ("Paste", ["↩"]), ("Paste as plain text", ["⇧", "↩"]), ("Quick paste", ["⌘", "1–9"]), ("Preview", ["Space"]),
        ("Copy", ["⌘", "C"]), ("Delete", ["⌫"]), ("Undo", ["⌘", "Z"]), ("Merge selected clips", ["⌘", "M"]),
        ("Next list", ["⇥"]), ("Previous list", ["⇧", "⇥"]), ("New pinboard", ["⇧", "⌘", "N"]), ("New text clip", ["⌘", "N"]),
        ("Filters", ["⌘", "F"]),
    ]

    var body: some View {
        SettingsGroup(title: "Everywhere", foot: "Click the shortcut and press new keys. Esc keeps the old one. It needs ⌃, ⌥ or ⌘.") {
            SettingsRow(label: "Open the drawer") { ShortcutRecorder(caps: Self.caps(label), record: record, clear: { false }) }
            SettingsRow(label: "Default shortcut") {
                Button("Reset to ⇧⌘V") { save(code: kVK_ANSI_V, mods: cmdKey | shiftKey, label: "⇧⌘V") }.quietButton(small: true)
            }
        }
        SettingsGroup(title: "In the drawer", foot: "To search, just start typing.") {
            ForEach(Self.keys, id: \.0) { k in SettingsRow(label: k.0) { KeycapRow(k.1) } }
        }
    }

    /// "⇧⌘V" → ["⇧", "⌘", "V"]: one keycap per modifier, then the key.
    static func caps(_ label: String) -> [String] {
        let mods = label.prefix { "⌃⌥⇧⌘".contains($0) }
        return mods.map(String.init) + [String(label.dropFirst(mods.count))].filter { !$0.isEmpty }
    }

    /// Takes a key with ⌃, ⌥ or ⌘ (refusing others, which beeps and keeps listening).
    private func record(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags
        guard !f.intersection([.command, .control, .option]).isEmpty else { return false }
        var mods = 0
        if f.contains(.command) { mods |= cmdKey }
        if f.contains(.shift) { mods |= shiftKey }
        if f.contains(.option) { mods |= optionKey }
        if f.contains(.control) { mods |= controlKey }
        let sym = (f.contains(.control) ? "⌃" : "") + (f.contains(.option) ? "⌥" : "") + (f.contains(.shift) ? "⇧" : "") + (f.contains(.command) ? "⌘" : "")
        save(code: Int(e.keyCode), mods: mods, label: sym + (e.charactersIgnoringModifiers ?? "?").uppercased())
        return true
    }

    /// Saved now; the hotkey itself is registered again once Settings stops being frontmost.
    private func save(code: Int, mods: Int, label: String) {
        Settings.d.set(code, forKey: "hotkeyCode")
        Settings.d.set(mods, forKey: "hotkeyMods")
        self.label = label
    }
}

// MARK: - About

private struct AboutPage: View {
    @State private var autoUpdate = Updates.automaticallyChecks
    @State private var checks = 0

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text("Cubby").nightText(.title)
                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                    .foregroundStyle(.secondary)
                Text("A local-only clipboard history for macOS.").nightText(.footnote)
            }
        }
        .padding(.horizontal, Space.s4)
        if Updates.isConfigured {
            SettingsGroup(title: "Updates") {
                SettingsRow(label: "Check automatically") {
                    NightSwitch("Check automatically", isOn: Binding(get: { autoUpdate }, set: { autoUpdate = $0; Updates.automaticallyChecks = $0 }))
                }
                SettingsRow(label: "Check for updates") {
                    Button("Check Now") { checks += 1; Updates.checkNow() }.prominentButton(small: true).glint(trigger: checks)
                }
            }
        }
        SettingsGroup(foot: "© 2026 Heet Patel · GNU GPL v3") {
            SettingsRow(label: "Source code") { Link("github.com/Patels-Labs/cubby", destination: URL(string: "https://github.com/Patels-Labs/cubby")!) }
        }
    }
}
