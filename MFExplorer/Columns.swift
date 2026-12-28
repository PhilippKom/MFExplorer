import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let columnsChanged = Notification.Name("MFExplorer.columnsChanged")
}

/// All columns of the details view. Which ones are shown is one setting for all windows and tabs;
/// order and widths are remembered by the table itself (drag the headers).
struct Column {
    enum Group: CaseIterable {
        case dates, file, documents, media

        var title: String {
            switch self {
            case .dates: return L("Datum")
            case .file: return L("Datei")
            case .documents: return L("Dokumente und Apps")
            case .media: return L("Fotos, Musik und Videos")
            }
        }
    }

    let id: String
    let title: String
    let width: CGFloat
    /// nil = not offered in the column chooser (Name is always there, Fundstelle only while searching).
    var group: Group?
    var rightAligned = false
    /// Read separately in the background, only while the column is shown (macOS search index).
    var isDetail = false

    static let all: [Column] = [
        Column(id: "name", title: L("Name"), width: 300),
        Column(id: "modified", title: L("Änderungsdatum"), width: 150, group: .dates),
        Column(id: "added", title: L("Hinzugefügt am"), width: 150, group: .dates),
        Column(id: "opened", title: L("Zuletzt geöffnet"), width: 150, group: .dates, isDetail: true),
        Column(id: "created", title: L("Erstellungsdatum"), width: 150, group: .dates),
        Column(id: "accessed", title: L("Zugriffsdatum"), width: 150, group: .dates),
        Column(id: "type", title: L("Typ"), width: 170, group: .file),
        Column(id: "size", title: L("Größe"), width: 90, group: .file, rightAligned: true),
        Column(id: "extension", title: L("Dateiendung"), width: 95, group: .file),
        Column(id: "tags", title: L("Tags"), width: 120, group: .file),
        Column(id: "comment", title: L("Kommentar"), width: 180, group: .file, isDetail: true),
        Column(id: "source", title: L("Heruntergeladen von"), width: 200, group: .file, isDetail: true),
        Column(id: "attributes", title: L("Attribute"), width: 150, group: .file, isDetail: true),
        Column(id: "owner", title: L("Besitzer"), width: 110, group: .file, isDetail: true),
        Column(id: "location", title: L("Ordner"), width: 260, group: .file),
        Column(id: "title", title: L("Titel"), width: 180, group: .documents, isDetail: true),
        Column(id: "authors", title: L("Autor / Interpret"), width: 160, group: .documents, isDetail: true),
        Column(id: "pages", title: L("Seiten"), width: 70, group: .documents, rightAligned: true, isDetail: true),
        Column(id: "version", title: L("Version"), width: 90, group: .documents, isDetail: true),
        Column(id: "taken", title: L("Aufnahmedatum"), width: 150, group: .media, isDetail: true),
        Column(id: "dimensions", title: L("Abmessungen"), width: 120, group: .media, isDetail: true),
        Column(id: "camera", title: L("Kamera"), width: 140, group: .media, isDetail: true),
        Column(id: "duration", title: L("Länge"), width: 80, group: .media, rightAligned: true, isDetail: true),
        Column(id: "album", title: L("Album"), width: 150, group: .media, isDetail: true),
        Column(id: "snippet", title: L("Fundstelle"), width: 380),
    ]

    static let standard: [String] = ["modified", "added", "type", "size"]
    static func with(_ id: String) -> Column? { all.first { $0.id == id } }

    /// Columns the user has chosen (without "name").
    static var chosen: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "visibleColumns") ?? standard) }
        set {
            UserDefaults.standard.set(all.map(\.id).filter(newValue.contains), forKey: "visibleColumns")
            NotificationCenter.default.post(name: .columnsChanged, object: nil)
        }
    }
}

/// The slower details of a file, e.g. from the macOS search index.
struct FileDetails {
    var opened: Date?
    var taken: Date?
    var comment = ""
    var source = ""
    var attributes = ""
    var owner = ""
    var title = ""
    var authors = ""
    var pages: Int?
    var version = ""
    var width: Int?
    var height: Int?
    var camera = ""
    var duration: Double?
    var album = ""

    /// Safe on a background thread. Never changes anything.
    static func read(_ url: URL) -> FileDetails {
        var d = FileDetails()
        let keys: Set<URLResourceKey> = [.contentTypeKey, .isHiddenKey, .isWritableKey, .isUserImmutableKey, .volumeIsLocalKey]
        let v = try? url.resourceValues(forKeys: keys)
        var flags: [String] = []
        if v?.isHidden == true { flags.append(L("Versteckt")) }
        if v?.isWritable == false || v?.isUserImmutable == true { flags.append(L("Schreibgeschützt")) }
        d.attributes = flags.joined(separator: ", ")
        d.owner = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.ownerAccountName] as? String ?? ""
        guard v?.volumeIsLocal != false else { return d }   // servers: no index, and reading files there would be slow

