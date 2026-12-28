import AppKit
import NetFS
import Network

extension Notification.Name {
    /// Computers appeared or disappeared, or a connection started / ended.
    static let networkChanged = Notification.Name("MFExplorer.networkChanged")
    /// object = URL of the drive. Windows showing it step out first, so it can be ejected.
    static let willEject = Notification.Name("MFExplorer.willEject")
}

/// Finds computers and network drives (NAS) that offer files in the local network – the same way Finder does (Bonjour).
final class NetworkBrowser {
    static let shared = NetworkBrowser()

    struct Computer: Hashable {
        let name: String
        let domain: String

        /// smb://Name._smb._tcp.local – macOS finds the right address itself, also when it changes.
        var url: URL? {
            var parts = URLComponents()
            parts.scheme = "smb"
            parts.host = "\(name)._smb._tcp.\(domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")))"
            return parts.url
        }
    }

    private(set) var computers: [Computer] = []
    /// macOS (or the user) does not allow the app to look into the local network.
    private(set) var isBlocked = false
    private var browser: NWBrowser?
    #if DEBUG
    var debugRaw: [String] = []
    var debugState = ""
    #endif

    func start() {
        guard browser == nil else { return }
        let new = NWBrowser(for: .bonjour(type: "_smb._tcp", domain: nil), using: NWParameters())
        new.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            #if DEBUG
            self.debugState = "\(state)"
            #endif
            switch state {
            case .waiting(let error):
                if case .dns(let code) = error, code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) { self.setBlocked(true) }
            case .ready:
                self.setBlocked(false)
            case .failed:
                new.cancel()
                self.browser = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.start() }
            default: break
            }
        }
        new.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            var found = Set<Computer>()
            #if DEBUG
            self.debugRaw = results.map { "\($0.endpoint) \($0.interfaces.map { "\($0.name):\($0.type)" })" }
            #endif
            for result in results {
                // Services on the loopback interface are this Mac itself.
                #if DEBUG
                let isTestDevice = "\(result.endpoint)".hasPrefix("MFTest")
                    || "\(result.endpoint)".hasPrefix(UserDefaults.standard.string(forKey: "debugDevice") ?? "MFTest")
                #else
                let isTestDevice = false
                #endif
                if !isTestDevice, result.interfaces.contains(where: { $0.type == .loopback }) { continue }
                if case .service(let name, _, let domain, _) = result.endpoint { found.insert(Computer(name: name, domain: domain)) }
            }
            let sorted = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            guard sorted != self.computers else { return }
            self.computers = sorted
            NotificationCenter.default.post(name: .networkChanged, object: nil)
        }
        new.start(queue: .main)
        browser = new
    }

    private func setBlocked(_ blocked: Bool) {
        guard blocked != isBlocked else { return }
        isBlocked = blocked
        NotificationCenter.default.post(name: .networkChanged, object: nil)
    }

    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") { NSWorkspace.shared.open(url) }
    }
}

/// Typed server addresses: smb://nas.local/Fotos, \\nas\Fotos (Windows style) or just "nas".
enum ServerAddress {
    static let schemes: Set<String> = ["smb", "cifs", "afp", "nfs", "http", "https", "ftp"]

    /// `strict`: only what clearly is a server address (used by the address bar, where folders are typed too).
    static func parse(_ raw: String, strict: Bool = false) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("\\\\") {
            text = "smb://" + text.dropFirst(2).replacingOccurrences(of: "\\", with: "/")
        } else if !text.contains("://") {
            if strict || text.isEmpty || text.hasPrefix("/") { return nil }
            text = "smb://" + text
        }
        let url = URL(string: text) ?? text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
        guard let url, let scheme = url.scheme?.lowercased(), schemes.contains(scheme), let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// Never store a password.
    static func withoutPassword(_ url: URL) -> String {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.password = nil
        return parts?.string ?? ""
    }

    static var recent: [String] {
        get { UserDefaults.standard.stringArray(forKey: "recentServers") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(10)), forKey: "recentServers") }
    }

    static func remember(_ url: URL) {
        let text = withoutPassword(url)
        guard !text.isEmpty else { return }
        recent = [text] + recent.filter { $0 != text }
    }

    /// "Mit Server verbinden" dialog. nil = cancelled.
    static func ask() -> URL? {
        var text = recent.first ?? "smb://"
        while true {
            let alert = NSAlert()
            alert.messageText = L("Mit Server verbinden")
            alert.informativeText = L("Adresse des Servers, z. B. {Beispiel}. Nach Name und Passwort fragt danach macOS.", "smb://nas.local")
            alert.icon = NSImage(systemSymbolName: "network", accessibilityDescription: nil)
            let field = NSComboBox(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
            field.addItems(withObjectValues: recent)
            field.completes = true
            field.stringValue = text
            alert.accessoryView = field
            alert.addButton(withTitle: L("Verbinden"))
            alert.addButton(withTitle: L("Abbrechen")).keyEquivalent = "\u{1b}"
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            text = field.stringValue
            if let url = parse(text) { return url }
            FileOps.showErrors(L("Diese Adresse ist ungültig"), [L("So sieht eine Adresse aus: {Beispiel}", "smb://nas.local/Fotos")])
        }
    }
}

