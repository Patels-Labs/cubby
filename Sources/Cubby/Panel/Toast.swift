import AppKit
import NightKit

/// Glass capsule at the top of the drawer ("Copied", "Pinned to Links", "Deleted · Undo"). Its own window, so it also
/// shows after the drawer closes. It springs in (scale.appear, motion.bouncy) and leaves on motion.quick.
final class Toast {
    static let shared = Toast()

    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let glass = GlassView(frame: .zero, radius: 17)
    private let label = NSTextField(labelWithString: "")
    private let button = FirstMouseButton(title: "", target: nil, action: nil)
    private var action: (() -> Void)?
    private var generation = 0

    private init() {
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the glass has its own edge and depth
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false

        label.font = .systemFont(ofSize: 13, weight: .semibold)
        button.isBordered = false
        button.font = .systemFont(ofSize: 13, weight: .semibold)
        button.target = self
        button.action = #selector(tapped)
        let stack = NSStackView(views: [label, button])
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.content.topAnchor), stack.bottomAnchor.constraint(equalTo: glass.content.bottomAnchor),
        ])
        let root = NSView()
        root.wantsLayer = true
        glass.wantsLayer = true
        root.addSubview(glass)
        panel.contentView = root
    }

    /// `rect` is the drawer's frame on screen; the capsule hangs just inside its top edge.
    func show(_ text: String, action: (String, () -> Void)? = nil, in rect: NSRect) {
        label.stringValue = text
        button.title = action?.0 ?? ""
        button.contentTintColor = Ink.adaptive
        button.isHidden = action == nil
        self.action = action?.1
        panel.ignoresMouseEvents = action == nil
        let w = ceil(glass.content.fittingSize.width), h: CGFloat = 34, room: CGFloat = 12 // room for the spring's overshoot
        panel.setFrame(NSRect(x: rect.midX - w / 2 - room, y: rect.maxY - h - 16 - room, width: w + 2 * room, height: h + 2 * room), display: false)
        glass.frame = NSRect(x: room, y: room, width: w, height: h)
        glass.layer?.removeAllAnimations()
        let wasVisible = panel.isVisible && panel.alphaValue > 0.5
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        if !wasVisible {
            glass.springIn(from: 0.94, dy: 8, motion: .bouncy)
            let fade = Motion.quick.layer("opacity")
            fade.fromValue = 0
            glass.layer?.add(fade, forKey: "fadeIn")
        }

        generation += 1
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + (action == nil ? 1.2 : 3.5)) { [weak self] in
            guard let self, self.generation == g else { return }
            self.glass.springOut(to: 0.97)
            NSAnimationContext.runAnimationGroup({ $0.duration = Motion.quick.spec.duration; self.panel.animator().alphaValue = 0 }) {
                if self.generation == g { self.panel.orderOut(nil) }
            }
        }
    }

    @objc private func tapped() {
        action?()
        action = nil
        generation += 1
        panel.orderOut(nil)
    }
}
