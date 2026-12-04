import SwiftUI
import AppKit
import PDFKit
import UniformTypeIdentifiers
import CoreGraphics

/// 应用状态中枢。
/// 把「文件、印章、参数、导出」从视图里抽出来，视图只负责呈现。
@MainActor
final class StudioModel: ObservableObject {

    // MARK: - 文档

    @Published var document: PDFDocument?
    @Published var documentURL: URL?
    @Published var pageSizes: [CGSize] = []
    @Published var selectedPageIndex: Int = 0

    // MARK: - 印章

    @Published var sealImage: NSImage?
    @Published var sealURL: URL?

    // MARK: - 参数

    /// 印章参数。启动时从上次保存的设置恢复。
    @Published var sealConfig = SettingsStore.loadSealConfig() ?? SealConfig()
    /// 做旧参数。同样从上次保存的设置恢复。
    @Published var aging = SettingsStore.loadAging() ?? AgingConfig()
    /// 新版面的默认值，也记住上次选择
    @Published var defaultPagePreset: PageSizePreset = SettingsStore.loadPagePreset() ?? .a4

    /// 骑缝章切片方案。导入印章（或页数变化）时生成一次并冻结，
    /// 之后所有预览与导出都用这一份，否则切片宽度会变、拼不成完整圆。
    @Published private(set) var seamPlan: PDFProcessor.SeamPlan?

    /// 每页的输出版面，下标对应页序号。默认 A4。
    @Published var pagePresets: [PageSizePreset] = []
    /// 预览里多选中的页（用于批量改版面）
    @Published var selectedPages: Set<Int> = []
    /// 版面修改撤销栈，每条是一次快照
    private var layoutHistory: [[PageSizePreset]] = []

    /// 历史最多保留的步数
    private let layoutHistoryLimit = 50

    /// 设置保存的去抖任务
    private var saveWorkItem: DispatchWorkItem?

    // MARK: - 导出状态

    @Published var busy = false
    @Published var progress: Double = 0
    @Published var progressText: String = ""
    @Published var toast: Toast?

    struct Toast: Equatable, Identifiable {
        enum Kind { case info, success, failure }
        let id = UUID()
        var kind: Kind
        var message: String
    }

    // MARK: - 派生状态

    var hasDocument: Bool { document != nil }
    var hasSeal: Bool { sealImage != nil }
    var canProcess: Bool { hasDocument && hasSeal && !busy }

    var pageCount: Int { document?.pageCount ?? 0 }

    var currentPageSize: CGSize {
        guard pageSizes.indices.contains(selectedPageIndex) else {
            return CGSize(width: 595.28, height: 841.89)
        }
        return pageSizes[selectedPageIndex]
    }

    var documentName: String {
        documentURL?.deletingPathExtension().lastPathComponent ?? "未命名"
    }

    // MARK: - 打开文件

