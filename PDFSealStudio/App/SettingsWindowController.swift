import AppKit
import SwiftUI

/// 设置窗口。
///
/// 依据 HIG `settings.md › Desktop (macOS)`：
/// - 设置项放在 App 菜单的「设置…」(⌘,) 打开的独立窗口里，不放在窗口工具栏；
/// - 窗口有不可自定义的工具栏，用于切换分页并始终指示当前分页；
/// - 标题反映当前分页；退出再进时回到上次看的分页；
/// - 设置窗口的「最小化」「缩放」按钮置灰。
///
/// 依据 HIG `settings.md › General settings`：这里只放通用、不常改的项。
/// 与当前任务绑定的参数（盖章范围、位置、做旧强度）留在检查器里，
/// 因为 `settings.md › Task-specific options` 要求这类选项就地暴露、随改随见。
final class SettingsWindowController: NSWindowController, NSToolbarDelegate {

    private let model: StudioModel
    private var hosting: NSHostingView<SettingsView>?

    enum Pane: String, CaseIterable {
        case general = "通用"
        case seal = "印章"
        case aging = "做旧"

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .seal: return "seal"
            case .aging: return "photo.on.rectangle"
            }
        }
    }

    private enum Item {
        static let general = NSToolbarItem.Identifier("settings.general")
        static let seal = NSToolbarItem.Identifier("settings.seal")
        static let aging = NSToolbarItem.Identifier("settings.aging")
    }

    private var selectedPane: Pane = .general

    init(model: StudioModel) {
        self.model = model

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "PDF盖章 设置"
        // HIG：设置窗口不需要最小化/缩放
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.isReleasedWhenClosed = false

        super.init(window: window)

        buildToolbar()
        showPane(.general)
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - 工具栏

    private func buildToolbar() {
        let toolbar = NSToolbar(identifier: "PDFSealSettingsToolbar")
        toolbar.delegate = self
        // HIG：设置窗口的工具栏不可自定义，且始终可见
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconAndLabel
        toolbar.selectedItemIdentifier = Item.general
        window?.toolbar = toolbar
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.general, Item.seal, Item.aging]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar,
                 itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let pane: Pane
        switch itemIdentifier {
        case Item.general: pane = .general
        case Item.seal: pane = .seal
        case Item.aging: pane = .aging
        default: return nil
        }

        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = pane.rawValue
        item.paletteLabel = pane.rawValue
        item.toolTip = pane.rawValue
        item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.rawValue)
        item.target = self
        item.action = #selector(paneClicked(_:))
        return item
    }

    @objc private func paneClicked(_ sender: NSToolbarItem) {
        switch sender.itemIdentifier {
        case Item.general: showPane(.general)
        case Item.seal: showPane(.seal)
        case Item.aging: showPane(.aging)
        default: break
        }
    }

    private func showPane(_ pane: Pane) {
        selectedPane = pane
        window?.toolbar?.selectedItemIdentifier = identifier(for: pane)
        // HIG：标题反映当前分页
        window?.title = pane == .general ? "PDF盖章 设置" : "PDF盖章 设置 — \(pane.rawValue)"

        let view = SettingsView(model: model, pane: pane)
        if let hosting {
            hosting.rootView = view
        } else {
            let host = NSHostingView(rootView: view)
            hosting = host
            window?.contentView = host
        }
    }

    private func identifier(for pane: Pane) -> NSToolbarItem.Identifier {
        switch pane {
        case .general: return Item.general
        case .seal: return Item.seal
        case .aging: return Item.aging
        }
    }
}

