#if DEBUG
import AppKit

/// Automatic test of "Papierkorb leeren" and "Sofort löschen" with a FAKE Trash in ~/ExplorerTest/_trashtest.
/// The real Trash is never emptied.
/// Start with: open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest -trashTest <logfile>
final class DebugTrashTest {
    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ExplorerTest/_trashtest")
    private let fm = FileManager.default
    private let controller: MainWindowController
    private let logPath: String
    private var lines: [String] = []

    init(controller: MainWindowController, logPath: String) {
        self.controller = controller
        self.logPath = logPath
    }

    private func check(_ name: String, _ ok: Bool) { lines.append((ok ? "PASS " : "FAIL ") + name) }
    private func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
    private func exists(_ path: String) -> Bool { FileOps.shared.exists(root.appendingPathComponent(path)) }
    private func snapshot(_ name: String) {
        guard let view = controller.window?.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: (logPath as NSString).deletingPathExtension + "-\(name).png"))
    }

    @MainActor func run() async {
        let realTrash = TrashBin.home
        check("Echter Papierkorb selbst ist geschützt", !TrashBin.mayDeleteForGood(realTrash))
        let trash = root.appendingPathComponent("Papierkorb")
        TrashBin.testRoot = trash
        FileOps.collectedErrors = []
        try? fm.createDirectory(at: trash.appendingPathComponent("Ordner/Unterordner"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent("wichtig"), withIntermediateDirectories: true)
        for path in ["Papierkorb/a.txt", "Papierkorb/b.txt", "Papierkorb/Ordner/Unterordner/c.txt", "wichtig/behalten.txt"] {
            fm.createFile(atPath: root.appendingPathComponent(path).path, contents: Data("x".utf8))
        }
        try? fm.createSymbolicLink(at: trash.appendingPathComponent("Verweis"), withDestinationURL: root.appendingPathComponent("wichtig"))
        let outside = root.appendingPathComponent("wichtig/behalten.txt")

        check("Normale Datei darf nicht endgültig gelöscht werden", !TrashBin.mayDeleteForGood(outside))
        check("Papierkorb selbst und Laufwerke auch nicht", !TrashBin.mayDeleteForGood(trash) && !TrashBin.mayDeleteForGood(URL(fileURLWithPath: "/")))
        check("Datei im Papierkorb schon", TrashBin.mayDeleteForGood(trash.appendingPathComponent("a.txt")))

        controller.navigate(to: trash)
        await pause(1)
        check("Liste zeigt den Papierkorb (\(controller.fileListVC.items.count) Elemente)", controller.fileListVC.items.count == 4)
        snapshot("voll")

        FileOps.debugDeleteAnswer = true
        FileOps.shared.askAndDelete([outside])
        await pause(0.5)
        check("Normale Datei bleibt auch bei Ja", exists("wichtig/behalten.txt"))
        FileOps.shared.askAndDelete([trash.appendingPathComponent("a.txt")])
        await pause(0.8)
        check("Sofort löschen: nur diese eine Datei", !exists("Papierkorb/a.txt") && exists("Papierkorb/b.txt"))

        FileOps.debugDeleteAnswer = false
        FileOps.shared.emptyTrash()
        await pause(0.5)
        check("Leeren: Abbrechen lässt alles da", exists("Papierkorb/b.txt") && exists("Papierkorb/Ordner/Unterordner/c.txt"))
        FileOps.debugDeleteAnswer = true
        FileOps.shared.emptyTrash()
        await pause(1.5)
        check("Leeren mit Ja: Papierkorb ist leer", ((try? fm.contentsOfDirectory(atPath: trash.path)) ?? ["?"]).filter { $0 != ".DS_Store" }.isEmpty)
        check("Ziel eines Verweises bleibt erhalten", exists("wichtig/behalten.txt"))
        check("Liste ist leer", controller.fileListVC.items.isEmpty)
        snapshot("leer")
        lines.append("  Fragen: \(FileOps.debugQuestions)")
        lines.append("  Meldungen: \(FileOps.collectedErrors ?? [])")

        // Cut + paste into the Trash = move to the (real) Trash, undoable
        FileOps.shared.transfer([outside], into: trash, kind: .move)
        await pause(0.5)
        let gone = !exists("wichtig/behalten.txt")
        FileOps.shared.undoManager.undo()
        await pause(0.5)
        check("In den Papierkorb ziehen und ⌘Z", gone && exists("wichtig/behalten.txt"))
        FileOps.shared.transfer([outside], into: trash, kind: .copy)
        check("Kopieren in den Papierkorb macht nichts", exists("wichtig/behalten.txt"))
        try? lines.joined(separator: "\n").write(toFile: logPath, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
#endif
