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

    func testSeamCoversAllPagesAndBreaks() {
        var config = SealConfig()
        config.scope = .seam
        config.seamPagesPerStamp = 10
        let pageCount = 25
        let sizes = Array(repeating: (CGFloat(595), CGFloat(842)), count: pageCount)
        let strokes = PDFProcessor.planStrokes(config: config, pageSizes: sizes)
        // 每页都应有骑缝章切片（外加首尾各一枚完整章迹）
        let touched = Set(strokes.map(\.pageIndex))
        XCTAssertEqual(touched.count, pageCount)
        XCTAssertGreaterThan(strokes.count, pageCount)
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
