import Foundation
import Darwin

// Only these fields are edited; all other existing metadata is left to ExifTool.
enum Field: String, CaseIterable, Identifiable {
    case filename, date, make, model, lens, film, iso, aperture, shutter, focalLength
    case title, description, artist, copyright, latitude, longitude, place, city, region, country
    case rating, favorite

    var id: String { rawValue }
    var label: String {
        switch self {
        case .filename: return "Dateiname"
        case .date: return "Aufnahmedatum"
        case .make: return "Hersteller"
        case .model: return "Kamera"
        case .lens: return "Objektiv"
        case .film: return "Film"
        case .iso: return "ISO"
        case .aperture: return "Blende"
        case .shutter: return "Belichtungszeit"
        case .focalLength: return "Brennweite (mm)"
        case .title: return "Titel"
        case .description: return "Beschreibung"
        case .artist: return "Fotograf"
        case .copyright: return "Copyright"
        case .latitude: return "Breitengrad"
        case .longitude: return "Längengrad"
        case .place: return "Ort / Motiv"
        case .city: return "Stadt"
        case .region: return "Region"
        case .country: return "Land"
        case .rating: return "Sterne"
        case .favorite: return "Favorit"
        }
    }

    var tag: String? {
        switch self {
        case .date: return "EXIF:DateTimeOriginal"
        case .make: return "EXIF:Make"
        case .model: return "EXIF:Model"
        case .lens: return "EXIF:LensModel"
        case .iso: return "EXIF:ISO"
        case .aperture: return "EXIF:FNumber"
        case .shutter: return "EXIF:ExposureTime"
        case .focalLength: return "EXIF:FocalLength"
        case .title: return "XMP-dc:Title"
        case .description: return "XMP-dc:Description"
        case .artist: return "EXIF:Artist"
        case .copyright: return "EXIF:Copyright"
        case .place: return "XMP-iptcCore:Location"
        case .city: return "XMP-photoshop:City"
        case .region: return "XMP-photoshop:State"
        case .country: return "XMP-photoshop:Country"
        case .rating: return "XMP-xmp:Rating"
        case .filename, .film, .latitude, .longitude, .favorite: return nil
        }
    }

    var placeholder: String {
        switch self {
        case .date: return "JJJJ-MM-TT HH:mm:ss"
        case .make: return "z. B. Olympus"
        case .model: return "z. B. OM-1"
        case .lens: return "z. B. Zuiko 50 mm f/1.8"
        case .film: return "z. B. Kodak Gold 200"
        case .iso: return "400"
        case .aperture: return "2.8"
        case .shutter: return "1/125"
        case .focalLength: return "50"
        case .latitude: return "50.7753"
        case .longitude: return "7.1867"
        default: return ""
        }
    }
}

struct Metadata: Equatable {
    var values: [Field: String] = [:]
    subscript(_ field: Field) -> String {
        get { values[field] ?? "" }
        set { values[field] = newValue.isEmpty ? nil : newValue }
    }

    func changed(from original: Metadata, _ field: Field) -> Bool {
        self[field] != original[field]
    }

    var rating: Int { max(0, min(5, Int(self[.rating]) ?? 0)) }
    var isFavorite: Bool { self[.favorite] == "1" }

    var coordinates: (Double, Double)? {
        guard let lat = decimal(self[.latitude]), let lon = decimal(self[.longitude]),
              (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        return (lat, lon)
    }
}

struct Photo: Identifiable {
    let id: UUID
    var url: URL
    var original: Metadata
    var draft: Metadata
    var error: String? = nil
    var rawPartner: URL?
    var isRaw: Bool { PhotoFiles.isRaw(url) }
    var canRename: Bool { !isRaw && rawPartner == nil }
    var dirty: Bool { original != draft }

    static let reviewFields: [Field] = [.rating, .favorite]