    func openPDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "打开"
        panel.message = "选择要盖章的 PDF"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadPDF(url)
    }

    /// 载入 PDF。
    ///
    /// 所有状态在一次 `objectWillChange` 里提交：
    /// 逐个写 @Published 会让订阅方（窗口外壳、参数面板）连续收到多次变更，
    /// 每次都可能触发一次分栏重新布局，表现为「导入时右侧栏抖一下」。
    /// 这里先把值算好，最后用一个事务性写入。
    func loadPDF(_ url: URL) {
        guard let doc = PDFDocument(url: url) else {
            show(.failure, "无法读取该 PDF")
            return
        }

        let sizes: [CGSize] = (0..<doc.pageCount).compactMap { i in
            guard let page = doc.page(at: i) else { return nil }
            let box = page.bounds(for: .mediaBox)
            return CGSize(width: box.width, height: box.height)
        }
        let presets = Array(repeating: PageSizePreset.a4, count: doc.pageCount)
        let hasPages = doc.pageCount > 0

        // 事务性提交：先静默，再一次性发出
        objectWillChange.send()

        document = doc
        documentURL = url
        pageSizes = sizes
        selectedPageIndex = 0
        pagePresets = presets
        selectedPages = hasPages ? [0] : []
        layoutHistory.removeAll()
        thumbnailCache.removeAll()
        if sealConfig.customPages.isEmpty, hasPages {
            sealConfig.customPages = [1]
        }
        // 页数变了，切片方案要按新页数重建
        seamPlan = hasPages
            ? PDFProcessor.makeSeamPlan(pageCount: doc.pageCount, config: sealConfig)
            : nil

        show(.info, "已载入 \(doc.pageCount) 页")
    }

    func openSeal() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "选择"
        panel.message = "选择印章 PNG（建议透明背景、正方形）"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadSeal(url)
    }

    func loadSeal(_ url: URL) {
        guard let image = NSImage(contentsOf: url) else {
            show(.failure, "无法读取该图片")
            return
        }
        sealImage = image
        sealURL = url
        // 导入印章就把骑缝章切片方案算好并冻结，之后预览/导出复用同一份
        rebuildSeamPlan()
        show(.info, "已选择印章")
    }

    // MARK: - 盖章计划（预览与缩略图共用）

    /// 某一页的盖章计划。缩略图与主画布都调用它，保证看到的是同一份结果。
    func strokes(forPage index: Int) -> [PDFProcessor.Stroke] {
        guard let doc = document, doc.pageCount > 0 else { return [] }
        var config = sealConfig
        // 骑缝章不参与位置抖动，引擎内部已处理；这里只保证与导出用同一份切片方案
        let plan = seamPlan ?? resolvedSeamPlan()

        let sizes: [(CGFloat, CGFloat)] = (0..<doc.pageCount).map { i in
            let preset = pagePresets.indices.contains(i) ? pagePresets[i] : .a4
            if let pts = preset.points { return (pts.0, pts.1) }
            if pageSizes.indices.contains(i) { return (pageSizes[i].width, pageSizes[i].height) }
            return (595.28, 841.89)
        }

        let all = PDFProcessor.planStrokes(config: config, pageSizes: sizes, seamPlan: plan)
        return all.filter { $0.pageIndex == index }
    }

    /// 输出页尺寸（pt）
    func outputSize(forPage index: Int) -> CGSize {
        let preset = pagePresets.indices.contains(index) ? pagePresets[index] : .a4
        if let pts = preset.points { return CGSize(width: pts.0, height: pts.1) }
        if pageSizes.indices.contains(index) { return pageSizes[index] }
        return CGSize(width: 595.28, height: 841.89)
    }

    /// 源页内容在输出页里的显示矩形（等比居中）
    func contentRect(forPage index: Int, in pageRect: CGRect) -> CGRect {
        let src = pageSizes.indices.contains(index) ? pageSizes[index] : CGSize(width: 595.28, height: 841.89)
        guard src.width > 0, src.height > 0 else { return pageRect }
        let k = min(pageRect.width / src.width, pageRect.height / src.height)
        let w = src.width * k, h = src.height * k
        return CGRect(x: pageRect.midX - w/2, y: pageRect.midY - h/2, width: w, height: h)
    }

    // MARK: - 设置保存

    /// 保存当前设置到本地。关闭窗口前调用；参数变更时也会自动调用。
    func saveSettings() {
        SettingsStore.saveSealConfig(sealConfig)
        SettingsStore.saveAging(aging)
        SettingsStore.savePagePreset(defaultPagePreset)
    }

    /// 重置为出厂默认：清空本地保存并立即应用默认值。
    func resetSettingsToDefault() {
        SettingsStore.resetAll()
        sealConfig = SealConfig()
        aging = AgingConfig()
        defaultPagePreset = .a4
        seamPlan = nil
        rebuildSeamPlan()
        show(.info, "已恢复默认设置")
    }

    /// 参数变化后延时保存，避免拖动滑杆时每一帧都写盘。
    func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.saveSettings()
            }
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    // MARK: - 骑缝章切片方案

    /// 重新生成切片方案。仅在以下时机调用：
    /// - 导入印章
    /// - 载入 PDF（页数变了）
    /// - 用户显式点「重置切片」
    /// 点击页面、点印章、拖参数都不会触发，避免切片宽度漂移。
    func rebuildSeamPlan() {
        let count = max(document?.pageCount ?? 0, 0)
        guard count > 0 else {
            seamPlan = nil
            return
        }
        seamPlan = PDFProcessor.makeSeamPlan(pageCount: count, config: sealConfig)
    }

    /// 供预览与导出取用；缺失时补算一次并冻结
    func resolvedSeamPlan() -> PDFProcessor.SeamPlan {
        if let seamPlan { return seamPlan }
        let count = max(document?.pageCount ?? 0, 1)
        let plan = PDFProcessor.makeSeamPlan(pageCount: count, config: sealConfig)
        seamPlan = plan
        return plan
    }

    // MARK: - 缩略图缓存

    /// 缩略图缓存，键为「页码 + 尺寸档位」。
    /// 只按页码缓存会导致：侧边栏先请求 84pt 小图，主画布再要 700pt 大图时
    /// 拿到的是小图放大的结果，看起来糊。因此尺寸必须进键。
    private var thumbnailCache: [ThumbnailKey: NSImage] = [:]

    private struct ThumbnailKey: Hashable {
        let page: Int
        /// 目标像素宽，按 16px 取整分档，避免滑杆/缩放产生大量碎缓存
        let bucket: Int
    }

    /// 页面缩略图（带缓存）。侧边栏滚动时避免重复渲染。
    /// 取页面缩略图。
    /// - Parameter maxWidth: 期望显示宽度（pt）。内部按 2 倍图渲染，保证 Retina 清晰。
    func thumbnail(for index: Int, maxWidth: CGFloat) -> NSImage? {
        guard let doc = document, let page = doc.page(at: index) else { return nil }
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0 else { return nil }

        // 按 16px 分档，最多 3 倍超采样
        let targetPixel = max(64, Int((maxWidth * 2) / 16) * 16)
        let bucket = min(4096, targetPixel)
        let key = ThumbnailKey(page: index, bucket: bucket)
        if let cached = thumbnailCache[key] { return cached }

        let scale = min(3.0, CGFloat(bucket) / box.width)
        let image = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale),
                                   for: .mediaBox)
        thumbnailCache[key] = image
        return image
    }

    func clearThumbnailCache() {
        thumbnailCache.removeAll()
    }

    // MARK: - 版面

    /// 当前页的版面预设
    var currentPagePreset: PageSizePreset {
        guard pagePresets.indices.contains(selectedPageIndex) else { return .a4 }
        return pagePresets[selectedPageIndex]
    }

    /// 当前页的最终输出尺寸（pt）。用于预览与说明文字。
    var currentOutputSize: CGSize {
        if let pts = currentPagePreset.points {
            return CGSize(width: pts.0, height: pts.1)
        }
        return currentPageSize
    }

    /// 章的实际物理直径（毫米）
    var sealDiameterMM: CGFloat { sealConfig.sealDiameterMM }

    /// 修改指定页的版面。改动进撤销栈，预览立即生效。
    func setPreset(_ preset: PageSizePreset, for pages: Set<Int>) {
        guard !pages.isEmpty else { return }
        var next = pagePresets
        var changed = false
        for idx in pages where next.indices.contains(idx) {
            if next[idx] != preset {
                next[idx] = preset
                changed = true
            }
        }
        guard changed else { return }
        pushLayoutHistory(pagePresets)
        pagePresets = next
    }

    /// 把选中页统一改成同一版面
    func setPresetForSelection(_ preset: PageSizePreset) {
        setPreset(preset, for: selectedPages)
    }

    /// 撤销上一次版面修改
    func undoLayout() {
        guard let last = layoutHistory.popLast() else { return }
        pagePresets = last
    }

    var canUndoLayout: Bool { !layoutHistory.isEmpty }

    private func pushLayoutHistory(_ snapshot: [PageSizePreset]) {
        layoutHistory.append(snapshot)
        if layoutHistory.count > layoutHistoryLimit {
            layoutHistory.removeFirst(layoutHistory.count - layoutHistoryLimit)
        }
    }

    // MARK: - 选择

    func toggleSelection(of index: Int) {
        guard pagePresets.indices.contains(index) else { return }
        if selectedPages.contains(index) {
            selectedPages.remove(index)
        } else {
            selectedPages.insert(index)
        }
    }

    func selectAllPages() {
        selectedPages = Set(0..<pageCount)
    }

    func clearSelection() {
        selectedPages.removeAll()
    }

    /// 单选第 index 页并让它成为当前预览页
    func selectOnly(_ index: Int) {
        guard pagePresets.indices.contains(index) else { return }
        selectedPages = [index]
        selectedPageIndex = index
    }

    // MARK: - 参数复位

    func resetSealAppearance() {
        sealConfig.jitterPosition = 4
        sealConfig.jitterAngle = 6
        sealConfig.jitterAlpha = 0.08
        sealConfig.jitterColor = 0.12
        sealConfig.textureStrength = 0.25
        sealConfig.seed = 0
    }

    func resetAging() {
        aging = AgingConfig()
    }

    // MARK: - 导出

    func process() {
        guard let nsSeal = sealImage,
              let seal = nsSeal.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let sourceURL = documentURL
        else { return }

        busy = true
        progress = 0
        progressText = "准备中…"

        let config = sealConfig
        let agingConfig = aging
        let presets = pagePresets
        // 导出与预览共用同一份冻结方案
        let plan = resolvedSeamPlan()
        let sourceName = documentName

        // 显式持有弱引用，避免在并发闭包里重复捕获 self
        let weakSelf: StudioModel? = self

        Task.detached(priority: .userInitiated) {
            // 后台自建一份文档实例，不与主线程预览共用：
            // PDFKit 的 PDFDocument / PDFPage 无线程安全保证，
            // 预览画布在主线程读 page(at:) / thumbnail(of:for:)，
            // 后台同时读同一实例属于未定义行为。
            guard let workDocument = PDFDocument(url: sourceURL) else {
                await MainActor.run {
                    guard let model = weakSelf else { return }
                    model.busy = false
                    model.progress = 0
                    model.progressText = ""
                    model.show(.failure, "无法读取该 PDF")
                }
                return
            }

            // 进度节流：只保留最新一次，避免每页都堆一个 Task 造成乱序覆盖
            let gate = ProgressGate()

            let data = PDFProcessor.process(
                document: workDocument,
                seal: seal,
                sealConfig: config,
                aging: agingConfig,
                pagePresets: presets,
                seamPlan: plan,
                progress: { done, all in
                    let ratio = all > 0 ? Double(done) / Double(all) : 0
                    let text = "处理第 \(done) / \(all) 页"
                    // 每 8 页或最后一页推送一次
                    guard gate.shouldEmit(done: done, total: all) else { return }
                    Task { @MainActor in
                        guard let model = weakSelf else { return }
                        model.progress = ratio
                        model.progressText = text
                    }
                }
            )

            await MainActor.run {
                guard let model = weakSelf else { return }
                model.busy = false
                model.progress = 0
                model.progressText = ""
                guard let data else {
                    model.show(.failure, "处理失败")
                    return
                }
                model.save(data, sourceName: sourceName, pageCount: workDocument.pageCount)
            }
        }
    }

    // MARK: - 动效开关

    /// 统一入口：系统要求减弱动态时返回 nil（无动画）。
    /// ObservableObject 不在 View 内，读不到 Environment，这里读 NSWorkspace 的系统偏好。
    func animate(_ preferred: Animation) -> Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : preferred
    }

    private func save(_ data: Data, sourceName: String, pageCount: Int) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(sourceName)_盖章.pdf"
        panel.message = "导出盖章后的 PDF"
        panel.prompt = "导出"
        guard panel.runModal() == .OK, let url = panel.url else {
            show(.info, "已生成，未保存")
            return
        }
        do {
            try data.write(to: url)
            show(.success, "已导出 \(url.lastPathComponent)（\(pageCount) 页）")
        } catch {
            show(.failure, "写入失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 提示

    func show(_ kind: Toast.Kind, _ message: String) {
        let newToast = Toast(kind: kind, message: message)
        // 提示条只做淡入；是否加动效由系统「减弱动态效果」决定
        withAnimation(animate(DS.Motion.gentle)) { toast = newToast }
        // 自动消隐；用 id 判断，避免新提示被旧计时器提前清掉
        let id = newToast.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard let self, self.toast?.id == id else { return }
            withAnimation(self.animate(DS.Motion.standard)) { self.toast = nil }
        }
    }
}

/// 进度推送节流器。只在跨越步进点或到达末页时放行，
/// 避免逐页回调各自启动异步任务造成进度乱序。
final class ProgressGate {
    private var lastEmitted = 0
    private let step: Int

    init(step: Int = 8) {
        self.step = max(1, step)
    }

    func shouldEmit(done: Int, total: Int) -> Bool {
        if done >= total { return true }
        guard done - lastEmitted >= step else { return false }
        lastEmitted = done
        return true
    }
}
