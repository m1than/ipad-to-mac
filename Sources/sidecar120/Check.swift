import AppKit
import QuartzCore
import SidecarPrivate

/// Показывает на iPad движущиеся полосы и считает кадры: на Mac — по логу энкодера (avconferenced),
/// на iPad — по счётчикам его видеоплеера, если стоит idevicesyslog (brew install libimobiledevice) и подключён кабель.
enum Check {
    /// Собирает вывод долгоживущей команды.
    private final class Capture {
        private let process = Process()
        private let pipe = Pipe()
        private let lock = NSLock()
        private var data = Data()

        init?(_ tool: String, _ arguments: [String]) {
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                let chunk = h.availableData
                self?.lock.withLock { self?.data.append(chunk) }
            }
            guard (try? process.run()) != nil else { return nil }
        }

        func reset() { lock.withLock { data.removeAll() } }

        func finish() -> String {
            pipe.fileHandleForReading.readabilityHandler = nil
            process.terminate()
            return lock.withLock { String(decoding: data, as: UTF8.self) }
        }
    }

    static func run(seconds: Double) -> Int32 {
        guard let sidecar = Displays.sidecar() else {
            print("Sidecar is not connected")
            return 1
        }
        let source = CGDisplayMirrorsDisplay(sidecar)
        let shown = source == kCGNullDirectDisplay ? sidecar : source
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[key] as? NSNumber)?.uint32Value == shown }) else {
            print("screen not found: \(shown)")
            return 1
        }

        guard let mac = Capture("/usr/bin/log", [
            "stream", "--style", "compact", "--predicate",
            "process == \"avconferenced\" AND eventMessage CONTAINS \"VCPEnc\"",
        ]) else {
            print("could not start log stream")
            return 1
        }
        let iPad = ["/opt/homebrew/bin/idevicesyslog", "/usr/local/bin/idevicesyslog"]
            .first(where: FileManager.default.isExecutableFile(atPath:))
            .flatMap { Capture($0, ["--no-colors", "-p", "avconferenced", "-m", "recent frames: enqueued"]) }

        print("stream \(SPSidecar.currentSession()?.framerate ?? 0) fps, \(Displays.describe(shown)); test bars for \(Int(seconds)) s…")
        let window = pattern(on: screen)
        // Первые секунды — разгон, их в расчёт не берём.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { mac.reset() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3 + seconds) {
            window.orderOut(nil)
            app.stop(nil)
            app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                             windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
        }
        app.run()
        let text = mac.finish()
        let bounds = CGDisplayBounds(sidecar)  // поток всегда в родном размере iPad, от профиля берём только пропорции
        let iPadText = iPad?.finish()
        if CommandLine.arguments.contains("--raw") { print(text, iPadText ?? "", separator: "\n") }
        let result = report(text, aspect: bounds.height / bounds.width)
        if let iPadText { reportIPad(iPadText) } else {
            print("Frames on the iPad itself: needs brew install libimobiledevice")
        }
        return result
    }

    /// Плеер iPad раз в несколько секунд пишет, сколько кадров получил и сколько показал с прошлого отчёта.
    private static func reportIPad(_ text: String) {
        let re = #/(\d\d):(\d\d):(\d\d\.\d+) .*enqueued: (\d+), displayed: (\d+)/#
        var previous: Double?
        var time = 0.0, received = 0.0, shown = 0.0
        for m in text.matches(of: re) {
            guard let h = Double(m.1), let min = Double(m.2), let s = Double(m.3), let r = Double(m.4), let d = Double(m.5) else { continue }
            let now = h * 3600 + min * 60 + s
            // Первый отчёт захватывает время до полос; длину остальных знаем по отметкам времени.
            if let previous, now > previous {
                time += now - previous
                received += r
                shown += d
            }
            previous = now
        }
        guard time > 0, received > 0 else {
            print("Frames on the iPad itself: no reports (needs a cable, an unlocked iPad and trust for this Mac)")
            return
        }
        let percent = Int((100 * shown / received).rounded())
        print("On the iPad itself (\(Int(time.rounded())) s): received \(Int((received / time).rounded())), "
            + "shown \(Int((shown / time).rounded())) fps (\(percent)%)")
    }

    /// Раз в секунду avconferenced пишет счётчики в тайлах: кадр разрезан по высоте на несколько полос.
    private static func report(_ text: String, aspect: Double) -> Int32 {
        let re = #/\((\d+)x(\d+), [^)]*\): Input_fps=([\d.]+), Enc_fps=[\d.]+, drop_fps=([\d.]+), repeat_fps=([\d.]+).*?Tx_fps=([\d.]+).*?Enc_time=([\d.]+)/#
        var input: [Double] = [], sent: [Double] = [], dropped: [Double] = [], time: [Double] = []
        for m in text.matches(of: re) {
            guard let width = Double(m.1), let tile = Double(m.2), let i = Double(m.3), let d = Double(m.4),
                let t = Double(m.6), let ms = Double(m.7) else { continue }
            let tiles = max(1, (width * aspect / tile).rounded(.up))
            input.append(i / tiles)
            sent.append(t / tiles)
            dropped.append(d / tiles)
            time.append(ms)
        }
        guard input.count >= 5 else {
            print("too little data from avconferenced (\(input.count) samples): the log format may have changed, see check --raw")
            return 2
        }
        func line(_ name: String, _ v: [Double]) {
            let s = v.sorted()
            print("  \(name): median \(Int(s[s.count / 2].rounded())), min \(Int(s[0].rounded())), max \(Int(s[s.count - 1].rounded()))")
        }
        print("Fps on the Mac side (\(input.count) s):")
        line("encoder input", input)
        line("sent to iPad", sent)
        line("dropped", dropped)
        print("  encoding time: median \(String(format: "%.1f", time.sorted()[time.count / 2])) ms")
        return 0
    }

    private static func pattern(on screen: NSScreen) -> NSWindow {
        let f = screen.frame
        let period: CGFloat = 97
        let w = NSWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .screenSaver
        w.ignoresMouseEvents = true
        w.isReleasedWhenClosed = false
        w.setFrame(f, display: true)
        let v = NSView(frame: NSRect(origin: .zero, size: f.size))
        v.wantsLayer = true
        w.contentView = v
        v.layer?.backgroundColor = NSColor.black.cgColor
        let bars = CAReplicatorLayer()
        bars.frame = CGRect(x: -2 * period, y: 0, width: f.width + 4 * period, height: f.height)
        bars.instanceCount = Int((f.width + 4 * period) / period) + 1
        bars.instanceTransform = CATransform3DMakeTranslation(period, 0, 0)
        let bar = CALayer()
        bar.frame = CGRect(x: 0, y: 0, width: 41, height: f.height)
        bar.backgroundColor = NSColor(white: 0.85, alpha: 1).cgColor
        bars.addSublayer(bar)
        v.layer?.addSublayer(bars)
        let a = CABasicAnimation(keyPath: "position.x")
        a.byValue = period
        a.duration = Double(period) / 1500
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        bars.add(a, forKey: "slide")
        w.orderFrontRegardless()
        return w
    }
}
