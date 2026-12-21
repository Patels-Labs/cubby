import AppKit
import NightKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// Preferences: one fixed-size sheet of glass (docs/design-system.md §7). A full-height sidebar (coloured icon tiles,
/// one selection that follows clicks) on the clear glass, and the page beside it on frostier glass. Pages are short
/// stacks of groups: the title above, one rounded card holding the rows, separated by space only, never lines.
final class SettingsWindow {
    static let shared = SettingsWindow()
    static let size = CGSize(width: 740, height: 560)
    private var window: NSWindow?

    /// `pane` picks the page it opens on (for `Cubby --demo-settings Privacy`).
    func show(pane: String? = nil) {
        if window == nil {
            let w = NSWindow(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.title = "Cubby Settings"
            w.isReleasedWhenClosed = false
            w.isMovableByWindowBackground = true
            w.isOpaque = false
            w.backgroundColor = .clear
            let glass = NSGlassEffectView(frame: CGRect(origin: .zero, size: Self.size))
            glass.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(0.4) // frosted enough to read over anything
            let host = NSHostingView(rootView: SettingsRoot())
            host.sizingOptions = []
            host.frame = glass.bounds
            host.autoresizingMask = [.width, .height]
            glass.contentView = host
            w.contentView = glass
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didResizeNotification] {
                NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { _ in Self.placeTrafficLights(w) }
            }
            w.center()
            window = w
        }
        if let pane, let p = Pane(rawValue: pane) { SettingsModel.shared.select(p) }
        window.map(Foreground.show)
        window.map(Self.placeTrafficLights)
    }

    /// Lowers the close/minimise/zoom buttons into the sidebar's head, where a macOS 27 sidebar window keeps them.
    private static func placeTrafficLights(_ w: NSWindow) {
        guard let close = w.standardWindowButton(.closeButton), let bar = close.superview else { return }
        for (i, k) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let b = w.standardWindowButton(k) else { continue }
            b.setFrameOrigin(CGPoint(x: 18 + CGFloat(i) * 20, y: bar.bounds.height - 22 - b.frame.height / 2))
        }
    }
}

private struct SettingsRoot: View {
    var body: some View {
        HStack(spacing: 0) {
            Sidebar().frame(width: Sidebar.width)
            Detail().background(Color(nsColor: .windowBackgroundColor).opacity(0.45))
        }
        .ignoresSafeArea()
    }
}

/// Every page is built once and kept: a switch only fades the old one out and the new one in, rising 8 pt
/// (page.switch), so a click lands at once however fast pages are flipped. No blur.
private struct Detail: View {
    @ObservedObject private var m = SettingsModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(Pane.allCases, id: \.self) { p in
                let on = p == m.pane
                ScrollView { PaneView(pane: p) }
                    .scrollIndicators(.automatic)
                    .opacity(on ? 1 : 0)
                    .offset(y: on || reduceMotion ? 0 : 8)
                    .allowsHitTesting(on)
                    .accessibilityHidden(!on)
                    .animation(on ? .easeOut(duration: 0.18) : .easeOut(duration: 0.06), value: on)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }
}

private final class SettingsModel: ObservableObject {
    static let shared = SettingsModel()
    @Published var pane = Pane.general

    func select(_ p: Pane) {
        guard p != pane else { return }
        withAnimation(Motion.isReduced ? .easeOut(duration: 0.15) : .spring(duration: Motion.follow.spec.duration, bounce: 0)) { pane = p }
    }
}

private enum Pane: String, CaseIterable {
    case general = "General", privacy = "Privacy", shortcuts = "Shortcuts", about = "About"

    /// Each page's tile colour, like System Settings.
    var tile: Color {
        switch self {
        case .general: Color(nsColor: .systemGray)
        case .privacy: Color(nsColor: .systemBlue)
        case .shortcuts: Color(nsColor: .systemPink)
        case .about: Color(nsColor: .systemIndigo)
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .privacy: "hand.raised.fill"
        case .shortcuts: "command"
        case .about: "info.circle"
        }
    }
}

