import AppKit
import Foundation
import SwiftUI
import ImageIO

struct MetadataClipboard {
    let sourceName: String
    let values: [Field: String]
}

private struct PasteChange {
    let id: UUID
    let field: Field
    let before: String
    let after: String
}

@MainActor final class PhotoStore: ObservableObject {
    @Published var photos: [Photo] = [] {
        didSet {
            photoRevision &+= 1
            cachedIndices = nil
            cachedDirtyCount = nil
        }
    }
    private var cachedIndices: [UUID: Int]?
    private var cachedDirtyCount: Int?

    private var indicesByID: [UUID: Int] {
        if let cachedIndices { return cachedIndices }
        let indices = Dictionary(uniqueKeysWithValues: photos.enumerated().map { ($0.element.id, $0.offset) })
        cachedIndices = indices
        return indices
    }
    private(set) var photoRevision = 0
    @Published private(set) var imageRevision = 0
    @Published private(set) var reviewSaving = false
    private var pendingReviews: Set<UUID> = []
    private var forcedReviews: Set<UUID> = []
    private var reviewTask: Task<Void, Never>?
    private var inFlightReview: UUID?
    private var failedReviews: Set<UUID> = []
    let exifTool: ExifTool
    @Published private(set) var finalRound: FinalRound?
    private static let scoresKey = "FotoMetadaten.FinalScores"
    var finalScores = UserDefaults.standard.dictionary(forKey: PhotoStore.scoresKey) as? [String: Int] ?? [:] {
        didSet { UserDefaults.standard.set(finalScores, forKey: Self.scoresKey) }
    }

    func startFinal(_ candidates: [Photo], highestOnly: Bool) {
        let round = FinalRound(candidates: candidates.map { ($0.id, $0.draft.rating, finalScores[$0.url.path] ?? 0) }, highestOnly: highestOnly)
        guard !round.members.isEmpty else { return }
        finalRound = round
        gallerySelection = GallerySelection()
        reconcileSelection(order: candidates.filter { round.members.contains($0.id) }.map(\.id))
    }

    func endFinal() { finalRound = nil }

    func displayedRating(_ photo: Photo) -> Int {
        guard let finalRound else { return photo.draft.rating }
        return finalRound.scores[photo.id] ?? 0
    }

    func rate(_ stars: Int, for ids: Set<UUID>) {
        guard !busy else { return }
        guard var round = finalRound else { setRating(stars, for: ids); return }
        round.rate(stars, ids: ids)
        guard round != finalRound else { return }
        var scores = finalScores
        for photo in photos where ids.contains(photo.id) && round.members.contains(photo.id) {
            scores[photo.url.path] = round.scores[photo.id]
        }
        finalScores = scores
        finalRound = round
        status = "Finalwertung lokal gespeichert"
    }

    init(exifTool: ExifTool = .bundled) { self.exifTool = exifTool }
    @Published private(set) var gallerySelection = GallerySelection() {
        didSet { if oldValue.ids != gallerySelection.ids { editSelected = false } }
    }
    @Published var editSelected = false
    @Published private(set) var folderRoots: [URL] = []
    @Published private(set) var activeFolder: URL?
    @Published private(set) var folderChildren: [String: [URL]] = [:]
    @Published var includeSubfolders = false
    private var readingFolders: Set<String> = []
    @Published var busy = false
    @Published var status = "Bereit"
    @Published var alert: String?
    @Published var backup = true
    @Published private(set) var clipboard: MetadataClipboard?
    @Published private var lastPaste: [PasteChange] = []
    @Published var confirmSaveAll = false
    @Published private(set) var pendingSaveIDs: Set<UUID>? = nil

