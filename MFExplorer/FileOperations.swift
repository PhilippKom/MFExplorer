import AppKit

extension Notification.Name {
    static let clipboardChanged = Notification.Name("MFExplorer.clipboardChanged")
    /// Posted after every file operation, undo and redo (the tree refreshes itself).
    static let filesChanged = Notification.Name("MFExplorer.filesChanged")
}

/// What a file operation changed. Undo only ever moves things back or puts them into the Trash —
/// nothing is ever deleted permanently.
enum FileChange {
    case moved(from: URL, to: URL)
    case created(URL)
    case trashed(original: URL, trashURL: URL)
    /// An empty folder was removed (after moving its contents away on a drive without a Trash).
    case removedEmptyFolder(URL)
}

enum TransferKind { case copy, move }

struct OpError: LocalizedError {
    let message: String
    /// The drive has no Trash (many servers).
    var noTrash = false
    var errorDescription: String? { message }
}

/// Central place for every change to the file system. All changes are undoable (Cmd+Z).
final class FileOps {
    static let shared = FileOps()
    /// Own undo history for file operations. Every operation is its own step (independent of events).
    let undoManager: UndoManager = {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }()
    private let fm = FileManager.default
    /// False once the last `transfer` really started working.
    private var isTransferIdle = true
    #if DEBUG
    /// Self-test: collect error messages instead of showing alerts.
    static var collectedErrors: [String]?
    static var debugReplaceConflicts = false
    #endif

    // MARK: - Helpers

    /// Exists, without following symlinks (a broken link still counts as "exists").
    func exists(_ url: URL) -> Bool {
        (try? fm.attributesOfItem(atPath: url.path)) != nil
    }

    func isPlainFolder(_ url: URL) -> Bool {
        if url.isDevice { return DirectoryReader.isDirectory(url) }
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return (v?.isDirectory ?? false) && !(v?.isPackage ?? false)
    }

