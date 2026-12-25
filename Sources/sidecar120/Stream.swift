import Foundation
import SidecarPrivate

enum Stream {
    /// Параметры потока задаются только при подключении, поэтому Sidecar приходится переподключать.
    static func reconnect(_ session: SPSession, config: [String: NSNumber]) throws {
        try SPSidecar.disconnect(session.device)
        waitUntil(5) { SPSidecar.currentSession() == nil && Displays.sidecar() == nil }
        usleep(500_000)  // мгновенное подключение гасится вместе со старой сессией

        var failure: Error?
        for _ in 0..<10 {
            do {
                try SPSidecar.connect(session.device, config: config)
                failure = nil
                break
            } catch {
                failure = error
                usleep(500_000)
            }
        }
        if let error = failure {
            // Не оставляем iPad отключённым.
            if !config.isEmpty { try? SPSidecar.connect(session.device, config: [:]) }
            throw error
        }
        guard waitUntil(20, { Displays.sidecar() != nil }) else { throw Failure("the Sidecar display did not appear", "дисплей Sidecar не появился") }
        sleep(1)  // macOS возвращает размер и место дисплея не сразу
    }
}
