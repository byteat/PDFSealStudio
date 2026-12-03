import AppKit
import SwiftUI
import Combine
import PDFKit

/// 主窗口：AppKit 外壳。
/// 工具栏与分栏由 AppKit 负责，内容视图是 SwiftUI（通过 NSHostingView 嵌入）。
@MainActor
final class MainWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate {

    let model = StudioModel()

    private var splitController: NSSplitViewController!
    private var inspectorItem: NSSplitViewItem!
    private var pageStepper: NSSegmentedControl?
    private var exportToolbarItem: NSToolbarItem?
    private var statusLabel: NSTextField?
    /// 设置窗口（HIG：独立窗口，非工具栏按钮）
    private var settingsController: SettingsWindowController?
    private var cancellables = Set<AnyCancellable>()
    private var toastHost: NSView?

    // MARK: - 初始化

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        // HIG toolbars.md › Titles：不要用应用名当窗口标题，标题应说明内容且 ≤15 字符
        window.title = "未打开文档"
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 760, height: 520)
        window.center()
        window.setFrameAutosaveName("PDFSealMainWindow")

        super.init(window: window)

        window.delegate = self
        buildContent()
        buildToolbar()
        bindModel()
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - 内容

    private func buildContent() {
        guard let window else { return }

        splitController = NSSplitViewController()
        splitController.splitView.isVertical = true
        splitController.splitView.dividerStyle = .thin

        // 左：预览画布
        let previewVC = HostingController(rootView: PreviewCanvas(model: model))
        let previewItem = NSSplitViewItem(viewController: previewVC)
        previewItem.minimumThickness = 420
        previewItem.canCollapse = false
        previewItem.holdingPriority = NSLayoutConstraint.Priority(249)
        splitController.addSplitViewItem(previewItem)

        // 右：参数面板
        // 参数面板是 inspector，不是导航 sidebar。
        // 用普通 split item：不继承 sidebar 的半透明材质与全屏覆盖行为。
        let inspectorVC = HostingController(rootView: InspectorView(model: model))
        inspectorItem = NSSplitViewItem(viewController: inspectorVC)
        // 宽度固定：上下限相同，避免内容变化时参数栏被重新分配宽度（表现为抖动）
        inspectorItem!.minimumThickness = 308
        inspectorItem!.maximumThickness = 308
        inspectorItem!.canCollapse = true
        // 比预览项更高的 holdingPriority，让窗口拉伸时由预览让位而不是挤压参数栏
        inspectorItem!.holdingPriority = NSLayoutConstraint.Priority(261)
        splitController.addSplitViewItem(inspectorItem!)

        let statusBar = buildStatusBar()
        let container = NSView()

        // NSWindowController 没有 addChild；分栏控制器作为内容视图控制器，
        // 由窗口持有其生命周期（NSWindowController.contentViewController 为 strong）。
        let rootController = NSViewController()
        rootController.view = container
        window.contentViewController = rootController

        // NSSplitViewController 自身的父子关系要在 rootController 上建立
        rootController.addChild(splitController)

        container.addSubview(splitController.view)
        container.addSubview(statusBar)
        splitController.view.translatesAutoresizingMaskIntoConstraints = false
        statusBar.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            splitController.view.topAnchor.constraint(equalTo: container.topAnchor),
            splitController.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            splitController.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            splitController.view.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            statusBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    private func buildStatusBar() -> NSView {
        let bar = NSView()
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        let separator = NSBox()
        separator.boxType = .separator

        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: DS.FontSize.caption)
        label.textColor = .secondaryLabelColor
        label.setAccessibilityLabel("状态")
        label.setAccessibilityRole(.staticText)
        statusLabel = label

        bar.addSubview(separator)
        bar.addSubview(label)
        separator.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: bar.topAnchor),
            separator.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            label.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: DS.Space.l),
            label.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
        return bar
    }

    // MARK: - 工具栏

    private enum Item {
        static let open = NSToolbarItem.Identifier("open")
        static let seal = NSToolbarItem.Identifier("seal")
        static let export = NSToolbarItem.Identifier("export")
        static let pages = NSToolbarItem.Identifier("pages")
        static let inspector = NSToolbarItem.Identifier("inspector")
    }

    private func buildToolbar() {
        let toolbar = NSToolbar(identifier: "PDFSealToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        window?.toolbar = toolbar
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // HIG toolbars.md › Item groupings：三段式，最多三组
        // - leading：文档动作与翻页（用户最先确定「在哪个文件、第几页」）
        // - center：留空，系统会把内容标题放这里
        // - trailing：常驻的面板开关 + 唯一主动作（导出）
        [
            Item.open, Item.seal, .space, Item.pages,
            .flexibleSpace,
            Item.inspector,
            .space,
            Item.export,
        ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.space, .flexibleSpace]
    }

    func toolbar(_ toolbar: NSToolbar,
                 itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case Item.open:
            return button(Item.open, "打开 PDF", "folder", #selector(openPDFAction(_:)))
        case Item.seal:
            return button(Item.seal, "选择印章", "seal", #selector(openSealAction(_:)))
        case Item.inspector:
            return button(Item.inspector, "参数面板", "sidebar.trailing", #selector(toggleInspectorAction(_:)))
        case Item.export:
            // HIG toolbars.md › Actions：关键动作用 .prominent 样式，只设一个，放 trailing
            let item = button(Item.export, "盖章并导出", "square.and.arrow.down", #selector(exportAction(_:)))
            item.isBordered = true
            if #available(macOS 11.0, *) {
                item.isNavigational = false
            }
            exportToolbarItem = item
            return item
        case Item.pages:
            let stepper = NSSegmentedControl()
            stepper.segmentCount = 2
            stepper.segmentStyle = .separated
            stepper.trackingMode = .momentary
            stepper.setImage(NSImage(systemSymbolName: "chevron.left",
                                     accessibilityDescription: "上一页"), forSegment: 0)
            stepper.setWidth(28, forSegment: 0)
            stepper.setImage(NSImage(systemSymbolName: "chevron.right",
                                     accessibilityDescription: "下一页"), forSegment: 1)
            stepper.setWidth(28, forSegment: 1)
            stepper.target = self
            stepper.action = #selector(pageStepperChanged(_:))
            stepper.isEnabled = false
            stepper.setAccessibilityLabel("页码切换")
            stepper.setAccessibilityHelp("切换到上一页或下一页")
            pageStepper = stepper

            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "页码"
            item.paletteLabel = "页码"
            item.toolTip = "切换预览页"
            item.view = stepper
            return item
        default:
            return nil
        }
    }

    private func button(_ id: NSToolbarItem.Identifier,
                        _ label: String,
                        _ symbol: String,
                        _ action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = label
        item.paletteLabel = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.target = self
        item.action = action
        return item
    }

    // MARK: - 状态绑定

    private func bindModel() {
        // 只订阅真正影响「窗口外壳」的字段：标题、状态栏、按钮可用性。
        //
        // 不能订阅 objectWillChange：它会随任意 @Published 变化触发，
        // 包括拖动章时逐帧写入的 basePosition、滑杆连续拖动的抖动幅度等。
        // 那样每一帧都会 schedule 一次 refresh，窗口标题/状态栏反复重设，
        // 表现为「拖动章时右侧参数栏抖动」。
        Publishers.MergeMany(
            model.$document.map { _ in () }.eraseToAnyPublisher(),
            model.$documentURL.map { _ in () }.eraseToAnyPublisher(),
            model.$sealImage.map { _ in () }.eraseToAnyPublisher(),
            model.$busy.map { _ in () }.eraseToAnyPublisher(),
            model.$progressText.map { _ in () }.eraseToAnyPublisher(),
            model.$selectedPageIndex.map { _ in () }.eraseToAnyPublisher()
        )
        // 合并同一轮 runloop 内的多次变更：
        // 导入 PDF 会同时改变 document / documentURL / selectedPageIndex 等多个字段，
        // 逐个刷新会让分栏布局反复计算，右侧栏出现一下抖动。
        // 去抖到下一轮 runloop 只刷一次。
        .receive(on: RunLoop.main)
        .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
        .sink { [weak self] _ in
            self?.refresh()
        }
        .store(in: &cancellables)

        // 参数变化后延时落盘（去抖 0.4s），关闭时还会再存一次
        Publishers.MergeMany(
            model.$sealConfig.map { _ in () }.eraseToAnyPublisher(),
            model.$aging.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.model.scheduleSave()
        }
        .store(in: &cancellables)

        model.$toast
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] toast in
                self?.showToast(toast)
            }
            .store(in: &cancellables)
    }

    private func refresh() {
        // HIG toolbars.md › Titles：标题说明内容，不用应用名；过长交给系统截断
        let title = model.hasDocument ? model.documentName : "未打开文档"
        // 标题只有真变了才写：反复赋同值也会触发窗口重新布局
        if window?.title != title {
            window?.title = title
        }

        pageStepper?.isEnabled = model.pageCount > 1
        exportToolbarItem?.isEnabled = model.canProcess

        let status: String
        if model.busy {
            status = "正在导出 · \(model.progressText)"
        } else if !model.hasDocument {
            status = "先打开一个 PDF"
        } else if !model.hasSeal {
            status = "已载入 \(model.pageCount) 页 · 再选择一枚印章 PNG"
        } else {
            status = "已就绪 · \(model.pageCount) 页"
        }
        if statusLabel?.stringValue != status {
            statusLabel?.stringValue = status
        }
    }

    // MARK: - 动作（菜单与工具栏共用）

    @objc func openPDFAction(_ sender: Any?) { model.openPDF() }
    @objc func openSealAction(_ sender: Any?) { model.openSeal() }
    @objc func exportAction(_ sender: Any?) { model.process() }
    @objc func previousPageAction(_ sender: Any?) { model.selectedPageIndex = max(0, model.selectedPageIndex - 1) }
    @objc func nextPageAction(_ sender: Any?) { model.selectedPageIndex = min(max(0, model.pageCount - 1), model.selectedPageIndex + 1) }

    @objc func openSettingsAction(_ sender: Any?) {
        if settingsController == nil {
            settingsController = SettingsWindowController(model: model)
        }
        // HIG：设置窗口不是普通文档窗口，避免跟随文档窗口一起关闭
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func toggleInspectorAction(_ sender: Any?) {
        guard let item = inspectorItem else { return }
        DS.animate(DS.Motion.standardSeconds) {
            item.animator().isCollapsed.toggle()
        }
    }

    @objc private func pageStepperChanged(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 {
            previousPageAction(nil)
        } else {
            nextPageAction(nil)
        }
    }

    // MARK: - 轻提示

    private var toastView: NSView?

    private func showToast(_ toast: StudioModel.Toast) {
        guard let content = window?.contentView else { return }
        toastView?.removeFromSuperview()

        let symbol: String
        let color: NSColor
        switch toast.kind {
        case .info: symbol = "info.circle.fill"; color = .secondaryLabelColor
        case .success: symbol = "checkmark.circle.fill"; color = .systemGreen
        case .failure: symbol = "exclamationmark.triangle.fill"; color = .systemRed
        }

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = color

        let label = NSTextField(labelWithString: toast.message)
        label.font = .systemFont(ofSize: DS.FontSize.body)

        let stack = NSStackView(views: [icon, label])
        stack.orientation = .horizontal
        stack.spacing = DS.Space.s
        stack.edgeInsets = NSEdgeInsets(top: DS.Space.s, left: DS.Space.m,
                                        bottom: DS.Space.s, right: DS.Space.m)
        stack.wantsLayer = true
        stack.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.96).cgColor
        stack.layer?.cornerRadius = 16
        stack.layer?.borderWidth = 0.5
        stack.layer?.borderColor = NSColor.separatorColor.cgColor
        stack.translatesAutoresizingMaskIntoConstraints = false

        // 置于内容区最上层，避免被分栏视图覆盖
        content.addSubview(stack, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 44),
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
        ])

        // 读屏：整条提示作为一个元素播报，图标不单独读
        stack.setAccessibilityElement(true)
        stack.setAccessibilityRole(.staticText)
        stack.setAccessibilityLabel(toast.message)
        icon.setAccessibilityElement(false)
        label.setAccessibilityElement(false)
        NSAccessibility.post(element: stack, notification: .announcementRequested,
                             userInfo: [.announcement: toast.message,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])

        stack.alphaValue = 0
        toastView = stack
        DS.animate(DS.Motion.gentleSeconds) { stack.animator().alphaValue = 1 }

        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self, weak stack] in
            guard let self, let stack, self.toastView === stack else { return }
            DS.animate(DS.Motion.standardSeconds) { stack.animator().alphaValue = 0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + DS.Motion.standardSeconds) {
                stack.removeFromSuperview()
                if self.toastView === stack { self.toastView = nil }
            }
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        // 关闭前把当前设置落盘，下次打开就是上次的样子
        model.saveSettings()
        toastView?.removeFromSuperview()
        toastView = nil
    }
}
