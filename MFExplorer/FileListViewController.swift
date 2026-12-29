import AppKit

protocol FileListDelegate: AnyObject {
    func fileList(_ list: FileListViewController, openFolder url: URL)
    func fileListDidChange(_ list: FileListViewController)
    func fileList(_ list: FileListViewController, rename url: URL, to name: String)
    func fileList(_ list: FileListViewController, buildMenu menu: NSMenu, clicked: FileItem?)
}

/// Semi-transparent selection rectangle.
private final class RubberBandView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.15).setFill()
        bounds.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.8).setStroke()
        let path = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 1
        path.stroke()
    }
}

final class FileTableView: NSTableView {
    var onOpen: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if (event.keyCode == 36 || event.keyCode == 76) && mods.isEmpty { onOpen?(); return }   // Enter
        if event.keyCode == 125 && mods == .command { onOpen?(); return }                       // Cmd+Down
        super.keyDown(with: event)
    }

    /// Dragging starts on the icon or the name, or anywhere on an already selected row. Elsewhere: selection rectangle.
    private func isOnName(_ point: NSPoint, row: Int) -> Bool {
        guard row >= 0 else { return false }
        let col = column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
        guard col >= 0, let cell = view(atColumn: col, row: row, makeIfNecessary: false) as? NSTableCellView else { return true }
        let cellRect = cell.convert(cell.bounds, to: self)
        var right = cellRect.minX + 24
        if let text = cell.textField {
            let textRect = text.convert(text.bounds, to: self)
            right = textRect.minX + min(text.intrinsicContentSize.width, textRect.width) + 4
        }
        return point.x >= cellRect.minX && point.x <= right
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        let mods = event.modifierFlags.intersection([.command, .shift])
        // Like Windows: an already selected row can be dragged from anywhere, and the whole selection moves.
        let onSelectedRow = row >= 0 && selectedRowIndexes.contains(row) && mods.isEmpty
        if event.clickCount > 1 || onSelectedRow || isOnName(point, row: row) {
            super.mouseDown(with: event)
            return
        }
        window?.makeFirstResponder(self)
        rubberBand(from: point, event: event, clickedRow: row)
    }

    private func rubberBand(from start: NSPoint, event: NSEvent, clickedRow: Int) {
        let mods = event.modifierFlags.intersection([.command, .shift])
        let initial = selectedRowIndexes
        let anchor = selectedRow
        let overlay = RubberBandView()
        var moved = false

        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            autoscroll(with: next)
            let p = convert(next.locationInWindow, from: nil)
            if !moved && hypot(p.x - start.x, p.y - start.y) < 4 { continue }
            if !moved { moved = true; addSubview(overlay) }
            let rect = NSRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
            overlay.frame = rect
            let range = rows(in: rect)
            let hits = IndexSet(integersIn: range.location..<(range.location + range.length))
            if mods.contains(.command) {
                selectRowIndexes(initial.symmetricDifference(hits), byExtendingSelection: false)
            } else if mods.contains(.shift) {
                selectRowIndexes(initial.union(hits), byExtendingSelection: false)
            } else {
                selectRowIndexes(hits, byExtendingSelection: false)
            }
        }
        overlay.removeFromSuperview()
        guard !moved else { return }

        // A plain click without dragging.
        if clickedRow < 0 {
            if mods.isEmpty { deselectAll(nil) }
        } else if mods.contains(.command) {
            if initial.contains(clickedRow) { deselectRow(clickedRow) } else { selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: true) }
        } else if mods.contains(.shift), anchor >= 0 {
            selectRowIndexes(IndexSet(integersIn: min(anchor, clickedRow)...max(anchor, clickedRow)), byExtendingSelection: false)
        } else {
            selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
        }
    }
}

/// Each parallel worker writes only its own slot.
private struct UncheckedSlots: @unchecked Sendable { let buffer: UnsafeMutableBufferPointer<FileDetails?> }

