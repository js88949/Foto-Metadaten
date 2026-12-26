# Foto-Metadaten

Eine native macOS-App zum Sichten, Vergleichen und Bearbeiten von Fotos und ihren Metadaten. Entwickelt mit SwiftUI, MapKit und ImageIO sowie ExifTool zum verlustfreien Bearbeiten der Bildmetadaten.

## Funktionen

- Ordnerbrowser mit Bildraster und Einzelbildansicht mit Filmstreifen.
- Mit **Aktualisieren** neben dem Ordnernamen oder **⌘R** den geöffneten Ordner neu einlesen. Neue Bilder erscheinen in der Galerie. Die Option **Unterordner einbeziehen** gilt auch beim Aktualisieren.
- Mehrfachauswahl mit Shift und Cmd, Dateinamensuche und Sortierung nach Dateiname, Aufnahmedatum oder Bewertung. Der Pfeil neben der Sortierung wechselt zwischen aufsteigend und absteigend.
- Kombinierbare Filter für Sterne, Favoriten, Dateiformat, Kamera, Objektiv, Film sowie fehlenden Standort oder fehlendes Aufnahmedatum.
- Beim Wechsel zwischen Raster und Einzelbild bleibt die Scrollposition erhalten. Nach dem Wechsel zu einem anderen Foto im Filmstreifen zeigt das Raster dessen Position.
- Vergleich von zwei bis vier Fotos mit synchronisiertem Zoom und Bildausschnitt.
- Standortsuche über Apple Karten, manuelles Setzen eines Pins und Übertragung auf die Auswahl.
- Bearbeitung von Aufnahmedatum, Kameradaten, Film, Objektiv, Beschreibung und Dateinamen.
- Automatisch gespeicherte Sternbewertungen und Favoriten, auch in XMP-Begleitdateien.
- Auflösungsabhängige Vorschauen, Bildcache und begrenzte parallele Bilddekodierung.
- Optionale Sicherung der Originaldateien vor Metadatenänderungen.

## Fuji RAF

Ein RAF und ein JPEG mit gleichem Basisnamen im selben Ordner erscheinen als eine Kachel mit JPEG-Vorschau. Im Einzelbild wechselt der Schalter JPEG/RAF oder die Taste R die Ansicht. Im Vergleich lässt sich das Format je Bild wählen. Beim Kopieren und Verschieben in der App werden beide Dateien mitgenommen. Bewertungen und Metadaten des Paars gelten für das JPEG. Ein einzelnes RAF lässt sich ansehen, vergleichen und über XMP bewerten. Die App schreibt keine Metadaten ins RAF. Umbenennen ist für RAF und Paare deaktiviert.

## Finalrunde und Ordner

- Unter **Finalrunde** die höchste vorhandene Sternzahl der aktuellen Ansicht oder die markierten Fotos auswählen. Die Auswahl bleibt für die Dauer der Runde fest.
- Die orangefarbenen Sterne im Raster, Einzelbild oder Vergleich vergeben. Die Tasten 1 bis 5 bewerten die Auswahl, 0 entfernt die Finalwertung. Die gelben Sterne bleiben in den Bildmetadaten erhalten.
- **Rangliste** sortiert nach der Finalwertung. **Beste markieren** und **Beste kopieren** berücksichtigen alle Fotos mit der höchsten vergebenen Finalwertung. Unbewertete Fotos sind ausgenommen.
- Die Finalwertung wird pro Dateipfad lokal in den App-Einstellungen gespeichert. Beim Umbenennen, Verschieben oder Kopieren in der App wird sie mitgeführt. Änderungen im Finder können die Zuordnung unterbrechen.
- Im Raster oder Einzelbild Fotos mit ⌘C kopieren, den Zielordner öffnen und mit ⌘V oder **Einfügen** einfügen. Mit ⌘⌥V werden die kopierten Fotos stattdessen verschoben. Über **Dateien** oder das Kontextmenü eines Ordners lässt sich die Auswahl direkt kopieren oder verschieben. **Neuer Ordner** legt einen Unterordner an.
- Vorhandene Zieldateien und Fotos mit ungespeicherten Änderungen werden übersprungen. Die App übernimmt zugehörige XMP-Dateien und eindeutig zuordenbare ON1-Dateien. Bei einer gemeinsamen RAW/JPEG-XMP-Datei bleibt die gemeinsame Datei am Ursprungsort. Beim Verschieben wird eine vorhandene Originalsicherung mitgenommen.

## Voraussetzungen

