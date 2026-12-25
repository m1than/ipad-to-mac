import CoreGraphics
import Foundation
import SidecarPrivate

struct Options {
    var size: CGSize?  // --preset; nil — по выбранному профилю
    var stream = false  // --stream120: поверх сохранённых настроек
    var wireless = false
}

/// Следит за Sidecar: пока iPad подключён, держит виртуальный дисплей и зеркалит его на iPad.
/// Вся работа идёт на одной последовательной очереди.
final class Controller {
    enum State { case off, waiting, active(Phrase), problem(Phrase) }

    var onState: ((State) -> Void)?
    /// Текущий размер, когда он меняется (из меню, терминала или Системных настроек).
    var onSize: ((CGSize) -> Void)?
    private let options: Options
    private let queue = DispatchQueue(label: "sidecar120.controller")
    private var virtual: SPVirtualDisplay?
    private var hz = Settings.hz  // частота созданного дисплея
    private var mirrored = kCGNullDirectDisplay  // дисплей Sidecar, для которого всё настроено
    private var pending = 0
    private var streamFailures = 0
    private var automatic = CGSize.zero  // размер самого Sidecar, для профиля «Авто»
    private var own: Layout?  // расстановка до нашего вмешательства
    private var seen: Layout?  // последняя известная с зеркалом; отличие от неё — перестановка пользователем
    private var refused: CGSize?  // профиль, который macOS не приняла: работаем на «Авто»
    private var attempts: [Date] = []
    private var enabled = true
    private var stopping = false
    private var timer: DispatchSourceTimer?

    init(options: Options) { self.options = options }

