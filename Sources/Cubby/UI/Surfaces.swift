import AppKit
import NightKit
import SwiftUI

// The SwiftUI surfaces around the drawer: the toast, the preview's chrome and the New Text Clip window, built from
// NightKit's glass, buttons and type. Their windows are AppKit (non-activating panels and a plain window).

/// Cubby's panels never make the app active, so what's in them must answer the first click.
final class FirstMouseHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Shows an AppKit view (text, an image, a web page, Quick Look) inside SwiftUI, swapping it when it changes.
private struct AppKitBox: NSViewRepresentable {
    let view: NSView?
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ box: NSView, context: Context) {
        guard box.subviews.first !== view else { return }
        box.subviews.forEach { $0.removeFromSuperview() }
        guard let view else { return }
        view.frame = box.bounds
        view.autoresizingMask = [.width, .height]
        box.addSubview(view)
    }
}

// MARK: - Toast

@MainActor @Observable final class ToastModel {
    var text = ""
    var action: String?
    var shown = false
}

/// The capsule itself, also used on its own to measure the panel.
struct ToastPill: View {
    let text: String
    let action: String?
    var tap: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            Text(text).font(.system(size: 13, weight: .semibold))
            if let action {
                Button(action, action: tap).buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink.color)
            }
        }
        .padding(.horizontal, Space.s16)
        .frame(height: 34)
        .glassSurface(radius: 17)
    }
}

/// Springs in (scale.appear, motion.bouncy) and leaves on motion.quick.
struct ToastRoot: View {
    let model: ToastModel
    let tap: () -> Void

    var body: some View {
        ZStack {
            if model.shown {
                ToastPill(text: model.text, action: model.action, tap: tap)
                    .transition(.scale(scale: Scale.appear).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(model.shown ? Motion.bouncy.animation : Motion.quick.animation, value: model.shown)
    }
}

// MARK: - Preview

@MainActor @Observable final class PreviewModel {
    var title = ""
    var footer = ""
    var button: (title: String, run: () -> Void)?
    var body: NSView?
    var size = CGSize(width: 480, height: 300)
    var secret = false
    var reveal: () -> Void = {}
}

/// The preview's glass: a title, the clip on a solid well (glass is for chrome, never content), and a footer.
struct PreviewChrome: View {
    static let header: CGFloat = 38, footer: CGFloat = 40, pad: CGFloat = 10
    let model: PreviewModel

    var body: some View {
        let well = RoundedRectangle(cornerRadius: Radius.lg - Self.pad, style: .continuous) // concentric with the glass
        VStack(alignment: .leading, spacing: 0) {
            Text(model.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                .padding(.horizontal, 6).frame(height: Self.header)
            ZStack {
                AppKitBox(view: model.body)
                if model.secret {
                    Button { model.reveal() } label: { Label("Reveal Secret", systemImage: "eye") }.quietButton()
                }
            }
            .frame(width: model.size.width, height: model.size.height)
            .background(Color(nsColor: .textBackgroundColor), in: well)
            .clipShape(well)
            HStack(spacing: Space.s8) {
                Text(model.footer).nightText(.footnote).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if let b = model.button { Button(b.title, action: b.run).quietButton(small: true) }
            }
            .padding(.horizontal, 6)
            .frame(height: Self.footer)
        }
        .padding(.horizontal, Self.pad)
        .glassSurface(radius: Radius.lg)
    }
}

// MARK: - New Text Clip

@MainActor @Observable final class NewTextModel {
    var text = ""
}

/// A plain text editor on a solid well, and Add to History (⌘↩) as the one prominent button.
struct NewTextView: View {
    let model: NewTextModel
    let add: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        VStack(spacing: Space.s12) {
            TextEditor(text: $model.text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(Space.s8)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .focused($focused)
            HStack(spacing: Space.s12) {
                Spacer()
                Text("⌘↩ to add").nightText(.footnote)
                Button("Add to History", action: add).prominentButton().keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(Space.s16)
        .onAppear { focused = true }
    }
}
