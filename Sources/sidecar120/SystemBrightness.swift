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

    static func nits(of screen: NSScreen) -> Double? {
        guard let light = read(linear, screen) else { return nil }
        // Во время смены яркости macOS изредка на миг отдаёт ноль. Верим ему, только если и ползунок стоит на нуле.
        if light == 0, let position = read(position, screen), position > 0.01 { return nil }
        return light * fullNits
    }

    private static func read(_ getter: Getter?, _ screen: NSScreen) -> Double? {
        var value: Float = 0
        guard let id = screen.displayID, let getter, getter(id, &value) == 0 else { return nil }
        return Double(value)
    }

    /// Положение системного ползунка → доля полной яркости. Измерено на экране; масштаб зависит от света в комнате.
    private static let curve: [(position: Double, linear: Double)] = [
        (0, 0), (0.02, 0.00103), (0.05, 0.00145), (0.1, 0.00255), (0.15, 0.00448), (0.2, 0.00788), (0.25, 0.01385), (0.3, 0.02437),
        (0.35, 0.04287), (0.4, 0.07542), (0.45, 0.13265), (0.5, 0.23333), (0.55, 0.25402), (0.6, 0.27792), (0.7, 0.33758), (0.8, 0.41738),
        (0.9, 0.52415), (1, 0.667),
    ]
    /// Максимум macOS при обычном освещении.
    static let usualTop = curve[curve.count - 1].linear * fullNits

    static func position(for nits: Double) -> Double { interpolate(nits / fullNits, from: \.linear, to: \.position) }
    static func nits(at position: Double) -> Double { interpolate(position, from: \.position, to: \.linear) * fullNits }

    /// Плавное движение системной яркости к цели, пока тянут ползунок.
    struct Move {
        private var scale = 1.0
        private var current: Double
        private var steppedAt = Date()

        init?(on screen: NSScreen) {
            guard let now = read(SystemBrightness.position, screen), let light = read(linear, screen) else { return nil }
            current = now
            let usual = interpolate(now, from: \.position, to: \.linear)
            if now > 0.1, usual > 0 { scale = min(1.5, max(0.8, light / usual)) }
        }

        /// Делает шаг к нужной яркости. Возвращает, сколько нит даст сама macOS в конце пути и пройден ли он.
        mutating func step(to nits: Double, on screen: NSScreen) -> (system: Double, arrived: Bool) {
            let target = SystemBrightness.position(for: nits / scale)
            let next = abs(target - current) < 0.002 ? target : current + (target - current) * easing(since: &steppedAt)
            if next != current, let id = screen.displayID, let setPosition { _ = setPosition(id, Float(next)) }
            current = next
            return (SystemBrightness.nits(at: target) * scale, current == target)
        }
    }

    private typealias Axis = KeyPath<(position: Double, linear: Double), Double>

    /// Яркость между точками растёт в геометрической прогрессии, поэтому и считаем в логарифмах.
    private static func interpolate(_ x: Double, from: Axis, to: Axis) -> Double {
        guard let upper = curve.firstIndex(where: { $0[keyPath: from] >= x }) else { return curve[curve.count - 1][keyPath: to] }
        guard upper > 0 else { return curve[0][keyPath: to] }
        let a = curve[upper - 1], b = curve[upper]
        func part(_ x: Double, _ a: Double, _ b: Double, log isLog: Bool) -> Double {
            isLog ? log(x / a) / log(b / a) : (x - a) / (b - a)
        }
        let geometric = upper > 1  // от нуля логарифма нет
        let share = part(x, a[keyPath: from], b[keyPath: from], log: geometric && from == \.linear)
        let low = a[keyPath: to], high = b[keyPath: to]
        return geometric && to == \.linear ? low * pow(high / low, share) : low + share * (high - low)
    }
}

/// Доля пути за прошедшее время: движение одинаково плавное при любой частоте шагов.
func easing(since last: inout Date) -> Double {
    let now = Date()
    defer { last = now }
    return 1 - exp(-min(0.1, now.timeIntervalSince(last)) / 0.045)
}
