import AppKit
import ImageCaptureCore
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    /// A device appeared, disappeared, was unlocked, or its photos are read.
    static let devicesChanged = Notification.Name("MFExplorer.devicesChanged")
}

struct DeviceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Photos and videos on iPhone, iPad, iPod touch, cameras and Android phones ("Fotos übertragen"), connected by cable.
/// Uses Apple's public ImageCaptureCore, like the app "Digitale Bilder". That shows only DCIM – never documents or apps.
///
/// Items on a device get addresses like mfdevice://<id>/DCIM/202505_a/IMG_0001.HEIC. They are NOT files on this Mac:
/// everything that works on files must check `url.isDevice` first (FileOps refuses them).
final class DeviceStore: NSObject {
    static let shared = DeviceStore()
    static let scheme = "mfdevice"
    /// Virtual folder with all photos and videos at once.
    static let allPath = "/__alle__"

    enum State: Equatable { case connecting, locked, reading(Int), ready }

    /// One folder, photo or video. Plain values, safe on every thread.
    struct Entry {
        let url: URL
        let name: String
        let isFolder: Bool
        var size: Int64?
        var created: Date?
        var modified: Date?
        var width: Int?
        var height: Int?
        var duration: Double?
        var type: UTType?
        fileprivate var item: ICCameraItem?
        /// .AAE files only hold the editing steps of a photo. Treated like hidden files.
        var isHidden: Bool { !isFolder && url.pathExtension.lowercased() == "aae" }
    }

    fileprivate struct Snapshot {
        var name: String
        var isApple: Bool
        var symbol: String
        var state: State
        var battery: Int?
        var canDelete = false
        var usesICloud = false
        var entries: [String: Entry] = [:]
        var children: [String: [String]] = [:]
    }

    struct DeviceInfo {
        let url: URL
        let name: String
        let symbol: String
        let battery: Int?
        let isApple: Bool
        let state: State
    }

    private let browser = ICDeviceBrowser()
    private let usb = USBWatcher { NotificationCenter.default.post(name: .devicesChanged, object: nil) }

    /// Plugged in, but not yet handed over by macOS, e.g. ["iPhone"].
    var expected: [String] {
        var open = usb.names
        for kind in cameras.values.map({ $0.productKind ?? "" }) {
            if let index = open.firstIndex(where: { kind.hasPrefix($0) }) { open.remove(at: index) }
        }
        return open
    }
    private var cameras: [String: ICCameraDevice] = [:]   // main thread only
    private var opened: [String: Date] = [:]
    private let lock = NSLock()
    private var snapshots: [String: Snapshot] = [:]       // guarded by lock
    private var rebuildPlanned = Set<String>()
    private var started = false
    private let copyQueue = DispatchQueue(label: "MFExplorer.DeviceCopy", qos: .userInitiated)
    /// Devices handle one transfer at a time. Long copies use it file by file, so opening a photo can slip in between.
    private let transferQueue = DispatchQueue(label: "MFExplorer.DeviceTransfer", qos: .userInitiated)

