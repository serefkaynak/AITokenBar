import AppKit
import Testing
@testable import AITokenBar

/// Animasyonların kare kare dökümü: her klip için menü çubuğu etiketinin büyütülmüş kareleri tek bir PNG'ye dizilir.
/// Yalnızca `ANIMATION_SHEETS=<klasör>` verilince çalışır; tasarım sırasında gözle bakmak içindir.
/// `ANIMATION_SHEETS_STEP` kareler arasındaki süreyi (saniye, varsayılan 0,2), `ANIMATION_SHEETS_REPEATS` tekrar
/// sayısını verir.
@MainActor @Test func animationSheets() throws {
    let env = ProcessInfo.processInfo.environment
    guard let out = env["ANIMATION_SHEETS"] else { return }
    let step = env["ANIMATION_SHEETS_STEP"].flatMap(Double.init) ?? 0.2
    let repeats = env["ANIMATION_SHEETS_REPEATS"].flatMap(Int.init) ?? IconClip.defaultRepeats
    let folder = URL(fileURLWithPath: out)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    let first = IconClip.Move(slot: 0, from: 0.13, to: 0.14), week = IconClip.Move(slot: 1, from: 0.70, to: 0.71)
    let clips: [(String, IconFrame, IconClip)] = [
        ("sweep", IconFrame(first: 0.14, second: 0.70), .sweep([first], colors: true, repeats: repeats, bold: true)),
        ("sweep-both", IconFrame(first: 0.14, second: 0.71), .sweep([first, week], colors: true, repeats: repeats, bold: true)),
        ("sweep-big", IconFrame(first: 0.47, second: 0.70), .sweep([.init(slot: 0, from: 0.08, to: 0.47)], colors: true, repeats: repeats, bold: true)),
        ("warn", IconFrame(first: 0.82, second: 0.70), .threshold(.init(slot: 0, from: 0.78, to: 0.82), level: 80, colors: true, repeats: repeats, bold: true)),
        ("critical", IconFrame(first: 0.96, second: 0.70), .threshold(.init(slot: 0, from: 0.93, to: 0.96), level: 95, colors: true, repeats: repeats, bold: true)),
        ("full", IconFrame(first: 1.0, second: 0.70), .threshold(.init(slot: 0, from: 0.97, to: 1.0), level: 100, colors: true, repeats: repeats, bold: true)),
        ("reset", IconFrame(first: 0.02, second: 0.70), .reset(.init(slot: 0, from: 0.86, to: 0.02), colors: true, repeats: repeats, bold: true)),
        ("shake", IconFrame(first: 0.42, second: 0.70), .shake(demoBadge: .red, repeats: repeats, bold: true)),
        ("done", IconFrame(first: 0.42, second: 0.70), .done(repeats: repeats, bold: true)),
        ("flip", IconFrame(first: 0.42, second: 0.70), .flip(repeats: repeats, bold: true)),
    ]
    let zoom: CGFloat = 3, perRow = 10
    for dark in [true, false] {
        for (name, base, clip) in clips {
            var rest = base
            rest.look = IconLook.rest(first: base.first, second: base.second, colors: true, badge: nil)
            let count = Int((clip.duration / step).rounded(.up)) + 1
            var frames: [NSImage] = []
            for i in 0..<count {
                var f = rest
                clip.apply(min(Double(i) * step, clip.duration), &f)
                frames.append(RingImage.label(outer: f.first, inner: f.second, style: .color(phase: f.phase, dark: dark), look: f.look))
            }
            let cell = NSSize(width: (frames.map(\.size.width).max() ?? 80) + 6, height: RingImage.barHeight + 6)
            let rows = (frames.count + perRow - 1) / perRow
            let size = NSSize(width: cell.width * CGFloat(perRow) * zoom, height: cell.height * CGFloat(rows) * zoom)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.90, alpha: 1)).setFill()
            NSRect(origin: .zero, size: size).fill()
            for (i, frame) in frames.enumerated() {
                let column = CGFloat(i % perRow), row = CGFloat(rows - 1 - i / perRow)
                frame.draw(in: NSRect(x: (column * cell.width + 3) * zoom, y: (row * cell.height + 3) * zoom,
                                      width: frame.size.width * zoom, height: frame.size.height * zoom))
            }
            NSGraphicsContext.restoreGraphicsState()
            let file = folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
            try rep.representation(using: .png, properties: [:])?.write(to: file)
        }
    }
}
