import AppKit
import NightKit
import SwiftUI

/// Glass capsule at the top of the drawer ("Copied", "Pinned to Links", "Deleted · Undo"). Its own window, so it also
/// shows after the drawer closes. The capsule is SwiftUI (`ToastRoot`); it springs in and leaves on motion.quick.
@MainActor final class Toast {
    static let shared = Toast()

    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let model = ToastModel()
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
        let host = FirstMouseHost(rootView: ToastRoot(model: model) { [weak self] in self?.tapped() })
        host.sizingOptions = []
        panel.contentView = host
    }

    /// `rect` is the drawer's frame on screen; the capsule hangs just inside its top edge.
    func show(_ text: String, action: (String, () -> Void)? = nil, in rect: NSRect) {
        let size = NSHostingView(rootView: ToastPill(text: text, action: action?.0)).fittingSize
        let room: CGFloat = 12 // for the spring's overshoot
        let frame = NSRect(x: rect.midX - size.width / 2 - room, y: rect.maxY - size.height - 16 - room,
                           width: size.width + 2 * room, height: size.height + 2 * room)
        self.action = action?.1
        panel.ignoresMouseEvents = action == nil
        if model.shown && panel.isVisible { // already up: swap the words in place
            panel.setFrame(frame, display: true)
            model.text = text
            model.action = action?.0
        } else {
            model.shown = false
            model.text = text
            model.action = action?.0
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()
            DispatchQueue.main.async { self.model.shown = true }
        }

        generation += 1
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + (action == nil ? 1.2 : 3.5)) { [weak self] in
            guard let self, self.generation == g else { return }
            self.model.shown = false
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.quick.spec.duration) {
                if self.generation == g { self.panel.orderOut(nil) }
            }
        }
    }

    /// Hides first, then acts, so an action that shows a toast of its own ("Undone") isn't hidden with this one.
    private func tapped() {
        let run = action
        action = nil
        generation += 1
        model.shown = false
        panel.orderOut(nil)
        run?()
    }
}
