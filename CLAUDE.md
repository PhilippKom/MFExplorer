# CLAUDE.md – Arbeitsregeln für MFExplorer

Die Funktionsbeschreibung steht in [SPEC.md](SPEC.md).

## Zusammenarbeit
- Der Nutzer programmiert nicht. Claude schreibt den gesamten Code, der Nutzer gibt Rückmeldung zu Aussehen und Verhalten.
- Mit dem Nutzer **auf Deutsch** sprechen: kurz, einfache Sprache, kein Fachjargon.
- Technische Entscheidungen selbst treffen und kurz auflisten. Nur zu Aussehen und Verhalten nachfragen.
- Meilenstein für Meilenstein bauen. Nach jedem Meilenstein:
  1. App bauen und starten,
  2. kurze deutsche Testliste geben (was klicken, was soll passieren),
  3. auf Rückmeldung warten.
- Nach jedem funktionierenden Meilenstein einen Git-Commit machen, damit man zurückspringen kann.

## Sicherheitsregeln (immer)
- Löschen = immer „in den Papierkorb“ (`FileManager.trashItem`), nie `removeItem` auf Nutzerdaten.
  - Ausnahme (vom Nutzer am 28.12.2026 freigegeben): endgültig löschen nur für Dinge **im Papierkorb** oder auf **Laufwerken ohne Papierkorb**, immer mit Nachfrage, die man nicht abschalten kann. Nur über `FileOps.askAndDelete` / `emptyTrash` in `Trash.swift`, geprüft durch `TrashBin.mayDeleteForGood` (nie ganze Laufwerke).
  - Fotos auf iPhone/iPad/Kamera endgültig löschen (vom Nutzer am 29.12.2026 freigegeben): nur über `DeviceStore.askAndDelete`, immer mit Nachfrage, nie das ganze Gerät, DCIM oder „Alle Fotos und Videos“. Beim Testen **nie** etwas auf einem echten Gerät löschen.
  - Beim Verschieben von bzw. Ersetzen auf Laufwerken ohne Papierkorb wird das Original erst entfernt, wenn die Kopie vollständig da ist.
  - Den echten Papierkorb des Nutzers beim Testen nie leeren, nur `TrashBin.testRoot` benutzen.
- Nie still überschreiben: bei Namenskonflikt „Ersetzen / Überspringen / Beide behalten“ fragen.
- Jede Dateioperation muss per Cmd+Z rückgängig gemacht werden können (UndoManager).
- Eigene Tests nur in `~/ExplorerTest` mit selbst erzeugten Dummy-Dateien. **Niemals** Dateioperationen auf den echten Ordnern des Nutzers ausführen.

## Technik
- Swift, AppKit (NSOutlineView/NSTableView) für Baum und Liste, SwiftUI für Einstellungen/kleine Teile.
- Kein App-Sandbox. Festplattenvollzugriff bei Bedarf erfragen.
- Design: Windows-Explorer-Aufbau, aber macOS-Look mit SF Symbols; keine Microsoft-Logos, -Icons oder -Namen.
- `xcode-select` zeigt auf die Command Line Tools. Darum beim Bauen immer
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` voranstellen (Systemeinstellung nicht ändern).
- Bauen (Projekt nutzt einen automatisch synchronisierten Quellordner `MFExplorer/` – neue .swift-Dateien einfach dort ablegen):
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project MFExplorer.xcodeproj -target MFExplorer -configuration Debug SYMROOT="$PWD/build" OBJROOT="$PWD/build/obj" -clonedSourcePackagesDirPath "$PWD/build/SourcePackages" build`
- Starten: `open build/Debug/MFExplorer.app`
- Debug-Builds heißen „MFExplorer Test“ und haben eine eigene Kennung (`io.github.philippkom.mfexplorer.debug`). So berühren Tests nie die Einstellungen und macOS-Erlaubnisse (Festplattenvollzugriff, Downloads …) der installierten App. Test-Apps nur mit `pkill -f build/Debug/MFExplorer.app` beenden, nie `pkill -x MFExplorer` (beendet sonst die App des Nutzers).
- Selbsttest (nur Debug-Build): `open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest -snapshotPath <scratchpad>/bild.png [-debugReveal YES]`
  speichert nach dem Start ein Bild des Fensters (Bildschirmaufnahme von außen ist nicht erlaubt).
  Weitere Test-Argumente: `-debugSelect <Name>`, `-debugSearch <Text>`, `-debugSettings YES`, `-debugSnapDelay <Sek.>`, `-defaultViewMode large`, `-showPreviewPane YES`.
  README-Bilder: `Tools/screenshots.sh` macht alle neu (heller Look, doppelte Schärfe, Beispielgerät im Netzwerk, Beispiel-iPhone; echte Geräte erscheinen nie). Vorher Debug-Build mit `MARKETING_VERSION=<neue Version>` bauen. Nach jeder Version mit sichtbaren Änderungen laufen lassen, Bilder ansehen und im README die Versionsnummer unter den Bildern sowie „Neu in Version …“ und „Bekannte Grenzen“ anpassen.
  Einzelne Argumente dafür (ganzes Fenster mit Titelleiste, feste Größe, Sortierung nach Name): `-snapshotWindowFrame YES -debugWindowSize 1320x760 -sortKey name -sortAscending YES -debugPreview on|off`.
  Inhalte, die macOS in einem eigenen Prozess zeichnet (Bild-/HTML-Vorschau), erscheinen auf diesen Bildern leer.
