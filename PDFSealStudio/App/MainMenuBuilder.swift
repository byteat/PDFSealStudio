import AppKit

/// 菜单栏构建。
/// 依据 HIG Toolbars：工具栏每一项都必须在菜单栏有对应命令，
/// 因为用户可以自定义或隐藏工具栏。
enum MainMenuBuilder {

    static func build(target: MainWindowController) -> NSMenu {
        let mainMenu = NSMenu()

        mainMenu.addItem(appMenuItem(target: target))
        mainMenu.addItem(fileMenuItem(target: target))
        mainMenu.addItem(editMenuItem())
        mainMenu.addItem(viewMenuItem(target: target))
        mainMenu.addItem(windowMenuItem())

        return mainMenu
    }

    // MARK: - 应用菜单

    private static func appMenuItem(target: MainWindowController) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu()
        item.submenu = menu

        menu.addItem(withTitle: "关于 PDF盖章",
                     action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())

        // HIG settings.md：设置项放在 App 菜单，快捷键 ⌘,
        let settings = menu.addItem(withTitle: "设置…",
                                    action: #selector(MainWindowController.openSettingsAction(_:)),
                                    keyEquivalent: ",")
        settings.target = target

        menu.addItem(.separator())
        menu.addItem(withTitle: "隐藏 PDF盖章",
                     action: #selector(NSApplication.hide(_:)),
                     keyEquivalent: "h")

        let hideOthers = menu.addItem(withTitle: "隐藏其他",
                                      action: #selector(NSApplication.hideOtherApplications(_:)),
                                      keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]

        menu.addItem(withTitle: "全部显示",
                     action: #selector(NSApplication.unhideAllApplications(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 PDF盖章",
                     action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q")
        return item
    }

    // MARK: - 文件菜单

    private static func fileMenuItem(target: MainWindowController) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "文件")
        item.submenu = menu

        add(menu, "打开 PDF…", #selector(MainWindowController.openPDFAction(_:)), "o", target: target)
        menu.addItem(.separator())

        let seal = add(menu, "选择印章…", #selector(MainWindowController.openSealAction(_:)), "i", target: target)
        seal.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())

        let export = add(menu, "盖章并导出…", #selector(MainWindowController.exportAction(_:)), "e", target: target)
        export.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())

        menu.addItem(withTitle: "关闭窗口",
                     action: #selector(NSWindow.performClose(_:)),
                     keyEquivalent: "w")
        return item
    }

    // MARK: - 编辑菜单（输入框需要，否则剪切/粘贴失效）

    private static func editMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "编辑")
        item.submenu = menu

        menu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = menu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
        menu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        return item
    }

    // MARK: - 显示菜单

    private static func viewMenuItem(target: MainWindowController) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "显示")
        item.submenu = menu

        let inspector = add(menu, "显示/隐藏参数面板",
                            #selector(MainWindowController.toggleInspectorAction(_:)),
                            "0", target: target)
        inspector.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(.separator())

        add(menu, "上一页", #selector(MainWindowController.previousPageAction(_:)), "[", target: target)
        add(menu, "下一页", #selector(MainWindowController.nextPageAction(_:)), "]", target: target)
        menu.addItem(.separator())

        menu.addItem(withTitle: "进入全屏幕",
                     action: #selector(NSWindow.toggleFullScreen(_:)),
                     keyEquivalent: "f")
        return item
    }

    // MARK: - 窗口菜单

    private static func windowMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "窗口")
        item.submenu = menu

        menu.addItem(withTitle: "最小化",
                     action: #selector(NSWindow.performMiniaturize(_:)),
                     keyEquivalent: "m")
        menu.addItem(withTitle: "缩放",
                     action: #selector(NSWindow.performZoom(_:)),
                     keyEquivalent: "")
        return item
    }

    // MARK: - 工具

    @discardableResult
    private static func add(_ menu: NSMenu,
                            _ title: String,
                            _ action: Selector,
                            _ key: String,
                            target: AnyObject) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }
}
