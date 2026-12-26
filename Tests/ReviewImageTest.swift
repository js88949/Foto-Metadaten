import AppKit
import Foundation
import SwiftUI

typealias UIState<Value> = SwiftUI.State<Value>

@main struct ReviewImageTest {
    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let tool = ExifTool(script: root.appendingPathComponent("exiftool"), library: root.appendingPathComponent("lib"))
        let folder = URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let jpeg = folder.appendingPathComponent("Testbild.jpg")
        let second = folder.appendingPathComponent("Zweites Bild.jpg")
        try autoreleasepool {
            let context = CGContext(data: nil, width: 6240, height: 4160, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.setFillColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 6240, height: 4160))
            let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
            try bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: jpeg)
        }
        try FileManager.default.copyItem(at: jpeg, to: second)
        let (output, error, status) = try tool.run(["-overwrite_original", "-XMP-dc:Subject=Street", "-XMP-xmp:Rating=1", jpeg.path])
        precondition(status == 0 && error.isEmpty, String(decoding: output, as: UTF8.self) + error)
        let originalHash = try tool.run(["-api", "RequestAll=3", "-s3", "-ImageDataHash", jpeg.path]).0
        let store = PhotoStore(exifTool: tool)
        store.photos = try tool.read([jpeg, second])
        let first = store.photos[0].id
        let other = store.photos[1].id
        let legacySidecar = jpeg.deletingPathExtension().appendingPathExtension("xmp")
        precondition(!FileManager.default.fileExists(atPath: legacySidecar.path))
        store.synchronizeReviews([first])
        let synchronized = await store.waitForReviews()
        precondition(synchronized && FileManager.default.fileExists(atPath: legacySidecar.path), "Bereits gespeicherte Sterne können ohne Änderung synchronisiert werden")
        let previousStatus = store.status
        store.selection = first
        store.setRating(2, for: [first])
        precondition(store.reviewSaving && store.photos[0].dirty)
        precondition(store.dirtyCount == 0 && store.selectedDirtyCount == 0 && !store.hasUnsavedChanges(store.photos[0]))
        store.update(first, .city, "Bonn")
        store.update(first, .filename, "Bewusst noch ungespeichert")
        store.setRating(4, for: [first])
        store.toggleFavorites(for: [first])
        precondition(store.dirtyCount == 1 && store.selectedDirtyCount == 1)
        precondition(store.reviewSaving && store.photos[0].draft.rating == 4 && store.photos[0].draft.isFavorite)
        let success = await store.waitForReviews()
        precondition(success && !store.reviewSaving, store.alert ?? "Autospeichern fehlgeschlagen")
        precondition(store.status == previousStatus && store.dirtyCount == 1)
        let disk = try tool.read([jpeg, second], includeSidecars: false)
        precondition(disk[0].original.rating == 4 && disk[0].original.isFavorite)
        let sidecar = jpeg.deletingPathExtension().appendingPathExtension("xmp")
        precondition(FileManager.default.fileExists(atPath: sidecar.path), "XMP-Begleitdatei wie bei RapidRAW")
        let rating = String(decoding: try tool.run(["-s3", "-XMP-xmp:Rating", sidecar.path]).0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let exifRating = String(decoding: try tool.run(["-s3", "-IFD0:Rating", jpeg.path]).0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(rating == "4" && exifRating == "4", "XMP und kompatibles EXIF-Rating enthalten dieselben Sterne")
        let (_, sidecarError, sidecarStatus) = try tool.run(["-overwrite_original", "-XMP-dc:Creator=Fremde Bearbeitung", "-XMP-dc:Subject+=Extern", sidecar.path])
        precondition(sidecarStatus == 0 && sidecarError.isEmpty)
        precondition(disk[1].original.rating == 0 && !disk[1].original.isFavorite, "Nur ausgewähltes Foto bewerten")
        precondition(disk[0].original[.city].isEmpty && disk[0].original[.filename] == "Testbild", "Bewertung speichert keine anderen Entwürfe")
        precondition(store.photos[0].draft[.city] == "Bonn" && store.photos[0].draft[.filename] == "Bewusst noch ungespeichert" && store.photos[0].dirty)
        precondition(store.photos[0].original.rating == 4 && store.photos[0].original.isFavorite)
        let hash = try tool.run(["-api", "RequestAll=3", "-s3", "-ImageDataHash", jpeg.path]).0
        precondition(!originalHash.isEmpty && hash == originalHash, "Bildpixel bleiben unverändert")
        precondition(FileManager.default.fileExists(atPath: jpeg.path + "_original"))
        let keywords = String(decoding: try tool.run(["-s3", "-XMP-dc:Subject", jpeg.path]).0, as: UTF8.self)
        precondition(keywords.contains("Street") && keywords.contains("Favorit"))

        store.setRating(3, for: [other])
        store.update(other, .city, "Köln")
        store.save(only: other)
        while store.busy { try await Task.sleep(nanoseconds: 25_000_000) }
        let savedOther = try tool.read([second])[0]
        precondition(savedOther.original.rating == 3 && savedOther.original[.city] == "Köln", "Automatisches und manuelles Speichern werden serialisiert")
        store.toggleFavorites(for: [first])
        store.setRating(0, for: [first])
        let cleared = await store.waitForReviews()
        precondition(cleared)
        let clearedPhoto = try tool.read([jpeg], includeSidecars: false)[0]
        precondition(clearedPhoto.original.rating == 0 && !clearedPhoto.original.isFavorite, "Entfernen einer Bewertung und eines Likes wird automatisch gespeichert")
        let sidecarTags = String(decoding: try tool.run(["-s3", "-XMP-dc:Subject", "-XMP-dc:Creator", sidecar.path]).0, as: UTF8.self)
        precondition(sidecarTags.contains("Extern") && sidecarTags.contains("Fremde Bearbeitung") && !sidecarTags.contains("Favorit"), "Vorhandene XMP-Metadaten bleiben erhalten")
        let sidecarRating = String(decoding: try tool.run(["-s3", "-XMP-xmp:Rating", sidecar.path]).0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(sidecarRating == "0", "Sidecar wird auch bei 0 Sternen aktualisiert")

        let raw = jpeg.deletingPathExtension().appendingPathExtension("RAF")
        try Data().write(to: raw)
        store.browseFolder(folder)
        while store.busy { try await Task.sleep(nanoseconds: 25_000_000) }
        precondition(store.photos.count == 2 && store.photos[0].rawPartner == raw)
        precondition(store.photos[0].id == first && store.photos[0].draft[.city] == "Bonn")
        try FileManager.default.removeItem(at: raw)
        store.refreshFolder()
        while store.busy { try await Task.sleep(nanoseconds: 25_000_000) }
        precondition(store.photos[0].rawPartner == nil && store.photos[0].draft[.city] == "Bonn")
        print("OK: RAF nachträglich verknüpft und entfernt, JPEG-Entwurf erhalten")

        let added = folder.appendingPathComponent("Nachträglich hinzugefügt.jpg")
        try FileManager.default.copyItem(at: second, to: added)
        store.selection = first
        store.refreshFolder()
        while store.busy { try await Task.sleep(nanoseconds: 25_000_000) }
        precondition(store.photos.count == 3 && store.photos.contains { $0.url == added })
        precondition(store.selection == first && store.current?.draft[.city] == "Bonn")
        precondition(store.status.contains("1 neues Foto"))
        store.refreshFolder()
        while store.busy { try await Task.sleep(nanoseconds: 25_000_000) }
        precondition(store.photos.count == 3 && store.status.contains("0 neue Fotos"))
        print("OK: Geöffneten Ordner aktualisiert, neues JPEG einmal eingelesen, Auswahl und Entwurf erhalten")

        let missing = Photo(url: folder.appendingPathComponent("Fehlt.jpg"), metadata: Metadata())
        let failingStore = PhotoStore(exifTool: tool)
        failingStore.photos = [missing]
        failingStore.setRating(3, for: [missing.id])
        precondition(failingStore.dirtyCount == 0)
        let savedMissing = await failingStore.waitForReviews()
        precondition(!savedMissing && failingStore.alert != nil && failingStore.dirtyCount == 1)
        print("OK: Automatische Bewertungen ohne Statuswechsel, offene Änderungen und Fehler bleiben sichtbar")

        let loader = PhotoImageLoader()
        let thumbnail = PhotoImageRequest(url: jpeg, points: 155, scale: 2)
        async let one = loader.load(thumbnail)
        async let two = loader.load(thumbnail)
        let (firstImage, secondImage) = await (one, two)
        precondition(firstImage != nil && firstImage === secondImage, "Doppelte Anfragen teilen einen Dekodiervorgang")
        precondition(firstImage?.longestSide == 384 && firstImage?.originalLongestSide == 6240, "Raster wird passend zur Retinagröße dekodiert")
        let detail = await loader.load(PhotoImageRequest(url: jpeg, points: 720, scale: 2))
        precondition(detail?.longestSide == 1536, "Vergleich lädt nur benötigte Auflösung")
        let original = await loader.load(PhotoImageRequest(url: jpeg, points: 3500, scale: 2))
        precondition(original?.longestSide == 6240, "Zoom kann bis zur Originalauflösung nachladen")
        print("OK: Automatische Sterne und Likes, ausschließlich Bewertungsfelder, XMP und Bilddaten, Serienänderungen, getrennte Speichervorgänge, Cache-Deduplizierung, Retina-Vorschau und Originalauflösung")
    }
}