    var selection: UUID? {
        get { gallerySelection.active }
        set {
            if let newValue { gallerySelection.select(newValue, in: photos.map(\.id)) }
            else { gallerySelection = GallerySelection() }
        }
    }
    var selectedIDs: Set<UUID> { gallerySelection.ids }
    var selectedPhotos: [Photo] {
        selectedIDs.compactMap { indicesByID[$0] }.sorted().map { photos[$0] }
    }
    var selectedDirtyCount: Int { selectedPhotos.filter { hasUnsavedChanges($0) }.count }
    var folderPhotos: [Photo] {
        guard let activeFolder else { return photos }
        let parent = activeFolder.path
        return photos.filter {
            let path = $0.url.deletingLastPathComponent().path
            return path == parent || (includeSubfolders && path.hasPrefix(parent + "/"))
        }
    }

    func selectPhoto(_ id: UUID, order: [UUID], extending: Bool = false, toggling: Bool = false) {
        var next = gallerySelection
        next.select(id, in: order, extending: extending, toggling: toggling)
        if next != gallerySelection { gallerySelection = next }
    }
    func selectAll(order: [UUID]) { gallerySelection.selectAll(in: order) }
    func reconcileSelection(order: [UUID]) {
        var next = gallerySelection
        next.reconcile(with: order, selectFirst: true)
        if next != gallerySelection { gallerySelection = next }
    }

    func reconcileCurrentFolder() {
        let visible = finalRound.map { round in photos.filter { round.members.contains($0.id) } } ?? folderPhotos
        reconcileSelection(order: visible.map(\.id))
    }

    var canUndoPaste: Bool { !lastPaste.isEmpty }

    var current: Photo? {
        guard let selection, let index = indicesByID[selection] else { return nil }
        return photos[index]
    }
    /// Pending automatic writes are invisible to the manual save controls.
    /// Keep other edits and failed writes visible until they are saved.
    func hasUnsavedChanges(_ photo: Photo) -> Bool {
        guard photo.dirty else { return false }
        guard pendingReviews.contains(photo.id) || inFlightReview == photo.id else { return true }
        return photo.draft != photo.reviewEdit.draft
    }

    var dirtyCount: Int {
        if let cachedDirtyCount { return cachedDirtyCount }
        let count = photos.reduce(0) { $0 + (hasUnsavedChanges($1) ? 1 : 0) }
        cachedDirtyCount = count
        return count
    }