/// Coloured icon tiles; one selection shape follows the chosen row (motion.follow). Rows select on mouse down.
private struct Sidebar: View {
    static let width: CGFloat = 200
    static let rowHeight: CGFloat = 32
    static let top: CGFloat = 46 // under the traffic lights
    @ObservedObject private var m = SettingsModel.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.1))
                .frame(height: Self.rowHeight)
                .offset(y: CGFloat(Pane.allCases.firstIndex(of: m.pane)!) * Self.rowHeight)
            VStack(spacing: 0) {
                ForEach(Pane.allCases, id: \.self) { p in
                    row(p)
                        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in m.select(p) })
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(m.pane == p ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { m.select(p) }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, Self.top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func row(_ p: Pane) -> some View {
        HStack(spacing: 9) {
            Image(systemName: p.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.tile.gradient))
            Text(p.rawValue).font(.system(size: 13, weight: m.pane == p ? .semibold : .regular))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7)
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
    }
}

// MARK: - Building blocks

@MainActor private var ink: Color { Ink.ink.color } // a fresh colour each read: SwiftUI caches a dynamic NSColor
private let cardFill = Color.primary.opacity(0.05)

/// A group: its title above, one card holding the rows (no dividers), and an optional footnote below.
private struct Card<Rows: View>: View {
    var title: String? = nil
    var footer: String? = nil
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 12)
            }
            VStack(spacing: 0) { rows }
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
            if let footer {
                Text(footer).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12)
            }
        }
    }
}

private struct Row<Trailing: View>: View {
    let label: String
    var detail: String? = nil
    var icon: NSImage? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            if let icon { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 12)
        .frame(minHeight: detail == nil ? 34 : 42)
    }
}

private struct SwitchRow: View {
    let label: String
    var detail: String? = nil
    @Binding var on: Bool
    var body: some View {
        Row(label: label, detail: detail) { Toggle(label, isOn: $on).toggleStyle(.switch).controlSize(.small).labelsHidden() }
    }
}

/// A value chosen from a short list: a compact menu on the right of the row.
private struct MenuRow<Value: Hashable>: View {
    let label: String
    @Binding var value: Value
    let options: [(String, Value)]
    var body: some View {
        Row(label: label) {
            Picker(label, selection: $value) { ForEach(options, id: \.1) { Text($0.0).tag($0.1) } }
                .labelsHidden().pickerStyle(.menu).fixedSize()
        }
    }
}

private struct PaneView: View {
    let pane: Pane
    @ObservedObject private var accent = AccentModel.shared // redraws the page in a newly picked accent

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // The page title sits in the title-bar row, level with the traffic lights.
            Text(pane.rawValue).font(.system(size: 15, weight: .semibold))
                .frame(height: 32, alignment: .center)
                .padding(.top, -2)
                .padding(.bottom, -6)
            switch pane {
            case .general: GeneralPane()
            case .privacy: PrivacyPane()
            case .shortcuts: ShortcutsPane()
            case .about: AboutPane()
            }
        }
        .padding(EdgeInsets(top: 10, leading: 20, bottom: 20, trailing: 20))
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(ink)
    }
}

// MARK: - General

private struct GeneralPane: View {
    @AppStorage("soundEffects") private var sound = false
    @AppStorage("directPaste") private var direct = true
    @AppStorage("alwaysPlain") private var plain = false
    @AppStorage("historyDays") private var days = 30
    @StateObject private var m = GeneralModel() // @State is a macro the Command Line Tools can't expand

