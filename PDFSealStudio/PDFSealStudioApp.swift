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
            }
        }
    }
}
