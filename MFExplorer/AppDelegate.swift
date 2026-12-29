import AppKit
import Sparkle
import Quartz

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static var instance: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        instance = delegate
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    private var windowControllers: [MainWindowController] = []

    /// Sparkle: checks the appcast on GitHub for new versions and installs them.
    /// Not started in debug builds, so test runs never show update dialogs.
    private lazy var updaterController: SPUStandardUpdaterController = {
        #if DEBUG
        let start = false
        #else
        let start = true
        #endif
        return SPUStandardUpdaterController(startingUpdater: start, updaterDelegate: nil, userDriverDelegate: nil)
    }()

    static var updater: SPUUpdater? { instance?.updaterController.updater }

    @objc func checkForUpdates(_ sender: Any?) {
        updaterController.checkForUpdates(sender)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = updaterController
        #if DEBUG
        // `-debugTrashRoot <folder>`: show a dummy folder as the Trash (README pictures)
        if let path = UserDefaults.standard.string(forKey: "debugTrashRoot") { TrashBin.testRoot = URL(fileURLWithPath: path) }
        #endif
        NSApp.mainMenu = MainMenu.build()
        openWindow(at: startURL())
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        scheduleDebugSnapshot()
        if let path = UserDefaults.standard.string(forKey: "tabTest") { runTabTest(log: path) }
        if let path = UserDefaults.standard.string(forKey: "spaceTest") { runSpaceTest(log: path) }
        if let path = UserDefaults.standard.string(forKey: "closeTest") { runCloseTest(log: path) }
        if let path = UserDefaults.standard.string(forKey: "searchTest") { runSearchTest(log: path) }
        if let path = UserDefaults.standard.string(forKey: "feedbackTest") { Feedback.runTest(log: path) }
        if let path = UserDefaults.standard.string(forKey: "watchTest"), let controller = windowControllers.first {
            let test = DebugWatchTest(controller: controller, logPath: path)
            Task { @MainActor in await test.run() }
        }
        if let path = UserDefaults.standard.string(forKey: "networkTest"), let controller = windowControllers.first {
            let test = DebugNetworkTest(controller: controller, logPath: path, server: UserDefaults.standard.string(forKey: "networkTestServer") ?? "")
            Task { @MainActor in await test.run() }
        }
        if let path = UserDefaults.standard.string(forKey: "trashTest"), let controller = windowControllers.first {
            let test = DebugTrashTest(controller: controller, logPath: path)
            Task { @MainActor in await test.run() }
        }
        if let path = UserDefaults.standard.string(forKey: "deviceTest"), let controller = windowControllers.first {
            let test = DebugDeviceTest(controller: controller, logPath: path)
            Task { @MainActor in await test.run() }
        }
        if let path = UserDefaults.standard.string(forKey: "deviceEmptyTest"), let controller = windowControllers.first {
            let test = DebugDeviceTest(controller: controller, logPath: path)
            Task { @MainActor in await test.emptyFolders() }
        }
        if let path = UserDefaults.standard.string(forKey: "deviceSpeed"), let controller = windowControllers.first {
            let test = DebugDeviceTest(controller: controller, logPath: path)
            Task { @MainActor in await test.measure() }
        }
        if let path = UserDefaults.standard.string(forKey: "columnTest"), let controller = windowControllers.first {
            let test = DebugColumnTest(controller: controller, logPath: path)
            Task { @MainActor in await test.run() }
        }
        if let path = UserDefaults.standard.string(forKey: "textDump"), let controller = windowControllers.first {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { DebugTextDump.run(controller, to: path) }
        }
        if let path = UserDefaults.standard.string(forKey: "selfTest") {
            selfTest = DebugSelfTest(logPath: path)
            selfTest?.run()
        }
        #endif
    }

    #if DEBUG
    private var selfTest: DebugSelfTest?

    /// Test: search `-searchTestWord` in the start folder, wait until finished, write results + Fundstelle.
    private func runSearchTest(log path: String) {
        let word = UserDefaults.standard.string(forKey: "searchTestWord") ?? "Umsatz"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let controller = self?.windowControllers.first else { return }
            let list = controller.fileListVC
            controller.window?.makeKeyAndOrderFront(nil)
            let started = Date()
            list.startSearch(word, in: controller.currentURL)
            func poll() {
                if list.isSearchRunning && Date().timeIntervalSince(started) < 20 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { poll() }
                    return
                }
                let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
                _ = list.debugSearchReport()   // starts reading the lines
                if UserDefaults.standard.bool(forKey: "searchTestOpenLocation"), let hit = list.items.first(where: { !$0.isFolder }) {
                    // Simulates right-click > "Speicherort öffnen" on the first file.
                    let item = NSMenuItem()
                    item.representedObject = ActionContext(urls: [hit.url], folder: controller.currentURL)
                    controller.openContainingFolder(item)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        let windows = self?.windowControllers ?? []
                        let newWindow = windows.last
                        let lines = [
                            "windows=\(windows.count) (erwartet 2)",
                            "altes Fenster sucht noch: \(controller.fileListVC.searchQuery != nil) treffer=\(controller.fileListVC.items.count)",
                            "neues Fenster Ordner: \(newWindow?.currentURL.path ?? "-") (erwartet \(hit.url.deletingLastPathComponent().path))",
                            "neues Fenster markiert: \(newWindow?.fileListVC.selectedItems.map(\.url.lastPathComponent) ?? []) (erwartet [\(hit.url.lastPathComponent)])",
                            "neues Fenster ist vorne: \(newWindow?.window?.isKeyWindow == true)",
                        ]
                        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
                        NSApp.terminate(nil)
                    }
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    let lines = ["running=\(list.isSearchRunning) after \(seconds)s"] + list.debugSearchReport()
                    try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
                    NSApp.terminate(nil)
                }
            }
            poll()
        }
    }

    // MARK: Preview window tests

    private func previewPanels() -> [NSWindow] { NSApp.windows.filter { $0 is QuickLookPanel && $0.isVisible } }
    private func systemQuickLookOpen() -> Bool { QLPreviewPanel.sharedPreviewPanelExists() && (QLPreviewPanel.shared()?.isVisible ?? false) }

    private func sendKey(_ code: UInt16, to window: NSWindow?) {
        let chars: String
        switch code {
        case 125: chars = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        case 126: chars = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        case 123: chars = String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!))
        case 124: chars = String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))
        case 53: chars = "\u{1b}"
        default: chars = " "
        }
        let mods: NSEvent.ModifierFlags = (123...126).contains(code) ? [.numericPad, .function] : []
        guard let window, let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                                                       windowNumber: window.windowNumber, context: nil, characters: chars,
                                                       charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
        window.sendEvent(event)
    }

    private func after(_ delay: Double, _ body: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: body)
    }

    /// Test: space on a folder → info (picture saved), on a file → file preview, space again → closed.
    private func runSpaceTest(log path: String) {
        let picture = (path as NSString).deletingPathExtension + ".png"
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool) { lines.append((ok ? "PASS " : "FAIL ") + name) }
        after(1.5) { [weak self] in
            guard let self, let controller = self.windowControllers.first else { return }
            let root = controller.currentURL
            let ql = controller.debugQuickLook
            controller.fileListVC.load(root, select: [root.appendingPathComponent("Projekte")])
            self.after(1) {
                controller.toggleQuickLook(nil)
                self.after(2.5) {
                    check("Ordner → Vorschaufenster mit Ordner-Infos (\(self.previewPanels().first?.title ?? "-"))", self.previewPanels().count == 1 && ql.showsFolder)
                    if let view = self.previewPanels().first?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: picture))
                    }
                    controller.fileListVC.load(root, select: [root.appendingPathComponent("Notiz.txt")])
                    self.after(2) {
                        check("Datei → dasselbe Fenster zeigt die Datei", self.previewPanels().count == 1 && !ql.showsFolder && ql.currentURL?.lastPathComponent == "Notiz.txt")
                        controller.toggleQuickLook(nil)
                        self.after(1.5) {
                            check("Leertaste → zu", self.previewPanels().isEmpty)
                            check("macOS-Schnellansicht nie geöffnet", !self.systemQuickLookOpen())
                            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
                            NSApp.terminate(nil)
                        }
                    }
                }
            }
        }
    }

    /// Test: like the user – ↓/↑ quickly through folders and files, then one click on X, then Esc, then ←/→ paging.
    private func runCloseTest(log path: String) {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool) { lines.append((ok ? "PASS " : "FAIL ") + name) }
        after(1.5) { [weak self] in
            guard let self, let controller = self.windowControllers.first else { return }
            let root = controller.currentURL
            let ql = controller.debugQuickLook
            controller.fileListVC.load(root, select: [root.appendingPathComponent("Fotos")])
            self.after(1) {
                controller.toggleQuickLook(nil)
                var delay = 1.0
                for code: UInt16 in [125, 125, 125, 125, 125, 126, 126, 126] {
                    delay += 0.35
                    self.after(delay) {
                        self.sendKey(code, to: NSApp.keyWindow)
                        lines.append("  \(code == 125 ? "↓" : "↑") Fenster: \(self.previewPanels().count), zeigt: \(ql.currentURL?.lastPathComponent ?? "-"), macOS-Schnellansicht: \(self.systemQuickLookOpen())")
                    }
                }
                self.after(delay + 1.2) {
                    check("immer nur ein Vorschaufenster, keine macOS-Schnellansicht", self.previewPanels().count == 1 && !self.systemQuickLookOpen())
                    check("Vorschaufenster ist vorne", NSApp.keyWindow is QuickLookPanel)
                    self.previewPanels().first?.performClose(nil)   // one click on X
                    self.after(1) {
                        check("ein Klick auf X schließt", self.previewPanels().isEmpty)
                        controller.toggleQuickLook(nil)
                        self.after(1) {
                            self.sendKey(53, to: self.previewPanels().first)   // Esc
                            self.after(1) {
                                check("Esc schließt", self.previewPanels().isEmpty)
                                // several files selected → ←/→ pages through them
                                controller.fileListVC.load(root, select: ["Datei 1.txt", "Datei 2.txt", "Notiz.txt"].map { root.appendingPathComponent($0) })
                                self.after(1) {
                                    controller.toggleQuickLook(nil)
                                    self.after(1) {
                                        let first = ql.currentURL?.lastPathComponent
                                        self.sendKey(124, to: self.previewPanels().first)   // →
                                        self.after(0.5) {
                                            let second = ql.currentURL?.lastPathComponent
                                            check("→ blättert weiter (\(first ?? "-") → \(second ?? "-"), Titel: \(self.previewPanels().first?.title ?? "-"))", first != nil && second != nil && first != second)
                                            self.sendKey(49, to: self.previewPanels().first)   // space
                                            self.after(1) {
                                                check("Leertaste schließt", self.previewPanels().isEmpty)
                                                try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
                                                NSApp.terminate(nil)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Test: open 3 tabs, close one, check that the app and the other 2 tabs are still there.
    private func runTabTest(log path: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, let first = self.windowControllers.first else { return }
            first.newWindowForTab(nil)
            first.newWindowForTab(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let before = self.windowControllers.count
                self.windowControllers.last?.window?.performClose(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    let after = self.windowControllers.count
                    let tabs = self.windowControllers.first?.window?.tabbedWindows?.count ?? 1
                    let ok = before == 3 && after == 2
                    let titles = self.windowControllers.map { "[\($0.window?.title ?? "") | Tab: \($0.window?.tab.title ?? "")]" }.joined(separator: " ")
                    try? "\(ok ? "PASS" : "FAIL") tabs before=\(before) after=\(after) tabGroup=\(tabs) \(titles)".write(toFile: path, atomically: true, encoding: .utf8)
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// Test helper: `-snapshotPath <file.png>` saves a picture of the window after launch.
    /// `-debugReveal YES` presses "Im Baum zeigen" first. Only in debug builds.
    private func scheduleDebugSnapshot() {
        let defaults = UserDefaults.standard
        guard let path = defaults.string(forKey: "snapshotPath") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let controller = self?.windowControllers.first, let mainView = controller.window?.contentView else { return }
            // `-debugWindowSize 1100x700`: fixed size for README pictures (without saving it as the user's window size)
            if let size = defaults.string(forKey: "debugWindowSize")?.split(separator: "x").compactMap({ Double($0) }),
               size.count == 2, let window = controller.window {
                window.setFrameAutosaveName("")
                window.setFrame(NSRect(x: 100, y: 100, width: size[0], height: size[1]), display: true)
            }
            if defaults.bool(forKey: "debugReveal") {
                controller.revealInTree(nil)
                controller.sidebarVC.outline.deselectAll(nil)   // selection looks black on these pictures
            }
            if let preview = defaults.string(forKey: "debugPreview") { controller.debugSetPreviewVisible(preview == "on") }
            if let query = defaults.string(forKey: "debugSearch") {
                controller.fileListVC.startSearch(query, in: controller.currentURL)
            }
            // `-snapshotWindowFrame YES`: whole window including the title bar (for README pictures)
            var view = defaults.bool(forKey: "snapshotWindowFrame") ? (mainView.superview ?? mainView) : mainView
            if defaults.bool(forKey: "debugSettings") {
                SettingsWindowController.show()
                if let settingsView = NSApp.windows.first(where: { $0.title == L("Einstellungen") })?.contentView { view = settingsView }
            }
            if let path = defaults.string(forKey: "debugDevicePath"), let device = DeviceStore.shared.devices.first, let id = device.url.host {
                let url = DeviceStore.url(id, path)
                controller.navigate(to: url, record: false)
                controller.sidebarVC.reveal(url.deletingLastPathComponent())
                controller.sidebarVC.outline.deselectAll(nil)
            }
            if defaults.bool(forKey: "debugColumns") {
                controller.chooseColumns(nil)
                if let chooser = ColumnChooserWindowController.debugView { view = chooser }
            }
            if let name = defaults.string(forKey: "debugSelect") {
                controller.fileListVC.load(controller.currentURL, select: [controller.currentURL.appendingPathComponent(name)])
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.8, defaults.double(forKey: "debugSnapDelay"))) {
                // `-debugScale 2`: sharp pictures also when the window is on a normal (non-Retina) screen
                let scale = Int(defaults.double(forKey: "debugScale"))
                let sharp = scale > 1 ? NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale,
                                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) : nil
                sharp?.size = view.bounds.size
                guard let rep = sharp ?? view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                if defaults.bool(forKey: "debugNeedsActive"), !NSApp.isActive { NSApp.terminate(nil); return }   // the script tries again
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
        }
    }
    #endif

    func applicationWillTerminate(_ notification: Notification) { DeviceStore.shared.stop() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Start folder: `-startPath <path>` launch argument (used for testing), otherwise from the settings.
    private func startURL() -> URL {
        let settings = Settings.shared
        var candidates: [String?] = [UserDefaults.standard.string(forKey: "startPath")]
        switch settings.startFolderMode {
        case "last": candidates.append(settings.lastFolderPath)
        case "custom": candidates.append(settings.startFolderPath)
        default: break
        }
        for case let raw? in candidates {
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
            if DirectoryReader.isDirectory(url) { return url }
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    @objc func showSettings(_ sender: Any?) {
        SettingsWindowController.show()
    }

    @objc func newWindow(_ sender: Any?) {
        let current = (NSApp.keyWindow?.windowController as? MainWindowController)?.currentURL
        openWindow(at: current ?? FileManager.default.homeDirectoryForCurrentUser)
    }

    /// Creates a window (used for new windows and new tabs) and keeps it alive until it is closed.
    func makeController(at url: URL, select: [URL] = []) -> MainWindowController {
        let controller = MainWindowController(url: url, select: select)
        controller.onClose = { [weak self, weak controller] in
            self?.windowControllers.removeAll { $0 === controller }
        }
        windowControllers.append(controller)
        return controller
    }

    func openWindow(at url: URL, select: [URL] = []) {
        let previousWindow = NSApp.keyWindow ?? windowControllers.last?.window
        let controller = makeController(at: url, select: select)
        if let previous = previousWindow, let window = controller.window {
            window.setFrameTopLeftPoint(NSPoint(x: previous.frame.minX + 26, y: previous.frame.maxY - 26))
        }
        controller.showWindow(nil)
    }
}

enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()

        func item(_ title: String, _ action: Selector?, _ key: String = "",
                  _ mods: NSEvent.ModifierFlags = .command, object: Any? = nil) -> NSMenuItem {
            let m = NSMenuItem(title: title, action: action, keyEquivalent: key)
            m.keyEquivalentModifierMask = mods
            m.representedObject = object
            return m
        }
        @discardableResult
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let holder = NSMenuItem()
            let menu = NSMenu(title: title)
            items.forEach { menu.addItem($0) }
            holder.submenu = menu
            main.addItem(holder)
            return menu
        }
        let sep = { NSMenuItem.separator() }
        let up = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        submenu("MFExplorer", [
            item(L("Über MFExplorer"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            item(L("Nach Updates suchen …"), #selector(AppDelegate.checkForUpdates(_:))),
            sep(),
            item(L("Einstellungen …"), #selector(AppDelegate.showSettings(_:)), ","),
            sep(),
            item(L("MFExplorer ausblenden"), #selector(NSApplication.hide(_:)), "h"),
            item(L("Andere ausblenden"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item(L("Alle einblenden"), #selector(NSApplication.unhideAllApplications(_:))),
            sep(),
            item(L("MFExplorer beenden"), #selector(NSApplication.terminate(_:)), "q"),
        ])
        let f2 = String(Character(UnicodeScalar(NSF2FunctionKey)!))
        let backspace = String(Character(UnicodeScalar(NSBackspaceCharacter)!))
        submenu(L("Ablage"), [
            item(L("Neues Fenster"), #selector(AppDelegate.newWindow(_:)), "n"),
            item(L("Neuer Tab"), #selector(NSResponder.newWindowForTab(_:)), "t"),
            item(L("Neuer Ordner"), #selector(MainWindowController.newFolder(_:)), "n", [.command, .shift]),
            item(L("Neues Textdokument"), #selector(MainWindowController.newTextFile(_:))),
            sep(),
            item(L("Öffnen"), #selector(MainWindowController.openSelection(_:)), "o"),
            item(L("Umbenennen"), #selector(MainWindowController.renameItem(_:)), f2, []),
            item(L("Eigenschaften"), #selector(MainWindowController.showProperties(_:)), "i"),
            sep(),
            item(L("Als ZIP komprimieren"), #selector(MainWindowController.compressItems(_:))),
            item(L("Entpacken"), #selector(MainWindowController.extractItem(_:))),
            item(L("Teilen …"), #selector(MainWindowController.shareItems(_:))),
            item(L("Im Finder zeigen"), #selector(MainWindowController.revealInFinder(_:)), "r", [.command, .option]),
            sep(),
            item(L("In den Papierkorb legen"), #selector(MainWindowController.moveToTrash(_:)), backspace),
            item(L("Papierkorb leeren …"), #selector(MainWindowController.emptyTrash(_:)), backspace, [.command, .shift]),
            sep(),
            item(L("Fenster schließen"), #selector(NSWindow.performClose(_:)), "w"),
        ])
        submenu(L("Bearbeiten"), [
            item(L("Rückgängig"), Selector(("undo:")), "z"),
            item(L("Wiederholen"), Selector(("redo:")), "z", [.command, .shift]),
            sep(),
            item(L("Ausschneiden"), #selector(NSText.cut(_:)), "x"),
            item(L("Kopieren"), #selector(NSText.copy(_:)), "c"),
            item(L("Einfügen"), #selector(NSText.paste(_:)), "v"),
            item(L("Alles auswählen"), #selector(NSText.selectAll(_:)), "a"),
            sep(),
            item(L("Pfad kopieren"), #selector(MainWindowController.copyPath(_:)), "c", [.command, .option]),
            item(L("Suchen"), #selector(MainWindowController.focusSearch(_:)), "f"),
            sep(),
            item(L("Vor dem Löschen nachfragen"), #selector(MainWindowController.toggleConfirmTrash(_:))),
        ])
        submenu(L("Darstellung"), ViewMode.allCases.map { mode in
            item(mode.title, #selector(MainWindowController.setViewMode(_:)), mode.shortcut, object: mode.rawValue)
        } + [
            sep(),
            item(L("Spalten auswählen …"), #selector(MainWindowController.chooseColumns(_:)), "j"),
            sep(),
            item(L("Seitenleiste ausblenden"), #selector(MainWindowController.toggleSidebarPane(_:)), "s", [.command, .control]),
            item(L("Versteckte Dateien anzeigen"), #selector(MainWindowController.toggleHiddenFiles(_:)), ".", [.command, .shift]),
            item(L("Dateien im Baum ausblenden"), #selector(MainWindowController.toggleFilesInTree(_:))),
            sep(),
            item(L("Vorschaubereich einblenden"), #selector(MainWindowController.togglePreviewPane(_:)), "p", [.command, .option]),
            item(L("Schnellansicht (Leertaste)"), #selector(MainWindowController.toggleQuickLook(_:))),
            sep(),
            item(L("Aktualisieren"), #selector(MainWindowController.refresh(_:)), "r"),
        ])
        submenu(L("Gehe zu"), [
            item(L("Zurück"), #selector(MainWindowController.goBack(_:)), "["),
            item(L("Vor"), #selector(MainWindowController.goForward(_:)), "]"),
            item(L("Übergeordneter Ordner"), #selector(MainWindowController.goUp(_:)), up),
            sep(),
            item(fm.displayName(atPath: home.path), #selector(MainWindowController.goToPlace(_:)), "h", [.command, .shift], object: home),
            item(fm.displayName(atPath: home.appendingPathComponent("Desktop").path), #selector(MainWindowController.goToPlace(_:)), "d", [.command, .shift], object: home.appendingPathComponent("Desktop")),
            item(fm.displayName(atPath: home.appendingPathComponent("Documents").path), #selector(MainWindowController.goToPlace(_:)), "o", [.command, .shift], object: home.appendingPathComponent("Documents")),
            item(fm.displayName(atPath: home.appendingPathComponent("Downloads").path), #selector(MainWindowController.goToPlace(_:)), "l", [.command, .option], object: home.appendingPathComponent("Downloads")),
            item(fm.displayName(atPath: "/Applications"), #selector(MainWindowController.goToPlace(_:)), "a", [.command, .shift], object: URL(fileURLWithPath: "/Applications")),
            sep(),
            item(L("Mit Server verbinden …"), #selector(MainWindowController.connectToServer(_:)), "k"),
            item(L("Adresse eingeben …"), #selector(MainWindowController.focusAddressBar(_:)), "l"),
            item(L("Im Baum zeigen"), #selector(MainWindowController.revealInTree(_:)), "r", [.command, .control]),
        ])
        let windowMenu = submenu(L("Fenster"), [
            item(L("Im Dock ablegen"), #selector(NSWindow.performMiniaturize(_:)), "m"),
            item(L("Zoomen"), #selector(NSWindow.performZoom(_:))),
            sep(),
            item(L("Alle nach vorne bringen"), #selector(NSApplication.arrangeInFront(_:))),
        ])
        NSApp.windowsMenu = windowMenu
        let helpMenu = submenu(L("Hilfe"), [
            item(L("Feedback senden …"), #selector(AppDelegate.sendFeedback(_:))),
        ])
        NSApp.helpMenu = helpMenu
        return main
    }
}
