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
    var title: String {
        switch self {
        case .standard: "Обычное, как у Apple"
        case .high: "Высокое (до 80 Мбит/с)"
        case .max: "Максимальное (до 120 Мбит/с)"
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

    /// Повышенная яркость экрана Mac: 0 — выключена, 1 — до 1000 нит.
    static var brightness: Double {
        get { min(1, max(0, Profiles.defaults.double(forKey: "brightnessBoost"))) }
        set { store(newValue, "brightnessBoost") }
    }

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
            guard let v = value == "off" ? 0 : Int(value), (0...100).contains(v) else { return false }
            brightness = Double(v) / 100
        default: return false
        }
        return true
    }

    static var summary: String {
        func s(_ v: Bool) -> String { v ? "on" : "off" }
        return """
          hz         \(hz)   (60, 90, 120) частота экрана
          quality    \(quality.rawValue)   (standard, high, max) битрейт
          stream120  \(s(stream120))   (on, off) запрашивать поток 120 к/с
          latency    \(s(lowLatency))   (on, off) режим низкой задержки
          wifi       \(s(wireless))   (on, off) менять поток и по Wi-Fi
          brightness \(brightness == 0 ? "off" : String(Int((brightness * 100).rounded())))   (off, 1–100) яркость экрана Mac сверх обычной, 100 — до 1000 нит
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
        "поток \(s.framerate) к/с, до \(s.maxBitrate / 1_000_000) Мбит/с" + (s.lowLatency ? ", низкая задержка" : "")
    }
}
