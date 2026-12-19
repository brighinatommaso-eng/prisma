import Foundation
import XCTest
@testable import PrismaLogic

/// SplitMix64: a fixed seed gives the same numbers on every run and every machine.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

final class SmartShuffleTests: XCTestCase {
    private let day: TimeInterval = 24 * 3600

    /// 50 tracks over 12 artists, 3 to 5 tracks each.
    private func library(_ count: Int = 50) -> [ShuffleItem] {
        (0..<count).map { ShuffleItem(id: "t\($0)", artist: "Artist \($0 % 12)", lastPlayed: nil) }
    }

    private func isPermutation(_ order: [Int], of count: Int) -> Bool {
        order.count == count && Set(order) == Set(0..<count)
    }

    // MARK: - The measure asked for: who opens, over 1000 shuffles

    private struct Tally {
        var topFive: [Int]
        /// Top-five tracks that were also in the previous shuffle's top five.
        var repeats = 0
        /// Shuffles opened by a track that opened one of the previous three.
        var repeatOpeners = 0

        init(count: Int) { topFive = Array(repeating: 0, count: count) }

        var summary: String {
            let mean = Double(topFive.reduce(0, +)) / Double(topFive.count)
            let variance = topFive.map { pow(Double($0) - mean, 2) }.reduce(0, +) / Double(topFive.count)
            return "min \(topFive.min()!) max \(topFive.max()!) stddev \(String(format: "%.1f", variance.squareRoot())) "
                + "| repeats from previous top 5: \(repeats) | repeated openers: \(repeatOpeners)"
        }
    }

    /// Runs `runs` shuffles of `items`. After each the listener hears the first ten
    /// tracks, one day passes, and the opener is remembered, as the app does.
    private func measure(_ items: [ShuffleItem], runs: Int, seed: UInt64, smart: Bool) -> Tally {
        var rng = SeededGenerator(state: seed)
        var items = items
        var tally = Tally(count: items.count)
        var openers: [String] = []
        var previousTop: Set<Int> = []
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        for _ in 0..<runs {
            let order = smart
                ? SmartShuffle.order(items, avoidingFirst: openers, now: now, using: &rng)
                : Array(items.indices).shuffled(using: &rng)
            let top = Array(order.prefix(5))
            for index in top { tally.topFive[index] += 1 }
            tally.repeats += Set(top).intersection(previousTop).count
            if openers.contains(items[order[0]].id) { tally.repeatOpeners += 1 }
            previousTop = Set(top)
            openers = Array(([items[order[0]].id] + openers).prefix(SmartShuffle.openerMemory))
            for index in order.prefix(10) {
                items[index] = ShuffleItem(id: items[index].id, artist: items[index].artist, lastPlayed: now)
            }
            now += day
        }
        return tally
    }

    func testTopFiveCountsBeforeAndAfter() {
        for playable in [50, 10] {
            let items = Array(library().prefix(playable))
            let before = measure(items, runs: 1000, seed: 42, smart: false)
            let after = measure(items, runs: 1000, seed: 42, smart: true)
            print("TOP5 \(playable) playable, expected \(5000 / playable) each")
            print("TOP5 before (shuffled): \(before.topFive)")
            print("TOP5 before: \(before.summary)")
            print("TOP5 after  (smart):    \(after.topFive)")
            print("TOP5 after:  \(after.summary)")

            XCTAssertTrue(after.topFive.allSatisfy { $0 > 0 }, "no track may be left out of the top five")
            XCTAssertEqual(after.repeatOpeners, 0)
            // With 10 tracks all ten are heard every day, so none is fresher than another.
            if playable == 50 {
                XCTAssertLessThan(after.repeats, before.repeats)
            }
        }
    }

    // MARK: - The rules one by one

    func testAlwaysAPermutation() {
        var rng = SeededGenerator(state: 1)
        for count in [0, 1, 2, 3, 7, 50, 200] {
            let order = SmartShuffle.order(library(count), avoidingFirst: ["t0", "t1", "t2"], now: Date(), using: &rng)
            XCTAssertTrue(isPermutation(order, of: count), "count \(count)")
        }
    }

