import AppKit

/// The Trash as Finder shows it: the one in the home folder, iCloud Drive's and those of connected drives together.
enum TrashBin {
    #if DEBUG
    /// Tests use their own fake Trash and never touch the real one.
    static var testRoot: URL?
    #endif

    /// The folder that stands for "Papierkorb" in the sidebar.
    static var home: URL {
        #if DEBUG
        if let testRoot { return testRoot }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
    }

    /// All folders whose contents are "in the Trash". The first one is `home`.
    static var roots: [URL] {
        #if DEBUG
        if let testRoot { return [testRoot] }
        #endif
        let fm = FileManager.default
        var list = [home, fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/.Trash")]
        let volumes = fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsLocalKey], options: [.skipHiddenVolumes]) ?? []
        for volume in volumes where volume.path != "/" {
            guard (try? volume.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == true else { continue }
            list.append(volume.appendingPathComponent(".Trashes/\(getuid())"))
        }
        return [list[0]] + list.dropFirst().filter(DirectoryReader.isDirectory)
    }

    static func isHome(_ url: URL) -> Bool { url.standardizedFileURL.path == home.path }

    /// The Trash itself or anything inside it.
    static func contains(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        #if DEBUG
        if let testRoot { return path == testRoot.path || path.hasPrefix(testRoot.path + "/") }
        #endif
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for root in [home + "/.Trash", home + "/Library/Mobile Documents/com~apple~CloudDocs/.Trash"] where path == root || path.hasPrefix(root + "/") { return true }
        let parts = path.split(separator: "/")   // Volumes / <drive> / .Trashes / <user id>
        return parts.count >= 4 && parts[0] == "Volumes" && parts[2] == ".Trashes" && parts[3] == "\(getuid())"
    }

    /// False on drives without a Trash (many servers). `url` must exist.
    static func isAvailable(for url: URL) -> Bool {
        do {
            _ = try FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: false)
            return true
        } catch {
            return !isNoTrashError(error)
        }
    }

    static func isNoTrashError(_ error: Error) -> Bool {
        (error as NSError).domain == NSCocoaErrorDomain && (error as NSError).code == NSFeatureUnsupportedError
    }

    /// The only items that may ever be deleted for good: things inside the Trash, or on a drive that has none.
    static func mayDeleteForGood(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        // Never a whole drive, and no folder that has a drive connected inside it.
        let path = url.standardizedFileURL.path
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []
        if volumes.contains(where: { $0.path == path || $0.path.hasPrefix(path == "/" ? "/" : path + "/") }) { return false }
        if contains(url) { return !roots.contains { $0.standardizedFileURL.path == url.standardizedFileURL.path } }
        return FileOps.shared.exists(url) && !isAvailable(for: url)
    }

    /// Everything that "Papierkorb leeren" deletes.
    static func items() throws -> [URL] {
        var result: [URL] = []
        for (index, root) in roots.enumerated() {
            do {
                result += try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { $0.lastPathComponent != ".DS_Store" }
            } catch {
                if index == 0 { throw error }   // other drives: just leave them out
            }
        }
        return result
    }
}

extension FileOps {
    #if DEBUG
    /// Self-test: answer for the "delete for good?" question, and what was asked.
    static var debugDeleteAnswer: Bool?
    static var debugQuestions: [String] = []
    #endif

    /// Always asks – this can't be switched off, because there is no way back.
    func confirmDelete(_ title: String, _ text: String, button: String) -> Bool {
        #if DEBUG
        Self.debugQuestions.append(title + " " + text)
        if let answer = Self.debugDeleteAnswer { return answer }
        #endif
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = text
        let delete = alert.addButton(withTitle: button)
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""   // Return must not delete by accident
        alert.addButton(withTitle: L("Abbrechen")).keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func amountText(_ urls: [URL]) -> String {
        urls.count == 1 ? L("„{Name}“ wird endgültig gelöscht. Das lässt sich nicht rückgängig machen.", FileManager.default.displayName(atPath: urls[0].path))
                        : L("{Anzahl} Elemente werden endgültig gelöscht. Das lässt sich nicht rückgängig machen.", "\(urls.count)")
    }

    /// "Papierkorb leeren …"
    func emptyTrash(completion: (() -> Void)? = nil) {
        let items: [URL]
        do { items = try TrashBin.items() } catch {
            Self.showErrors(L("Kein Zugriff auf den Papierkorb"), [L("macOS erlaubt das erst mit dem Festplattenvollzugriff (Systemeinstellungen → Datenschutz & Sicherheit)."),
                                                                L("Schon eingeschaltet? Dann entferne MFExplorer dort mit „−“, füge es mit „+“ neu hinzu und starte die App neu.")])
            return
        }
        guard !items.isEmpty else {
            let alert = NSAlert()
            alert.messageText = L("Der Papierkorb ist schon leer.")
            alert.runModal()
            return
        }
        var text = Self.amountText(items)
        if items.contains(where: { !$0.path.hasPrefix(TrashBin.home.path + "/") }) {
            text += "\n\n" + L("Das betrifft auch gelöschte Dateien aus iCloud Drive und auf angeschlossenen Laufwerken.")
        }
        guard confirmDelete(L("Papierkorb leeren?"), text, button: L("Papierkorb leeren")) else { return }
        deleteForGood(items, completion: completion)
    }

    /// "Sofort löschen …" for items in the Trash or on a drive without one.
    func askAndDelete(_ urls: [URL], completion: (() -> Void)? = nil) {
        let allowed = urls.filter(TrashBin.mayDeleteForGood)
        guard !allowed.isEmpty else { NSSound.beep(); return }
        var text = Self.amountText(allowed)
        if !allowed.allSatisfy(TrashBin.contains) { text = L("Auf diesem Laufwerk gibt es keinen Papierkorb.") + " " + text }
        guard confirmDelete(L("Endgültig löschen?"), text, button: L("Sofort löschen")) else { return }
        deleteForGood(allowed, completion: completion)
    }

    /// Private on purpose: only reachable after the question above.
    private func deleteForGood(_ urls: [URL], completion: (() -> Void)?) {
        let job = ProgressJob(title: L("Wird gelöscht …"), itemCount: urls.count)
        let panel = ProgressPanel(job: job)
        panel.showAfterDelay()
        DispatchQueue.global(qos: .userInitiated).async {
            var errors: [String] = []
            for (index, url) in urls.enumerated() where !job.isCancelled {
                job.beginItem(index, name: url.lastPathComponent)
                guard TrashBin.mayDeleteForGood(url) else { continue }   // checked again right before deleting
                do { try FileManager.default.removeItem(at: url) } catch { errors.append(quoted(url.lastPathComponent) + ": " + error.localizedDescription) }
            }
            DispatchQueue.main.async {
                panel.close()
                NotificationCenter.default.post(name: .filesChanged, object: nil)
                Self.showErrors(L("Nicht alles konnte gelöscht werden"), errors)
                completion?()
            }
        }
    }
}
