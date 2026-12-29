# MFExplorer

**Ein Dateimanager für den Mac, der sich wie der Windows Explorer bedient.**
Für alle, die von Windows auf den Mac umsteigen und den Finder ungewohnt finden.

MFExplorer übernimmt den Aufbau und die Gewohnheiten des Windows Explorers: Ordnerbaum links, Detailansicht mit Spalten, Adressleiste mit klickbarem Pfad, Befehlsleiste, Statusleiste und die Tastenkürzel. Aussehen und Symbole sind dabei ganz macOS.

> Die App gibt es auf **Deutsch, Englisch und Spanisch**. Sie richtet sich nach der Sprache deines Macs.
> [English](#in-english) · [Español](#en-español)

![Detailansicht mit Ordnerbaum, Geräten, Netzwerk und Vorschau](docs/screenshots/details.png)

![Fotos auf einem iPhone mit großen Symbolen](docs/screenshots/geraet.png)

![Papierkorb mit dem Knopf „Papierkorb leeren“](docs/screenshots/papierkorb.png)

*Alle Bilder zeigen Version 1.5 mit Beispieldateien, einem Beispiel-iPhone und einem Beispielgerät im Netzwerk.*

## Neu in Version 1.5.1

- **iPhone und iPad:** Leere Ordner verschwinden sofort. Wer Dateien auf das Gerät kopieren möchte, kann sie jetzt direkt mit AirDrop senden, denn über das Kabel erlaubt Apple das nicht.

## Neu in Version 1.5

- **iPhone, iPad und iPod touch:** Per Kabel angeschlossen erscheinen sie in der Seitenleiste. Fotos und Videos ansehen, auf den Mac kopieren (auch als JPG) und löschen.
- **Spalten selbst auswählen:** 23 Spalten stehen zur Wahl, zum Beispiel **„Hinzugefügt am“**, „Zuletzt geöffnet“, „Dateiendung“ oder „Abmessungen“.

Neu in Version 1.4 waren Netzwerk, Papierkorb, Programme sowie Englisch und Spanisch.

Alle Änderungen seit Version 1.0 stehen im [Änderungsprotokoll](CHANGELOG.md).

## Funktionen

- **Ordnerbaum, der stillhält:** Seitenleiste und Hauptansicht navigieren unabhängig voneinander. So zieht man Dateien mühelos von einem Ort an einen anderen.
- **Detailansicht** mit 23 Spalten zur Auswahl (Änderungsdatum, Hinzugefügt am, Typ, Größe, Zuletzt geöffnet …). Rechtsklick auf die Spaltentitel oder ⌘J. Spalten lassen sich verbreitern und verschieben. Dazu kommen **Symbolansichten** mit Vorschaubildern.
- **Drag & Drop** zwischen Liste, Baum, Finder, Schreibtisch und Mail. Gleiches Laufwerk heißt verschieben, anderes Laufwerk heißt kopieren. Mit ⌥ wird immer kopiert, mit ⌘ immer verschoben.
- **Sicher:** Löschen legt in den Papierkorb. Endgültig gelöscht wird nur im Papierkorb selbst, auf Laufwerken ohne Papierkorb und auf angeschlossenen Geräten, und immer erst nach einer Nachfrage. Nichts wird ungefragt überschrieben, die App fragt dann „Beide behalten / Ersetzen / Überspringen“. **Alles andere lässt sich mit ⌘Z rückgängig machen.**
- **iPhone und iPad:** Fotos und Videos per Kabel ansehen, suchen, auf den Mac ziehen oder als JPG kopieren. Die Ordner sehen aus wie auf dem Gerät, dazu gibt es „Alle Fotos und Videos“ auf einmal. Endgültiges Löschen geht mit Nachfrage.
- **Netzwerk:** Computer und Netzlaufwerke (NAS) erscheinen von selbst in der Seitenleiste. Dazu „Mit Server verbinden …“ (⌘K) und Auswerfen per Klick.
- **Papierkorb und Programme** in der Seitenleiste: Papierkorb leeren, Apps direkt in den Programme-Ordner ziehen
- **Ausschneiden, Kopieren, Einfügen**, Umbenennen mit F2, neuer Ordner, Rechtsklick-Menüs, Auswahlrechteck
- **Vorschaubereich** und **Schnellansicht mit der Leertaste**, für Ordner mit Anzahl, Größe und Datum
- **Tabs**, **Suche** nach Namen oder im Dateiinhalt (über den macOS-Suchindex) in allen Unterordnern, ZIP packen und entpacken, Tags, Eigenschaften-Fenster
- Beim Kopieren werden **gleichnamige Ordner zusammengeführt**, wie bei Windows.
- **Windows-Tastenkürzel:** F2, Entf, Enter, ⌥↑ (eine Ebene hoch), F5. In den Einstellungen gibt es dazu optional Strg+C/V/X/Z usw.

## Installation

1. Unter [**Releases**](../../releases) die neueste Datei `MFExplorer-<Version>.zip` herunterladen und doppelklicken.
2. `MFExplorer.app` in den Ordner **Programme** ziehen.
3. **Beim ersten Öffnen:** Die App ist nicht von Apple beglaubigt. macOS zeigt deshalb eine Warnung. So öffnest du sie trotzdem:
   - Doppelklicke die App und schließe die Meldung.
   - Öffne **Systemeinstellungen → Datenschutz & Sicherheit**.
   - Klicke unten bei „MFExplorer wurde blockiert“ auf **„Trotzdem öffnen“** und bestätige.

   Das ist nur einmal nötig.

**Voraussetzung:** macOS 15 (Sequoia) oder neuer.

**Zugriff auf Ordner:** Beim ersten Öffnen von Schreibtisch, Dokumenten oder Downloads fragt macOS nach einer Erlaubnis. Für alle Ordner auf einmal kannst du MFExplorer unter *Systemeinstellungen → Datenschutz & Sicherheit → Festplattenvollzugriff* freigeben. Der Papierkorb braucht diese Freigabe.

**Netzwerk:** macOS fragt einmal, ob MFExplorer Geräte im lokalen Netzwerk finden darf. Ohne diese Erlaubnis funktioniert alles andere weiter.

**iPhone und iPad:** Gerät anschließen, entsperren und auf „Vertrauen“ tippen. macOS braucht danach manchmal bis zu einer Minute, bis die Fotos erscheinen.

### Papierkorb: „Kein Zugriff“?

Der Papierkorb braucht den Festplattenvollzugriff. Hast du ihn schon mit **Version 1.2 oder früher** erlaubt, sieht der Eintrag eingeschaltet aus, wirkt aber nicht mehr. Aus- und Einschalten hilft dann nicht. So geht es wieder:

1. MFExplorer beenden.
2. Unter *Systemeinstellungen → Datenschutz & Sicherheit → Festplattenvollzugriff* MFExplorer markieren und mit **−** entfernen.
3. Mit **+** neu hinzufügen, einschalten und MFExplorer wieder öffnen.

Das ist nur einmal nötig.

## Bekannte Grenzen

- **Netzwerk ist neu:** Getestet ist es bisher nur mit einem simulierten Gerät, noch nicht mit echten Netzlaufwerken. Klappt etwas nicht, freuen wir uns über [Feedback](#feedback).
- Manche Windows-PCs melden sich im Netzwerk nicht von selbst. Dafür gibt es „Mit Server verbinden …“ (⌘K).
- „Zurücklegen“ im Papierkorb gibt es noch nicht. Dateien lassen sich herausziehen oder direkt nach dem Löschen mit ⌘Z zurückholen.
- **iPhone und iPad:** Über das Kabel gibt Apple nur Fotos und Videos frei, keine anderen Dateien. Dateien auf das Gerät kopieren geht nicht, Fotos kann man aber mit AirDrop senden. Tipp: Was in iCloud Drive liegt, ist auf beiden Seiten sichtbar.
- Ist auf dem Gerät **iCloud-Fotos** eingeschaltet, erlaubt Apple das Löschen über das Kabel nicht. Bilder, die nur in iCloud liegen, fehlen in der Liste.
- Kameras und Android-Handys (Einstellung „Fotos übertragen“) sollten ebenfalls erscheinen, das ist aber noch nicht ausprobiert.
- Die App ist nicht von Apple beglaubigt, siehe [Installation](#installation).

## Updates

Ab Version 1.1 sucht MFExplorer selbst nach neuen Versionen. Dafür nutzt die App [Sparkle](https://sparkle-project.org), den Standard für Mac-Apps außerhalb des App Stores. Gibt es ein Update, fragt die App, ob sie es installieren soll. Updates sind digital unterschrieben, gefälschte Updates werden abgelehnt.
Du kannst auch selbst suchen: **MFExplorer → Nach Updates suchen …**. Die automatische Suche lässt sich in den Einstellungen abschalten.

## Feedback

Ideen, Wünsche oder Fehler? Im Menü **Hilfe → Feedback senden …** öffnet sich dein Mail-Programm mit einer vorbereiteten Nachricht an MFExplorer@icloud.com. Die App selbst verschickt nichts.

## Datenschutz

MFExplorer sammelt keine Daten und hat keine Werbung. Von sich aus verbindet sich die App nur für die Update-Suche mit dem Internet. Dabei lädt die App einmal täglich die Datei `appcast.xml` aus diesem GitHub-Projekt, oder wenn du selbst suchst. Persönliche Daten werden dabei nicht gesendet.

Im lokalen Netzwerk sucht die App nach Geräten, die Dateien freigeben. Mit einem Server verbindet sie sich nur, wenn du es willst. Name und Passwort fragt macOS ab, MFExplorer speichert keine Passwörter. Bei „Mit Server verbinden …“ merkt sich die App nur die letzten Adressen, und zwar auf deinem Mac.

Fotos von einem iPhone oder iPad bleiben auf deinem Mac. Zum Ansehen legt die App kurzzeitig Kopien an und löscht sie beim Beenden wieder.

## In English

**A file manager for the Mac that works like Windows Explorer**, made for people switching from Windows: folder tree on the left, details view with columns, clickable address bar, tabs, search, preview, network drives, photos on your iPhone or iPad and the familiar shortcuts. The app follows the language of your Mac (English, German, Spanish).

![MFExplorer in English](docs/screenshots/english.png)

Download the latest ZIP from [Releases](../../releases), unzip it and drag `MFExplorer.app` to *Applications*. The app is not notarized by Apple, so macOS warns you the first time: open *System Settings → Privacy & Security* and click **Open Anyway**. Requires macOS 15 or later. Network support is new and has only been tested with a simulated device so far. Feedback is welcome: MFExplorer@icloud.com

## En español

**Un gestor de archivos para Mac que funciona como el Explorador de Windows**, pensado para quienes vienen de Windows: árbol de carpetas a la izquierda, vista de detalles con columnas, barra de direcciones, pestañas, búsqueda, vista previa, unidades de red, las fotos de tu iPhone o iPad y los atajos de siempre. La app usa el idioma de tu Mac (español, inglés, alemán).

Descarga el último ZIP en [Releases](../../releases), descomprímelo y arrastra `MFExplorer.app` a *Aplicaciones*. Apple no ha certificado la app, así que macOS te avisará la primera vez: abre *Ajustes del Sistema → Privacidad y seguridad* y haz clic en **Abrir igualmente**. Requiere macOS 15 o posterior. La función de red es nueva y hasta ahora solo se ha probado con un dispositivo simulado. Tus comentarios son bienvenidos: MFExplorer@icloud.com

## Selbst bauen

Dafür brauchst du Xcode 27 oder neuer.

```bash
xcodebuild -project MFExplorer.xcodeproj -target MFExplorer -configuration Release SYMROOT="$PWD/build" -clonedSourcePackagesDirPath "$PWD/build/SourcePackages" build
open build/Release/MFExplorer.app
```

Das App-Symbol wird aus `Tools/make_icon.swift` erzeugt, die Übersetzungen aus `Localization/Texte.csv`.

## Lizenz

© 2026 PhilippKom. Alle Rechte vorbehalten, soweit hier nichts anderes erlaubt ist.

- **Die fertige App** von dieser Seite darf jeder kostenlos benutzen, privat und bei der Arbeit.
- **Der Quellcode** ist zum Ansehen und für nicht-kommerzielle eigene Zwecke offen. App und Code weitergeben, verkaufen oder verändern ist nicht erlaubt.

Es gilt die [PolyForm Strict License 1.0.0 mit einem Zusatz für die fertige App](LICENSE). Verbindlich ist der englische Text. Die Versionen 1.0 bis 1.5 sind unter der MIT-Lizenz erschienen, für sie gilt diese weiter.

*License: the finished app is free to use for everyone, also at work. The source code may be viewed and used for noncommercial purposes, but not redistributed, sold or changed. See [LICENSE](LICENSE).*

MFExplorer enthält [Sparkle](https://sparkle-project.org) mit [eigener Lizenz](MFExplorer/Sparkle-LICENSE.txt).

„Windows“ ist eine Marke der Microsoft Corporation, „Mac“ und „macOS“ sind Marken von Apple Inc. Dieses Projekt steht mit keinem der beiden Unternehmen in Verbindung.
