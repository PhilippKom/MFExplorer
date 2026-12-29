import AppKit

protocol SidebarDelegate: AnyObject {
    func sidebar(_ sidebar: SidebarViewController, openFolder url: URL)
    func sidebar(_ sidebar: SidebarViewController, buildMenu menu: NSMenu, node: TreeNode)
    func sidebarSelectionChanged(_ sidebar: SidebarViewController)
    func sidebar(_ sidebar: SidebarViewController, connectTo url: URL)
    func connectToServer(_ sender: Any?)
}

/// One row in the sidebar tree. Children of folders are loaded lazily on first expand.
final class TreeNode {
    enum Kind { case section, favorite, place, volume, entry, computer, action, device }

    let kind: Kind
    let url: URL?
    var title: String
    var symbolName: String?
    var isFolder: Bool
    var isHiddenFile: Bool
    /// nil = not loaded yet.
    var children: [TreeNode]?
    /// Computer in the network: the address to connect to.
    var server: URL?
    /// Click on an action row (e.g. "Mit Server verbinden …").
    var action: (() -> Void)?
    /// Set for folders on servers: they are read in the background, so a slow server never freezes the window.
    var loadRemote: ((TreeNode) -> Void)?

    private var cachedIcon: NSImage?

    init(section title: String) {
        kind = .section; url = nil; self.title = title
        isFolder = true; isHiddenFile = false; children = []
    }

    init(kind: Kind, url: URL, title: String, symbol: String? = nil, isFolder: Bool = true, hidden: Bool = false) {
        self.kind = kind; self.url = url; self.title = title
        symbolName = symbol; self.isFolder = isFolder; isHiddenFile = hidden
    }

    init(kind: Kind, title: String, symbol: String, server: URL? = nil, action: (() -> Void)? = nil) {
        self.kind = kind; url = nil; self.title = title; symbolName = symbol
        isFolder = false; isHiddenFile = false; children = []
        self.server = server; self.action = action
    }

    var icon: NSImage? {
        if let symbolName { return NSImage(systemSymbolName: symbolName, accessibilityDescription: title) }
        guard let url else { return nil }
        if cachedIcon == nil {
            let image = fileIcon(of: url)
            image.size = NSSize(width: 16, height: 16)
            cachedIcon = image
        }
        return cachedIcon
    }

    /// (Re)reads the folder. Existing child nodes are reused so expanded subfolders stay expanded.
    func loadChildren() {
        guard kind != .section, kind != .computer, kind != .action else { return }
        guard let url, isFolder else { children = []; return }
        if let loadRemote {
            if children == nil { children = [] }
            loadRemote(self)
            return
        }
        apply(Self.read(url))
    }

    /// Reads the folder (safe on a background thread).
    static func read(_ url: URL) -> [FileItem] {
        if url.isDevice {   // folders only: a photo folder can hold thousands of pictures
            return ((try? DirectoryReader.contents(of: url, includeHidden: false)) ?? []).filter(\.isFolder).sorted(by: FileItem.folderFirstNameOrder)
        }
        let settings = Settings.shared
        var items = (try? DirectoryReader.contents(of: url, includeHidden: settings.showHiddenFiles)) ?? []
        if settings.hideFilesInTree { items = items.filter(\.isFolder) }
        items.sort(by: FileItem.folderFirstNameOrder)
        return items
    }

    /// True if the tree already shows exactly these entries.
    func showsSame(_ items: [FileItem]) -> Bool {
        guard let children, children.count == items.count else { return false }
        return zip(children, items).allSatisfy { $0.url == $1.url && $0.title == $1.name && $0.isFolder == $1.isFolder && $0.isHiddenFile == $1.isHidden }
    }

    func apply(_ items: [FileItem]) {
        var existing: [URL: TreeNode] = [:]
        for child in children ?? [] { if let u = child.url { existing[u] = child } }
        children = items.map { item in
            if let node = existing[item.url], node.isFolder == item.isFolder {
                node.title = item.name
                node.isHiddenFile = item.isHidden
                return node
            }
            let node = TreeNode(kind: .entry, url: item.url, title: item.name, isFolder: item.isFolder, hidden: item.isHidden)
            node.loadRemote = loadRemote
            return node
        }
    }

