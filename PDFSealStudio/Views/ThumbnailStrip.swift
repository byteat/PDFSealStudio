import SwiftUI
import PDFKit
import AppKit

/// 左侧页面缩略图栏，参照系统「预览」App 的侧边缩略图：
/// 竖向排列、可滚动、当前页高亮、多选有独立标记。
struct ThumbnailStrip: View {
    @ObservedObject var model: StudioModel

    private let thumbWidth: CGFloat = 84

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: DS.Space.m) {
                    ForEach(0..<max(model.pageCount, 0), id: \.self) { index in
                        thumbnailCell(index: index)
                            .id(index)
                    }
                }
                .padding(.vertical, DS.Space.m)
                .padding(.horizontal, DS.Space.s)
            }
            .onChange(of: model.selectedPageIndex) { newValue in
                withAnimation(DS.Motion.quick) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
        .frame(width: 112)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .trailing) { Divider() }
    }

    private func thumbnailCell(index: Int) -> some View {
        let isCurrent = index == model.selectedPageIndex
        let isSelected = model.selectedPages.contains(index)

        return VStack(spacing: DS.Space.xxs) {
            ZStack(alignment: .topTrailing) {
                // 缩略图按该页最终版面比例显示
                Group {
                    if let image = model.thumbnail(for: index, maxWidth: thumbWidth) {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .frame(width: thumbWidth, height: cellHeight(index))
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
                        .strokeBorder(isCurrent ? Color.accentColor : DS.hairline.opacity(0.7),
                                      lineWidth: isCurrent ? 2 : 0.5)
                )

                // 多选勾选标记
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white, Color.accentColor)
                        .padding(3)
                }
            }

            HStack(spacing: DS.Space.xxs) {
                Text("\(index + 1)")
                    .font(DS.Typography.numeric)
                    .foregroundStyle(isCurrent ? .primary : .secondary)
                if model.pagePresets.indices.contains(index) {
                    Text(model.pagePresets[index].shortLabel)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            // 单击切换当前页；⇧ 或 ⌘ 的加选交给选择按钮处理
            model.selectOnly(index)
        }
        .help("第 \(index + 1) 页 · \(model.pagePresets.indices.contains(index) ? model.pagePresets[index].label : "")")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("第 \(index + 1) 页"))
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }

    /// 单元格高度：按该页版面比例，限制最大高度
    private func cellHeight(_ index: Int) -> CGFloat {
        let preset = model.pagePresets.indices.contains(index) ? model.pagePresets[index] : .a4
        let size: CGSize
        if let pts = preset.points {
            size = CGSize(width: pts.0, height: pts.1)
        } else if model.pageSizes.indices.contains(index) {
            size = model.pageSizes[index]
        } else {
            size = CGSize(width: 595.28, height: 841.89)
        }
        guard size.width > 0 else { return 110 }
        return min(140, max(60, thumbWidth * size.height / size.width))
    }
}
