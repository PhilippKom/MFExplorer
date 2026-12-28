#if DEBUG
import AppKit

/// Automatic test of the network features against a simulated device and server on this Mac.
/// Start it with Tools/test/network_test.sh – works only with dummy files in ~/ExplorerTest/_nettest.
final class DebugNetworkTest {
    private let controller: MainWindowController
    private let logPath: String
    private let serverURL: URL
    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ExplorerTest/_nettest")
    private var lines: [String] = []

    init(controller: MainWindowController, logPath: String, server: String) {
        self.controller = controller
        self.logPath = logPath
        serverURL = URL(string: server)!
    }

    private var list: FileListViewController { controller.fileListVC }
    private var tree: SidebarViewController { controller.sidebarVC }
    private func names() -> [String] { list.items.map(\.url.lastPathComponent) }
    private func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
    private func check(_ name: String, _ ok: Bool) { lines.append((ok ? "PASS " : "FAIL ") + name) }

    @MainActor private func expect(_ name: String, within limit: Double = 6, _ condition: () -> Bool) async {
        let start = Date()
        while !condition() && Date().timeIntervalSince(start) < limit { await pause(0.1) }
        check(name, condition())
    }

    @MainActor func run() async {
        FileOps.collectedErrors = []
        check("Adresse: nas → smb://nas", ServerAddress.parse("nas")?.absoluteString == "smb://nas")
        check("Adresse: \\\\nas\\Meine Fotos", ServerAddress.parse("\\\\nas\\Meine Fotos", strict: true)?.absoluteString == "smb://nas/Meine%20Fotos")
        check("Adresse: Ordnerpfad ist keine Server-Adresse", ServerAddress.parse("~/Documents", strict: true) == nil && ServerAddress.parse("file:///etc") == nil)
        check("Adresse: Passwort wird nie gespeichert", ServerAddress.withoutPassword(URL(string: "smb://anna:geheim@nas/x")!) == "smb://anna@nas/x")

        await expect("Gerät im Netzwerk wird gefunden", within: 10) { NetworkBrowser.shared.computers.contains { $0.name == "MFTest NAS" } }
        lines.append("  gefunden: \(NetworkBrowser.shared.computers.map(\.name)), gesperrt: \(NetworkBrowser.shared.isBlocked), Status: \(NetworkBrowser.shared.debugState), roh: \(NetworkBrowser.shared.debugRaw)")
        check("Gerät steht im Baum", tree.debugTitles().contains("MFTest NAS"))

        var folder: URL?
        var finished = false
        NetworkConnection.connect(to: URL(string: "smb://127.0.0.1:44446")!, remember: false) { _ in finished = true }
        await expect("Nicht erreichbarer Server: Meldung statt Hänger", within: 40) { finished && FileOps.collectedErrors?.isEmpty == false }
        lines.append("  Meldung: \(FileOps.collectedErrors ?? [])")
        FileOps.collectedErrors = []

        finished = false
        NetworkConnection.connect(to: serverURL, remember: false) { folder = $0; finished = true }
        await expect("Mit Server verbunden", within: 25) { finished }
        lines.append("  Meldungen: \(FileOps.collectedErrors ?? [])")
        check("Laufwerk ist da", folder != nil)
        if let folder {
            lines.append("  Laufwerk: \(folder.path)")
            controller.navigate(to: folder)
            await expect("Liste zeigt Dateien vom Server") { names().contains("vomServer.txt") }
            await expect("Laufwerk steht im Baum") { tree.debugRow(of: folder) != nil }
            check("Laufwerk kann ausgeworfen werden", NetworkConnection.canEject(folder))
            tree.debugExpand(folder)
            await expect("Baum lädt Server-Ordner im Hintergrund") { tree.debugNames(in: folder).contains("vomServer.txt") }

            var done = false
            FileOps.shared.transfer([root.appendingPathComponent("lokal.txt")], into: folder, kind: .copy) { _ in done = true }
            await expect("Auf den Server kopieren") { done && FileManager.default.fileExists(atPath: folder.appendingPathComponent("lokal.txt").path) }
            await expect("Kopierte Datei erscheint in der Liste") { names().contains("lokal.txt") }
            lines.append("  Meldungen beim Kopieren: \(FileOps.collectedErrors ?? [])")

            FileOps.collectedErrors = []
            FileOps.shared.trashItems([folder.appendingPathComponent("vomServer.txt")])
            let exists = FileManager.default.fileExists(atPath: folder.appendingPathComponent("vomServer.txt").path)
            lines.append("  Papierkorb auf dem Server: Datei noch da=\(exists), Meldung=\(FileOps.collectedErrors ?? [])")
            check("Ohne Papierkorb wird nichts gelöscht", !exists || FileOps.collectedErrors?.isEmpty == false)
            if !exists { FileOps.shared.undoManager.undo() }
            FileOps.collectedErrors = []

            var ejected: Bool?
            NetworkConnection.eject(folder) { ejected = $0 }
            await expect("Auswerfen", within: 15) { ejected == true }
            await expect("Laufwerk ist aus dem Baum verschwunden") { tree.debugRow(of: folder) == nil }
            check("Fenster zeigt wieder den Benutzerordner", controller.currentURL.path == FileManager.default.homeDirectoryForCurrentUser.path)
            lines.append("  Meldungen: \(FileOps.collectedErrors ?? [])")
        }

        let apps = Set(((try? DirectoryReader.contents(of: URL(fileURLWithPath: "/Applications"), includeHidden: false)) ?? []).map(\.url.lastPathComponent))
        check("Programme: Mail, Kalender, Safari dabei (\(apps.count) Einträge)", apps.isSuperset(of: ["Mail.app", "Calendar.app", "Safari.app", "Utilities"]))
        let safari = (try? DirectoryReader.contents(of: URL(fileURLWithPath: "/Applications"), includeHidden: true))?.filter { $0.url.lastPathComponent == "Safari.app" } ?? []
        check("Safari nur einmal und als App", safari.count == 1 && safari[0].isFolder == false)
        check("macOS-Apps sind geschützt", ActionContext(urls: [URL(fileURLWithPath: "/System/Applications/Mail.app")], folder: root).isProtected)
        try? lines.joined(separator: "\n").write(toFile: logPath, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}

extension SidebarViewController {
    func debugTitles() -> [String] { (0..<outline.numberOfRows).compactMap { (outline.item(atRow: $0) as? TreeNode)?.title } }
    func debugRow(of url: URL) -> Int? {
        (0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? TreeNode)?.url?.path == url.path }
    }
    func debugExpand(_ url: URL) {
        if let row = debugRow(of: url) { outline.expandItem(outline.item(atRow: row)) }
    }
}
#endif
