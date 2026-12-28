#if DEBUG
import AppKit

/// Test helper: `-textDump <file>` writes every visible text of the main window and all menus, then quits.
/// Together with `-AppleLanguages "(es)"` this shows whether a translation is missing.
enum DebugTextDump {
    static func run(_ controller: MainWindowController, to path: String) {
        var lines = ["Sprache: \(Bundle.main.preferredLocalizations.first ?? "-")"]
        func dump(_ menu: NSMenu) {
            menu.update()
            for item in menu.items where !item.isSeparatorItem {
                lines.append(item.title)
                if let sub = item.submenu { dump(sub) }
            }
        }
        func dump(_ view: NSView) {
            if let button = view as? NSButton { lines += [button.title, button.toolTip ?? ""] }
            if let menuButton = view as? MenuButton, let menu = menuButton.menuProvider?() { dump(menu) }
            if let field = view as? NSTextField { lines += [field.stringValue, field.placeholderString ?? "", field.toolTip ?? ""] }
            if let table = view as? NSTableView { lines += table.tableColumns.map(\.title) }
            view.subviews.forEach(dump)
        }
        NSApp.mainMenu?.items.compactMap(\.submenu).forEach { lines.append($0.title); dump($0) }
        if let view = controller.window?.contentView { dump(view) }
        for clicked in [nil, controller.fileListVC.items.first] {
            let menu = NSMenu()
            controller.fileList(controller.fileListVC, buildMenu: menu, clicked: clicked)
            dump(menu)
        }
        lines += [quoted("X"), Format.count(3), L("Element {Nummer} von {Anzahl}: {Name}", "2", "9", "a{Anzahl}b"), L("{Größe} von {Größe}", "1", "2")]
        try? lines.filter { !$0.isEmpty }.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
#endif
