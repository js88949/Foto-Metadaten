# Foto-Metadaten

Eine native macOS-App zum Sichten, Vergleichen und Bearbeiten von Fotos und ihren Metadaten. Entwickelt mit SwiftUI, MapKit und ImageIO sowie ExifTool zum verlustfreien Bearbeiten der Bildmetadaten.

## Funktionen

- Ordnerbrowser mit Bildraster und Einzelbildansicht mit Filmstreifen.
- Mehrfachauswahl mit Shift und Cmd, Suche, Sortierung und Bewertungsfilter.
- Vergleich von zwei bis vier Fotos mit synchronisiertem Zoom und Bildausschnitt.
- Standortsuche über Apple Karten, manuelles Setzen eines Pins und Übertragung auf die Auswahl.
- Bearbeitung von Aufnahmedatum, Kameradaten, Film, Objektiv, Beschreibung und Dateinamen.
- Automatisch gespeicherte Sternbewertungen und Favoriten, auch in XMP-Begleitdateien.
- Auflösungsabhängige Vorschauen, Bildcache und begrenzte parallele Bilddekodierung.
- Optionale Sicherung der Originaldateien vor Metadatenänderungen.

## Voraussetzungen

- Mac mit Apple Silicon (arm64), macOS 14 oder neuer.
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

Das Build-Skript kompiliert die App mit `swiftc`, erstellt das App-Paket und bündelt ExifTool inklusive der benötigten Perl-Module. Danach wird die App lokal ad-hoc signiert. Auf dem Ziel-Mac ist keine separate Homebrew-Installation nötig, um das fertige App-Paket zu starten.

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
| `Sources/PhotoImage.swift` | Bilddekodierung, Cache und Vorschauen |
| `Sources/PhotoStore.swift` | Foto-, Auswahl- und Bearbeitungszustand, Speichervorgänge |
| `Sources/Metadata.swift` | Metadatenmodell, ExifTool und XMP-Begleitdateien |
| `Tests/` | Regressionstests |
| `Tools/` | App-Icon-Erzeugung |
| `build-app.sh` | Build des macOS-App-Pakets |
| `run-tests.sh` | Build und Ausführung der Tests |

## Hinweise für Mitwirkende

Der Stand entspricht Version 1.2.3. JPEG, TIFF, PNG, HEIC/HEIF und WebP werden unterstützt. Die Übernahme externer Bewertungen in ON1 wurde noch nicht vollständig in ON1 verifiziert. Native `.on1`-Begleitdateien werden derzeit nicht verändert.

Änderungen an Metadaten sollen ohne erneute Komprimierung der Bilddaten erfolgen. Insbesondere beim Schreiben von Bewertungen und XMP sind bereits vorhandene, fremde Metadaten zu erhalten. Bitte neue Änderungen zunächst mit Kopien oder künstlichen Testbildern prüfen.

`build/` enthält generierte Dateien und wird über `.gitignore` vom Repository ausgeschlossen. ExifTool ist eine externe Abhängigkeit und wird beim Build bezogen. Die Lizenzinformationen von ExifTool liegen im gebauten App-Paket unter `Contents/Resources/ExifTool/README`. Der eigene Quellcode steht unter der MIT-Lizenz (siehe `LICENSE`).
