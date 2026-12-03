import SwiftUI
import PDFKit
import AppKit
import CoreGraphics

/// 预览区：左侧页面缩略图栏 + 右侧当前页画布。
/// 参照系统「预览」App：缩略图竖向排列可滚动，点选切换当前页。
///
/// 画布上的章与做旧效果都来自同一套参数，改参数即时反映：
/// - 章：位置、角度、浓淡、磨损按当前 `SealConfig` 实时重绘；
/// - 做旧：整页套一遍与导出相同的滤镜链（见 `AgingPreview`）。
struct PreviewCanvas: View {
    @ObservedObject var model: StudioModel

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    /// 骑缝章拖动开始时记录的 basePosition.y。
    /// 拖动过程中用「起点 + 位移」换算，而不是拿 translation 当绝对位置，
    /// 否则每帧都会以当前值重新起算，章跟不上鼠标。
    @State private var seamDragStartY: CGFloat?

    private let canvasPadding: CGFloat = 24

    var body: some View {
        VStack(spacing: 0) {
            if model.hasDocument {
                LayoutBar(model: model)
            }

            HStack(spacing: 0) {
                if model.hasDocument {
                    ThumbnailStrip(model: model)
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
        }
    }

    // MARK: - 背景

    private var background: some View {
        Color(nsColor: .underPageBackgroundColor).ignoresSafeArea()
    }

    // MARK: - 页面 + 章

    @ViewBuilder
    private func pageStack(in geo: GeometryProxy) -> some View {
        let available = CGSize(
            width: max(1, geo.size.width - canvasPadding * 2),
            height: max(1, geo.size.height - canvasPadding * 2)
        )
        let pageRect = fittedRect(pageSize: model.currentOutputSize, in: available)

        ZStack(alignment: .topLeading) {
            paperView(pageRect: pageRect)
            if model.hasSeal {
                sealOverlay(in: pageRect)
            }
            pageBadge.padding(DS.Space.s)
        }
        .frame(width: pageRect.width, height: pageRect.height)
        .position(x: geo.size.width / 2, y: geo.size.height / 2)
    }

    /// 纸张：白底 + 源页内容居中 + 做旧滤镜
    private func paperView(pageRect: CGRect) -> some View {
        ZStack {
            Color.white

            // 按「源内容实际显示宽度」取图，而不是纸张宽度：
            // 版面放大到 A4 时内容区比纸张窄，按纸张宽度取会得到偏大的图再被压缩，发糊。
            // 同时用 .fit 保持比例，不拉伸。
            let content = contentRect(in: pageRect)
            if let thumb = model.thumbnail(for: model.selectedPageIndex, maxWidth: content.width) {
                Image(nsImage: thumb)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: content.width, height: content.height)
                    .position(x: content.midX, y: content.midY)
            }
        }
        .frame(width: pageRect.width, height: pageRect.height)
        // 做旧效果套在整页上，与导出时的顺序一致（章先盖，再整体做旧）
        .modifier(AgingPreview(aging: model.aging, canvasSize: pageRect.size))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
                .strokeBorder(DS.hairline.opacity(0.7), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.16), radius: 14, x: 0, y: 6)
    }

    /// 印章层。
    ///
    /// 关键：位置与尺寸不再由预览自己算，而是直接调用引擎的 `PDFProcessor.planStrokes`。
    /// 这样骑缝章、所有页、自选页、首页等任何一种范围，预览与导出必然一致，
    /// 不会出现「选了骑缝章但预览没变化」。
    @ViewBuilder
    private func sealOverlay(in pageRect: CGRect) -> some View {
        if let seal = model.sealImage {
            let strokes = plannedStrokesOnCurrentPage()

            // 骑缝章在单页上可能只是一条窄带；普通章是整枚。
            ForEach(Array(strokes.enumerated()), id: \.offset) { _, stroke in
                sealImage(seal, stroke: stroke, in: pageRect)
            }
        }
    }

    /// 当前页的盖章计划（画布坐标，左上原点）
    private func plannedStrokesOnCurrentPage() -> [SealStrokeOnCanvas] {
        let pagePt = model.currentOutputSize
        guard pagePt.width > 0, pagePt.height > 0 else { return [] }

        // 用与导出相同的页尺寸序列规划，保证随机序列一致
        let sizes: [(CGFloat, CGFloat)] = (0..<max(model.pageCount, 1)).map { idx in
            let preset = model.pagePresets.indices.contains(idx) ? model.pagePresets[idx] : .a4
            if let pts = preset.points { return (pts.0, pts.1) }
            if model.pageSizes.indices.contains(idx) {
                return (model.pageSizes[idx].width, model.pageSizes[idx].height)
            }
            return (pagePt.width, pagePt.height)
        }

        var config = model.sealConfig
        // 拖动过程中先不改配置，只做视觉偏移
        // 传入冻结的切片方案：点击页面/印章不会重算切片宽度
        let plan = model.seamPlan ?? model.resolvedSeamPlan()
        let strokes = PDFProcessor.planStrokes(config: config, pageSizes: sizes, seamPlan: plan)
        return strokes
            .filter { $0.pageIndex == model.selectedPageIndex }
            .map { SealStrokeOnCanvas(rect: $0.rect, clip: $0.clip) }
    }

