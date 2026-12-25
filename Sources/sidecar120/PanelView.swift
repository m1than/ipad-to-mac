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
                Toggle("Ускорять iPad", isOn: $model.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            if model.enabled {
                Divider()
                Row("Разрешение") { resolution }
                Row("Частота, Гц") {
                    Segments(options: Settings.rates.map { ($0, "\($0)") }, selection: $model.hz)
                }
                Row("Качество") {
                    Segments(options: [(.standard, "Обычное"), (.high, "Выше"), (.max, "Макс.")], selection: $model.quality)
                        .help("Битрейт: как у Apple, до 80 или до 120 Мбит/с")
                }
                more
            }
        }
    }

    private var resolution: some View {
        Menu {
            Picker("Разрешение", selection: $model.resolution) {
                Text("Авто").tag("")
                Divider()
                ForEach(Profiles.all.map(Profiles.text), id: \.self) { size in
                    Text(size + (Profiles.parse(size).map(Profiles.isPixelPerfect) == true ? " — самое чёткое" : "")).tag(size)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("Свой размер…", action: addCustomSize)
            if !Profiles.custom.isEmpty {
                Button("Удалить свои размеры") { model.removeCustomSizes() }
            }
        } label: {
            HStack(spacing: 6) {
                Text(model.resolution.isEmpty ? "Авто" : model.resolution).monospacedDigit()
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
        .accessibilityLabel("Разрешение")
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { model.showsMore.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text("Дополнительно")
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).rotationEffect(.degrees(model.showsMore ? 90 : 0))
                }
            }
            .glassButton()
            if model.showsMore {
                Group {
                    Switch("Запрашивать поток 120 к/с", isOn: $model.stream120)
                    Switch("Низкая задержка", isOn: $model.lowLatency)
                    Switch("Менять поток и по Wi-Fi", isOn: $model.wireless)
                    Text("При смене качества и этих настроек iPad на секунду моргнёт.")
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
                Heading(title: "Яркость Mac", detail: model.display.text)
                Slider(value: $model.level, in: 0...1) { editing in
                    if !editing { model.saveLevel() }
                } label: {
                    Text("Яркость Mac сверх обычной")
                }
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 100)
                .disabled(model.display == .unsupported)
                .help("Сверх обычной яркости, до 1000 нит. Левый край — выключено.")
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Toggle("Запускать при входе", isOn: Binding(get: { model.startsAtLogin }, set: model.setLogin))
                .toggleStyle(.checkbox)
            Spacer()
            Button(action: openLog) { Image(systemName: "doc.text") }
                .help("Показать журнал").accessibilityLabel("Показать журнал").glassButton(.circle)
            Button(action: quit) { Image(systemName: "power") }
                .help("Выйти").accessibilityLabel("Выйти").keyboardShortcut("q").glassButton(.circle)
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