    func update(_ id: UUID, _ field: Field, _ value: String) {
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return }
        var updated = photos[index]
        updated.draft[field] = value
        updated.error = nil
        photos[index] = updated
        lastPaste.removeAll { $0.id == id && $0.field == field }
    }

    func update(_ id: UUID, values: [Field: String]) {
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return }
        var updated = photos[index]
        for (field, value) in values { updated.draft[field] = value }
        updated.error = nil
        photos[index] = updated
        lastPaste.removeAll { $0.id == id && values.keys.contains($0.field) }
    }

    func inspectorValue(_ id: UUID, _ field: Field) -> String {
        if isMixed(field) { return "" }
        guard let index = indicesByID[id] else { return "" }
        return photos[index].draft[field]
    }

    func isMixed(_ field: Field) -> Bool {
        editSelected && field != .filename && Set(selectedPhotos.map { $0.draft[field] }).count > 1
    }

    func updateFromInspector(_ id: UUID, values: [Field: String]) {
        guard !busy else { return }
        let ids = editSelected && selectedIDs.contains(id) ? selectedIDs : [id]
        if ids.count == 1 { update(id, values: values); return }
        let applicable = values.filter { $0.key != .filename }
        var updated = photos
        for index in updated.indices where ids.contains(updated[index].id) {
            guard !updated[index].isRaw else { continue }
            for (field, value) in applicable { updated[index].draft[field] = value }
            updated[index].error = nil
        }
        photos = updated
        lastPaste.removeAll { ids.contains($0.id) && applicable.keys.contains($0.field) }
    }

    func reset(_ id: UUID) {
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return }
        var updated = photos[index]
        updated.draft = resetDraft(for: updated)
        updated.error = nil
        photos[index] = updated
        if !pendingReviews.contains(id) && inFlightReview != id { failedReviews.remove(id) }
        lastPaste.removeAll { $0.id == id }
    }

    func resetAll() {
        guard !busy else { return }
        photos = photos.map { photo in
            var updated = photo
            updated.draft = resetDraft(for: photo)
            updated.error = nil
            return updated
        }
        failedReviews = failedReviews.filter { pendingReviews.contains($0) || inFlightReview == $0 }
        lastPaste = []
        status = "Ungespeicherte Änderungen verworfen"
    }

    private func resetDraft(for photo: Photo) -> Metadata {
        var draft = photo.original
        if pendingReviews.contains(photo.id) || inFlightReview == photo.id {
            for field in Photo.reviewFields { draft[field] = photo.draft[field] }
        }
        return draft
    }

    /// A short delay groups repeated changes before any disk write. All review
    /// writes are serialized with each other and with regular metadata saves.
    func synchronizeReviews(_ ids: Set<UUID>) {
        guard !busy else { return }
        queueReviews(ids, force: true)
    }

    private func queueReviews(_ ids: Set<UUID>, force: Bool = false) {
        guard !ids.isEmpty else { return }
        pendingReviews.formUnion(ids)
        cachedDirtyCount = nil
        if force { forcedReviews.formUnion(ids) }
        guard reviewTask == nil else { return }
        reviewSaving = true
        reviewTask = Task { await flushReviews() }
    }

    private func flushReviews() async {
        try? await Task.sleep(nanoseconds: 200_000_000)
        var failures: [UUID: String] = [:]
        while let id = pendingReviews.first {
            pendingReviews.remove(id)
            let force = forcedReviews.remove(id) != nil
            guard let photo = photos.first(where: { $0.id == id }) else { continue }
            let review = photo.reviewEdit
            guard review.dirty || force else { continue }
            inFlightReview = id
            let backup = self.backup
            let tool = exifTool
            do {
                let saved = try await Task.detached(priority: .utility) { try tool.save(review, backup: backup, forceReview: force) }.value
                if let index = photos.firstIndex(where: { $0.id == id }) {
                    var current = photos[index]
                    for field in Photo.reviewFields {
                        // A newer star click might have arrived while this write was in progress.
                        if current.draft[field] == review.draft[field] { current.draft[field] = saved.original[field] }
                        current.original[field] = saved.original[field]
                    }
                    if failedReviews.contains(id) { current.error = nil }
                    photos[index] = current
                }
                failedReviews.remove(id)
                failures.removeValue(forKey: id)
            } catch {
                failedReviews.insert(id)
                if let index = photos.firstIndex(where: { $0.id == id }) { photos[index].error = error.localizedDescription }
                failures[id] = "\(photo.url.lastPathComponent) – \(error.localizedDescription)"
            }
            inFlightReview = nil
        }
        reviewSaving = false
        reviewTask = nil
        if !failures.isEmpty { alert = failures.values.sorted().prefix(8).joined(separator: "\n\n") }
        if !busy && !failures.isEmpty { status = "Bewertungen konnten nicht vollständig gespeichert werden" }
    }

    func waitForReviews() async -> Bool {
        if let reviewTask { await reviewTask.value }
        return failedReviews.isEmpty
    }

    func requestSaveAll() {
        guard !busy else { return }
        pendingSaveIDs = nil
        if dirtyCount > 1 { confirmSaveAll = true }
        else { save() }
    }

    func requestSaveSelection() { requestSavePhotos(selectedIDs) }

    func requestSavePhotos(_ targetIDs: Set<UUID>) {
        guard !busy else { return }
        let ids = Set(photos.filter { targetIDs.contains($0.id) && hasUnsavedChanges($0) }.map(\.id))
        guard !ids.isEmpty else { return }
        pendingSaveIDs = ids
        if ids.count > 1 { confirmSaveAll = true }
        else { save(ids: ids) }
    }

    var pendingSaveCount: Int { pendingSaveIDs?.count ?? dirtyCount }
    func confirmSave() { save(ids: pendingSaveIDs); pendingSaveIDs = nil }

    func chooseFiles(folder: Bool = false) {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = !folder
        panel.canChooseDirectories = folder
        panel.allowsMultipleSelection = true
        panel.prompt = folder ? "Öffnen" : "Hinzufügen"
        panel.message = folder ? "Wähle die Ordner, die du im Dateibrowser öffnen möchtest." : "JPEG-, RAF-, TIFF-, PNG-, HEIC- oder WebP-Fotos auswählen."
        if panel.runModal() == .OK { load(panel.urls) }
    }

    func registerFolder(_ url: URL) {
        guard !folderRoots.contains(where: { url.path == $0.path || url.path.hasPrefix($0.path + "/") }) else { return }
        folderRoots.append(url)
        folderRoots.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func readChildren(of folder: URL, refresh: Bool = false) {
        let key = folder.path
        guard (refresh || folderChildren[key] == nil), readingFolders.insert(key).inserted else { return }
        Task {
            let children = await Task.detached(priority: .utility) {
                let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles])) ?? []
                return urls.filter {
                    guard let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
                    return values.isDirectory == true && values.isPackage != true
                }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            }.value
            folderChildren[key] = children
            readingFolders.remove(key)
        }
    }

    func showLoadedPhotos() {
        guard !busy else { return }
        endFinal()
        activeFolder = nil
        gallerySelection = GallerySelection()
        reconcileSelection(order: photos.map(\.id))
    }

    func browseFolder(_ rawURL: URL) {
        guard !busy else { return }
        let url = rawURL.standardizedFileURL.resolvingSymlinksInPath()
        endFinal()
        activeFolder = url
        gallerySelection = GallerySelection()
        readChildren(of: url)
        importPhotos([url], recursive: includeSubfolders)
    }

    var canRefreshFolder: Bool { activeFolder != nil && !busy && finalRound == nil }

    func refreshFolder() {
        guard canRefreshFolder, let folder = activeFolder else { return }
        if let reviewTask {
            busy = true
            Task {
                await reviewTask.value
                busy = false
                refreshFolder()
            }
            return
        }
        readChildren(of: folder, refresh: true)
        importPhotos([folder], recursive: includeSubfolders, refreshExisting: true)
    }

    func setIncludeSubfolders(_ value: Bool) {
        guard !busy else { return }
        endFinal()
        includeSubfolders = value
        if value, let folder = activeFolder { importPhotos([folder], recursive: true) }
    }

    func load(_ inputs: [URL]) {
        guard !busy else { return }
        endFinal()
        let urls = inputs.map { $0.standardizedFileURL.resolvingSymlinksInPath() }
        let directories = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        let files = urls.filter { !directories.contains($0) }
        for folder in directories { registerFolder(folder) }
        for file in files { registerFolder(file.deletingLastPathComponent()) }
        if let first = directories.first, files.isEmpty {
            browseFolder(first)
        } else {
            activeFolder = nil
            gallerySelection = GallerySelection()
            importPhotos(files + directories, recursive: includeSubfolders)
        }
    }

    private func importPhotos(_ inputs: [URL], recursive: Bool, refreshExisting: Bool = false) {
        guard !busy else { return }
        busy = true
        status = "Fotos werden gelesen …"
        let existing = Set(photos.map { $0.url.path })
        let tool = exifTool
        Task {
            do {
                let (result, partners) = try await Task.detached(priority: .userInitiated) {
                    var paths = Set<String>()
                    var urls: [URL] = []
                    let manager = FileManager.default
                    func add(_ url: URL) {
                        let url = url.standardizedFileURL.resolvingSymlinksInPath()
                        guard PhotoFiles.supported.contains(url.pathExtension.lowercased()),
                              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                              paths.insert(url.path).inserted else { return }
                        urls.append(url)
                    }
                    for input in inputs {
                        if (try? input.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                            if recursive {
                                if let walker = manager.enumerator(at: input, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                                    while let file = walker.nextObject() as? URL { add(file) }
                                }
                            } else {
                                for file in try manager.contentsOfDirectory(at: input, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) { add(file) }
                            }
                        } else { add(input) }
                    }
                    // A RAF can arrive after its JPEG was already imported.
                    // Link it without rereading the JPEG or replacing its draft.
                    var partners: [String: URL] = [:]
                    urls.removeAll { url in
                        if !refreshExisting && existing.contains(url.path) { return true }
                        guard PhotoFiles.isRaw(url), let jpeg = PhotoFiles.partner(of: url),
                              paths.contains(jpeg.path) || existing.contains(jpeg.path) else { return false }
                        partners[jpeg.path] = url
                        return true
                    }
                    urls.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                    return (try tool.read(urls), partners)
                }.value
                var updated = photos
                if refreshExisting {
                    imageRevision &+= 1
                    let existingByPath = Dictionary(uniqueKeysWithValues: updated.enumerated().map { ($0.element.url.path, $0.offset) })
                    for photo in result {
                        if let index = existingByPath[photo.url.path] {
                            if updated[index].dirty {
                                updated[index].rawPartner = photo.rawPartner
                            } else {
                                updated[index].original = photo.original
                                updated[index].draft = photo.draft
                                updated[index].rawPartner = photo.rawPartner
                                updated[index].error = photo.error
                            }
                        } else {
                            updated.append(photo)
                        }
                    }
                    let scope = Set(folderPhotos.map(\.id))
                    updated.removeAll { scope.contains($0.id) && !$0.dirty && !FileManager.default.fileExists(atPath: $0.url.path) }
                } else {
                    updated.append(contentsOf: result)
                }
                if !partners.isEmpty {
                    for index in updated.indices {
                        if let raw = partners[updated[index].url.path] { updated[index].rawPartner = raw }
                    }
                }
                let pairedPaths = Set(updated.compactMap { $0.rawPartner?.path })
                updated.removeAll { $0.isRaw && !$0.dirty && pairedPaths.contains($0.url.path) }
                photos = updated
                reconcileCurrentFolder()
                if refreshExisting {
                    let added = result.filter { !existing.contains($0.url.path) }.count
                    let count = folderPhotos.count
                    let newPhotos = added == 1 ? "1 neues Foto" : "\(added) neue Fotos"
                    status = "Ordner aktualisiert · \(newPhotos) · \(count) insgesamt"
                } else {
                    status = result.isEmpty ? "\(folderPhotos.count) Fotos in der Ansicht" : "\(result.count) Fotos hinzugefügt"
                }
            } catch {
                alert = error.localizedDescription
                status = "Ordner konnte nicht gelesen werden"
            }
            busy = false
        }
    }

    func save(only id: UUID? = nil, ids: Set<UUID>? = nil) {
        guard !busy else { return }
        let targetIDs = Set(photos.filter { $0.dirty && (id == nil || $0.id == id) && (ids?.contains($0.id) ?? true) }.map(\.id))
        guard !targetIDs.isEmpty else { return }
        let makeBackup = backup
        let tool = exifTool
        busy = true
        status = "Änderungen werden gespeichert …"
        Task {
            if let reviewTask { await reviewTask.value }
            let targets = photos.filter { targetIDs.contains($0.id) && $0.dirty }
            var success = 0
            var failures: [String] = []
            for photo in targets {
                do {
                    let result = try await Task.detached(priority: .userInitiated) {
                        try tool.save(photo, backup: makeBackup)
                    }.value
                    if let index = photos.firstIndex(where: { $0.id == photo.id }) { photos[index] = result }
                    if result.url != photo.url, let score = finalScores.removeValue(forKey: photo.url.path) {
                        finalScores[result.url.path] = score
                    }
                    lastPaste.removeAll { $0.id == photo.id }
                    failedReviews.remove(photo.id)
                    success += 1
                } catch {
                    if let index = photos.firstIndex(where: { $0.id == photo.id }) { photos[index].error = error.localizedDescription }
                    failures.append("\(photo.url.lastPathComponent) – \(error.localizedDescription)")
                }
                status = "\(success) gespeichert · \(failures.count) Fehler · \(targets.count) insgesamt"
            }
            if targets.isEmpty { status = "Änderungen sind gespeichert" }
            if !failures.isEmpty { alert = failures.prefix(8).joined(separator: "\n\n") + (failures.count > 8 ? "\n\nWeitere Fehler sind in der Fotoliste markiert." : "") }
            busy = false
        }
    }

    func copyFields(from id: UUID, fields: Set<Field>) {
        guard !busy, let source = photos.first(where: { $0.id == id }) else { return }
        let allowed = fields.subtracting([.filename, .rating, .favorite])
        guard !allowed.isEmpty else { return }
        clipboard = MetadataClipboard(sourceName: source.url.lastPathComponent, values: Dictionary(uniqueKeysWithValues: allowed.map { ($0, source.draft[$0]) }))
        status = "Metadaten kopiert. Wähle die Zielfotos zum Einfügen."
    }

    func pasteFields(to ids: Set<UUID>) {
        guard !busy, let clipboard, !ids.isEmpty else { return }
        var changes: [PasteChange] = []
        var updated = photos
        for index in updated.indices where ids.contains(updated[index].id) {
            guard !updated[index].isRaw else { continue }
            for (field, value) in clipboard.values where updated[index].draft[field] != value {
                changes.append(PasteChange(id: updated[index].id, field: field, before: updated[index].draft[field], after: value))
                updated[index].draft[field] = value
            }
        }
        if !changes.isEmpty { photos = updated; lastPaste = changes }
        let count = Set(changes.map(\.id)).count
        status = count == 0 ? "Die gewählten Fotos enthalten bereits diese Werte." : "Metadaten für \(count) Foto(s) eingefügt – noch nicht gespeichert."
    }

    func undoPaste() {
        guard !busy else { return }
        var updated = photos
        let indices = Dictionary(uniqueKeysWithValues: photos.enumerated().map { ($0.element.id, $0.offset) })
        for change in lastPaste {
            guard let index = indices[change.id], updated[index].draft[change.field] == change.after else { continue }
            updated[index].draft[change.field] = change.before
        }
        photos = updated
        lastPaste = []
        status = "Letztes Einfügen rückgängig gemacht"
    }

    func setRating(_ rating: Int, for ids: Set<UUID>) {
        guard !busy, (0...5).contains(rating) else { return }
        var updated = photos
        var changed = Set<UUID>()
        for index in updated.indices where ids.contains(updated[index].id) {
            if (Int(updated[index].draft[.rating]) ?? 0) != rating {
                updated[index].draft[.rating] = String(rating)
                updated[index].error = nil
                changed.insert(updated[index].id)
            } else if failedReviews.contains(updated[index].id) {
                changed.insert(updated[index].id)
            }
        }
        if !changed.isEmpty { photos = updated; queueReviews(changed) }
    }

    func toggleFavorites(for ids: Set<UUID>) {
        guard !busy, !ids.isEmpty else { return }
        let targets = photos.filter { ids.contains($0.id) }
        let favorite = !targets.allSatisfy { $0.draft.isFavorite }
        var updated = photos
        var changed = Set<UUID>()
        for index in updated.indices where ids.contains(updated[index].id) && updated[index].draft.isFavorite != favorite {
            updated[index].draft[.favorite] = favorite ? "1" : ""
            updated[index].error = nil
            changed.insert(updated[index].id)
        }
        if !changed.isEmpty { photos = updated; queueReviews(changed) }
    }

    func renameBatch(_ names: [UUID: String]) {
        var updated = photos
        for index in updated.indices {
            if updated[index].canRename, let name = names[updated[index].id] { updated[index].draft[.filename] = name }
        }
        photos = updated
        status = "\(names.count) neue Dateinamen vorbereitet"
    }

    func clear() {
        if let reviewTask {
            busy = true
            Task {
                await reviewTask.value
                busy = false
                if failedReviews.isEmpty { clear() }
            }
            return
        }
        endFinal()
        failedReviews = []
        imageRevision &+= 1
        photos = []
        gallerySelection = GallerySelection()
        activeFolder = nil
        folderRoots = []
        folderChildren = [:]
        lastPaste = []
        clipboard = nil
        status = "Bereit"
    }
}