    /// Devices: photos appear after unlocking, so what is open must be read again.
    func loadIfOpen() {
        guard children != nil else { return }
        loadChildren()
        children?.forEach { $0.loadIfOpen() }
    }

    func ensureChildren() -> [TreeNode] {
        if children == nil { loadChildren() }
        return children ?? []
    }

    /// Re-reads this node and every already-loaded descendant.
    func refreshLoaded() {
        guard kind != .section, kind != .computer, children != nil else {
            children?.forEach { $0.refreshLoaded() }
            return
        }
        loadChildren()
        children?.forEach { $0.refreshLoaded() }
    }
}

final class SidebarOutlineView: NSOutlineView {
    var onActivate: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if (event.keyCode == 36 || event.keyCode == 76) && mods.isEmpty {
            onActivate?()
            return
        }
        super.keyDown(with: event)
    }
}

/// Row of a drive that can be ejected: name plus a small ⏏ button on the right, like in Finder.
final class EjectCell: NSTableCellView {
    var volume: URL?

    init(_ id: String) {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(id)
        let image = NSImageView(), text = NSTextField(labelWithString: "")
        let button = NSButton()
        button.image = NSImage(systemSymbolName: "eject.fill", accessibilityDescription: L("Auswerfen"))
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = L("Auswerfen")
        button.target = self
        button.action = #selector(eject(_:))
        image.imageScaling = .scaleProportionallyUpOrDown
        text.lineBreakMode = .byTruncatingTail
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [image, text, button] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        imageView = image
        textField = text
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            image.widthAnchor.constraint(equalToConstant: 16),
            image.heightAnchor.constraint(equalToConstant: 16),
            text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
            text.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -4),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            button.widthAnchor.constraint(equalToConstant: 18),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func eject(_ sender: Any?) {
        if let volume { NetworkConnection.eject(volume) }
    }
}

