import SwiftUI

@main
struct PDFSealStudioApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .commands {
            CommandGroup(replacing: .newItem) {}   // 不需要多窗口
        }
    }
}
