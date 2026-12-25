import AppKit
import CoreGraphics
import Foundation
import SidecarPrivate

let usage = """
sidecar120 — Sidecar at 120 Hz

  sidecar120 [run]      watch Sidecar and keep 120 Hz while the tool is running
      --preset auto     use the selected profile (default)
      --preset 11       iPad Pro 11" M4 and later: 1210×834  (2420×1668)
      --preset 13       iPad Pro 13" M4 and later: 1376×1032 (2752×2064)
      --preset 12.9     iPad Pro 12.9":            1366×1024 (2732×2048)
      --stream120       also reconnect the stream with framerate=120 (the iPad blinks);
                        try it if check shows well below 120
      --wireless        change the stream over Wi-Fi too
  sidecar120 status     stream settings and displays
  sidecar120 profile    list resolution profiles
      profile 1600x1200 select one (any custom size works), profile auto — same as Sidecar
  sidecar120 set        refresh rate, stream and app settings; set quality max changes one
  sidecar120 check      test bars on the iPad and a frame rate measurement
  sidecar120 default    reconnect Sidecar with the standard 60 fps
"""

func die(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

/// Два экземпляра дрались бы за один iPad. Замок держится до конца процесса.
func acquireLock() -> Bool {
    let fd = open(NSTemporaryDirectory() + "sidecar120.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard fd >= 0 else { return false }
    if flock(fd, LOCK_EX | LOCK_NB) == 0 { return true }
    close(fd)
    return false
}

func stopOnSignals(_ controller: Controller) -> [DispatchSourceSignal] {
    var interrupted = false
    return [SIGINT, SIGTERM, SIGHUP].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler {
            if interrupted { exit(1) }  // второй Ctrl+C — выйти, не дожидаясь переподключения
            interrupted = true
            controller.stop()
        }
        source.resume()
        return source
    }
}

var args = Array(CommandLine.arguments.dropFirst())
let command = args.first.map { $0.hasPrefix("-") ? "run" : args.removeFirst() } ?? (Bundle.main.bundleIdentifier == Agent.label ? "app" : "run")
if args.contains("--help") || args.contains("-h") || command == "help" {
    print(usage)
    exit(0)
}

switch command {
case "app":
    Agent.redirectLog()
    // Из образа или карантина путь временный: после перезагрузки launchd и автозапуск его не найдут.
    if ["/Volumes/", "/AppTranslocation/"].contains(where: Bundle.main.bundlePath.contains) {
        let alert = NSAlert()
        alert.messageText = "Move Sidecar 120 to Applications first\nСначала перенесите Sidecar 120 в «Программы»"
        alert.informativeText = "Drag the app to the Applications folder and open it from there.\n"
            + "Перетащите приложение в папку «Программы» и откройте его оттуда."
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        exit(0)
    }
    // Открыли из Finder: передаём запуск launchd, чтобы он перезапускал приложение после сбоев.
    if !Agent.isSupervised && Agent.handOver() { exit(0) }
    Agent.enableLogin()
    let controller = Controller(options: Options())
    let menuBar = MenuBar(controller: controller)
    let signals = stopOnSignals(controller)
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.delegate = menuBar
    withExtendedLifetime((menuBar, signals)) { NSApplication.shared.run() }

case "run":
    var options = Options()
    while !args.isEmpty {
        switch args.removeFirst() {
        case "--stream120": options.stream = true
        case "--wireless": options.wireless = true
        case "--preset":
            guard !args.isEmpty else { die(usage) }
            switch args.removeFirst() {
            case "auto": options.size = nil
            case "11": options.size = CGSize(width: 1210, height: 834)
            case "13": options.size = CGSize(width: 1376, height: 1032)
            case "12.9": options.size = CGSize(width: 1366, height: 1024)
            default: die(usage)
            }
        default: die(usage)
        }
    }
    guard acquireLock() else { die("sidecar120 is already running (possibly the menu bar app)") }
    if options.stream && !SPSidecar.isAvailable() {
        log("SidecarCore has changed in this version of macOS, the stream rate cannot be raised")
        options.stream = false
    }

    let controller = Controller(options: options)
    let signals = stopOnSignals(controller)
    controller.start()
    // Именно NSApplication, а не CFRunLoopRun: без его цикла событий CoreGraphics не видит режимы новых дисплеев.
    NSApplication.shared.setActivationPolicy(.prohibited)
    withExtendedLifetime(signals) { NSApplication.shared.run() }

case "agent-remove":  // для install.sh и uninstall.sh
    Agent.stop()
    if args.contains("--login") { Agent.disableLogin() }

case "status":
    if let s = SPSidecar.currentSession() {
        let wired = s.transport == SPTransport.wired.rawValue
        print("Sidecar: \(s.name), \(StreamConfig.describe(s)), \(wired ? "cable" : "Wi-Fi") (transport \(s.transport))")
    } else {
        print("Sidecar: not connected")
    }
    for id in Displays.online() { print("  " + Displays.describe(id)) }

case "profile":
    if let name = args.first {
        let size = Profiles.parse(name)
        guard size != nil || name == "auto" else { die("size from 640x480 to 2560x2560, for example 1600x1200, or auto") }
        Profiles.select(size)
    }
    let selected = Profiles.selected
    print("\(selected == nil ? "*" : " ") auto")
    for s in Profiles.all {
        print("\(s == selected ? "*" : " ") \(Profiles.text(s))\(Profiles.isPixelPerfect(s) ? "  sharpest" : "")")
    }

case "set":
    if !args.isEmpty {
        guard args.count == 2, Settings.set(args[0], args[1]) else { die("sidecar120 set <key> <value>\n" + Settings.summary) }
    }
    print(Settings.summary)

case "check":
    exit(Check.run(seconds: 18))  // чтобы iPad успел прислать хотя бы два полных отчёта

case "default":
    guard let s = SPSidecar.currentSession() else { die("Sidecar is not connected") }
    do { try Stream.reconnect(s, config: [:]) } catch { die(error.localizedDescription) }
    print("stream \(SPSidecar.currentSession()?.framerate ?? 0) fps")

default:
    die(usage)
}
