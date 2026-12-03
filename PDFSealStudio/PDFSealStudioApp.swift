import SwiftUI

@main
struct PDFSealStudioApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            // 不提供多窗口；本应用一次处理一份文档
            CommandGroup(replacing: .newItem) {}

            // HIG Toolbars：工具栏里的每个动作都要能在菜单栏找到
            CommandGroup(after: .newItem) {
                Button("打开 PDF…") {
                    NotificationCenter.default.post(name: .openPDFRequested, object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            CommandGroup(after: .saveItem) {
                Button("盖章并导出…") {
                    NotificationCenter.default.post(name: .exportRequested, object: nil)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])

                Button("选择印章…") {
                    NotificationCenter.default.post(name: .openSealRequested, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            }

            // HIG：工具栏里的每一动作都必须在菜单栏可找到
            CommandGroup(after: .sidebar) {
                Button("显示/隐藏参数面板") {
                    NotificationCenter.default.post(name: .toggleInspectorRequested, object: nil)
                }
                .keyboardShortcut("0", modifiers: [.command, .option])
            }
        }
    }
}
