import Foundation
import ServiceManagement

/// Вход в систему → «объект входа» открывает приложение → оно передаёт себя launchd, а тот поднимает его после падений.
///
/// Почему не проще:
/// - SMAppService.agent привязан к подписи сборки: с локальной подписью после обновления launchd отвечает EX_CONFIG;
/// - ~/Library/LaunchAgents бывает недоступна для записи (создана от root чужим установщиком).
enum Agent {
    static let label = "local.sidecar120"
    private static let library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
    static let logFile = library.appending(path: "Logs/sidecar120.log")
    private static let plist = library.appending(path: "Application Support/Sidecar 120/\(label).plist")
    private static let domain = "gui/\(getuid())"
    private static var target: String { "\(domain)/\(label)" }

    static var isSupervised: Bool { ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label }

    /// Галочка в панели. Выключенный здесь или в Системных настройках автозапуск сами обратно не включаем.
    static var startsAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            UserDefaults.standard.set(!newValue, forKey: "loginDisabled")
            if newValue && SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else if newValue {
                enableLogin()
            } else {
                disableLogin()
            }
        }
    }

    static func enableLogin() {
        let login = SMAppService.mainApp
        // Программа без .app (сборка для проверки) иначе попала бы в объекты входа отдельной строкой.
        guard Bundle.main.bundleIdentifier == label, !UserDefaults.standard.bool(forKey: "loginDisabled") else { return }
        guard login.status == .notRegistered || login.status == .notFound else { return }
        do { try login.register() } catch { log("could not enable start at login: \(error.localizedDescription)") }
    }

    /// Передаёт запуск launchd. false — не вышло, работаем без присмотра.
    static func handOver() -> Bool {
        do {
            guard let path = Bundle.main.executablePath else { return false }
            if launchctl("print", target).output.contains(path) {
                launchctl("kickstart", target)
            } else {
                try writePlist(executable: path)
                launchctl("bootout", target)
                // Сразу после bootout launchd может ещё не отпустить старое задание.
                waitUntil(10) { launchctl("bootstrap", domain, plist.path).ok }
            }
        } catch { log("launchd job: \(error.localizedDescription)") }
        if waitUntil(5, { launchctl("print", target).output.contains("\tstate = running") }) { return true }
        launchctl("bootout", target)  // чтобы не запустился второй экземпляр
        log("launchd did not start the app, running without automatic restart")
        return false
    }

    private static func writePlist(executable: String) throws {
        let job: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable, "app"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],  // «Выйти» (код 0) не перезапускаем, падение — да
            "ThrottleInterval": 5,
            "ProcessType": "Interactive",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: plist, options: .atomic)
    }

    static func stop() {
        launchctl("bootout", target)
        waitUntil(10) { !launchctl("print", target).ok }
    }

    static func disableLogin() { try? SMAppService.mainApp.unregister() }

    static func redirectLog() {
        try? FileManager.default.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        freopen(logFile.path, "a", stdout)
        freopen(logFile.path, "a", stderr)
    }

    @discardableResult
    private static func launchctl(_ arguments: String...) -> (ok: Bool, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = arguments
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (false, "") }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: data, as: UTF8.self))
    }
}
