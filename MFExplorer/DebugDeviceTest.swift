#if DEBUG
import AppKit

/// Test with a real, unlocked iPhone or iPad. Reads names and numbers only, copies the smallest pictures into
/// ~/ExplorerTest/_geraet and removes these copies again. NEVER deletes anything on the device.
/// Start with: open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest -deviceTest <logfile>
final class DebugDeviceTest {
    private let controller: MainWindowController
    private let logPath: String
    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ExplorerTest/_geraet")
    private let fm = FileManager.default
    private var lines: [String] = []

    init(controller: MainWindowController, logPath: String) {
        self.controller = controller
        self.logPath = logPath
    }

    private var list: FileListViewController { controller.fileListVC }
    private func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
    private func check(_ name: String, _ ok: Bool) { lines.append((ok ? "PASS " : "FAIL ") + name) }
    private func snapshot(_ name: String) {
        guard let view = controller.window?.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: (logPath as NSString).deletingPathExtension + "-\(name).png"))
    }

    @MainActor private func wait(_ limit: Double, _ condition: () -> Bool) async -> Double? {
        let start = Date()
        while !condition() { if Date().timeIntervalSince(start) > limit { return nil }; await pause(0.1) }
        return Date().timeIntervalSince(start)
    }

    @MainActor private func copy(_ urls: [URL], to folder: String, jpg: Bool) async -> [URL] {
        let target = root.appendingPathComponent(folder)
        try? fm.createDirectory(at: target, withIntermediateDirectories: true)
        var result: [URL]?
        DeviceStore.shared.copy(urls, into: target, asJPG: jpg) { result = $0 }
        _ = await wait(60) { result != nil }
        return result ?? []
    }

    @MainActor func run() async {
        FileOps.collectedErrors = []
        let store = DeviceStore.shared
        let found = await wait(60) { !store.devices.isEmpty }
        check("Gerät gefunden (\(found.map { String(format: "%.1f s", $0) } ?? "-"))", found != nil)
        let ready = await wait(45) { store.devices.first?.state == .ready }
        check("Inhalt gelesen (\(ready.map { String(format: "%.1f s", $0) } ?? "\(String(describing: store.devices.first?.state))"))", ready != nil)
        guard let device = store.devices.first, ready != nil else { finish(); return }
        check("Bereich Geräte im Baum", controller.sidebarVC.debugTitles().contains(L("Geräte")) && controller.sidebarVC.debugTitles().contains { $0.hasPrefix(device.name) })

        controller.navigate(to: device.url)
        await pause(1)
        lines.append("  Oberste Ebene: \(list.items.map(\.name))")
        check("Alle Fotos und Videos + DCIM", list.items.count >= 2 && list.items.contains { $0.name == L("Alle Fotos und Videos") })
        guard let dcim = list.items.first(where: { $0.name == "DCIM" }) else { finish(); return }
        controller.navigate(to: dcim.url)
        await pause(0.8)
        check("Ordner wie auf dem Gerät: \(list.items.count), z. B. \(list.items.first?.name ?? "-")", list.items.count > 0 && list.items.allSatisfy(\.isFolder))
        controller.sidebarVC.reveal(dcim.url)
        await pause(0.8)
        snapshot("ordner")

        let all = DeviceStore.url(device.url.host!, DeviceStore.allPath)
        controller.navigate(to: all)
        let everything = store.files(below: [dcim.url])
        let files = everything.filter { !$0.isHidden }
        _ = await wait(5) { list.items.count == files.count }
        check("Alle auf einmal: \(list.items.count)", list.items.count == files.count && !files.isEmpty)
        lines.append("  ohne Größe: \(files.filter { ($0.size ?? 0) == 0 }.count), ohne Datum: \(files.filter { $0.created == nil }.count), ohne Maße: \(Dictionary(grouping: files.filter { $0.width == nil }) { ($0.name as NSString).pathExtension }.mapValues(\.count))")
        check("Größe und Datum bekannt", files.allSatisfy { ($0.size ?? 0) > 0 && $0.created != nil })
        // Icon view: every tile on screen gets its picture, also after scrolling far down
        let oldMode = list.viewMode
        list.setViewMode(.large)
        for place in ["oben", "unten"] {
            if place == "unten" { list.iconView.scrollToItems(at: [IndexPath(item: list.items.count - 1, section: 0)], scrollPosition: .bottom) }
            await pause(0.3)
            func missing() -> Int {
                list.iconView.indexPathsForVisibleItems().filter { path in
                    guard let frame = list.iconView.layoutAttributesForItem(at: path)?.frame, frame.intersects(list.iconView.visibleRect) else { return false }
                    return ThumbnailCache.shared.cached(list.items[path.item].url, size: list.viewMode.iconSize) == nil
                }.count
            }
            let time = await wait(15) { !list.iconView.indexPathsForVisibleItems().isEmpty && missing() == 0 }
            check("Symbolansicht \(place): alle sichtbaren Bilder da (\(time.map { String(format: "%.1f s", $0) } ?? "es fehlen \(missing())"))", time != nil)
        }
        list.setViewMode(oldMode)
        controller.goUp(nil)
        await pause(0.3)
        check("Eine Ebene nach oben landet beim Gerät", controller.currentURL.host == device.url.host && list.items.count >= 2)

        let small = files.filter { $0.name.lowercased().hasSuffix("heic") }.sorted { ($0.size ?? 0) < ($1.size ?? 0) }
        if let first = small.first {
            var image: NSImage?
            var answered = false
            store.thumbnail(first.url, pixels: 256) { image = $0; answered = true }
            _ = await wait(10) { answered }
            check("Vorschaubild kommt an", image != nil)

            let original = await copy([first.url], to: "original", jpg: false)
            let v = original.first.flatMap { try? fm.attributesOfItem(atPath: $0.path) }
            check("Original kopiert, gleiche Größe", (v?[.size] as? Int64) == first.size || (v?[.size] as? Int).map(Int64.init) == first.size)
            check("Aufnahmedatum bleibt erhalten", abs((v?[.creationDate] as? Date)?.timeIntervalSince(first.created ?? .distantPast) ?? 99) < 2)

            let jpg = await copy([first.url], to: "jpg", jpg: true)
            let source = jpg.first.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
            check("Als JPG kopiert (Typ \(source.flatMap(CGImageSourceGetType) as String? ?? "-"))", jpg.first?.pathExtension == "jpg" && source.flatMap(CGImageSourceGetType) as String? == "public.jpeg")
            let props = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [String: Any]
            check("JPG behält die Foto-Angaben", props?["{Exif}"] != nil)
        }
        // Smallest folder, as a folder
        let folders = ((try? store.contents(of: dcim.url)) ?? []).map { ($0, store.files(below: [$0.url])) }
            .filter { !$0.1.isEmpty }.sorted { $0.1.reduce(0) { $0 + ($1.size ?? 0) } < $1.1.reduce(0) { $0 + ($1.size ?? 0) } }
        if let (folder, content) = folders.first, content.reduce(0, { $0 + ($1.size ?? 0) }) < 80_000_000 {
            let result = await copy([folder.url], to: "ordner", jpg: false)
            let count = result.first.flatMap { try? fm.contentsOfDirectory(atPath: $0.path).count }
            check("Ganzer Ordner kopiert: \(content.count) Dateien", result.first?.lastPathComponent == folder.name && count == content.count)
        }
        lines.append("  Meldungen beim Kopieren: \(FileOps.collectedErrors ?? [])")
        FileOps.collectedErrors = []

        // Safety
        check("Ganzes Gerät, DCIM und Alle dürfen nie gelöscht werden", !DeviceStore.mayDelete(device.url) && !DeviceStore.mayDelete(dcim.url) && !DeviceStore.mayDelete(all))
        check("Papierkorb-Funktionen lehnen Geräte ab", (try? FileOps.shared.trash(files[0].url)) == nil && !TrashBin.mayDeleteForGood(files[0].url))
        check("Umbenennen und Verschieben gesperrt", FileOps.shared.rename(files[0].url, to: "x") == nil && ActionContext(urls: [files[0].url], folder: dcim.url).isProtected)
        FileOps.debugDeleteAnswer = false   // even if the device allowed it: the answer is always no
        store.askAndDelete([files[0].url])
        await pause(0.5)
        lines.append("  Löschen: Frage=\(FileOps.debugQuestions.count), Meldung=\(FileOps.collectedErrors ?? [])")
        check("Löschen fragt oder erklärt", FileOps.debugQuestions.count == 1 || FileOps.collectedErrors?.count == 1)
        check("Nichts gelöscht", store.files(below: [dcim.url]).count == everything.count)
        FileOps.collectedErrors = []

        controller.navigate(to: dcim.url)
        await pause(0.5)
        let word = String(files[0].name.prefix(6))
        list.startSearch(word, in: dcim.url)
        await pause(0.5)
        check("Suche auf dem Gerät findet etwas", !list.items.isEmpty && !list.isSearchRunning)
        finish()
    }

    /// `-deviceEmptyTest <log> -debugFakeDevice <folder with pictures>`: example iPhone only, no real device is touched.
    @MainActor func emptyFolders() async {
        let store = DeviceStore.shared
        await pause(1)
        guard let device = store.devices.first, device.url.host == "beispiel" else { lines.append("FAIL Beispiel-iPhone fehlt"); finish(); return }
        let dcim = DeviceStore.url("beispiel", "/DCIM"), month = DeviceStore.url("beispiel", "/DCIM/202612_a")
        controller.sidebarVC.reveal(month)
        controller.navigate(to: dcim)
        controller.navigate(to: month)
        await pause(0.5)
        let photos = list.items.map(\.url)
        check("Ordner mit Fotos sichtbar (\(photos.count))", photos.count > 1 && controller.sidebarVC.debugTitles().contains("202612_a"))
        store.debugRemove(Array(photos.dropLast()))
        await pause(0.5)
        check("Ein Foto übrig: Ordner bleibt offen", controller.currentURL == month && list.items.count == 1)
        store.debugRemove([photos.last!])
        await pause(0.5)
        check("Letztes Foto weg: Anzeige springt nach DCIM", controller.currentURL == dcim)
        check("Leerer Ordner in der Liste weg", list.items.isEmpty)
        check("Leerer Ordner im Baum weg", !controller.sidebarVC.debugTitles().contains("202612_a"))
        check("DCIM bleibt", store.entry(dcim) != nil && !store.isGone(device.url))

        DeviceStore.debugRefusals = []
        let folder = root.appendingPathComponent("zurueck")
        try? fm.createDirectory(at: folder.appendingPathComponent("Unterordner"), withIntermediateDirectories: true)
        for name in ["a.jpg", "b.jpg", ".versteckt"] { try? Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
        check("Aus einem Ordner werden die Dateien gesendet", DeviceStore.filesToSend([folder]).map(\.lastPathComponent) == ["a.jpg", "b.jpg"])
        store.refuseCopy([folder], onto: dcim)
        store.refuseCopy([], onto: dcim)
        check("Kopieren aufs Gerät wird erklärt", DeviceStore.debugRefusals?.count == 2)
        lines += (DeviceStore.debugRefusals ?? []).map { "  " + $0 }
        finish()
    }

    /// `-deviceSpeed <log>`: how long do thumbnails and opening take, alone and while many thumbnails are loading?
    @MainActor func measure() async {
        let store = DeviceStore.shared
        let plugged = await wait(3) { !store.expected.isEmpty || !store.devices.isEmpty }
        lines.append(String(format: "Kabel bemerkt nach %.1f s: %@", plugged ?? -1, controller.sidebarVC.debugTitles().filter { title in ["iPhone", "iPad", "iPod"].contains { title == L("{Name} – wird verbunden …", $0) } }.description))
        let found = await wait(60) { !store.devices.isEmpty }
        lines.append(String(format: "gefunden nach %.1f s, noch erwartet: %@", found ?? -1, store.expected.description))
        if UserDefaults.standard.bool(forKey: "deviceFindOnly") { _ = await wait(20) { store.devices.first?.state == .ready }; finish(); return }
        guard await wait(45, { store.devices.first?.state == .ready }) != nil, let device = store.devices.first else {
            lines.append("nicht bereit: \(String(describing: store.devices.first?.state))"); finish(); return
        }
        let photos = store.files(below: [device.url]).filter { $0.name.lowercased().hasSuffix("heic") }.shuffled()
        lines.append("Fotos: \(photos.count)")
        func time(_ body: (@escaping () -> Void) -> Void) async -> String {
            var done = false
            let start = Date()
            body { done = true }
            _ = await wait(60) { done }
            return String(format: "%.2f s", Date().timeIntervalSince(start))
        }
        lines.append("1 Vorschaubild (256): " + (await time { end in store.thumbnail(photos[0].url, pixels: 256) { _ in end() } }))
        lines.append("1 Vorschaubild (1200): " + (await time { end in store.thumbnail(photos[1].url, pixels: 1200) { _ in end() } }))
        let size = Double(photos[2].size ?? 0) / 1_000_000
        lines.append(String(format: "1 Foto laden (%.1f MB): ", size) + (await time { end in store.localCopy(photos[2].url) { _ in end() } }))
        var arrived = 0, failed = 0
        let start = Date()
        var first: Double?
        for photo in photos[10..<130] {
            store.thumbnail(photo.url, pixels: 512, urgency: { .visible }) { image in
                arrived += 1
                if image == nil { failed += 1 }
                if first == nil { first = Date().timeIntervalSince(start) }
            }
        }
        let during = await time { end in store.localCopy(photos[3].url) { _ in end() } }
        lines.append(String(format: "Foto laden (%.1f MB), während 120 Vorschaubilder laden: ", Double(photos[3].size ?? 0) / 1_000_000) + during + ", bis dahin fertig: \(arrived)")
        let preview = await time { end in store.thumbnail(photos[4].url, pixels: 1200) { _ in end() } }
        lines.append("Große Vorschau (1200) dazwischen: " + preview + ", bis dahin fertig: \(arrived)")
        _ = await wait(60) { arrived == 120 }
        lines.append(String(format: "120 Vorschaubilder: erstes %.2f s, alle %.2f s, ohne Bild: %d", first ?? -1, Date().timeIntervalSince(start), failed))
        finish()
    }

    private func finish() {
        try? fm.removeItem(at: root)                      // only the copies made by this test
        try? fm.removeItem(at: DeviceStore.cacheFolder)
        try? lines.joined(separator: "\n").write(toFile: logPath, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
#endif
