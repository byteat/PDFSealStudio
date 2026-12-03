import Foundation
import AppKit
import PDFKit
import CoreGraphics
import CoreImage

/// PDF 处理引擎：盖章 + 做旧。
/// 方案：逐页把「原页内容 → 章 → 做旧滤镜」按顺序绘制进一张位图，
/// 再把所有位图组装成新 PDF。这样：
///   1. 章是页面内容的一部分，任何阅读器都能显示，不依赖 annotation 支持；
///   2. 做旧作用在合成后的整页上，已盖的章会一起被做旧，视觉一致；
///   3. 统一页面尺寸时可一步完成缩放。
enum PDFProcessor {

    struct Stroke {
        var pageIndex: Int
        var rect: CGRect          // 目标页坐标（左下原点，pt）
        var variation: SealRenderer.Variation
        /// 只画出这块区域内的部分。骑缝章用它限定「本页实际能盖到的那一条」，
        /// 为 nil 时按整页裁切（普通整章）。
        var clip: CGRect?
    }

    /// 单页的输出版面与内容摆放。
    /// 版面尺寸与渲染倍率是两件事：版面决定 PDF 页的 pt 尺寸，
    /// 倍率只决定栅格化精度，不改变输出页尺寸。
    struct PageLayout {
        /// 输出页尺寸（pt）
        var pageSize: CGSize
        /// 源页内容在输出页中的绘制矩形（已按等比缩放并居中）
        var contentRect: CGRect
        /// 栅格化倍率
        var renderScale: CGFloat
    }

    /// 毫米 → 点。PDF 用 72 pt = 1 英寸，1 英寸 = 25.4 mm。
    static let pointsPerMillimeter: CGFloat = 72.0 / 25.4

    /// 依据版面预设与源页尺寸，算出输出页尺寸与内容矩形。
    /// 等比缩放后居中留白；不裁切，避免丢内容。
    static func layout(sourceSize: CGSize, target: CGSize?) -> PageLayout {
        guard let target, target.width > 0, target.height > 0,
              sourceSize.width > 0, sourceSize.height > 0 else {
            // 保持原尺寸
            return PageLayout(pageSize: sourceSize,
                              contentRect: CGRect(origin: .zero, size: sourceSize),
                              renderScale: 2)
        }
        let scale = min(target.width / sourceSize.width, target.height / sourceSize.height)
        let content = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        let origin = CGPoint(x: (target.width - content.width) / 2,
                             y: (target.height - content.height) / 2)
        return PageLayout(pageSize: target,
                          contentRect: CGRect(origin: origin, size: content),
                          renderScale: 2)
    }

    // MARK: - 规划盖章位置

    static func planStrokes(config: SealConfig, pageSizes: [(CGFloat, CGFloat)]) -> [Stroke] {
        guard !pageSizes.isEmpty else { return [] }
        var rng = SealRenderer.RNG(seed: config.seed)
        switch config.scope {
        case .all:
            return (0..<pageSizes.count).map { makeStroke($0, pageSizes[$0], config, &rng) }
        case .first:
            return [makeStroke(0, pageSizes[0], config, &rng)]
        case .custom:
            return config.customPages
                .filter { $0 >= 1 && $0 <= pageSizes.count }
                .map { makeStroke($0 - 1, pageSizes[$0 - 1], config, &rng) }
        case .seam:
            return planSeam(config, pageSizes, &rng)
        }
    }

    private static func makeStroke(_ page: Int, _ size: (CGFloat, CGFloat),
                                   _ config: SealConfig, _ rng: inout SealRenderer.RNG) -> Stroke {
        let (w, h) = size
        // 章宽取绝对毫米换算出的点值，不随页面宽度变化
        let stampW = config.sealDiameterMM * pointsPerMillimeter
        let cx = w * config.basePosition.x + rng.next(-Double(config.jitterPosition)...Double(config.jitterPosition))
        let cy = h * config.basePosition.y + rng.next(-Double(config.jitterPosition)...Double(config.jitterPosition))
        let rect = CGRect(x: cx - stampW / 2, y: cy - stampW / 2, width: stampW, height: stampW)
        return Stroke(pageIndex: page, rect: rect,
                      variation: SealRenderer.makeVariation(config: config, rng: &rng, targetSize: rect.size),
                      clip: nil)
    }

