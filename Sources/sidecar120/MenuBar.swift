import AppKit
import ServiceManagement

final class MenuBar: NSObject, NSApplicationDelegate {
    private let controller: Controller
    private var item: NSStatusItem!
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let enabled = NSMenuItem(title: "Включено", action: #selector(toggleEnabled), keyEquivalent: "")
    private let resolution = NSMenuItem(title: "Разрешение", action: nil, keyEquivalent: "")
    private let rate = NSMenuItem(title: "Частота экрана", action: nil, keyEquivalent: "")
    private let stream = NSMenuItem(title: "Качество и поток", action: nil, keyEquivalent: "")
    private var currentSize: CGSize?
    private let login = NSMenuItem(title: "Настроить автозапуск…", action: #selector(openLogin), keyEquivalent: "")
    private var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "enabled") }
    }

    init(controller: Controller) { self.controller = controller }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        let showLog = NSMenuItem(title: "Показать журнал", action: #selector(openLog), keyEquivalent: "")
        let quit = NSMenuItem(title: "Выйти", action: #selector(quit), keyEquivalent: "q")
        for i in [enabled, login, showLog, quit] { i.target = self }
        for i in [status, .separator(), enabled, resolution, rate, stream, login, .separator(), showLog, quit] { menu.addItem(i) }
        item.menu = menu
        enabled.state = isEnabled ? .on : .off
        show(.waiting)
        for i in [resolution, rate, stream] { i.submenu = NSMenu() }
        rebuildProfiles()
        rebuildSettings()
        controller.onSize = { [weak self] size in
            DispatchQueue.main.async {
                self?.currentSize = size
                self?.rebuildProfiles()
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: Profiles.changed, object: nil, queue: .main) {
            [weak self] _ in
            self?.rebuildProfiles()
            self?.rebuildSettings()
        }

        controller.onState = { [weak self] state in DispatchQueue.main.async { self?.show(state) } }
        controller.setEnabled(isEnabled)
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [controller] _ in controller.recheck() }
        startWhenFree()
    }

    /// Если 120 Гц уже держит копия из терминала, ждём её завершения.
    private func startWhenFree() {
        if acquireLock() { return controller.start() }
        show(.problem("Уже запущен в терминале"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.startWhenFree() }
    }

    private func show(_ state: Controller.State) {
        let symbol: String
        switch state {
        case .off: (symbol, status.title) = ("ipad.landscape", "Выключено")
        case .waiting: (symbol, status.title) = ("ipad.landscape", "Жду подключения iPad")
        case .active(let text): (symbol, status.title) = ("ipad.landscape.badge.play", text)
        case .problem(let text): (symbol, status.title) = ("exclamationmark.triangle", text)
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: status.title)
            ?? NSImage(systemSymbolName: "display", accessibilityDescription: status.title)
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "Sidecar 120: \(status.title)"
        item.button?.appearsDisabled = { if case .active = state { return false } else { return true } }()
    }

    private func rebuildProfiles() {
        let menu = resolution.submenu!
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, size: CGSize? = nil, on: Bool = false) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.representedObject = size.map(NSValue.init(size:))
            i.state = on ? .on : .off
            menu.addItem(i)
        }
        let selected = Profiles.selected
        let automatic = selected == nil ? currentSize.map { " (\(Profiles.text($0)))" } ?? "" : ""
        add("Авто, как в Sidecar" + automatic, #selector(selectProfile), on: selected == nil)
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Больше места"))
        for s in Profiles.all {
            add(Profiles.text(s) + (Profiles.isPixelPerfect(s) ? " — самый чёткий" : ""),
                #selector(selectProfile), size: s, on: s == selected)
        }
        menu.addItem(.sectionHeader(title: "Крупнее текст"))
        menu.addItem(.separator())
        add("Свой размер…", #selector(addCustom))
        if !Profiles.custom.isEmpty { add("Удалить свои размеры", #selector(removeCustom)) }
    }

    private func rebuildSettings() {
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ value: Any? = nil, on: Bool) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.representedObject = value
            i.state = on ? .on : .off
            menu.addItem(i)
        }
        let rates = rate.submenu!, streams = stream.submenu!
        rates.removeAllItems()
        for hz in Settings.rates.reversed() { add(rates, "\(hz) Гц", #selector(selectRate), hz, on: hz == Settings.hz) }
        streams.removeAllItems()
        streams.addItem(.sectionHeader(title: "Качество картинки"))
        for q in Quality.allCases { add(streams, q.title, #selector(selectQuality), q.rawValue, on: q == Settings.quality) }
        streams.addItem(.sectionHeader(title: "Экспериментальное"))
        add(streams, "Запрашивать поток 120 к/с", #selector(toggleStream), on: Settings.stream120)
        add(streams, "Режим низкой задержки", #selector(toggleLatency), on: Settings.lowLatency)
        add(streams, "Применять и по Wi-Fi", #selector(toggleWireless), on: Settings.wireless)
        streams.addItem(.separator())
        streams.addItem(NSMenuItem(title: "При смене iPad на секунду моргнёт", action: nil, keyEquivalent: ""))
    }

    @objc private func selectRate(_ sender: NSMenuItem) { Settings.hz = sender.representedObject as! Int }
    @objc private func selectQuality(_ sender: NSMenuItem) {
        Settings.quality = Quality(rawValue: sender.representedObject as! String)!
    }
    @objc private func toggleStream() { Settings.stream120.toggle() }
    @objc private func toggleLatency() { Settings.lowLatency.toggle() }
    @objc private func toggleWireless() { Settings.wireless.toggle() }

    @objc private func selectProfile(_ sender: NSMenuItem) {
        Profiles.select((sender.representedObject as? NSValue)?.sizeValue)
    }

    @objc private func addCustom() {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = "1500×1125"
        let alert = NSAlert()
        alert.messageText = "Свой размер экрана iPad"
        alert.informativeText = "Ширина и высота от 640×480 до 2560×2560. Если пропорции не как у iPad, по краям будут чёрные поля."
        alert.accessoryView = field
        alert.addButton(withTitle: "Применить")
        alert.addButton(withTitle: "Отмена")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            if let size = Profiles.parse(field.stringValue) { return Profiles.select(size) }
            NSSound.beep()
        }
    }

    @objc private func removeCustom() {
        let custom = Profiles.custom
        Profiles.custom = []
        if let s = Profiles.selected, custom.contains(s) { Profiles.select(nil) } else { rebuildProfiles() }
    }

    @objc private func toggleEnabled() {
        isEnabled.toggle()
        enabled.state = isEnabled ? .on : .off
        controller.setEnabled(isEnabled)
    }

    @objc private func openLogin() { SMAppService.openSystemSettingsLoginItems() }
    @objc private func openLog() { NSWorkspace.shared.open(Agent.logFile) }
    @objc private func quit() { controller.stop() }
}
