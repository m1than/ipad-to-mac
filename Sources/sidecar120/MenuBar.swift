import AppKit
import ServiceManagement

final class MenuBar: NSObject, NSApplicationDelegate {
    private let controller: Controller
    private var item: NSStatusItem!
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let enabled = NSMenuItem(title: "Ускорять iPad", action: #selector(toggleEnabled), keyEquivalent: "")
    private let resolution = NSMenuItem(title: "Разрешение", action: nil, keyEquivalent: "")
    private let rate = NSMenuItem(title: "Частота экрана", action: nil, keyEquivalent: "")
    private let stream = NSMenuItem(title: "Качество и поток", action: nil, keyEquivalent: "")
    private let brightness = Brightness()
    private let brightnessTitle = NSMenuItem(title: "Яркость экрана Mac", action: nil, keyEquivalent: "")
    private let brightnessSlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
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
        let items = [
            status, .separator(), enabled, resolution, rate, stream, .separator(),
            brightnessTitle, sliderItem(), .separator(), login, showLog, quit,
        ]
        items.forEach(menu.addItem)
        item.menu = menu
        enabled.state = isEnabled ? .on : .off
        show(.waiting)
        brightness.onState = { [weak self] in self?.show($0) }
        show(brightness.state)
        applyBrightness()
        for i in [resolution, rate, stream] { i.submenu = NSMenu() }
        rebuildProfiles()
        rebuildSettings()
        controller.onSize = { [weak self] size in
            DispatchQueue.main.async {
                self?.currentSize = size
                self?.rebuildProfiles()
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: Profiles.changed, object: nil, queue: .main) { [weak self] _ in
            self?.rebuildProfiles()
            self?.rebuildSettings()
            self?.applyBrightness()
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
        var active = false, problem = false
        switch state {
        case .off: status.title = "Выключено"
        case .waiting: status.title = "Жду подключения iPad"
        case .active(let text): (active, status.title) = (true, text)
        case .problem(let text): (problem, status.title) = (true, text)
        }
        // Яркая — работает, бледная — ждёт или выключено, треугольник — нужна помощь.
        item.button?.image = problem
            ? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: status.title)
            : StatusIcon.image
        item.button?.appearsDisabled = !active && !problem
        item.button?.setAccessibilityLabel("Sidecar 120: \(status.title)")
        item.button?.toolTip = "Sidecar 120: \(status.title)"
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

    private func sliderItem() -> NSMenuItem {
        brightnessSlider.target = self
        brightnessSlider.action = #selector(brightnessMoved)
        brightnessSlider.isContinuous = true
        brightnessSlider.frame = NSRect(x: 14, y: 4, width: 212, height: 22)
        brightnessSlider.autoresizingMask = .width
        brightnessSlider.setAccessibilityLabel("Яркость экрана Mac сверх обычной")
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 30))
        view.autoresizingMask = .width
        view.addSubview(brightnessSlider)
        let i = NSMenuItem()
        i.view = view
        return i
    }

    @objc private func brightnessMoved() {
        // У левого края — «выключено», чтобы не держать HDR-режим ради пары процентов.
        let value = brightnessSlider.doubleValue < 0.03 ? 0 : brightnessSlider.doubleValue
        brightness.level = value
        // Сохраняем один раз, когда ползунок отпустили или сдвинули с клавиатуры.
        if NSApp.currentEvent?.type != .leftMouseDragged && NSApp.currentEvent?.type != .leftMouseDown { Settings.brightness = value }
    }

    private func applyBrightness() {
        brightness.level = Settings.brightness
        brightnessSlider.doubleValue = Settings.brightness
    }

    private func show(_ state: Brightness.State) {
        brightnessSlider.isEnabled = state != .unsupported
        brightnessTitle.title = "Яркость экрана Mac: " + {
            switch state {
            case .off: "обычная"
            case .unsupported: "нужен экран XDR"
            case .starting: "включается…"
            case .active(let nits): "до \(nits) нит"
            case .noHeadroom: "выберите пресет «Apple XDR Display»"
            case .paused(let why): "пауза, \(why)"
            }
        }()
        if case .active = state { return }  // меняется часто, в журнал не пишем
        log(brightnessTitle.title)
    }

    @objc private func selectRate(_ sender: NSMenuItem) {
        if let hz = sender.representedObject as? Int { Settings.hz = hz }
    }
    @objc private func selectQuality(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String, let quality = Quality(rawValue: name) { Settings.quality = quality }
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