    /// 骑缝章：一枚章按组内页数横向切成 N 条，沿装订边跨页分布。
    ///
    /// 每页的绘制方式：
    /// - 章整体按「本页所属的那一条」水平平移到装订边上，让该条正好落在纸内；
    /// - 同时用 `clip` 限定只画本页那一条的矩形，页外部分不绘制。
    ///
    /// 这样跨页拼接后，整枚章才是连续的；单看一页只露出自己那一条，
    /// 不会被裁成越来越大的残片。
    ///
    /// 超过 `seamPagesPerStamp`（默认 10）页自动分多组，组间纵向错开。
    /// 首尾页额外补一枚小章迹，保证装订边首尾都有章迹。
    private static func planSeam(_ config: SealConfig, _ pageSizes: [(CGFloat, CGFloat)],
                                 _ rng: inout SealRenderer.RNG) -> [Stroke] {
        let n = pageSizes.count
        guard n > 0 else { return [] }
        let groupSize = max(2, config.seamPagesPerStamp)
        let groups = (n + groupSize - 1) / groupSize
        let stampW = config.sealDiameterMM * pointsPerMillimeter
        var out: [Stroke] = []

        // 多组骑缝章的排布：
        // - 横向：各组都贴装订边，因此相邻两枚章在水平方向有重叠（真实骑缝章如此）；
        // - 纵向：按章高依次往下排，保证相邻两组不纵向重叠。
        // 组数超过一页纵向能容纳的数量时，从页顶重新起排并加大横向内缩，避免完全重合。
        let firstH = pageSizes[0].1
        let verticalPitch = stampW * 1.02          // 略大于章高，留一道缝
        let usableH = max(stampW, firstH * 0.86)
        let perColumn = max(1, Int(usableH / verticalPitch))
        let topY = firstH * 0.5 + usableH / 2      // 第一列的章中心起点
        let layerInset = stampW * 0.55             // 叠层时向内让开，露出下面那枚

        for g in 0..<groups {
            let start = g * groupSize
            let end = min(n - 1, start + groupSize - 1)
            let pages = end - start + 1

            // 真实骑缝章：每页露出的宽度并不相等（装订时各页错位大小不同）。
            // 这里按权重分配整枚章宽：权重随机但有界，总和归一化到 1，
            // 因此跨页拼起来仍是完整的一枚章，只是各页宽窄不一。
            let weights = sliceWeights(count: pages, rng: &rng)
            // 各页切片的累计边界（0...stampW）。权重和为 1，必须乘以章宽才是 pt。
            var edges: [CGFloat] = [0]
            var acc: CGFloat = 0
            for wt in weights {
                acc += wt * stampW
                edges.append(acc)
            }
            edges[edges.count - 1] = stampW

            // 第几列、该列第几个
            let column = g / perColumn
            let row = g % perColumn
            // 向下排：越靠后的组越靠下
            let centerY = topY - CGFloat(row) * verticalPitch
            // 换列时横向内缩，避免与前几列完全重叠
            let inward = CGFloat(column) * layerInset

            // 整组共享同一份抖动与变化参数：
            // 骑缝章是「一枚章跨页切开」，每页各自随机会让跨页拼不回去。
            let groupJitter = rng.next(-Double(config.jitterPosition)...Double(config.jitterPosition))
            let groupVariation = SealRenderer.makeVariation(config: config, rng: &rng,
                                                            targetSize: CGSize(width: stampW, height: stampW))

            for page in start...end {
                let (w, h) = pageSizes[page]
                let local = page - start
                let inset = w * 0.01
                let jitter = groupJitter

                // 本页那一条的宽度（不均匀）
                let sliceW = edges[local + 1] - edges[local]

                // 装订边内侧的起点（纸内一侧），叠层时再往里让一点
                let baseEdgeX = config.bindingEdge == .right ? w - inset : inset
                let edgeX = config.bindingEdge == .right ? baseEdgeX - inward : baseEdgeX + inward
                // 本页那一条在纸上的矩形
                let sliceLeft = config.bindingEdge == .right
                    ? edgeX - sliceW
                    : edgeX
                // 纵向位置按组排布；不同页高不一致时以本页为准做夹紧
                let rawY = centerY - stampW / 2 + jitter
                let y = min(max(rawY, inset), max(inset, h - stampW - inset))

                // 章整体位置：让本页那一条落到 sliceLeft 上
                // 右侧装订：第 local 条在整章内从右往左数
                // 整枚章的位置：让 edges[local]..edges[local+1] 这一段正好落在 sliceLeft
                // 右侧装订时章从右往左铺，因此用「剩余宽度」对齐
                let fullLeft: CGFloat
                if config.bindingEdge == .right {
                    fullLeft = sliceLeft - (stampW - edges[local + 1])
                } else {
                    fullLeft = sliceLeft - edges[local]
                }

                let strokeRect = CGRect(x: fullLeft, y: y, width: stampW, height: stampW)
                let clipRect = CGRect(x: sliceLeft, y: y, width: sliceW, height: stampW)

                out.append(Stroke(pageIndex: page,
                                  rect: strokeRect,
                                  variation: groupVariation,
                                  clip: clipRect))
            }
        }

        // 首尾页各补一枚小章迹（完整小章，不需要切片裁切）
        let smallW = stampW * 0.3
        for idx in Set([0, n - 1]) {
            let (w, h) = pageSizes[idx]
            let rect = CGRect(x: w * 0.5 - smallW / 2, y: h * 0.12 - smallW / 2,
                              width: smallW, height: smallW)
            out.append(Stroke(pageIndex: idx,
                              rect: rect,
                              variation: SealRenderer.makeVariation(config: config, rng: &rng,
                                                                    targetSize: rect.size),
                              clip: nil))
        }
        return out
    }

