import StoreKitTest
import XCTest
@testable import MarbleJam

final class SkinTests: XCTestCase {
    func testCatalogue() {
        XCTAssertEqual(Set(Skins.all.map(\.id)).count, Skins.all.count, "unique ids")
        XCTAssertEqual(Skins.all.first?.id, Skins.classic.id, "the free classic marble comes first")
        XCTAssertEqual(Skins.packs.map(\.id), ["glass", "space", "sports", "candy", "gems", "animals"])
        for pack in Skins.packs { XCTAssertEqual(Skins.all.filter { $0.unlock == .pack(pack.id) }.count, 4, pack.id) }
        for season in Seasons.all { XCTAssertEqual(Skins.all.filter { $0.unlock == .holiday(season.id) }.count, 1, season.id) }
    }

    func testEachNewHolidayHasARewardMarble() {
        let expected = ["newyear": "Fireworks", "valentines": "Sweetheart", "stpatricks": "Four-Leaf Clover",
                        "easter": "Easter Egg", "muertos": "Marigold"]
        for (season, name) in expected {
            let rewards = Skins.all.filter { $0.unlock == .holiday(season) }
            XCTAssertEqual(rewards.map(\.name), [name], season)
        }
    }

    func testStarRewardsAreSpreadAndReachable() {
        let needs = Skins.all.compactMap { s -> Int? in if case let .stars(n) = s.unlock { n } else { nil } }
        XCTAssertEqual(needs, needs.sorted(), "listed in the order they're earned")
        XCTAssertEqual(Set(needs).count, needs.count, "one reward per step")
        XCTAssertGreaterThanOrEqual(needs.count, 8)
        XCTAssertLessThanOrEqual(needs.first ?? 99, 5, "the first reward comes quickly")
        XCTAssertLessThanOrEqual(needs.last ?? 99, Challenges.mainIDs.count * 3, "every reward can be earned in the main worlds")
    }

    func testEverySkinDraws() {
        for skin in Skins.all {
            let img = Skins.image(skin, size: 64)
            XCTAssertEqual(img.size.width, 64, skin.id)
            XCTAssertNotNil(img.cgImage, skin.id)
        }
    }

    func testWhoOwnsWhat() {
        let sunny = Skins.all.first { $0.unlock == .stars(10) }!, pumpkin = Skins.all.first { $0.unlock == .holiday("halloween") }!
        let earth = Skins.all.first { $0.id == "earth" }!
        XCTAssertTrue(Skins.isOwned(Skins.classic, stars: 0, holidaysDone: [], purchased: []))
        XCTAssertFalse(Skins.isOwned(sunny, stars: 9, holidaysDone: [], purchased: []))
        XCTAssertTrue(Skins.isOwned(sunny, stars: 10, holidaysDone: [], purchased: []))
        XCTAssertFalse(Skins.isOwned(pumpkin, stars: 90, holidaysDone: ["christmas"], purchased: []))
        XCTAssertTrue(Skins.isOwned(pumpkin, stars: 0, holidaysDone: ["halloween"], purchased: []))
        XCTAssertFalse(Skins.isOwned(earth, stars: 90, holidaysDone: [], purchased: []))
        XCTAssertTrue(Skins.isOwned(earth, stars: 0, holidaysDone: [], purchased: [Skins.packs[1].productID]))
    }

    func testAPaidMarbleIsTheOneInUseOnceItsPackIsBought() {
        let space = Skins.packs.first { $0.id == "space" }!
        XCTAssertEqual(Skins.inUse("earth", stars: 0, holidaysDone: [], purchased: [space.productID]).id, "earth", "bought: the game shows it")
        XCTAssertEqual(Skins.inUse("earth", stars: 0, holidaysDone: [], purchased: []).id, Skins.classic.id, "not bought (or refunded): Classic")
        XCTAssertEqual(Skins.inUse("no-such-marble", stars: 0, holidaysDone: [], purchased: [space.productID]).id, Skins.classic.id)
        for pack in Skins.packs {                                     // every paid marble can be used once its pack is bought
            for s in Skins.all where s.unlock == .pack(pack.id) {
                XCTAssertEqual(Skins.inUse(s.id, stars: 0, holidaysDone: [], purchased: [pack.productID]).id, s.id, s.id)
            }
        }
    }