- Selbsttest der Dateioperationen (nur Debug-Build, arbeitet nur in `~/ExplorerTest/_selftest`):
  `open -n build/Debug/MFExplorer.app --args -selfTest <scratchpad>/selftest.log`
- Such-Test (wartet bis die Suche fertig ist, schreibt Treffer + Fundstelle): `open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest/Inhaltstest -searchContent YES -searchTestWord Umsatz -searchTest <scratchpad>/search.log`
- Vorschaufenster-Tests (eigenes Fenster statt macOS-Schnellansicht; `-closeTest` simuliert ↑/↓, X, Esc, ←/→): `open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest -spaceTest <scratchpad>/spacetest.log` und `-closeTest <scratchpad>/closetest.log`
- Feedback-Test (schreibt die vorbereitete Mail ins Protokoll, öffnet nichts): `open -n build/Debug/MFExplorer.app --args -feedbackTest <scratchpad>/feedback.log [-feedbackAddress test@example.com]`. Die echte Empfänger-Adresse steht in `Config/Info.plist` unter `MFFeedbackEmail` (nie die private Adresse des Nutzers).
- Aktualisierungs-Test (erscheinen Änderungen anderer Programme in Liste und Baum? arbeitet nur in `~/ExplorerTest/_watchtest`, Dauer ca. 25 Sek.): `open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest -watchTest <scratchpad>/watch.log`
- Netzwerk-Test (simuliert ein Gerät und einen Server nur auf diesem Mac): `Tools/test/network_test.sh <scratchpad>/net.log`. Verbinden-Aufrufe an 127.0.0.1 zeigen im Debug-Build keine macOS-Fenster.
- Papierkorb-Test (nachgestellter Papierkorb in `~/ExplorerTest/_trashtest`): `open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest -trashTest <scratchpad>/trash.log`
- Sprachen testen: `-AppleLanguages "(es)"` anhängen, mit `-snapshotPath` oder `-textDump <scratchpad>/texte.txt` (schreibt alle sichtbaren Texte).
- Geräte-Test (braucht ein angeschlossenes, entsperrtes iPhone/iPad; liest nur, kopiert die kleinsten Bilder nach `~/ExplorerTest/_geraet` und räumt sie weg): `open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest -deviceTest <scratchpad>/dev.log`. Private Fotos des Nutzers nicht ansehen.
- Test für leere Geräte-Ordner und den Hinweis beim Kopieren aufs Gerät (nur Beispiel-iPhone): `open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest -deviceEmptyTest <scratchpad>/empty.log -debugFakeDevice "$HOME/ExplorerTest/Demo/Urlaub Italien 2026"`
- Spalten-Test: `open -n build/Debug/MFExplorer.app --args -startPath ~/ExplorerTest/Demo -columnTest <scratchpad>/col.log`. Bild vom Auswahlfenster: `-debugColumns YES -snapshotPath …`.
- Tab-Test (öffnet 3 Tabs, schließt einen, prüft dass die App weiterläuft): `open -n build/Debug/MFExplorer.app --args -tabTest <scratchpad>/tabtest.log`
- Absturzprotokolle: `~/Library/Logs/DiagnosticReports/MFExplorer-*.ips`. QLPreviewView nie selbst `close()` aufrufen (schließt sich mit dem Fenster). – schreibt PASS/FAIL ins Protokoll und beendet sich. Nach Änderungen an `FileOperations.swift` immer laufen lassen.