    private func sealImage(_ seal: NSImage,
                           stroke: SealStrokeOnCanvas,
                           in pageRect: CGRect) -> some View {
        // pt → 画布像素
        let pagePt = model.currentOutputSize
        let k = pagePt.width > 0 ? pageRect.width / pagePt.width : 1

        // 引擎坐标是左下原点，画布是左上原点
        let full = CGRect(x: pageRect.minX + stroke.rect.minX * k,
                          y: pageRect.minY + (pagePt.height - stroke.rect.maxY) * k,
                          width: stroke.rect.width * k,
                          height: stroke.rect.height * k)

        // 拖拽只作用于「普通整章」，骑缝章不跟随拖动
        let isSeam = stroke.clip != nil
        let offseted = isSeam ? full : full.offsetBy(dx: dragOffset.width, dy: dragOffset.height)

        let view = Image(nsImage: seal)
            .resizable()
            .interpolation(.high)
            .frame(width: offseted.width, height: offseted.height)
            .opacity(previewAlpha)
            // 骑缝章不旋转：旋转会让切条拼不回整圆，与导出行为保持一致
            .rotationEffect(.degrees(isSeam ? 0 : -Double(model.sealConfig.jitterAngle) * 0.5))
            .mask(wearMask(side: offseted.width))
            .shadow(color: .black.opacity(0.12), radius: isSeam ? 0 : 3, x: 0, y: isSeam ? 0 : 1)
            .position(x: offseted.midX, y: offseted.midY)

        if isSeam, let clip = stroke.clip {
            // 骑缝章：只显示本页那一条
            let clipCanvas = CGRect(x: pageRect.minX + clip.minX * k,
                                    y: pageRect.minY + (pagePt.height - clip.maxY) * k,
                                    width: clip.width * k,
                                    height: clip.height * k)
            return AnyView(
                view
                    .frame(width: pageRect.width, height: pageRect.height, alignment: .topLeading)
                    .clipped()
                    .mask(alignment: .topLeading) {
                        Rectangle()
                            .frame(width: clipCanvas.width, height: clipCanvas.height)
                            .offset(x: clipCanvas.minX - pageRect.minX,
                                    y: clipCanvas.minY - pageRect.minY)
                    }
                    // 骑缝章只允许纵向拖动：横向固定贴页边。
                    // 用「按下时的 Y + 位移 / 页高」换算，章跟随鼠标；画布 y 向下，配置 y 向上，故取负。
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                // 首次回调记录起点，之后一直基于同一起点换算
                                let startY = seamDragStartY
                                    ?? model.sealConfig.basePosition.y
                                if seamDragStartY == nil { seamDragStartY = startY }

                                let delta = -value.translation.height / max(pageRect.height, 1)
                                let ny = startY + delta
                                let margin = stampHalfHeightRatio(in: pageRect, stroke: stroke)
                                model.sealConfig.basePosition.y = min(max(ny, margin), 1 - margin)
                            }
                            .onEnded { _ in
                                seamDragStartY = nil
                            }
                    )
                    .help("上下拖动调整骑缝章纵向位置（横向固定贴页边）")
            )
        }

        return AnyView(
            view
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            isDragging = true
                            dragOffset = value.translation
                        }
                        .onEnded { _ in
                            commitDrag(pageRect: pageRect, side: offseted.width)
                            isDragging = false
                            dragOffset = .zero
                        }
                )
                .help("拖动调整印章位置")
        )
    }

    /// 骑缝章在纵向被夹紧时需要的边距比例（半个章高 / 页高）。
    /// 保证拖动时章不会有一半跑出纸外。
    private func stampHalfHeightRatio(in pageRect: CGRect, stroke: SealStrokeOnCanvas) -> CGFloat {
        let pagePt = model.currentOutputSize
        guard pagePt.height > 0 else { return 0.05 }
        return min(0.45, (stroke.rect.height / 2) / pagePt.height)
    }

    /// 预览用浓淡：以 0.92 为基准，叠加抖动幅度
    private var previewAlpha: Double {
        let base = 0.92
        let jitter = Double(model.sealConfig.jitterAlpha)
        return max(0.15, min(1.0, base - jitter * 0.5))
    }

    /// 预览用磨损遮罩：用固定种子的斑点近似导出效果
    @ViewBuilder
    private func wearMask(side: CGFloat) -> some View {
        let strength = model.sealConfig.textureStrength
        if strength <= 0.001 {
            Rectangle().fill(.white)
        } else {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                // 固定伪随机，保证预览稳定不闪
                var seed: UInt64 = 0x9E3779B97F4A7C15
                func rnd() -> CGFloat {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return CGFloat((seed >> 33) % 10000) / 10000
                }
                let coverage = min(0.35, 0.10 * strength)
                let spotArea = CGFloat.pi * pow(CGFloat(1.6), 2)
                let count = max(1, Int(size.width * size.height * coverage / spotArea))
                var path = Path()
                for _ in 0..<count {
                    let x = rnd() * size.width
                    let y = rnd() * size.height
                    let r = 0.6 + rnd() * 1.8
                    path.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                }
                context.blendMode = .destinationOut
                context.fill(path, with: .color(.black))
            }
        }
    }

    // MARK: - 几何

    /// 章在画布上的边长：物理毫米 → pt → 画布像素
    private func sealSide(in pageRect: CGRect) -> CGFloat {
        let ptPerMM: CGFloat = 72.0 / 25.4
        let pagePt = model.currentOutputSize
        let canvasPerPt = pagePt.width > 0 ? pageRect.width / pagePt.width : 1
        return model.sealConfig.sealDiameterMM * ptPerMM * canvasPerPt
    }

    private func sealCenter(in pageRect: CGRect, side: CGFloat) -> CGPoint {
        let x = pageRect.minX + pageRect.width * model.sealConfig.basePosition.x
        // 配置用左下原点；画布是左上原点，需翻转
        let y = pageRect.minY + pageRect.height * (1 - model.sealConfig.basePosition.y)
        return CGPoint(x: x + dragOffset.width, y: y + dragOffset.height)
    }

    private func commitDrag(pageRect: CGRect, side: CGFloat) {
        guard pageRect.width > 0, pageRect.height > 0 else { return }
        let center = sealCenter(in: pageRect, side: side)
        let nx = (center.x - pageRect.minX) / pageRect.width
        let ny = 1 - (center.y - pageRect.minY) / pageRect.height
        let marginX = side / 2 / pageRect.width
        let marginY = side / 2 / pageRect.height
        model.sealConfig.basePosition = CGPoint(
            x: min(max(nx, marginX), 1 - marginX),
            y: min(max(ny, marginY), 1 - marginY)
        )
    }

    private func contentRect(in pageRect: CGRect) -> CGRect {
        let src = model.currentPageSize
        guard src.width > 0, src.height > 0 else { return pageRect }
        let scale = min(pageRect.width / src.width, pageRect.height / src.height)
        let w = src.width * scale
        let h = src.height * scale
        return CGRect(x: pageRect.midX - w / 2, y: pageRect.midY - h / 2, width: w, height: h)
    }

    private func fittedRect(pageSize: CGSize, in available: CGSize) -> CGRect {
        guard pageSize.width > 0, pageSize.height > 0 else {
            return CGRect(origin: .zero, size: available)
        }
        let scale = min(available.width / pageSize.width, available.height / pageSize.height)
        let w = pageSize.width * scale
        let h = pageSize.height * scale
        return CGRect(x: 0, y: 0, width: w, height: h)
    }

    // MARK: - 页码角标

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
}

