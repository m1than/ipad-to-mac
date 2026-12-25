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
    private static let peakNits = 1600.0, maxNits = 1000.0

    var onState: ((State) -> Void)?
    /// 0 — выключено, 1 — до 1000 нит.
    var level = 0.0 { didSet { if level != oldValue { update() } } }

    private(set) var state = State.off(nits: nil) { didSet { if state != oldValue { onState?(state) } } }
    private var window: NSWindow?
    private var layer: CAMetalLayer?
    private let commands: MTLCommandQueue?
    private var timer: Timer?
    private var factor = 1.0
    private var startedAt = Date()
    private var idleSince: Date?  // ползунок на нуле: слой убираем не сразу, чтобы он не мигал под пальцем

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
        guard level > 0 || window != nil else { return showNits() }
        let info = ProcessInfo.processInfo
        if info.isLowPowerModeEnabled { return hide(.paused(Phrase("Low Power Mode", "режим энергосбережения"))) }
        if info.thermalState == .serious || info.thermalState == .critical { return hide(.paused(Phrase("Mac is too hot", "Mac перегрелся"))) }
        if window == nil { show(on: screen) }
        if window?.frame != screen.frame { window?.setFrame(screen.frame, display: true) }
        idleSince = level > 0 ? nil : idleSince ?? Date()
        showNits()
        tick()
    }

    /// Панель открыта: следим за системной яркостью, даже когда ползунок на нуле.
    var isWatched = false { didSet { if isWatched { watch() } } }

    private func watch() {
        guard isWatched else { return }
        if window == nil { update() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.watch() }
    }

    /// Во сколько раз поднять обычный белый при текущем положении ползунка.
    private var wanted: Double {
        let ceiling = normalNits.map { Self.maxNits / $0 } ?? 2  // яркость неизвестна — осторожно
        return 1 + level * (max(1, ceiling) - 1)
    }

    /// Число зависит только от ползунка и системной яркости, поэтому меняется вместе с ними, а не вслед за подсветкой.
    private func showNits() {
        let nits = normalNits.map { Int(($0 * wanted / 10).rounded()) * 10 }
        if level == 0 {
            state = .off(nits: nits)
        } else if state == .noHeadroom, lastHeadroom < 1.25 {
            return  // запаса так и нет: не мигать числом, пока двигают ползунок
        } else if let nits {
            state = .active(nits: nits)
        } else {
            state = .starting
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
    }

    /// Плавно ведёт множитель к цели и следит за запасом: он меняется вместе с обычной яркостью и нагревом.
    private func tick() {
        timer?.invalidate()
        guard window != nil, let screen = Self.screen else { return }
        if let idleSince, Date().timeIntervalSince(idleSince) > 1 { return hide(state) }

        measure(screen)
        let target = max(1, min(wanted, lastHeadroom))  // выше запаса картинка обрезается
        let settled = abs(target - factor) < 0.003
        factor = settled ? target : factor + (target - factor) * 0.3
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
        if headroom < 1.25, level > 0, Date().timeIntervalSince(startedAt) > 6, Date().timeIntervalSince(steadySince) > 2 {
            state = .noHeadroom
        } else {
            showNits()
        }
    }

    private var drawn = 0.0

    private func draw(_ value: Double, force: Bool = false) {
        guard force || value != drawn, let drawable = layer?.nextDrawable(), let buffer = commands?.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: value, green: value, blue: value, alpha: 1)
        buffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        drawn = value
    }
}

/// Яркость, выставленная в самой macOS.
private enum SystemBrightness {
    /// Белый на полной обычной яркости у XDR-экрана MacBook Pro. Проверено по уровню подсветки драйвера экрана.
    private static let fullNits = 600.0
    private typealias Getter = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private static let linear: Getter? = {
        let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        return dlsym(library, "DisplayServicesGetLinearBrightness").map { unsafeBitCast($0, to: Getter.self) }
    }()

    static func nits(of screen: NSScreen) -> Double? {
        var value: Float = 0
        guard let id = screen.displayID, let linear, linear(id, &value) == 0, value > 0 else { return nil }
        return Double(value) * fullNits
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