    /// Save just the review fields, leaving draft date, filename, GPS and other
    /// metadata out of the automatic write.
    var reviewEdit: Photo {
        var review = self
        review.draft = original
        for field in Self.reviewFields { review.draft[field] = draft[field] }
        return review
    }

    init(id: UUID = UUID(), url: URL, metadata: Metadata) {
        self.id = id
        self.url = url
        self.rawPartner = PhotoFiles.isRaw(url) ? nil : PhotoFiles.partner(of: url)
        self.original = metadata
        self.draft = metadata
    }
}

struct MetadataError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func decimal(_ value: String) -> Double? {
    guard let number = Double(value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
    return number
}

func exifDate(_ text: String) -> String? {
    let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let formats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "yyyy:MM:dd HH:mm:ss"]
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.isLenient = false
    for format in formats {
        formatter.dateFormat = format
        if let date = formatter.date(from: input), formatter.string(from: date) == input {
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            return formatter.string(from: date)
        }
    }
    return nil
}

struct ExifTool {
    let script: URL
    let library: URL

    static var bundled: ExifTool {
        let root = Bundle.main.resourceURL!.appendingPathComponent("ExifTool", isDirectory: true)
        return ExifTool(script: root.appendingPathComponent("exiftool"), library: root.appendingPathComponent("lib", isDirectory: true))
    }

    func run(_ arguments: [String]) throws -> (Data, String, Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-I", library.path, script.path, "-config", "", "-charset", "filename=UTF8"] + arguments
        let stdout = Pipe()
        let errorURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath: errorURL.path, contents: nil) else {
            throw MetadataError("Temporäre Datei konnte nicht erstellt werden.")
        }
        defer { try? FileManager.default.removeItem(at: errorURL) }
        let errorFile = try FileHandle(forWritingTo: errorURL)
        defer { try? errorFile.close() }
        process.standardOutput = stdout
        process.standardError = errorFile
        try process.run()
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let errors = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
        return (data, errors.trimmingCharacters(in: .whitespacesAndNewlines), process.terminationStatus)
    }

    func read(_ urls: [URL], includeSidecars: Bool = true) throws -> [Photo] {
        // Amortize ExifTool startup while leaving room for the environment,
        // Perl arguments and the slightly longer XMP paths on macOS.
        var photos: [Photo] = []
        photos.reserveCapacity(urls.count)
        var start = 0
        var bytes = 0
        for (index, url) in urls.enumerated() {
            let size = url.path.utf8.count + 16
            if index - start == 800 || bytes + size > 96 * 1024 {
                photos.append(contentsOf: try readBatch(urls[start..<index], includeSidecars: includeSidecars))
                start = index
                bytes = 0
            }
            bytes += size
        }
        if start < urls.count {
            photos.append(contentsOf: try readBatch(urls[start...], includeSidecars: includeSidecars))
        }
        return photos
    }

