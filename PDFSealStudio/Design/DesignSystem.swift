import SwiftUI
import AppKit

/// 设计系统：间距、圆角、动效与减弱动态支持。
/// 依据 Apple HIG：
/// - Layout：一致的视觉层级、避免窗口底部放关键信息
/// - Motion：动效服务于交互，不喧宾夺主；动效必须可选
enum DS {

    // MARK: - 间距（8pt 基准栅格）

    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    // MARK: - 圆角

    enum Radius {
        static let s: CGFloat = 6
        static let m: CGFloat = 10
        static let l: CGFloat = 14
    }

    // MARK: - 动效
    //
    // HIG Motion：有目的地加入动效；动效不能是传达信息的唯一方式。
    // 所有动画入口都经 dsAnimation，系统开启「减弱动态效果」时自动降级为无动画。

    enum Motion {
        /// 参数变化的即时反馈
        static let quick = Animation.easeOut(duration: 0.16)
        /// 面板展开/收起、视图切换
        static let standard = Animation.easeInOut(duration: 0.24)
        /// 范围较大的状态过渡，带轻微弹性
        static let gentle = Animation.spring(response: 0.34, dampingFraction: 0.86)

        // AppKit 侧用的是时长（秒），与 SwiftUI 的 Animation 分开命名

        /// 参数反馈时长
        static let quickSeconds: TimeInterval = 0.16
        /// 面板展开/收起时长
        static let standardSeconds: TimeInterval = 0.24
        /// 少量过渡时长
        static let gentleSeconds: TimeInterval = 0.34
    }

    // MARK: - 排版

    enum Typography {
        static let sectionTitle: Font = .system(size: 11, weight: .semibold)
        static let numeric: Font = .system(size: 11, weight: .medium).monospacedDigit()
        static let caption: Font = .system(size: 11)
        static let title: Font = .system(size: 15, weight: .semibold)
    }

    /// AppKit 侧的字号（NSFont 需要 CGFloat，不能用 SwiftUI.Font）
    enum FontSize {
        static let caption: CGFloat = 11
        static let body: CGFloat = 12
        static let title: CGFloat = 13
    }

    // MARK: - 描边色

    static var hairline: Color { Color(nsColor: .separatorColor) }
}

// MARK: - 减弱动态效果

extension View {
    /// `view.dsAnimation(DS.Motion.standard, value: someValue)`
    /// 系统开启「减弱动态效果」时不加动画。
    func dsAnimation<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(ReduceMotionAwareAnimation(animation: animation, value: value))
    }
}

private struct ReduceMotionAwareAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: V

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

// MARK: - 分组标题

/// 参数分组标题：小号、次要色、微型字距，建立稳定的视觉层级。
struct SectionHeader: View {
    let title: String
    var systemImage: String?

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            // 中文没有大小写，uppercased 无效果；kerning 会给汉字加不自然字距。
            // 层级改由字号与颜色承担。
            Text(title)
                .font(DS.Typography.sectionTitle)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - 带数值读数的滑杆

/// 滑杆 + 右侧等宽数值。数值固定宽度，拖动时布局不跳动。
struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var decimals: Int = 0
    var unit: String = ""

    private var formatted: String {
        String(format: "%.\(decimals)f", value) + unit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            HStack(spacing: DS.Space.s) {
                Text(title)
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: DS.Space.s)
                Text(formatted)
                    .font(DS.Typography.numeric)
                    .foregroundStyle(.primary)
                    .frame(minWidth: 44, alignment: .trailing)
            }
            Slider(value: $value, in: range)
                .controlSize(.small)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(formatted))
        }
    }
}

// MARK: - 面板卡片

/// 统一的参数面板容器：标题 + 内容。轻微底色与描边，不与内容争焦点。
struct PanelCard<Content: View>: View {
    let title: String
    let systemImage: String?
    let content: Content

    init(title: String,
         systemImage: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            SectionHeader(title: title, systemImage: systemImage)
            content
        }
        .padding(DS.Space.m)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                .strokeBorder(DS.hairline.opacity(0.55), lineWidth: 0.5)
        )
    }
}

// MARK: - 动效可用性
//
// accessibility：Reduce Motion 生效时应减少位移与重复动画，
// 用淡入淡出替代 x/y/z 位移过渡。
// 根视图注入一次，子视图用 @Environment(\.motionCapability) 读取。

/// 视图可读取的动效能力。reduce 为 true 表示系统要求减弱动态。
struct MotionCapability {
    let reduce: Bool

    /// 允许则返回该动画，否则 nil（withAnimation 传 nil 即为无动画）
    func animation(_ preferred: Animation) -> Animation? {
        reduce ? nil : preferred
    }
}

private struct MotionCapabilityKey: EnvironmentKey {
    static let defaultValue = MotionCapability(reduce: false)
}

extension EnvironmentValues {
    var motionCapability: MotionCapability {
        get { self[MotionCapabilityKey.self] }
        set { self[MotionCapabilityKey.self] = newValue }
    }
}

/// 挂在根视图上，把系统设置注入环境。
struct MotionCapabilityReader: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.environment(\.motionCapability, MotionCapability(reduce: reduceMotion))
    }
}

extension View {
    func readMotionCapability() -> some View {
        modifier(MotionCapabilityReader())
    }
}

// MARK: - AppKit 动画入口

extension DS {
    /// 系统「减弱动态效果」开启时长取 0，效果等同瞬时完成。
    static var reducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// AppKit 侧统一动画。禁止在别处直接写 NSAnimationContext。
    static func animate(_ seconds: TimeInterval, _ changes: @escaping () -> Void) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reducedMotion ? 0 : seconds
            changes()
        }
    }
}
