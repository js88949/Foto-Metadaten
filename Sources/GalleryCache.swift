import Foundation

enum GallerySort: String, CaseIterable, Identifiable {
    case filename = "Dateiname", date = "Aufnahmedatum", rating = "Bewertung"
    var id: String { rawValue }
}

enum GalleryFormat: String, CaseIterable, Identifiable {
    case all = "Alle Formate", jpeg = "JPEG", pair = "JPEG + RAF", raw = "RAF", other = "Andere Formate"
    var id: String { rawValue }

    func matches(_ photo: Photo) -> Bool {
        switch self {
        case .all: return true
        case .jpeg: return PhotoFiles.isJPEG(photo.url)
        case .pair: return photo.rawPartner != nil
        case .raw: return photo.isRaw || photo.rawPartner != nil
        case .other: return !photo.isRaw && !PhotoFiles.isJPEG(photo.url)
        }
    }
}

enum GalleryRating: Hashable {
    case all, unrated, exact(Int), minimum(Int)

    func matches(_ stars: Int) -> Bool {
        switch self {
        case .all: return true
        case .unrated: return stars == 0
        case .exact(let count): return stars == count
        case .minimum(let count): return stars >= count
        }
    }
}

struct GalleryFilters: Equatable {
    static let equipment: [Field] = [.model, .lens, .film]
    var rating = GalleryRating.all
    var favoritesOnly = false
    var format = GalleryFormat.all
    var missingLocation = false
    var missingDate = false
    var values: [Field: String] = [:]

    func matches(_ photo: Photo) -> Bool {
        guard rating.matches(photo.draft.rating), !favoritesOnly || photo.draft.isFavorite,
              format.matches(photo),
              !missingLocation || photo.draft.coordinates == nil,
              !missingDate || photo.draft[.date].isEmpty else { return false }
        return values.allSatisfy { photo.draft[$0.key] == $0.value }
    }
}

struct GalleryQuery: Equatable {
    let folder: String?
    let recursive: Bool
    let term: String
    let sort: GallerySort
    let descending: Bool
    let filters: GalleryFilters
    let finalists: Set<UUID>?
    let rankings: [UUID: Int]?

    func inFolder(_ photo: Photo) -> Bool {
        guard let folder else { return true }
        let path = photo.url.deletingLastPathComponent().path
        return path == folder || (recursive && path.hasPrefix(folder + "/"))
    }

    func matches(_ photo: Photo) -> Bool {
        if let finalists { return finalists.contains(photo.id) }
        return inFolder(photo) && (term.isEmpty || photo.draft[.filename].localizedCaseInsensitiveContains(term)) &&
            filters.matches(photo)
    }

    func precedes(_ first: Photo, _ second: Photo) -> Bool {
        if let rankings {
            let left = rankings[first.id] ?? 0
            let right = rankings[second.id] ?? 0
            if left != right { return left > right }
        }
        if sort == .date && first.draft[.date] != second.draft[.date] {
            return descending ? first.draft[.date] > second.draft[.date] : first.draft[.date] < second.draft[.date]
        }
        if sort == .rating && first.draft.rating != second.draft.rating {
            return descending ? first.draft.rating > second.draft.rating : first.draft.rating < second.draft.rating
        }
        // Keep equal ratings and dates in alphabetical order in both directions.
        let reverseNames = sort == .filename && descending
        let left = reverseNames ? second : first
        let right = reverseNames ? first : second
        let comparison = left.draft[.filename].localizedStandardCompare(right.draft[.filename])
        return comparison == .orderedSame ? left.url.path < right.url.path : comparison == .orderedAscending
    }

    func samePosition(_ left: Photo, _ right: Photo) -> Bool {
        left.id == right.id && left.url == right.url && left.draft[.filename] == right.draft[.filename] &&
            (sort != .date || left.draft[.date] == right.draft[.date]) &&
            (sort != .rating || left.draft.rating == right.draft.rating) &&
            (finalists != nil || filters.matches(left) == filters.matches(right))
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
    private var equipment: [Field: [String]] = [:]
    private var formatCounts: [GalleryFormat: Int]?

    /// Count gallery tiles, including pairs in both of their individual formats.
    func count(for format: GalleryFormat) -> Int {
        if let formatCounts { return formatCounts[format, default: 0] }
        var counts: [GalleryFormat: Int] = [:]
        for photo in previous where query?.inFolder(photo) == true {
            for format in GalleryFormat.allCases where format.matches(photo) {
                counts[format, default: 0] += 1
            }
        }
        formatCounts = counts
        return counts[format, default: 0]
    }

    /// Use the whole folder so users can switch filters even when no images match.
    func options(for field: Field) -> [String] {
        if let options = equipment[field] { return options }
        let values = previous.compactMap { photo -> String? in
            guard query?.inFolder(photo) == true, !photo.draft[field].isEmpty else { return nil }
            return photo.draft[field]
        }
        let options = Set(values).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        equipment[field] = options
        return options
    }

    func snapshot(for key: GalleryQuery, revision: Int, source: [Photo]) -> GallerySnapshot {
        if query == key && self.revision == revision { return result }
        if query != key || previous.count != source.count || !zip(previous, source).allSatisfy({ key.samePosition($0.0, $0.1) }) {
            indices = source.indices.filter { key.matches(source[$0]) }
            indices.sort { key.precedes(source[$0], source[$1]) }
        }
        if self.revision != revision || query?.folder != key.folder || query?.recursive != key.recursive {
            equipment.removeAll()
            formatCounts = nil
        }
        query = key
        self.revision = revision
        previous = source
        result = GallerySnapshot(indices.map { source[$0] })
        return result
    }
}
