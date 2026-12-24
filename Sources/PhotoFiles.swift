import Foundation

/// Files belonging to one image travel together. A shared RAW/JPEG sidecar
/// stays with the other file and is copied under an unambiguous name.
struct PhotoFiles {
    static let supported = Set(["jpg", "jpeg", "jpe", "tif", "tiff", "png", "heic", "heif", "webp"])
    private static let imageTypes = supported.union(["raf", "cr2", "cr3", "nef", "nrw", "arw", "dng", "orf", "rw2", "pef", "srw", "raw", "rwl"])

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
        let target = folder.appendingPathComponent(source.lastPathComponent)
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
        if let xmp = companions(of: source, extension: "xmp").first(where: { manager.fileExists(atPath: $0.path) }) {
            let exact = xmp.deletingPathExtension().lastPathComponent == source.lastPathComponent
            let shared = !exact && hasSibling(source)
            let base = exact || shared || hasSibling(target) ? target : target.deletingPathExtension()
            tasks.append((xmp, base.appendingPathExtension("xmp"), move && !shared))
        }
        if let on1 = companions(of: source, extension: "on1").first(where: { manager.fileExists(atPath: $0.path) }) {
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: on1)) as? [String: Any]
            let entries = json?["photos"] as? [String: [String: Any]]
            guard entries?.count == 1, let name = entries?.values.first?["name"] as? String,
                  name == source.lastPathComponent, !hasSibling(target) else {
                throw TransferError("Die ON1-Datei ist mehreren oder anderen Bildern zugeordnet.")
            }
            tasks.append((on1, folder.appendingPathComponent(on1.lastPathComponent), move))
        }
        if move && manager.fileExists(atPath: backup.path) { tasks.append((backup, targetBackup, true)) }
        tasks.append((source, target, move))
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
}
