import Foundation

enum GallerySort: String, CaseIterable, Identifiable {
    case filename = "Dateiname", date = "Aufnahmedatum", rating = "Bewertung"
    var id: String { rawValue }
}

struct GalleryQuery: Equatable {
    let folder: String?
    let recursive: Bool
    let term: String
    let sort: GallerySort
    let minRating: Int
    let favoritesOnly: Bool
    let finalists: Set<UUID>?
    let rankings: [UUID: Int]?

    func matches(_ photo: Photo) -> Bool {
        if let finalists { return finalists.contains(photo.id) }
        if let folder {
            let path = photo.url.deletingLastPathComponent().path
            if path != folder && !(recursive && path.hasPrefix(folder + "/")) { return false }
        }
        return (term.isEmpty || photo.draft[.filename].localizedCaseInsensitiveContains(term)) &&
            photo.draft.rating >= minRating && (!favoritesOnly || photo.draft.isFavorite)
    }

    func precedes(_ first: Photo, _ second: Photo) -> Bool {
        if let rankings {
            let left = rankings[first.id] ?? 0
            let right = rankings[second.id] ?? 0
            if left != right { return left > right }
        }
        if sort == .date && first.draft[.date] != second.draft[.date] { return first.draft[.date] < second.draft[.date] }
        if sort == .rating && first.draft.rating != second.draft.rating { return first.draft.rating > second.draft.rating }
        let comparison = first.draft[.filename].localizedStandardCompare(second.draft[.filename])
        return comparison == .orderedSame ? first.url.path < second.url.path : comparison == .orderedAscending
    }

    func samePosition(_ left: Photo, _ right: Photo) -> Bool {
        left.id == right.id && left.url == right.url && left.draft[.filename] == right.draft[.filename] &&
            (sort != .date || left.draft[.date] == right.draft[.date]) &&
            (sort != .rating || left.draft.rating == right.draft.rating) &&
            (minRating == 0 || (left.draft.rating >= minRating) == (right.draft.rating >= minRating)) &&
            (!favoritesOnly || left.draft.isFavorite == right.draft.isFavorite)
    }
}

/// The order and lookup belong to the displayed gallery, including its filters.
struct GallerySnapshot {
    let photos: [Photo]
    let order: [UUID]
    let positions: [UUID: Int]

    init(_ photos: [Photo]) {
        self.photos = photos
        order = photos.map(\.id)
        positions = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
    }

    func selected(_ ids: Set<UUID>) -> [Photo] {
        ids.compactMap { positions[$0] }.sorted().map { photos[$0] }
    }
}

/// Keep the sorted indices when only the displayed metadata changes, including
/// the completion of a background save. Selection alone needs no new work.
final class GalleryCache {
    private var query: GalleryQuery?
    private var revision = -1
    private var previous: [Photo] = []
    private var indices: [Int] = []
    private var result = GallerySnapshot([])

    func snapshot(for key: GalleryQuery, revision: Int, source: [Photo]) -> GallerySnapshot {
        if query == key && self.revision == revision { return result }
        if query != key || previous.count != source.count || !zip(previous, source).allSatisfy({ key.samePosition($0.0, $0.1) }) {
            indices = source.indices.filter { key.matches(source[$0]) }
            indices.sort { key.precedes(source[$0], source[$1]) }
        }
        query = key
        self.revision = revision
        previous = source
        result = GallerySnapshot(indices.map { source[$0] })
        return result
    }
}
