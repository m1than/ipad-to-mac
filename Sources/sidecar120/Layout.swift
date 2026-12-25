import ColorSync
import CoreGraphics
import Foundation

/// Расстановка экранов на столе: где iPad и где остальные.
struct Layout: Codable, Equatable {
    var others: [String: CGPoint]
    var iPad: CGRect

    /// iPad — дисплей, который его представляет: сам Sidecar или наш виртуальный.
    init(iPad id: CGDirectDisplayID) {
        others = [:]
        for d in Displays.online() where Self.isOther(d) { others[Self.key(d)] = CGDisplayBounds(d).origin }
        iPad = CGDisplayBounds(id)
    }

    /// Набор остальных экранов: дома и в офисе расстановка своя.
    var setKey: String { others.keys.sorted().joined(separator: "+") }

    func samePlaces(as other: Layout) -> Bool { others == other.others && iPad.origin == other.iPad.origin }

    func apply(to id: CGDirectDisplayID) throws {
        let size = CGDisplayBounds(id).size
        // Размер мог смениться: слева и сверху сохраняем примыкающий край, а не угол.
        let origin = CGPoint(x: iPad.maxX <= 0 ? iPad.maxX - size.width : iPad.minX,
                             y: iPad.maxY <= 0 ? iPad.maxY - size.height : iPad.minY)
        var moves = [(id, origin)]
        for d in Displays.online() where Self.isOther(d) {
            if let p = others[Self.key(d)] { moves.append((d, p)) }
        }
        guard moves.contains(where: { CGDisplayBounds($0.0).origin != $0.1 }) else { return }
        try Displays.configure { config in
            moves.map { CGConfigureDisplayOrigin(config, $0.0, Int32($0.1.x), Int32($0.1.y)) }
        }
        if !waitUntil(2, { CGDisplayBounds(id).origin == origin }) {
            log("macOS put the iPad at \(CGDisplayBounds(id).origin) instead of \(origin)")
        }
    }

    private static func isOther(_ d: CGDirectDisplayID) -> Bool {
        !Displays.isSidecar(d) && !Displays.isVirtual(d) && CGDisplayMirrorsDisplay(d) == kCGNullDirectDisplay
    }

    private static func key(_ d: CGDirectDisplayID) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(d)?.takeRetainedValue() else { return "id\(d)" }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

enum Layouts {
    /// own — как было без нас. Если она с тех пор изменилась, экраны переставили при выключенном приложении: верим ей.
    private struct Saved: Codable { var own, mirrored: Layout }

    private static var all: [String: Saved] {
        get {
            Profiles.defaults.data(forKey: "layouts").flatMap { try? JSONDecoder().decode([String: Saved].self, from: $0) } ?? [:]
        }
        set { Profiles.defaults.set(try? JSONEncoder().encode(newValue), forKey: "layouts") }
    }

    static func wanted(own: Layout) -> Layout {
        guard let saved = all[own.setKey] else { return own }
        guard saved.own.samePlaces(as: own) else {
            all[own.setKey] = nil  // иначе старая память ожила бы, верни пользователь экраны на прежние места
            return own
        }
        return saved.mirrored
    }

    static func save(_ mirrored: Layout, own: Layout) { all[own.setKey] = Saved(own: own, mirrored: mirrored) }
}