/// Connecting to servers and ejecting drives. macOS itself asks for name and password and for the shared folder.
enum NetworkConnection {
    private(set) static var connecting: Set<URL> = []

    static func connect(to url: URL, remember: Bool, completion: @escaping (URL?) -> Void) {
        guard connecting.insert(url).inserted else { return }
        NotificationCenter.default.post(name: .networkChanged, object: nil)
        // Keys from NetFS.h (C macros are not visible in Swift). Soft mount: a server that disappears gives an error instead of hanging.
        let open = NSMutableDictionary(dictionary: ["UIOption": "AllowUI"])
        #if DEBUG
        if url.host == "127.0.0.1" {   // the simulated test server runs on this Mac: no dialogs
            open["UIOption"] = "NoUI"
            open["Guest"] = true
        }
        #endif
        let mount = NSMutableDictionary(dictionary: ["SoftMount": true])
        let finish: (Int32, [String]) -> Void = { status, paths in
            connecting.remove(url)
            NotificationCenter.default.post(name: .networkChanged, object: nil)
            if let first = paths.first, status == 0 || status == EEXIST {
                if remember { ServerAddress.remember(url) }
                completion(URL(fileURLWithPath: first))
                return
            }
            if status != ECANCELED && status != -128 && status != 0 {   // not: cancelled by the user
                FileOps.showErrors(L("Verbindung nicht möglich"), [message(status, host: url.host ?? "")])
            }
            completion(nil)
        }
        var request: AsyncRequestID?   // required: without it macOS refuses to start
        let started = NetFSMountURLAsync(url as CFURL, nil, nil, nil, open, mount, &request, .main) { status, _, points in
            finish(status, (points as? [String]) ?? [])
        }
        if started != 0 { finish(started, []) }
    }

    private static func message(_ status: Int32, host: String) -> String {
        let name = host.replacingOccurrences(of: "._smb._tcp.local", with: "")
        switch status {
        case ENOENT, EHOSTUNREACH, EHOSTDOWN, ENXIO, ETIMEDOUT, ECONNREFUSED, ENETUNREACH, -6600:
            return L("„{Name}“ ist nicht erreichbar. Ist das Gerät eingeschaltet und im selben Netzwerk?", name)
        case EAUTH, EACCES, EPERM: return L("Name oder Passwort stimmen nicht, oder du hast dort keinen Zugriff.")
        case -5998: return L("„{Name}“ gibt keine Ordner frei.", name)
        case -5997, -5996: return L("„{Name}“ benutzt eine zu alte Technik, die macOS nicht mehr unterstützt.", name)
        default: return status > 0 ? String(cString: strerror(status)) : L("Fehler {Nummer}", "\(status)")
        }
    }

    // MARK: Drives

    /// Server a mounted drive belongs to, e.g. "nas._smb._tcp.local". nil = not a network drive.
    static func host(of volume: URL) -> String? {
        (try? volume.resourceValues(forKeys: [.volumeURLForRemountingKey]))?.volumeURLForRemounting?.host?.removingPercentEncoding?.lowercased()
    }

    static func volume(_ host: String, belongsTo computer: NetworkBrowser.Computer) -> Bool {
        let name = computer.name.lowercased()
        let hostname = name.replacingOccurrences(of: " ", with: "-")
        return host == "\(name)._smb._tcp.local" || host == name || host == hostname || host == hostname + ".local"
    }

    static func canEject(_ volume: URL) -> Bool {
        guard volume.path != "/" else { return false }
        let v = try? volume.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey])
        return v?.volumeIsLocal == false || v?.volumeIsEjectable == true || v?.volumeIsRemovable == true || v?.volumeIsInternal == false
    }

    static func eject(_ volume: URL, completion: ((Bool) -> Void)? = nil) {
        NotificationCenter.default.post(name: .willEject, object: volume)
        let name = FileManager.default.displayName(atPath: volume.path)
        let isLocal = (try? volume.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal ?? true
        let finish: (Error?) -> Void = { error in
            DispatchQueue.main.async {
                if let error {
                    FileOps.showErrors(L("„{Name}“ konnte nicht ausgeworfen werden", name),
                                       [L("Vielleicht benutzt noch ein Programm eine Datei darauf."), error.localizedDescription])
                }
                completion?(error == nil)
            }
        }
        // A moment for the windows to let go of the drive.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.4) {
            if isLocal {
                do { try NSWorkspace.shared.unmountAndEjectDevice(at: volume); finish(nil) } catch { finish(error) }
            } else {
                FileManager.default.unmountVolume(at: volume, options: [.withoutUI], completionHandler: finish)
            }
        }
    }
}