    func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let key: Set<URLResourceKey> = [.volumeIdentifierKey]
        guard let x = (try? a.resourceValues(forKeys: key))?.volumeIdentifier as? NSObject,
              let y = (try? b.resourceValues(forKeys: key))?.volumeIdentifier as? NSObject else { return false }
        return x.isEqual(y)
    }

    @discardableResult
    func trash(_ url: URL) throws -> URL {
        guard url.isFileURL else { throw OpError(message: L("Dieses Gerät erlaubt das Löschen über das Kabel nicht.")) }
        var result: NSURL?
        do {
            try fm.trashItem(at: url, resultingItemURL: &result)
        } catch {
            if TrashBin.isNoTrashError(error) { throw OpError(message: L("Auf diesem Laufwerk gibt es keinen Papierkorb."), noTrash: true) }
            throw OpError(message: L("„{Name}“ konnte nicht in den Papierkorb gelegt werden. Es wurde nichts gelöscht. ({Grund})", url.lastPathComponent, error.localizedDescription))
        }
        return (result as URL?) ?? url
    }

    /// "Name.txt" → "Name (2).txt", "Name (3).txt" … (Windows style). `suffix` e.g. " - Kopie".
    func uniqueURL(in folder: URL, name: String, splitExtension: Bool, suffix: String = "", taken: Set<String> = []) -> URL {
        let ext = splitExtension ? (name as NSString).pathExtension : ""
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var n = 1
        while true {
            var candidate = base + suffix
            if n > 1 { candidate += " (\(n))" }
            if !ext.isEmpty { candidate += "." + ext }
            let url = folder.appendingPathComponent(candidate)
            if !exists(url) && !taken.contains(url.path) { return url }
            n += 1
        }
    }

    func uniqueURL(for source: URL, in folder: URL, suffix: String = "", taken: Set<String> = []) -> URL {
        uniqueURL(in: folder, name: source.lastPathComponent, splitExtension: !isPlainFolder(source), suffix: suffix, taken: taken)
    }

    static func showErrors(_ title: String, _ messages: [String]) {
        guard !messages.isEmpty else { return }
        #if DEBUG
        if collectedErrors != nil { collectedErrors?.append(title + ": " + messages.joined(separator: " | ")); return }
        #endif
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        var text = messages.prefix(8).joined(separator: "\n\n")
        if messages.count > 8 { text += "\n\n" + L("… und {Anzahl} weitere.", "\(messages.count - 8)") }
        alert.informativeText = text
        alert.runModal()
    }

    // MARK: - Undo

    func registerUndo(_ changes: [FileChange], name: String) {
        guard !changes.isEmpty else { return }
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { ops in ops.revert(changes, name: name) }
        undoManager.setActionName(name)
        undoManager.endUndoGrouping()
        NotificationCenter.default.post(name: .filesChanged, object: nil)
    }

    private func revert(_ changes: [FileChange], name: String) {
        var done: [FileChange] = []
        var errors: [String] = []
        var withoutTrash: [URL] = []
        for change in changes.reversed() {
            do {
                switch change {
                case .moved(let from, let to):
                    if exists(from) { throw OpError(message: L("„{Name}“ gibt es dort schon wieder.", from.lastPathComponent)) }
                    try fm.moveItem(at: to, to: from)
                    done.append(.moved(from: to, to: from))
                case .created(let url):
                    guard exists(url) else { continue }
                    if !TrashBin.isAvailable(for: url) {
                        // Our copy on a server: empty folders just go away, for everything else we ask below.
                        if isPlainFolder(url), rmdir(url.path) == 0 { done.append(.removedEmptyFolder(url)) } else { withoutTrash.append(url) }
                        continue
                    }
                    let location = try trash(url)
                    done.append(.trashed(original: url, trashURL: location))
                case .removedEmptyFolder(let url):
                    try fm.createDirectory(at: url, withIntermediateDirectories: false)
                    done.append(.created(url))
                case .trashed(let original, let trashURL):
                    if exists(original) { throw OpError(message: L("„{Name}“ gibt es dort schon wieder.", original.lastPathComponent)) }
                    if !exists(trashURL) { throw OpError(message: L("„{Name}“ ist nicht mehr im Papierkorb.", original.lastPathComponent)) }
                    try fm.moveItem(at: trashURL, to: original)
                    done.append(.moved(from: trashURL, to: original))
                }
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        registerUndo(done, name: name)   // becomes L("Wiederholen")
        Self.showErrors(L("Nicht alles konnte rückgängig gemacht werden."), errors)
        if !withoutTrash.isEmpty { askAndDelete(withoutTrash) }
    }

    /// Small "Umbenennen" dialog (used in the tree and the icon view). nil = cancelled.
    static func askNewName(for url: URL) -> String? {
        let alert = NSAlert()
        alert.messageText = L("Umbenennen")
        alert.informativeText = L("Neuer Name für „{Name}“:", url.lastPathComponent)
        let field = NSTextField(string: url.lastPathComponent)
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: L("Umbenennen"))
        alert.addButton(withTitle: L("Abbrechen")).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        alert.layout()
        if let editor = field.currentEditor() ?? (alert.window.makeFirstResponder(field) ? field.currentEditor() : nil) {
            let name = url.lastPathComponent as NSString
            let ext = name.pathExtension
            let length = ext.isEmpty ? name.length : name.length - (ext as NSString).length - 1
            editor.selectedRange = NSRange(location: 0, length: max(0, length))
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    // MARK: - Simple operations (fast, on the main thread)

    /// Items on drives without a Trash can only be deleted for good – that is asked separately.
    func trashItems(_ urls: [URL], completion: (() -> Void)? = nil) {
        var changes: [FileChange] = []
        var errors: [String] = []
        var withoutTrash: [URL] = []
        for url in urls {
            do {
                let location = try trash(url)
                changes.append(.trashed(original: url, trashURL: location))
            } catch {
                if (error as? OpError)?.noTrash == true { withoutTrash.append(url) } else { errors.append(error.localizedDescription) }
            }
        }
        registerUndo(changes, name: L("In den Papierkorb legen"))
        Self.showErrors(L("Fehler beim Löschen"), errors)
        completion?()
        if !withoutTrash.isEmpty { askAndDelete(withoutTrash, completion: completion) }
    }

    /// Returns the new URL, or nil if nothing was renamed.
    func rename(_ url: URL, to newName: String) -> URL? {
        guard url.isFileURL else { return nil }
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != url.lastPathComponent else { return nil }
        if name.contains("/") || name.contains(":") || name == "." || name == ".." {
            Self.showErrors(L("Ungültiger Name"), [L("Ein Name darf kein „/“ und kein „:“ enthalten.")])
            return nil
        }
        let target = url.deletingLastPathComponent().appendingPathComponent(name)
        let onlyCaseChanged = target.path.lowercased() == url.path.lowercased()
        if exists(target) && !onlyCaseChanged {
            Self.showErrors(L("Name schon vergeben"), [L("Es gibt hier bereits ein Element mit dem Namen „{Name}“.", name)])
            return nil
        }
        do {
            try fm.moveItem(at: url, to: target)
        } catch {
            Self.showErrors(L("Umbenennen nicht möglich"), [error.localizedDescription])
            return nil
        }
        registerUndo([.moved(from: url, to: target)], name: L("Umbenennen"))
        return target
    }

    func createFolder(in folder: URL) -> URL? {
        let url = uniqueURL(in: folder, name: L("Neuer Ordner"), splitExtension: false)
        do {
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
        } catch {
            Self.showErrors(L("Ordner konnte nicht erstellt werden"), [error.localizedDescription])
            return nil
        }
        registerUndo([.created(url)], name: L("Neuer Ordner"))
        return url
    }

    func createTextFile(in folder: URL) -> URL? {
        let url = uniqueURL(in: folder, name: L("Neues Textdokument.txt"), splitExtension: true)
        guard fm.createFile(atPath: url.path, contents: Data()) else {
            Self.showErrors(L("Datei konnte nicht erstellt werden"), [L("Keine Schreibrechte in diesem Ordner?")])
            return nil
        }
        registerUndo([.created(url)], name: L("Neues Textdokument"))
        return url
    }

    // MARK: - Tags

    func tags(of url: URL) -> [String] {
        (try? url.resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []
    }

    func setTags(_ map: [URL: [String]]) {
        var previous: [URL: [String]] = [:]
        var errors: [String] = []
        for (url, tags) in map {
            previous[url] = self.tags(of: url)
            do { try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey) } catch { errors.append(error.localizedDescription) }
        }
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { ops in ops.setTags(previous) }
        undoManager.setActionName(L("Tags ändern"))
        undoManager.endUndoGrouping()
        NotificationCenter.default.post(name: .filesChanged, object: nil)
        Self.showErrors(L("Tags konnten nicht gesetzt werden"), errors)
    }

    // MARK: - Copy / move with conflict questions and progress

    struct TransferItem {
        let source: URL
        let destination: URL
        let replacing: URL?
        /// What to select afterwards: the item itself, or the top folder it was merged into.
        let reported: URL
    }

    struct TransferPlan {
        var items: [TransferItem] = []
        /// Existing folders that received the content of a same-named folder (Windows-style merge).
        var merged: [URL] = []
        /// When moving: merged source folders, deepest first. They go to the Trash once they are empty.
        var emptiedSources: [URL] = []
    }

    private enum ConflictAction { case replace, skip, keepBoth }

    private func describe(_ url: URL) -> String {
        let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let what = isPlainFolder(url) ? L("Ordner") : Format.size(Int64(v?.fileSize ?? 0))
        return L("{Größe}, geändert am {Datum}", what, Format.date(v?.contentModificationDate))
    }

    /// nil = user pressed "Abbrechen".
    private func askConflict(existing: URL, incoming: URL, offerApplyAll: Bool) -> (ConflictAction, Bool)? {
        #if DEBUG
        if Self.debugReplaceConflicts { return (.replace, true) }
        #endif
        let alert = NSAlert()
        alert.messageText = L("„{Name}“ gibt es im Ziel schon.", existing.lastPathComponent)
        alert.informativeText = """
            \(L("Vorhanden: {Beschreibung}", describe(existing)))
            \(L("Neu: {Beschreibung}", describe(incoming)))

            \(TrashBin.isAvailable(for: existing) ? L("Bei „Ersetzen“ kommt das vorhandene Element in den Papierkorb.")
                                                 : L("Bei „Ersetzen“ wird das vorhandene Element endgültig gelöscht, denn auf diesem Laufwerk gibt es keinen Papierkorb."))
            """
        alert.icon = NSWorkspace.shared.icon(forFile: existing.path)
        alert.addButton(withTitle: L("Beide behalten"))
        alert.addButton(withTitle: L("Ersetzen"))
        alert.addButton(withTitle: L("Überspringen"))
        alert.addButton(withTitle: L("Abbrechen")).keyEquivalent = "\u{1b}"
        if offerApplyAll {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = L("Für alle weiteren Konflikte übernehmen")
        }
        let response = alert.runModal()
        let all = alert.suppressionButton?.state == .on
        switch response {
        case .alertFirstButtonReturn: return (.keepBoth, all)
        case .alertSecondButtonReturn: return (.replace, all)
        case .alertThirdButtonReturn: return (.skip, all)
        default: return nil
        }
    }

    /// Decides where every item goes and asks about name conflicts. nil = cancelled.
    /// Same-named folders are merged like on Windows: only same-named files inside lead to a question.
    func plan(_ sources: [URL], into folder: URL, kind: TransferKind) -> TransferPlan? {
        var plan = TransferPlan()
        var taken = Set<String>()
        var remembered: ConflictAction?
        var errors: [String] = []

        /// Returns false if the user pressed "Abbrechen".
        func add(_ source: URL, into folder: URL, reported: URL?) -> Bool {
            let parent = source.deletingLastPathComponent().standardizedFileURL
            if source.path == folder.path || folder.path.hasPrefix(source.path + "/") {
                errors.append(kind == .copy ? L("„{Name}“ kann nicht in sich selbst kopiert werden.", source.lastPathComponent)
                                           : L("„{Name}“ kann nicht in sich selbst verschoben werden.", source.lastPathComponent))
                return true
            }
            if parent.path == folder.path {
                if kind == .move { return true }   // already here
                let destination = uniqueURL(for: source, in: folder, suffix: L("{Name} - Kopie", ""), taken: taken)
                taken.insert(destination.path)
                plan.items.append(TransferItem(source: source, destination: destination, replacing: nil, reported: reported ?? destination))
                return true
            }
            var destination = folder.appendingPathComponent(source.lastPathComponent)
            var replacing: URL?

            // Folder onto a same-named folder: merge the contents.
            if exists(destination), !taken.contains(destination.path),
               isPlainFolder(source), isPlainFolder(destination),
               !source.path.hasPrefix(destination.path + "/"), !destination.path.hasPrefix(source.path + "/") {
                if reported == nil { plan.merged.append(destination) }
                let children = (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? []
                for child in children where child.lastPathComponent != ".DS_Store" {
                    if !add(child.standardizedFileURL, into: destination, reported: reported ?? destination) { return false }
                }
                if kind == .move { plan.emptiedSources.append(source) }
                return true
            }

            if exists(destination) || taken.contains(destination.path) {
                let action: ConflictAction
                if let remembered {
                    action = remembered
                } else {
                    guard let answer = askConflict(existing: destination, incoming: source, offerApplyAll: true) else { return false }
                    action = answer.0
                    if answer.1 { remembered = answer.0 }
                }
                switch action {
                case .skip:
                    return true
                case .replace where !taken.contains(destination.path) && !source.path.hasPrefix(destination.path + "/"):
                    replacing = destination
                case .replace, .keepBoth:
                    destination = uniqueURL(for: source, in: folder, taken: taken)
                }
            }
            taken.insert(destination.path)
            plan.items.append(TransferItem(source: source, destination: destination, replacing: replacing, reported: reported ?? destination))
            return true
        }

        let target = folder.standardizedFileURL
        for raw in sources {
            if !add(raw.standardizedFileURL, into: target, reported: nil) { return nil }
        }
        Self.showErrors(L("Hinweis"), errors)
        return plan
    }

    /// Info after a merge. Can be switched off with "Nicht mehr anzeigen".
    private func showMergeNotice(_ folders: [URL], kind: TransferKind) {
        guard !folders.isEmpty, !UserDefaults.standard.bool(forKey: "hideMergeNotice") else { return }
        let names = folders.prefix(5).map { quoted(FileManager.default.displayName(atPath: $0.path)) }.joined(separator: ", ")
        let text = (folders.count == 1 ? L("Den Ordner {Name} gab es im Ziel schon.", names) : L("Die Ordner {Namen} gab es im Ziel schon.", names))
            + " " + L("Der Inhalt wurde in den vorhandenen Ordner übernommen (zusammengeführt).")
            + " " + L("Gleichnamige Dateien darin wurden wie von dir gewählt behandelt.")
            + (kind == .move ? " " + L("Der leere Quellordner liegt im Papierkorb.") : "")
            + "\n\n" + L("Mit ⌘Z machst du alles rückgängig.")
        #if DEBUG
        if Self.collectedErrors != nil { Self.collectedErrors?.append("NOTICE: " + text); return }
        #endif
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L("Ordner zusammengeführt")
        alert.informativeText = text
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = L("Diesen Hinweis nicht mehr anzeigen")
        alert.runModal()
        if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: "hideMergeNotice") }
    }

    /// Copies or moves `sources` into `folder`. Big jobs show a progress window with "Abbrechen".
    /// `ownCopies`: the sources are temporary copies of ours (from a device). For the user this is a copy; undo trashes the results.
    func transfer(_ sources: [URL], into folder: URL, kind: TransferKind, ownCopies: Bool = false, completion: (([URL]) -> Void)? = nil) {
        guard folder.isFileURL, sources.allSatisfy(\.isFileURL) else { NSSound.beep(); return }   // devices: see DeviceStore.copy
        if TrashBin.contains(folder) {   // cut + paste or dragged into the Trash
            let outside = sources.filter { !TrashBin.contains($0) && !DirectoryReader.isSystemItem($0) }
            if kind == .move, !outside.isEmpty { trashItems(outside) } else { NSSound.beep() }
            completion?([])
            return
        }
        isTransferIdle = true
        guard let transferPlan = plan(sources, into: folder, kind: kind),
              !transferPlan.items.isEmpty || !transferPlan.merged.isEmpty else { return }
        isTransferIdle = false
        let items = transferPlan.items
        let target = FileManager.default.displayName(atPath: folder.path)
        let verb = kind == .copy || ownCopies ? L("Kopieren") : L("Verschieben")
        let job = ProgressJob(title: kind == .copy ? L("Kopieren nach „{Ordner}“", target) : L("Verschieben nach „{Ordner}“", target), itemCount: items.count)
        let panel = ProgressPanel(job: job)
        panel.showAfterDelay()

        DispatchQueue.global(qos: .userInitiated).async {
            let instant = items.map { kind == .move && self.sameVolume($0.source.deletingLastPathComponent(), $0.destination.deletingLastPathComponent()) }
            let sizes = items.indices.map { instant[$0] ? Int64(0) : Self.totalSize(of: items[$0].source) }
            job.setTotal(sizes.reduce(0, +))

            var changes: [FileChange] = []
            var errors: [String] = []
            var results: [URL] = []
            for (index, item) in items.enumerated() {
                if job.isCancelled { break }
                job.beginItem(index, name: item.source.lastPathComponent)
                do {
                    var setAside: URL?   // replaced item on a drive without a Trash: deleted only after the new one is safely there
                    if let old = item.replacing {
                        if TrashBin.isAvailable(for: old) {
                            let location = try self.trash(old)
                            changes.append(.trashed(original: old, trashURL: location))
                        } else {
                            let aside = old.deletingLastPathComponent().appendingPathComponent(".MFExplorer-\(UUID().uuidString)")
                            try self.fm.moveItem(at: old, to: aside)
                            setAside = aside
                        }
                    }
                    var arrived = false
                    defer {
                        if let setAside {
                            if arrived {
                                _ = try? self.fm.removeItem(at: setAside)   // agreed to with "Ersetzen"
                            } else {
                                // Copying failed: put the old one back (next to a leftover, if there is one).
                                let back = self.exists(item.destination) ? self.uniqueURL(for: item.destination, in: item.destination.deletingLastPathComponent()) : item.destination
                                _ = try? self.fm.moveItem(at: setAside, to: back)
                            }
                        }
                    }
                    if instant[index] {
                        try self.fm.moveItem(at: item.source, to: item.destination)
                        arrived = true
                        changes.append(ownCopies ? .created(item.destination) : .moved(from: item.source, to: item.destination))
                    } else {
                        let sourceHasTrash = kind == .copy || TrashBin.isAvailable(for: item.source)
                        try self.copyWithProgress(item.source, to: item.destination, job: job)
                        arrived = true
                        if !sourceHasTrash {
                            try self.finishMoveWithoutTrash(item, changes: &changes)
                        } else {
                            changes.append(.created(item.destination))
                        }
                        if kind == .move && sourceHasTrash {
                            let location = try self.trash(item.source)
                            changes.append(.trashed(original: item.source, trashURL: location))
                        }
                    }
                    if !results.contains(item.reported) { results.append(item.reported) }
                } catch {
                    if !job.isCancelled { errors.append(quoted(item.source.lastPathComponent) + ": " + error.localizedDescription) }
                }
                job.endItem(addingBytes: sizes[index])
            }
            // Moving merged folders: the emptied source folders go to the Trash (only if really empty).
            if kind == .move && !ownCopies && !job.isCancelled {
                for source in transferPlan.emptiedSources {
                    let left = ((try? self.fm.contentsOfDirectory(atPath: source.path)) ?? []).filter { $0 != ".DS_Store" }
                    guard left.isEmpty else { continue }
                    if let location = try? self.trash(source) {
                        changes.append(.trashed(original: source, trashURL: location))
                    } else if !TrashBin.isAvailable(for: source), rmdir(source.path) == 0 {   // removes only really empty folders
                        changes.append(.removedEmptyFolder(source))
                    }
                }
            }
            for merged in transferPlan.merged where !results.contains(merged) { results.append(merged) }
            let cancelled = job.isCancelled
            DispatchQueue.main.async {
                panel.close()
                self.registerUndo(changes, name: verb)
                Self.showErrors(kind == .copy ? L("Beim Kopieren gab es Probleme") : L("Beim Verschieben gab es Probleme"), errors)
                if !cancelled { self.showMergeNotice(transferPlan.merged, kind: ownCopies ? .copy : kind) }
                completion?(results)
            }
        }
    }

    /// Moving away from a drive without a Trash: the original is removed only if the copy is complete.
    private func finishMoveWithoutTrash(_ item: TransferItem, changes: inout [FileChange]) throws {
        let source = FolderStats.compute([item.source]) { false }, copy = FolderStats.compute([item.destination]) { false }
        guard source.files == copy.files, source.folders == copy.folders, source.bytes == copy.bytes else {
            changes.append(.created(item.destination))
            throw OpError(message: L("Die Kopie ist nicht vollständig. Das Original wurde deshalb nicht gelöscht."))
        }
        do {
            try fm.removeItem(at: item.source)
            changes.append(.moved(from: item.source, to: item.destination))
        } catch {
            changes.append(.created(item.destination))
            throw error
        }
    }

    /// Finished temporary copies from a device move to their place, with the usual questions about existing names.
    func takeOver(_ files: [URL], into folder: URL, completion: @escaping ([URL]) -> Void) {
        var called = false
        transfer(files, into: folder, kind: .move, ownCopies: true) { called = true; completion($0) }
        if !called, isTransferIdle { completion([]) }   // cancelled in the first question: transfer never calls back
    }

    static func totalSize(of url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        let v = try? url.resourceValues(forKeys: Set(keys))
        if v?.isRegularFile == true { return Int64(v?.fileSize ?? 0) }
        var total: Int64 = 0
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) {
            for case let child as URL in e {
                let cv = try? child.resourceValues(forKeys: Set(keys))
                if cv?.isRegularFile == true { total += Int64(cv?.fileSize ?? 0) }
            }
        }
        return total
    }

    private func copyWithProgress(_ source: URL, to destination: URL, job: ProgressJob) throws {
        guard let state = copyfile_state_alloc() else { throw OpError(message: L("Kopieren konnte nicht starten.")) }
        defer { copyfile_state_free(state) }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(copyProgressCallback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(job).toOpaque())
        // ACL | STAT | XATTR | DATA | RECURSIVE | EXCL (never overwrite) | NOFOLLOW_SRC | CLONE (instant on APFS)
        let bits: [UInt32] = [0, 1, 2, 3, 15, 17, 18, 24]
        let flags = copyfile_flags_t(bits.reduce(UInt32(0)) { $0 | (UInt32(1) << $1) })
        let result = copyfile(source.path, destination.path, state, flags)
        if result != 0 {
            let code = errno
            // Remove our half-finished copy (EEXIST: the item there is not ours).
            if code != EEXIST, exists(destination), (try? trash(destination)) == nil, !TrashBin.isAvailable(for: destination) {
                _ = try? fm.removeItem(at: destination)
            }
            if job.isCancelled { throw OpError(message: L("Abgebrochen")) }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
    }

    // MARK: - ZIP

    func compress(_ urls: [URL], completion: ((URL) -> Void)? = nil) {
        guard let first = urls.first else { return }
        let folder = first.deletingLastPathComponent()
        let name: String
        if urls.count == 1 {
            name = (isPlainFolder(first) ? first.lastPathComponent : (first.lastPathComponent as NSString).deletingPathExtension) + ".zip"
        } else {
            name = L("Archiv.zip")
        }
        let target = uniqueURL(in: folder, name: name, splitExtension: true)
        let process = Process()
        if urls.count == 1 {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, target.path]
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.currentDirectoryURL = folder
            process.arguments = ["-r", "-y", "-q", target.path] + urls.map(\.lastPathComponent)
        }
        runTool(process, title: L("Komprimieren …"), cleanup: target) { ok in
            guard ok else { return }
            self.registerUndo([.created(target)], name: L("Komprimieren"))
            completion?(target)
        }
    }

    func extract(_ zip: URL, completion: ((URL) -> Void)? = nil) {
        let folder = zip.deletingLastPathComponent()
        let temp = folder.appendingPathComponent(".MFExplorer-Entpacken-\(UUID().uuidString)")
        do { try fm.createDirectory(at: temp, withIntermediateDirectories: false) } catch {
            Self.showErrors(L("Entpacken nicht möglich"), [error.localizedDescription]); return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, temp.path]
        runTool(process, title: L("Entpacken …"), cleanup: temp) { ok in
            guard ok else { return }
            let contents = ((try? self.fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent != "__MACOSX" && $0.lastPathComponent != ".DS_Store" }
            do {
                let result: URL
                if contents.count == 1 {
                    // The archive holds one folder or file: put it right next to the ZIP.
                    result = self.uniqueURL(for: contents[0], in: folder)
                    try self.fm.moveItem(at: contents[0], to: result)
                    if (try? self.trash(temp)) == nil { rmdir(temp.path) }   // network drives have no Trash; rmdir only removes empty folders
                } else {
                    let base = (zip.lastPathComponent as NSString).deletingPathExtension
                    result = self.uniqueURL(in: folder, name: base, splitExtension: false)
                    try self.fm.moveItem(at: temp, to: result)
                }
                self.registerUndo([.created(result)], name: L("Entpacken"))
                completion?(result)
            } catch {
                Self.showErrors(L("Entpacken nicht möglich"), [error.localizedDescription])
            }
        }
    }

    private func runTool(_ process: Process, title: String, cleanup: URL, done: @escaping (Bool) -> Void) {
        let job = ProgressJob(title: title, itemCount: 1)
        job.onCancel = { if process.isRunning { process.terminate() } }
        let panel = ProgressPanel(job: job)
        panel.showAfterDelay()
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice
        DispatchQueue.global(qos: .userInitiated).async {
            var message: String?
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 && !job.isCancelled {
                    let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
                    message = String(data: data, encoding: .utf8) ?? L("Fehler {Nummer}", "\(process.terminationStatus)")
                }
            } catch {
                message = error.localizedDescription
            }
            DispatchQueue.main.async {
                panel.close()
                let ok = message == nil && !job.isCancelled
                if !ok, self.exists(cleanup) { _ = try? self.trash(cleanup) }
                if let message { Self.showErrors(L("Vorgang fehlgeschlagen"), [message]) }
                done(ok)
            }
        }
    }
}

