import Foundation
import SidecarPrivate

/// Качество картинки: границы битрейта потока. standard — решает Sidecar (по кабелю 20–40 Мбит/с).
enum Quality: String, CaseIterable {
    case standard, high, max

    var megabits: (min: Int, max: Int)? {
        switch self {
        case .standard: nil
        case .high: (40, 80)
        case .max: (60, 120)
        }
    }
}

/// Настройки, общие у приложения и терминала. Разрешение — в Profiles.
enum Settings {
    static let rates = [60, 90, 120]

    /// Частота виртуального дисплея.
    static var hz: Int {
        get { let v = Profiles.defaults.integer(forKey: "refreshRate"); return rates.contains(v) ? v : 120 }
        set { store(newValue, "refreshRate") }
    }
    static var quality: Quality {
        get { Profiles.defaults.string(forKey: "quality").flatMap(Quality.init) ?? .standard }
        set { store(newValue.rawValue, "quality") }
    }
    static var stream120: Bool {
        get { Profiles.defaults.bool(forKey: "stream120") }
        set { store(newValue, "stream120") }
    }
    static var lowLatency: Bool {
        get { Profiles.defaults.bool(forKey: "lowLatency") }
        set { store(newValue, "lowLatency") }
    }
    static var wireless: Bool {
        get { Profiles.defaults.bool(forKey: "streamOverWiFi") }
        set { store(newValue, "streamOverWiFi") }
    }

    /// Усиление яркости экрана Mac поверх системной: 1 — выключено.
    static var boost: Double {
        get { min(16, max(1, Profiles.defaults.double(forKey: "brightnessFactor"))) }
        set { store(newValue, "brightnessFactor") }
    }
    private static var normalNits: Double? { Brightness.screen.flatMap(SystemBrightness.nits) }

    private static func store(_ value: Any, _ key: String) {
        Profiles.defaults.set(value, forKey: key)
        Profiles.notify()
    }

    /// Команда терминала: sidecar120 set <ключ> <значение>.
    static func set(_ key: String, _ value: String) -> Bool {
        let flag = ["on": true, "off": false][value]
        switch key {
        case "hz":
            guard let v = Int(value), rates.contains(v) else { return false }
            hz = v
        case "quality":
            guard let v = Quality(rawValue: value) else { return false }
            quality = v
        case "stream120": if let flag { stream120 = flag } else { return false }
        case "latency": if let flag { lowLatency = flag } else { return false }
        case "wifi": if let flag { wireless = flag } else { return false }
        case "brightness":
            return setBrightness(value)
        case "language":
            guard let v = Language(rawValue: value) else { return false }
            Language.chosen = v
            Profiles.notify()
        default: return false
        }
        return true
    }

    private static func setBrightness(_ value: String) -> Bool {
        if value == "off" {
            boost = 1
            return true
        }
        guard let nits = Double(value), (100...Brightness.maxNits).contains(nits), let normalNits else { return false }
        boost = max(1, nits / normalNits)
        return true
    }

    static var summary: String {
        func s(_ v: Bool) -> String { v ? "on" : "off" }
        let nits = boost == 1 ? "off" : normalNits.map { String(Int(min(Brightness.maxNits, $0 * boost).rounded())) } ?? "on"
        return """
          hz         \(hz)   (60, 90, 120) refresh rate
          quality    \(quality.rawValue)   (standard, high, max) bitrate
          stream120  \(s(stream120))   (on, off) request a 120 fps stream
          latency    \(s(lowLatency))   (on, off) low latency mode
          wifi       \(s(wireless))   (on, off) change the stream over Wi-Fi too
          brightness \(nits)   (off, 100–1000) Mac brightness in nits
          language   \(Language.current.rawValue)   (en, ru) app language
        """
    }
}

/// Параметры потока, которые Sidecar принимает только при подключении.
struct StreamConfig {
    var stream120 = Settings.stream120
    var quality = Settings.quality
    var lowLatency = Settings.lowLatency

    /// Пусто — конфигурация Apple по умолчанию.
    var values: [String: NSNumber] {
        var v: [String: NSNumber] = [:]
        if stream120 { v["framerate"] = 120 }
        if let m = quality.megabits {
            v["txMinBitrate"] = NSNumber(value: m.min * 1_000_000)
            v["txMaxBitrate"] = NSNumber(value: m.max * 1_000_000)
        }
        if lowLatency { v["lowLatency"] = true }
        return v
    }

    func matches(_ s: SPSession) -> Bool {
        // Обычный битрейт выбирает Sidecar, и по Wi-Fi он другой: считаем «своими» только наши значения.
        let ours = Quality.allCases.compactMap { $0.megabits.map { $0.max * 1_000_000 } }
        let bitrate = quality.megabits.map { s.maxBitrate == $0.max * 1_000_000 } ?? !ours.contains(s.maxBitrate)
        return (s.framerate == 120) == stream120 && bitrate && s.lowLatency == lowLatency
    }

    static func describe(_ s: SPSession) -> String {
        "stream \(s.framerate) fps, up to \(s.maxBitrate / 1_000_000) Mbit/s" + (s.lowLatency ? ", low latency" : "")
    }
}