    private func readBatch(_ urls: ArraySlice<URL>, includeSidecars: Bool) throws -> [Photo] {
        let arguments = ["-j", "-n", "-DateTimeOriginal", "-Make", "-Model", "-LensModel", "-ISO", "-FNumber", "-ExposureTime", "-FocalLength", "-Title", "-Description", "-Artist", "-Copyright", "-GPSLatitude", "-GPSLongitude", "-Location", "-City", "-State", "-Country", "-XMP-dc:Subject", "-XMP-xmp:Rating", "-Error"]
        let (data, error, status) = try run(arguments + urls.map(\.path))
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw MetadataError(error.isEmpty ? "Metadaten konnten nicht gelesen werden (Code \(status))." : error)
        }
        let byPath = Dictionary(rows.compactMap { row -> (String, [String: Any])? in
            guard let source = row["SourceFile"] as? String else { return nil }
            return (source, row)
        }, uniquingKeysWith: { first, _ in first })
        var sidecarRows: [String: [String: Any]] = [:]
        if includeSidecars {
            let sidecars = Dictionary(urls.compactMap { url -> (String, URL)? in
                guard let sidecar = existingSidecar(for: url) else { return nil }
                return (url.path, sidecar)
            }, uniquingKeysWith: { first, _ in first })
            if !sidecars.isEmpty {
                let (data, _, _) = try run(["-j", "-n", "-XMP-xmp:Rating", "-XMP-dc:Subject"] + Set(sidecars.values).map(\.path))
                if let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                    let bySidecar = Dictionary(rows.compactMap { row -> (String, [String: Any])? in
                        guard let path = row["SourceFile"] as? String else { return nil }
                        return (path, row)
                    }, uniquingKeysWith: { first, _ in first })
                    for (path, sidecar) in sidecars { sidecarRows[path] = bySidecar[sidecar.path] }
                }
            }
        }
        return urls.map { url in
            let row = byPath[url.path] ?? [:]
            var metadata = Metadata()
            metadata[.filename] = url.deletingPathExtension().lastPathComponent
            let keys: [Field: String] = [.date: "DateTimeOriginal", .make: "Make", .model: "Model", .lens: "LensModel", .iso: "ISO", .aperture: "FNumber", .shutter: "ExposureTime", .focalLength: "FocalLength", .title: "Title", .description: "Description", .artist: "Artist", .copyright: "Copyright", .latitude: "GPSLatitude", .longitude: "GPSLongitude", .place: "Location", .city: "City", .region: "State", .country: "Country", .rating: "Rating"]
            for (field, key) in keys {
                if let value = row[key] as? String { metadata[field] = value }
                else if let value = row[key] as? NSNumber { metadata[field] = value.stringValue }
            }
            if metadata[.date].count >= 10 {
                let value = metadata[.date]
                metadata[.date] = value.prefix(10).replacingOccurrences(of: ":", with: "-") + value.dropFirst(10)
            }
            if let exposure = decimal(metadata[.shutter]), exposure > 0, exposure < 1 {
                let denominator = (1 / exposure).rounded()
                if abs(exposure - 1 / denominator) < 0.00000001, denominator <= 100000 {
                    metadata[.shutter] = "1/\(Int(denominator))"
                }
            }
            let subjects = row["Subject"] as? [String] ?? (row["Subject"] as? String).map { [$0] } ?? []
            if let film = subjects.first(where: { $0.hasPrefix("Film: ") }) { metadata[.film] = String(film.dropFirst(6)) }
            if subjects.contains("Favorit") { metadata[.favorite] = "1" }
            if let sidecar = sidecarRows[url.path] {
                if let rating = sidecar["Rating"] as? NSNumber, (-1...5).contains(rating.intValue) {
                    metadata[.rating] = rating.stringValue
                }
                let tags = sidecar["Subject"] as? [String] ?? (sidecar["Subject"] as? String).map { [$0] } ?? []
                if tags.contains("Favorit") { metadata[.favorite] = "1" }
                else if PhotoFiles.isRaw(url) { metadata[.favorite] = "" }
            }
            var photo = Photo(url: url, metadata: metadata)
            if let readError = row["Error"] as? String { photo.error = readError }
            else if row.isEmpty { photo.error = error.isEmpty ? "Datei konnte nicht gelesen werden." : error }
            return photo
        }
    }

    private func exactSidecar(for url: URL) -> URL { url.appendingPathExtension("xmp") }
    private func stemSidecar(for url: URL) -> URL { url.deletingPathExtension().appendingPathExtension("xmp") }

    private func existingSidecar(for url: URL) -> URL? {
        let manager = FileManager.default
        for candidate in [exactSidecar(for: url), stemSidecar(for: url)] {
            if manager.fileExists(atPath: candidate.path) { return candidate }
            let uppercase = candidate.deletingPathExtension().appendingPathExtension("XMP")
            if manager.fileExists(atPath: uppercase.path) { return uppercase }
        }
        return nil
    }

    /// A conventional stem.xmp can be shared by a RAW/JPEG pair. Never change
    /// that shared file on behalf of only one member of the pair.
    private func writableSidecar(for url: URL) -> URL {
        let manager = FileManager.default
        let exact = exactSidecar(for: url)
        let exactUpper = exact.deletingPathExtension().appendingPathExtension("XMP")
        if manager.fileExists(atPath: exact.path) { return exact }
        if manager.fileExists(atPath: exactUpper.path) { return exactUpper }
        if PhotoFiles.hasSibling(url) { return exact }
        let stem = stemSidecar(for: url)
        let uppercase = stem.deletingPathExtension().appendingPathExtension("XMP")
        return manager.fileExists(atPath: uppercase.path) ? uppercase : stem
    }

    private func syncReviewSidecar(_ photo: Photo) throws {
        let manager = FileManager.default
        let sidecar = writableSidecar(for: photo.url)
        let stage = photo.url.deletingLastPathComponent().appendingPathComponent(".fotometadaten-\(UUID().uuidString).xmp")
        defer { try? manager.removeItem(at: stage) }
        let args: [String]
        if manager.fileExists(atPath: sidecar.path) {
            try manager.copyItem(at: sidecar, to: stage)
            let rating = photo.original[.rating].isEmpty ? "0" : photo.original[.rating]
            args = ["-overwrite_original", "-XMP-xmp:Rating=\(rating)", "-XMP-dc:Subject-=Favorit"] + (photo.original.isFavorite ? ["-XMP-dc:Subject+=Favorit"] : []) + [stage.path]
        } else if photo.isRaw {
            args = ["-o", stage.path, "-XMP-xmp:Rating=\(photo.original.rating)"] +
                (photo.original.isFavorite ? ["-XMP-dc:Subject+=Favorit"] : [])
        } else {
            // Keep the new companion focused on interoperable ratings, labels and tags.
            // GPS, dates and descriptions remain authoritative in the image itself.
            args = ["-o", stage.path, "-tagsFromFile", photo.url.path, "-XMP-xmp:Rating", "-XMP-xmp:Label", "-XMP-dc:Subject", photo.url.path]
        }
        let (output, error, status) = try run(args)
        guard status == 0, error.isEmpty, manager.fileExists(atPath: stage.path) else {
            throw MetadataError("XMP-Begleitdatei konnte nicht gespeichert werden. " + error + String(decoding: output, as: UTF8.self))
        }
        let result = stage.path.withCString { source in sidecar.path.withCString { target in Darwin.rename(source, target) } }
        if result != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    private func withSidecarRename(from source: URL, to destination: URL, operation: () throws -> Void) throws {
        let manager = FileManager.default
        let sidecar = writableSidecar(for: source)
        guard manager.fileExists(atPath: sidecar.path) else { try operation(); return }
        let target = writableSidecar(for: destination)
        guard !manager.fileExists(atPath: target.path) else { throw MetadataError("XMP-Dateiname bereits vorhanden: \(target.lastPathComponent)") }
        try manager.moveItem(at: sidecar, to: target)
        do { try operation() }
        catch { try? manager.moveItem(at: target, to: sidecar); throw error }
    }

    func destination(for photo: Photo) throws -> URL {
        let filename = photo.draft[.filename]
        guard !filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              filename != ".", filename != "..", !filename.contains("/"), !filename.contains(":"),
              !filename.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw MetadataError("Bitte einen gültigen Dateinamen eingeben.")
        }
        return photo.url.deletingLastPathComponent().appendingPathComponent(filename).appendingPathExtension(photo.url.pathExtension)
    }

    func arguments(for photo: Photo, forceReview: Bool = false) throws -> [String] {
        let draft = photo.draft
        let original = photo.original
        var arguments: [String] = []
        for field in Field.allCases where draft.changed(from: original, field) {
            guard field != .rating, let tag = field.tag else { continue }
            var value = draft[field]
            if !value.isEmpty {
                switch field {
                case .date:
                    guard let formatted = exifDate(value) else { throw MetadataError("Ungültiges Aufnahmedatum. Format: JJJJ-MM-TT HH:mm:ss.") }
                    value = formatted
                case .iso:
                    guard let number = Int(value), (1...65535).contains(number) else { throw MetadataError("ISO muss eine ganze Zahl zwischen 1 und 65535 sein.") }
                case .aperture, .focalLength:
                    guard let number = decimal(value), number > 0 else { throw MetadataError("\(field.label) muss eine positive Zahl sein.") }
                    value = String(number)
                case .shutter:
                    let parts = value.split(separator: "/", omittingEmptySubsequences: false)
                    if parts.count == 2, let numerator = decimal(String(parts[0])), let denominator = decimal(String(parts[1])), numerator > 0, denominator > 0 {
                        value = String(numerator / denominator)
                    } else if let number = decimal(value), number > 0 {
                        value = String(number)
                    } else { throw MetadataError("Belichtungszeit bitte als Zahl oder Bruch (z. B. 1/125) eingeben.") }
                default: break
                }
            }
            arguments.append("-\(tag)=\(value)")
        }
        if draft.changed(from: original, .film) {
            if !original[.film].isEmpty { arguments.append("-XMP-dc:Subject-=Film: \(original[.film])") }
            if !draft[.film].isEmpty { arguments.append("-XMP-dc:Subject+=Film: \(draft[.film])") }
        }
        if forceReview || draft.changed(from: original, .rating) {
            let rating = Int(draft[.rating]) ?? 0
            guard (-1...5).contains(rating) else { throw MetadataError("Die Bewertung muss zwischen 0 und 5 Sternen liegen.") }
            arguments.append("-XMP-xmp:Rating=\(rating)")
            if ["jpg", "jpeg", "jpe", "tif", "tiff"].contains(photo.url.pathExtension.lowercased()) {
                let percent = [0, 1, 25, 50, 75, 99]
                arguments += ["-IFD0:Rating=\(max(0, rating))", "-IFD0:RatingPercent=\(percent[max(0, rating)])"]
            }
        }
        if forceReview || draft.changed(from: original, .favorite) {
            arguments.append("-XMP-dc:Subject-=Favorit")
            if draft.isFavorite { arguments.append("-XMP-dc:Subject+=Favorit") }
        }
        if draft.changed(from: original, .latitude) || draft.changed(from: original, .longitude) {
            // GPS coordinates always form one pair, including when removing a location.
            let tags = ["GPS:GPSLatitude", "GPS:GPSLongitude", "GPS:GPSLatitudeRef", "GPS:GPSLongitudeRef", "XMP-exif:GPSLatitude", "XMP-exif:GPSLongitude"]
            if draft[.latitude].isEmpty && draft[.longitude].isEmpty {
                arguments += tags.map { "-\($0)=" }
            } else {
                guard let (latitude, longitude) = draft.coordinates else {
                    throw MetadataError("Bitte gültigen Breiten- und Längengrad eingeben (−90…90 / −180…180).")
                }
                arguments += ["-GPS:GPSLatitude=\(abs(latitude))", "-GPS:GPSLongitude=\(abs(longitude))", "-GPS:GPSLatitudeRef=\(latitude < 0 ? "S" : "N")", "-GPS:GPSLongitudeRef=\(longitude < 0 ? "W" : "E")", "-XMP-exif:GPSLatitude=", "-XMP-exif:GPSLongitude="]
            }
        }
        return arguments
    }

    func save(_ photo: Photo, backup: Bool, forceReview: Bool = false) throws -> Photo {
        if photo.isRaw {
            var saved = photo
            guard photo.draft == photo.reviewEdit.draft else {
                throw MetadataError("Für RAF sind nur Sterne und Favoriten verfügbar.")
            }
            if photo.dirty || forceReview {
                saved.original = photo.draft
                try syncReviewSidecar(saved)
                saved.error = nil
            }
            return saved
        }
        var remaining = photo
        let review = photo.reviewEdit
        if review.dirty || forceReview {
            let saved = try saveImage(review, backup: backup, forceReview: true)
            try syncReviewSidecar(saved)
            for field in Photo.reviewFields {
                remaining.original[field] = saved.original[field]
                remaining.draft[field] = saved.original[field]
            }
        }
        return try saveImage(remaining, backup: backup)
    }

    private func saveImage(_ photo: Photo, backup: Bool, forceReview: Bool = false) throws -> Photo {
        guard photo.dirty || forceReview else { return photo }
        let fileManager = FileManager.default
        let destination = try destination(for: photo)
        let renamed = destination.path != photo.url.path
        if renamed && (photo.rawPartner != nil || PhotoFiles.partner(of: photo.url) != nil || PhotoFiles.partner(of: destination) != nil) {
            throw MetadataError("Umbenennen ist für JPEG-RAF-Paare derzeit deaktiviert.")
        }
        if renamed && fileManager.fileExists(atPath: destination.path) {
            throw MetadataError("Dateiname bereits vorhanden: \(destination.lastPathComponent)")
        }
        let arguments = try arguments(for: photo, forceReview: forceReview)
        if arguments.isEmpty {
            if renamed { try withSidecarRename(from: photo.url, to: destination) { try fileManager.moveItem(at: photo.url, to: destination) } }
            var saved = photo
            saved.url = destination
            saved.original = photo.draft
            saved.error = nil
            return saved
        }

        // Work on a sibling copy first. An ExifTool failure cannot alter the source.
        let stage = photo.url.deletingLastPathComponent()
            .appendingPathComponent(".fotometadaten-\(UUID().uuidString)")
            .appendingPathExtension(photo.url.pathExtension)
        try fileManager.copyItem(at: photo.url, to: stage)
        defer { try? fileManager.removeItem(at: stage) }
        let (output, error, status) = try run(["-overwrite_original_in_place"] + arguments + [stage.path])
        let report = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard status == 0, error.isEmpty else {
            throw MetadataError([error, report].filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        guard let fresh = try read([stage], includeSidecars: false).first, fresh.error == nil else {
            throw MetadataError("Die bearbeitete Datei konnte nicht überprüft werden.")
        }

        // Keep the first original backup, so later metadata edits do not replace it.
        // The backup filename is deliberately excluded from supported image extensions.
        let backupURL = URL(fileURLWithPath: photo.url.path + "_original")
        var createdBackup = false
        if backup && !fileManager.fileExists(atPath: backupURL.path) {
            try fileManager.copyItem(at: photo.url, to: backupURL)
            createdBackup = true
        }
        do {
            if renamed {
                try withSidecarRename(from: photo.url, to: destination) {
                    try fileManager.moveItem(at: stage, to: destination)
                    do { try fileManager.removeItem(at: photo.url) }
                    catch {
                        try? fileManager.removeItem(at: destination)
                        throw error
                    }
                }
            } else {
                // POSIX rename atomically replaces a file on the same volume.
                let result = stage.path.withCString { source in
                    photo.url.path.withCString { target in Darwin.rename(source, target) }
                }
                if result != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            }
        } catch {
            if createdBackup { try? fileManager.removeItem(at: backupURL) }
            throw error
        }
        var metadata = fresh.original
        metadata[.filename] = destination.deletingPathExtension().lastPathComponent
        // Unchanged review values may have been read from a companion XMP file.
        // Saving a date or location must not silently revert that visible rating.
        if !forceReview {
            for field in Photo.reviewFields where !photo.draft.changed(from: photo.original, field) {
                metadata[field] = photo.draft[field]
            }
        }
        return Photo(id: photo.id, url: destination, metadata: metadata)
    }
}
