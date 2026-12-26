import Foundation

/// Files belonging to one image travel together. A shared RAW/JPEG sidecar
/// stays with the other file and is copied under an unambiguous name.
struct PhotoFiles {
    static let supported = Set(["jpg", "jpeg", "jpe", "tif", "tiff", "png", "heic", "heif", "webp", "raf"])
    private static let imageTypes = supported.union(["cr2", "cr3", "nef", "nrw", "arw", "dng", "orf", "rw2", "pef", "srw", "raw", "rwl"])

    static func isRaw(_ url: URL) -> Bool { url.pathExtension.lowercased() == "raf" }
    private static let jpegExtensions = ["jpg", "jpeg", "jpe"]
    static func isJPEG(_ url: URL) -> Bool { jpegExtensions.contains(url.pathExtension.lowercased()) }

    static func partner(of url: URL) -> URL? {
        guard isRaw(url) || isJPEG(url) else { return nil }
        let base = url.deletingPathExtension()
        for suffix in isRaw(url) ? jpegExtensions : ["raf"] {
            for spelling in [suffix.uppercased(), suffix] {
                let candidate = base.appendingPathExtension(spelling)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return (try? candidate.resourceValues(forKeys: [.nameKey]).name).map {
                        candidate.deletingLastPathComponent().appendingPathComponent($0)
                    } ?? candidate
                }
            }
        }
        return nil
    }

    static func compact(_ urls: [URL]) -> [URL] {
        let paths = Set(urls.map(\.path))
        return urls.filter { url in
            guard isRaw(url), let jpeg = partner(of: url) else { return true }
            return !paths.contains(jpeg.path)
        }
    }

    static func group(_ url: URL) -> [URL] {
        guard let other = partner(of: url) else { return [url] }
        return isRaw(url) ? [other, url] : [url, other]
    }

    struct TransferError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static func companions(of file: URL, extension ext: String) -> [URL] {
        let stem = file.deletingPathExtension()
        return [file, stem].flatMap { base in
            [base.appendingPathExtension(ext), base.appendingPathExtension(ext.uppercased())]
        }
    }

    static func hasSibling(_ file: URL) -> Bool {
        let base = file.deletingPathExtension()
        let current = file.pathExtension.lowercased()
        return imageTypes.contains { ext in
            guard ext != current else { return false }
            return FileManager.default.fileExists(atPath: base.appendingPathExtension(ext).path) ||
                FileManager.default.fileExists(atPath: base.appendingPathExtension(ext.uppercased()).path)
        }
    }

    static func transfer(_ source: URL, to folder: URL, move: Bool) throws -> URL {
        let manager = FileManager.default
        let files = group(source)
        let target = folder.appendingPathComponent(source.lastPathComponent)
        var tasks: [(from: URL, to: URL, move: Bool)] = []
        var included = Set<String>()
        for file in files {
            let destination = folder.appendingPathComponent(file.lastPathComponent)
            for task in try plan(file, target: destination, move: move, paired: files.count > 1) {
                if included.insert(task.from.path).inserted { tasks.append(task) }
            }
        }
        var finished: [(from: URL, to: URL, move: Bool)] = []
        do {
            for task in tasks {
                if task.move { try manager.moveItem(at: task.from, to: task.to) }
                else { try manager.copyItem(at: task.from, to: task.to) }
                finished.append(task)
            }
        } catch {
            for task in finished.reversed() {
                do {
                    if task.move { try manager.moveItem(at: task.to, to: task.from) }
                    else { try manager.removeItem(at: task.to) }
                } catch { throw TransferError("Rücknahme fehlgeschlagen: \(task.to.path) – \(error.localizedDescription)") }
            }
            throw error
        }
        return target
    }

    private static func plan(_ source: URL, target: URL, move: Bool, paired: Bool) throws -> [(from: URL, to: URL, move: Bool)] {
        let manager = FileManager.default
        let folder = target.deletingLastPathComponent()
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard supported.contains(source.pathExtension.lowercased()),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            throw TransferError("Keine unterstützte Bilddatei.")
        }
        guard target.path != source.path else { throw TransferError("Das Foto liegt bereits im Zielordner.") }
        let backup = URL(fileURLWithPath: source.path + "_original")
        let targetBackup = URL(fileURLWithPath: target.path + "_original")
        let reserved = [target, targetBackup] + companions(of: target, extension: "xmp") + companions(of: target, extension: "on1")
        if let collision = reserved.first(where: { manager.fileExists(atPath: $0.path) }) {
            throw TransferError("Bereits vorhanden: \(collision.lastPathComponent)")
        }
        var tasks: [(from: URL, to: URL, move: Bool)] = []
        let xmpFiles = companions(of: source, extension: "xmp")
        var seenXMP = Set<String>()
        for xmp in xmpFiles where manager.fileExists(atPath: xmp.path) {
            guard seenXMP.insert(xmp.path.lowercased()).inserted else { continue }
            let exact = xmp.deletingPathExtension().lastPathComponent == source.lastPathComponent
            if paired && !exact {
                tasks.append((xmp, folder.appendingPathComponent(xmp.lastPathComponent), move))
                continue
            }
            let shared = !exact && hasSibling(source)
            let base = exact || shared || hasSibling(target) ? target : target.deletingPathExtension()
            tasks.append((xmp, base.appendingPathExtension("xmp"), move && !shared))
        }
        let rapid = source.appendingPathExtension("rrdata")
        if manager.fileExists(atPath: rapid.path) {
            tasks.append((rapid, target.appendingPathExtension("rrdata"), move))
        }
        if let on1 = companions(of: source, extension: "on1").first(where: { manager.fileExists(atPath: $0.path) }) {
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: on1)) as? [String: Any]
            let entries = json?["photos"] as? [String: [String: Any]]
            let names = Set((entries?.values.compactMap { $0["name"] as? String }) ?? [])
            let allowed = Set(group(source).map(\.lastPathComponent))
            guard !names.isEmpty, names.count == entries?.count, names.isSubset(of: allowed), !hasSibling(target) else {
                throw TransferError("Die ON1-Datei ist mehreren oder anderen Bildern zugeordnet.")
            }
            tasks.append((on1, folder.appendingPathComponent(on1.lastPathComponent), move))
        }
        if move && manager.fileExists(atPath: backup.path) { tasks.append((backup, targetBackup, true)) }
        tasks.append((source, target, move))
        return tasks
    }
}
