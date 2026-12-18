import Foundation

/// One track as the shuffle sees it: plain values, so the order can be tested
/// without SwiftData or AVFoundation (spec §8). This file is compiled on its own by
/// `ios/LogicTests`, so it must import nothing but Foundation.
nonisolated struct ShuffleItem: Equatable, Sendable {
    let id: String
    /// Compared ignoring case and surrounding spaces. nil, or empty, means unknown,
    /// and an unknown artist never counts as the same as another track's.
    let artist: String?
    /// When the track last produced audio on this phone; nil if never.
    let lastPlayed: Date?
}

/// The order Casuale plays a list in.
///
/// Pure `.shuffled()` is fair but has no memory, and a list heard every day keeps
/// opening with tracks heard yesterday. Three rules on top of chance, none of which
/// ever leaves a track out:
///
/// 1. **Freshness.** Each track draws a random key weighted by how long ago it was
///    last played (Efraimidis–Spirakis: the order is a weighted sample without
///    replacement). Never played, or not for `freshAfter`, weighs `freshWeight`;
///    played just now weighs 1. Fresh tracks tend to come first, stale ones still can.
/// 2. **Artists apart.** Walking that order, the next track is the first whose
///    artist is none of the last `artistWindow` placed. A track is skipped only if
///    taking it would make two of one artist adjacent later, when the remaining counts
///    still allow avoiding it. Each rule is dropped only when nothing satisfies it.
/// 3. **No repeat openers.** The first track is none of `avoidingFirst` — the openers
///    of the last shuffles of the same list — unless every track is one of them.
nonisolated enum SmartShuffle {
    /// How many past openers of one list the next shuffle avoids.
    static let openerMemory = 3
    /// Played this long ago or more counts as fully fresh.
    static let freshAfter: TimeInterval = 30 * 24 * 3600
    /// The weight of a fully fresh track against one played a moment ago.
    static let freshWeight = 4.0
    /// How many of the last placed artists the next track avoids, when it can.
    static let artistWindow = 3

    /// Positions into `items`, in play order. A permutation: every position once.
    static func order<R: RandomNumberGenerator>(
        _ items: [ShuffleItem],
        avoidingFirst recentOpeners: [String],
        now: Date,
        using rng: inout R
    ) -> [Int] {
        // Weighted random order: smaller key first, key = Exp(1) / weight.
        var pool = items.indices
            .map { index -> (Int, Double) in
                let u = Double.random(in: Double.ulpOfOne...1, using: &rng)
                return (index, -log(u) / weight(items[index], now: now))
            }
            .sorted { $0.1 < $1.1 }
            .map(\.0)

        let keys = items.indices.map { artistKey(items[$0], at: $0) }
        var remaining: [String: Int] = [:]
        for key in keys { remaining[key, default: 0] += 1 }
        let avoided = Set(recentOpeners.prefix(openerMemory))

        var result: [Int] = []
        result.reserveCapacity(items.count)
        while !pool.isEmpty {
            let last = result.last.map { keys[$0] }
            let recent = Set(result.suffix(artistWindow).map { keys[$0] })
            let isOpening = result.isEmpty
            // Strictest first; each later pass drops one rule.
            let passes: [(Int) -> Bool] = [
                { !(isOpening && avoided.contains(items[$0].id)) && !recent.contains(keys[$0]) && feasible(after: keys[$0], remaining, count: pool.count) },
                { !(isOpening && avoided.contains(items[$0].id)) && keys[$0] != last && feasible(after: keys[$0], remaining, count: pool.count) },
                { !(isOpening && avoided.contains(items[$0].id)) && keys[$0] != last },
                { !(isOpening && avoided.contains(items[$0].id)) },
                { _ in true },
            ]
            let slot = passes.lazy.compactMap { pass in pool.firstIndex(where: pass) }.first ?? 0
            let chosen = pool.remove(at: slot)
            remaining[keys[chosen], default: 0] -= 1
            result.append(chosen)
        }
        return result
    }

    /// 1 for a track played now, rising linearly to `freshWeight` at `freshAfter`.
    static func weight(_ item: ShuffleItem, now: Date) -> Double {
        guard let lastPlayed = item.lastPlayed else { return freshWeight }
        let age = min(max(now.timeIntervalSince(lastPlayed), 0), freshAfter)
        return 1 + (freshWeight - 1) * age / freshAfter
    }

    /// Unknown artists get a key of their own, so they constrain nothing.
    private static func artistKey(_ item: ShuffleItem, at index: Int) -> String {
        let name = item.artist?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return name.isEmpty ? "\u{0}\(index)" : name
    }

    /// Whether, after placing one track of `key`, the other `count - 1` tracks can
    /// still be laid out with no artist twice in a row. An artist may fill at most
    /// every other slot, and `key` cannot take the very next one.
    private static func feasible(after key: String, _ remaining: [String: Int], count: Int) -> Bool {
        let left = count - 1
        for (artist, tracks) in remaining {
            let n = artist == key ? tracks - 1 : tracks
            let limit = artist == key ? left / 2 : (left + 1) / 2
            if n > limit { return false }
        }
        return true
    }
}
