import XCTest
@testable import PDFSealStudio

final class PDFSealStudioTests: XCTestCase {

    func testPlanStrokesAllPages() {
        let config = SealConfig(scope: .all)
        // 用本地构造的页尺寸，不依赖真实 PDF
        let sizes: [(CGFloat, CGFloat)] = [(595, 842), (595, 842), (595, 842)]
        let strokes = PDFProcessor.planStrokes(config: config, pageSizes: sizes)
        XCTAssertEqual(strokes.count, 3)
        for s in strokes {
            XCTAssertTrue(s.rect.width > 0)
        }
    }

    func testPlanStrokesFirstPageOnly() {
        var config = SealConfig()
        config.scope = .first
        let sizes: [(CGFloat, CGFloat)] = [(595, 842), (595, 842)]
        let strokes = PDFProcessor.planStrokes(config: config, pageSizes: sizes)
        XCTAssertEqual(strokes.count, 1)
        XCTAssertEqual(strokes[0].pageIndex, 0)
    }

    func testPlanStrokesCustomPages() {
        var config = SealConfig()
        config.scope = .custom
        config.customPages = [1, 3, 9]   // 9 越界应被忽略
        let sizes: [(CGFloat, CGFloat)] = [(595,842),(595,842),(595,842),(595,842)]
        let strokes = PDFProcessor.planStrokes(config: config, pageSizes: sizes)
        XCTAssertEqual(strokes.count, 2)
        XCTAssertEqual(strokes.map(\.pageIndex), [0, 2])
    }

    func testSeamCoversEveryPage() {
        var config = SealConfig()
        config.scope = .seam
        config.seamPagesRangeLower = 8
        config.seamPagesRangeUpper = 12
        let pageCount = 25
        let sizes = Array(repeating: (CGFloat(595), CGFloat(842)), count: pageCount)
        let plan = PDFProcessor.makeSeamPlan(pageCount: pageCount, config: config)
        let strokes = PDFProcessor.planStrokes(config: config, pageSizes: sizes, seamPlan: plan)

        // 每一页都必须至少有一条切片（分段覆盖全篇，不留空页）
        let touched = Set(strokes.map(\.pageIndex))
        XCTAssertEqual(touched.count, pageCount)

        // 相邻两章在交界页重叠：整篇至少有一页同时挂两条切片
        let coexist = (0..<pageCount).filter { plan.stampIndices(forPage: $0).count >= 2 }
        XCTAssertFalse(coexist.isEmpty)
    }

    func testSeamSlicesSumToStampWidth() {
        var config = SealConfig()
        config.scope = .seam
        let plan = PDFProcessor.makeSeamPlan(pageCount: 25, config: config)
        let stampWidth = config.sealDiameterMM * PDFProcessor.pointsPerMillimeter

        // 每枚章的各页切片合计必须等于整章宽，否则跨页拼不回完整圆
        for index in 0..<plan.stampCount {
            let sum = plan.sliceWidths(stamp: index).reduce(0, +)
            XCTAssertEqual(sum, stampWidth, accuracy: 0.01)
        }
    }

    func testSeedReproducible() {
        var a = SealConfig(); a.seed = 42; a.scope = .all
        var b = SealConfig(); b.seed = 42; b.scope = .all
        let sizes = Array(repeating: (CGFloat(595), CGFloat(842)), count: 3)
        let s1 = PDFProcessor.planStrokes(config: a, pageSizes: sizes)
        let s2 = PDFProcessor.planStrokes(config: b, pageSizes: sizes)
        XCTAssertEqual(s1.map(\.rect), s2.map(\.rect))
    }
}
