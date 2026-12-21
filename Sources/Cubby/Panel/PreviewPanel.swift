import AppKit
import NightKit
import Quartz
import WebKit

/// Space-bar preview: a glass panel 12 pt left of the drawer, level with the selected card. Its chrome is SwiftUI
/// (`PreviewChrome`); the clip itself is an AppKit view (text, image, web page, Quick Look) on a solid well.
/// Never takes key, so the drawer keeps the keyboard and ↑↓ keep moving the selection (the preview follows).
@MainActor final class PreviewPanel {
    static let gap: CGFloat = 12

    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let model = PreviewModel()
    private let host: FirstMouseHost<PreviewChrome>
    private var body: NSView? { model.body }
    private(set) var clipID: Int64?
    var store = Store.shared

    var isVisible: Bool { panel.isVisible && clipID != nil } // not while it fades out

    init() {
        host = FirstMouseHost(rootView: PreviewChrome(model: model))
        host.sizingOptions = []
        host.wantsLayer = true
        panel.level = .mainMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the glass has its own edge and depth
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        let root = NSView()
        root.wantsLayer = true
        root.addSubview(host)
        panel.contentView = root
    }

    private var hiding = 0

    /// Leaves on motion.quick: a slight shrink and a fade.
    func hide() {
        guard panel.isVisible, clipID != nil else { return }
        clipID = nil
        hiding += 1
        let h = hiding
        host.springOut(to: Scale.press)
        NSAnimationContext.runAnimationGroup({ $0.duration = Motion.quick.spec.duration; panel.animator().alphaValue = 0 }) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hiding == h else { return } // shown again meanwhile
                self.panel.orderOut(nil)
                self.model.body?.removeFromSuperview() // now, not on SwiftUI's next update: stops web views / Quick Look
                self.model.body = nil
            }
        }
    }

    /// `card` and `drawer` are screen rects.
    func show(_ clip: Clip, card: NSRect, drawer: NSRect, sharing: NSWindow.SharingType) {
        panel.sharingType = sharing
        let appearing = clipID == nil || !panel.isVisible
        hiding += 1
        if clipID != clip.id { build(clip) }
        clipID = clip.id
        place(card: card, drawer: drawer)
        if appearing {
            // Springs out of the drawer's side (scale.appear, motion.bouncy).
            host.layer?.removeAllAnimations()
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            host.springIn(from: Scale.appear, dx: 14, dy: 0, motion: .bouncy)
            let fade = Motion.quick.layer("opacity")
            fade.fromValue = 0
            host.layer?.add(fade, forKey: "fadeIn")
        }
    }

    private var contentSize = CGSize(width: 480, height: 300)

    private func build(_ c: Clip) {
        let payload = store.payload(c.id)
        var footer = c.metric
        var button: (String, () -> Void)?
        let v: NSView
        switch c.kind {
        case .text:
            let s = payload.flatMap(Classifier.string) ?? c.text ?? ""
            let tv = NSTextView()
            tv.string = s
            tv.isEditable = false
            tv.font = .systemFont(ofSize: 13)
            tv.textContainerInset = NSSize(width: 6, height: 6)
            tv.drawsBackground = false
            let sv = NSScrollView()
            sv.documentView = tv
            sv.hasVerticalScroller = true
            sv.drawsBackground = false
            tv.autoresizingMask = .width
            let w: CGFloat = 480
            let h = (s as NSString).boundingRect(with: CGSize(width: w - 24, height: .greatestFiniteMagnitude),
                                                 options: [.usesLineFragmentOrigin], attributes: [.font: NSFont.systemFont(ofSize: 13)]).height
            contentSize = CGSize(width: w, height: min(max(ceil(h) + 20, 60), 560))
            let p = c.preview
            func n(_ v: Int, _ unit: String) -> String { "\(v.formatted()) \(unit)\(v == 1 ? "" : "s")" }
            footer = [n(p.textLength ?? s.count, "character"), n(p.words ?? 0, "word"), n(p.lines ?? 0, "line")].joined(separator: " · ")
            v = sv
        case .image:
            let img = payload.flatMap(Classifier.imageData).flatMap(NSImage.init(data:))
                ?? c.paths.first.flatMap(NSImage.init(contentsOfFile:)) ?? c.image
            let iv = NSImageView(image: img ?? NSImage())
            iv.imageScaling = .scaleProportionallyUpOrDown
            let px = c.pixelSize ?? img?.size ?? CGSize(width: 400, height: 300)
            let scale = min(1, 560 / max(px.width, 1), 600 / max(px.height, 1))
            contentSize = CGSize(width: max(240, px.width * scale), height: max(160, px.height * scale))
            v = iv
        case .link:
            let web = WKWebView()
            if let s = c.text, let url = URL(string: s) {
                web.load(URLRequest(url: url))
                button = ("Open in Browser", { NSWorkspace.shared.open(url) })
            }
            footer = c.text ?? ""
            contentSize = CGSize(width: 640, height: 460)
            v = web
        case .file:
            let path = c.paths.first ?? ""
            if FileManager.default.fileExists(atPath: path), let ql = QLPreviewView(frame: .zero, style: .compact) {
                ql.previewItem = URL(fileURLWithPath: path) as NSURL
                v = ql
            } else {
                let iv = NSImageView(image: c.image ?? NSImage())
                iv.imageScaling = .scaleProportionallyUpOrDown
                v = iv
                footer = "Missing: " + path
            }
            if c.paths.count == 1 { footer = path }
            button = ("Reveal in Finder", { NSWorkspace.shared.activateFileViewerSelecting(c.paths.map { URL(fileURLWithPath: $0) }) })
            contentSize = CGSize(width: 520, height: 440)
        case .color:
            let sw = NSView()
            sw.wantsLayer = true
            sw.layer?.backgroundColor = c.color?.cgColor
            sw.layer?.cornerRadius = 10
            if let rgb = c.color?.usingColorSpace(.sRGB) {
                footer = "\(c.text ?? "") · rgb(\(Int(rgb.redComponent * 255)), \(Int(rgb.greenComponent * 255)), \(Int(rgb.blueComponent * 255)))"
            }
            contentSize = CGSize(width: 280, height: 200)
            v = sw
        case .unknown:
            let l = NSTextField(wrappingLabelWithString: "Stored types:\n" + (c.preview.types ?? []).joined(separator: "\n"))
            l.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            contentSize = CGSize(width: 380, height: 200)
            v = l
        }
        if c.sensitive { // blurred until asked
            v.wantsLayer = true
            v.layerUsesCoreImageFilters = true
            v.layer?.filters = [CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 9])!]
        }
        model.title = c.title ?? "\(c.kind.label) from \(c.appName)"
        model.footer = footer
        model.button = button.map { (title: $0.0, run: $0.1) }
        model.size = contentSize
        model.secret = c.sensitive
        model.reveal = { [weak self, weak v] in v?.layer?.filters = nil; self?.model.secret = false }
        model.body = v
    }

    private static let room: CGFloat = 16 // transparent margin so the appearing spring's overshoot isn't clipped

    private func place(card: NSRect, drawer: NSRect) {
        let m = Self.room, w = contentSize.width + 2 * PreviewChrome.pad
        let h = contentSize.height + PreviewChrome.header + PreviewChrome.footer
        let screen = NSScreen.screens.first { $0.frame.intersects(drawer) }?.visibleFrame ?? drawer
        var g = NSRect(x: drawer.minX - w - Self.gap, y: card.midY - h / 2, width: w, height: h)
        g.origin.y = min(max(g.minY, screen.minY + 10), screen.maxY - h - 10)
        g.origin.x = max(g.minX, screen.minX + 10)
        panel.setFrame(g.insetBy(dx: -m, dy: -m), display: false)
        host.frame = NSRect(x: m, y: m, width: w, height: h)
    }
}

/// Our windows never make the app active, so buttons in them must work on the first click.
final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
