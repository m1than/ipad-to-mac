import AppKit

/// Яркость, выставленная в самой macOS.
enum SystemBrightness {
    /// Белый на полной обычной яркости у XDR-экрана MacBook Pro. Проверено по уровню подсветки драйвера экрана.
    private static let fullNits = 600.0
    private typealias Getter = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Setter = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let linear = dlsym(library, "DisplayServicesGetLinearBrightness").map { unsafeBitCast($0, to: Getter.self) }
    private static let position = dlsym(library, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Getter.self) }
    private static let setPosition = dlsym(library, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Setter.self) }

    static func nits(of screen: NSScreen) -> Double? { read(linear, screen).flatMap { $0 > 0 ? $0 * fullNits : nil } }

    private static func read(_ getter: Getter?, _ screen: NSScreen) -> Double? {
        var value: Float = 0
        guard let id = screen.displayID, let getter, getter(id, &value) == 0 else { return nil }
        return Double(value)
    }

    /// Положение системного ползунка → доля полной яркости. Форма измерена, масштаб зависит от света в комнате,
    /// поэтому его уточняем на ходу.
    private static let curve: [(position: Double, linear: Double)] = [
        (0, 0.003), (0.2, 0.017), (0.35, 0.044), (0.4, 0.075), (0.44, 0.115), (0.5, 0.233), (0.6, 0.278), (0.7, 0.338), (0.81, 0.429),
        (0.9, 0.524), (1, 0.667),
    ]
    private static var scale = 1.0
    private static var sent: (position: Double, at: Date)?

    /// Ведёт системную яркость к нужной. false — её максимума не хватает, остальное должно добавить усиление.
    static func move(to nits: Double, on screen: NSScreen) -> Bool {
        guard let id = screen.displayID, let setPosition, let now = read(position, screen), let light = read(linear, screen) else {
            return false
        }
        // Масштаб виден, только когда прошлая команда уже выполнена.
        if sent.map({ abs($0.position - now) < 0.01 && Date().timeIntervalSince($0.at) > 0.25 }) ?? true {
            scale = min(1.5, max(0.8, light / interpolate(now, from: \.position, to: \.linear)))
        }
        let target = min(1, max(0.02, interpolate(nits / fullNits / scale, from: \.linear, to: \.position)))
        if abs(target - (sent?.position ?? now)) > 0.004 || abs(target - now) > 0.02 {
            _ = setPosition(id, Float(target))
            sent = (target, Date())
        }
        return target < 1
    }

    static func hasArrived(on screen: NSScreen) -> Bool {
        guard let sent, let now = read(position, screen) else { return true }
        return abs(sent.position - now) < 0.01
    }

    static func stopMoving() { sent = nil }

    private typealias Axis = KeyPath<(position: Double, linear: Double), Double>

    private static func interpolate(_ x: Double, from: Axis, to: Axis) -> Double {
        guard let upper = curve.firstIndex(where: { $0[keyPath: from] >= x }) else { return curve[curve.count - 1][keyPath: to] }
        guard upper > 0 else { return curve[0][keyPath: to] }
        let a = curve[upper - 1], b = curve[upper]
        let part = (x - a[keyPath: from]) / (b[keyPath: from] - a[keyPath: from])
        return a[keyPath: to] + part * (b[keyPath: to] - a[keyPath: to])
    }
}
