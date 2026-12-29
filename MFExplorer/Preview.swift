import AppKit
import Quartz
import SwiftUI

/// One thing to show in Quick Look or the preview pane. Folders are shown as a small info page.
final class PreviewItem: NSObject, QLPreviewItem {
    let source: URL
    var previewItemURL: URL!
    var previewItemTitle: String!

    init(source: URL, url: URL, title: String?) {
        self.source = source
        previewItemURL = url
        previewItemTitle = title
    }
}

/// Turns URLs into Quick Look items. (Folders are shown in our own FolderInfoPanel, not in Quick Look.)
final class PreviewBuilder {
    func cancel() {}

    func items(for urls: [URL], onUpdate: @escaping (PreviewItem) -> Void = { _ in }) -> [PreviewItem] {
        urls.map { PreviewItem(source: $0, url: $0, title: nil) }
    }
}

/// Native folder facts for the preview pane.
final class FolderInfoModel: ObservableObject {
    let url: URL
    let directCount: Int?
    @Published var stats: FolderStats?
    private var cancelled = false

    init(url: URL) {
        self.url = url
        directCount = (try? DirectoryReader.contents(of: url, includeHidden: Settings.shared.showHiddenFiles))?.count
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let stats = FolderStats.compute([url]) { self?.cancelled ?? true }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.cancelled else { return }
                self.stats = stats
            }
        }
    }

    func cancel() { cancelled = true }
}

struct FolderInfoView: View {
    @ObservedObject var model: FolderInfoModel

    var body: some View {
        let v = try? model.url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        ScrollView {
            VStack(spacing: 14) {
                Image(nsImage: fileIcon(of: model.url))
                    .resizable().frame(width: 96, height: 96)
                Text(displayName(of: model.url))
                    .font(.title3.weight(.semibold)).multilineTextAlignment(.center).textSelection(.enabled)
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
                    row(L("Elemente darin"), model.directCount.map(Format.count) ?? L("kein Zugriff"))
                    if let stats = model.stats {
                        row(L("Insgesamt"), L("{Anzahl} Dateien, {Anzahl} Ordner", "\(stats.files)", "\(stats.folders)"))
                        row(L("Größe"), Format.size(stats.bytes))
                        row(L("Auf Datenträger"), Format.size(stats.allocated))
                    } else {
                        row(L("Größe"), L("Wird berechnet …"))
                    }
                    row(L("Erstellt"), Format.date(v?.creationDate))
                    row(L("Geändert"), Format.date(v?.contentModificationDate))
                }
                .font(.callout)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).textSelection(.enabled)
        }
    }
}

/// The preview pane on the right side of the window.
final class PreviewPaneViewController: NSViewController {
    private var previewView: QLPreviewView!
    private let message = NSTextField(wrappingLabelWithString: "")
    private let builder = PreviewBuilder()
    private var pending: DispatchWorkItem?
    private var shown: [URL]?
    private var folderView: NSView?
    private var folderModel: FolderInfoModel?

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 600))
        previewView = QLPreviewView(frame: container.bounds, style: .normal)
        previewView.autostarts = false
        previewView.translatesAutoresizingMaskIntoConstraints = false
        message.alignment = .center
        message.textColor = .secondaryLabelColor
        message.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(previewView)
        container.addSubview(message)
        NSLayoutConstraint.activate([
            previewView.topAnchor.constraint(equalTo: container.topAnchor),
            previewView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            previewView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            previewView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            message.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            message.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            message.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
        ])
        view = container
        showMessage(L("Wähle eine Datei aus, um hier eine Vorschau zu sehen."))
    }

    // No close() here: QLPreviewView closes itself with its window (shouldCloseWithWindow).
    // Closing it a second time makes Quick Look abort the whole app.

    /// Called whenever the selection changes. Waits a moment so fast arrow-key scrolling stays smooth.
    func show(_ urls: [URL]) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.display(urls) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    /// Forget what is shown (e.g. when the pane is hidden), so it reloads next time.
    func clear() {
        pending?.cancel()
        guard isViewLoaded else { return }   // pane was never opened
        builder.cancel()
        removeFolderInfo()
        shown = nil
        previewView.previewItem = nil
    }

    private func removeFolderInfo() {
        folderModel?.cancel()
        folderModel = nil
        folderView?.removeFromSuperview()
        folderView = nil
    }

    private func showMessage(_ text: String) {
        removeFolderInfo()
        builder.cancel()
        previewView.previewItem = nil
        previewView.isHidden = true
        message.stringValue = text
        message.isHidden = false
    }

    /// Instead of the macOS preview: folder facts, or a photo on a device.
    private func showOwnView(_ hosting: NSView) {
        hosting.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        folderView = hosting
        builder.cancel()
        previewView.previewItem = nil
        previewView.isHidden = true
        message.isHidden = true
    }

    private func display(_ urls: [URL]) {
        guard urls != shown else { return }
        shown = urls
        if urls.isEmpty {
            showMessage(L("Wähle eine Datei aus, um hier eine Vorschau zu sehen."))
            return
        }
        if urls.count > 1 {
            let bytes = urls.reduce(Int64(0)) { sum, url in
                sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
            var text = L("{Anzahl} Elemente ausgewählt, {Größe} (ohne Ordnerinhalte)", "\(urls.count)", Format.size(bytes))
            if let comma = text.range(of: ", ") { text.replaceSubrange(comma, with: "\n") }   // two lines
            showMessage(text)
            return
        }
        removeFolderInfo()
        if let entry = urls[0].isDevice ? DeviceStore.shared.entry(urls[0]) : nil, !entry.isFolder {
            showOwnView(NSHostingView(rootView: DevicePreviewView(entry: entry)))
            return
        }
        if DirectoryReader.isDirectory(urls[0]) && FileOps.shared.isPlainFolder(urls[0]) {
            let model = FolderInfoModel(url: urls[0])
            folderModel = model
            showOwnView(NSHostingView(rootView: FolderInfoView(model: model)))
            return
        }
        let items = builder.items(for: urls) { [weak self] item in
            guard let self, self.previewView.previewItem === item else { return }
            self.previewView.previewItem = item
            self.previewView.refreshPreviewItem()
        }
        message.isHidden = true
        previewView.isHidden = false
        previewView.previewItem = items.first
    }
}