    var body: some View {
        Card(title: "Appearance") {
            Row(label: "Accent colour") { AccentPicker() }
        }
        Card(title: "Startup", footer: m.loginError) {
            SwitchRow(label: "Open at login", on: Binding(get: { m.login }, set: m.setLogin))
            SwitchRow(label: "Play a sound when something is copied", on: $sound)
        }
        Card(title: "Pasting", footer: direct && !m.trusted ? "Pasting into other apps needs Accessibility permission." : nil) {
            MenuRow(label: "Paste clips", value: $direct, options: [("Into the app you were in", true), ("To the clipboard only", false)])
            if direct && !m.trusted {
                Row(label: "Accessibility") { Button("Grant…") { PasteboardWriter.askForDirectPaste() } }
            }
            SwitchRow(label: "Always paste as plain text", on: $plain)
        }
        Card(title: "History", footer: "Pinned clips are always kept.") {
            MenuRow(label: "Keep history for", value: Binding(get: { days }, set: { new in
                if new != 0 && (days == 0 || new < days) { m.pendingDays = new } else { days = new }
            }), options: Settings.historyChoices)
            Row(label: "Erase all history") { Button("Erase…", role: .destructive) { m.confirmErase = true } }
        }
        .confirmationDialog("Clips older than this will be deleted now. Pinned clips are kept.",
                            isPresented: Binding(get: { m.pendingDays != nil }, set: { if !$0 { m.pendingDays = nil } })) {
            Button("Delete Older Clips", role: .destructive) {
                if let n = m.pendingDays { days = n; Store.shared.trim(before: Date(timeIntervalSinceNow: -Double(n) * 86400)) }
                m.pendingDays = nil
            }
        }
        .confirmationDialog("Erase all history? Pinned clips are kept.", isPresented: $m.confirmErase) {
            Button("Erase History", role: .destructive) { Store.shared.eraseHistory() }
        }
    }
}

private final class GeneralModel: ObservableObject {
    @Published var login = SMAppService.mainApp.status == .enabled
    @Published var loginError: String?
    @Published var pendingDays: Int?
    @Published var confirmErase = false
    @Published var autoUpdate = Updates.automaticallyChecks
    var trusted: Bool { AXIsProcessTrusted() }

    func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription; log("login item: \(error)") }
        login = SMAppService.mainApp.status == .enabled
    }
}

/// The accent swatches. Backed by an ObservableObject rather than @AppStorage, which stopped redrawing after a change.
private final class AccentModel: ObservableObject {
    static let shared = AccentModel()
    @Published var id = Ink.current { didSet { UserDefaults.standard.set(id, forKey: Ink.key) } }
}

private struct AccentPicker: View {
    @ObservedObject private var m = AccentModel.shared

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Ink.choices, id: \.id) { c in
                Button { withAnimation(.spring(duration: Motion.hop.spec.duration, bounce: Motion.hop.spec.bounce)) { m.id = c.id } } label: {
                    Circle().fill(Color(nsColor: c.color))
                        .overlay { if m.id == c.id { Circle().fill(.white).frame(width: 6, height: 6) } }
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                        .padding(3)
                        .overlay { if m.id == c.id { Circle().strokeBorder(Color.primary.opacity(0.55), lineWidth: 1.5) } }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(c.name)
            }
        }
    }
}

// MARK: - Privacy