    func start() {
        let me = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRegisterReconfigurationCallback({ _, flags, info in
            guard !flags.contains(.beginConfigurationFlag), let info else { return }
            Unmanaged<Controller>.fromOpaque(info).takeUnretainedValue().schedule(after: 1.5)
        }, me)
        log("started, waiting for Sidecar")
        schedule(after: 0)
        DistributedNotificationCenter.default().addObserver(forName: Profiles.changed, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.applySettings() }
        }
        // Страховка на случай пропущенного события, например после сна.
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 60, repeating: 60, leeway: .seconds(10))
        t.setEventHandler { [weak self] in self?.evaluate() }
        t.resume()
        timer = t
    }

    func recheck() { schedule(after: 2) }

    func setEnabled(_ on: Bool) {
        queue.async {
            guard on != self.enabled else { return }
            self.enabled = on
            log(on ? "turned on" : "turned off")
            self.attempts = []
            self.schedule(after: 0)
        }
    }

    func stop() {
        queue.async {
            self.stopping = true
            self.tearDown()
            log("quit, display arrangement restored")
            exit(0)
        }
    }

    /// Одно подключение порождает пачку событий; обрабатываем только последнее.
    private func schedule(after delay: Double) {
        queue.async {
            self.pending += 1
            let mine = self.pending
            self.queue.asyncAfter(deadline: .now() + delay) { if mine == self.pending { self.evaluate() } }
        }
    }

    private func evaluate() {
        guard !stopping else { return }
        guard enabled else {
            tearDown()
            onState?(.off)
            return
        }
        guard let sidecar = Displays.sidecar() else {
            if virtual != nil { log("iPad disconnected") }
            tearDown()
            onState?(.waiting)
            return
        }
        if let display = virtual {
            // У переподключённого iPad новый ID дисплея, даже если события слились в одно.
            if sidecar == mirrored && CGDisplayMirrorsDisplay(sidecar) == display.displayID {
                let now = Layout(iPad: display.displayID)
                if now.setKey == own?.setKey {
                    if let own, let seen, !now.samePlaces(as: seen) {
                        Layouts.save(now, own: own)
                        log("saved arrangement: iPad at \(Int(now.iPad.minX)),\(Int(now.iPad.minY))")
                    }
                    seen = now
                    return reportActive(display.displayID)
                }
                log("displays changed, setting up again")
                tearDown()
                return schedule(after: 1)
            }
            log(sidecar == mirrored ? "mirroring was lost, turning it on again" : "iPad reconnected")
            tearDown()
            // Пока старый дисплей не исчез, у Sidecar временные размер и место: прочитать их сейчас — запомнить чужие.
            return schedule(after: 1)
        }
        // Не чаще 6 настроек в минуту, чтобы экраны не моргали без конца, если система сопротивляется.
        attempts = attempts.filter { $0.timeIntervalSinceNow > -60 }
        guard attempts.count < 6 else {
            log("too many attempts in a row, pausing for 30 s")
            onState?(.problem(Phrase("Not working, retrying in 30 s", "Не получается, повторю через 30 с")))
            return schedule(after: 30)
        }
        attempts.append(Date())
        applyStream()
        do {
            try setUp()
            if let id = virtual?.displayID { reportActive(id) }
        } catch {
            tearDown()
            log("failed: \(error.logText)")
            onState?(.problem(Phrase("Error: \(error.localizedDescription)", "Ошибка: \(error.localizedDescription)")))
            if options.size == nil, let selected = Profiles.selected, refused != selected {
                log("trying without profile \(Profiles.text(selected))")
                refused = selected
            }
            schedule(after: 3)
        }
    }

    private var wantedSize: CGSize {
        if let size = options.size { return size }
        guard let selected = Profiles.selected, selected != refused else { return automatic }
        return selected
    }

    /// Настройки сменили. Разрешение переключаем на месте; частота требует нового дисплея, поток — переподключения iPad.
    private func applySettings() {
        refused = nil
        streamFailures = 0
        guard !stopping else { return }
        guard let id = virtual?.displayID else { return schedule(after: 0) }
        if hz != Settings.hz || streamToChange() != nil {
            tearDown()
            attempts = []
            return schedule(after: 1)
        }
        guard CGDisplayBounds(id).size != wantedSize else { return }
        do {
            guard let mode = mode(wantedSize, of: id) else {
                tearDown()
                attempts = []
                return schedule(after: 1)
            }
            let old = Layout(iPad: id)
            try Displays.configure { [CGConfigureDisplayWithDisplayMode($0, id, mode, nil)] }
            waitUntil(3) { CGDisplayBounds(id).size == self.wantedSize }
            try old.apply(to: id)
            seen = Layout(iPad: id)
            log("resolution \(Profiles.text(CGDisplayBounds(id).size))")
            reportActive(id)
        } catch { log("could not change the resolution: \(error.logText)") }
    }

    private func mode(_ size: CGSize, of id: CGDirectDisplayID) -> CGDisplayMode? {
        Displays.modes(id).first {
            $0.width == Int(size.width) && $0.height == Int(size.height)
                && $0.pixelWidth == $0.width * 2 && Int($0.refreshRate.rounded()) == hz
        }
    }

    private func reportActive(_ id: CGDirectDisplayID) {
        guard let m = CGDisplayCopyDisplayMode(id) else { return }
        let size = CGSize(width: m.width, height: m.height)
        // Размер сменили в Системных настройках — запоминаем как выбранный профиль.
        if options.size == nil, size != wantedSize, m.pixelWidth == m.width * 2 {
            log("resolution \(Profiles.text(size)) selected in macOS settings")
            refused = nil
            Profiles.selected = size
        }
        onSize?(size)
        let mode = "\(m.width)×\(m.height), \(Int(m.refreshRate.rounded()))"
        onState?(.active(Phrase("\(mode) Hz", "\(mode) Гц")))
    }

    /// Сессия, поток которой не соответствует настройкам. nil — менять нечего или нельзя.
    private func streamToChange() -> SPSession? {
        guard SPSidecar.isAvailable(), streamFailures < 3, let session = SPSidecar.currentSession(),
              !wantedStream.matches(session) else { return nil }
        guard session.transport == SPTransport.wired.rawValue || options.wireless || Settings.wireless else {
            log("iPad is on Wi-Fi, stream settings not applied")
            return nil
        }
        return session
    }

    private var wantedStream: StreamConfig {
        var config = StreamConfig()
        if options.stream { config.stream120 = true }
        return config
    }

    private func applyStream() {
        guard let session = streamToChange() else { return }
        log("\(StreamConfig.describe(session)); reconnecting with new settings (the iPad will blink)")
        do {
            try Stream.reconnect(session, config: wantedStream.values)
            guard let now = SPSidecar.currentSession(), wantedStream.matches(now) else {
                throw Failure("Sidecar rejected the settings", "Sidecar не принял настройки")
            }
            streamFailures = 0
            log(StreamConfig.describe(now))
        } catch {
            streamFailures += 1
            log("could not configure the stream: \(error.logText)")
        }
    }

    private func setUp() throws {
        guard let sidecar = Displays.sidecar(), let current = CGDisplayCopyDisplayMode(sidecar) else {
            throw Failure("the Sidecar display disappeared", "дисплей Sidecar пропал")
        }
        let own = Layout(iPad: sidecar)
        self.own = own
        automatic = CGSize(width: current.width, height: current.height)
        Profiles.standard = Profiles.standard(for: sidecar)
        let size = wantedSize
        var sizes = options.size == nil ? Profiles.all : [size]
        if !sizes.contains(size) { sizes.append(size) }

        hz = Settings.hz
        let display = try SPVirtualDisplay.create(
            withName: "Sidecar 120", sizes: sizes.map { NSValue(size: $0) }, refreshRate: Double(hz))
        virtual = display
        let id = display.displayID
        guard waitUntil(5, { Displays.online().contains(id) }) else { throw Failure("the virtual display did not appear", "виртуальный дисплей не появился") }

        guard waitUntil(3, { mode(size, of: id) != nil }), let mode = mode(size, of: id) else {
            let mode = "\(Int(size.width))×\(Int(size.height)) HiDPI @ \(hz)"
            throw Failure("no mode \(mode)", "нет режима \(mode)")
        }

        try Displays.configure { config in
            [
                CGConfigureDisplayWithDisplayMode(config, id, mode, nil),
                CGConfigureDisplayMirrorOfDisplay(config, sidecar, id),  // источник — виртуальный, приёмник — Sidecar
            ]
        }
        guard waitUntil(5, { CGDisplayMirrorsDisplay(sidecar) == id }) else { throw Failure("mirroring did not start", "зеркалирование не включилось") }
        // Отдельным шагом: пока iPad не стал зеркалом, место занято им самим и macOS сдвигает новый дисплей.
        try Layouts.wanted(own: own).apply(to: id)
        seen = Layout(iPad: id)
        mirrored = sidecar
        log("ready: \(Displays.describe(id)) → iPad")
    }

    private func tearDown() {
        guard let display = virtual else { return }
        if let sidecar = Displays.sidecar(), CGDisplayMirrorsDisplay(sidecar) == display.displayID {
            try? Displays.configure { [CGConfigureDisplayMirrorOfDisplay($0, sidecar, kCGNullDirectDisplay)] }
        }
        let id = display.displayID
        virtual = nil
        // Дисплей исчезает вместе с последней ссылкой, а она ещё в локальной переменной: ждём уже после выхода.
        queue.async { waitUntil(3) { !Displays.online().contains(id) } }
    }
}
