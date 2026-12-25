import SwiftUI

/// Содержимое панели: iPad, экран Mac, служебные кнопки. Порядок — от частого к редкому.
struct PanelView: View {
    @ObservedObject var model: Model
    var addCustomSize: () -> Void
    var openLog: () -> Void
    var quit: () -> Void

    var body: some View {
        VStack(spacing: Metrics.gap) {
            iPad
            display
            footer
        }
        .padding(Metrics.gap)
        .frame(width: 344)
        .glassPanel()
    }

    private var iPad: some View {
        Card {
            HStack(spacing: 10) {
                Badge(symbol: model.sidecar.isProblem ? "exclamationmark.triangle" : "ipad.landscape", on: model.sidecar.isActive)
                Heading(title: "iPad", detail: model.sidecar.text)
                Toggle(t("Speed up iPad", "Ускорять iPad"), isOn: $model.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            if model.enabled {
                Divider()
                Row(t("Resolution", "Разрешение")) { resolution }
                Row(t("Refresh, Hz", "Частота, Гц")) {
                    Segments(options: Settings.rates.map { ($0, "\($0)") }, selection: $model.hz)
                }
                Row(t("Quality", "Качество")) {
                    Segments(options: [
                        (.standard, t("Standard", "Обычное")), (.high, t("High", "Выше")), (.max, t("Max", "Макс.")),
                    ], selection: $model.quality)
                        .help(t("Bitrate: Apple's own, up to 80 or up to 120 Mbit/s", "Битрейт: как у Apple, до 80 или до 120 Мбит/с"))
                }
                more
            }
        }
    }

    private var resolution: some View {
        Menu {
            Picker(t("Resolution", "Разрешение"), selection: $model.resolution) {
                Text(t("Auto", "Авто")).tag("")
                Divider()
                ForEach(Profiles.all.map(Profiles.text), id: \.self) { size in
                    Text(size + (Profiles.parse(size).map(Profiles.isPixelPerfect) == true ? t(" — sharpest", " — самое чёткое") : "")).tag(size)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button(t("Custom size…", "Свой размер…"), action: addCustomSize)
            if !Profiles.custom.isEmpty {
                Button(t("Remove custom sizes", "Удалить свои размеры")) { model.removeCustomSizes() }
            }
        } label: {
            HStack(spacing: 6) {
                Text(model.resolution.isEmpty ? t("Auto", "Авто") : model.resolution).monospacedDigit()
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(width: Metrics.control, height: Metrics.height)
            .contentShape(.capsule)
            .glass()
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(t("Resolution", "Разрешение"))
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { model.showsMore.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text(t("More", "Дополнительно"))
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).rotationEffect(.degrees(model.showsMore ? 90 : 0))
                }
            }
            .glassButton()
            if model.showsMore {
                Group {
                    Switch(t("Request a 120 fps stream", "Запрашивать поток 120 к/с"), isOn: $model.stream120)
                    Switch(t("Low latency", "Низкая задержка"), isOn: $model.lowLatency)
                    Switch(t("Change the stream over Wi-Fi too", "Менять поток и по Wi-Fi"), isOn: $model.wireless)
                    Text(t("The iPad blinks for a second when you change these or the quality.",
                           "При смене качества и этих настроек iPad на секунду моргнёт."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .transition(.opacity)
            }
        }
    }

    private var display: some View {
        Card {
            HStack(spacing: 10) {
                Badge(symbol: "sun.max", on: model.level > 0 && model.display != .unsupported)
                Heading(title: t("Mac brightness", "Яркость Mac"), detail: model.display.text)
                Slider(value: $model.level, in: 0...1) { editing in
                    if !editing { model.saveLevel() }
                } label: {
                    Text(t("Extra Mac brightness", "Яркость Mac сверх обычной"))
                }
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 100)
                .disabled(model.display == .unsupported)
                .help(t("Above normal brightness, up to 1000 nits. Far left is off.",
                        "Сверх обычной яркости, до 1000 нит. Левый край — выключено."))
            }
        }
    }

    private var languages: some View {
        Menu {
            Picker("Language", selection: $model.language) {
                ForEach(Language.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(model.language.rawValue.uppercased())
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .frame(height: 23)
                .contentShape(.capsule)
                .glass()
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .help(t("Language", "Язык"))
        .accessibilityLabel(t("Language", "Язык"))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Toggle(t("Start at login", "Запускать при входе"), isOn: Binding(get: { model.startsAtLogin }, set: model.setLogin))
                .toggleStyle(.checkbox)
            Spacer()
            languages
            Button(action: openLog) { Image(systemName: "doc.text") }
                .help(t("Show log", "Показать журнал")).accessibilityLabel(t("Show log", "Показать журнал")).glassButton(.circle)
            Button(action: quit) { Image(systemName: "power") }
                .help(t("Quit", "Выйти")).accessibilityLabel(t("Quit", "Выйти")).keyboardShortcut("q").glassButton(.circle)
        }
        .padding(.horizontal, Metrics.gap)
        .padding(.vertical, 2)
    }
}

/// Общая сетка: одинаковые отступы и правая колонка одной ширины.
private enum Metrics {
    static let gap: CGFloat = 12
    static let control: CGFloat = 188
    static let height: CGFloat = 28
}

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) { content }
            .padding(Metrics.gap)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.06), in: .rect(cornerRadius: 16, style: .continuous))
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
    }
}

private struct Badge: View {
    let symbol: String
    let on: Bool
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .frame(width: 30, height: 30)
            .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.1)), in: .circle)
            .accessibilityHidden(true)
    }
}

private struct Heading: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.body.weight(.semibold))
            Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Row<Control: View>: View {
    let title: String
    let control: Control
    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }
    var body: some View {
        HStack(spacing: Metrics.gap) {
            Text(title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .frame(minHeight: Metrics.height)
    }
}

/// Выбор одного из нескольких: стеклянная капсула переезжает на выбранное.
private struct Segments<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selection = option.value }
                } label: {
                    Text(option.title)
                        .monospacedDigit()
                        .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .frame(maxWidth: .infinity)
                        .frame(height: Metrics.height - 4)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .background {
                    if selected { Color.clear.glass(tint: .accentColor).matchedGeometryEffect(id: "thumb", in: thumb) }
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.primary.opacity(0.08), in: .capsule)
        .frame(width: Metrics.control)
    }
}

private struct Switch: View {
    let title: String
    @Binding var isOn: Bool
    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }
    var body: some View {
        Row(title) { Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini) }
    }
}

private extension View {
    /// Стеклянная капсула, которая откликается на нажатие.
    @ViewBuilder func glass(tint: Color? = nil) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(), in: .capsule)
        } else {
            background(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.thickMaterial), in: .capsule)
        }
    }

    @ViewBuilder func glassButton(_ shape: ButtonBorderShape = .capsule) -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glass).buttonBorderShape(shape)
        } else {
            buttonStyle(.bordered).buttonBorderShape(shape)
        }
    }

    /// Liquid Glass на macOS 26 и новее, раньше — обычный полупрозрачный материал.
    @ViewBuilder func glassPanel() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        } else {
            background(.regularMaterial, in: .rect(cornerRadius: 20, style: .continuous))
        }
    }
}