    /// 生成一组归一化权重，总和为 1，但各值不相等。
    ///
    /// 为什么不用均分：真实骑缝章是手工折页后盖的，各页被切到的宽度
    /// 本来就有大有小。均分会让成品显得像机器切片。
    ///
    /// 做法：在均值上乘一个对称的小扰动，再一次性归一化。
    /// 不用「夹紧后再归一化」，那样会反复放大偏差，出现一页占掉 99% 的情况。
    /// - Parameter spread: 扰动幅度，0.35 表示单页宽度在均值的 0.65–1.35 倍之间
    private static func sliceWeights(count: Int, rng: inout SealRenderer.RNG,
                                     spread: CGFloat = 0.35) -> [CGFloat] {
        guard count > 1 else { return [1] }
        var raw: [CGFloat] = []
        raw.reserveCapacity(count)
        for _ in 0..<count {
            // rng.next 返回 [lo, hi] 区间内的值，这里取 [-spread, +spread]
            let jitter = rng.next(-Double(spread)...Double(spread))
            raw.append(max(0.05, 1 + jitter))
        }
        let sum = raw.reduce(0, +)
        guard sum > 0 else { return Array(repeating: 1 / CGFloat(count), count: count) }
        return raw.map { $0 / sum }
    }

    // MARK: - 执行

