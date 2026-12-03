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

    @Published var sealConfig = SealConfig()
    @Published var aging = AgingConfig()
    @Published var pageSize: PageSizePreset = .a4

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

    func loadPDF(_ url: URL) {
        guard let doc = PDFDocument(url: url) else {
            show(.failure, "无法读取该 PDF")
            return
        }
        document = doc
        documentURL = url
        pageSizes = (0..<doc.pageCount).compactMap { i in
            guard let page = doc.page(at: i) else { return nil }
            let box = page.bounds(for: .mediaBox)
            return CGSize(width: box.width, height: box.height)
        }
        selectedPageIndex = 0
        // 自定义页默认选中封面，避免用户还要手动输页码
        if sealConfig.customPages.isEmpty, doc.pageCount > 0 {
            sealConfig.customPages = [1]
        }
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
        show(.info, "已选择印章")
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
        let size = pageSize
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
                pageSize: size,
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