    func start() {
        guard !started else { return }
        started = true
        try? FileManager.default.removeItem(at: Self.cacheFolder)   // our own temporary copies from last time
        #if DEBUG
        if let folder = UserDefaults.standard.string(forKey: "debugFakeDevice") { addFakeDevice(URL(fileURLWithPath: folder)); return }
        #endif
        browser.delegate = self
        if let mask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue) {
            browser.browsedDeviceTypeMask = mask
        }
        browser.start()
        usb.start()
    }

    /// When quitting: give the device back properly, otherwise the next start has to wait for it.
    func stop() {
        guard started else { return }
        try? FileManager.default.removeItem(at: Self.cacheFolder)   // temporary copies of photos don't stay behind
        cameras.values.filter(\.hasOpenSession).forEach { $0.requestCloseSession() }
        browser.stop()
        RunLoop.main.run(until: Date().addingTimeInterval(cameras.isEmpty ? 0 : 0.3))
    }

    // MARK: Reading (any thread)

    private func snapshot(_ url: URL) -> Snapshot? {
        guard url.isDevice, let id = url.host else { return nil }
        return lock.withLock { snapshots[id] }
    }

    private static func path(_ url: URL) -> String {
        let path = url.path
        return path.isEmpty ? "/" : (path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path)
    }

    static func url(_ id: String, _ path: String) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = id
        parts.path = path
        return parts.url!
    }

    var devices: [DeviceInfo] {
        lock.withLock { snapshots }.map { id, s in
            DeviceInfo(url: Self.url(id, "/"), name: s.name, symbol: s.symbol, battery: s.battery, isApple: s.isApple, state: s.state)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func info(_ url: URL) -> DeviceInfo? { devices.first { $0.url.host == url.host } }

    func entry(_ url: URL) -> Entry? {
        guard let s = snapshot(url) else { return nil }
        let path = Self.path(url)
        if path == "/" { return Entry(url: url, name: s.name, isFolder: true) }
        if path == Self.allPath { return Entry(url: url, name: L("Alle Fotos und Videos"), isFolder: true) }
        return s.entries[path]
    }

    func contents(of url: URL) throws -> [Entry] {
        guard let s = snapshot(url) else { throw DeviceError(message: L("Das Gerät ist nicht mehr angeschlossen.")) }
        switch s.state {
        case .connecting: throw DeviceError(message: L("Verbindung zu „{Name}“ wird hergestellt …", s.name))
        case .locked: throw DeviceError(message: L("„{Name}“ ist gesperrt. Entsperre das Gerät und tippe auf „Vertrauen“, falls es danach fragt.", s.name))
        case .reading(let count): throw DeviceError(message: L("Fotos und Videos werden gelesen … {Anzahl}", "\(count)"))
        case .ready: break
        }
        let path = Self.path(url)
        if path == Self.allPath { return s.entries.values.filter { !$0.isFolder && !$0.isHidden } }
        if path != "/", s.entries[path] == nil { throw DeviceError(message: L("Dieser Ordner existiert nicht (mehr).")) }
        let list = (s.children[path] ?? []).compactMap { s.entries[$0] }
        guard path == "/", let id = url.host, !list.isEmpty else { return list }
        return [Entry(url: Self.url(id, Self.allPath), name: L("Alle Fotos und Videos"), isFolder: true)] + list
    }

    /// All photos and videos below these items.
    func files(below urls: [URL]) -> [Entry] {
        var seen = Set<URL>()
        var result: [Entry] = []
        func add(_ url: URL) {
            guard let entry = entry(url) else { return }
            if entry.isFolder {
                ((try? contents(of: url)) ?? []).forEach { if Self.path($0.url) != Self.allPath { add($0.url) } }
            } else if seen.insert(entry.url).inserted { result.append(entry) }
        }
        urls.forEach(add)
        return result
    }

    /// Unplugged, or the device is read completely and this item is no longer on it.
    func isGone(_ url: URL) -> Bool {
        guard let s = snapshot(url) else { return true }
        return s.state == .ready && entry(url) == nil
    }

    /// The folder itself, or the closest one above that still exists. nil = device unplugged.
    func nearestFolder(_ url: URL) -> URL? {
        guard snapshot(url) != nil, let id = url.host else { return nil }
        var result = url
        while isGone(result) { result = Self.url(id, (Self.path(result) as NSString).deletingLastPathComponent) }
        return result
    }

    func explainsICloud(_ url: URL) -> Bool { snapshot(url)?.usesICloud ?? false }

    // MARK: Thumbnails, copies (any thread)

    /// The device answers strictly one after the other. So we keep our own line: opening a photo goes first,
    /// then what is on screen, then the rest – and only two pictures are requested at a time.
    enum Urgency: Int { case later, visible, first }
    private struct ThumbnailJob {
        let url: URL
        let pixels: CGFloat
        /// nil = nobody needs it any more (scrolled away).
        let urgency: () -> Urgency?
        let done: (NSImage?) -> Void
    }
    private var thumbnailJobs: [ThumbnailJob] = []   // main thread only, like the next two
    private var thumbnailsRunning = 0
    private var waitingCopies = 0

    /// Main thread.
    func thumbnail(_ url: URL, pixels: CGFloat, urgency: @escaping () -> Urgency? = { .first }, done: @escaping (NSImage?) -> Void) {
        #if DEBUG
        if let file = fakePictures[url] { DispatchQueue.main.async { done(NSImage(contentsOf: file)) }; return }
        #endif
        thumbnailJobs.append(ThumbnailJob(url: url, pixels: pixels, urgency: urgency, done: done))
        // Collect a whole screen first, so the order is right.
        DispatchQueue.main.async { self.nextThumbnail() }
    }

    private func nextThumbnail() {
        guard waitingCopies == 0, thumbnailsRunning < 2, !thumbnailJobs.isEmpty else { return }
        let ranked = thumbnailJobs.map { $0.urgency()?.rawValue ?? -1 }
        let best = ranked.max() ?? -1
        guard best >= 0, let index = ranked.firstIndex(of: best) else { thumbnailJobs = []; return }
        let job = thumbnailJobs[index]
        thumbnailJobs = zip(thumbnailJobs, ranked).enumerated().filter { $0.offset != index && $0.element.1 >= 0 }.map(\.element.0)
        guard let file = entry(job.url)?.item as? ICCameraFile, file.device != nil else {
            job.done(nil)
            nextThumbnail()
            return
        }
        thumbnailsRunning += 1
        file.requestThumbnailData(options: [ICCameraItemThumbnailOption(rawValue: kCGImageSourceThumbnailMaxPixelSize as String): Int(job.pixels)]) { data, _ in
            let image = data.flatMap(NSImage.init(data:))
            DispatchQueue.main.async {
                self.thumbnailsRunning -= 1
                job.done(image)
                self.nextThumbnail()
            }
        }
        nextThumbnail()
    }

    static let cacheFolder = FileManager.default.temporaryDirectory.appendingPathComponent("MFExplorer-Geraete", isDirectory: true)

    /// A temporary copy for opening and previewing. `stillWanted` is asked before the transfer starts. Main thread.
    func localCopy(_ url: URL, stillWanted: @escaping () -> Bool = { true }, done: @escaping (Result<URL, Error>) -> Void) {
        guard let entry = entry(url), !entry.isFolder else { return }
        let folder = Self.cacheFolder.appendingPathComponent(url.host ?? "x").appendingPathComponent((Self.path(url) as NSString).deletingLastPathComponent)
        let target = folder.appendingPathComponent(entry.name)
        waitingCopies += 1   // pictures wait meanwhile
        transferQueue.async {
            defer { DispatchQueue.main.async { self.waitingCopies -= 1; self.nextThumbnail() } }
            guard DispatchQueue.main.sync(execute: stillWanted) else { return }
            let result = Result<URL, Error> {
                if (try? target.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) == entry.size { return target }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: target)
                try self.download(entry, into: folder, as: entry.name, job: nil)
                return target
            }
            DispatchQueue.main.async { done(result) }
        }
    }

    /// Blocks until the file is there. Only on `transferQueue`, never on the main thread.
    private func download(_ entry: Entry, into folder: URL, as name: String, job: ProgressJob?) throws {
        guard let file = entry.item as? ICCameraFile else { throw DeviceError(message: L("Das Gerät ist nicht mehr angeschlossen.")) }
        let finished = DispatchSemaphore(value: 0)
        var failure: Error?
        var progress: Progress?
        DispatchQueue.main.async {
            guard file.device != nil else { failure = DeviceError(message: L("Das Gerät ist nicht mehr angeschlossen.")); finished.signal(); return }
            progress = file.requestDownload(options: [.downloadsDirectoryURL: folder, .saveAsFilename: name, .overwrite: false]) { _, error in
                failure = error
                finished.signal()
            }
        }
        var quiet = 0.0, last = -1.0
        while finished.wait(timeout: .now() + 0.2) == .timedOut {
            let fraction = progress?.fractionCompleted ?? 0
            quiet = fraction == last ? quiet + 0.2 : 0
            last = fraction
            job?.setFileProgress(Int64(Double(entry.size ?? 0) * fraction))
            if job?.isCancelled == true {
                DispatchQueue.main.async { (file.device as? ICCameraDevice)?.cancelDownload() }
                _ = finished.wait(timeout: .now() + 5)
                throw OpError(message: L("Abgebrochen"))
            }
            if quiet > 60 || snapshot(entry.url) == nil { throw DeviceError(message: L("Das Gerät antwortet nicht mehr.")) }
        }
        if let failure { throw failure }
        let copy = folder.appendingPathComponent(name)
        guard FileOps.shared.exists(copy) else { throw DeviceError(message: L("Das Gerät antwortet nicht mehr.")) }
        try? FileManager.default.setAttributes([.creationDate: entry.created as Any, .modificationDate: entry.modified ?? entry.created as Any]
            .compactMapValues { $0 as? Date }, ofItemAtPath: copy.path)
    }

    // MARK: Copy to the Mac

    /// Copies photos, videos or whole folders into `folder`: first next to the target, then through the normal
    /// conflict questions. Undo puts the copies into the Trash; nothing on the device changes.
    func copy(_ urls: [URL], into folder: URL, asJPG: Bool, completion: (([URL]) -> Void)? = nil) {
        guard folder.isFileURL, !urls.isEmpty else { NSSound.beep(); return }
        var plan: [(entry: Entry, folder: String)] = []
        func add(_ entry: Entry, _ path: String) {
            guard entry.isFolder else { plan.append((entry, path)); return }
            let inner = (path as NSString).appendingPathComponent(entry.name)
            let list = (try? contents(of: entry.url)) ?? []
            // "Alle Fotos und Videos" is a second view of the same files: skip it inside the whole device.
            for child in list where Self.path(child.url) != Self.allPath { add(child, inner) }
        }
        urls.compactMap(entry).forEach { add($0, "") }
        guard !plan.isEmpty else { NSSound.beep(); return }
        let temp: URL
        do {
            temp = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        } catch {
            FileOps.showErrors(L("Beim Kopieren gab es Probleme"), [error.localizedDescription])
            return
        }
        let job = ProgressJob(title: L("Kopieren nach „{Ordner}“", displayName(of: folder)), itemCount: plan.count)
        job.setTotal(plan.reduce(0) { $0 + ($1.entry.size ?? 0) })
        let panel = ProgressPanel(job: job)
        panel.showAfterDelay()
        copyQueue.async {
            var errors: [String] = []
            for (index, part) in plan.enumerated() where !job.isCancelled {
                job.beginItem(index, name: part.entry.name)
                do {
                    let target = part.folder.isEmpty ? temp : temp.appendingPathComponent(part.folder, isDirectory: true)
                    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                    // The same name can exist in several folders of the device.
                    let file = FileOps.shared.uniqueURL(in: target, name: part.entry.name, splitExtension: true)
                    try self.transferQueue.sync { try self.download(part.entry, into: target, as: file.lastPathComponent, job: job) }
                    if asJPG { try Self.convertToJPG(file) }
                } catch {
                    if !job.isCancelled { errors.append(quoted(part.entry.name) + ": " + error.localizedDescription) }
                }
                job.endItem(addingBytes: part.entry.size ?? 0)
            }
            DispatchQueue.main.async {
                panel.close()
                let ready = job.isCancelled ? [] : ((try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? [])
                let finish: ([URL]) -> Void = { results in
                    try? FileManager.default.removeItem(at: temp)   // our own temporary folder
                    FileOps.showErrors(L("Beim Kopieren gab es Probleme"), errors)
                    completion?(results)
                }
                if ready.isEmpty { finish([]) } else { FileOps.shared.takeOver(ready, into: folder, completion: finish) }
            }
        }
    }

    /// HEIC, DNG, PNG … → JPG with all photo details (date, place, rotation). Videos and JPGs stay as they are.
    static func convertToJPG(_ file: URL) throws {
        let type = UTType(filenameExtension: file.pathExtension)
        guard type?.conforms(to: .image) == true, type != .jpeg, type != .gif else { return }
        let target = FileOps.shared.uniqueURL(in: file.deletingLastPathComponent(), name: file.deletingPathExtension().lastPathComponent + ".jpg", splitExtension: true)
        let dates = (try? FileManager.default.attributesOfItem(atPath: file.path))?.filter { $0.key == .creationDate || $0.key == .modificationDate }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw DeviceError(message: L("Das Bild konnte nicht in JPG umgewandelt werden."))
        }
        CGImageDestinationAddImageFromSource(destination, source, CGImageSourceGetPrimaryImageIndex(source),
                                             [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: target)
            throw DeviceError(message: L("Das Bild konnte nicht in JPG umgewandelt werden."))
        }
        if let dates { try? FileManager.default.setAttributes(dates, ofItemAtPath: target.path) }
        try FileManager.default.removeItem(at: file)   // the temporary HEIC copy, not the photo on the device
    }

    // MARK: Copy to the device (not possible: say so and offer AirDrop)

    private var airDrop: NSSharingService?   // kept while its window is open
    #if DEBUG
    static var debugRefusals: [String]?      // tests: collect the text instead of showing a window
    #endif

    /// Apple switched off writing over the cable (`requestUploadFile` does nothing since macOS 14).
    func refuseCopy(_ urls: [URL], onto device: URL) {
        guard let info = info(device) else { NSSound.beep(); return }
        let service = info.isApple ? NSSharingService(named: .sendViaAirDrop) : nil
        let files = Self.filesToSend(urls)
        let canSend = !files.isEmpty && service?.canPerform(withItems: files) == true
        let title = L("Auf „{Gerät}“ kopieren geht über das Kabel nicht", info.name)
        var text = info.isApple ? L("Apple erlaubt über das Kabel nur, Fotos und Videos vom Gerät auf den Mac zu kopieren, nicht umgekehrt.")
                                : L("MFExplorer kann Fotos und Videos nur von diesem Gerät auf den Mac kopieren, nicht umgekehrt.")
        if canSend { text += "\n\n" + L("Mit AirDrop geht es ohne Kabel. Fotos und Videos landen dann auf dem Gerät in der App „Fotos“.") }
        #if DEBUG
        if Self.debugRefusals != nil { Self.debugRefusals?.append("\(title) | \(text) | AirDrop: \(canSend), \(files.count)"); return }
        #endif
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        if canSend {   // otherwise macOS adds "OK" itself
            alert.addButton(withTitle: L("Mit AirDrop senden …"))
            alert.addButton(withTitle: L("Abbrechen")).keyEquivalent = "\u{1b}"
        }
        guard alert.runModal() == .alertFirstButtonReturn, canSend else { return }
        airDrop = service
        service?.perform(withItems: files)   // macOS shows its own window to choose the device
    }

    /// Sent as a folder, pictures would not end up in "Fotos": send the files inside instead.
    static func filesToSend(_ urls: [URL]) -> [URL] {
        urls.filter(\.isFileURL).flatMap { url -> [URL] in
            guard DirectoryReader.isDirectory(url), FileOps.shared.isPlainFolder(url) else { return [url] }
            return ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                .filter { !DirectoryReader.isDirectory($0) }.sorted { $0.path < $1.path }
        }
    }

    // MARK: Delete on the device (always asks, cannot be undone)

    /// Photos, videos and folders inside DCIM – never the whole device, "Alle Fotos und Videos" or DCIM itself.
    static func mayDelete(_ url: URL) -> Bool {
        guard let entry = shared.entry(url), path(url) != "/", path(url) != allPath else { return false }
        return !entry.isFolder || path(url).split(separator: "/").count > 1
    }

    func askAndDelete(_ urls: [URL]) {
        guard let first = urls.first, let s = snapshot(first), let id = first.host, urls.allSatisfy(Self.mayDelete) else { NSSound.beep(); return }
        guard s.canDelete else {
            let reason = s.usesICloud
                ? L("Auf dem Gerät ist iCloud-Fotos eingeschaltet. Dann erlaubt Apple das Löschen über das Kabel nicht. Lösche die Bilder in der App „Fotos“ auf dem Gerät. Sie verschwinden dann auch aus iCloud.")
                : L("Dieses Gerät erlaubt das Löschen über das Kabel nicht.")
            FileOps.showErrors(L("Löschen ist hier nicht möglich"), [reason])
            return
        }
        let files = files(below: urls)
        guard !files.isEmpty else { NSSound.beep(); return }
        let shown = files.filter { !$0.isHidden }
        let text = shown.count == 1
            ? L("„{Name}“ wird endgültig von „{Gerät}“ gelöscht. Das lässt sich nicht rückgängig machen.", shown[0].name, s.name)
            : L("{Anzahl} Fotos und Videos werden endgültig von „{Gerät}“ gelöscht. Das lässt sich nicht rückgängig machen.", "\(shown.count)", s.name)
        let warning = L("Vom Mac zurückkopieren geht über das Kabel nicht.")
        guard FileOps.shared.confirmDelete(L("Vom Gerät löschen?"), text + "\n\n" + warning, button: L("Endgültig löschen")) else { return }
        guard let camera = cameras[id] else { return }
        let items = files.compactMap(\.item)
        let job = ProgressJob(title: L("Wird gelöscht …"), itemCount: 1)
        job.onCancel = { camera.cancelDelete() }
        let panel = ProgressPanel(job: job)
        panel.showAfterDelay()
        _ = camera.requestDeleteFiles(items, deleteFailed: { _ in }) { [weak self] result, error in
            DispatchQueue.main.async {
                panel.close()
                let failed = result[.failed]?.count ?? 0
                if failed > 0 || (error != nil && !job.isCancelled) {
                    FileOps.showErrors(L("Nicht alles konnte gelöscht werden"), [error?.localizedDescription ?? L("{Anzahl} Elemente", "\(failed)")])
                }
                // Show it right away, macOS sometimes reports the change later.
                let gone = Set(result[.successful] ?? [])
                self?.deletedItems[id, default: []].formUnion(gone)
                self?.change(id) { s in
                    s.entries = s.entries.filter { $0.value.item.map { !gone.contains($0) } ?? true }
                    Self.tidy(&s)
                }
                self?.planRebuild(id)
            }
        }
    }

    /// Removes folders without any photo or video left in them (they stay on the device after deleting).
    /// The top level (DCIM) always stays.
    private static func tidy(_ s: inout Snapshot) {
        func keep(_ path: String) -> Bool {
            guard let entry = s.entries[path] else { return false }
            guard entry.isFolder else { return true }
            let inside = (s.children[path] ?? []).filter(keep)
            s.children[path] = inside
            let hasMedia = inside.contains { s.entries[$0].map { !$0.isHidden } ?? false }
            if hasMedia || path.split(separator: "/").count <= 1 { return true }
            inside.forEach { s.entries[$0] = nil }
            s.entries[path] = nil
            s.children[path] = nil
            return false
        }
        s.children["/"] = (s.children["/"] ?? []).filter(keep)
    }

    #if DEBUG
    /// Tests with the example iPhone only: as if these photos had been deleted.
    func debugRemove(_ urls: [URL]) {
        guard let id = urls.first?.host, cameras.isEmpty else { return }
        change(id) { s in
            urls.forEach { s.entries[Self.path($0)] = nil }
            Self.tidy(&s)
        }
    }

    /// `-debugFakeDevice <folder with pictures>`: an example iPhone for the README pictures. Real devices are ignored then.
    private var fakePictures: [URL: URL] = [:]

    private func addFakeDevice(_ folder: URL) {
        let id = "beispiel"
        var s = Snapshot(name: "iPhone", isApple: true, symbol: "iphone", state: .ready)
        func addFolder(_ path: String, in parent: String) {
            s.entries[path] = Entry(url: Self.url(id, path), name: (path as NSString).lastPathComponent, isFolder: true)
            s.children[parent, default: []].append(path)
        }
        addFolder("/DCIM", in: "/")
        for month in ["202610_a", "202611_a", "202612_a"] { addFolder("/DCIM/" + month, in: "/DCIM") }
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "png" }.sorted { $0.path < $1.path }
        for (index, file) in files.enumerated() {
            let name = file.deletingPathExtension().lastPathComponent + ".HEIC", path = "/DCIM/202612_a/" + name
            var entry = Entry(url: Self.url(id, path), name: name, isFolder: false)
            entry.size = Int64(1_900_000 + index * 137_000)
            entry.created = Date(timeIntervalSince1970: 1_797_000_000 + Double(index) * 9_400)
            entry.width = 4032
            entry.height = 3024
            entry.type = .heic
            s.entries[path] = entry
            s.children["/DCIM/202612_a", default: []].append(path)
            fakePictures[entry.url] = file
        }
        lock.withLock { snapshots[id] = s }
    }
    #endif

    // MARK: Building the snapshot (main thread)

    private func id(_ device: ICDevice) -> String {
        let raw = device.uuidString ?? device.persistentIDString ?? "\(device.name ?? "x")"
        return String(raw.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "-" })
    }

    private func change(_ id: String, _ body: (inout Snapshot) -> Void) {
        lock.withLock { if snapshots[id] != nil { body(&snapshots[id]!) } }
        NotificationCenter.default.post(name: .devicesChanged, object: nil)
    }

    /// Many items arrive in small groups: collect for a moment.
    private func planRebuild(_ id: String) {
        guard rebuildPlanned.insert(id).inserted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.rebuildPlanned.remove(id)
            self?.rebuild(id)
        }
    }

    private func rebuild(_ id: String) {
        guard let camera = cameras[id] else { return }
        guard camera.contentCatalogPercentCompleted >= 100 || isComplete.contains(id) else {
            if !camera.isAccessRestrictedAppleDevice { change(id) { $0.state = .reading(camera.mediaFiles?.count ?? 0) } }
            return
        }
        var entries: [String: Entry] = [:]
        var children: [String: [String]] = [:]
        let deleted = deletedItems[id] ?? []
        func add(_ item: ICCameraItem, _ parent: String) {
            guard !deleted.contains(item), let name = item.name, !name.isEmpty else { return }
            var path = (parent as NSString).appendingPathComponent(name)
            var n = 2
            while entries[path] != nil { path = (parent as NSString).appendingPathComponent("\(n)-\(name)"); n += 1 }
            var entry = Entry(url: Self.url(id, path), name: name, isFolder: item is ICCameraFolder, item: item)
            entry.created = item.creationDate
            entry.modified = item.modificationDate
            if let file = item as? ICCameraFile {
                entry.size = Int64(file.fileSize)
                entry.width = file.width > 0 ? file.width : nil
                entry.height = file.height > 0 ? file.height : nil
                entry.duration = file.duration > 0 ? file.duration : nil
                entry.type = UTType(filenameExtension: (name as NSString).pathExtension)
            }
            entries[path] = entry
            children[parent, default: []].append(path)
            if let folder = item as? ICCameraFolder { (folder.contents ?? []).forEach { add($0, path) } }
        }
        (camera.contents ?? []).forEach { add($0, "/") }
        change(id) {
            $0.entries = entries
            $0.children = children
            Self.tidy(&$0)
            $0.state = .ready
            updateFacts(camera, &$0)
        }
    }

    private var isComplete = Set<String>()
    private var deletedItems: [String: Set<ICCameraItem>] = [:]   // main thread only

    private func updateFacts(_ camera: ICCameraDevice, _ s: inout Snapshot) {
        s.canDelete = camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanDeleteOneFile.rawValue)
        s.usesICloud = camera.iCloudPhotosEnabled
        s.battery = camera.batteryLevelAvailable ? Int(camera.batteryLevel) : nil
    }

    private func open(_ camera: ICCameraDevice) {
        let id = id(camera)
        opened[id] = Date()
        camera.requestOpenSession(options: nil) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.cameras[id] === camera else { return }
                if camera.isAccessRestrictedAppleDevice { self.change(id) { $0.state = .locked } } else if error == nil { self.planRebuild(id) }
            }
        }
        // Sometimes reading does not begin right after unlocking: start over then.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.cameras[id] === camera, !self.isComplete.contains(id), !camera.isAccessRestrictedAppleDevice,
                  (camera.mediaFiles?.count ?? 0) == 0, let since = self.opened[id], Date().timeIntervalSince(since) >= 14 else { return }
            camera.requestCloseSession(options: nil) { _ in DispatchQueue.main.async { self.open(camera) } }
        }
    }
}

