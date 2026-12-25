import AppKit
import ServiceManagement

/// Состояние панели: читает настройки и статусы, пишет изменения обратно.
final class Model: ObservableObject {
    @Published var sidecar = Controller.State.waiting
    @Published var display = Brightness.State.off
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
        if level != Settings.brightness { level = Settings.brightness }
        objectWillChange.send()
    }

    /// У левого края — «выключено», чтобы не держать HDR-режим ради пары процентов.
    private static func snap(_ value: Double) -> Double { value < 0.03 ? 0 : value }

    private func brightnessChanged(_ state: Brightness.State) {
        display = state
        if case .active = state { return }  // меняется часто, в журнал не пишем
        log("яркость Mac: \(state.text)")
    }
}

extension Controller.State {
    var text: String {
        switch self {
        case .off: "Выключено"
        case .waiting: "Жду подключения iPad"
        case .active(let text), .problem(let text): text
        }
    }
    var isActive: Bool { if case .active = self { true } else { false } }
    var isProblem: Bool { if case .problem = self { true } else { false } }
}

extension Brightness.State {
    var text: String {
        switch self {
        case .off: "Обычная"
        case .unsupported: "Нужен экран XDR"
        case .starting: "Включается…"
        case .active(let nits): "≈ \(nits) нит"
        case .noHeadroom: "Нужен пресет Apple XDR Display"
        case .paused(let why): "Пауза: \(why)"
        }
    }
}