private struct PrivacyPane: View {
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
        Card(title: "Copies to skip") {
            SwitchRow(label: "Passwords and other confidential copies", on: $confidential)
            SwitchRow(label: "Temporary copies made by apps", on: $transient)
        }
        Card(title: "Secrets", footer: "API keys, card numbers and one-time codes are blurred until you hover them or hold ⌥.") {
            SwitchRow(label: "Blur and delete secrets", on: $detectSecrets)
            if detectSecrets {
                MenuRow(label: "Delete them after", value: $secretMinutes, options: [1, 5, 10, 30].map { ("\($0) min", $0) } + [("Never", 0)])
                SwitchRow(label: "Also clear them from the clipboard", on: $clearExpired).disabled(secretMinutes == 0)
            }
        }
        Card(title: "Links") {
            SwitchRow(label: "Remove tracking (utm_, fbclid, …)", on: $cleanLinks)
            SwitchRow(label: "Fetch titles and images", on: $previews)
        }
        Card(title: "Screen sharing", footer: "When off, the drawer is hidden from screen sharing and recordings.") {
            SwitchRow(label: "Show the drawer while sharing", on: $sharing)
        }
        Card(title: "Never save copies from") {
            ForEach(apps, id: \.self) { id in
                Row(label: AppInfo.name(id), icon: AppInfo.icon(id, size: 16)) {
                    Button { ignored = apps.filter { $0 != id }.joined(separator: "\n") } label: { Image(systemName: "minus.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove")
                }
            }
            Row(label: apps.isEmpty ? "No apps yet" : "Add another") { Button("Add App…") { addApp() } }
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

// MARK: - Shortcuts

private struct ShortcutsPane: View {
    static let keys: [(String, [String])] = [
        ("Paste", ["↩"]), ("Paste as plain text", ["⇧", "↩"]), ("Quick paste", ["⌘", "1–9"]), ("Preview", ["Space"]),
        ("Copy", ["⌘", "C"]), ("Delete", ["⌫"]), ("Undo", ["⌘", "Z"]), ("Merge selected clips", ["⌘", "M"]),
        ("Next list", ["⇥"]), ("Previous list", ["⇧", "⇥"]), ("New pinboard", ["⇧", "⌘", "N"]), ("New text clip", ["⌘", "N"]),
        ("Filters", ["⌘", "F"]),
    ]

    var body: some View {
        Card(title: "Everywhere", footer: "Click the shortcut and press new keys. Esc keeps the old one. It needs ⌃, ⌥ or ⌘.") {
            Row(label: "Open the drawer") { ShortcutField() }
            Row(label: "Default shortcut") { Button("Reset to ⇧⌘V") { RecorderModel.reset() } }
        }
        Card(title: "In the drawer", footer: "To search, just start typing.") {
            ForEach(Self.keys, id: \.0) { k in
                Row(label: k.0) { HStack(spacing: 3) { ForEach(Array(k.1.enumerated()), id: \.offset) { Keycap(text: $0.element) } } }
            }
        }
    }
}

/// Click to record; the hotkey is paused meanwhile so the current combo doesn't open the drawer. The shortcut shows as
/// bare keycaps that drop in one by one; while listening, an ink light runs around the field.
private struct ShortcutField: View {
    @StateObject private var m = RecorderModel()
    @ObservedObject private var settings = SettingsModel.shared // pages stay alive: stop listening when one is left

    var body: some View {
        Button { m.recording ? m.stop() : m.start() } label: {
            HStack(spacing: 3) {
                if m.recording {
                    Text("Press keys…").font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 10)
                        .frame(height: 24)
                        .overlay { RunningBorder() }
                } else {
                    ForEach(Array(RecorderModel.keys(m.label).enumerated()), id: \.offset) { i, k in
                        Keycap(text: k).transition(.asymmetric(
                            insertion: .offset(y: -10).combined(with: .scale(scale: 0.8)).combined(with: .opacity)
                                .animation(.spring(duration: Motion.bouncy.spec.duration, bounce: Motion.bouncy.spec.bounce).delay(Double(i) * 0.06)),
                            removal: .opacity))
                    }
                }
            }
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(GlintSweep(trigger: m.recorded, radius: 6))
        .animation(.spring(duration: Motion.quick.spec.duration, bounce: 0), value: m.recording)
        .help("Click to record a new shortcut")
        .onDisappear { m.stop() }
        .onChange(of: settings.pane) { m.stop() }
    }
}

private final class RecorderModel: ObservableObject {
    @Published var label = Settings.hotkey.label
    @Published var recording = false
    @Published var recorded = 0
    private var monitor: Any?

    /// "⇧⌘V" → ["⇧", "⌘", "V"]: one keycap per modifier, then the key.
    static func keys(_ label: String) -> [String] {
        let mods = label.prefix { "⌃⌥⇧⌘".contains($0) }
        return mods.map(String.init) + [String(label.dropFirst(mods.count))].filter { !$0.isEmpty }
    }

    func start() {
        recording = true
        Hotkeys.shared.unregisterAll() // so the current shortcut can be typed into the recorder
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.keyCode == UInt16(kVK_Escape) { self.stop(); return nil }
            let f = e.modifierFlags
            guard !f.intersection([.command, .control, .option]).isEmpty else { NSSound.beep(); return nil }
            var mods = 0
            if f.contains(.command) { mods |= cmdKey }
            if f.contains(.shift) { mods |= shiftKey }
            if f.contains(.option) { mods |= optionKey }
            if f.contains(.control) { mods |= controlKey }
            let sym = (f.contains(.control) ? "⌃" : "") + (f.contains(.option) ? "⌥" : "") + (f.contains(.shift) ? "⇧" : "") + (f.contains(.command) ? "⌘" : "")
            self.save(code: Int(e.keyCode), mods: mods, label: sym + (e.charactersIgnoringModifiers ?? "?").uppercased())
            self.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.recorded += 1 } // glint once the keys land
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { recording = false; NotificationCenter.default.post(name: Settings.hotkeyChanged, object: nil) }
    }

    static let resetNotice = Notification.Name("CubbyShortcutReset")

    static func reset() {
        Settings.d.set(kVK_ANSI_V, forKey: "hotkeyCode")
        Settings.d.set(cmdKey | shiftKey, forKey: "hotkeyMods")
        Settings.d.set("⇧⌘V", forKey: "hotkeyLabel")
        NotificationCenter.default.post(name: Settings.hotkeyChanged, object: nil)
        NotificationCenter.default.post(name: resetNotice, object: nil)
    }

    init() {
        NotificationCenter.default.addObserver(forName: Self.resetNotice, object: nil, queue: .main) { [weak self] _ in
            self?.label = Settings.hotkey.label
        }
    }

    private func save(code: Int, mods: Int, label: String) {
        Settings.d.set(code, forKey: "hotkeyCode")
        Settings.d.set(mods, forKey: "hotkeyMods")
        Settings.d.set(label, forKey: "hotkeyLabel")
        self.label = label
    }
}

private struct Keycap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .frame(minWidth: 22, minHeight: 22)
            .padding(.horizontal, text.count > 1 ? 5 : 0)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.09)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

/// An ink light running around the field while it listens (the only allowed loop). Reduce Motion: a still ink border.
private struct RunningBorder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let shape = Capsule()
        if reduceMotion {
            shape.strokeBorder(ink, lineWidth: 1.5)
        } else {
            TimelineView(.animation) { t in
                let turn = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
                shape.strokeBorder(AngularGradient(stops: [.init(color: ink.opacity(0), location: 0.6), .init(color: ink, location: 0.85),
                                                           .init(color: ink.opacity(0), location: 1)],
                                                   center: .center, angle: .degrees(turn * 360)), lineWidth: 1.5)
            }
        }
    }
}