extension DeviceStore: ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        // Memory cards and USB sticks are drives and already listed under "Laufwerke".
        guard let camera = device as? ICCameraDevice, camera.transportType == ICDeviceTransport.transportTypeUSB.rawValue else { return }
        let id = id(camera)
        let kind = camera.productKind ?? ""
        let isApple = ["iPhone", "iPad", "iPod"].contains { kind.hasPrefix($0) }
        let symbol = kind.hasPrefix("iPad") ? "ipad" : kind.hasPrefix("iPod") ? "ipodtouch" : kind.hasPrefix("iPhone") ? "iphone" : "camera"
        cameras[id] = camera
        lock.withLock {
            snapshots[id] = Snapshot(name: camera.name ?? kind, isApple: isApple, symbol: symbol, state: camera.isAccessRestrictedAppleDevice ? .locked : .connecting)
        }
        camera.delegate = self
        camera.mediaPresentation = .originalAssets
        NotificationCenter.default.post(name: .devicesChanged, object: nil)
        open(camera)
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) { forget(device) }
    func didRemove(_ device: ICDevice) { forget(device) }

    private func forget(_ device: ICDevice) {
        let id = id(device)
        guard cameras.removeValue(forKey: id) != nil else { return }
        isComplete.remove(id)
        deletedItems[id] = nil
        lock.withLock { snapshots[id] = nil }
        NotificationCenter.default.post(name: .devicesChanged, object: nil)
    }

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {}
    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        isComplete.insert(id(device))
        rebuild(id(device))
    }

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) { planRebuild(id(camera)) }
    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) { planRebuild(id(camera)) }
    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) { planRebuild(id(camera)) }
    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) { change(id(camera)) { updateFacts(camera, &$0) } }

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
        guard let camera = device as? ICCameraDevice else { return }
        change(id(camera)) { $0.state = .connecting }
        open(camera)
    }

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        isComplete.remove(id(device))
        change(id(device)) { $0.state = .locked; $0.entries = [:]; $0.children = [:] }
    }
}