- Mac mit Apple Silicon (arm64), macOS 14 oder neuer. Das Build-Skript erzeugt eine native Mac-App. Die Oberfläche verwendet SwiftUI, AppKit und MapKit, die Bildvorschau ImageIO.
- Aktuelle Xcode Command Line Tools mit einem macOS SDK, das die von der App genutzten SwiftUI- und MapKit-APIs enthält.
- [Homebrew](https://brew.sh/) zum Installieren von ExifTool.
- Python 3 (für die App-Icon-Erzeugung) und das mit macOS gelieferte Perl.

## App lokal bauen

Im Repository-Verzeichnis im Terminal:

```sh
xcode-select --install  # falls noch nicht installiert
brew install exiftool
./build-app.sh
open build/Foto-Metadaten.app
```

Das Build-Skript kompiliert die App mit `swiftc` und bündelt ExifTool inklusive der benötigten Perl-Module. Es signiert die App lokal ad hoc und prüft die Signatur, bevor es das bisherige App-Paket ersetzt. Auf dem Ziel-Mac ist keine separate Homebrew-Installation nötig.

Falls ExifTool an einem anderen Ort installiert ist, kann der Pfad für den Build gesetzt werden:

```sh
EXIFTOOL_ROOT="$(brew --prefix exiftool)" ./build-app.sh
```

## Tests ausführen

```sh
./run-tests.sh
```

Die Tests erzeugen ihre eigenen Testbilder in einem temporären Verzeichnis im Build-Ordner. Sie prüfen unter anderem Mehrfachauswahl, Metadatenübernahme, Datums- und GPS-Felder, Bewertungen, XMP, Dateiumbenennung, Original-Sicherungen, unveränderte JPEG-Bilddaten und die Auflösungen des Bildcaches.

## Aufbau

| Verzeichnis / Datei | Aufgabe |
| --- | --- |
| `Sources/FotoMetadatenApp.swift` | App-Einstieg, Hauptfenster, Metadaten-Editor und Dialoge |
| `Sources/FolderBrowserView.swift` | Ordnerbrowser |
| `Sources/GalleryView.swift` | Raster, Einzelansicht, Filmstreifen und Bewertung |
| `Sources/ComparisonView.swift` | Synchronisierter Vergleich |
| `Sources/LocationView.swift` | Apple-Kartenansicht und Ortsuche |
| `Sources/GallerySelection.swift` | Mehrfachauswahl und Bereichsauswahl |
| `Sources/GalleryCache.swift` | Filterung, Sortierung und Wiederverwendung der Galerieansicht |
| `Sources/FinalRound.swift` | Finalwertung und Auswahl der bestbewerteten Fotos |
| `Sources/PhotoImage.swift` | Bilddekodierung, Cache und Vorschauen |
| `Sources/PhotoStore.swift` | Foto-, Auswahl- und Bearbeitungszustand, Speichervorgänge |
| `Sources/PhotoStore+Files.swift` | Zwischenablage, Zielordner und Dateiübertragung |
| `Sources/PhotoFiles.swift` | RAF/JPEG-Paare und zugehörige Begleitdateien |
| `Sources/Metadata.swift` | Metadatenmodell, ExifTool und XMP-Begleitdateien |
| `Tests/` | Regressionstests |
| `Tools/` | App-Icon-Erzeugung |
| `build-app.sh` | Build des macOS-App-Pakets |
| `run-tests.sh` | Build und Ausführung der Tests |

## Hinweise für Mitwirkende

Der Stand entspricht Version 1.3.0. JPEG, TIFF, PNG, HEIC/HEIF und WebP werden unterstützt. Die Übernahme externer Bewertungen in ON1 wurde noch nicht vollständig in ON1 verifiziert. Native `.on1`-Begleitdateien werden derzeit nicht verändert.

Änderungen an Metadaten sollen ohne erneute Komprimierung der Bilddaten erfolgen. Insbesondere beim Schreiben von Bewertungen und XMP sind bereits vorhandene, fremde Metadaten zu erhalten. Bitte neue Änderungen zunächst mit Kopien oder künstlichen Testbildern prüfen.

Nach einem erfolgreichen Build enthält `build/` die App und den Swift-Modulcache. Die Skripte entfernen ihre temporären Arbeitsverzeichnisse beim Beenden. Git ignoriert den gesamten Build-Ordner. Die Lizenzinformationen von ExifTool liegen im App-Paket unter `Contents/Resources/ExifTool/README`. Der eigene Quellcode steht unter der MIT-Lizenz (siehe `LICENSE`).
