import CoreGraphics
import Foundation

func log(_ message: String) {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    print("\(f.string(from: Date()))  \(message)")
    fflush(stdout)
}

struct Failure: LocalizedError {
    let message: Phrase
    init(_ en: String, _ ru: String) { message = Phrase(en, ru) }
    var errorDescription: String? { message.text }
}

extension Error {
    var logText: String { (self as? Failure)?.message.en ?? localizedDescription }
}

@discardableResult
func waitUntil(_ seconds: Double, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if condition() { return true }
        usleep(100_000)
    }
    return condition()
}

enum Displays {
    static func online() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(32, &ids, &n) == .success else { return [] }
        return Array(ids.prefix(Int(n)))
    }

    /// Sidecar сообщает vendor 'aapl' и model 'iPad' (FourCC).
    static func isSidecar(_ id: CGDirectDisplayID) -> Bool {
        CGDisplayVendorNumber(id) == 0x6161_706C && CGDisplayModelNumber(id) == 0x6950_6164
    }

    static func isVirtual(_ id: CGDirectDisplayID) -> Bool { CGDisplayVendorNumber(id) == 0x5343 }

    static func sidecar() -> CGDirectDisplayID? { online().first(where: isSidecar) }

    static func modes(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        return CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] ?? []
    }

    static func describe(_ id: CGDirectDisplayID) -> String {
        guard let m = CGDisplayCopyDisplayMode(id) else { return "id \(id)" }
        let kind = isSidecar(id) ? "Sidecar" : CGDisplayIsBuiltin(id) != 0 ? "built-in"
            : isVirtual(id) ? "virtual" : "external"
        let source = CGDisplayMirrorsDisplay(id)
        return "\(kind): id \(id), \(m.width)×\(m.height) (\(m.pixelWidth)×\(m.pixelHeight) px) @ \(Int(m.refreshRate.rounded())) Hz"
            + ", position \(Int(CGDisplayBounds(id).minX)),\(Int(CGDisplayBounds(id).minY))"
            + (CGDisplayIsMain(id) != 0 ? ", main" : "")
            + (source != kCGNullDirectDisplay ? ", mirrors \(source)" : "")
    }

    /// .forAppOnly: изменения живут не дольше процесса, даже после kill -9 macOS вернёт прежнюю раскладку.
    static func configure(_ body: (CGDisplayConfigRef) -> [CGError]) throws {
        var ref: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&ref) == .success, let config = ref else {
            throw Failure("CGBeginDisplayConfiguration failed", "CGBeginDisplayConfiguration не сработал")
        }
        if let e = body(config).first(where: { $0 != .success }) {
            CGCancelDisplayConfiguration(config)
            throw Failure("display setup was rejected (CGError \(e.rawValue))", "настройка дисплеев отклонена (CGError \(e.rawValue))")
        }
        let e = CGCompleteDisplayConfiguration(config, .forAppOnly)
        guard e == .success else {
            let text = "CGCompleteDisplayConfiguration: CGError \(e.rawValue)"
            throw Failure(text, text)
        }
    }
}
