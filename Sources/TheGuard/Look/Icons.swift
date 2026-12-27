import AppKit

/// Small copies, kept. The originals run to a megapixel each, and were most of what an open menu held in memory.
@MainActor private var icons: [String: NSImage] = [:]
@MainActor func forgetIcons() { icons = [:] }
@MainActor func appIcon(_ path: String?) -> NSImage? {
    guard let path else { return nil }; if let i = icons[path] { return i }
    let big = NSWorkspace.shared.icon(forFile: path), n = 104
    guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return big }
    r.size = NSSize(width: 52, height: 52)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); big.draw(in: NSRect(x: 0, y: 0, width: 52, height: 52)); NSGraphicsContext.restoreGraphicsState()
    let i = NSImage(size: r.size); i.addRepresentation(r); if icons.count > 80 { icons = [:] }; icons[path] = i; return i
}
