import AppKit
import Metal
import QuartzCore

/// Яркость встроенного XDR-экрана выше обычного максимума.
///
/// Поверх экрана лежит прозрачный для мыши HDR-слой, который умножает яркость всего под ним. Он же заставляет macOS
/// включить запас подсветки, предназначенный для HDR. Гамма-таблица не годится: на M5 с macOS 27 она не меняет картинку.
/// Слой исчезает вместе с процессом, поэтому «застрять» в ярком режиме экран не может.
final class Brightness {
    enum State: Equatable { case off(nits: Int?), unsupported, starting, active(nits: Int), noHeadroom, paused(Phrase) }

    /// Пик панели XDR в MacBook Pro и потолок для белого на весь экран.
    private static let peakNits = 1600.0

    static let maxNits = 1000.0

    var onState: ((State) -> Void)?
    /// Сколько нит у белого сейчас, вместе с усилением.
    var onNits: ((Double) -> Void)?
    /// Ползунок отпустили, и яркость установилась: усиление пора сохранить.
    var onSettled: ((Double) -> Void)?
    /// Усиление поверх системной яркости, 1 — выключено.
    var boost = 1.0 { didSet { if boost != oldValue { update() } } }
    private var aim: Double?  // куда ведёт ползунок, в нитах
    private var aimedAt = Date()
    private var move: SystemBrightness.Move?

    private(set) var state = State.off(nits: nil) { didSet { if state != oldValue { onState?(state) } } }
    private var window: NSWindow?
    private var layer: CAMetalLayer?
    private let commands: MTLCommandQueue?
    private var timer: Timer?
    private var factor = 1.0
    private var startedAt = Date()
    private var idleSince: Date?  // усиление выключили: слой убираем не сразу, чтобы он не мигал под пальцем

    /// Сколько нит у белого без нас. Следит за системной яркостью: клавишами, ползунком macOS и датчиком света.
    private var normalNits: Double?
    private var lastHeadroom = 0.0
    private var steadySince = Date()
    private var observers: [NSObjectProtocol] = []