/// The main view: details table or icon grid, a folder's contents or search results.
final class FileListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSTextFieldDelegate,
    NSCollectionViewDataSource, NSCollectionViewDelegate {
    weak var delegate: FileListDelegate?
    let tableView = FileTableView()
    let iconView = IconCollectionView()
    private let scrollView = NSScrollView()
    private let iconScroll = NSScrollView()
    private let messageLabel = NSTextField(labelWithString: "")
    private let messageButton = NSButton(title: L("Festplattenvollzugriff erlauben …"), target: nil, action: nil)
    /// macOS keeps an old entry (from version 1.2 or earlier) that looks switched on but no longer fits the app.
    private let messageHint = NSTextField(wrappingLabelWithString: L("Schon eingeschaltet? Dann entferne MFExplorer dort mit „−“, füge es mit „+“ neu hinzu und starte die App neu."))
    private let messageStack = NSStackView()
    private let headerMenu = NSMenu()
    private let rowMenu = NSMenu()

    private(set) var items: [FileItem] = []
    private(set) var folderURL: URL?
    private var loadGeneration = 0
    /// Changes on this Mac (any program). `networkWatcher` additionally covers servers, where macOS keeps no change log.
    private lazy var watcher = FolderWatcher { [weak self] _ in self?.scheduleReload() }
    private var networkWatcher: DispatchSourceFileSystemObject?
    private var networkWatchedURL: URL?
    private var isLoading = false
    private var pendingReload: DispatchWorkItem?

    private var renamingURL: URL?
    private var renameCancelled = false
    var isRenaming: Bool { renamingURL != nil }

    private(set) var viewMode: ViewMode = ViewMode(rawValue: Settings.shared.defaultViewMode) ?? .details
    private(set) var searchQuery: String?
    private(set) var isSearchRunning = false
    private var detailGeneration = 0
    private let detailQueue = DispatchQueue(label: "MFExplorer.Details", qos: .userInitiated)

    // Content search ("Inhalt")
    private let contentSearch = ContentSearch()
    private var searchesContent = false
    private var nameSearchDone = true
    private var contentSearchDone = true
    private var nameHits = Set<URL>()
    private var contentHits = Set<URL>()
    private enum SnippetState { case text(String), unreadable }
    private var snippets: [URL: SnippetState] = [:]
    private var snippetsLoading = Set<URL>()
    private let snippetQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .utility
        return queue
    }()

    /// The view that has the keyboard focus in the current mode.
    var activeView: NSView { viewMode == .details ? tableView : iconView }

    private var selectedIndexes: IndexSet {
        if viewMode == .details { return tableView.selectedRowIndexes }
        return IndexSet(iconView.selectionIndexPaths.map(\.item))
    }

    var selectedItems: [FileItem] {
        selectedIndexes.compactMap { $0 < items.count ? items[$0] : nil }
    }

    private func setSelection(_ indexes: IndexSet, scroll: Bool = false) {
        if viewMode == .details {
            tableView.selectRowIndexes(indexes, byExtendingSelection: false)
            if scroll, let first = indexes.first { tableView.scrollRowToVisible(first) }
        } else {
            iconView.deselectAll(nil)
            let paths = Set(indexes.map { IndexPath(item: $0, section: 0) })
            iconView.selectItems(at: paths, scrollPosition: scroll ? .nearestHorizontalEdge : [])
            if scroll, let first = indexes.first { iconView.scrollToItems(at: [IndexPath(item: first, section: 0)], scrollPosition: .nearestHorizontalEdge) }
            delegate?.fileListDidChange(self)
        }
    }

    private func reloadViews(keepSelection: Bool = true) {
        let selection = keepSelection ? Set(selectedItems.map(\.url)) : []
        tableView.reloadData()
        iconView.reloadData()
        if keepSelection {
            setSelection(IndexSet(items.indices.filter { selection.contains(items[$0].url) }))
        }
    }

    // MARK: - View

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))

        for scroll in [scrollView, iconScroll] {
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.borderType = .noBorder
        }
        scrollView.hasHorizontalScroller = true
        scrollView.documentView = tableView

        tableView.style = .fullWidth
        tableView.allowsMultipleSelection = true
        tableView.allowsColumnReordering = true
        tableView.allowsColumnResizing = true
        tableView.allowsEmptySelection = true
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.rowHeight = 30
        tableView.gridStyleMask = []
        tableView.usesAlternatingRowBackgroundColors = false

        for info in Column.all {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(info.id))
            column.title = info.title
            column.width = info.width
            column.minWidth = info.id == "name" ? 120 : 50
            column.isHidden = !(info.id == "name" || Column.standard.contains(info.id))
            column.sortDescriptorPrototype = NSSortDescriptor(key: info.id, ascending: true)
            if info.rightAligned { column.headerCell.alignment = .right }
            tableView.addTableColumn(column)
        }
        headerMenu.delegate = self
        tableView.headerView?.menu = headerMenu
        rowMenu.delegate = self
        tableView.menu = rowMenu
        tableView.autosaveName = "FileListColumns"
        tableView.autosaveTableColumns = true
        adoptOldColumns()
        updateColumnVisibility()

        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(doubleClicked(_:))
        tableView.onOpen = { [weak self] in self?.openSelection() }

        // Icon view
        let layout = NSCollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 6
        layout.minimumLineSpacing = 6
        layout.sectionInset = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        iconView.collectionViewLayout = layout
        iconView.isSelectable = true
        iconView.allowsMultipleSelection = true
        iconView.allowsEmptySelection = true
        iconView.backgroundColors = [.controlBackgroundColor]
        iconView.register(IconItem.self, forItemWithIdentifier: IconItem.identifier)
        iconView.register(EmptyGapView.self, forSupplementaryViewOfKind: NSCollectionView.elementKindInterItemGapIndicator,
                          withIdentifier: EmptyGapView.identifier)
        iconView.dataSource = self
        iconView.delegate = self
        iconView.menu = rowMenu
        iconView.onOpen = { [weak self] in self?.openSelection() }
        iconView.onDoubleClick = { [weak self] index in
            guard let self, index < self.items.count else { return }
            self.open([self.items[index]])
        }
        iconView.onSelectionChangedByMenu = { [weak self] in
            guard let self else { return }
            self.delegate?.fileListDidChange(self)
        }
        iconScroll.documentView = iconView

        // Drag & drop
        let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        for view in [tableView, iconView] as [NSView] {
            view.registerForDraggedTypes([.fileURL] + promiseTypes)
        }
        tableView.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        tableView.setDraggingSourceOperationMask([.copy, .move, .generic, .link, .delete], forLocal: false)
        tableView.draggingDestinationFeedbackStyle = .regular
        iconView.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        iconView.setDraggingSourceOperationMask([.copy, .move, .generic, .link, .delete], forLocal: false)

        messageLabel.textColor = .secondaryLabelColor
        messageLabel.alignment = .center
        messageButton.target = self
        messageButton.action = #selector(openPrivacySettings(_:))
        messageStack.orientation = .vertical
        messageStack.spacing = 10
        messageStack.addArrangedSubview(messageLabel)
        messageStack.addArrangedSubview(messageButton)
        messageHint.textColor = .secondaryLabelColor
        messageHint.alignment = .center
        messageHint.font = .systemFont(ofSize: 11)
        messageHint.isSelectable = false
        messageHint.widthAnchor.constraint(lessThanOrEqualToConstant: 360).isActive = true
        messageStack.addArrangedSubview(messageHint)
        messageStack.translatesAutoresizingMaskIntoConstraints = false
        messageStack.isHidden = true

        container.addSubview(scrollView)
        container.addSubview(iconScroll)
        container.addSubview(messageStack)
        for scroll in [scrollView, iconScroll] {
            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: container.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            messageStack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            messageStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 60),
            messageStack.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -40),
        ])
        view = container
        applyViewMode()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let defaults = UserDefaults.standard
        let key = defaults.string(forKey: "sortKey") ?? "name"
        let ascending = defaults.object(forKey: "sortAscending") as? Bool ?? true
        tableView.sortDescriptors = [NSSortDescriptor(key: key, ascending: ascending)]
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(devicesChanged), name: .devicesChanged, object: nil)
        nc.addObserver(self, selector: #selector(columnsChanged), name: .columnsChanged, object: nil)
        nc.addObserver(self, selector: #selector(settingsChanged), name: .settingsChanged, object: nil)
        nc.addObserver(self, selector: #selector(clipboardChanged), name: .clipboardChanged, object: nil)
        nc.addObserver(self, selector: #selector(appBecameActive), name: .filesChanged, object: nil)   // also covers servers
        nc.addObserver(self, selector: #selector(appBecameActive), name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func devicesChanged() { if folderURL?.isDevice == true { scheduleReload(after: 0.1) } }

    /// Safety net: coming back to the app always shows the current state.
    @objc private func appBecameActive() { scheduleReload() }

    deinit {
        NotificationCenter.default.removeObserver(self)
        networkWatcher?.cancel()
    }

    @objc private func settingsChanged() {
        if let searchQuery, let folderURL { startSearch(searchQuery, in: folderURL) } else { reload() }
    }

    @objc private func clipboardChanged() {
        guard !isRenaming else { return }
        reloadViews()
    }

    // MARK: - View mode (details / icons)

    func setViewMode(_ mode: ViewMode) {
        guard mode != viewMode else { return }
        let selection = selectedIndexes
        let hadFocus = view.window?.firstResponder === activeView
        viewMode = mode
        applyViewMode()
        iconView.reloadData()
        setSelection(selection, scroll: true)
        if hadFocus { view.window?.makeFirstResponder(activeView) }
    }

    private func applyViewMode() {
        let details = viewMode == .details
        scrollView.isHidden = !details
        iconScroll.isHidden = details
        if let layout = iconView.collectionViewLayout as? NSCollectionViewFlowLayout {
            layout.itemSize = viewMode.itemSize
            layout.invalidateLayout()
        }
    }

    // MARK: - Loading

    /// Shows the contents of `url`. `select` highlights items (e.g. the folder you came from),
    /// `rename` starts renaming the first of them (used for "Neuer Ordner").
    /// `automatic`: something changed on disk – update quietly, without scrolling, and only if the list really differs.
    func load(_ url: URL, select: [URL] = [], rename: Bool = false, preserveSelection: Bool = false, automatic: Bool = false) {
        if searchQuery != nil { endSearchMode() }
        folderURL = url
        watcher.watch(DirectoryReader.sources(of: url))   // before reading, so no change in between gets lost
        loadGeneration += 1
        isLoading = true
        let generation = loadGeneration
        let includeHidden = Settings.shared.showHiddenFiles
        var wanted = Set(select.map(\.standardizedFileURL))
        if preserveSelection && !automatic { wanted.formUnion(selectedItems.map(\.url.standardizedFileURL)) }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try DirectoryReader.contents(of: url, includeHidden: includeHidden) }
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == self.loadGeneration else { return }
                self.isLoading = false
                self.watchNetworkFolder(url)
                if automatic {
                    // The user may have clicked or started renaming while we were reading.
                    if self.isBusy { self.scheduleReload(after: 1); return }
                    if case .success(let list) = result, self.showsSame(list) { self.loadDetails(); return }
                    let selection = Set(self.selectedItems.map(\.url.standardizedFileURL))
                    self.apply(result, select: selection, scrollToTop: false, scrollToSelection: false)
                    return
                }
                self.apply(result, select: wanted, scrollToTop: !preserveSelection && select.isEmpty)
                if rename, let first = select.first { self.beginRename(first) }
            }
        }
    }

    func reload() {
        guard let folderURL, searchQuery == nil else { return }
        load(folderURL, preserveSelection: true)
    }

    private func showsSame(_ list: [FileItem]) -> Bool {
        guard !items.isEmpty, list.count == items.count else { return false }
        let current = Dictionary(items.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        return list.allSatisfy { current[$0.url]?.looksSame(as: $0) == true }
    }

    private func apply(_ result: Result<[FileItem], Error>, select wanted: Set<URL>, scrollToTop: Bool, scrollToSelection: Bool = true) {
        switch result {
        case .success(let list):
            // Keep known details until the new ones are read, so the columns don't flicker.
            let known = Dictionary(items.map { ($0.url, $0.details) }, uniquingKeysWith: { first, _ in first })
            for item in list { item.details = known[item.url] ?? nil }
            items = list
            sortItems()
            if items.isEmpty {
                showMessage(folderURL.map(TrashBin.isHome) == true ? L("Der Papierkorb ist leer.") : L("Dieser Ordner ist leer."), button: false)
            } else {
                messageStack.isHidden = true
            }
        case .failure(let error):
            items = []
            let code = error is DeviceError ? 0 : (error as NSError).code
            if let error = error as? DeviceError {
                showMessage(error.message, button: false)
            } else if code == NSFileReadNoPermissionError {
                showMessage(L("Kein Zugriff auf diesen Ordner. macOS erlaubt das erst nach deiner Freigabe.").replacingOccurrences(of: ". ", with: ".\n"), button: true)
            } else if code == NSFileReadNoSuchFileError {
                showMessage(L("Dieser Ordner existiert nicht (mehr)."), button: false)
            } else {
                showMessage(L("Der Ordner konnte nicht geöffnet werden.") + "\n" + error.localizedDescription, button: false)
            }
        }
        reloadViews(keepSelection: false)

        let rows = IndexSet(items.indices.filter { wanted.contains(items[$0].url.standardizedFileURL) })
        setSelection(rows, scroll: scrollToSelection && !rows.isEmpty)
        if rows.isEmpty, scrollToTop, !items.isEmpty {
            if viewMode == .details { tableView.scrollRowToVisible(0) } else { iconView.scroll(.zero) }
        }
        loadDetails()
        delegate?.fileListDidChange(self)
    }

    private func showMessage(_ text: String, button: Bool) {
        messageLabel.stringValue = text
        messageButton.isHidden = !button
        messageHint.isHidden = !button
        messageStack.isHidden = false
    }

    @objc private func openPrivacySettings(_ sender: Any?) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    private func watchNetworkFolder(_ url: URL) {
        guard url != networkWatchedURL else { return }
        networkWatcher?.cancel()
        networkWatcher = nil
        networkWatchedURL = url
        guard (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == false else { return }
        let fd = Darwin.open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in self?.scheduleReload() }
        source.setCancelHandler { close(fd) }
        source.resume()
        networkWatcher = source
    }

    /// Don't change the list under the user's hands: while typing a name or while a mouse button is held down.
    private var isBusy: Bool {
        if isRenaming, !(view.window?.firstResponder is NSText) { renamingURL = nil }   // typing ended without notice
        return isRenaming || NSEvent.pressedMouseButtons != 0
    }

    /// Collects changes for a moment, then reloads. A reload that is already planned is never pushed back,
    /// otherwise steady changes (a running download) would keep the list from ever updating.
    private func scheduleReload(after delay: Double = 0.3) {
        guard pendingReload == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingReload = nil
            guard let folderURL = self.folderURL, self.searchQuery == nil else { return }
            if self.isLoading || self.isBusy { self.scheduleReload(after: 0.5); return }
            self.load(folderURL, preserveSelection: true, automatic: true)
        }
        pendingReload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Search

    /// Finds files and folders whose name contains `query`, in `root` and all subfolders.
    /// With the "Inhalt" switch on, also files whose content contains it (via the macOS search index).
    /// Results appear while the search is still running.
    func startSearch(_ query: String, in root: URL) {
        contentSearch.stop()
        snippetQueue.cancelAllOperations()
        searchQuery = query
        searchesContent = Settings.shared.searchContent
        updateColumnVisibility()
        folderURL = root
        loadGeneration += 1
        let generation = loadGeneration
        items = []
        nameHits = []
        contentHits = []
        snippets = [:]
        snippetsLoading = []
        nameSearchDone = false
        contentSearchDone = !searchesContent
        isSearchRunning = true
        messageStack.isHidden = true
        reloadViews(keepSelection: false)
        delegate?.fileListDidChange(self)

        if root.isDevice {   // names only, everything is already known
            contentSearchDone = true
            let found = DeviceStore.shared.files(below: [root])
                .filter { Settings.shared.showHiddenFiles || !$0.isHidden }
                .filter { $0.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }.map(FileItem.init)
            nameHits = Set(found.map(\.url))
            nameSearchDone = true
            addSearchResults(found)
            searchStateChanged(query)
            return
        }

        let includeHidden = Settings.shared.showHiddenFiles
        let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [.skipsPackageDescendants] : [.skipsHiddenFiles, .skipsPackageDescendants]
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let enumerators = DirectoryReader.sources(of: root).compactMap {
                FileManager.default.enumerator(at: $0, includingPropertiesForKeys: FileItem.resourceKeys, options: options, errorHandler: { _, _ in true })
            }
            var batch: [FileItem] = []
            var lastFlush = Date()
            var total = 0
            func flush(done: Bool) {
                let found = batch
                batch = []
                DispatchQueue.main.async {
                    guard let self, generation == self.loadGeneration else { return }
                    self.nameHits.formUnion(found.map(\.url.standardizedFileURL))
                    self.addSearchResults(found)
                    if done { self.nameSearchDone = true }
                    self.searchStateChanged(query)
                }
            }
            for case let url as URL in enumerators.joined() {
                if self?.loadGeneration != generation { return }
                if url.lastPathComponent.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                    batch.append(FileItem(url: url))
                    total += 1
                    if total >= 10_000 { break }
                }
                if !batch.isEmpty && Date().timeIntervalSince(lastFlush) > 0.3 {
                    flush(done: false)
                    lastFlush = Date()
                }
            }
            flush(done: true)
        }

        guard searchesContent else { return }
        contentSearch.start(query, in: root) { [weak self] urls in
            DispatchQueue.global(qos: .userInitiated).async {
                let found = Self.filterContentHits(urls, root: root, includeHidden: includeHidden).map(FileItem.init)
                DispatchQueue.main.async {
                    guard let self, generation == self.loadGeneration else { return }
                    self.contentHits = Set(found.map(\.url.standardizedFileURL))
                    self.addSearchResults(found)
                    self.contentSearchDone = true
                    self.searchStateChanged(query)
                }
            }
        }
    }

    /// Spotlight also looks inside app bundles and hidden folders – leave those out, like the name search does.
    private static func filterContentHits(_ urls: [URL], root: URL, includeHidden: Bool) -> [URL] {
        let rootPath = root.standardizedFileURL.path
        var packageCache: [String: Bool] = [:]
        return urls.filter { url in
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(rootPath + "/") else { return false }
            var parent = url.deletingLastPathComponent().standardizedFileURL
            while parent.path.count > rootPath.count {
                let isPackage = packageCache[parent.path] ?? ((try? parent.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false)
                packageCache[parent.path] = isPackage
                if isPackage { return false }
                parent = parent.deletingLastPathComponent()
            }
            if includeHidden { return true }
            let relative = path.dropFirst(rootPath.count + 1)
            return !relative.split(separator: "/").contains { $0.hasPrefix(".") }
        }
    }

    private func addSearchResults(_ found: [FileItem]) {
        let known = Set(items.map(\.url.standardizedFileURL))
        let fresh = found.filter { !known.contains($0.url.standardizedFileURL) }
        guard !fresh.isEmpty else { return }
        items.append(contentsOf: fresh)
        sortItems()
        reloadViews()
    }

    private func searchStateChanged(_ query: String) {
        isSearchRunning = !(nameSearchDone && contentSearchDone)
        if !isSearchRunning { loadDetails() }
        if !isSearchRunning && items.isEmpty {
            showMessage(L("Keine Treffer für „{Suchwort}“.", query), button: false)
        }
        if searchesContent { tableView.reloadData(forRowIndexes: IndexSet(items.indices), columnIndexes: snippetColumnIndexes) }
        delegate?.fileListDidChange(self)
    }

    private var snippetColumnIndexes: IndexSet {
        let index = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier("snippet"))
        return index >= 0 ? IndexSet(integer: index) : IndexSet()
    }

    /// Text for the "Fundstelle" column. The line is read only for rows that are actually visible.
    private func snippetCell(_ item: FileItem) -> NSAttributedString {
        func plain(_ text: String) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [.foregroundColor: NSColor.tertiaryLabelColor,
                                                          .font: NSFont.systemFont(ofSize: NSFont.systemFontSize)])
        }
        guard let query = searchQuery else { return plain("") }
        let url = item.url.standardizedFileURL
        if !contentHits.contains(url) {
            return plain(nameHits.contains(url) ? L("Treffer im Namen") : "")
        }
        switch snippets[url] {
        case .text(let line)?: return Snippet.highlighted(line, word: query)
        case .unreadable?: return plain(L("Im Inhalt gefunden"))
        case nil:
            loadSnippet(for: url, query: query)
            return plain(L("Wird gelesen …"))
        }
    }

    private func loadSnippet(for url: URL, query: String) {
        guard !snippetsLoading.contains(url) else { return }
        snippetsLoading.insert(url)
        let generation = loadGeneration
        snippetQueue.addOperation { [weak self] in
            let line = Snippet.find(query, in: url)
            DispatchQueue.main.async {
                guard let self, generation == self.loadGeneration else { return }
                self.snippets[url] = line.map { .text($0) } ?? .unreadable
                if let row = self.items.firstIndex(where: { $0.url.standardizedFileURL == url }) {
                    self.tableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: self.snippetColumnIndexes)
                }
            }
        }
    }

    #if DEBUG
    /// Test helper: what the "Fundstelle" column shows for each result.
    func debugSearchReport() -> [String] {
        items.map { "\($0.url.lastPathComponent) | \(snippetCell($0).string)" }
    }
    #endif

    /// Leave search mode and show the folder again.
    func endSearch() {
        guard searchQuery != nil, let folderURL else { return }
        load(folderURL)
    }

    private func endSearchMode() {
        contentSearch.stop()
        snippetQueue.cancelAllOperations()
        searchQuery = nil
        isSearchRunning = false
        updateColumnVisibility()
    }

    // MARK: - Sorting

    var sortKey: String { tableView.sortDescriptors.first?.key ?? "name" }
    var sortAscending: Bool { tableView.sortDescriptors.first?.ascending ?? true }

    func setSort(key: String? = nil, ascending: Bool? = nil) {
        tableView.sortDescriptors = [NSSortDescriptor(key: key ?? sortKey, ascending: ascending ?? sortAscending)]
    }

    private func sortItems() {
        let key = sortKey, ascending = sortAscending
        items.sort { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }   // folders always on top, like Windows
            var result = key == "location"
                ? a.url.deletingLastPathComponent().path.localizedStandardCompare(b.url.deletingLastPathComponent().path)
                : FileItem.compare(a, b, key: key)
            if result == .orderedSame { result = a.name.localizedStandardCompare(b.name) }
            return ascending ? result == .orderedAscending : result == .orderedDescending
        }
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        UserDefaults.standard.set(sortKey, forKey: "sortKey")
        UserDefaults.standard.set(sortAscending, forKey: "sortAscending")
        let selected = Set(selectedItems.map(\.url))
        sortItems()
        reloadViews(keepSelection: false)
        setSelection(IndexSet(items.indices.filter { selected.contains(items[$0].url) }))
        if Column.with(sortKey)?.isDetail == true, items.contains(where: { $0.details == nil }) { loadDetails() }
    }

    private func locationText(_ item: FileItem) -> String {
        let path = item.url.deletingLastPathComponent().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    // MARK: - Table data

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, row < items.count else { return nil }
        let item = items[row]
        let id = column.identifier.rawValue
        let dimmed = item.isHidden || FileClipboard.shared.isCut(item.url)
        if id == "name" {
            let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("NameCell"), owner: self) as? NSTableCellView
                ?? Cells.iconCell("NameCell", iconSize: FileItem.listIconSize)
            cell.textField?.isEditable = false
            cell.textField?.drawsBackground = false
            cell.textField?.stringValue = item.name
            cell.imageView?.image = item.icon
            cell.alphaValue = dimmed ? 0.5 : 1
            return cell
        }
        let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("TextCell"), owner: self) as? NSTableCellView
            ?? Cells.textCell("TextCell")
        let text: String
        switch id {
        case "modified": text = Format.date(item.modified)
        case "added": text = Format.date(item.added)
        case "created": text = Format.date(item.created)
        case "accessed": text = Format.date(item.accessed)
        case "type": text = item.typeName
        case "size": text = Format.size(item.size)
        case "tags": text = item.tags.joined(separator: ", ")
        case "extension": text = item.fileExtension
        case "location" where item.url.isDevice: text = item.url.deletingLastPathComponent().path
        case "location": text = locationText(item)
        case "snippet":
            cell.textField?.alignment = .left
            cell.textField?.attributedStringValue = snippetCell(item)
            cell.toolTip = cell.textField?.stringValue
            cell.alphaValue = 1
            return cell
        default: text = item.details?.text(id) ?? ""
        }
        cell.toolTip = Column.with(id)?.isDetail == true && !text.isEmpty ? text : nil
        cell.textField?.stringValue = text
        cell.textField?.alignment = Column.with(id)?.rightAligned == true ? .right : .left
        cell.textField?.textColor = .secondaryLabelColor
        cell.alphaValue = dimmed ? 0.5 : 1
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        delegate?.fileListDidChange(self)
    }

    // MARK: - Icon view data

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let tile = collectionView.makeItem(withIdentifier: IconItem.identifier, for: indexPath)
        guard let tile = tile as? IconItem, indexPath.item < items.count else { return tile }
        let item = items[indexPath.item]
        let size = viewMode.iconSize
        let dimmed = item.isHidden || FileClipboard.shared.isCut(item.url)
        let thumbnails = ThumbnailCache.shared
        if !item.isFolder, let cached = thumbnails.cached(item.url, size: size) {
            tile.configure(item, size: size, image: cached, dimmed: dimmed)
        } else {
            tile.configure(item, size: size, image: fileIcon(of: item.url), dimmed: dimmed)
            if !item.isFolder {
                let url = item.url
                // Only used for devices: what is on screen first, nothing for tiles that show another photo by now.
                let urgency: () -> DeviceStore.Urgency? = { [weak tile, weak self] in
                    guard let tile, let self, tile.url == url else { return nil }
                    guard tile.view.window != nil else { return .later }   // prepared, but not on screen yet
                    return self.iconView.visibleRect.intersects(tile.view.frame) ? .visible : .later
                }
                thumbnails.request(url, size: size, scale: view.window?.backingScaleFactor ?? 2, urgency: urgency) { [weak tile] image in
                    guard let tile, tile.url == url else { return }
                    tile.setImage(image)
                }
            }
        }
        return tile
    }

    func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                        at indexPath: IndexPath) -> NSView {
        collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: EmptyGapView.identifier, for: indexPath)
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        delegate?.fileListDidChange(self)
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        delegate?.fileListDidChange(self)
    }

    // MARK: - Opening

    @objc private func doubleClicked(_ sender: Any?) {
        let row = tableView.clickedRow
        guard row >= 0, row < items.count else { return }
        open([items[row]])
    }

    func openSelection() { open(selectedItems) }

    private func open(_ list: [FileItem]) {
        for file in list where !file.isFolder {
            guard file.url.isDevice else { NSWorkspace.shared.open(file.url); continue }
            DeviceStore.shared.localCopy(file.url) { result in
                switch result {
                case .success(let copy): NSWorkspace.shared.open(copy)
                case .failure(let error): FileOps.showErrors(L("Das konnte nicht geöffnet werden"), [error.localizedDescription])
                }
            }
        }
        if let folder = list.first(where: \.isFolder) { delegate?.fileList(self, openFolder: folder.url) }
    }

    // MARK: - Renaming (F2)

    func beginRename(_ url: URL? = nil) {
        guard let target = (url ?? selectedItems.first?.url)?.standardizedFileURL,
              let row = items.firstIndex(where: { $0.url.standardizedFileURL == target }) else { NSSound.beep(); return }
        setSelection(IndexSet(integer: row), scroll: true)
        if viewMode != .details {
            // Icon view: ask in a small dialog.
            let original = items[row].url
            DispatchQueue.main.async { [weak self] in
                guard let self, let name = FileOps.askNewName(for: original) else { return }
                self.delegate?.fileList(self, rename: original, to: name)
            }
            return
        }
        let col = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
        guard col >= 0, let cell = tableView.view(atColumn: col, row: row, makeIfNecessary: true) as? NSTableCellView,
              let field = cell.textField else { return }
        renamingURL = items[row].url
        renameCancelled = false
        field.stringValue = items[row].url.lastPathComponent   // the real name, with extension
        field.isEditable = true
        field.isSelectable = true
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.focusRingType = .exterior
        field.delegate = self
        cell.alphaValue = 1
        view.window?.makeFirstResponder(field)
        if let editor = field.currentEditor() {
            let name = field.stringValue as NSString
            let ext = items[row].isFolder ? "" : name.pathExtension
            let length = ext.isEmpty ? name.length : name.length - (ext as NSString).length - 1
            editor.selectedRange = NSRange(location: 0, length: max(0, length))
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard isRenaming else { return false }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            renameCancelled = true
            view.window?.makeFirstResponder(tableView)
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            view.window?.makeFirstResponder(tableView)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let url = renamingURL else { return }
        renamingURL = nil
        field.isEditable = false
        field.drawsBackground = false
        field.delegate = nil
        let newName = field.stringValue
        let cancelled = renameCancelled
        reloadViews()   // show the normal name again
        if !cancelled { delegate?.fileList(self, rename: url, to: newName) }
    }

    // MARK: - Drag & drop (details)

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row < items.count, !isRenaming else { return nil }
        return items[row].url.isDevice ? DeviceDragItem(items[row].url) : items[row].url as NSURL
    }

    func tableView(_ tableView: NSTableView, updateDraggingItemsForDrag info: NSDraggingInfo) {
        let nameColumn = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("name"))
        DropRules.showAsRows(info, in: tableView, width: nameColumn?.width ?? 300, rowHeight: tableView.rowHeight)
    }

    private func dropTarget(index: Int, on: Bool) -> URL? {
        if on, index >= 0, index < items.count, items[index].isFolder { return items[index].url }
        return searchQuery == nil ? folderURL : nil   // search results: only drops onto folders
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        let onFolder = operation == .on && row >= 0 && row < items.count && items[row].isFolder
        if onFolder, let target = dropTarget(index: row, on: true) {
            let result = DropRules.operation(info, into: target)
            if !result.isEmpty { return result }
        }
        // Not on a folder (or not possible there): drop into the current folder, highlight the whole list.
        tableView.setDropRow(-1, dropOperation: .on)
        guard let folder = dropTarget(index: -1, on: false) else { return [] }
        return DropRules.operation(info, into: folder)
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let target = dropTarget(index: row, on: dropOperation == .on) else { return false }
        return accept(info, into: target)
    }

    private func accept(_ info: NSDraggingInfo, into target: URL) -> Bool {
        let intoCurrent = searchQuery == nil && target.standardizedFileURL == folderURL?.standardizedFileURL
        return DropRules.accept(info, into: target) { [weak self] results in
            guard let self, intoCurrent, let folder = self.folderURL else { return }
            self.load(folder, select: results)
        }
    }

    // MARK: - Drag & drop (icons)

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool {
        !isRenaming
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        guard indexPath.item < items.count else { return nil }
        let url = items[indexPath.item].url
        return url.isDevice ? DeviceDragItem(url) : url as NSURL
    }

    func collectionView(_ collectionView: NSCollectionView, validateDrop info: NSDraggingInfo,
                        proposedIndexPath indexPathPointer: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation operationPointer: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        let index = (indexPathPointer.pointee as IndexPath).item
        if operationPointer.pointee == .on, let target = dropTarget(index: index, on: true), index < items.count, items[index].isFolder {
            let result = DropRules.operation(info, into: target)
            if !result.isEmpty {
                iconView.dropHighlight = false
                return result
            }
        }
        operationPointer.pointee = .before
        guard let folder = dropTarget(index: -1, on: false) else { iconView.dropHighlight = false; return [] }
        let result = DropRules.operation(info, into: folder)
        iconView.dropHighlight = !result.isEmpty
        return result
    }

    func collectionView(_ collectionView: NSCollectionView, acceptDrop info: NSDraggingInfo, indexPath: IndexPath,
                        dropOperation: NSCollectionView.DropOperation) -> Bool {
        iconView.dropHighlight = false
        guard let target = dropTarget(index: indexPath.item, on: dropOperation == .on) else { return false }
        return accept(info, into: target)
    }

    // MARK: - Menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === headerMenu {
            fillColumnMenu(menu)
            return
        }
        var clicked: FileItem?
        if viewMode == .details {
            // Right-click: like Windows, a click on an unselected item selects just that item.
            let row = tableView.clickedRow
            if row >= 0, row < items.count {
                if !tableView.selectedRowIndexes.contains(row) {
                    tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                }
                clicked = items[row]
            } else {
                tableView.deselectAll(nil)
            }
        } else if let index = iconView.rightClickedIndex, index < items.count {
            clicked = items[index]
        }
        delegate?.fileList(self, buildMenu: menu, clicked: clicked)
    }

    /// Like Windows: the usual columns plus everything that is shown, and "Weitere …" for the full list.
    func fillColumnMenu(_ menu: NSMenu) {
        let chosen = Column.chosen
        let usual: Set<String> = ["modified", "added", "opened", "created", "type", "size", "extension", "tags"]
        for column in Column.all where column.group != nil && (usual.contains(column.id) || chosen.contains(column.id)) {
            let item = NSMenuItem(title: column.title, action: #selector(toggleColumn(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = column.id
            item.state = chosen.contains(column.id) ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("Weitere Spalten …"), action: #selector(MainWindowController.chooseColumns(_:)), keyEquivalent: ""))
    }

    @objc private func toggleColumn(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Column.chosen = Column.chosen.symmetricDifference([id])
    }

    // MARK: - Columns

    private func column(_ id: String) -> NSTableColumn? { tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(id)) }

    /// Versions up to 1.4.1 remembered the shown columns only inside the table. Take them over once and add "Hinzugefügt am".
    private func adoptOldColumns() {
        let defaults = UserDefaults.standard
        guard defaults.stringArray(forKey: "visibleColumns") == nil else { return }
        if defaults.object(forKey: "NSTableView Columns v3 FileListColumns") != nil {
            let shown = tableView.tableColumns.filter { !$0.isHidden }.map(\.identifier.rawValue)
            defaults.set(shown.filter { !["name", "location", "snippet"].contains($0) } + ["added"], forKey: "visibleColumns")
        }
        // Right behind the modification date
        let from = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier("added"))
        let modified = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier("modified"))
        if from >= 0, modified >= 0 { tableView.moveColumn(from, toColumn: from > modified ? modified + 1 : modified) }
    }

    @objc private func columnsChanged() {
        let before = Set(tableView.tableColumns.filter { !$0.isHidden }.map(\.identifier.rawValue))
        updateColumnVisibility()
        loadDetails()
        // Bring a newly added column into view, it may be far to the right.
        if view.window?.isMainWindow == true,
           let new = tableView.tableColumns.firstIndex(where: { !$0.isHidden && !before.contains($0.identifier.rawValue) }) {
            tableView.scrollColumnToVisible(new)
        }
    }

    private func updateColumnVisibility() {
        let chosen = Column.chosen
        for column in tableView.tableColumns {
            let hidden: Bool
            switch column.identifier.rawValue {
            case "name": hidden = false
            case "snippet": hidden = !(searchQuery != nil && searchesContent)
            case "location": hidden = searchQuery == nil && !chosen.contains("location")
            case let id: hidden = !chosen.contains(id)
            }
            if column.isHidden != hidden { column.isHidden = hidden }
        }
    }

    /// Reads the slower details in the background, only if such a column is shown or used for sorting.
    private func loadDetails() {
        detailGeneration += 1
        let generation = detailGeneration
        let needed = Column.all.contains { $0.isDetail && (Column.chosen.contains($0.id) || $0.id == sortKey) }
        guard needed, !items.isEmpty else { return }
        // The rows on screen first
        let visible = tableView.rows(in: tableView.visibleRect)
        let first = max(0, min(visible.location, items.count)), last = min(items.count, first + max(0, visible.length))
        let current = Array(items[first..<last] + items[..<first] + items[last...]).filter { !$0.url.isDevice }   // devices: already known
        detailQueue.async { [weak self] in
            func show(_ batch: [(FileItem, FileDetails)], done: Bool) {
                DispatchQueue.main.async {
                    guard let self, generation == self.detailGeneration else { return }
                    for (item, details) in batch { item.details = details }
                    self.showDetails(resort: done)
                }
            }
            var start = 0
            while start < current.count {
                guard self?.detailGeneration == generation else { return }
                let part = Array(current[start..<min(start + 200, current.count)])
                start += part.count
                var values = [FileDetails?](repeating: nil, count: part.count)
                values.withUnsafeMutableBufferPointer { buffer in
                    let slots = UncheckedSlots(buffer: buffer)
                    DispatchQueue.concurrentPerform(iterations: part.count) { slots.buffer[$0] = FileDetails.read(part[$0].url) }
                }
                show(zip(part, values).compactMap { item, value in value.map { (item, $0) } }, done: start >= current.count)
            }
        }
    }

    private func showDetails(resort: Bool) {
        if resort, Column.with(sortKey)?.isDetail == true, !isBusy {
            let selected = Set(selectedItems.map(\.url)), order = items.map(\.url)
            sortItems()
            if items.map(\.url) != order {
                reloadViews(keepSelection: false)
                setSelection(IndexSet(items.indices.filter { selected.contains(items[$0].url) }))
                return
            }
        }
        let columns = IndexSet(tableView.tableColumns.indices.filter { Column.with(tableView.tableColumns[$0].identifier.rawValue)?.isDetail == true })
        let rows = tableView.rows(in: tableView.visibleRect)
        guard rows.length > 0, !columns.isEmpty else { return }
        tableView.reloadData(forRowIndexes: IndexSet(integersIn: rows.location..<min(rows.location + rows.length, items.count)), columnIndexes: columns)
    }
}
