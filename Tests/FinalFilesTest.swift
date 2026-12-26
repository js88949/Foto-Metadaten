import Foundation

@main struct FinalFilesTest {
    static func main() throws {
        let a = UUID(), b = UUID(), c = UUID()
        let candidates = [(a, 4, 0), (b, 4, 0), (c, 2, 5)]
        var round = FinalRound(candidates: candidates, highestOnly: true)
        precondition(round.members == [a, b] && round.winners.isEmpty)
        round.rate(3, ids: [a, b, c])
        precondition(round.winners == [a, b])
        round.rate(5, ids: [a])
        precondition(round.winners == [a])
        round.rate(0, ids: [a])
        precondition(round.winners == [b])
        precondition(FinalRound(candidates: [candidates[2]], highestOnly: false).winners == [c])
        precondition(FinalRound(candidates: [(a, 0, 0)], highestOnly: true).members.isEmpty)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let destination = root.appendingPathComponent("Best")
        let manager = FileManager.default
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let source = root.appendingPathComponent("a.jpg")
        let xmp = root.appendingPathComponent("a.XMP")
        let on1 = root.appendingPathComponent("a.on1")
        let backup = root.appendingPathComponent("a.jpg_original")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: source)
        try bytes.write(to: xmp)
        try bytes.write(to: backup)
        try Data(#"{"photos":{"one":{"name":"a.jpg"}}}"#.utf8).write(to: on1)
        let copied = try PhotoFiles.transfer(source, to: destination, move: false)
        let copiedBytes = try Data(contentsOf: copied)
        precondition(copiedBytes == bytes && manager.fileExists(atPath: source.path))
        precondition(manager.fileExists(atPath: destination.appendingPathComponent("a.xmp").path))
        precondition(manager.fileExists(atPath: destination.appendingPathComponent("a.on1").path))
        precondition(!manager.fileExists(atPath: destination.appendingPathComponent("a.jpg_original").path))
        do {
            _ = try PhotoFiles.transfer(source, to: destination, move: true)
            preconditionFailure("An existing file must never be replaced")
        } catch is PhotoFiles.TransferError {}
        precondition(manager.fileExists(atPath: source.path))
        try manager.removeItem(at: destination)
        try manager.createDirectory(at: destination, withIntermediateDirectories: false)
        _ = try PhotoFiles.transfer(source, to: destination, move: true)
        precondition(!manager.fileExists(atPath: source.path) && !manager.fileExists(atPath: xmp.path))
        precondition(!manager.fileExists(atPath: on1.path) && !manager.fileExists(atPath: backup.path))
        precondition(manager.fileExists(atPath: destination.appendingPathComponent("a.jpg_original").path))

        let shared = root.appendingPathComponent("b.xmp")
        let jpeg = root.appendingPathComponent("b.jpg")
        try bytes.write(to: root.appendingPathComponent("b.RAF"))
        try bytes.write(to: jpeg)
        try bytes.write(to: shared)
        let raf = root.appendingPathComponent("b.RAF")
        precondition(PhotoFiles.compact([raf, jpeg]) == [jpeg])
        precondition(PhotoFiles.group(jpeg) == [jpeg, raf])
        _ = try PhotoFiles.transfer(jpeg, to: destination, move: false)
        precondition(manager.fileExists(atPath: shared.path))
        precondition(manager.fileExists(atPath: destination.appendingPathComponent("b.RAF").path))
        precondition(manager.fileExists(atPath: destination.appendingPathComponent("b.xmp").path))
        let moved = root.appendingPathComponent("Moved")
        try manager.createDirectory(at: moved, withIntermediateDirectories: false)
        _ = try PhotoFiles.transfer(jpeg, to: moved, move: true)
        precondition(!manager.fileExists(atPath: shared.path) && !manager.fileExists(atPath: raf.path))
        precondition(manager.fileExists(atPath: moved.appendingPathComponent("b.RAF").path))

        let cache = GalleryCache()
        var photos = [
            Photo(id: a, url: source, metadata: Metadata(values: [.filename: "a", .rating: "4"])),
            Photo(id: b, url: jpeg, metadata: Metadata(values: [.filename: "b", .rating: "4"]))
        ]
        let query = GalleryQuery(folder: nil, recursive: false, term: "", sort: .rating,
                                 descending: true, filters: GalleryFilters(rating: .minimum(4)), finalists: nil, rankings: nil)
        precondition(cache.snapshot(for: query, revision: 1, source: photos).order == [a, b])
        photos[1].draft[.rating] = "5"
        precondition(cache.snapshot(for: query, revision: 2, source: photos).order == [b, a])
        photos[0].draft[.rating] = "2"
        precondition(cache.snapshot(for: query, revision: 3, source: photos).order == [b])
        photos[1].error = "Test"
        precondition(cache.snapshot(for: query, revision: 4, source: photos).photos.first?.error == "Test")
        let ranked = GalleryQuery(folder: nil, recursive: false, term: "", sort: .rating,
                                  descending: true, filters: GalleryFilters(rating: .minimum(4)), finalists: [a, b], rankings: [a: 5, b: 2])
        precondition(cache.snapshot(for: ranked, revision: 4, source: photos).order == [a, b])
        let snapshot = cache.snapshot(for: query, revision: 5, source: photos)
        precondition(snapshot.selected([a, b]).map(\.id) == [b])
        precondition(snapshot.positions[b] == 0 && snapshot.positions[a] == nil)
        var filters = GalleryFilters()
        func gallery(_ sort: GallerySort, descending: Bool, revision: Int = 6) -> [UUID] {
            let query = GalleryQuery(folder: nil, recursive: false, term: "", sort: sort,
                                     descending: descending, filters: filters, finalists: nil, rankings: nil)
            return cache.snapshot(for: query, revision: revision, source: photos).order
        }
        photos[0].draft[.model] = "X-T3"
        photos[1].draft[.model] = "OM-1"
        photos[1].draft[.date] = "2024-01-01"
        photos[0].draft[.date] = "2025-01-01"
        photos[1].rawPartner = raf
        precondition(gallery(.filename, descending: false) == [a, b])
        precondition(gallery(.filename, descending: true) == [b, a])
        precondition(gallery(.date, descending: false) == [b, a])
        precondition(gallery(.date, descending: true) == [a, b])
        precondition(gallery(.rating, descending: false) == [a, b])
        precondition(gallery(.rating, descending: true) == [b, a])
        filters.rating = .exact(2)
        filters.values[.model] = "X-T3"
        filters.format = .jpeg
        filters.missingLocation = true
        precondition(gallery(.filename, descending: false) == [a])
        precondition(cache.options(for: .model) == ["OM-1", "X-T3"])
        photos[0].draft[.latitude] = "50"
        photos[0].draft[.longitude] = "7"
        precondition(gallery(.filename, descending: false, revision: 7).isEmpty)
        filters = GalleryFilters(format: .pair)
        precondition(gallery(.filename, descending: false, revision: 7) == [b])
        filters.format = .jpeg
        precondition(gallery(.filename, descending: false, revision: 7) == [a, b])
        filters.format = .raw
        precondition(gallery(.filename, descending: false, revision: 7) == [b])
        precondition(cache.count(for: .jpeg) == 2 && cache.count(for: .raw) == 1 && cache.count(for: .pair) == 1)
        photos[1].rawPartner = nil
        precondition(gallery(.filename, descending: false, revision: 8).isEmpty)
        precondition(cache.count(for: .raw) == 0 && cache.count(for: .pair) == 0)
        let rawOnly = Photo(url: raf, metadata: Metadata())
        precondition(GalleryFormat.raw.matches(rawOnly) && !GalleryFormat.jpeg.matches(rawOnly))
        filters = GalleryFilters(rating: .unrated, missingDate: true)
        photos[1].draft[.rating] = ""
        photos[1].draft[.date] = ""
        precondition(gallery(.filename, descending: false, revision: 9) == [b])
        print("Finalrunde, Dateiaktionen, Filter und Sortierrichtung erfolgreich geprüft.")
    }
}
