import Foundation

/// The order is supplied by the actual gallery, after sorting and filtering.
struct GallerySelection: Equatable {
    private(set) var ids: Set<UUID> = []
    private(set) var active: UUID?
    private(set) var anchor: UUID?

    mutating func select(_ id: UUID, in order: [UUID], extending: Bool = false, toggling: Bool = false) {
        guard order.contains(id) else { return }
        if extending, let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: id) {
            let range = Set(order[min(from, to)...max(from, to)])
            ids = toggling ? ids.union(range) : range
            active = id
        } else if toggling {
            if ids.contains(id) {
                ids.remove(id)
                active = active == id ? order.first(where: { ids.contains($0) }) : active
                if anchor == id { anchor = active }
            } else {
                ids.insert(id)
                active = id
                anchor = id
            }
        } else {
            ids = [id]
            active = id
            anchor = id
        }
    }

    mutating func selectAll(in order: [UUID]) {
        ids = Set(order)
        if let current = active, ids.contains(current) { } else { active = order.first }
        anchor = active
    }

    mutating func reconcile(with order: [UUID], selectFirst: Bool = false) {
        guard !order.isEmpty else { self = GallerySelection(); return }
        ids.formIntersection(order)
        if let current = active, ids.contains(current) { } else { active = order.first(where: { ids.contains($0) }) }
        if let current = anchor, order.contains(current) { } else { anchor = active }
        if ids.isEmpty, selectFirst, let first = order.first { select(first, in: order) }
    }
}