// MARK: - Progress

private let copyProgressCallback: copyfile_callback_t = { what, stage, state, source, _, context in
    guard let context else { return COPYFILE_CONTINUE }
    let job = Unmanaged<ProgressJob>.fromOpaque(context).takeUnretainedValue()
    if job.isCancelled { return COPYFILE_QUIT }
    if what == COPYFILE_COPY_DATA && stage == COPYFILE_PROGRESS {
        var copied: off_t = 0
        copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
        job.setFileProgress(Int64(copied))
    } else if what == COPYFILE_RECURSE_FILE && stage == COPYFILE_FINISH {
        var info = stat()
        if let source, lstat(source, &info) == 0 { job.fileFinished(bytes: Int64(info.st_size)) }
    } else if what == COPYFILE_RECURSE_FILE && stage == COPYFILE_START, let source {
        job.setCurrentFile((String(cString: source) as NSString).lastPathComponent)
    } else if stage == COPYFILE_ERR {
        return COPYFILE_QUIT
    }
    return COPYFILE_CONTINUE
}

/// Thread-safe progress counters shared between the worker and the progress window.
final class ProgressJob {
    let title: String
    let itemCount: Int
    var onCancel: (() -> Void)?
    private let lock = NSLock()
    private var total: Int64 = 0
    private var itemBase: Int64 = 0      // bytes of finished items
    private var fileBase: Int64 = 0      // bytes of finished files inside the current item
    private var fileProgress: Int64 = 0
    private var itemIndex = 0
    private var currentName = ""
    private var cancelled = false