/// The glint: a band of light sweeps across when `trigger` changes. Reduce Motion: a 200 ms brighten.
private struct GlintSweep: ViewModifier {
    let trigger: Int
    let radius: CGFloat
    @StateObject private var g = GlintState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geo in
                    if reduceMotion {
                        Color.white.opacity(g.on ? 0.25 : 0)
                    } else {
                        LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .white.opacity(0.55), location: 0.5),
                                               .init(color: .clear, location: 0.65)],
                                       startPoint: UnitPoint(x: 0, y: 0.38), endPoint: UnitPoint(x: 1, y: 0.62))
                            .offset(x: g.x * geo.size.width * 1.3)
                            .opacity(g.on ? 1 : 0)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .allowsHitTesting(false)
            }
            .onChange(of: trigger) {
                g.x = -1
                g.on = true
                DispatchQueue.main.async {
                    if reduceMotion { withAnimation(.easeOut(duration: 0.2)) { g.on = false }; return }
                    withAnimation(.timingCurve(0.2, 0.7, 0.2, 1, duration: 0.6)) { g.x = 1 }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { g.on = false }
                }
            }
    }
}

private final class GlintState: ObservableObject {
    @Published var x: CGFloat = -1
    @Published var on = false
}

// MARK: - About

private struct AboutPane: View {
    @StateObject private var m = GeneralModel()
    @StateObject private var checks = CheckCount()

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text("Cubby").font(.system(size: 20, weight: .semibold))
                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                    .foregroundStyle(.secondary)
                Text("A local-only clipboard history for macOS.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        if Updates.isConfigured {
            Card(title: "Updates") {
                SwitchRow(label: "Check automatically", on: Binding(get: { m.autoUpdate }, set: { m.autoUpdate = $0; Updates.automaticallyChecks = $0 }))
                Row(label: "Check for updates") {
                    Button("Check Now") { checks.n += 1; Updates.checkNow() }
                        .buttonStyle(.glassProminent)
                        .modifier(GlintSweep(trigger: checks.n, radius: 12))
                }
            }
        }
        Card(footer: "© 2026 Heet Patel · GNU GPL v3") {
            Row(label: "Source code") { Link("github.com/Patels-Labs/cubby", destination: URL(string: "https://github.com/Patels-Labs/cubby")!) }
        }
    }
}

private final class CheckCount: ObservableObject { @Published var n = 0 }