        let type = v?.contentType
        let isMedia = type.map { $0.conforms(to: .image) || $0.conforms(to: .audiovisualContent) } ?? false
        if let item = MDItemCreateWithURL(nil, url as CFURL) {
            let all = MDItemCopyAttributes(item, indexNames as CFArray) as? [String: Any] ?? [:]   // one request instead of many
            func value<T>(_ name: String) -> T? { all[name] as? T }
            d.opened = value("kMDItemLastUsedDate")
            d.comment = value("kMDItemFinderComment") ?? ""
            if let from: [String] = value("kMDItemWhereFroms"), let first = from.first(where: { !$0.isEmpty }) {
                d.source = URL(string: first)?.host ?? first
            }
            d.title = value("kMDItemTitle") ?? ""
            let authors: [String]? = value("kMDItemAuthors")
            d.authors = (authors ?? []).joined(separator: ", ")
            d.pages = value("kMDItemNumberOfPages")
            if type?.conforms(to: .application) == true { d.version = value("kMDItemVersion") ?? "" }
            d.width = value("kMDItemPixelWidth")
            d.height = value("kMDItemPixelHeight")
            d.camera = value("kMDItemAcquisitionModel") ?? ""
            d.duration = value("kMDItemDurationSeconds")
            d.album = value("kMDItemAlbum") ?? ""
            if isMedia, !d.camera.isEmpty { d.taken = value("kMDItemContentCreationDate") }
        }
        // Pictures that are not (yet) in the index: read the header of the file.
        if type?.conforms(to: .image) == true, d.width == nil || d.taken == nil,
           let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            d.width = d.width ?? p[kCGImagePropertyPixelWidth] as? Int
            d.height = d.height ?? p[kCGImagePropertyPixelHeight] as? Int
            if let text = (p[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String {
                d.taken = exifDate.date(from: text)
            }
        }
        return d
    }

    private static let indexNames = ["kMDItemLastUsedDate", "kMDItemFinderComment", "kMDItemWhereFroms", "kMDItemTitle", "kMDItemAuthors",
                                     "kMDItemNumberOfPages", "kMDItemVersion", "kMDItemPixelWidth", "kMDItemPixelHeight", "kMDItemAcquisitionModel",
                                     "kMDItemDurationSeconds", "kMDItemAlbum", "kMDItemContentCreationDate"]

    private static let exifDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }()

    func text(_ id: String) -> String {
        switch id {
        case "opened": return Format.date(opened)
        case "taken": return Format.date(taken)
        case "comment": return comment
        case "source": return source
        case "attributes": return attributes
        case "owner": return owner
        case "title": return title
        case "authors": return authors
        case "pages": return pages.map(String.init) ?? ""
        case "version": return version
        case "dimensions": return width.flatMap { w in height.map { "\(w) × \($0)" } } ?? ""
        case "camera": return camera
        case "duration": return duration.map(Self.clock) ?? ""
        case "album": return album
        default: return ""
        }
    }

    /// 65 s → "1:05", 3725 s → "1:02:05"
    static func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func compare(_ a: FileDetails?, _ b: FileDetails?, key: String) -> ComparisonResult {
        func order<T: Comparable>(_ x: T, _ y: T) -> ComparisonResult { x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending) }
        switch key {
        case "opened": return order(a?.opened ?? .distantPast, b?.opened ?? .distantPast)
        case "taken": return order(a?.taken ?? .distantPast, b?.taken ?? .distantPast)
        case "pages": return order(a?.pages ?? -1, b?.pages ?? -1)
        case "duration": return order(a?.duration ?? -1, b?.duration ?? -1)
        case "dimensions": return order((a?.width ?? -1) * (a?.height ?? 1), (b?.width ?? -1) * (b?.height ?? 1))
        default: return (a?.text(key) ?? "").localizedStandardCompare(b?.text(key) ?? "")
        }
    }
}

// MARK: - "Spalten auswählen"

private struct ColumnChooserView: View {
    @State private var chosen = Column.chosen
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                ForEach(Column.Group.allCases, id: \.self) { group in
                    Section(group.title) {
                        ForEach(Column.all.filter { $0.group == group }, id: \.id) { column in
                            Toggle(column.title, isOn: Binding(
                                get: { chosen.contains(column.id) },
                                set: { on in
                                    if on { chosen.insert(column.id) } else { chosen.remove(column.id) }
                                    Column.chosen = chosen
                                }))
                        }
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Reihenfolge und Breite änderst du direkt in der Liste: Spaltentitel ziehen. Ein Klick auf den Titel sortiert."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(L("Standard wiederherstellen")) { Column.chosen = Set(Column.standard) }
                    Spacer()
                    Button(L("Fertig"), action: close).keyboardShortcut(.defaultAction)
                }
            }
            .padding(16)
        }
        .frame(width: 420, height: 600)
        .onReceive(NotificationCenter.default.publisher(for: .columnsChanged)) { _ in chosen = Column.chosen }
    }
}

final class ColumnChooserWindowController: NSWindowController {
    private static var shared: ColumnChooserWindowController?

    /// Opens next to the window it belongs to; changes are visible in the list right away.
    static func show(over parent: NSWindow?) {
        let controller = shared ?? ColumnChooserWindowController()
        shared = controller
        guard let window = controller.window else { return }
        if !window.isVisible, let parent {
            window.setFrameOrigin(NSPoint(x: parent.frame.midX - window.frame.width / 2, y: parent.frame.midY - window.frame.height / 2))
        }
        window.makeKeyAndOrderFront(nil)
    }

    private init() {
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = L("Spalten auswählen")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.contentViewController = NSHostingController(rootView: ColumnChooserView(close: { [weak window] in window?.close() }))
        window.setContentSize(NSSize(width: 420, height: 600))
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    #if DEBUG
    static var debugView: NSView? { shared?.window?.contentView?.superview }
    #endif
}