    init(title: String, itemCount: Int) {
        self.title = title
        self.itemCount = itemCount
    }

    var isCancelled: Bool { lock.withLock { cancelled } }

    func cancel() {
        lock.withLock { cancelled = true }
        onCancel?()
    }

    func setTotal(_ bytes: Int64) { lock.withLock { total = bytes } }

    func beginItem(_ index: Int, name: String) {
        lock.withLock { itemIndex = index; currentName = name; fileBase = 0; fileProgress = 0 }
    }

    func endItem(addingBytes bytes: Int64) {
        lock.withLock { itemBase += bytes; fileBase = 0; fileProgress = 0 }
    }

    func setCurrentFile(_ name: String) { lock.withLock { currentName = name } }
    func setFileProgress(_ bytes: Int64) { lock.withLock { fileProgress = bytes } }
    func fileFinished(bytes: Int64) { lock.withLock { fileBase += bytes; fileProgress = 0 } }

    struct Snapshot { let done: Int64; let total: Int64; let index: Int; let name: String }

    func snapshot() -> Snapshot {
        lock.withLock { Snapshot(done: itemBase + fileBase + fileProgress, total: total, index: itemIndex, name: currentName) }
    }
}

/// Small window with a progress bar. Only appears if the job takes longer than half a second.
final class ProgressPanel: NSObject {
    private let job: ProgressJob
    private var panel: NSPanel?
    private var timer: Timer?
    private var finished = false
    private let bar = NSProgressIndicator()
    private let nameLabel = NSTextField(labelWithString: "")
    private let bytesLabel = NSTextField(labelWithString: "")