    init() {
        commands = MTLCreateSystemDefaultDevice()?.makeCommandQueue()
        let center = NotificationCenter.default
        for name in [NSApplication.didChangeScreenParametersNotification, .NSProcessInfoPowerStateDidChange,
                     ProcessInfo.thermalStateDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.update() })
        }
    }

    /// Экран с запасом HDR есть только у MacBook Pro с XDR.
    static var screen: NSScreen? {
        NSScreen.screens.first {
            guard let id = $0.displayID else { return false }
            return CGDisplayIsBuiltin(id) != 0 && $0.maximumPotentialExtendedDynamicRangeColorComponentValue >= 2
        }
    }

    private func update() {
        guard let screen = Self.screen, commands != nil else { return hide(.unsupported) }
        normalNits = SystemBrightness.nits(of: screen) ?? normalNits
        guard boost > 1 || window != nil else { return showNits() }
        let info = ProcessInfo.processInfo
        if info.isLowPowerModeEnabled { return hide(.paused(Phrase("Low Power Mode", "режим энергосбережения"))) }
        if info.thermalState == .serious || info.thermalState == .critical { return hide(.paused(Phrase("Mac is too hot", "Mac перегрелся"))) }
        if window == nil { show(on: screen) }
        if window?.frame != screen.frame { window?.setFrame(screen.frame, display: true) }
        idleSince = boost > 1 ? nil : idleSince ?? Date()
        showNits()
        tick()
    }

    /// Панель открыта: следим за системной яркостью, даже когда усиления нет.
    var isWatched = false { didSet { if isWatched { watch() } } }
    private var watchTimer: Timer?

    private func watch() {
        watchTimer?.invalidate()
        guard isWatched || aim != nil else { return }
        if aim != nil { steer() } else if window == nil { update() }
        watchTimer = Timer(timeInterval: aim == nil ? 0.1 : 1.0 / 60, repeats: false) { [weak self] _ in self?.watch() }
        RunLoop.main.add(watchTimer!, forMode: .common)
    }

    /// Ползунок тянут: до максимума macOS меняем её собственную яркость, выше — добавляем усиление.
    func drag(to nits: Double) {
        let isNew = aim == nil
        aim = min(Self.maxNits, max(0, nits))
        aimedAt = Date()
        if isNew {
            move = Self.screen.flatMap { SystemBrightness.Move(on: $0) }
            watch()
        }
    }

    private func steer() {
        guard let aim, let screen = Self.screen else { return self.aim = nil }
        let (system, arrived) = move?.step(to: aim, on: screen) ?? (normalNits ?? aim, true)
        normalNits = SystemBrightness.nits(of: screen) ?? normalNits
        // Усиление считаем от яркости в конце пути: от текущей оно бы на миг вспыхивало.
        let base = arrived ? max(1, normalNits ?? system) : max(1, system)
        let needed = min(16, max(1, aim / base))
        boost = needed < 1.01 || aim < system * 0.99 ? 1 : needed
        // Мышь отпустили и яркость доехала: больше не держим цель, иначе она перебивала бы клавиши.
        if NSEvent.pressedMouseButtons == 0, arrived, Date().timeIntervalSince(aimedAt) > 0.25 {
            self.aim = nil
            onSettled?(boost)
        }
        update()
    }

    /// Шкала ползунка: слева шаг как у ползунка macOS, справа — усиление. Поэтому тёмный край не сжат в пару точек.
    private static let systemShare = 0.65

    static func position(for nits: Double) -> Double {
        let top = SystemBrightness.usualTop
        if nits <= top { return systemShare * SystemBrightness.position(for: nits) }
        return min(1, systemShare + (1 - systemShare) * (nits - top) / (maxNits - top))
    }

    static func nits(at position: Double) -> Double {
        let top = SystemBrightness.usualTop
        if position <= systemShare { return SystemBrightness.nits(at: position / systemShare) }
        return top + (position - systemShare) / (1 - systemShare) * (maxNits - top)
    }

    /// Во сколько раз поднять обычный белый. Когда яркость меняют клавишами, множитель тот же, и общая яркость идёт следом.
    private var wanted: Double { max(1, min(boost, normalNits.map { Self.maxNits / max(1, $0) } ?? 2)) }

    /// Число и ползунок берутся из одного значения, поэтому не расходятся.
    private func showNits() {
        guard let total = aim ?? normalNits.map({ $0 * wanted }) else { return state = boost > 1 ? .starting : .off(nits: nil) }
        onNits?(total)
        let nits = total < 100 ? Int(total.rounded()) : Int((total / 10).rounded()) * 10
        if boost == 1 {
            state = .off(nits: nits)
        } else if state != .noHeadroom || lastHeadroom >= 1.25 {  // запаса нет: не мигать числом, пока двигают ползунок
            state = .active(nits: nits)
        }
    }

    private func show(on screen: NSScreen) {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .screenSaver
        window.ignoresMouseEvents = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.sharingType = .none  // не попадать на снимки экрана
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let layer = CAMetalLayer()
        layer.device = commands?.device
        layer.pixelFormat = .rgba16Float
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        layer.wantsExtendedDynamicRangeContent = true
        layer.isOpaque = false
        layer.drawableSize = CGSize(width: 8, height: 8)  // заливка одним цветом, больше не нужно
        layer.compositingFilter = "multiply"
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.layer = layer
        view.wantsLayer = true
        window.contentView = view
        self.window = window
        self.layer = layer
        factor = 1
        idleSince = nil
        startedAt = Date()
        lastHeadroom = 0
        draw(1.01, force: true)  // чуть выше единицы, чтобы macOS начала поднимать подсветку
        window.orderFrontRegardless()
    }

    private func hide(_ newState: State) {
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
        window = nil
        layer = nil
        state = newState
        if case .paused = newState, let normalNits { onNits?(normalNits) }
    }

    /// Плавно ведёт множитель к цели и следит за запасом: он меняется вместе с обычной яркостью и нагревом.
    private func tick() {
        timer?.invalidate()
        guard window != nil, let screen = Self.screen else { return }
        if let idleSince, Date().timeIntervalSince(idleSince) > 1 { return hide(state) }

        measure(screen)
        let target = max(1, min(wanted, lastHeadroom))  // выше запаса картинка обрезается
        let settled = abs(target - factor) < 0.003
        if settled { drawnAt = Date() }
        factor = settled ? target : factor + (target - factor) * easing(since: &drawnAt)
        draw(max(factor, 1.01))

        timer = Timer(timeInterval: settled ? 0.1 : 1.0 / 60, repeats: false) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)  // работать и пока двигают ползунок
    }

    private func measure(_ screen: NSScreen) {
        let headroom = Double(screen.maximumExtendedDynamicRangeColorComponentValue)
        if abs(headroom - lastHeadroom) > lastHeadroom * 0.005 {
            lastHeadroom = headroom
            steadySince = Date()
        }
        normalNits = SystemBrightness.nits(of: screen) ?? (headroom > 1.25 ? Self.peakNits / headroom : normalNits)
        if headroom < 1.25, boost > 1, Date().timeIntervalSince(startedAt) > 6, Date().timeIntervalSince(steadySince) > 2 {
            state = .noHeadroom
        } else {
            showNits()
        }
    }

    private var drawnAt = Date()
    private let drawing = DispatchQueue(label: "sidecar120.brightness", qos: .userInteractive)
    private var isDrawing = false
    private var drawn = 0.0
    private var wantedDrawing = 0.0

    /// Рисуем не на главной очереди: пока macOS поднимает подсветку, свободного кадра можно ждать до 0,1 с,
    /// и ползунок бы замирал. Промежуточные значения, которые не успели, пропускаем.
    private func draw(_ value: Double, force: Bool = false) {
        wantedDrawing = value
        guard force || value != drawn, !isDrawing, let layer, let commands else { return }
        isDrawing = true
        drawn = value
        drawing.async { [weak self] in
            Self.render(value, in: layer, with: commands)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isDrawing = false
                if self.layer !== layer { self.draw(self.wantedDrawing, force: true) } else { self.draw(self.wantedDrawing) }
            }
        }
    }

    private static func render(_ value: Double, in layer: CAMetalLayer, with commands: MTLCommandQueue) {
        guard let drawable = layer.nextDrawable(), let buffer = commands.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: value, green: value, blue: value, alpha: 1)
        buffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
