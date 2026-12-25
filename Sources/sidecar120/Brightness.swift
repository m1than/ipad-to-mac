import AppKit
import Metal
import QuartzCore

/// Яркость встроенного XDR-экрана выше обычного максимума.
///
/// Поверх экрана лежит прозрачный для мыши HDR-слой, который умножает яркость всего под ним. Он же заставляет macOS
/// включить запас подсветки, предназначенный для HDR. Гамма-таблица не годится: на M5 с macOS 27 она не меняет картинку.
/// Слой исчезает вместе с процессом, поэтому «застрять» в ярком режиме экран не может.
final class Brightness {
    enum State: Equatable { case off, unsupported, starting, active(nits: Int), noHeadroom, paused(String) }

    /// Пик панели XDR в MacBook Pro и потолок для белого на весь экран.
    private static let peakNits = 1600.0, maxNits = 1000.0
    private static let maxFactor = 2.0

    var onState: ((State) -> Void)?
    /// 0 — выключено, 1 — до 1000 нит.
    var level = 0.0 { didSet { if level != oldValue { update() } } }

    private(set) var state = State.off { didSet { if state != oldValue { onState?(state) } } }
    private var window: NSWindow?
    private var layer: CAMetalLayer?
    private let commands: MTLCommandQueue?
    private var timer: Timer?
    private var factor = 1.0
    private var startedAt = Date()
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
        guard level > 0 else { return hide(.off) }
        guard let screen = Self.screen, commands != nil else { return hide(.unsupported) }
        let info = ProcessInfo.processInfo
        if info.isLowPowerModeEnabled { return hide(.paused("режим энергосбережения")) }
        if info.thermalState == .serious || info.thermalState == .critical { return hide(.paused("Mac перегрелся")) }
        if window == nil { show(on: screen) }
        if window?.frame != screen.frame { window?.setFrame(screen.frame, display: true) }
        tick()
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
        startedAt = Date()
        state = .starting
        draw(1.01)  // чуть выше единицы, чтобы macOS начала поднимать подсветку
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
        let headroom = Double(screen.maximumExtendedDynamicRangeColorComponentValue)
        // Белый сейчас светит на peak / headroom нит; потолок множителя держит его в пределах maxNits.
        let ceiling = max(1, min(Self.maxFactor, headroom * Self.maxNits / Self.peakNits))
        let target = 1 + level * (ceiling - 1)
        let settled = abs(target - factor) < 0.005
        factor = settled ? target : factor + (target - factor) * 0.25
        draw(max(factor, 1.01))

        if headroom < 1.25 {
            if Date().timeIntervalSince(startedAt) > 6 { state = .noHeadroom }
        } else if settled {
            let nits = Int((Self.peakNits / headroom * factor / 10).rounded()) * 10
            state = .active(nits: nits)
        }
        timer = Timer(timeInterval: settled ? 0.5 : 0.04, repeats: false) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)  // работать и пока открыто меню
    }

    private var drawn = 0.0

    private func draw(_ value: Double) {
        guard value != drawn || state == .starting, let drawable = layer?.nextDrawable(), let buffer = commands?.makeCommandBuffer() else { return }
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

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
