# Änderungen

## Unveröffentlicht (für das nächste Update gesammelt)

## Ideen (noch nicht umgesetzt)
- **„Zurücklegen“ im Papierkorb.** Gelöschte Dateien an ihren alten Ort zurücklegen, wie im Finder. macOS bietet dafür keine öffentliche Funktion an, der alte Ort müsste aus einer versteckten Datei des Papierkorbs gelesen werden. Bis dahin: herausziehen oder ⌘Z.
- **iPhone/iPad anzeigen (nächste Aufgabe).** Ein eingestecktes iPhone erscheint in MFExplorer bisher gar nicht. Grund: Es ist kein Laufwerk. Der Finder zeigt es über eigene, nicht öffentliche Apple-Technik an; Backup und Sync gibt es nur dort.
  Plan: Über Apples öffentliche Bildübertragung (ImageCaptureCore, wie die App „Digitale Bilder“) das Gerät im Baum unter „Geräte“ zeigen, mit Fotos und Videos (DCIM). Diese kann man ansehen und herausziehen bzw. kopieren, so wie Windows ein iPhone als „Apple iPhone → Interner Speicher → DCIM“ zeigt.
  Dazu ein Knopf „Im Finder öffnen“ für Backup und Sync. Beachten: Auf dem iPhone „Vertrauen“ antippen. macOS fragt einmal nach dem Zugriff auf Fotos von Geräten. Gerät nur lesen, nichts auf dem iPhone löschen. Vor dem Bauen mit dem Nutzer abstimmen.

## 1.4.1 – 29.12.2026
- Hinweis bei „Kein Zugriff“: Wer den Festplattenvollzugriff schon mit Version 1.2 oder früher erlaubt hat, muss MFExplorer dort einmal mit „−“ entfernen und mit „+“ neu hinzufügen. Der alte Eintrag sieht eingeschaltet aus, gilt aber nicht mehr.

## 1.4 – 28.12.2026
Neu:
- Netzwerk: Computer und Netzlaufwerke (NAS) im lokalen Netzwerk erscheinen von selbst in der Seitenleiste. Doppelklick verbindet, nach Name und Passwort fragt macOS. Dazu „Mit Server verbinden …“ (⌘K) und „Auswerfen“ für Netzlaufwerke, USB-Sticks und externe Festplatten.
- MFExplorer gibt es jetzt auch auf Englisch und Spanisch. Die App richtet sich nach der Sprache des Macs.
- Papierkorb in der Seitenleiste, mit „Papierkorb leeren“ (⇧⌘⌫) und „Sofort löschen“ für einzelne Dateien darin. Beides fragt immer nach.
- Der Ordner „Programme“ steht jetzt im Baum unter „Dieser Mac“ und im Menü „Gehe zu“ (⇧⌘A). So kann man Apps aus den Downloads direkt hineinziehen. Er zeigt wie der Finder auch die Apps von macOS (Mail, Kalender, Safari …) und die Apps aus dem eigenen Benutzerordner.
- Auf Laufwerken ohne Papierkorb (viele Netzlaufwerke) kann man löschen, ersetzen und wegverschieben. Endgültig gelöscht wird nur nach einer Nachfrage.

Behoben:
- Neue, geänderte oder gelöschte Dateien (z. B. Downloads) erscheinen jetzt sofort, in der Liste und im Ordnerbaum. Vorher blieb die Anzeige manchmal stehen, bis man neu lud oder die App neu startete.
- Die Vorschau mit der Leertaste zeigte beim ersten Öffnen manchmal nur ein winziges Bild statt der ganzen Datei.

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