    func testAHolidayCountsAsDoneWhenEveryLevelHasAStar() {
        let n = "test.\(UUID())"; let d = UserDefaults(suiteName: n)!; d.removePersistentDomain(forName: n)
        let p = ChallengeProgress(defaults: d)
        let xmas = Challenges.holiday.filter { $0.season == "christmas" }
        for c in xmas.dropLast() { p.record(c.id, stars: 1) }
        XCTAssertFalse(p.holidaysDone().contains("christmas"))
        p.record(xmas.last!.id, stars: 2)
        XCTAssertEqual(p.holidaysDone(), ["christmas"])
    }
}

final class ParentalGateTests: XCTestCase {
    func testQuestionsAreWrittenInWordsAndChecked() {
        for seed in 0..<50 {
            let q = ParentalGate.question(seed: seed)
            XCTAssertFalse(q.text.contains { $0.isNumber }, "numbers are written out, so a young child can't just read them: \(q.text)")
            XCTAssertTrue(ParentalGate.check(" \(q.answer) ", against: q))
            XCTAssertFalse(ParentalGate.check("\(q.answer + 1)", against: q))
            XCTAssertFalse(ParentalGate.check("", against: q))
            XCTAssertGreaterThanOrEqual(q.answer, 36)
        }
    }
}

@MainActor
final class StorePurchaseTests: XCTestCase {
    func testTheTestCatalogueSellsEveryPack() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Products", withExtension: "storekit"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let products = try XCTUnwrap(json["products"] as? [[String: Any]])
        XCTAssertEqual(Set(products.compactMap { $0["productID"] as? String }), Set(Skins.packs.map(\.productID)))
        XCTAssertTrue(products.allSatisfy { $0["type"] as? String == "NonConsumable" }, "packs are bought once and kept")
    }

    func testBuyingAPackUnlocksItAndRestoreKeepsIt() async throws {
        let session = try SKTestSession(configurationFileNamed: "Products")
        session.disableDialogs = true
        session.clearTransactions()
        let store = Store()
        try await storeKit("the product list") { await store.load() }
        try XCTSkipIf(store.products.isEmpty, "Apple's StoreKit test service couldn't load Products.storekit on this simulator (SKTestSession error); the catalogue itself is checked by testTheTestCatalogueSellsEveryPack")
        XCTAssertEqual(Set(store.products.map(\.id)), Set(Skins.packs.map(\.productID)), "every pack is on sale")
        let glass = try XCTUnwrap(store.products.first { $0.id == Skins.packs[0].productID })
        XCTAssertFalse(store.purchased.contains(glass.id))
        try await storeKit("the purchase") { await store.buy(glass) }
        XCTAssertTrue(store.purchased.contains(glass.id))
        let again = Store()
        try await storeKit("the restored purchases") { await again.refreshPurchases() }
        XCTAssertTrue(again.purchased.contains(glass.id), "a purchase is still owned after the app restarts")
    }

    /// Runs one StoreKit step. On a Mac with Xcode, Apple's StoreKit test service answers in moments; on some CI machines
    /// (GitHub's macOS runners) it never answers at all. Rather than hang until the test is killed, give it `seconds` and then
    /// skip, like the skip above for a catalogue that won't load. The step is raced against a timer instead of cancelled:
    /// a stuck StoreKit call doesn't respond to cancellation, so waiting for it to stop would hang just the same.
    private func storeKit(_ step: String, within seconds: Double = 20, _ work: @escaping @Sendable () async -> Void) async throws {
        let answered: Bool = await withCheckedContinuation { c in
            let once = Once()
            Task.detached { await work(); if once.claim() { c.resume(returning: true) } }       // off the main thread, so
            Task.detached {                                                                       // the timer fires even if
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))               // StoreKit holds it up
                if once.claim() { c.resume(returning: false) }
            }
        }
        if !answered {
            throw XCTSkip("Apple's StoreKit test service didn't answer \(step) within \(Int(seconds)) s on this machine (it does on a Mac with Xcode); the catalogue is checked by testTheTestCatalogueSellsEveryPack")
        }
    }
}

/// Lets only the first of two racers resume a continuation.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}
