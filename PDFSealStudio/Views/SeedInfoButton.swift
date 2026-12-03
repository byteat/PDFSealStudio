import SwiftUI
import AppKit

/// 随机种子旁边的感叹号说明按钮。
///
/// 交互：
/// - 悬停：显示 `help` 提示（系统原生，无需自定义）
/// - 点击：弹出 popover，完整说明取值范围与影响，并给出示例
///
/// 为什么用 popover 而不是 `help` 长文本：
/// 说明里有多个取值示例与对照，纯 tooltip 读不全，也不便复制。
struct SeedInfoButton: View {
    @State private var showPopover = false

    var body: some View {
        Button {
            showPopover.toggle()
        } label: {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor.opacity(showPopover ? 1.0 : 0.85))
                // 放大命中区域，避免 11pt 图标难点中
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("随机种子的取值范围与影响")
        .accessibilityLabel(Text("随机种子说明"))
        .accessibilityHint(Text("点击查看取值范围与示例"))
        .popover(isPresented: $showPopover, arrowEdge: .bottom) {
            SeedInfoPopover()
        }
    }
}

/// 随机种子的说明内容。
///
/// 事实来源（已核对代码）：
/// - `SealConfig.seed` 类型为 `UInt64`（Models/SealConfig.swift:66）
/// - `SealRenderer.RNG.init` 中 `seed == 0` 时取 `UInt64.random(in: 1...UInt64.max)`，
///   否则以该值作为 SplitMix64 的初始状态（Engines/SealRenderer.swift:21）
/// - 位置、角度、深浅、颜色、章纹磨损五个抖动都由同一个随机源派生
///   （Engines/SealRenderer.swift:36-45）
struct SeedInfoPopover: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("随机种子")
                .font(.system(size: 13, weight: .semibold))

            // 取值范围
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                row("类型", "无符号 64 位整数（UInt64）")
                row("范围", "0 – 18446744073709551615")
                row("0 的含义", "每次导出都用新的随机值")
                row("非 0 的含义", "以该值作为固定种子，结果可复现")
            }

            Divider()

            // 影响
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("影响哪些参数")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("位置抖动、角度抖动、深浅抖动、颜色抖动、章纹磨损，这五项在同一份文档里按页依次取随机值。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            // 示例
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text("示例")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                example(
                    seed: "0",
                    behavior: "连续导出两次，两次的章位置、角度、浓淡都不同。",
                    use: "日常使用，每次盖章都像手工盖的。"
                )
                example(
                    seed: "42",
                    behavior: "两次导出结果逐像素一致。",
                    use: "需要留档、复核，或想让同一份文件盖出同一效果。"
                )
                example(
                    seed: "42 与 43",
                    behavior: "两组结果不同，但各自都是稳定的。",
                    use: "同批文件想要「有差异、又可追溯」时，给每份编一个号。"
                )
            }
        }
        .padding(DS.Space.l)
        .frame(width: 340, alignment: .leading)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
            Text(title)
                .font(DS.Typography.caption)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(DS.Typography.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func example(seed: String, behavior: String, use: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            HStack(spacing: DS.Space.xs) {
                Text("填 ")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                Text(seed)
                    .font(DS.Typography.numeric)
                    .padding(.horizontal, DS.Space.xs)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(.quaternary.opacity(0.6))
                    )
            }
            Text(behavior)
                .font(DS.Typography.caption)
                .fixedSize(horizontal: false, vertical: true)
            Text(use)
                .font(DS.Typography.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
