import AppKit
import Foundation

extension PhotoStore {
    func copyFiles(_ files: [URL]) {
        guard !busy, !files.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        if board.writeObjects(files.flatMap(PhotoFiles.group).map { $0 as NSURL }) {
            status = "\(files.count) Fotos in der Zwischenablage"
        } else {
            alert = "Die Fotos konnten nicht in die Zwischenablage kopiert werden."
        }
    }

    func pasteFiles(into folder: URL, move: Bool = false) {
        guard !busy else { return }
        let objects = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        let files = (objects ?? []).compactMap { $0 as? URL }.filter { PhotoFiles.supported.contains($0.pathExtension.lowercased()) }
        guard !files.isEmpty else { alert = "Die Zwischenablage enthält keine unterstützten Fotodateien."; return }
        transfer(PhotoFiles.compact(files), into: folder, move: move)
    }

    func chooseDestination(_ files: [URL], move: Bool = false) {
        guard !busy, !files.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = activeFolder ?? files.first?.deletingLastPathComponent()
        panel.prompt = move ? "Hierher verschieben" : "Hierher kopieren"
        panel.message = "\(files.count) Fotos · Vorhandene Dateien werden übersprungen."
        if panel.runModal() == .OK, let folder = panel.url {
            transfer(files, into: folder, move: move)
        }
    }

    func newFolder(in parent: URL) {
        guard !busy else { return }
        let dialog = NSAlert()
        dialog.messageText = "Neuer Unterordner in \(parent.lastPathComponent)"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.placeholderString = "Ordnername"
        dialog.accessoryView = input
        dialog.addButton(withTitle: "Erstellen")
        dialog.addButton(withTitle: "Abbrechen")
        dialog.window.initialFirstResponder = input
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":") else {
            alert = "Bitte einen gültigen Ordnernamen eingeben."
            return
        }
        let folder = parent.appendingPathComponent(name, isDirectory: true)
        do {
            guard !FileManager.default.fileExists(atPath: folder.path) else {
                alert = "Dieser Name ist bereits vergeben."
                return
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            readChildren(of: parent, refresh: true)
            browseFolder(folder)
        } catch { alert = error.localizedDescription }
    }

    func transferSelection(into folder: URL, move: Bool) {
        transfer(selectedPhotos.map(\.url), into: folder, move: move)
    }

    private func transfer(_ files: [URL], into folder: URL, move: Bool) {
        guard !busy, !files.isEmpty else { return }
        busy = true
        status = move ? "Fotos werden verschoben …" : "Fotos werden kopiert …"
        Task {
            _ = await waitForReviews()
            let sourcePaths = Set(files.map(\.path))
            let targetPaths = Set(files.map { folder.appendingPathComponent($0.lastPathComponent).path })
            let drafts = Set(photos.filter { photo in
                photo.dirty && (sourcePaths.contains(photo.url.path) || targetPaths.contains(photo.url.path))
            }.map { $0.url.path })
            let tool = exifTool
            let (completed, errors) = await Task.detached(priority: .userInitiated) {
                var results: [(URL, URL)] = []
                var failures: [String] = []
                for file in files {
                    guard !drafts.contains(file.path), !drafts.contains(folder.appendingPathComponent(file.lastPathComponent).path) else {
                        failures.append("\(file.lastPathComponent) – bitte zuerst die Änderungen speichern.")
                        continue
                    }
                    do {
                        let target = try PhotoFiles.transfer(file, to: folder, move: move)
                        results.append((file, target))
                    } catch { failures.append("\(file.lastPathComponent) – \(error.localizedDescription)") }
                }
                return (results, failures)
            }.value
            if !completed.isEmpty {
                let targets = Set(completed.map { $0.1.path })
                var updated = photos.filter { !targets.contains($0.url.path) }
                let indices = Dictionary(uniqueKeysWithValues: updated.enumerated().map { ($0.element.url.path, $0.offset) })
                var external: [URL] = []
                var scores = finalScores
                for (file, target) in completed {
                    if let index = indices[file.path] {
                        if move {
                            updated[index].url = target
                            updated[index].rawPartner = PhotoFiles.isRaw(target) ? nil : PhotoFiles.partner(of: target)
                        }
                        else { updated.append(Photo(url: target, metadata: updated[index].original)) }
                    } else { external.append(target) }
                    scores[target.path] = scores[file.path]
                    if move { scores.removeValue(forKey: file.path) }
                }
                if !external.isEmpty {
                    let added = await Task.detached { try? tool.read(external) }.value
                    if let added { updated.append(contentsOf: added) }
                    else { alert = "Die Fotos wurden kopiert. Bitte den Zielordner erneut öffnen, um die Daten einzulesen." }
                }
                finalScores = scores
                photos = updated
                registerFolder(folder)
                readChildren(of: folder.deletingLastPathComponent(), refresh: true)
                reconcileCurrentFolder()
            }
            status = "\(completed.count) \(move ? "verschoben" : "kopiert") · \(errors.count) übersprungen"
            if !errors.isEmpty {
                alert = status + "\n\n" + errors.prefix(8).joined(separator: "\n")
            }
            busy = false
        }
    }
}