// MARK: - Helpers used all over the app

extension URL {
    var isDevice: Bool { scheme == DeviceStore.scheme }
}

/// Name as shown to the user, for files and for items on a device.
func displayName(of url: URL) -> String {
    url.isDevice ? (DeviceStore.shared.entry(url)?.name ?? url.lastPathComponent) : FileManager.default.displayName(atPath: url.path)
}

func fileIcon(of url: URL) -> NSImage {
    guard url.isDevice else { return NSWorkspace.shared.icon(forFile: url.path) }
    if let info = DeviceStore.shared.info(url), info.url.path == url.path || url.path.isEmpty,
       let image = NSImage(systemSymbolName: info.symbol, accessibilityDescription: info.name) { return image }
    let entry = DeviceStore.shared.entry(url)
    return NSWorkspace.shared.icon(for: entry?.isFolder == false ? (entry?.type ?? .data) : .folder)
}

/// Dragging photos: inside MFExplorer the address is enough, other apps (Finder, Mail) get the file when it is dropped.
final class DeviceDragItem: NSFilePromiseProvider, NSFilePromiseProviderDelegate {
    static let type = NSPasteboard.PasteboardType("io.github.philippkom.mfexplorer.device-item")
    private let url: URL
    private static let queue = OperationQueue()

    init(_ url: URL) {
        self.url = url
        super.init()
        let entry = DeviceStore.shared.entry(url)
        fileType = (entry?.isFolder == true ? UTType.folder : (entry?.type ?? .data)).identifier
        delegate = self
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { [Self.type] + super.writableTypes(for: pasteboard) }
    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == Self.type ? [] : super.writingOptions(forType: type, pasteboard: pasteboard)
    }
    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == Self.type ? url.absoluteString : super.pasteboardPropertyList(forType: type)
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { displayName(of: url) }
    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { Self.queue }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo target: URL, completionHandler: @escaping (Error?) -> Void) {
        let store = DeviceStore.shared
        guard let entry = store.entry(url) else { completionHandler(DeviceError(message: L("Das Gerät ist nicht mehr angeschlossen."))); return }
        do {
            if entry.isFolder { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false) }
        } catch { completionHandler(error); return }
        let files = store.files(below: [url])
        func next(_ index: Int) {
            guard index < files.count else { completionHandler(nil); return }
            DispatchQueue.main.async { store.localCopy(files[index].url) { result in
                Self.queue.addOperation {
                    do {
                        let copy = try result.get()
                        let place = entry.isFolder ? FileOps.shared.uniqueURL(in: target, name: files[index].name, splitExtension: true) : target
                        try FileManager.default.copyItem(at: copy, to: place)
                        next(index + 1)
                    } catch { completionHandler(error) }
                }
            } }
        }
        next(0)
    }
}

/// Picture and facts of a photo or video on a device (preview pane, and while Quick Look is loading).
struct DevicePreviewView: View {
    let entry: DeviceStore.Entry
    var loading = false
    @State private var image: NSImage?

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: image ?? fileIcon(of: entry.url)).resizable().aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: loading ? .infinity : 420)
            if loading {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L("Wird geladen …")).foregroundStyle(.secondary) }
            } else {
                Text(entry.name).font(.title3.weight(.semibold)).textSelection(.enabled)
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
                    row(L("Erstellt"), Format.date(entry.created))
                    row(L("Größe"), Format.size(entry.size))
                    if let w = entry.width, let h = entry.height { row(L("Abmessungen"), "\(w) × \(h)") }
                    if let duration = entry.duration { row(L("Länge"), FileDetails.clock(duration)) }
                }
                .font(.callout)
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .onAppear { DeviceStore.shared.thumbnail(entry.url, pixels: 1200) { if let new = $0 { image = new } } }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).textSelection(.enabled)
        }
    }
}
