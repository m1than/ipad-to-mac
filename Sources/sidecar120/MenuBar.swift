import AppKit
import Combine
import SwiftUI

/// Значок в меню-баре и панель под ним.
final class MenuBar: NSObject, NSApplicationDelegate {
    private let controller: Controller
    private var model: Model!
    private var item: NSStatusItem!
    private var panel: Panel!
    private var subscriptions: Set<AnyCancellable> = []
    private var outsideClicks: Any?
    private var closedAt = Date.distantPast

    init(controller: Controller) { self.controller = controller }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])

        model = Model(controller: controller)
        let view = PanelView(model: model, addCustomSize: { [weak self] in self?.addCustomSize() },
                             openLog: { [weak self] in self?.openLog() }, quit: { [controller] in controller.stop() })
        panel = Panel(view)
        panel.onClose = { [weak self] in self?.closePanel() }
        model.$sidecar.sink { [weak self] in self?.showIcon($0) }.store(in: &subscriptions)

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [controller] _ in controller.recheck() }
        startWhenFree()
        if Language.chosen == nil { DispatchQueue.main.async { self.chooseLanguage() } }
    }

    /// Первый запуск. iPad тем временем уже настраивается: на работу выбор языка не влияет.
    private func chooseLanguage() {
        let alert = NSAlert()
        alert.messageText = "Choose your language\nВыберите язык"
        alert.informativeText = "You can change it later in the panel under the menu bar icon.\nПозже его можно сменить в панели под значком в строке меню."
        for language in Language.allCases { alert.addButton(withTitle: language.title) }
        NSApp.activate(ignoringOtherApps: true)
        model.language = alert.runModal() == .alertSecondButtonReturn ? .ru : .en
        togglePanel()  // показать, где живёт приложение
    }

    /// Если iPad уже держит копия из терминала, ждём её завершения.
    private func startWhenFree() {
        if acquireLock() { return controller.start() }
        model.sidecar = .problem(Phrase("Already running in Terminal", "Уже запущен в терминале"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.startWhenFree() }
    }

    /// Яркий знак — работает, бледный — ждёт или выключено, треугольник — нужна помощь.
    private func showIcon(_ state: Controller.State) {
        let label = "Sidecar 120: \(state.text)"
        item.button?.image = state.isProblem
            ? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: label) : StatusIcon.image
        item.button?.appearsDisabled = !state.isActive && !state.isProblem
        item.button?.toolTip = label
        item.button?.setAccessibilityLabel(label)
    }

    @objc private func togglePanel() {
        if panel.isVisible { return closePanel() }
        // Щелчок по значку мог только что закрыть панель как «щелчок снаружи»: не открываем её тут же снова.
        guard Date().timeIntervalSince(closedAt) > 0.25, let button = item.button, let window = button.window else { return }
        model.reload()
        model.isPanelOpen = true
        panel.show(under: window.convertToScreen(button.convert(button.bounds, to: nil)), on: window.screen)
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closePanel()
        }
    }

    private func closePanel() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        model.isPanelOpen = false
        closedAt = Date()
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
    }

    private func openLog() {
        closePanel()
        NSWorkspace.shared.open(Agent.logFile)
    }

    private func addCustomSize() {
        closePanel()
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = "1500×1125"
        let alert = NSAlert()
        alert.messageText = t("Custom iPad screen size", "Свой размер экрана iPad")
        alert.informativeText = t(
            "Width and height from 640×480 to 2560×2560. If the proportions differ from the iPad's, black bars will appear at the edges.",
            "Ширина и высота от 640×480 до 2560×2560. Если пропорции не как у iPad, по краям будут чёрные поля.")
        alert.accessoryView = field
        alert.addButton(withTitle: t("Apply", "Применить"))
        alert.addButton(withTitle: t("Cancel", "Отмена"))
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            if let size = Profiles.parse(field.stringValue) { return Profiles.select(size) }
            NSSound.beep()
        }
    }
}

/// Окно без рамки под значком. Размер постоянный, с запасом вниз: панель раскрывается внутри него и не дёргается.
/// Пустая часть прозрачна, щелчки проходят сквозь неё.
final class Panel: NSPanel {
    var onClose: (() -> Void)?
    private static let margin: CGFloat = 16  // место под тень стекла
    private static let height: CGFloat = 640

    init(_ view: some View) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let host = NSHostingView(rootView: view.padding(Self.margin).fixedSize().frame(maxHeight: .infinity, alignment: .top))
        host.sizingOptions = .intrinsicContentSize  // окном управляем сами
        contentView = host
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onClose?() }

    func show(under icon: NSRect, on screen: NSScreen?) {
        let size = CGSize(width: contentView?.fittingSize.width ?? 0, height: Self.height)
        let area = (screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = min(max(icon.midX - size.width / 2, area.minX - Self.margin + 8), area.maxX - size.width + Self.margin - 8)
        setFrame(NSRect(x: x, y: icon.minY - 6 + Self.margin - size.height, width: size.width, height: size.height), display: true)
        makeKeyAndOrderFront(nil)
    }
}
