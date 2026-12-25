import CoreGraphics
import Foundation

/// Профили разрешения: логические размеры, каждый рисуется в HiDPI 2x. Настройки общие у приложения и терминала.
enum Profiles {
    static let changed = Notification.Name("local.sidecar120.settings-changed")
    static let defaults = Bundle.main.bundleIdentifier == Agent.label
        ? UserDefaults.standard : UserDefaults(suiteName: Agent.label)!

    /// nil — «Авто»: как выбрано для самого Sidecar.
    static var selected: CGSize? {
        get { defaults.string(forKey: "resolution").flatMap(parse) }
        set { defaults.set(newValue.map(text), forKey: "resolution") }
    }
    static var custom: [CGSize] {
        get { (defaults.stringArray(forKey: "customResolutions") ?? []).compactMap(parse) }
        set { defaults.set(newValue.map(text), forKey: "customResolutions") }
    }
    /// Размеры последнего подключённого iPad: список виден и без него.
    static var standard: [CGSize] {
        get { (defaults.stringArray(forKey: "standardResolutions") ?? []).compactMap(parse) }
        set { if newValue != standard { defaults.set(newValue.map(text), forKey: "standardResolutions") } }
    }
    static var all: [CGSize] {
        var result = standard
        for s in custom + [selected].compactMap({ $0 }) where !result.contains(s) { result.append(s) }
        return result.sorted { ($0.width, $0.height) > ($1.width, $1.height) }
    }

    static func select(_ size: CGSize?) {
        if let size, !all.contains(size) { custom.append(size) }
        selected = size
        notify()
    }

    static func removeCustom() {
        let removed = custom
        custom = []
        if let selected, removed.contains(selected) { select(nil) } else { notify() }
    }

    /// Сообщает приложению, что настройки изменились (в том числе из терминала).
    static func notify() {
        defaults.synchronize()
        DistributedNotificationCenter.default().postNotificationName(changed, object: nil, deliverImmediately: true)
    }

    /// Масштабы самого iPad и три покрупнее, которых у Sidecar нет.
    static func standard(for sidecar: CGDirectDisplayID) -> [CGSize] {
        guard let current = CGDisplayCopyDisplayMode(sidecar) else { return [] }
        var sizes = [CGSize(width: current.width, height: current.height)]
        for m in Displays.modes(sidecar) where m.pixelWidth == m.width * 2 && m.width >= 1000 {
            sizes.append(CGSize(width: m.width, height: m.height))
        }
        for width in [1600, 1792, 1920] {
            let height = (Double(width) * Double(current.height) / Double(current.width) / 2).rounded() * 2
            sizes.append(CGSize(width: Double(width), height: height))
        }
        return sizes.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Точки экрана iPad совпадают с точками картинки — самый чёткий вариант.
    static func isPixelPerfect(_ s: CGSize) -> Bool {
        [(2752, 2064), (2732, 2048), (2420, 1668), (2388, 1668), (2360, 1640), (2266, 1488), (2160, 1620)]
            .contains { $0 == (Int(s.width * 2), Int(s.height * 2)) }
    }

    static func text(_ s: CGSize) -> String { "\(Int(s.width))×\(Int(s.height))" }

    static func parse(_ text: String) -> CGSize? {
        let parts = text.lowercased().split { "x×х*, ".contains($0) }.compactMap { Int($0) }  // в том числе русская «х»
        guard parts.count == 2, (640...2560).contains(parts[0]), (480...2560).contains(parts[1]) else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }
}
