import AppKit
import ServiceManagement

/// Состояние панели: читает настройки и статусы, пишет изменения обратно.
final class Model: ObservableObject {
    @Published var sidecar = Controller.State.waiting
    @Published var display = Brightness.State.off(nits: nil)
    @Published var size: CGSize?
    @Published var showsMore = false  // не @State: его макросу нужен полный Xcode
    @Published private(set) var startsAtLogin = Agent.startsAtLogin
    /// Ползунок двигается сразу, а в настройки попадает, когда его отпустили.
    @Published var level = Settings.brightness { didSet { brightness.level = Self.snap(level) } }

    private let controller: Controller
    private let brightness = Brightness()

    init(controller: Controller) {
        self.controller = controller
        brightness.onState = { [weak self] state in self?.brightnessChanged(state) }
        brightness.level = level
        controller.onState = { [weak self] state in DispatchQueue.main.async { self?.sidecar = state } }
        controller.onSize = { [weak self] size in DispatchQueue.main.async { self?.size = size } }
        controller.setEnabled(enabled)
        DistributedNotificationCenter.default().addObserver(forName: Profiles.changed, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    var isPanelOpen = false { didSet { brightness.isWatched = isPanelOpen } }

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "enabled")
            objectWillChange.send()
            controller.setEnabled(newValue)
        }
    }

    var hz: Int { get { Settings.hz } set { change { Settings.hz = newValue } } }
    var quality: Quality { get { Settings.quality } set { change { Settings.quality = newValue } } }
    var stream120: Bool { get { Settings.stream120 } set { change { Settings.stream120 = newValue } } }
    var lowLatency: Bool { get { Settings.lowLatency } set { change { Settings.lowLatency = newValue } } }
    var wireless: Bool { get { Settings.wireless } set { change { Settings.wireless = newValue } } }

    var language: Language {
        get { Language.current }
        set {
            change { Language.chosen = newValue }
            sidecar = sidecar  // обновить подпись значка
        }
    }

    private func change(_ body: () -> Void) {
        objectWillChange.send()
        body()
    }

    /// Размер текстом, как в настройках; пусто — «Авто».
    var resolution: String {
        get { Profiles.selected.map(Profiles.text) ?? "" }
        set {
            objectWillChange.send()
            Profiles.select(Profiles.parse(newValue))
        }
    }

    func removeCustomSizes() {
        objectWillChange.send()
        Profiles.removeCustom()
    }

    func saveLevel() {
        level = Self.snap(level)
        Settings.brightness = level
    }

    func setLogin(_ on: Bool) {
        Agent.startsAtLogin = on
        startsAtLogin = Agent.startsAtLogin
    }

    func reload() {
        startsAtLogin = Agent.startsAtLogin
        sidecar = sidecar  // язык могли сменить из терминала
        if level != Settings.brightness { level = Settings.brightness }
        objectWillChange.send()
    }

    /// У левого края — «выключено», чтобы не держать HDR-режим ради пары процентов.
    private static func snap(_ value: Double) -> Double { value < 0.03 ? 0 : value }

    private func brightnessChanged(_ state: Brightness.State) {
        display = state
        switch state {
        case .active, .off: return  // меняются часто, в журнал не пишем
        default: break
        }
        log("Mac brightness: \(state.phrase.en)")
    }
}

extension Controller.State {
    var text: String {
        switch self {
        case .off: t("Off", "Выключено")
        case .waiting: t("Waiting for an iPad", "Жду подключения iPad")
        case .active(let phrase), .problem(let phrase): phrase.text
        }
    }
    var isActive: Bool { if case .active = self { true } else { false } }
    var isProblem: Bool { if case .problem = self { true } else { false } }
}

extension Brightness.State {
    var text: String { phrase.text }
    var phrase: Phrase {
        switch self {
        case .off(nil): Phrase("Normal", "Обычная")
        case .off(let nits?): Phrase("≈ \(nits) nits, normal", "≈ \(nits) нит, обычная")
        case .unsupported: Phrase("Needs an XDR display", "Нужен экран XDR")
        case .starting: Phrase("Turning on…", "Включается…")
        case .active(let nits): Phrase("≈ \(nits) nits", "≈ \(nits) нит")
        case .noHeadroom: Phrase("Needs the Apple XDR Display preset", "Нужен пресет Apple XDR Display")
        case .paused(let why): Phrase("Paused: \(why.en)", "Пауза: \(why.ru)")
        }
    }
}
