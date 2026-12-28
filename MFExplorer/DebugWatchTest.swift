#if DEBUG
import AppKit

/// Automatic test: do the list and the tree notice changes made by other programs?
/// Works only inside ~/ExplorerTest/_watchtest.
/// Start with: open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest -watchTest <logfile>
final class DebugWatchTest {
    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ExplorerTest/_watchtest")
    private let fm = FileManager.default
    private let controller: MainWindowController
    private let logPath: String
    private var lines: [String] = []

    init(controller: MainWindowController, logPath: String) {
        self.controller = controller
        self.logPath = logPath
    }

    private var list: FileListViewController { controller.fileListVC }
    private func names() -> [String] { list.items.map(\.url.lastPathComponent) }
    private func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    /// Changes come from another process, like a browser download would.
    private func shell(_ command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.currentDirectoryURL = root
        try? process.run()
    }

    /// Waits until the condition is true and logs how long it took.
    @MainActor private func expect(_ name: String, within limit: Double = 5, _ condition: () -> Bool) async {
        let start = Date()
        while !condition() && Date().timeIntervalSince(start) < limit { await pause(0.05) }
        let seconds = String(format: "%.1f s", Date().timeIntervalSince(start))
        lines.append(condition() ? "PASS \(name) (\(seconds))" : "FAIL \(name) (nach \(seconds) immer noch nicht)")
    }

    @MainActor func run() async {
        if fm.fileExists(atPath: root.path) { _ = try? FileOps.shared.trash(root) }
        for name in ["a", "b", "tree/sub"] {
            try? fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b"), tree = root.appendingPathComponent("tree")

        controller.navigate(to: a)
        await pause(1.5)
        shell("echo x > a/neu.txt")
        await expect("Liste: neue Datei erscheint") { names().contains("neu.txt") }

        shell("for i in 1 2 3 4 5 6; do head -c 100000 /dev/zero >> a/download.bin; sleep 0.5; done")
        await expect("Liste: Größe einer wachsenden Datei stimmt am Ende", within: 9) {
            list.items.first { $0.url.lastPathComponent == "download.bin" }?.size == 600_000
        }

        shell("for i in $(seq 1 40); do echo x > a/viele$i.txt; sleep 0.15; done")
        await expect("Liste: aktualisiert auch, während ständig Dateien dazukommen", within: 3) { names().contains("viele1.txt") }
        await pause(6)

        // Folder opened twice in quick succession (double click + reload)
        controller.navigate(to: b)
        list.reload()
        await pause(1.5)
        shell("echo x > b/nachWechsel.txt")
        await expect("Liste: nach schnellem Ordnerwechsel") { names().contains("nachWechsel.txt") }

        // Folder replaced by a new one with the same name
        shell("mv b b_alt; mkdir b")
        await pause(2)
        shell("echo x > b/imErsatz.txt")
        await expect("Liste: Ordner wurde durch gleichnamigen ersetzt") { names().contains("imErsatz.txt") }

        // Tree
        controller.sidebarVC.reveal(tree.appendingPathComponent("sub"))
        await pause(1.5)
        shell("echo x > tree/imBaum.txt")
        await expect("Baum: neue Datei erscheint") { controller.sidebarVC.debugNames(in: tree).contains("imBaum.txt") }
        shell("rm tree/imBaum.txt")
        await expect("Baum: gelöschte Datei verschwindet") { !controller.sidebarVC.debugNames(in: tree).contains("imBaum.txt") }
        lines.append(controller.sidebarVC.selectedNode?.title == "sub" ? "PASS Baum: Markierung bleibt" : "FAIL Baum: Markierung bleibt")

        controller.navigate(to: root.deletingLastPathComponent())
        await pause(0.5)
        _ = try? FileOps.shared.trash(root)
        try? lines.joined(separator: "\n").write(toFile: logPath, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
#endif