// MARK: - Preview window (space bar)

/// Panel that handles space / Esc / arrow keys itself, before any view inside can swallow them.
final class QuickLookPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey?(event) == true { return }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

/// Our own "Schnellansicht": one window for everything.
/// Folders → item count, size and dates; files → the normal macOS preview. Several items → ←/→ to page.
final class QuickLookWindowController: NSObject, NSWindowDelegate {
    private var panel: QuickLookPanel?
    private var fileView: QLPreviewView?
    private var folderModel: FolderInfoModel?
    private var urls: [URL] = []
    private var index = 0
    /// ↑/↓ pressed: move the selection in the main window (which then calls show again).
    var onArrow: ((NSEvent) -> Void)?
    /// The window was closed: give the focus back to the main window.
    var onClose: (() -> Void)?

    var isVisible: Bool { panel?.isVisible ?? false }
    var currentURL: URL? { index < urls.count ? urls[index] : nil }
    var showsFolder: Bool { folderModel != nil }

    func show(_ newURLs: [URL], over parent: NSWindow?) {
        guard !newURLs.isEmpty else { return }
        if newURLs == urls, isVisible { return }
        urls = newURLs
        index = 0
        let panel = self.panel ?? makePanel()
        display()
        if !panel.isVisible {
            if let parent {
                let frame = parent.frame
                panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.midY - panel.frame.height / 2))
            } else {
                panel.center()
            }
            panel.makeKeyAndOrderFront(nil)
            // The window is on screen with its final size now: render the file again at full size.
            if let view = fileView, !view.isHidden, view.previewItem != nil {
                panel.contentView?.layoutSubtreeIfNeeded()
                view.refreshPreviewItem()
            }
        }
    }

    func close() {
        guard isVisible else { return }
        panel?.close()   // → windowWillClose
    }

    /// Call once when the main window closes.
    func shutdown() {
        close()
        fileView?.close()
        fileView = nil
    }

    private func display() {
        guard let panel, let url = currentURL else { return }
        folderModel?.cancel()
        folderModel = nil
        let name = displayName(of: url)
        panel.title = urls.count > 1 ? L("{Name}  ({Nummer} von {Anzahl})", name, "\(index + 1)", "\(urls.count)") : name

        if DirectoryReader.isDirectory(url) && FileOps.shared.isPlainFolder(url) {
            fileView?.previewItem = nil
            fileView?.isHidden = true
            let model = FolderInfoModel(url: url)
            folderModel = model
            let hosting = NSHostingView(rootView: FolderInfoView(model: model))
            install(hosting)
        } else if url.isDevice {
            // Fetch the photo or video first, show its small picture meanwhile.
            guard let entry = DeviceStore.shared.entry(url) else { return }
            fileView?.previewItem = nil
            install(NSHostingView(rootView: DevicePreviewView(entry: entry, loading: true)))
            let stillWanted = { [weak self] in self?.currentURL == url && self?.isVisible != false }
            DeviceStore.shared.localCopy(url, stillWanted: stillWanted) { [weak self] result in
                guard stillWanted(), let self else { return }
                switch result {
                case .success(let copy): self.showFile(copy)
                case .failure(let error): self.install(NSTextField(wrappingLabelWithString: error.localizedDescription))
                }
            }
        } else {
            showFile(url)
        }
    }

    private func showFile(_ url: URL) {
        guard let panel else { return }
        do {
            let view = fileView ?? {
                let view = QLPreviewView(frame: panel.contentView?.bounds ?? .zero, style: .normal)!
                view.shouldCloseWithWindow = false   // reused; closed once in shutdown()
                view.autostarts = true
                fileView = view
                return view
            }()
            view.isHidden = false
            install(view)
            // Lay out first: QLPreviewView renders at its current size, and a zero-sized view
            // only gets a small thumbnail instead of the full document.
            panel.contentView?.layoutSubtreeIfNeeded()
            view.previewItem = url as NSURL
        }
    }

    private func install(_ view: NSView) {
        guard let content = panel?.contentView else { return }
        for sub in content.subviews where sub !== view { sub.removeFromSuperview() }
        if view.superview !== content {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: content.topAnchor),
                view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            ])
        }
    }

    private func page(_ step: Int) {
        guard urls.count > 1 else { return }
        index = (index + step + urls.count) % urls.count
        display()
    }

    private func makePanel() -> QuickLookPanel {
        let panel = QuickLookPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
                                   styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 320, height: 260)
        panel.contentView = NSView()
        panel.delegate = self
        panel.setFrameAutosaveName("QuickLookWindow")
        panel.onKey = { [weak self] event in
            guard let self else { return false }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard mods.isEmpty else { return false }
            switch event.keyCode {
            case 49, 53: self.close(); return true          // space, Esc
            case 125, 126: self.onArrow?(event); return true  // ↓ ↑
            case 123: self.page(-1); return true             // ←
            case 124: self.page(1); return true              // →
            default: return false
            }
        }
        self.panel = panel
        return panel
    }

    func windowWillClose(_ notification: Notification) {
        folderModel?.cancel()
        folderModel = nil
        fileView?.previewItem = nil
        urls = []
        DispatchQueue.main.async { [weak self] in self?.onClose?() }
    }
}
