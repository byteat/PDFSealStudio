import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 主界面。
/// 结构：顶部工具栏（打开文件 / 导出 / 进度）→ 左预览画布 + 右参数检查器 → 底部状态条。
/// 左右用 HSplitView 保持可拖拽；参数按「范围 → 位置 → 真实感 → 做旧」从上到下排列。
struct ContentView: View {
    @StateObject private var model = StudioModel()
    @State private var showInspector = true

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()

            HSplitView {
                PreviewCanvas(model: model)
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                if showInspector {
                    InspectorView(model: model)
                        // 减弱动态时用纯淡入淡出替代横向位移
                        .transition(model.animate(DS.Motion.standard) == nil
                                    ? .opacity
                                    : .move(edge: .trailing).combined(with: .opacity))
                }
            }

            Divider()
            statusBar
        }
        .frame(minWidth: 940, minHeight: 640)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .top) { toastOverlay }
        .dsAnimation(DS.Motion.standard, value: showInspector)
        .readMotionCapability()
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.openSeal()
                } label: {
                    Label("印章", systemImage: "seal")
                }
                .help("选择印章 PNG")

                Button {
                    withAnimation(model.animate(DS.Motion.standard)) { showInspector.toggle() }
                } label: {
                    Label("参数", systemImage: "sidebar.trailing")
                }
                .help(showInspector ? "隐藏参数面板" : "显示参数面板")
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.process()
                } label: {
                    Label("导出", systemImage: "square.and.arrow.down")
                }
                .disabled(!model.canProcess)
                .help("盖章并导出 PDF")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openPDFRequested)) { _ in
            model.openPDF()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSealRequested)) { _ in
            model.openSeal()
        }
        .onReceive(NotificationCenter.default.publisher(for: .exportRequested)) { _ in
            if model.canProcess { model.process() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleInspectorRequested)) { _ in
            withAnimation(model.animate(DS.Motion.standard)) { showInspector.toggle() }
        }
    }

    // MARK: - 顶部工具栏

    private var toolbar: some View {
        HStack(spacing: DS.Space.m) {
            // 文件信息
            HStack(spacing: DS.Space.s) {
                Image(systemName: model.hasDocument ? "doc.richtext" : "doc.badge.plus")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(model.hasDocument ? .primary : .secondary)

                VStack(alignment: .leading, spacing: 0) {
                    Text(model.hasDocument ? model.documentName : "未打开文档")
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if model.busy {
                        HStack(spacing: DS.Space.xs) {
                            ProgressView(value: model.progress)
                                .progressViewStyle(.linear)
                                .frame(width: 96)
                                .controlSize(.small)
                                .accessibilityLabel(Text("导出进度"))
                                .accessibilityValue(Text("\(Int(model.progress * 100)) %"))
                            Text(model.progressText)
                                .font(DS.Typography.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else if model.hasDocument {
                        Text("\(model.pageCount) 页 · \(pageSizeLabel)")
                            .font(DS.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            // 页码切换
            if model.pageCount > 1 {
                pageStepper
            }

            Spacer(minLength: DS.Space.s)

            // 主要动作
            HStack(spacing: DS.Space.s) {
                Button {
                    model.openPDF()
                } label: {
                    Label("打开 PDF", systemImage: "folder")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Button {
                    model.process()
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        if model.busy {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                                .frame(width: 12, height: 12)
                        } else {
                            Image(systemName: "seal")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(model.busy ? "处理中…" : "盖章并导出")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!model.canProcess)
                .help(model.canProcess ? "盖章并导出 PDF" : "先选择 PDF 和印章")
            }
        }
        .padding(.horizontal, DS.Space.l)
        .padding(.vertical, DS.Space.m)
        .background(.bar)
    }

    private var pageStepper: some View {
        HStack(spacing: DS.Space.xs) {
            Button {
                // 页码切换属高频交互，HIG 建议不对其加动效
                model.selectedPageIndex = max(0, model.selectedPageIndex - 1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .disabled(model.selectedPageIndex <= 0)
            .accessibilityLabel(Text("上一页"))

            Text("\(model.selectedPageIndex + 1) / \(model.pageCount)")
                .font(DS.Typography.numeric)
                .frame(minWidth: 52, alignment: .center)

            Button {
                model.selectedPageIndex = min(model.pageCount - 1, model.selectedPageIndex + 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .disabled(model.selectedPageIndex >= model.pageCount - 1)
            .accessibilityLabel(Text("下一页"))
        }
        .padding(.horizontal, DS.Space.s)
        .padding(.vertical, DS.Space.xs)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
                .fill(.quaternary.opacity(0.4))
        )
    }

    // MARK: - 底部状态条

    private var statusBar: some View {
        HStack(spacing: DS.Space.s) {
            // 底部只放少量、与窗口内容直接相关的信息（HIG：避免在底部放关键信息）
            Image(systemName: model.busy ? "gearshape.2" : statusIcon)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Text(model.busy ? "正在导出，可在上方查看进度" : statusText)
                .font(DS.Typography.caption)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            Text(model.canProcess ? "就绪" : readinessText)
                .font(DS.Typography.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, DS.Space.l)
        .padding(.vertical, DS.Space.s)
        .background(.bar)
    }

    private var statusIcon: String {
        if !model.hasDocument { return "info.circle" }
        if !model.hasSeal { return "info.circle" }
        return "checkmark.circle"
    }

    private var statusText: String {
        if !model.hasDocument { return "先打开一个 PDF" }
        if !model.hasSeal { return "再选择一枚印章 PNG" }
        return "已就绪，可盖章导出"
    }

    private var readinessText: String {
        if !model.hasDocument && !model.hasSeal { return "缺少 PDF 和印章" }
        if !model.hasDocument { return "缺少 PDF" }
        if !model.hasSeal { return "缺少印章" }
        return ""
    }

    private var pageSizeLabel: String {
        let size = model.currentPageSize
        return String(format: "%.0f × %.0f pt", size.width, size.height)
    }

    // MARK: - 轻提示

    @ViewBuilder
    private var toastOverlay: some View {
        if let toast = model.toast {
            HStack(spacing: DS.Space.s) {
                Image(systemName: toastIcon(toast.kind))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(toastColor(toast.kind))
                Text(toast.message)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, DS.Space.s)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(DS.hairline.opacity(0.5), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.14), radius: 10, x: 0, y: 4)
            .padding(.top, DS.Space.l)
            .transition(model.animate(DS.Motion.standard) == nil
                        ? .opacity
                        : .move(edge: .top).combined(with: .opacity))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isStaticText)
        }
    }

    private func toastIcon(_ kind: StudioModel.Toast.Kind) -> String {
        switch kind {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .failure: return "exclamationmark.triangle.fill"
        }
    }

    private func toastColor(_ kind: StudioModel.Toast.Kind) -> Color {
        switch kind {
        case .info: return .secondary
        case .success: return .green
        case .failure: return .red
        }
    }
}

// MARK: - 菜单命令通知

extension Notification.Name {
    static let openPDFRequested = Notification.Name("PDFSealStudio.openPDFRequested")
    static let openSealRequested = Notification.Name("PDFSealStudio.openSealRequested")
    static let exportRequested = Notification.Name("PDFSealStudio.exportRequested")
    static let toggleInspectorRequested = Notification.Name("PDFSealStudio.toggleInspectorRequested")
}
