import Foundation
import AppKit

// MARK: - 枚举

enum PageScope: String, CaseIterable, Identifiable {
    case all, first, custom, seam
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return "所有页面"
        case .first: return "首页"
        case .custom: return "自选页"
        case .seam: return "骑缝章"
        }
    }
}

enum BindingEdge: String, CaseIterable, Identifiable {
    case left, right
    var id: String { rawValue }
    var label: String { self == .left ? "左侧" : "右侧" }
}

enum PageSizePreset: String, CaseIterable, Identifiable {
    case a4, a3, letter, matchSource
    var id: String { rawValue }
    var label: String {
        switch self {
        case .a4: return "A4"
        case .a3: return "A3"
        case .letter: return "Letter"
        case .matchSource: return "保持原尺寸"
        }
    }

    /// 缩略图角标用的短标签
    var shortLabel: String {
        switch self {
        case .a4: return "A4"
        case .a3: return "A3"
        case .letter: return "LTR"
        case .matchSource: return "原"
        }
    }
    /// 目标页面尺寸（pt）；nil 表示逐页保持源尺寸
    var points: (CGFloat, CGFloat)? {
        switch self {
        case .a4: return (595.28, 841.89)
        case .a3: return (841.89, 1190.55)
        case .letter: return (612, 792)
        case .matchSource: return nil
        }
    }
}

// MARK: - 配置

/// 盖章配置。全部参数都不写死，UI 可实时调整。
struct SealConfig {
    init(scope: PageScope = .all) { self.scope = scope }
    var scope: PageScope = .all
    var basePosition = CGPoint(x: 0.5, y: 0.5)   // 归一化，PDF 坐标（左下原点）
    /// 章在纸上的实际直径（毫米）。与版面大小无关，换 A4/A3 都是同一个物理尺寸。
    /// 真实公章直径常见 40 / 42 mm。
    var sealDiameterMM: CGFloat = 40
    var customPages: [Int] = []                  // 1-based
    var bindingEdge: BindingEdge = .right
    /// 骑缝章每组页数的范围。每枚完整章在这个范围内各自随机取一个值，
    /// 因此不同章覆盖的页数不完全相同，更接近手工折页。
    var seamPagesRangeLower: Int = 8
    var seamPagesRangeUpper: Int = 12
    var seamRowCount: Int = 1                    // 多组骑缝章的纵向排数

    /// 相邻两枚章在交界处重叠的页数占比范围（相对两章中较小页数）。
    /// 重叠区里的页会同时出现前一枚章与后一枚章的切片，模拟真实接缝处补盖一枚章。
    /// 默认 20%–50%，页数向上取整。
    var seamOverlapRatioLower: Double = 0.20
    var seamOverlapRatioUpper: Double = 0.50

    /// 规范化后的重叠占比范围（0–0.9，下限不高于上限）
    var seamOverlapRatio: ClosedRange<Double> {
        let lo = min(max(0, seamOverlapRatioLower), 0.9)
        let hi = min(max(lo, seamOverlapRatioUpper), 0.9)
        return lo...hi
    }

    /// 规范化后的范围（保证 2 ≤ lower ≤ upper ≤ 上限）
    var seamPagesRange: ClosedRange<Int> {
        let lo = max(2, min(seamPagesRangeLower, seamPagesRangeUpper))
        let hi = min(100, max(seamPagesRangeLower, seamPagesRangeUpper))
        return lo...max(lo, hi)
    }

    // 轻微随机变化幅度
    var jitterPosition: CGFloat = 4              // pt
    var jitterAngle: CGFloat = 6                 // 度
    var jitterAlpha: CGFloat = 0.08
    var jitterColor: CGFloat = 0.12
    var textureStrength: CGFloat = 0.25          // 章纹路磨损 0...1
    var seed: UInt64 = 0                         // 0 表示每次随机
}

/// 做旧配置
struct AgingConfig {
    var enabled = false
    var sepia: CGFloat = 0.35          // 泛黄 0...1
    var noise: CGFloat = 0.25          // 扫描噪点 0...1（默认值经实测标定）
    var blur: CGFloat = 0.6            // 失焦（pt）
    var vignette: CGFloat = 0.25       // 边缘暗角 0...1
    var desaturate: CGFloat = 0.15     // 去饱和 0...1
    var scale: CGFloat = 2.0           // 栅格化倍率，越高越清晰
    var jpegQuality: CGFloat = 0.82    // 模拟 JPEG 压缩损失
    /// 纸张纹理强度 0...1：低频斑驳，模拟纸张纤维起伏
    var texture: CGFloat = 0.30
}