    init(job: ProgressJob) {
        self.job = job
    }

    func showAfterDelay() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            if !finished { show() }
        }
    }

    private func show() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 140),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = job.title
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        let titleLabel = NSTextField(labelWithString: job.title)
        titleLabel.font = .boldSystemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.textColor = .secondaryLabelColor
        bytesLabel.textColor = .secondaryLabelColor
        bytesLabel.font = .systemFont(ofSize: 11)
        bar.style = .bar
        bar.minValue = 0
        bar.maxValue = 1
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        let cancel = NSButton(title: L("Abbrechen"), target: self, action: #selector(cancelPressed(_:)))
        cancel.keyEquivalent = "\u{1b}"

        let stack = NSStackView(views: [titleLabel, nameLabel, bar, bytesLabel, cancel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        stack.setCustomSpacing(12, after: bytesLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = stack
        bar.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        cancel.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -20).isActive = true

        panel.center()
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
        update()
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in self?.update() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func update() {
        let s = job.snapshot()
        nameLabel.stringValue = job.itemCount > 1 ? L("Element {Nummer} von {Anzahl}: {Name}", "\(s.index + 1)", "\(job.itemCount)", s.name) : s.name
        if s.total > 0 {
            if bar.isIndeterminate { bar.isIndeterminate = false; bar.stopAnimation(nil) }
            bar.doubleValue = min(1, Double(s.done) / Double(s.total))
            bytesLabel.stringValue = L("{Größe} von {Größe}", Format.size(s.done), Format.size(s.total))
        } else {
            bytesLabel.stringValue = ""
        }
    }

    @objc private func cancelPressed(_ sender: Any?) {
        job.cancel()
        nameLabel.stringValue = L("Wird abgebrochen …")
    }

    func close() {
        finished = true
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

// MARK: - Clipboard (Cut / Copy / Paste)

/// Copy puts the files on the normal clipboard (Finder can paste them too).
/// Cut is remembered here; pasting after a cut moves instead of copying.
final class FileClipboard {
    static let shared = FileClipboard()
    private var cutURLs: Set<URL> = []
    private var cutChangeCount = -1

    func write(_ urls: [URL], cut: Bool) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls.map { $0 as NSURL })
        cutURLs = cut ? Set(urls.map(\.standardizedFileURL)) : []
        cutChangeCount = pb.changeCount
        NotificationCenter.default.post(name: .clipboardChanged, object: nil)
    }

    var isCutActive: Bool {
        !cutURLs.isEmpty && NSPasteboard.general.changeCount == cutChangeCount
    }

    func isCut(_ url: URL) -> Bool {
        isCutActive && cutURLs.contains(url.standardizedFileURL)
    }

    // Photos on a device: kept as addresses, the copying happens when pasting.
    private static let deviceType = NSPasteboard.PasteboardType("io.github.philippkom.mfexplorer.device-copy")

    func write(device urls: [URL], asJPG: Bool) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setPropertyList(["urls": urls.map(\.absoluteString), "jpg": asJPG], forType: Self.deviceType)
        cutURLs = []
        NotificationCenter.default.post(name: .clipboardChanged, object: nil)
    }

    var deviceItems: (urls: [URL], asJPG: Bool)? {
        guard let list = NSPasteboard.general.propertyList(forType: Self.deviceType) as? [String: Any],
              let urls = (list["urls"] as? [String])?.compactMap(URL.init(string:)), !urls.isEmpty else { return nil }
        return (urls, list["jpg"] as? Bool ?? false)
    }

    var hasFiles: Bool {
        if deviceItems != nil { return true }
        return hasNormalFiles
    }

    private var hasNormalFiles: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    func readURLs() -> [URL] {
        (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    func finishCut() {
        cutURLs = []
        NSPasteboard.general.clearContents()
        NotificationCenter.default.post(name: .clipboardChanged, object: nil)
    }
}

// MARK: - Drag & drop rules (shared by the list and the tree)

enum DropRules {
    static func urls(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    static func deviceURLs(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: DeviceDragItem.type) }.compactMap(URL.init(string:))
    }

    static func hasPromises(_ info: NSDraggingInfo) -> Bool {
        let types = Set(NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        return !(info.draggingPasteboard.types ?? []).filter(types.contains).isEmpty
    }

    /// Same drive = move, other drive = copy. Option forces copy, Command forces move.
    static func kind(for urls: [URL], into folder: URL, info: NSDraggingInfo) -> TransferKind {
        let mods = NSEvent.modifierFlags
        if mods.contains(.option) { return .copy }
        if mods.contains(.command) { return .move }
        let mask = info.draggingSourceOperationMask
        if !mask.contains(.move) && !mask.contains(.generic) { return .copy }
        guard let first = urls.first else { return .copy }
        if urls.contains(where: DirectoryReader.isSystemItem) { return .copy }   // apps of macOS can't be moved
        return FileOps.shared.sameVolume(first.deletingLastPathComponent(), folder) ? .move : .copy
    }

    static func operation(_ info: NSDraggingInfo, into folder: URL) -> NSDragOperation {
        let list = urls(info)
        // Copying onto a device is not possible. Accept the drop anyway, to explain it and offer AirDrop.
        if folder.isDevice { return list.isEmpty || !deviceURLs(info).isEmpty ? [] : .copy }
        if !deviceURLs(info).isEmpty { return TrashBin.contains(folder) ? [] : .copy }
        if TrashBin.contains(folder) {
            return list.contains { TrashBin.contains($0) || DirectoryReader.isSystemItem($0) } || list.isEmpty ? [] : .move
        }
        if list.isEmpty { return hasPromises(info) ? .copy : [] }
        let target = folder.standardizedFileURL.path
        for url in list {
            let path = url.standardizedFileURL.path
            if path == target || target.hasPrefix(path + "/") { return [] }
        }
        let kind = kind(for: list, into: folder, info: info)
        if kind == .move && list.allSatisfy({ $0.deletingLastPathComponent().standardizedFileURL.path == target }) { return [] }
        return kind == .copy ? .copy : .move
    }

    /// While dragging over our list or tree, show each file as a clean row (icon + name), like Windows.
    static func showAsRows(_ info: NSDraggingInfo, in view: NSView, width: CGFloat, rowHeight: CGFloat) {
        info.draggingFormation = .list
        let size = NSSize(width: width, height: rowHeight)
        info.enumerateDraggingItems(options: [.clearNonenumeratedImages], for: view, classes: [NSURL.self],
                                    searchOptions: [.urlReadingFileURLsOnly: true]) { item, _, _ in
            guard let url = (item.item as? NSURL) as URL? else { return }
            item.draggingFrame = NSRect(origin: item.draggingFrame.origin, size: size)
            item.imageComponentsProvider = { rowImage(for: url, size: size) }
        }
    }

    private static func rowImage(for url: URL, size: NSSize) -> [NSDraggingImageComponent] {
        let icon = NSDraggingImageComponent(key: .icon)
        icon.contents = NSWorkspace.shared.icon(forFile: url.path)
        icon.frame = NSRect(x: 4, y: (size.height - 16) / 2, width: 16, height: 16)

        let name = FileManager.default.displayName(atPath: url.path)
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
        let textSize = (name as NSString).size(withAttributes: attributes)
        let width = min(ceil(textSize.width), size.width - 30)
        let text = NSImage(size: NSSize(width: width, height: ceil(textSize.height)), flipped: false) { rect in
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            var attrs = attributes
            attrs[.paragraphStyle] = style
            (name as NSString).draw(in: rect, withAttributes: attrs)
            return true
        }
        let label = NSDraggingImageComponent(key: .label)
        label.contents = text
        label.frame = NSRect(x: 26, y: (size.height - text.size.height) / 2, width: text.size.width, height: text.size.height)
        return [icon, label]
    }

    static func accept(_ info: NSDraggingInfo, into folder: URL, completion: (([URL]) -> Void)? = nil) -> Bool {
        let fromDevice = deviceURLs(info)
        if !fromDevice.isEmpty {
            DispatchQueue.main.async { DeviceStore.shared.copy(fromDevice, into: folder, asJPG: false, completion: completion) }
            return true
        }
        let list = urls(info)
        if folder.isDevice {
            DispatchQueue.main.async { DeviceStore.shared.refuseCopy(list, onto: folder) }
            return true
        }
        if !list.isEmpty {
            let kind = TrashBin.contains(folder) ? .move : kind(for: list, into: folder, info: info)
            // Let the drag finish first, then ask questions / show progress.
            DispatchQueue.main.async {
                FileOps.shared.transfer(list, into: folder, kind: kind, completion: completion)
            }
            return true
        }
        // Files "promised" by other apps (e.g. Mail attachments): receive into a temp folder, then move in.
        guard let receivers = info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
              !receivers.isEmpty,
              let temp = try? FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        else { return false }
        let expected = receivers.reduce(0) { $0 + max(1, $1.fileNames.count) }
        var received: [URL] = []
        var finished = 0
        let queue = OperationQueue()
        for receiver in receivers {
            receiver.receivePromisedFiles(atDestination: temp, options: [:], operationQueue: queue) { url, error in
                DispatchQueue.main.async {
                    if error == nil { received.append(url) }
                    finished += 1
                    if finished == expected {
                        FileOps.shared.transfer(received, into: folder, kind: .move, completion: completion)
                    }
                }
            }
        }
        return true
    }
}
