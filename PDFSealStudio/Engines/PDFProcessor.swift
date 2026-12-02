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
        let stampW = w * config.widthRatio
        let cx = w * config.basePosition.x + rng.next(-Double(config.jitterPosition)...Double(config.jitterPosition))
        let cy = h * config.basePosition.y + rng.next(-Double(config.jitterPosition)...Double(config.jitterPosition))
        let rect = CGRect(x: cx - stampW / 2, y: cy - stampW / 2, width: stampW, height: stampW)
        return Stroke(pageIndex: page, rect: rect,
                      variation: SealRenderer.makeVariation(config: config, rng: &rng, targetSize: rect.size))
    }

    /// 骑缝章：一枚章按页数切成多条，沿装订边跨页分布。
    /// 超过 seamPagesPerStamp（默认 10）页自动分多组，组间纵向错开。
    /// 首尾页额外补一枚完整小章的痕迹，保证首尾都有章迹。
    private static func planSeam(_ config: SealConfig, _ pageSizes: [(CGFloat, CGFloat)],
                                 _ rng: inout SealRenderer.RNG) -> [Stroke] {
        let n = pageSizes.count
        guard n > 0 else { return [] }
        let groupSize = max(2, config.seamPagesPerStamp)
        let rows = max(1, config.seamRowCount)
        let groups = (n + groupSize - 1) / groupSize
        var out: [Stroke] = []

        for g in 0..<groups {
            let start = g * groupSize
            let end = min(n - 1, start + groupSize - 1)
            let pages = end - start + 1
            let rowOffset = CGFloat(g % rows) / CGFloat(rows)
            for page in start...end {
                let (w, h) = pageSizes[page]
                let stampW = w * config.widthRatio
                let sliceW = stampW / CGFloat(pages)   // 每页只显示一条
                let inset = w * 0.01                   // 距页边 1%
                let x = config.bindingEdge == .right ? w - inset - sliceW / 2 : inset + sliceW / 2
                let y = h * (0.5 + 0.18 * rowOffset) - stampW / 2
                      + rng.next(-Double(config.jitterPosition)...Double(config.jitterPosition))
                let rect = CGRect(x: x, y: y, width: sliceW, height: stampW)
                out.append(Stroke(pageIndex: page, rect: rect,
                                  variation: SealRenderer.makeVariation(config: config, rng: &rng,
                                                                        targetSize: rect.size)))
            }
        }
        // 骑缝章的"切片"是把一整枚章横向切分：上面的 sliceW 是显示宽度，
        // 但章图本身应整枚绘制并按页偏移裁切。这里用 offset 变体表达：
        // 每条绘制整枚章，但把章移到装订边外侧，使本页正好露出对应竖条。
        out = out.enumerated().map { idx, s in
            var r = s
            let groupStart = (s.pageIndex / groupSize) * groupSize
            let pages = min(groupSize, n - groupStart)
            let local = s.pageIndex - groupStart
            let (w, _) = pageSizes[s.pageIndex]
            let stampW = w * config.widthRatio
            // 整枚章宽，横向平移使第 local/pages 条落在装订边
            let fullW = stampW
            let pageSlice = stampW / CGFloat(pages)
            let left = config.bindingEdge == .right
                ? w - w * 0.01 - pageSlice * CGFloat(local + 1)
                : w * 0.01 - pageSlice * CGFloat(pages - local)
            r.rect = CGRect(x: left, y: s.rect.minY, width: fullW, height: stampW)
            return r
        }
        // 首尾页各补一枚小章迹
        for idx in [0, n - 1] {
            let (w, _) = pageSizes[idx]
            out.append(Stroke(pageIndex: idx,
                              rect: CGRect(x: w * 0.5, y: pageSizes[idx].1 * 0.12,
                                           width: w * config.widthRatio * 0.3,
                                           height: w * config.widthRatio * 0.3),
                              variation: SealRenderer.makeVariation(config: config, rng: &rng,
                                                                    targetSize: CGSize(width: w * config.widthRatio * 0.3,
                                                                                       height: w * config.widthRatio * 0.3))))
        }
        return out
    }

    // MARK: - 执行

    /// 处理整份文档，返回新 PDF 数据。
    static func process(document: PDFDocument, seal: CGImage, sealConfig: SealConfig,
                        aging: AgingConfig, pageSize: PageSizePreset,
                        progress: ((Int, Int) -> Void)? = nil) -> Data? {
        let strokes = planStrokes(config: sealConfig,
                                  pageSizes: (0..<document.pageCount).compactMap { i in
                                    guard let p = document.page(at: i) else { return nil }
                                    let b = p.bounds(for: .mediaBox)
                                    return (b.width, b.height)
                                  })
        let out = PDFDocument()
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            let srcBounds = page.bounds(for: .mediaBox)
            let target: CGSize
            if let pts = pageSize.points {
                let s = min(pts.0 / srcBounds.width, pts.1 / srcBounds.height)
                target = CGSize(width: srcBounds.width * s, height: srcBounds.height * s)
            } else {
                target = CGSize(width: srcBounds.width, height: srcBounds.height)
            }
            guard let cg = renderPage(page, source: srcBounds, target: target,
                                      seal: seal, strokes: strokes.filter { $0.pageIndex == i },
                                      aging: aging, scale: aging.scale) else { continue }
            guard let newPage = PDFPage(image: NSBitmapImageRep(cgImage: cg).nsImage) else { continue }
            out.insert(newPage, at: i)
            progress?(i + 1, document.pageCount)
        }
        return out.dataRepresentation()
    }

    /// 单页合成：原页 → 章 → 做旧
    private static func renderPage(_ page: PDFPage, source: CGRect, target: CGSize,
                                   seal: CGImage, strokes: [Stroke],
                                   aging: AgingConfig, scale: CGFloat) -> CGImage? {
        let w = Int(target.width * scale), h = Int(target.height * scale)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale * (target.width / source.width),
                    y: scale * (target.height / source.height))
        ctx.translateBy(x: -source.origin.x, y: -source.origin.y)

        // 1) 原页
        page.draw(with: .mediaBox, to: ctx)

        // 2) 章
        for s in strokes {
            SealRenderer.draw(seal: seal, in: ctx, rect: s.rect, variation: s.variation)
        }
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