    /// 处理整份文档，返回新 PDF 数据。
    /// - Parameter pagePresets: 每页的版面预设，下标对应页序号；缺失项按保持原尺寸处理。
    static func process(document: PDFDocument, seal: CGImage, sealConfig: SealConfig,
                        aging: AgingConfig, pagePresets: [PageSizePreset],
                        progress: ((Int, Int) -> Void)? = nil) -> Data? {
        let sourceSizes: [(CGFloat, CGFloat)] = (0..<document.pageCount).compactMap { i in
            guard let p = document.page(at: i) else { return nil }
            let b = p.bounds(for: .mediaBox)
            return (b.width, b.height)
        }

        // 每页的目标版面
        let targets: [CGSize] = sourceSizes.enumerated().map { idx, src in
            let preset = pagePresets.indices.contains(idx) ? pagePresets[idx] : .matchSource
            if let pts = preset.points {
                return CGSize(width: pts.0, height: pts.1)
            }
            return CGSize(width: src.0, height: src.1)
        }

        // 盖章位置按「最终版面」规划，章宽用绝对毫米值，与版面无关
        let strokes = planStrokes(config: sealConfig,
                                  pageSizes: targets.map { ($0.width, $0.height) })

        let out = PDFDocument()
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            let srcBounds = page.bounds(for: .mediaBox)
            let layout = layout(sourceSize: srcBounds.size, target: targets.indices.contains(i) ? targets[i] : nil)

            guard let cg = renderPage(page, source: srcBounds, layout: layout,
                                      seal: seal, strokes: strokes.filter { $0.pageIndex == i },
                                      aging: aging) else { continue }

            // 关键：位图是 (pageSize * renderScale) 像素，必须按 pageSize 输出，
            // 否则 PDFPage(image:) 会按 1px = 1pt 解释，页面被放大 renderScale 倍。
            guard let newPage = makePage(from: cg, pointSize: layout.pageSize) else { continue }
            out.insert(newPage, at: i)
            progress?(i + 1, document.pageCount)
        }
        return out.dataRepresentation()
    }

    /// 把位图按指定点尺寸装进 PDF 页，而不是让 PDFKit 按像素数当点用。
    private static func makePage(from image: CGImage, pointSize: CGSize) -> PDFPage? {
        let pixelSize = CGSize(width: image.width, height: image.height)
        guard pixelSize.width > 0, pixelSize.height > 0 else { return nil }
        let nsImage = NSImage(size: pointSize)
        nsImage.addRepresentation(NSBitmapImageRep(cgImage: image))
        // NSImage 的 size 就是逻辑点尺寸，PDFKit 会据此生成对应大小的页面
        return PDFPage(image: nsImage)
    }

    /// 单页合成：原页 → 章 → 做旧
    /// 位图按 layout.pageSize * renderScale 开，源内容画进 contentRect，
    /// 章按绝对毫米尺寸画，与版面大小无关。
    private static func renderPage(_ page: PDFPage, source: CGRect,
                                   layout: PageLayout, seal: CGImage, strokes: [Stroke],
                                   aging: AgingConfig) -> CGImage? {
        let scale = layout.renderScale
        let w = Int((layout.pageSize.width * scale).rounded())
        let h = Int((layout.pageSize.height * scale).rounded())
        guard w > 0, h > 0 else { return nil }
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // 白底铺满整个输出页（放大后多出的留白也是白的）
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // 之后一律用 pt 作图，最后靠这一句缩放到位图像素
        ctx.scaleBy(x: scale, y: scale)

        // 1) 原页：画进 contentRect（等比缩放居中），并扣掉源页原点偏移
        ctx.saveGState()
        ctx.clip(to: layout.contentRect)
        ctx.translateBy(x: layout.contentRect.minX, y: layout.contentRect.minY)
        let sx = layout.contentRect.width / max(source.width, 1e-6)
        let sy = layout.contentRect.height / max(source.height, 1e-6)
        ctx.scaleBy(x: sx, y: sy)
        ctx.translateBy(x: -source.origin.x, y: -source.origin.y)
        page.draw(with: .mediaBox, to: ctx)
        ctx.restoreGState()

        // 2) 章
        // 裁切到页面内：骑缝章的整枚章会跨页摆放，页外部分不应被画出来。
        // 这决定了骑缝章在装订边上只露出「实际能盖到的那一条」。
        ctx.saveGState()
        ctx.clip(to: CGRect(origin: .zero, size: layout.pageSize))
        for s in strokes {
            if let clip = s.clip {
                // 骑缝章：只画本页应盖到的那一条
                ctx.saveGState()
                ctx.clip(to: clip)
                SealRenderer.draw(seal: seal, in: ctx, rect: s.rect, variation: s.variation)
                ctx.restoreGState()
            } else {
                SealRenderer.draw(seal: seal, in: ctx, rect: s.rect, variation: s.variation)
            }
        }
        ctx.restoreGState()
        guard var image = ctx.makeImage() else { return nil }

        // 3) 做旧（作用在合成后的整页，章会一起被处理）
        if aging.enabled {
            image = applyAging(image, config: aging)
        }
        return image
    }

    private static func applyAging(_ image: CGImage, config: AgingConfig) -> CGImage {
        var ci = CIImage(cgImage: image)
        let ctx = CIContext()

        // 泛黄 + 去饱和
        let controls = CIFilter(name: "CIColorControls")!
        controls.setValue(ci, forKey: kCIInputImageKey)
        controls.setValue(1 - config.desaturate, forKey: kCIInputSaturationKey)
        ci = controls.outputImage ?? ci

        let sepia = CIFilter(name: "CISepiaTone")!
        sepia.setValue(ci, forKey: kCIInputImageKey)
        sepia.setValue(config.sepia, forKey: kCIInputIntensityKey)
        ci = sepia.outputImage ?? ci

        // 轻微失焦：模拟扫描不清晰
        if config.blur > 0 {
            let blur = CIFilter(name: "CIGaussianBlur")!
            blur.setValue(ci, forKey: kCIInputImageKey)
            blur.setValue(config.blur * 2, forKey: kCIInputRadiusKey)
            ci = blur.outputImage ?? ci
        }

        // 扫描噪点
        if config.noise > 0 {
            let noise = CIFilter(name: "CINoiseReduction")!
            noise.setValue(ci, forKey: kCIInputImageKey)
            noise.setValue(config.noise, forKey: "inputNoiseLevel")
            noise.setValue(0.2, forKey: "inputSharpness")
            ci = noise.outputImage ?? ci
        }

        guard var out = ctx.createCGImage(ci, from: ci.extent) else { return image }

        // 边缘暗角：用 Core Graphics 径向渐变直接在位图上叠加，
        // 避免依赖 CIRadialGradient / CIMultiplyBlendMode 在不同 macOS 版本的差异。
        if config.vignette > 0 {
            out = applyVignette(out, strength: config.vignette) ?? out
        }
        return out
    }

    /// 径向暗角：中心透明、四周按 strength 叠加黑色
    private static func applyVignette(_ image: CGImage, strength: CGFloat) -> CGImage? {
        let w = image.width, h = image.height
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        let maxR = sqrt(CGFloat(w * w + h * h)) / 2
        guard let gradient = CGGradient(colorsSpace: cs,
                                        colors: [CGColor(red: 0, green: 0, blue: 0, alpha: 0),
                                                 CGColor(red: 0, green: 0, blue: 0, alpha: strength)] as CFArray,
                                        locations: [0.45, 1.0]) else { return ctx.makeImage() }
        ctx.drawRadialGradient(gradient,
                               startCenter: CGPoint(x: w/2, y: h/2), startRadius: maxR * 0.45,
                               endCenter: CGPoint(x: w/2, y: h/2), endRadius: maxR,
                               options: [])
        return ctx.makeImage()
    }
}

extension NSBitmapImageRep {
    var nsImage: NSImage {
        let img = NSImage(size: NSSize(width: pixelsWide, height: pixelsHigh))
        img.addRepresentation(self)
        return img
    }
}