    func testOpenerAvoidsTheLastThree() {
        var rng = SeededGenerator(state: 2)
        let items = library(10)
        for _ in 0..<1000 {
            let order = SmartShuffle.order(items, avoidingFirst: ["t0", "t1", "t2"], now: Date(), using: &rng)
            XCTAssertFalse(["t0", "t1", "t2"].contains(items[order[0]].id))
        }
        // Every track opened recently: one of them still has to open.
        let three = Array(items.prefix(3))
        let order = SmartShuffle.order(three, avoidingFirst: ["t0", "t1", "t2"], now: Date(), using: &rng)
        XCTAssertTrue(isPermutation(order, of: 3))
    }

    func testNoArtistTwiceInARowWhenPossible() {
        var rng = SeededGenerator(state: 3)
        for _ in 0..<500 {
            let count = Int.random(in: 2...40, using: &rng)
            let artists = Int.random(in: 2...8, using: &rng)
            var items = (0..<count).map { ShuffleItem(id: "t\($0)", artist: "A\(Int.random(in: 0..<artists, using: &rng))", lastPlayed: nil) }
            // Recent openers and freshness must not break the rule either.
            items = items.map { ShuffleItem(id: $0.id, artist: $0.artist, lastPlayed: Bool.random(using: &rng) ? Date() : nil) }
            let largest = Dictionary(grouping: items, by: \.artist).values.map(\.count).max() ?? 0
            guard largest <= (count + 1) / 2 else { continue }
            let order = SmartShuffle.order(items, avoidingFirst: [items[0].id], now: Date(), using: &rng)
            for (a, b) in zip(order, order.dropFirst()) {
                XCTAssertNotEqual(items[a].artist, items[b].artist, "\(items.map { $0.artist! }) -> \(order)")
            }
        }
    }

    func testOneArtistWithHalfTheListAlternates() {
        var rng = SeededGenerator(state: 4)
        let items = (0..<9).map { ShuffleItem(id: "t\($0)", artist: $0 < 5 ? "Big" : "Other \($0)", lastPlayed: nil) }
        for _ in 0..<200 {
            let order = SmartShuffle.order(items, avoidingFirst: [], now: Date(), using: &rng)
            XCTAssertEqual(order.enumerated().filter { $0.offset % 2 == 0 }.map { items[$0.element].artist }, Array(repeating: "Big", count: 5))
        }
    }

    func testUnknownArtistsAreNotTheSame() {
        var rng = SeededGenerator(state: 5)
        let items = (0..<6).map { ShuffleItem(id: "t\($0)", artist: $0 % 2 == 0 ? nil : " ", lastPlayed: nil) }
        let order = SmartShuffle.order(items, avoidingFirst: [], now: Date(), using: &rng)
        XCTAssertTrue(isPermutation(order, of: 6))
    }

    func testFreshTracksOpenMoreOften() {
        var rng = SeededGenerator(state: 6)
        let now = Date()
        // Ten heard a moment ago, ten never: weights 1 and 4, so 4 in 5 openers fresh.
        let items = (0..<20).map { ShuffleItem(id: "t\($0)", artist: "A\($0)", lastPlayed: $0 < 10 ? now : nil) }
        var fresh = 0
        for _ in 0..<2000 {
            let order = SmartShuffle.order(items, avoidingFirst: [], now: now, using: &rng)
            if order[0] >= 10 { fresh += 1 }
        }
        print("FRESH openers: \(fresh) of 2000")
        XCTAssertGreaterThan(fresh, 1500)
        XCTAssertLessThan(fresh, 1700)
    }

    func testWeightGrowsWithAge() {
        let now = Date()
        func weight(_ age: TimeInterval?) -> Double {
            SmartShuffle.weight(ShuffleItem(id: "x", artist: nil, lastPlayed: age.map { now - $0 }), now: now)
        }
        XCTAssertEqual(weight(0), 1)
        XCTAssertEqual(weight(nil), SmartShuffle.freshWeight)
        XCTAssertEqual(weight(SmartShuffle.freshAfter * 2), SmartShuffle.freshWeight)
        XCTAssertEqual(weight(-day), 1, "a date in the future counts as just played")
        XCTAssertLessThan(weight(day), weight(10 * day))
    }
}
