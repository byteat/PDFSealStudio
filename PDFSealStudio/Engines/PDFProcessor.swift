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

    /// 骑缝章切片方案：一次算好、后续复用。
    ///
    /// 设计要点：
    /// - **每一枚完整的章固定一个随机 seed**，章与章之间不同；
    /// - 每枚章覆盖的页数在 `pagesRange` 内各自随机取值，不再固定；
    /// - 某枚章的切片宽度只由它自己的 seed 与页数推导，因此：
    ///   · 同一枚章重算多少次都不变 → 跨页能拼回完整圆；
    ///   · 不同枚章 seed 与页数都不同 → 章与章之间的节奏不一样。
    struct SeamPlan: Equatable {
        /// 每组页数的取值范围
        var pagesRange: ClosedRange<Int>
        /// 每枚章实际覆盖的页数（下标=第几枚章）
        var stampPageCounts: [Int]
        /// 每枚章在文档中的起始页（下标=第几枚章）
        var stampStartPages: [Int]
        /// 每枚章的随机种子
        var stampSeeds: [UInt64]
        /// 相邻两枚章在交界处重叠的页数（下标=第 i 枚与第 i+1 枚之间）
        ///
        /// 真实骑缝章：一只手按不住一叠纸时，会在接缝处再盖一枚，
        /// 于是相邻两章在交界的那几页上同时留下切片。
        var overlapPageCounts: [Int]
        /// 装订边
        var bindingEdge: BindingEdge
        /// 章直径（毫米）
        var diameterMM: CGFloat

        /// 章宽（pt）
        var stampWidth: CGFloat { diameterMM * pointsPerMillimeter }

        /// 章的总枚数
        var stampCount: Int { stampSeeds.count }

        /// 第 index 枚章覆盖的页数
        func pageCount(stamp index: Int) -> Int {
            stampPageCounts.indices.contains(index) ? stampPageCounts[index] : max(2, pagesRange.lowerBound)
        }

        /// 第 index 枚章的起始页
        func startPage(stamp index: Int) -> Int {
            stampStartPages.indices.contains(index) ? stampStartPages[index] : 0
        }

        /// 某页属于第几枚章；不属于任何章时返回 nil。
        /// 重叠页会同时属于两枚章，此处返回前者，渲染请用 `stampIndices(forPage:)`。
        func stampIndex(forPage page: Int) -> Int? {
            stampIndices(forPage: page).first
        }

        /// 某页涉及的所有章（重叠页会返回两个）。
        ///
        /// 一枚章实际占用的页区间是 [startPage, startPage + pageCount)，
        /// 但在与下一枚章的重叠区里，下一枚章会提前开始，
        /// 因此同一页可能同时挂着两枚章的切片。
        func stampIndices(forPage page: Int) -> [Int] {
            var result: [Int] = []
            for i in 0..<stampCount {
                if let range = pageRange(stamp: i), range.contains(page) {
                    result.append(i)
                }
            }
            return result
        }

        /// 第 index 枚章实际占用的页区间。
        ///
        /// 与上一枚章的重叠：本枚章提前 `overlap[i-1]` 页开始出现；
        /// 与下一枚章的重叠：本枚章结束时不会多占，因为下一枚章会提前开始。
        /// 渲染与判定必须用同一套区间，否则会出现「判定说两章共存、实际只画了一条」。
        /// 第 index 枚章实际占用的页区间。
        /// `stampStartPages[i]` 已是「含重叠」的真实起始页，此处不再二次扣除，
        /// 否则会把重叠算两遍、导致尾部页面落空。
        func pageRange(stamp index: Int) -> ClosedRange<Int>? {
            guard stampPageCounts.indices.contains(index) else { return nil }
            let start = max(0, startPage(stamp: index))
            let own = max(1, pageCount(stamp: index))
            return start...(start + own - 1)
        }

        /// 第 index 枚章因与下一枚章重叠而提前出现的起始页
        func overlapStartPage(stamp index: Int) -> Int? {
            guard overlapPageCounts.indices.contains(index), overlapPageCounts[index] > 0 else { return nil }
            return pageRange(stamp: index + 1)?.lowerBound
        }

        /// 第 index 枚章各页的切片宽度（pt），由该章自己的 seed 推导，总和等于章宽。
        func sliceWidths(stamp index: Int) -> [CGFloat] {
            let pages = max(1, pageCount(stamp: index))
            let seed = stampSeeds.indices.contains(index) ? stampSeeds[index] : 0x9E3779B97F4A7C15
            var rng = SealRenderer.RNG(seed: seed == 0 ? 0x9E3779B97F4A7C15 : seed)
            let weights = PDFProcessor.sliceWeights(count: pages, rng: &rng)
            return weights.map { $0 * stampWidth }
        }
    }

    /// 生成骑缝章切片方案。只在导入印章、页数变化、改页数范围时调用。
    static func makeSeamPlan(pageCount: Int, config: SealConfig) -> SeamPlan {
        let total = max(pageCount, 1)
        let range = config.seamPagesRange
        let ratio = config.seamOverlapRatio

        // 以 config.seed 为基底派生：同一次生成内各章不同，整份方案可复现
        var baseRng = SealRenderer.RNG(seed: config.seed)

        var counts: [Int] = []
        var starts: [Int] = []
        var seeds: [UInt64] = []

        // 分段规则（保证整篇被完整覆盖且相邻章必重叠）：
        //   当前章从 page 开始，向后覆盖 n 页（n 在范围内随机）；
        //   下一章从「本页末尾往前退 overlap 页」处开始，于是交界处必有两章共存；
        //   继续直到覆盖到末页为止。
        // 旧实现把「章起点」按 n 顺推、重叠只作用在渲染侧，导致最后一章整体前移、
        // 尾部若干页没有章；本实现让重叠参与分段，末尾自然覆盖到最后一页。
        var page = 0
        while page < total {
            let remaining = total - page

            // 剩余页数已不足最小章时，并入上一章（不再新开一枚畸形章）
            if remaining < max(2, range.lowerBound), !counts.isEmpty {
                counts[counts.count - 1] += remaining
                break
            }

            // 本章页数：在范围内随机，但不超过剩余页数
            let span = range.upperBound - range.lowerBound
            let picked = range.lowerBound + (span > 0
                ? Int(baseRng.next() % UInt64(span + 1))
                : 0)
            var actual = min(max(2, picked), remaining)

            // 若这一章就能盖到末页，直接收尾，避免尾部漏页
            starts.append(page)
            counts.append(actual)

            var v = baseRng.next()
            if v == 0 { v = 0x9E3779B97F4A7C15 }
            seeds.append(v)

            let end = page + actual - 1
            if end >= total - 1 { break }

            // 下一章从重叠区起点开始
            let ov = overlapPages(for: actual, ratio: ratio)
            let next = end - ov + 1
            page = max(page + 1, next)   // 至少前进 1 页，防止死循环
        }

        // 记录相邻章的重叠页数：由相邻两章的起始页差反推，保证与分段自洽
        var overlaps: [Int] = []
        if counts.count > 1 {
            for i in 0..<(counts.count - 1) {
                let endI = starts[i] + counts[i] - 1
                let nextStart = starts[i + 1]
                let ov = endI - nextStart + 1
                overlaps.append(max(0, ov))
            }
        }

        return SeamPlan(pagesRange: range,
                        stampPageCounts: counts,
                        stampStartPages: starts,
                        stampSeeds: seeds,
                        overlapPageCounts: overlaps,
                        bindingEdge: config.bindingEdge,
                        diameterMM: config.sealDiameterMM)
    }

    /// 相邻章重叠页数：按较小章页数的比例取整（向上），至少 1 页，且不吃掉整章。
    private static func overlapPages(for count: Int,
                                     ratio: ClosedRange<Double>) -> Int {
        let lo = max(1, Int(ceil(Double(count) * ratio.lowerBound)))
        let hi = max(lo, Int(ceil(Double(count) * ratio.upperBound)))
        // 无随机源时取区间中点，保持确定性
        let picked = (lo + hi) / 2
        return min(picked, max(0, count - 1))
    }

    // MARK: - 规划盖章位置

    /// 规划盖章位置。
    /// - Parameter seamPlan: 骑缝章切片方案。为 nil 时临时生成一份（仅用于不关心稳定性的场合）。
    ///   预览与导出都必须传入同一份方案，否则切片宽度会变、跨页拼不回整圆。
    static func planStrokes(config: SealConfig, pageSizes: [(CGFloat, CGFloat)],
                            seamPlan: SeamPlan? = nil) -> [Stroke] {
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
            let plan = seamPlan ?? makeSeamPlan(pageCount: pageSizes.count, config: config)
            return planSeam(config, pageSizes, plan)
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
    /// 每枚章覆盖的页数由 SeamPlan 在页数范围内随机决定，多枚章沿装订边依次排布。
    private static func planSeam(_ config: SealConfig, _ pageSizes: [(CGFloat, CGFloat)],
                                 _ plan: SeamPlan) -> [Stroke] {
        let n = pageSizes.count
        guard n > 0 else { return [] }
        let stampW = config.sealDiameterMM * pointsPerMillimeter
        let groups = max(1, plan.stampCount)
        var out: [Stroke] = []

        // 多组骑缝章的排布：
        // - 横向：所有组都贴装订边，因此相邻两枚章横向重叠（真实骑缝章如此）；
        // - 纵向：以 basePosition.y 为第一组章的中心，之后每组向下错开一个章高。
        //
        // 页高容纳不下的组，以极小间距叠在装订边上（相对偏移 0.9 个章高位置），
        // 而不是跳到页面中间——骑缝章必须始终在页边。
        let firstH = pageSizes[0].1
        let verticalPitch = stampW * 1.02          // 略大于章高，留一道缝
        // 一页纵向能排下多少枚（向下从 baseY 起算）
        let startY = firstH * config.basePosition.y
        let roomBelow = max(0, startY - stampW / 2 - stampW * 0.01)
        let capacity = 1 + Int(roomBelow / verticalPitch)

        for g in 0..<groups {
            // 每枚章覆盖的页数由方案决定（在范围内随机取过），不再固定。
            // `startPage` 已是含重叠的真实起点，直接使用，
            // 不能再减一次 overlap——那会把重叠算两遍，尾部页面落空。
            let declared = max(2, plan.pageCount(stamp: g))
            let start = max(0, plan.startPage(stamp: g))
            guard start < n else { continue }
            let end = min(n - 1, start + declared - 1)
            let pages = end - start + 1
            guard pages > 0 else { continue }

            // 切片宽度由「这一枚章自己的 seed 与页数」推导：
            // 同一枚章重算多少次都得到同一组宽度，因此能拼回完整圆；
            // 不同枚章 seed 与页数都不同，宽窄节奏因此各不相同。
            let frozen = plan.sliceWidths(stamp: g)
            // 必须正好为 pages 段：方案与当前页数可能不一致
            // （例如方案按 10 页生成，之后又载入了别的文档）。
            // 少于 pages 时用均值补齐，多则截断，否则后续 edges[local+1] 会越界崩溃。
            var widths = Array(frozen.prefix(pages))
            if widths.count < pages {
                let fallback = widths.isEmpty
                    ? stampW / CGFloat(pages)
                    : widths.reduce(0, +) / CGFloat(widths.count)
                widths.append(contentsOf: Array(repeating: fallback, count: pages - widths.count))
            }

            // 归一化到当前章宽（容忍用户中途改动直径）
            let totalWidth = widths.reduce(0, +)
            if totalWidth > 0, abs(totalWidth - stampW) > 0.01 {
                let k = stampW / totalWidth
                widths = widths.map { $0 * k }
            }

            var edges: [CGFloat] = [0]
            var acc: CGFloat = 0
            for wLocal in widths {
                acc += wLocal
                edges.append(acc)
            }
            // 浮点误差兜底，保证最后一段正好落在章宽上
            edges[edges.count - 1] = stampW

            // 纵向位置：前 capacity 组按章高依次下排；超出的组叠回上方，
            // 用 0.9 章高的小偏移错开，保证始终在页边附近且不完全重合。
            let centerY: CGFloat
            if g < capacity {
                centerY = startY - CGFloat(g) * verticalPitch
            } else {
                let extra = g - capacity
                centerY = startY - CGFloat(extra % max(1, capacity)) * verticalPitch
                    + stampW * 0.9 * CGFloat(extra / max(1, capacity) + 1) * 0.15
            }

            // 骑缝章不做任何抖动：
            // 它是「一枚章跨页切开后拼回原样」，位置抖会让各页接缝错位、
            // 角度抖会让切条旋转后拼不回整圆，两者都破坏拼接。
            // 因此位置与角度强制为 0，只保留颜色/磨损这类不影响几何的变化。
            var seamConfig = config
            seamConfig.jitterPosition = 0
            seamConfig.jitterAngle = 0
            // 颜色/磨损也用这一枚章自己的 seed，与切片宽度同源，保证整体稳定
            let stampSeed = plan.stampSeeds.indices.contains(g) ? plan.stampSeeds[g] : config.seed
            var groupRng = SealRenderer.RNG(seed: stampSeed == 0 ? 1 : stampSeed)
            let groupVariation = SealRenderer.makeVariation(config: seamConfig, rng: &groupRng,
                                                            targetSize: CGSize(width: stampW, height: stampW))

            for page in start...end {
                let (w, h) = pageSizes[page]
                let local = page - start
                // 骑缝章直接贴页边，不留内边距
                let inset: CGFloat = 0

                // 本页那一条的宽度（不均匀）
                let sliceW = edges[local + 1] - edges[local]

                // 骑缝章始终贴住装订边，不随 basePosition.x 移动：
                // 骑缝章的定义就是「盖在装订边上跨页」，一旦离开边缘就不成立。
                let edgeX = config.bindingEdge == .right ? w - inset : inset
                // 本页那一条在纸上的矩形
                let sliceLeft = config.bindingEdge == .right
                    ? edgeX - sliceW
                    : edgeX
                // 纵向位置按组排布；不同页高不一致时以本页为准做夹紧
                let rawY = centerY - stampW / 2
                let y = min(max(rawY, inset), max(inset, h - stampW - inset))

                // 章整体位置：让本页那一条落到 sliceLeft 上
                // 右侧装订：第 local 条在整章内从右往左数
                // 整枚章的位置：让 edges[local]..edges[local+1] 这一段正好落在 sliceLeft
                // 右侧装订时章从右往左铺，因此用「剩余宽度」对齐
                // 目标：让印章内部 edges[local]..edges[local+1] 这一段正好落在 sliceLeft..sliceLeft+sliceW
                // 右侧装订：本页那一条贴着装订边，章的右端随 local 增大而右移
                //   章左端 = 装订边 - edges[local+1]
                // 左侧装订：章左端 = 装订边 - edges[local]
                let fullLeft: CGFloat
                if config.bindingEdge == .right {
                    fullLeft = sliceLeft + sliceW - edges[local + 1]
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

        return out
    }

    /// 生成一组归一化权重，总和为 1，但各值不相等。
    ///
    /// 为什么不用均分：真实骑缝章是手工折页后盖的，各页被切到的宽度
    /// 本来就有大有小。均分会让成品显得像机器切片。
    ///
    /// 做法：在均值上乘一个对称的小扰动，再一次性归一化。
    /// 不用「夹紧后再归一化」，那样会反复放大偏差，出现一页占掉 99% 的情况。
    ///
    /// 扰动幅度取 ±0.18（单页为均值的 0.82–1.18 倍）：
    /// 太大会出现极窄的一条，视觉上就不像圆弧段而像一根细条，
    /// 也就是「个别切片看起来不是正圆」。真实手工骑缝章的宽窄差异也不会这么极端。
    /// - Parameter spread: 扰动幅度
    private static func sliceWeights(count: Int, rng: inout SealRenderer.RNG,
                                     spread: CGFloat = 0.18) -> [CGFloat] {
        guard count > 1 else { return [1] }
        var raw: [CGFloat] = []
        raw.reserveCapacity(count)
        for _ in 0..<count {
            // rng.next 返回 [lo, hi] 区间内的值，这里取 [-spread, +spread]
            let jitter = rng.next(-Double(spread)...Double(spread))
            raw.append(1 + jitter)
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
                        seamPlan: SeamPlan? = nil,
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
                                  pageSizes: targets.map { ($0.width, $0.height) },
                                  seamPlan: seamPlan)

        let out = PDFDocument()
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            let srcBounds = page.bounds(for: .mediaBox)
            let pageLayout = PDFProcessor.layout(sourceSize: srcBounds.size,
                                                 target: targets.indices.contains(i) ? targets[i] : nil)

            guard let cg = renderPage(page, source: srcBounds, layout: pageLayout,
                                      seal: seal, strokes: strokes.filter { $0.pageIndex == i },
                                      aging: aging) else { continue }

            // 关键：位图是 (pageSize * renderScale) 像素，必须按 pageSize 输出，
            // 否则 PDFPage(image:) 会按 1px = 1pt 解释，页面被放大 renderScale 倍。
            guard let newPage = makePage(from: cg, pointSize: pageLayout.pageSize) else { continue }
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
