import AppKit
import NightKit
import QuartzCore

// The AppKit side of NightKit's Glass & Motion tokens, for Cubby's drawer (an AppKit table, rail and panels).
// NightKit's own components are SwiftUI; the tokens themselves (Motion, Ink, Radius, Scale…) come from NightKit.

extension Motion {
    /// Reduce Motion, readable from AppKit code that isn't main-actor-isolated (NightKit's `reduced` is).
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// A layer animation driven by this spring. Reduce Motion: a short ease-out instead.
    func layer(_ keyPath: String) -> CABasicAnimation {
        if Motion.isReduced {
            let a = CABasicAnimation(keyPath: keyPath)
            a.duration = 0.15
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            return a
        }
        let a = caSpring(keyPath: keyPath)
        a.duration = a.settlingDuration
        return a
    }
}

extension Ink {
    /// Ink for glyphs and text that sit on either light or dark backgrounds: `light` in dark mode, `ink` in light.
    static var adaptive: NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? Ink.light.nsColor() : Ink.ink.nsColor() }
    }
}

/// NightKit's `TrackLens` drawn on a layer, for the AppKit rail.
enum LayerLens {
    /// The lens on a layer: a brighter, raised fill with a hairline highlight. No colour, no marker.
    static func style(_ l: CALayer, radius: CGFloat) {
        l.backgroundColor = NSColor(white: 1, alpha: 0.16).cgColor
        l.cornerRadius = radius
        l.cornerCurve = .continuous
        l.borderWidth = 0.5
        l.borderColor = NSColor(white: 1, alpha: 0.22).cgColor
    }
}

/// A Liquid Glass surface. Put subviews in `content`, which sits inside the glass.
final class GlassView: NSView {
    enum Style { case regular, clear }
    let content = NSView()
    private let effect: NSGlassEffectView

    var radius: CGFloat {
        didSet { effect.cornerRadius = radius; layer?.cornerRadius = radius }
    }

    init(frame: NSRect, radius: CGFloat, style: Style = .regular, tint: NSColor? = nil) {
        self.radius = radius
        effect = NSGlassEffectView(frame: CGRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        effect.cornerRadius = radius
        effect.style = style == .clear ? .clear : .regular
        effect.tintColor = tint ?? Ink.paper.nsColor().withAlphaComponent(0.03) // every surface leans faintly toward paper
        effect.contentView = content
        effect.autoresizingMask = [.width, .height]
        addSubview(effect)
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            wantsLayer = true
            layer!.cornerRadius = radius
            layer!.borderWidth = 1
            layer!.borderColor = NSColor.separatorColor.cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}

extension NSView {
    /// The glint: one band of light sweeps across the view when an action commits (design system §1b).
    /// Reduce Motion: a 200 ms brighten instead.
    func glint(cornerRadius: CGFloat? = nil) {
        let sheen = NSView(frame: bounds)
        sheen.wantsLayer = true
        sheen.layer!.cornerRadius = cornerRadius ?? bounds.height / 2
        sheen.layer!.cornerCurve = .continuous
        sheen.layer!.masksToBounds = true
        addSubview(sheen)
        let duration: Double
        if Motion.isReduced {
            sheen.layer!.backgroundColor = NSColor(white: 1, alpha: 0.25).cgColor
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1
            a.toValue = 0
            duration = Motion.glintReducedDuration
            a.duration = duration
            sheen.layer!.opacity = 0
            sheen.layer!.add(a, forKey: "glint")
        } else {
            let band = CAGradientLayer()
            band.frame = sheen.bounds
            band.colors = [NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: Motion.glintPeak).cgColor, NSColor(white: 1, alpha: 0).cgColor]
            band.locations = [0.35, 0.5, 0.65]
            band.startPoint = CGPoint(x: 0, y: 0.38) // ~105°: the band leans slightly
            band.endPoint = CGPoint(x: 1, y: 0.62)
            sheen.layer!.addSublayer(band)
            let a = CABasicAnimation(keyPath: "transform.translation.x")
            a.fromValue = -bounds.width * 1.3
            a.toValue = bounds.width * 1.3
            duration = Motion.glintDuration
            a.duration = duration
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.2, 1)
            band.transform = CATransform3DMakeTranslation(bounds.width * 1.3, 0, 0)
            band.add(a, forKey: "glint")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { sheen.removeFromSuperview() }
    }

    /// Springs the view in from `scale` and a small offset (hover chrome, appearing panels). Visual only: the model
    /// stays at identity, so AppKit's own layout is untouched.
    func springIn(from scale: CGFloat = 0.96, dx: CGFloat = 0, dy: CGFloat = -6, delay: Double = 0, motion: Motion = .bouncy) {
        guard let layer else { return }
        let c = CGPoint(x: bounds.midX, y: bounds.midY) // NSView layers anchor at the corner: scale about the centre
        var t = CATransform3DMakeTranslation(c.x + (Motion.isReduced ? 0 : dx), c.y + (Motion.isReduced ? 0 : dy), 0)
        t = CATransform3DScale(t, Motion.isReduced ? 1 : scale, Motion.isReduced ? 1 : scale, 1)
        t = CATransform3DTranslate(t, -c.x, -c.y, 0)
        let a = motion.layer("transform")
        a.fromValue = t
        a.toValue = CATransform3DIdentity
        a.beginTime = CACurrentMediaTime() + delay
        a.fillMode = .backwards
        layer.add(a, forKey: "springIn")
    }

    /// Shrinks the view about its centre and holds there (a leaving panel, just before it's ordered out).
    func springOut(to scale: CGFloat) {
        guard let layer, !Motion.isReduced else { return }
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        var t = CATransform3DMakeTranslation(c.x, c.y, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        t = CATransform3DTranslate(t, -c.x, -c.y, 0)
        let a = Motion.quick.layer("transform")
        a.toValue = t
        a.fillMode = .forwards
        a.isRemovedOnCompletion = false
        layer.add(a, forKey: "springOut")
    }
}
