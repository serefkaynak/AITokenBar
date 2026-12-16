import AppKit
import QuartzCore
import SwiftUI

/// Renkli, dönen halka — Core Animation katmanlarıyla.
/// Renk geçişi bir kez kurulur ve dönüşü pencere sunucusu yapar; uygulama her karede hiçbir şey çizmez.
/// (SwiftUI ile her karede geçişi ve bulanıklığı yeniden hesaplamak, pencere açıkken ~%25 işlemci harcıyordu.)
struct RingLayerView: NSViewRepresentable {
    let fraction: Double
    let lineWidth: CGFloat
    let reversed: Bool
    let spinning: Bool

    func makeNSView(context: Context) -> RingNSView { RingNSView() }

    func updateNSView(_ view: RingNSView, context: Context) {
        view.configure(fraction: fraction, lineWidth: lineWidth, reversed: reversed, spinning: spinning)
    }

    final class RingNSView: NSView {
        private let track = CAShapeLayer()
        private let glow = CALayer(), glowGradient = CAGradientLayer(), glowMask = CAShapeLayer()
        private let main = CALayer(), mainGradient = CAGradientLayer(), mainMask = CAShapeLayer()

        private var fraction = 0.0
        private var lineWidth: CGFloat = 13
        private var reversed = false
        private var spinning = false
        /// Parlamanın halkanın dışına taşabildiği pay.
        private static let bleed: CGFloat = 18

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = false
            clipsToBounds = false

            track.fillColor = nil
            let colors = Ring.stops.map { CGColor(srgbRed: $0.r, green: $0.g, blue: $0.b, alpha: 1) }
            for gradient in [glowGradient, mainGradient] {
                gradient.type = .conic
                gradient.colors = colors
                gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
                gradient.endPoint = CGPoint(x: 0.5, y: 1)
            }
            for mask in [glowMask, mainMask] {
                mask.fillColor = nil
                mask.strokeColor = CGColor(gray: 0, alpha: 1)
                mask.lineCap = .round
            }
            // Parlama: aynı yayın gölgesi maske olur; gölge bir kez hesaplanır, altındaki renkler döner.
            glowMask.shadowColor = CGColor(gray: 0, alpha: 1)
            glowMask.shadowOpacity = 1
            glowMask.shadowRadius = 7
            glowMask.shadowOffset = .zero
            glow.opacity = 0.6

            glow.addSublayer(glowGradient); glow.mask = glowMask
            main.addSublayer(mainGradient); main.mask = mainMask
            for sub in [track, glow, main] { layer?.addSublayer(sub) }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

        func configure(fraction: Double, lineWidth: CGFloat, reversed: Bool, spinning: Bool) {
            let progress = min(max(fraction, 0), 1)
            let geometryChanged = lineWidth != self.lineWidth
            let spinChanged = spinning != self.spinning || reversed != self.reversed
            self.lineWidth = lineWidth
            self.reversed = reversed
            self.spinning = spinning
            if geometryChanged { needsLayout = true }
            if progress != self.fraction {
                self.fraction = progress
                // Yay uzunluğu yumuşakça değişir.
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.6)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                glowMask.strokeEnd = progress
                mainMask.strokeEnd = progress
                CATransaction.commit()
            }
            if spinChanged { updateSpin() }
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let b = bounds
            let big = b.insetBy(dx: -Self.bleed, dy: -Self.bleed)
            let center = CGPoint(x: big.width / 2, y: big.height / 2)
            let radius = max(0, min(b.width, b.height) / 2 - lineWidth / 2)

            // Saat 12'den başlayıp saat yönünde dönen tam çember; `strokeEnd` yayın uzunluğunu belirler.
            let path = CGMutablePath()
            let up: CGFloat = isFlipped ? -.pi / 2 : .pi / 2
            path.addArc(center: center, radius: radius, startAngle: up, endAngle: up + (isFlipped ? 2 : -2) * .pi, clockwise: !isFlipped)

            track.frame = big
            track.path = CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), transform: nil)
            track.lineWidth = lineWidth
            for container in [glow, main] { container.frame = big }
            for gradient in [glowGradient, mainGradient] { gradient.frame = glow.bounds }
            for mask in [glowMask, mainMask] {
                mask.frame = glow.bounds
                mask.path = path
                mask.lineWidth = lineWidth
                mask.strokeEnd = fraction
            }
            glowMask.shadowRadius = 7 * lineWidth / Ring.lineWidth
            CATransaction.commit()
            updateTrackColor()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateTrackColor()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Katman pencereden çıkıp girince animasyon düşer; yeniden kur.
            if window != nil { updateSpin() }
        }

        /// Ölçüm için: renk geçişinin o anki dönüş açısı (radyan); animasyon yoksa nil.
        var debugAngle: Double? {
            guard mainGradient.animation(forKey: "spin") != nil else { return nil }
            return (mainGradient.presentation()?.value(forKeyPath: "transform.rotation.z") as? NSNumber)?.doubleValue
        }

        private func updateTrackColor() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                track.strokeColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
            }
        }

        private func updateSpin() {
            for gradient in [glowGradient, mainGradient] {
                gradient.removeAnimation(forKey: "spin")
                guard spinning else { continue }
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                // Görünür yönde: dış halka saat yönünde, iç halka ters.
                spin.toValue = (reversed ? 2 : -2) * Double.pi * (isFlipped ? -1 : 1)
                spin.duration = Ring.period
                spin.repeatCount = .infinity
                spin.isRemovedOnCompletion = false
                gradient.add(spin, forKey: "spin")
            }
        }
    }
}