final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    weak var delegate: SidebarDelegate?
    let outline = SidebarOutlineView()

    private let favorites = TreeNode(section: L("Favoriten"))
    private let places = TreeNode(section: L("Dieser Mac"))
    private let drives = TreeNode(section: L("Laufwerke"))
    private let network = TreeNode(section: L("Netzwerk"))
    /// iPhone, iPad, cameras – only visible while something is connected.
    private let devices = TreeNode(section: L("Geräte"))
    private var roots: [TreeNode] { [favorites, places, drives] + ((devices.children ?? []).isEmpty ? [] : [devices]) + [network] }
    /// Watches every opened folder of the tree for changes made by other programs.
    private lazy var watcher = FolderWatcher { [weak self] paths in self?.foldersChanged(paths) }
    private var hoverNode: TreeNode?
    private var hoverTimer: Timer?

    var selectedNode: TreeNode? {
        outline.selectedRow >= 0 ? outline.item(atRow: outline.selectedRow) as? TreeNode : nil
    }

    override func loadView() {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 600))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("tree"))
        column.resizingMask = .autoresizingMask
        column.width = 240
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.floatsGroupRows = false
        outline.allowsMultipleSelection = false
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(doubleClicked(_:))
        outline.action = #selector(singleClicked(_:))
        outline.onActivate = { [weak self] in
            guard let self else { return }
            self.activate(row: self.outline.selectedRow)
        }
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu

        let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        outline.registerForDraggedTypes([.fileURL] + promiseTypes)
        outline.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        outline.setDraggingSourceOperationMask([.copy, .move, .generic, .link, .delete], forLocal: false)
        outline.draggingDestinationFeedbackStyle = .regular

        scroll.documentView = outline
        view = scroll
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildFavorites()
        buildPlaces()
        buildDrives()
        buildNetwork()
        NetworkBrowser.shared.start()
        DeviceStore.shared.start()
        buildDevices()   // after start: a plugged-in iPhone is already known
        outline.reloadData()
        roots.forEach { outline.expandItem($0) }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(settingsChanged), name: .settingsChanged, object: nil)
        nc.addObserver(self, selector: #selector(favoritesChanged), name: .favoritesChanged, object: nil)
        nc.addObserver(self, selector: #selector(settingsChanged), name: .filesChanged, object: nil)
        nc.addObserver(self, selector: #selector(devicesChanged), name: .devicesChanged, object: nil)
        nc.addObserver(self, selector: #selector(networkChanged), name: .networkChanged, object: nil)
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            ws.addObserver(self, selector: #selector(volumesChanged), name: name, object: nil)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        outline.sizeLastColumnToFit()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    // MARK: - Building the sections

    private func reuse(_ section: TreeNode, _ make: [(URL, () -> TreeNode)]) {
        var existing: [URL: TreeNode] = [:]
        for child in section.children ?? [] { if let u = child.url { existing[u] = child } }
        section.children = make.map { url, build in existing[url] ?? build() }
    }

    private func buildFavorites() {
        let fm = FileManager.default
        reuse(favorites, Settings.shared.favorites.map { url in
            (url, { TreeNode(kind: .favorite, url: url, title: displayName(of: url)) })
        })
    }

    private func buildPlaces() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var list: [(URL, String)] = [
            (home, "house"),
            (home.appendingPathComponent("Desktop"), "menubar.dock.rectangle"),
            (home.appendingPathComponent("Documents"), "doc"),
            (home.appendingPathComponent("Downloads"), "arrow.down.circle"),
            (URL(fileURLWithPath: "/Applications"), "square.grid.3x3"),
        ]
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if DirectoryReader.isDirectory(iCloud) { list.append((iCloud, "icloud")) }
        list.append((TrashBin.home, "trash"))
        reuse(places, list.map { url, symbol in
            let title = url == iCloud ? "iCloud Drive" : url == TrashBin.home ? L("Papierkorb") : displayName(of: url)
            return (url, { TreeNode(kind: .place, url: url, title: title, symbol: symbol) })
        })
    }

    private func buildDrives() {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeIsInternalKey, .volumeIsLocalKey, .volumeIsEjectableKey, .volumeIsRemovableKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        reuse(drives, urls.map { url in
            (url, {
                let v = try? url.resourceValues(forKeys: Set(keys))
                let symbol: String
                if v?.volumeIsLocal == false {
                    symbol = "network"
                } else if v?.volumeIsInternal == true && v?.volumeIsEjectable != true && v?.volumeIsRemovable != true {
                    symbol = "internaldrive"
                } else {
                    symbol = "externaldrive"
                }
                let node = TreeNode(kind: .volume, url: url, title: v?.volumeLocalizedName ?? url.lastPathComponent, symbol: symbol)
                if v?.volumeIsLocal == false { node.loadRemote = { [weak self] in self?.readInBackground($0) } }
                return node
            })
        })
    }

    private func readInBackground(_ node: TreeNode) {
        guard let url = node.url else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let items = TreeNode.read(url)
            DispatchQueue.main.async { self?.show([url: items]) }
        }
    }

    /// Computers in the network, each with its connected drives below, and "Mit Server verbinden …".
    private func buildNetwork() {
        let browser = NetworkBrowser.shared
        let old = (network.children ?? []).filter { $0.kind == .computer }
        let volumes = (drives.children ?? []).compactMap { node -> (TreeNode, String)? in
            guard node.loadRemote != nil, let url = node.url, let host = NetworkConnection.host(of: url) else { return nil }
            return (node, host)
        }
        var rows: [TreeNode] = browser.computers.map { computer in
            let node = old.first { $0.server == computer.url }
                ?? TreeNode(kind: .computer, title: computer.name, symbol: "desktopcomputer", server: computer.url)
            let isConnecting = computer.url.map(NetworkConnection.connecting.contains) ?? false
            node.title = isConnecting ? L("{Name} – wird verbunden …", computer.name) : computer.name
            let known = node.children ?? []
            node.children = volumes.filter { NetworkConnection.volume($0.1, belongsTo: computer) }.map { volume, _ in
                if let existing = known.first(where: { $0.url == volume.url }) { return existing }
                let copy = TreeNode(kind: .volume, url: volume.url!, title: volume.title, symbol: volume.symbolName)
                copy.loadRemote = volume.loadRemote
                return copy
            }
            return node
        }
        if browser.isBlocked {
            rows.append(TreeNode(kind: .action, title: L("Netzwerkzugriff erlauben …"), symbol: "lock", action: NetworkBrowser.openPrivacySettings))
        }
        rows.append(TreeNode(kind: .action, title: L("Mit Server verbinden …"), symbol: "plus.circle") { [weak self] in
            self?.delegate?.connectToServer(nil)
        })
        network.children = rows
    }

    private func buildDevices() {
        let old = devices.children ?? []
        devices.children = DeviceStore.shared.devices.map { info in
            let node = old.first { $0.url == info.url } ?? TreeNode(kind: .device, url: info.url, title: info.name, symbol: info.symbol)
            node.title = info.battery.map { "\(info.name)  \($0) %" } ?? info.name
            return node
        } + DeviceStore.shared.expected.map { model in
            TreeNode(kind: .action, title: L("{Name} – wird verbunden …", model), symbol: model == "iPad" ? "ipad" : model == "iPod" ? "ipodtouch" : "iphone")
        }
    }

    @objc private func devicesChanged() {
        let selected = selectedNode
        let hadSection = roots.contains { $0 === devices }
        buildDevices()
        let hasSection = roots.contains { $0 === devices }
        if hadSection != hasSection {
            outline.reloadItem(nil, reloadChildren: true)
            if hasSection { outline.expandItem(devices) }
        } else if hasSection {
            for node in devices.children ?? [] { node.loadIfOpen() }
            outline.reloadItem(devices, reloadChildren: true)
        }
        restoreSelection(selected)
    }

    @objc private func networkChanged() {
        let selected = selectedNode
        buildNetwork()
        outline.reloadItem(network, reloadChildren: true)
        restoreSelection(selected)
    }

    private func restoreSelection(_ selected: TreeNode?) {
        guard let selected, selectedNode !== selected else { return }
        let row = outline.row(forItem: selected)
        if row >= 0 { outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) } else { outline.deselectAll(nil) }
    }

    // MARK: - Updates (never collapse anything)

    @objc private func settingsChanged() { refreshLoaded() }

    @objc private func favoritesChanged() {
        buildFavorites()
        outline.reloadItem(favorites, reloadChildren: true)
    }

    @objc private func volumesChanged() {
        let selected = selectedNode
        buildDrives()
        buildNetwork()
        outline.reloadItem(drives, reloadChildren: true)
        outline.reloadItem(network, reloadChildren: true)
        restoreSelection(selected)
        updateWatcher()
    }

    /// Re-reads everything that is already loaded, keeping expansion and scroll position.
    func refreshLoaded() {
        buildFavorites()
        buildDrives()
        roots.forEach { $0.refreshLoaded() }
        let visible = outline.visibleRect
        outline.reloadItem(nil, reloadChildren: true)
        outline.scrollToVisible(visible)
        updateWatcher()
    }

    private var openFolders: [TreeNode] {
        (0..<outline.numberOfRows).compactMap { outline.item(atRow: $0) as? TreeNode }
            .filter { $0.kind != .section && $0.url != nil && outline.isItemExpanded($0) }
    }

    private func updateWatcher() { watcher.watch(openFolders.compactMap(\.url).flatMap(DirectoryReader.sources)) }

    func outlineViewItemDidExpand(_ notification: Notification) { updateWatcher() }
    func outlineViewItemDidCollapse(_ notification: Notification) { updateWatcher() }

    /// Another program changed something: re-read only these folders, keep selection and scroll position.
    private func foldersChanged(_ paths: Set<String>) {
        let urls = Set(openFolders.compactMap(\.url).filter { DirectoryReader.sources(of: $0).contains { paths.contains($0.path) } })
        guard !urls.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let contents = Dictionary(uniqueKeysWithValues: urls.map { ($0, TreeNode.read($0)) })
            DispatchQueue.main.async { self?.show(contents) }
        }
    }

    private func show(_ contents: [URL: [FileItem]]) {
        if NSEvent.pressedMouseButtons != 0 {   // don't move rows away under a click or drag
            let paths = Set(contents.keys.map(\.path))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.foldersChanged(paths) }
            return
        }
        let selected = selectedNode
        let origin = outline.visibleRect.origin
        var changed = false
        for node in openFolders {
            guard let url = node.url, let items = contents[url], !node.showsSame(items) else { continue }
            node.apply(items)
            outline.reloadItem(node, reloadChildren: true)
            changed = true
        }
        guard changed else { return }
        restoreSelection(selected)
        outline.scroll(origin)
        updateWatcher()
    }

    #if DEBUG
    /// Test helper: what the tree shows inside `folder` right now (without reading the disk).
    func debugNames(in folder: URL) -> [String] {
        for row in 0..<outline.numberOfRows {
            guard let node = outline.item(atRow: row) as? TreeNode, node.url?.path == folder.path, outline.isItemExpanded(node) else { continue }
            return (node.children ?? []).compactMap { $0.url?.lastPathComponent }
        }
        return []
    }
    #endif

    // MARK: - Data source

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? TreeNode else { return roots.count }
        return node.ensureChildren().count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? TreeNode else { return roots[index] }
        return node.ensureChildren()[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? TreeNode else { return false }
        return node.kind == .section || node.isFolder || (node.kind == .computer && !(node.children ?? []).isEmpty)
    }

    // MARK: - Delegate

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        (item as? TreeNode)?.kind == .section
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        guard let kind = (item as? TreeNode)?.kind else { return false }
        return kind != .section && kind != .action
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? TreeNode else { return nil }
        if node.kind == .section {
            let cell = outlineView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("Header"), owner: self) as? NSTableCellView
                ?? Cells.textCell("Header")
            cell.textField?.stringValue = node.title
            // Set explicitly: macOS styles headers only on the first load, not when a section is reloaded.
            cell.textField?.font = .systemFont(ofSize: 11, weight: .semibold)
            cell.textField?.textColor = .secondaryLabelColor
            return cell
        }
        let canEject = node.kind == .volume && node.url.map(NetworkConnection.canEject) == true
        let id = canEject ? "EjectNode" : "Node"
        let cell = outlineView.makeView(withIdentifier: NSUserInterfaceItemIdentifier(id), owner: self) as? NSTableCellView
            ?? (canEject ? EjectCell(id) : Cells.iconCell(id))
        (cell as? EjectCell)?.volume = node.url
        cell.textField?.textColor = node.kind == .action ? .secondaryLabelColor : .labelColor
        cell.textField?.stringValue = node.title
        cell.imageView?.image = node.icon
        cell.alphaValue = node.isHiddenFile ? 0.5 : 1
        cell.toolTip = node.url?.isDevice == true ? node.title : node.url?.path
        return cell
    }

    /// Refresh a folder's contents each time it is opened, so the tree is never stale.
    func outlineViewItemWillExpand(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] as? TreeNode,
              node.kind != .section, node.children != nil else { return }
        node.refreshLoaded()
    }

    // MARK: - Opening

    @objc private func doubleClicked(_ sender: Any?) {
        activate(row: outline.clickedRow)
    }

    @objc private func singleClicked(_ sender: Any?) {
        guard outline.clickedRow >= 0, let node = outline.item(atRow: outline.clickedRow) as? TreeNode else { return }
        node.action?()
    }

    private func activate(row: Int) {
        guard row >= 0, let node = outline.item(atRow: row) as? TreeNode else { return }
        if node.kind == .computer, let server = node.server { delegate?.sidebar(self, connectTo: server); return }
        guard let url = node.url else { return }
        if node.isFolder {
            delegate?.sidebar(self, openFolder: url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Show in tree

    private static func resolved(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private static func contains(_ ancestor: String, _ path: String) -> Bool {
        if ancestor == path { return true }
        let prefix = ancestor.hasSuffix("/") ? ancestor : ancestor + "/"
        return path.hasPrefix(prefix)
    }

    /// Expands the tree down to `url` and selects it. Does not touch the main view.
    func reveal(_ url: URL) {
        if url.isDevice { revealOnDevice(url); return }
        let target = Self.resolved(url)
        let candidates = (places.children ?? []) + (drives.children ?? [])
        let best = candidates
            .compactMap { node -> (TreeNode, Int)? in
                guard let u = node.url else { return nil }
                let path = Self.resolved(u)
                return Self.contains(path, target) ? (node, path.count) : nil
            }
            .max { $0.1 < $1.1 }?.0
        guard var node = best else { NSSound.beep(); return }

        outline.expandItem(node.kind == .volume ? drives : places)
        while let u = node.url, Self.resolved(u) != target {
            outline.expandItem(node)
            if node.loadRemote != nil, node.children?.isEmpty != false {   // on a server: read it now, we need it
                node.apply(TreeNode.read(u))
                outline.reloadItem(node, reloadChildren: true)
            }
            guard let next = node.ensureChildren().first(where: { child in
                guard let cu = child.url else { return false }
                return Self.contains(Self.resolved(cu), target)
            }) else { break }
            node = next
        }
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        // Center the row so it is easy to spot.
        let rect = outline.rect(ofRow: row)
        let clip = outline.visibleRect
        if !clip.contains(rect) {
            outline.scroll(NSPoint(x: 0, y: max(0, rect.midY - clip.height / 2)))
        }
    }

    private func revealOnDevice(_ url: URL) {
        guard var node = devices.children?.first(where: { $0.url?.host == url.host }) else { NSSound.beep(); return }
        outline.expandItem(devices)
        while node.url?.path != url.path {
            outline.expandItem(node)
            guard let next = node.ensureChildren().first(where: { $0.url.map { url.path == $0.path || url.path.hasPrefix($0.path + "/") } ?? false }) else { break }
            node = next
        }
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outline.scrollRowToVisible(row)
    }

    // MARK: - Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = outline.clickedRow
        guard row >= 0, let node = outline.item(atRow: row) as? TreeNode, node.kind != .section, node.kind != .action else { return }
        delegate?.sidebar(self, buildMenu: menu, node: node)

        guard node.isFolder, let url = node.url, !TrashBin.contains(url), !url.isDevice else { return }
        menu.addItem(.separator())
        let isFavorite = Settings.shared.favorites.contains(url)
        let pin = NSMenuItem(title: isFavorite ? L("Von Favoriten lösen") : L("An Favoriten anheften"),
                             action: #selector(toggleFavorite(_:)), keyEquivalent: "")
        pin.target = self
        pin.representedObject = url
        menu.addItem(pin)
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        delegate?.sidebarSelectionChanged(self)
    }

    // MARK: - Drag & drop

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        // Only real entries can be dragged – never the shortcuts like "Dokumente" or whole drives.
        guard let node = item as? TreeNode, node.kind == .entry, let url = node.url else { return nil }
        return url.isDevice ? DeviceDragItem(url) : url as NSURL
    }

    /// Hovering over a closed folder during a drag opens it after a short moment.
    private func scheduleHoverExpand(_ node: TreeNode?) {
        guard node !== hoverNode else { return }
        hoverNode = node
        hoverTimer?.invalidate()
        hoverTimer = nil
        guard let node, !outline.isItemExpanded(node) else { return }
        let timer = Timer(timeInterval: 0.7, repeats: false) { [weak self] _ in
            guard let self, self.hoverNode === node else { return }
            self.outline.expandItem(node)
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    func outlineView(_ outlineView: NSOutlineView, updateDraggingItemsForDrag info: NSDraggingInfo) {
        DropRules.showAsRows(info, in: outlineView, width: min(260, outlineView.bounds.width), rowHeight: 24)
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
                     proposedChildIndex index: Int) -> NSDragOperation {
        guard let node = item as? TreeNode else { scheduleHoverExpand(nil); return [] }
        scheduleHoverExpand(node.kind == .section ? nil : node)

        if node === favorites {
            // Drop folders onto "Favoriten" to pin them.
            let urls = DropRules.urls(info)
            let current = Settings.shared.favorites
            let ok = !urls.isEmpty && urls.allSatisfy { DirectoryReader.isDirectory($0) && FileOps.shared.isPlainFolder($0) && !current.contains($0) }
            return ok ? .link : []
        }
        guard node.kind != .section, node.isFolder, let url = node.url else { return [] }
        if index != NSOutlineViewDropOnItemIndex {
            outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
        }
        return DropRules.operation(info, into: url)
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        scheduleHoverExpand(nil)
        guard let node = item as? TreeNode else { return false }
        if node === favorites {
            var list = Settings.shared.favorites
            let urls = DropRules.urls(info).filter { !list.contains($0) }
            let position = index >= 0 ? min(index, list.count) : list.count
            list.insert(contentsOf: urls, at: position)
            Settings.shared.favorites = list
            return true
        }
        guard let url = node.url else { return false }
        return DropRules.accept(info, into: url)
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        scheduleHoverExpand(nil)
    }

    @objc private func toggleFavorite(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        var list = Settings.shared.favorites
        if let i = list.firstIndex(of: url) { list.remove(at: i) } else { list.append(url) }
        Settings.shared.favorites = list
    }
}
