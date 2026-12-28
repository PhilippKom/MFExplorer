# Änderungen

## Unveröffentlicht (für das nächste Update gesammelt)
- Fehler behoben: Die Vorschau mit der Leertaste zeigte beim ersten Öffnen manchmal nur ein winziges Bild statt der ganzen Datei.
- Fehler behoben: Neue, geänderte oder gelöschte Dateien (z. B. Downloads) erscheinen jetzt sofort, in der Liste und im Ordnerbaum. Vorher blieb die Anzeige manchmal stehen, bis man neu lud oder die App neu startete.
- Der Ordner „Programme“ steht jetzt im Baum unter „Dieser Mac“ und im Menü „Gehe zu“ (⇧⌘A). So kann man Apps aus den Downloads direkt hineinziehen.

## Ideen (noch nicht umgesetzt)
- **Englisch und Spanisch.** Die App soll sich nach der Systemsprache richten. Alle Texte mit Übersetzungen stehen in der Tabelle „MFExplorer Texte DE EN ES“ (https://claude.ai/artifact/24ifgAGkchUC126GCSGtg9). Der Nutzer prüft sie zuerst. Vor dem Einbauen den aktuellen Stand der Tabelle lesen. Die Farbnamen der Tags müssen genau wie im Finder heißen.
- **Netzwerk.** Schon verbundene Netzlaufwerke erscheinen unter „Laufwerke“. Kleine Lösung: „Mit Server verbinden …“ (macOS übernimmt Anmeldung und Verbindung) und „Auswerfen“. Große Lösung: Geräte im Netzwerk selbst finden. Beachten: Viele Netzlaufwerke haben keinen Papierkorb, dann kann MFExplorer dort nicht löschen. Der Baum liest Ordner teils im Vordergrund, bei langsamen Servern kann das haken.
- **iPhone/iPad anzeigen (nächste Aufgabe).** Ein eingestecktes iPhone erscheint in MFExplorer bisher gar nicht. Grund: Es ist kein Laufwerk. Der Finder zeigt es über eigene, nicht öffentliche Apple-Technik an; Backup und Sync gibt es nur dort.
  Plan: Über Apples öffentliche Bildübertragung (ImageCaptureCore, wie die App „Digitale Bilder“) das Gerät im Baum unter „Geräte“ zeigen, mit Fotos und Videos (DCIM). Diese kann man ansehen und herausziehen bzw. kopieren, so wie Windows ein iPhone als „Apple iPhone → Interner Speicher → DCIM“ zeigt.
  Dazu ein Knopf „Im Finder öffnen“ für Backup und Sync. Beachten: Auf dem iPhone „Vertrauen“ antippen. macOS fragt einmal nach dem Zugriff auf Fotos von Geräten. Gerät nur lesen, nichts auf dem iPhone löschen. Vor dem Bauen mit dem Nutzer abstimmen.


## 1.3 – 25.11.2026
- MFExplorer hat jetzt eine feste digitale Unterschrift. Nach diesem Update fragt macOS noch ein letztes Mal nach Festplattenvollzugriff und Ordnern, danach bleiben die Erlaubnisse auch bei künftigen Updates erhalten.

## 1.2 – 25.11.2026
- Der Fenstertitel zeigt „MFExplorer – v<Version>“. Die Tabs zeigen weiter den Ordnernamen.
- Neues eigenes Vorschaufenster für die Leertaste. Bei Ordnern zeigt es Anzahl, Größe und Datum, bei Dateien die gewohnte Vorschau. Es gibt immer nur ein Fenster: Esc, Leertaste oder ein Klick aufs X schließen es, ↑/↓ wechselt den Eintrag, ←/→ blättert durch mehrere markierte Dateien. Die überflüssigen Knöpfe „Öffnen mit Safari“ und „Teilen“ sind weg.
- Luftigere Detailansicht: höhere Zeilen und größere Symbole, sodass man die Dateitypen besser erkennt. Der Ordnerbaum bleibt kompakt.
- Neuer Menüpunkt „Hilfe → Feedback senden …“: öffnet das Mail-Programm mit einer vorbereiteten Nachricht (Version und macOS-Version sind schon eingetragen).

## 1.1 – 22.11.2026
- MFExplorer sucht selbst nach Updates und installiert sie auf Wunsch (Sparkle).
- Menüpunkt „Nach Updates suchen …“, Schalter in den Einstellungen

## 1.0 – 22.11.2026
- Erste Version