// MARK: - 做旧预览

/// 用 Core Image 的等效滤镜链把做旧效果套到预览上，参数与导出保持一致：
/// 去饱和 → 泛黄 → 失焦 → 暗角。
struct AgingPreview: ViewModifier {
    let aging: AgingConfig
    let canvasSize: CGSize

    func body(content: Content) -> some View {
        if aging.enabled {
            content
                .saturation(max(0, 1 - Double(aging.desaturate)))
                .blur(radius: Double(aging.blur) * 1.2, opaque: false)
                .overlay(sepiaOverlay)
                .overlay(vignetteOverlay)
        } else {
            content
        }
    }

    /// 泛黄：暖色叠加，强度按 sepia
    private var sepiaOverlay: some View {
        Color(red: 0.72, green: 0.53, blue: 0.24)
            .opacity(Double(aging.sepia) * 0.42)
            .blendMode(.multiply)
            .allowsHitTesting(false)
    }

    /// 暗角：径向渐变，中心透明
    private var vignetteOverlay: some View {
        RadialGradient(
            gradient: Gradient(colors: [
                .clear,
                .black.opacity(Double(aging.vignette) * 0.55),
            ]),
            center: .center,
            startRadius: min(canvasSize.width, canvasSize.height) * 0.28,
            endRadius: max(canvasSize.width, canvasSize.height) * 0.72
        )
        .allowsHitTesting(false)
    }
}

// MARK: - 空状态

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
                }
                if let onOpenSeal {
                    Button("选择印章", action: onOpenSeal)
                        .buttonStyle(.bordered)
                }
            }
        }
        .padding(DS.Space.xxl)
    }
}

/// 预览用的单条盖章记录（引擎坐标，pt，左下原点）
private struct SealStrokeOnCanvas {
    let rect: CGRect
    let clip: CGRect?
}
