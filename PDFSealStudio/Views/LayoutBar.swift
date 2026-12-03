import SwiftUI
import AppKit

/// 预览页顶部的版面控制条。
///
/// 承担三件事：
/// 1. 逐页设置版面：单选一页后从预设列表里选；
/// 2. 批量设置：全选后统一改；
/// 3. 撤销：逐步回退版面修改。
///
/// 版面改动直接写进 `StudioModel.pagePresets`，预览与导出都读同一份数据，
/// 因此改完立刻反映在画布上，不需要额外刷新。
struct LayoutBar: View {
    @ObservedObject var model: StudioModel

    private var selectionLabel: String {
        if model.selectedPages.isEmpty { return "未选页" }
        if model.selectedPages.count == 1, let idx = model.selectedPages.first {
            return "第 \(idx + 1) 页"
        }
        return "已选 \(model.selectedPages.count) 页"
    }

    private var allSelected: Bool {
        model.pageCount > 0 && model.selectedPages.count == model.pageCount
    }

    /// 选中页的版面是否一致；不一致时不显示具体预设
    private var commonPreset: PageSizePreset? {
        let presets = model.selectedPages.compactMap { idx -> PageSizePreset? in
            model.pagePresets.indices.contains(idx) ? model.pagePresets[idx] : nil
        }
        guard let first = presets.first else { return nil }
        return presets.allSatisfy { $0 == first } ? first : nil
    }

    var body: some View {
        HStack(spacing: DS.Space.s) {
            // 选择区
            HStack(spacing: DS.Space.xs) {
                Text(selectionLabel)
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 62, alignment: .leading)

                Button(allSelected ? "取消全选" : "全选") {
                    if allSelected {
                        model.selectOnly(model.selectedPageIndex)
                    } else {
                        model.selectAllPages()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("全选所有页后可统一修改版面")
            }

            Divider().frame(height: 16)

            // 预设区
            HStack(spacing: DS.Space.xs) {
                Text("版面")
                    .font(DS.Typography.caption)
                    .foregroundStyle(.secondary)

                Picker("版面", selection: presetBinding) {
                    ForEach(PageSizePreset.allCases) { preset in
                        Text(preset.label).tag(preset)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 118)
                .disabled(model.selectedPages.isEmpty)
                .help("为选中页设置输出版面")
            }

            // 撤销
            Button {
                model.undoLayout()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!model.canUndoLayout)
            .help("撤销上一次版面修改")
            .accessibilityLabel(Text("撤销版面修改"))

            Spacer(minLength: 0)

            // 输出尺寸与章尺寸：这些参数只在这里出现一次，
            // 窗口标题已承担文档名，不再重复。
            Text(outputSummary)
                .font(DS.Typography.numeric)
                .foregroundStyle(.tertiary)
                .help("章在纸上的实际直径固定为 \(Int(model.sealDiameterMM)) mm，不随版面改变")
        }
        // 这是一条内容区内的控制条，不是第二条工具栏：
        // HIG toolbars.md 要求动作集中在窗口工具栏，内容区不要再造一条平行工具栏。
        // 因此不用 .bar 材质，只留一层极轻的底色与分隔线，层级明显低于工具栏。
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.xs)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DS.hairline.opacity(0.45))
                .frame(height: 0.5)
        }
    }

    /// 选中页共用一个预设；混合选择时显示「保持原尺寸」占位但不写回
    private var presetBinding: Binding<PageSizePreset> {
        Binding(
            get: { commonPreset ?? .a4 },
            set: { newValue in
                model.setPresetForSelection(newValue)
                // 单页操作时同步把该页设为当前预览页，便于立刻看到效果
                if model.selectedPages.count == 1, let idx = model.selectedPages.first {
                    model.selectedPageIndex = idx
                }
            }
        )
    }

    private var outputSummary: String {
        let size = model.currentOutputSize
        let mm = model.sealDiameterMM
        return String(format: "第 %d 页 %.0f×%.0f pt · 章 %.0f mm",
                      model.selectedPageIndex + 1, size.width, size.height, mm)
    }
}