/// 设置窗口内容。
/// 分页内容刻意保持克制：只放通用项，任务参数仍留在检查器。
struct SettingsView: View {
    @ObservedObject var model: StudioModel
    let pane: SettingsWindowController.Pane

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                switch pane {
                case .general: generalPane
                case .seal: sealPane
                case .aging: agingPane
                }
            }
            .padding(DS.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - 通用

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            SettingsRow(title: "新文档默认版面",
                        detail: "载入 PDF 时每页使用的初始版面") {
                Picker("", selection: $model.defaultPagePreset) {
                    ForEach(PageSizePreset.allCases) { preset in
                        Text(preset.label).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
            }

            Divider()

            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text("设置保存")
                    .font(.system(size: 12, weight: .medium))
                Text("参数改动会自动保存，关闭窗口后下次打开沿用。也可以手动重置为出厂默认。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: DS.Space.s) {
                    Button("保存设置") {
                        model.saveSettings()
                        model.show(.success, "设置已保存")
                    }
                    Button("重置为默认") {
                        model.resetSettingsToDefault()
                    }
                }
                .controlSize(.regular)
            }
        }
    }

    // MARK: - 印章

    private var sealPane: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            SettingsRow(title: "章直径",
                        detail: "章在纸上的实际大小，与版面无关") {
                HStack(spacing: DS.Space.s) {
                    TextField("", value: Binding(
                        get: { Double(model.sealConfig.sealDiameterMM) },
                        set: { model.sealConfig.sealDiameterMM = CGFloat($0) }
                    ), format: .number)
                    .frame(width: 60)
                    .textFieldStyle(.roundedBorder)
                    Text("mm")
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: DS.Space.xs) {
                Text("常用")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.tertiary)
                ForEach([30, 40, 42, 50], id: \.self) { mm in
                    Button("\(mm) mm") {
                        model.sealConfig.sealDiameterMM = CGFloat(mm)
                    }
                    .controlSize(.small)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("真实感微调")
                    .font(.system(size: 12, weight: .medium))
                Text("这些是默认强度，可在检查器里按当前文档临时调整，不影响保存的默认值。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 做旧

    private var agingPane: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Toggle("默认启用做旧", isOn: $model.aging.enabled)
                .toggleStyle(.switch)

            ForEach(agingItems, id: \.title) { item in
                SettingsSlider(title: item.title,
                               value: item.binding,
                               range: item.range,
                               decimals: item.decimals)
            }

            Divider()

            Text("做旧作用于盖章合成后的整页，章会一起呈现扫描质感。")
                .font(DS.Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var agingItems: [(title: String, binding: Binding<Double>, range: ClosedRange<Double>, decimals: Int)] {
        [
            ("泛黄", Binding(get: { Double(model.aging.sepia) },
                            set: { model.aging.sepia = CGFloat($0) }), 0...1, 2),
            ("噪点", Binding(get: { Double(model.aging.noise) },
                            set: { model.aging.noise = CGFloat($0) }), 0...1, 2),
            ("失焦", Binding(get: { Double(model.aging.blur) },
                            set: { model.aging.blur = CGFloat($0) }), 0...3, 1),
            ("暗角", Binding(get: { Double(model.aging.vignette) },
                            set: { model.aging.vignette = CGFloat($0) }), 0...1, 2),
            ("去饱和", Binding(get: { Double(model.aging.desaturate) },
                              set: { model.aging.desaturate = CGFloat($0) }), 0...1, 2),
            ("纸张纹理", Binding(get: { Double(model.aging.texture) },
                              set: { model.aging.texture = CGFloat($0) }), 0...1, 2),
        ]
    }
}

/// 设置行：左侧标题与说明，右侧控件。
struct SettingsRow<Control: View>: View {
    let title: String
    let detail: String?
    @ViewBuilder var control: Control

    init(title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.l) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                if let detail {
                    Text(detail)
                        .font(DS.Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: DS.Space.m)
            control
        }
    }
}

/// 设置窗口里的滑杆：标签 + 数值读数 + 滑杆。
struct SettingsSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let decimals: Int

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            HStack {
                Text(title)
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.\(decimals)f", value))
                    .font(DS.Typography.numeric)
                    .frame(minWidth: 40, alignment: .trailing)
            }
            Slider(value: $value, in: range)
                .controlSize(.small)
        }
    }
}
