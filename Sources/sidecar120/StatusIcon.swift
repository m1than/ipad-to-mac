import AppKit

/// Значок в меню-баре: иконка приложения в цвете, без прозрачных полей вокруг неё.
enum StatusIcon {
    static func image(from icon: NSImage, active: Bool) -> NSImage {
        let result = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            // В сетке macOS сама иконка занимает 824 из 1024 точек.
            let margin = icon.size.width * 100 / 1024
            let source = NSRect(origin: .zero, size: icon.size).insetBy(dx: margin, dy: margin)
            icon.draw(in: rect, from: source, operation: .sourceOver, fraction: active ? 1 : 0.45)
            return true
        }
        result.isTemplate = false
        return result
    }
}
