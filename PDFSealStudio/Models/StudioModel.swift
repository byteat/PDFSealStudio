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
              let seal = nsSeal.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return }
        // 只取页数用于进度与命名；真正的绘制在后台用新打开的实例完成
        guard let doc = document else { return }

        busy = true
        progress = 0
        progressText = "准备中…"

        let config = sealConfig
        let agingConfig = aging
        let size = pageSize
        let total = doc.pageCount
        let sourceURL = documentURL
        let sourceName = documentName

        // 显式捕获弱引用到局部常量，避免在并发闭包里重复引用捕获变量 self
        let weakSelf = self
        Task.detached(priority: .userInitiated) {
            // 后台单独打开一份 PDFDocument，不与主线程上的预览共用同一个实例：
            // 预览画布在主线程读取 doc.page(at:) 生成缩略图，若后台同时绘制同一实例，
            // 会形成跨线程访问。这里按 URL 重开一份，读完即释放。
            let workDocument: PDFDocument?
            if let sourceURL {
                workDocument = PDFDocument(url: sourceURL)
            } else {
                workDocument = nil
            }

            let data = workDocument.map {
                PDFProcessor.process(
                    document: $0,
                    seal: seal,
                    sealConfig: config,
                    aging: agingConfig,
                    pageSize: size,
                    progress: { done, all in
                        Task { @MainActor in
                            guard let model = weakSelf else { return }
                            model.progress = all > 0 ? Double(done) / Double(all) : 0
                            model.progressText = "处理第 \(done) / \(all) 页"
                        }
                    }
                )
            } ?? nil

            await MainActor.run {
                guard let model = weakSelf else { return }
                model.busy = false
                model.progress = 0
                model.progressText = ""
                guard let data else {
                    model.show(.failure, "处理失败")
                    return
                }
                model.save(data, sourceName: sourceName, pageCount: total)
            }
        }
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
        withAnimation(DS.Motion.gentle) { toast = newToast }
        // 自动消隐；用 id 判断，避免新提示被旧计时器提前清掉
        let id = newToast.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard let self, self.toast?.id == id else { return }
            withAnimation(DS.Motion.standard) { self.toast = nil }
        }
    }
}
