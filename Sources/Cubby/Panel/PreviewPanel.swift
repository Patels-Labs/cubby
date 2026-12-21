import AppKit
import NightKit
import Quartz
import WebKit

/// Space-bar preview: a glass panel 12 pt left of the drawer, level with the selected card. The clip itself sits on a
/// solid well (glass is for chrome, never content); the title and footer are on the glass.
/// Never takes key, so the drawer keeps the keyboard and ↑↓ keep moving the selection (the preview follows).
final class PreviewPanel {
    static let gap: CGFloat = 12, radius: CGFloat = 18

    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let glass = GlassView(frame: .zero, radius: PreviewPanel.radius)
    private let well = WellView()
    private var bg: NSView { glass.content }
    private let titleLabel = NSTextField(labelWithString: "")
    private let footerLabel = NSTextField(labelWithString: "")
    private let footerButton = FirstMouseButton(title: "", target: nil, action: nil)
    private var body: NSView?
    private let reveal = FirstMouseButton(title: "Reveal Secret", target: nil, action: nil)
    private var footerAction: (() -> Void)?
    private(set) var clipID: Int64?
    var store = Store.shared

    var isVisible: Bool { panel.isVisible && clipID != nil } // not while it fades out

    init() {
        panel.level = .mainMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the glass has its own edge and depth
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        footerLabel.font = .systemFont(ofSize: 11)
        footerLabel.textColor = .secondaryLabelColor
        footerLabel.lineBreakMode = .byTruncatingMiddle
        footerButton.bezelStyle = .glass
        footerButton.controlSize = .small
        footerButton.target = self
        footerButton.action = #selector(footerTapped)
        reveal.bezelStyle = .glass
        reveal.image = NSImage(systemSymbolName: "eye", accessibilityDescription: nil)
        reveal.imagePosition = .imageLeading
        reveal.target = self
        reveal.action = #selector(revealTapped)
        for v in [well, titleLabel, footerLabel, footerButton] { bg.addSubview(v) }
        let root = NSView()
        root.wantsLayer = true
        glass.wantsLayer = true
        root.addSubview(glass)
        panel.contentView = root
    }

    private var hiding = 0

    /// Leaves on motion.quick: a slight shrink and a fade.
    func hide() {
        guard panel.isVisible, clipID != nil else { return }
        clipID = nil
        hiding += 1
        let h = hiding
        glass.springOut(to: 0.97)
        NSAnimationContext.runAnimationGroup({ $0.duration = Motion.quick.spec.duration; panel.animator().alphaValue = 0 }) { [weak self] in
            guard let self, self.hiding == h else { return } // shown again meanwhile
            self.panel.orderOut(nil)
            self.body?.removeFromSuperview()
            self.body = nil // stops web views / Quick Look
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
            glass.layer?.removeAllAnimations()
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            glass.springIn(from: 0.94, dx: 14, dy: 0, motion: .bouncy)
            let fade = Motion.quick.layer("opacity")
            fade.fromValue = 0
            glass.layer?.add(fade, forKey: "fadeIn")
        }
    }

    private var contentSize = CGSize(width: 480, height: 300)

    private func build(_ c: Clip) {
        body?.removeFromSuperview()
        let payload = store.payload(c.id)
        titleLabel.stringValue = c.title ?? "\(c.kind.label) from \(c.appName)"
        footerAction = nil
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
        reveal.removeFromSuperview()
        if c.sensitive { // blurred until asked
            v.wantsLayer = true
            v.layerUsesCoreImageFilters = true
            v.layer?.filters = [CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 9])!]
        }
        footerLabel.stringValue = footer
        footerButton.title = button?.0 ?? ""
        footerButton.isHidden = button == nil
        footerAction = button?.1
        well.addSubview(v)
        body = v
        if c.sensitive { bg.addSubview(reveal) }
    }

    private static let room: CGFloat = 16 // transparent margin so the appearing spring's overshoot isn't clipped

    private func place(card: NSRect, drawer: NSRect) {
        let header: CGFloat = 38, footer: CGFloat = 40, pad: CGFloat = 10, m = Self.room
        let w = contentSize.width + 2 * pad, h = contentSize.height + header + footer
        let screen = NSScreen.screens.first { $0.frame.intersects(drawer) }?.visibleFrame ?? drawer
        var g = NSRect(x: drawer.minX - w - Self.gap, y: card.midY - h / 2, width: w, height: h)
        g.origin.y = min(max(g.minY, screen.minY + 10), screen.maxY - h - 10)
        g.origin.x = max(g.minX, screen.minX + 10)
        panel.setFrame(g.insetBy(dx: -m, dy: -m), display: false)
        glass.frame = NSRect(x: m, y: m, width: w, height: h)
        titleLabel.frame = NSRect(x: pad + 6, y: h - header + 10, width: w - 2 * pad - 12, height: 18)
        // A content well concentric with the glass: radius 18 − 10 inset = 8.
        well.frame = NSRect(x: pad, y: footer, width: contentSize.width, height: contentSize.height)
        body?.frame = well.bounds
        let rs = reveal.fittingSize
        reveal.frame = NSRect(x: pad + (contentSize.width - rs.width) / 2, y: footer + (contentSize.height - rs.height) / 2,
                              width: rs.width, height: rs.height)
        let bw = footerButton.isHidden ? 0 : footerButton.fittingSize.width
        footerButton.frame = NSRect(x: w - pad - bw, y: 8, width: bw, height: 24)
        footerLabel.frame = NSRect(x: pad + 6, y: 12, width: w - 2 * pad - bw - 16, height: 16)
    }

    @objc private func footerTapped() { footerAction?() }

    @objc private func revealTapped() {
        body?.layer?.filters = nil
        reveal.removeFromSuperview()
    }
}

/// Our windows never make the app active, so buttons in them must work on the first click.
final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The solid surface a previewed clip sits on, concentric with the glass around it.
final class WellView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = PreviewPanel.radius - 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.textBackgroundColor.cgColor }
}
