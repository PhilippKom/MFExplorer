import AppKit
import SwiftUI

struct SettingsView: View {
    private let s = Settings.shared
    @State private var refresh = 0   // forces redraw after a change

    private func binding(_ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) -> Binding<Bool> {
        Binding(get: { _ = refresh; return get() }, set: { set($0); refresh += 1 })
    }

    private var startMode: Binding<String> {
        Binding(get: { _ = refresh; return s.startFolderMode }, set: { s.startFolderMode = $0; refresh += 1 })
    }

    private var viewMode: Binding<String> {
        Binding(get: { _ = refresh; return s.defaultViewMode }, set: { s.defaultViewMode = $0; refresh += 1 })
    }

    var body: some View {
        Form {
            Section(L("Start")) {
                Picker(L("Neue Fenster öffnen"), selection: startMode) {
                    Text(L("Benutzerordner")).tag("home")
                    Text(L("Zuletzt geöffneten Ordner")).tag("last")
                    Text(L("Bestimmten Ordner")).tag("custom")
                }
                if s.startFolderMode == "custom" {
                    HStack {
                        Text(s.startFolderPath ?? L("Noch kein Ordner gewählt"))
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(L("Ordner wählen …")) { chooseStartFolder() }
                    }
                }
                Picker(L("Standardansicht"), selection: viewMode) {
                    Text(L("Details")).tag("details")
                    Text(L("Mittelgroße Symbole")).tag("medium")
                    Text(L("Große Symbole")).tag("large")
                    Text(L("Extra große Symbole")).tag("extraLarge")
                }
            }
            Section(L("Anzeige")) {
                Toggle(L("Versteckte Dateien anzeigen"), isOn: binding({ s.showHiddenFiles }, { s.showHiddenFiles = $0 }))
                Toggle(L("Dateiendungen immer anzeigen (z. B. „Bericht.docx“)"), isOn: binding({ s.showAllExtensions }, { s.showAllExtensions = $0 }))
                Toggle(L("Dateien im Baum ausblenden (nur Ordner zeigen)"), isOn: binding({ s.hideFilesInTree }, { s.hideFilesInTree = $0 }))
            }
            Section(L("Löschen")) {
                Toggle(L("Vor dem Verschieben in den Papierkorb nachfragen"), isOn: binding({ s.confirmTrash }, { s.confirmTrash = $0 }))
                Picker(L("Rückschritt-Taste ⌫"), selection: binding({ s.backspaceGoesBack }, { s.backspaceGoesBack = $0 })) {
                    Text(L("In den Papierkorb legen (Mac)")).tag(false)
                    Text(L("Zurück zum vorigen Ordner (Windows)")).tag(true)
                }
                Text(L("Die Entf-Taste (fn + ⌫) legt immer in den Papierkorb."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let updater = AppDelegate.updater {
                Section(L("Updates")) {
                    Toggle(L("Automatisch nach Updates suchen (einmal täglich)"),
                           isOn: binding({ updater.automaticallyChecksForUpdates }, { updater.automaticallyChecksForUpdates = $0 }))
                    HStack {
                        Text(L("Fragt bei GitHub nach einer neuen Version. Es werden keine persönlichen Daten gesendet."))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Jetzt suchen")) { (NSApp.delegate as? AppDelegate)?.checkForUpdates(nil) }
                    }
                }
            }
            Section(L("Tastenkürzel")) {
                Toggle(L("Windows-Kürzel mit ctrl (Strg) zusätzlich aktivieren"), isOn: binding({ s.windowsShortcuts }, { s.windowsShortcuts = $0 }))
                Text(L("ctrl+C/X/V kopieren, ausschneiden, einfügen · ctrl+Z/Y rückgängig/wiederholen · ctrl+A alles · ctrl+F suchen · ctrl+L Adresse · ctrl+T neuer Tab · ctrl+W Tab schließen · ctrl+N neues Fenster · ctrl+⇧+N neuer Ordner · ctrl+D löschen. Die ⌘-Kürzel funktionieren weiterhin."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chooseStartFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("Wählen")
        if panel.runModal() == .OK, let url = panel.url {
            s.startFolderPath = url.path
            refresh += 1
        }
    }
}

final class SettingsWindowController: NSWindowController {
    private static var shared: SettingsWindowController?

    static func show() {
        if shared == nil { shared = SettingsWindowController() }
        shared?.window?.center()
        shared?.showWindow(nil)
        shared?.window?.makeKeyAndOrderFront(nil)
    }

    private init() {
        let hosting = NSHostingController(rootView: SettingsView())
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: hosting)
        window.title = L("Einstellungen")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError() }
}
