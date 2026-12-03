import AppKit

/// 纯代码 AppKit 入口。
///
/// 为什么不用 `@main` + `NSApplicationDelegate`：
/// AppKit 给 `NSApplicationDelegate` 提供的 `main()` 只有一行
/// `exit(NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv))`，
/// 它按 nib/Info.plist 的 NSMainNibFile 去找 delegate，
/// 而本工程没有 storyboard/nib，delegate 不会被自动创建，
/// 结果就是进程启动、`applicationDidFinishLaunching` 永不触发、窗口为 0。
///
/// 这里显式创建 `NSApplication` 与 delegate 并赋给 `NSApp.delegate`，
/// 再运行 runloop，行为确定且不依赖 nib。
///
/// 注意：文件名必须是 `main.swift`，否则 Swift 不允许顶层语句。
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