## Aufbau des Codes
- `FileOperations.swift`: alle Änderungen am Dateisystem (Kopieren/Verschieben mit Konfliktdialog und Fortschritt, Papierkorb, Umbenennen, ZIP, Tags), Undo, Zwischenablage, Drag-&-Drop-Regeln.
- `MainWindowController.swift`: Fenster, Navigation, alle Befehle und Kontextmenüs.
- `FileListViewController.swift`: Detailansicht (Auswahlrechteck, Umbenennen, Drag & Drop).
- `SidebarViewController.swift`: Baum (unabhängig von der Hauptansicht).
- `FolderWatcher.swift`: meldet Änderungen in den angezeigten Ordnern (FSEvents), benutzt von Liste und Baum.
- `Devices.swift`: iPhone, iPad, Kameras (ImageCaptureCore). Geräte antworten streng nacheinander (ca. 0,08 s je Vorschaubild), darum eigene Warteschlange: Öffnen vor sichtbaren vor übrigen Bildern (messen mit `-deviceSpeed <log>`). Adressen `mfdevice://<id>/DCIM/…` sind **keine Dateien**: überall zuerst `url.isDevice` prüfen, `displayName(of:)` und `fileIcon(of:)` benutzen. Kopieren über temporäre Kopien und `FileOps.takeOver` (normale Konfliktfragen, Undo).
- `USBWatcher.swift`: bemerkt ein eingestecktes iPhone/iPad sofort. macOS gibt es oft erst nach 0–45 Sek. an ImageCaptureCore weiter, so lange steht „wird verbunden …“ in der Seitenleiste.
- `Network.swift`: Geräte im Netzwerk finden (Bonjour), verbinden (NetFS, macOS fragt nach dem Passwort), auswerfen. Ordner auf Servern werden im Baum im Hintergrund gelesen (`TreeNode.loadRemote`).
- `Trash.swift`: Papierkorb (alle Papierkörbe zusammen wie im Finder), leeren, sofort löschen.
- `DirectoryReader.sources`: „Programme“ zeigt `/Applications`, `~/Applications` und `/System/Applications` zusammen.
- `Columns.swift`: alle Spalten der Detailansicht, Auswahlfenster, langsame Angaben (`FileDetails`, Spotlight-Index, nur bei Bedarf im Hintergrund). Sichtbare Spalten: Einstellung `visibleColumns` für alle Fenster, Reihenfolge und Breite merkt sich die Tabelle.
- `Bars.swift`: Adress- (mit Suchfeld), Befehls- und Statusleiste. `PropertiesWindow.swift`: Eigenschaften-Fenster.
- `IconView.swift`: Symbolansicht mit Vorschaubildern. `Preview.swift`: Vorschaubereich und Schnellansicht. `SettingsWindow.swift`: Einstellungen.
- Tabs sind native macOS-Fenster-Tabs (jeder Tab = ein `MainWindowController`).
- `ContentSearch.swift`: Inhaltssuche über den Spotlight-Index (NSMetadataQuery) und die Zeile für die Spalte „Fundstelle“.
- Gleichnamige Ordner werden beim Kopieren/Verschieben zusammengeführt (`FileOps.plan`), danach Hinweis.

