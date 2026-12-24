import Foundation

/// Membership is fixed for the duration of a round. A second rating of zero
/// means "not yet scored" and never qualifies a photo for the winners.
struct FinalRound: Equatable {
    let members: Set<UUID>
    var scores: [UUID: Int]

    init(candidates: [(id: UUID, stars: Int, score: Int)], highestOnly: Bool) {
        let maximum = candidates.map(\.stars).max() ?? 0
        let included = candidates.filter { !highestOnly || (maximum > 0 && $0.stars == maximum) }
        members = Set(included.map(\.id))
        scores = Dictionary(uniqueKeysWithValues: included.filter { (1...5).contains($0.score) }.map { ($0.id, $0.score) })
    }

    mutating func rate(_ stars: Int, ids: Set<UUID>) {
        guard (0...5).contains(stars) else { return }
        for id in members.intersection(ids) { scores[id] = stars == 0 ? nil : stars }
    }

    var winners: Set<UUID> {
        guard let best = scores.values.max() else { return [] }
        return Set(scores.keys.filter { scores[$0] == best })
    }
}
