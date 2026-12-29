#if DEBUG
import AppKit

/// Automatic test of the columns: which are shown, their values, sorting, and the takeover from version 1.4.1.
/// Start with: open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest/Demo -columnTest <logfile>
/// Uses dummy files in ~/ExplorerTest only; the column setting of the test app is restored at the end.
final class DebugColumnTest {
    private let controller: MainWindowController
    private let logPath: String
    private var lines: [String] = []

    init(controller: MainWindowController, logPath: String) {
        self.controller = controller
        self.logPath = logPath
    }

    private var list: FileListViewController { controller.fileListVC }
    private func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
    private func check(_ name: String, _ ok: Bool) { lines.append((ok ? "PASS " : "FAIL ") + name) }
    private var shown: [String] { list.tableView.tableColumns.filter { !$0.isHidden }.map(\.identifier.rawValue) }

    /// What the table really displays in this cell.
    private func cell(_ file: String, _ column: String) -> String {
        guard let row = list.items.firstIndex(where: { $0.url.lastPathComponent == file }) else { return "?" }
        let index = list.tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(column))
        return (list.tableView.view(atColumn: index, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue ?? "?"
    }

    @MainActor func run() async {
        let saved = UserDefaults.standard.stringArray(forKey: "visibleColumns")
        await pause(1.5)
        lines.append("  Spalten beim Start: \(shown)")
        // The order is free: columns may have been dragged in the test app.
        check("Hinzugefügt am ist sichtbar", saved?.contains("added") == false || shown.contains("added"))
        check("Datei hat ein Datum bei Hinzugefügt am (\(cell("Projektplan.txt", "added")))", !cell("Projektplan.txt", "added").isEmpty)

        Column.chosen = ["modified", "added", "extension", "attributes", "owner", "dimensions", "duration"]
        await pause(1)
        check("Auswahl gilt sofort: \(shown)", Set(shown) == ["name", "modified", "added", "extension", "attributes", "owner", "dimensions", "duration"])
        check("Dateiendung: \(cell("Projektplan.txt", "extension"))", cell("Projektplan.txt", "extension") == "txt")
        check("Besitzer: \(cell("Projektplan.txt", "owner"))", cell("Projektplan.txt", "owner") == NSUserName())

        // A second window shows the same columns
        (NSApp.delegate as? AppDelegate)?.openWindow(at: controller.currentURL)
        await pause(1)
        let other = NSApp.windows.compactMap { $0.windowController as? MainWindowController }.first { $0 !== controller }
        Column.chosen = Column.chosen.union(["camera"])
        await pause(0.5)
        check("Gilt auch für andere Fenster", other?.fileListVC.tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("camera"))?.isHidden == false)
        other?.window?.close()

        let pictures = controller.currentURL.appendingPathComponent("Urlaub Italien 2026")
        controller.navigate(to: pictures)
        await pause(1.5)
        check("Abmessungen: \(cell("IMG_2061.png", "dimensions"))", cell("IMG_2061.png", "dimensions") == "1200 × 900")
        list.setSort(key: "added", ascending: false)
        let dates = list.items.compactMap(\.added)
        check("Sortieren nach Hinzugefügt am", dates == dates.sorted(by: >) && dates.count == list.items.count)

        // Sorting by a column whose values are read later
        Column.chosen = ["modified", "size"]
        controller.navigate(to: pictures.deletingLastPathComponent())
        await pause(0.5)
        list.setSort(key: "attributes", ascending: true)
        await pause(1)
        check("Sortieren nach nachgeladener Spalte", list.items.allSatisfy { $0.details != nil })
        list.setSort(key: "name", ascending: true)

        // Speed with many files
        let many = controller.currentURL.deletingLastPathComponent().appendingPathComponent("_spaltentest")
        try? FileManager.default.createDirectory(at: many, withIntermediateDirectories: true)
        for i in 1...1500 { FileManager.default.createFile(atPath: many.appendingPathComponent("Datei \(i).txt").path, contents: Data("x".utf8)) }
        Column.chosen = Set(Column.all.filter { $0.group != nil }.map(\.id))
        let start = Date()
        controller.navigate(to: many)
        while list.items.count != 1500 || list.items.contains(where: { $0.details == nil }), Date().timeIntervalSince(start) < 20 { await pause(0.05) }
        let seconds = Date().timeIntervalSince(start)
        check("1500 Dateien mit allen Spalten: \(String(format: "%.1f s", seconds))", seconds < 5)
        controller.navigate(to: pictures.deletingLastPathComponent())
        _ = try? FileOps.shared.trash(many)

        Column.chosen = []
        await pause(0.5)
        check("Name bleibt immer: \(shown)", shown == ["name"])
        check("Uhrzeit-Format: \(FileDetails.clock(65)), \(FileDetails.clock(3725))", FileDetails.clock(65) == "1:05" && FileDetails.clock(3725) == "1:02:05")
        Column.chosen = Set(saved ?? Column.standard)
        try? lines.joined(separator: "\n").write(toFile: logPath, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
#endif
