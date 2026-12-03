import AppKit
import SwiftUI

/// 应用入口：AppKit 外壳 + SwiftUI 内容（方案 B）。
///
/// 分工：
/// - 窗口、工具栏、分栏、菜单、状态栏：AppKit（`NSWindowController` / `NSToolbar` / `NSSplitViewController`）
/// - 预览画布、参数面板：SwiftUI，用 `NSHostingView` 嵌入
///
/// 依据：claude-code-apple-skills 的 `macos/appkit-swiftui-bridge`，
/// 「用 NSHostingView/Controller 在 AppKit 应用里承载 SwiftUI 内容」。
/// 窗口行为交给 AppKit，结构化 UI 用 SwiftUI 表达，两侧不互相打补丁。
@main
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var windowController: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        let controller = MainWindowController()
        NSApp.mainMenu = MainMenuBuilder.build(target: controller)
        controller.showWindow(nil)
        windowController = controller

        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        guard let path = filenames.first else { return }
        windowController?.model.loadPDF(URL(fileURLWithPath: path))
    }
}
