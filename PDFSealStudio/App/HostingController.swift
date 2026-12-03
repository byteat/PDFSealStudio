import AppKit
import SwiftUI

/// 把 SwiftUI 视图安全地嵌进 AppKit 分栏。
///
/// 直接把 `NSHostingView` 赋给 `NSViewController.view` 会有个坑：
/// NSHostingView 会按 SwiftUI 内容的「理想尺寸」向布局系统上报 intrinsicContentSize，
/// 内容比槽位高时它不会滚动，而是把内容撑出边界、被父视图裁掉。
/// 参数面板底部被切掉就是这个原因。
///
/// 这里做两件事：
/// 1. `sizingOptions = []`，不让 hosting view 上报固有尺寸（macOS 13+）；
/// 2. 外面套一层容器，把 hosting view 四边钉死，尺寸完全由分栏决定。
final class HostingController<Content: View>: NSViewController {

    private let hosting: NSHostingView<Content>

    init(rootView: Content) {
        self.hosting = NSHostingView(rootView: rootView)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let container = NSView()
        // 容器自身不参与固有尺寸计算，完全由 NSSplitView 给尺寸
        container.translatesAutoresizingMaskIntoConstraints = true

        hosting.translatesAutoresizingMaskIntoConstraints = false
        // macOS 13+：关闭固有尺寸上报，避免内容高度影响分栏
        hosting.sizingOptions = []

        container.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        // 兜底：即使某些系统版本仍看固有尺寸，也让它优先被压缩
        hosting.setContentHuggingPriority(.defaultLow, for: .horizontal)
        hosting.setContentHuggingPriority(.defaultLow, for: .vertical)
        hosting.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        hosting.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        view = container
    }
}
