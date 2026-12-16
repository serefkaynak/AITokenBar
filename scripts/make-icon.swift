// Uygulama ikonunu çizer: koyu zemin üzerinde parlayan, renk geçişli iki halka.
// Kullanım: swift scripts/make-icon.swift <çıktı.png>   (1024×1024)
// Tam akış için: ./scripts/make-icon.sh
import AppKit
import CoreImage

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let size = 1024

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: size, height: size)
let context = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = context
var g = context.cgContext
let space = CGColorSpaceCreateDeviceRGB()
let center = CGPoint(x: 512, y: 512)

typealias RGB = (r: CGFloat, g: CGFloat, b: CGFloat)
let cyan: RGB = (0.13, 0.86, 0.95)
let blue: RGB = (0.25, 0.50, 1.00)
let violet: RGB = (0.58, 0.36, 0.98)
let pink: RGB = (0.98, 0.30, 0.62)

/// 0…1 arasında, verilen duraklar boyunca renk.
func color(_ t: CGFloat, _ stops: [RGB], alpha: CGFloat = 1) -> CGColor {
    let x = min(max(t, 0), 1) * CGFloat(stops.count - 1)
    let i = min(Int(x), stops.count - 2)
    let f = x - CGFloat(i)
    let a = stops[i], b = stops[i + 1]
    return CGColor(colorSpace: space, components: [a.r + (b.r - a.r) * f, a.g + (b.g - a.g) * f, a.b + (b.b - a.b) * f, alpha])!
}

// macOS ikon ızgarası: 1024'lük tuvalde 824'lük yuvarlak köşeli kare.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)

// Zemin: ortası koyu çivit, kenarı neredeyse siyah.
g.saveGState()
g.addPath(tilePath)
g.clip()
let background = CGGradient(colorsSpace: space, colors: [
    CGColor(colorSpace: space, components: [0.13, 0.10, 0.30, 1])!,
    CGColor(colorSpace: space, components: [0.05, 0.04, 0.13, 1])!,
    CGColor(colorSpace: space, components: [0.02, 0.02, 0.06, 1])!,
] as CFArray, locations: [0, 0.6, 1])!
g.drawRadialGradient(background, startCenter: center, startRadius: 0, endCenter: center, endRadius: 600, options: [.drawsAfterEndLocation])

/// Saat 12'den başlayıp saat yönünde ilerleyen, renk geçişli yay.
func arc(radius: CGFloat, width: CGFloat, fraction: CGFloat, stops: [RGB], alpha: CGFloat = 1) {
    let segments = 720
    let sweep = 2 * CGFloat.pi * fraction
    g.setLineWidth(width)
    g.setLineCap(.butt)
    for i in 0..<segments {
        let t0 = CGFloat(i) / CGFloat(segments), t1 = CGFloat(i + 1) / CGFloat(segments)
        g.setStrokeColor(color(t0, stops, alpha: alpha))
        // Dikişler görünmesin diye dilimler azıcık üst üste biner.
        g.addArc(center: center, radius: radius, startAngle: .pi / 2 - sweep * t0 + 0.004,
                 endAngle: .pi / 2 - sweep * t1 - 0.004, clockwise: true)
        g.strokePath()
    }
    // Yuvarlak uçlar.
    for (t, c) in [(CGFloat(0), color(0, stops, alpha: alpha)), (CGFloat(1), color(1, stops, alpha: alpha))] {
        let a = CGFloat.pi / 2 - sweep * t
        g.setFillColor(c)
        g.fillEllipse(in: CGRect(x: center.x + cos(a) * radius - width / 2, y: center.y + sin(a) * radius - width / 2, width: width, height: width))
    }
}

func ring(radius: CGFloat, width: CGFloat, fraction: CGFloat, stops: [RGB]) {
    // Soluk iz.
    g.setStrokeColor(CGColor(colorSpace: space, components: [1, 1, 1, 0.07])!)
    g.setLineWidth(width)
    g.addArc(center: center, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
    g.strokePath()
    arc(radius: radius, width: width, fraction: fraction, stops: stops)
    // Üst kenarda ince bir ışık.
    arc(radius: radius + width * 0.22, width: width * 0.16, fraction: fraction, stops: [(1, 1, 1), (1, 1, 1)], alpha: 0.22)
}

let outer: (CGFloat, CGFloat, CGFloat, [RGB]) = (286, 60, 0.80, [cyan, blue, violet, pink])
let inner: (CGFloat, CGFloat, CGFloat, [RGB]) = (190, 60, 0.56, [pink, violet, blue, cyan])

// Hale: yayları ayrı bir katmana çizip bulanıklaştır, sonra asıl yayların altına koy.
do {
    let glowRep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let main = g
    g = NSGraphicsContext(bitmapImageRep: glowRep)!.cgContext
    for r in [outer, inner] { arc(radius: r.0, width: r.1 * 1.15, fraction: r.2, stops: r.3) }
    g.flush()
    g = main
    let ci = CIContext()
    let source = CIImage(bitmapImageRep: glowRep)!
    for (radius, alpha) in [(CGFloat(46), CGFloat(0.75)), (16, 0.55)] {
        let blurred = source.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: source.extent)
        if let image = ci.createCGImage(blurred, from: source.extent) {
            g.saveGState()
            g.setAlpha(alpha)
            g.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            g.restoreGState()
        }
    }
}

for r in [outer, inner] { ring(radius: r.0, width: r.1, fraction: r.2, stops: r.3) }

// Ortada dört köşeli parıltı.
func sparkle(at p: CGPoint, radius r: CGFloat, alpha: CGFloat) {
    let path = CGMutablePath()
    let pinch = r * 0.16
    path.move(to: CGPoint(x: p.x, y: p.y + r))
    path.addQuadCurve(to: CGPoint(x: p.x + r, y: p.y), control: CGPoint(x: p.x + pinch, y: p.y + pinch))
    path.addQuadCurve(to: CGPoint(x: p.x, y: p.y - r), control: CGPoint(x: p.x + pinch, y: p.y - pinch))
    path.addQuadCurve(to: CGPoint(x: p.x - r, y: p.y), control: CGPoint(x: p.x - pinch, y: p.y - pinch))
    path.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r), control: CGPoint(x: p.x - pinch, y: p.y + pinch))
    g.saveGState()
    g.setShadow(offset: .zero, blur: r * 0.9, color: color(0.3, [cyan, violet], alpha: 0.9))
    g.setFillColor(CGColor(colorSpace: space, components: [1, 1, 1, alpha])!)
    g.addPath(path)
    g.fillPath()
    g.restoreGState()
}
sparkle(at: center, radius: 82, alpha: 0.97)
sparkle(at: CGPoint(x: center.x + 62, y: center.y + 60), radius: 26, alpha: 0.85)

g.restoreGState()

// Kenarda ince bir çerçeve ışığı.
g.addPath(tilePath)
g.setStrokeColor(CGColor(colorSpace: space, components: [1, 1, 1, 0.10])!)
g.setLineWidth(3)
g.strokePath()

context.flushGraphics()
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("✓ \(out)")
