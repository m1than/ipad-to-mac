import CoreGraphics
import Foundation

func log(_ message: String) {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    print("\(f.string(from: Date()))  \(message)")
    fflush(stdout)
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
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
        let kind = isSidecar(id) ? "Sidecar" : CGDisplayIsBuiltin(id) != 0 ? "встроенный"
            : isVirtual(id) ? "виртуальный" : "внешний"
        let source = CGDisplayMirrorsDisplay(id)
        return "\(kind): id \(id), \(m.width)×\(m.height) (\(m.pixelWidth)×\(m.pixelHeight) px) @ \(Int(m.refreshRate.rounded())) Гц"
            + ", позиция \(Int(CGDisplayBounds(id).minX)),\(Int(CGDisplayBounds(id).minY))"
            + (CGDisplayIsMain(id) != 0 ? ", основной" : "")
            + (source != kCGNullDirectDisplay ? ", зеркалит \(source)" : "")
    }

    /// .forAppOnly: изменения живут не дольше процесса, даже после kill -9 macOS вернёт прежнюю раскладку.
    static func configure(_ body: (CGDisplayConfigRef) -> [CGError]) throws {
        var ref: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&ref) == .success, let config = ref else {
            throw Failure("CGBeginDisplayConfiguration не сработал")
        }
        if let e = body(config).first(where: { $0 != .success }) {
            CGCancelDisplayConfiguration(config)
            throw Failure("настройка дисплеев отклонена (CGError \(e.rawValue))")
        }
        let e = CGCompleteDisplayConfiguration(config, .forAppOnly)
        guard e == .success else { throw Failure("CGCompleteDisplayConfiguration: CGError \(e.rawValue)") }
    }
}