## Sprachen
- Die App folgt der Systemsprache: Deutsch, Englisch, Spanisch, sonst Englisch.
- Alle Texte stehen in `Localization/Texte.csv` (Deutsch ist der Schlüssel). Im Code immer `L("deutscher Text {Platzhalter}", wert)` schreiben, nie Texte direkt.
- Nach jeder Textänderung: Zeile in der CSV ergänzen, dann `Tools/make_strings.py` laufen lassen (erzeugt die `.xcstrings`, meldet Fehlendes und Unbenutztes). Die `.xcstrings` nie von Hand ändern.
- Der Nutzer prüft Texte in der Tabelle „MFExplorer Texte DE EN ES“ (https://claude.ai/artifact/24ifgAGkchUC126GCSGtg9). Neue Texte auch dort anhängen, seine Änderungen von dort in die CSV übernehmen.
- Neue Sprache: Spalte in der CSV, Eintrag in `LANGUAGES` (`Tools/make_strings.py`), Kürzel bei `knownRegions` im Xcode-Projekt.
- Farbnamen der Tags müssen genau wie im Finder der jeweiligen Sprache heißen.

## Updates und Veröffentlichung (Sparkle)
- Sparkle 2 kommt als Swift-Paket (`build/SourcePackages`). Feed: `appcast.xml` im Repo (über raw.githubusercontent.com). Öffentlicher Schlüssel in `Config/Info.plist`, der private liegt im Schlüsselbund unter dem Konto `mfexplorer`.
- In Debug-Builds startet der Updater nicht (keine Update-Dialoge bei Tests).
- Ab Version 1.3 werden Releases mit dem eigenen Zertifikat „MFExplorer Code Signing“ (Schlüsselbund, selbst erstellt, kein Apple-Zertifikat) unterschrieben: `Tools/sign_app.sh`. So behält macOS die Erlaubnisse (Festplattenvollzugriff, Downloads …) über Updates hinweg. Zertifikat nie löschen oder ersetzen, sonst muss jeder Nutzer einmal neu erlauben. (Festplattenvollzugriff von Version ≤ 1.2: Der alte Eintrag bleibt beim Aus-/Einschalten bestehen und wirkt nicht. Er muss mit − entfernt und mit + neu angelegt werden. Nachsehen: `/usr/bin/log show --info --debug --predicate 'process == "tccd"'`.) Das Apple-Development-Zertifikat im Schlüsselbund nicht benutzen (enthält eine private Adresse).
- Neue Version veröffentlichen, nur mit ausdrücklichem OK des Nutzers: `Tools/release.sh <Version> <notizen.md>`. Das Skript erhöht die Build-Nummer, baut, unterschreibt, erstellt das GitHub-Release und ergänzt danach `appcast.xml`.
- Lizenz seit nach Version 1.5: PolyForm Strict 1.0.0 mit Zusatz für die fertige App (`LICENSE`), vorher MIT. Sparkle hat eine eigene Lizenz, der Text liegt in `MFExplorer/Sparkle-LICENSE.txt` und muss in der App mitgeliefert werden (bei neuer Sparkle-Version abgleichen).
- Git-Absender in diesem Repo: `PhilippKom <72168776+PhilippKom@users.noreply.github.com>`. Niemals die private E-Mail-Adresse verwenden.

- Das CHANGELOG ist öffentlich: unter „Geplant“ nur kurz und verständlich, interne Notizen gehören hierher.
- Notizen Geräte: Über Apples öffentliche Schnittstelle (ImageCaptureCore) gibt es nur DCIM, kein Schreiben auf das Gerät (`requestUploadFile` ist seit macOS 14 abgeschaltet, darum Hinweis mit AirDrop in `DeviceStore.refuseCopy`) und bei eingeschaltetem iCloud-Fotos kein Löschen. Ordner von Apps (im Finder unter „Dateien“) gingen nur über nicht öffentliche Technik oder ein fremdes Open-Source-Projekt (libimobiledevice). „Auf meinem iPhone“ in der Dateien-App ist per Kabel gar nicht erreichbar.
- Notizen „Zurücklegen“: keine öffentliche Funktion in macOS, der alte Ort steht nur in der `.DS_Store` des Papierkorbs.
- Gesammelte, noch nicht veröffentlichte Änderungen stehen in `CHANGELOG.md` unter „Unveröffentlicht“. Beim Release daraus die Notizen machen (nur Neuerungen, keine Installationsanleitung – sie erscheinen im Update-Fenster der App) und den Abschnitt in die neue Version umbenennen.
