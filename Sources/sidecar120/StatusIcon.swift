import AppKit

/// Знак приложения для меню-бара: планшет и синусоида. Тот же контур, что в Support/AppIcon.svg.
enum StatusIcon {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: true) { rect in
            let scale = NSAffineTransform()
            scale.scale(by: rect.width / 24)
            scale.concat()
            let path = NSBezierPath(roundedRect: NSRect(x: 2, y: 4, width: 20, height: 16), xRadius: 3, yRadius: 3)
            path.move(to: NSPoint(x: 6, y: 12))
            path.curve(to: NSPoint(x: 12, y: 12), controlPoint1: NSPoint(x: 7.5, y: 7.5), controlPoint2: NSPoint(x: 10.5, y: 7.5))
            path.curve(to: NSPoint(x: 18, y: 12), controlPoint1: NSPoint(x: 13.5, y: 16.5), controlPoint2: NSPoint(x: 16.5, y: 16.5))
            path.lineWidth = 1.75
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true  // цвет под светлую и тёмную полосу подбирает macOS
        return image
    }()
}
