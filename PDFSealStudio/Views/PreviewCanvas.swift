import SwiftUI
import PDFKit
import AppKit
import CoreGraphics

/// 预览画布：显示当前页缩略图，并叠加可拖动的印章虚影。
/// 拖动结束后把位置写回 `sealConfig.basePosition`（归一化，左下原点）。
struct PreviewCanvas: View {
    @ObservedObject var model: StudioModel

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var thumbnail: NSImage?

    private let canvasPadding: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            // 导入后才有版面控制条
            if model.hasDocument {
                LayoutBar(model: model)
            }

            GeometryReader { geo in
                ZStack {
                    background

                    if model.hasDocument {
                        pageStack(in: geo)
                    } else {
                        EmptyStateView(
                            onOpenPDF: { model.openPDF() },
                            onOpenSeal: { model.openSeal() }
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { reloadThumbnail() }
        .onChange(of: model.selectedPageIndex) { _ in reloadThumbnail() }
        .onChange(of: model.documentURL) { _ in reloadThumbnail() }
    }

    // MARK: - 背景

    private var background: some View {
        Color(nsColor: .underPageBackgroundColor)
            .ignoresSafeArea()
    }

    // MARK: - 页面 + 印章

    @ViewBuilder
    private func pageStack(in geo: GeometryProxy) -> some View {
        let available = CGSize(
            width: max(1, geo.size.width - canvasPadding * 2),
            height: max(1, geo.size.height - canvasPadding * 2)
        )
        // 按最终输出版面排版，改版面后画布立刻变成新比例
        let pageRect = fittedRect(pageSize: model.currentOutputSize, in: available)

        ZStack(alignment: .topLeading) {
            // 纸张：白底 + 源页内容按等比居中（与导出的 layout 一致）
            ZStack(alignment: .center) {
                Color.white

                if let thumb = thumbnail {
                    let content = contentRect(in: pageRect)
                    Image(nsImage: thumb)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: content.width, height: content.height)
                        .position(x: content.midX, y: content.midY)
                }
            }
            .frame(width: pageRect.width, height: pageRect.height)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
                    .strokeBorder(DS.hairline.opacity(0.7), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.16), radius: 14, x: 0, y: 6)

            // 印章虚影 + 拖拽
            if model.hasSeal {
                sealOverlay(in: pageRect)
            }

            // 顶部页码悬浮标签
            pageBadge
                .padding(DS.Space.s)
        }
        .frame(width: pageRect.width, height: pageRect.height)
        .position(x: geo.size.width / 2, y: geo.size.height / 2)
    }

    /// 印章在画布上的显示层
    private func sealOverlay(in pageRect: CGRect) -> some View {
        // 章在纸上的物理直径固定，换算到画布：mm → pt → 画布像素
        let ptPerMM: CGFloat = 72.0 / 25.4
        let pagePt = model.currentOutputSize
        let canvasPerPt = pagePt.width > 0 ? pageRect.width / pagePt.width : 1
        let side = model.sealConfig.sealDiameterMM * ptPerMM * canvasPerPt
        let center = sealCenter(in: pageRect, side: side)

        return Group {
            if let seal = model.sealImage {
                Image(nsImage: seal)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: side, height: side)
                    .opacity(0.92)
                    .rotationEffect(.degrees(sealPreviewAngle))
                    .shadow(color: .black.opacity(0.12), radius: 3, x: 0, y: 1)
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.s)
                            .strokeBorder(
                                Color.accentColor.opacity(isDragging ? 0.9 : 0.0),
                                style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                            )
                    )
                    .scaleEffect(isDragging ? 1.04 : 1.0)
                    .position(center)
                    .gesture(
                        // 拖拽是高频交互，不加动画（HIG：应用中通常不给高频交互加动效）
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                isDragging = true
                                dragOffset = value.translation
                            }
                            .onEnded { _ in
                                commitDrag(pageRect: pageRect, side: side)
                                isDragging = false
                                dragOffset = .zero
                            }
                    )
                    .help("拖动调整印章位置")
                    .accessibilityElement()
                    .accessibilityLabel(Text("印章预览"))
                    .accessibilityHint(Text("可拖动调整位置；也可以在右侧参数面板用水平 X、垂直 Y 滑杆或方位预设调整"))
                    .accessibilityValue(Text("水平 \(Int(model.sealConfig.basePosition.x * 100)) %，垂直 \(Int(model.sealConfig.basePosition.y * 100)) %"))
            }
        }
    }

    /// 印章中心点（画布坐标）
    private func sealCenter(in pageRect: CGRect, side: CGFloat) -> CGPoint {
        let x = pageRect.minX + pageRect.width * model.sealConfig.basePosition.x
        // 配置用左下原点；画布是左上原点，需翻转
        let y = pageRect.minY + pageRect.height * (1 - model.sealConfig.basePosition.y)
        return CGPoint(x: x + dragOffset.width, y: y + dragOffset.height)
    }

    /// 拖拽结束：把画布坐标换算回归一化坐标并夹紧，保证章不出页
    private func commitDrag(pageRect: CGRect, side: CGFloat) {
        guard pageRect.width > 0, pageRect.height > 0 else { return }
        let center = sealCenter(in: pageRect, side: side)
        let nx = (center.x - pageRect.minX) / pageRect.width
        let ny = 1 - (center.y - pageRect.minY) / pageRect.height

        // 留出半个章的边距，避免章有一半跑到纸外
        let marginX = side / 2 / pageRect.width
        let marginY = side / 2 / pageRect.height

        model.sealConfig.basePosition = CGPoint(
            x: min(max(nx, marginX), 1 - marginX),
            y: min(max(ny, marginY), 1 - marginY)
        )
    }

    /// 预览角度：只体现抖动上限，让人看到设置的实际影响
    private var sealPreviewAngle: Double {
        // 静态预览用抖动幅度的一半，避免看起来乱转
        -Double(model.sealConfig.jitterAngle) * 0.5
    }

    // MARK: - 页码标签

    private var pageBadge: some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: "doc.text")
                .font(.system(size: 9, weight: .semibold))
            Text("第 \(model.selectedPageIndex + 1) / \(max(model.pageCount, 1)) 页")
                .font(DS.Typography.numeric)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, DS.Space.xs)
        .background(.regularMaterial, in: Capsule())
        .accessibilityLabel(Text("当前预览第 \(model.selectedPageIndex + 1) 页，共 \(model.pageCount) 页"))
    }

    /// 源页内容在输出页里的显示矩形：等比缩放后居中，与引擎的 PageLayout 同算法。
    private func contentRect(in pageRect: CGRect) -> CGRect {
        let src = model.currentPageSize
        guard src.width > 0, src.height > 0 else { return pageRect }
        let scale = min(pageRect.width / src.width, pageRect.height / src.height)
        let w = src.width * scale
        let h = src.height * scale
        return CGRect(x: pageRect.midX - w / 2, y: pageRect.midY - h / 2, width: w, height: h)
    }

    // MARK: - 尺寸换算

    private func fittedRect(pageSize: CGSize, in available: CGSize) -> CGRect {
        guard pageSize.width > 0, pageSize.height > 0 else {
            return CGRect(origin: .zero, size: available)
        }
        let scale = min(available.width / pageSize.width, available.height / pageSize.height)
        let w = pageSize.width * scale
        let h = pageSize.height * scale
        return CGRect(x: 0, y: 0, width: w, height: h)
    }

    private func reloadThumbnail() {
        guard let doc = model.document,
              let page = doc.page(at: model.selectedPageIndex)
        else {
            thumbnail = nil
            return
        }
        let box = page.bounds(for: .mediaBox)
        // 2x 保证 Retina 下清晰；上限避免超大页面占内存
        let maxPixel: CGFloat = 2200
        let scale = min(2.0, maxPixel / max(box.width, box.height))
        let target = CGSize(width: box.width * scale, height: box.height * scale)
        thumbnail = page.thumbnail(of: target, for: .mediaBox)
    }
}

// MARK: - 空状态

/// 空状态：说明这个应用做什么，并给出下一步动作。
struct EmptyStateView: View {
    var onOpenPDF: (() -> Void)?
    var onOpenSeal: (() -> Void)?

    var body: some View {
        VStack(spacing: DS.Space.l) {
            Image(systemName: "doc.text.image")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.tertiary)

            VStack(spacing: DS.Space.xs) {
                Text("还没有打开文档")
                    .font(DS.Typography.title)
                Text("选择一个 PDF 和一印章 PNG，即可在这里预览盖章效果。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            HStack(spacing: DS.Space.s) {
                if let onOpenPDF {
                    Button("打开 PDF", action: onOpenPDF)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                }
                if let onOpenSeal {
                    Button("选择印章", action: onOpenSeal)
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                }
            }
        }
        .padding(DS.Space.xxl)
    }
}
