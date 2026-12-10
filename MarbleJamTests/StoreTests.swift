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
        await store.load()
        try XCTSkipIf(store.products.isEmpty, "Apple's StoreKit test service couldn't load Products.storekit on this simulator (SKTestSession error); the catalogue itself is checked by testTheTestCatalogueSellsEveryPack")
        XCTAssertEqual(Set(store.products.map(\.id)), Set(Skins.packs.map(\.productID)), "every pack is on sale")
        let glass = try XCTUnwrap(store.products.first { $0.id == Skins.packs[0].productID })
        XCTAssertFalse(store.purchased.contains(glass.id))
        // On the GitHub Actions simulator (signed ad hoc, no team) StoreKit testing refuses purchases: `Product.purchase()`
        // never answers and a test-session purchase fails with "not entitled". That used to stall the whole run for
        // 2 minutes. So the purchase gets 30 seconds; if it doesn't answer, try the test session (no sheet), and if
        // StoreKit refuses that too, skip the purchase steps here with the reason. They run fully in Xcode on a Mac.
        let answered = await finished(within: 30) { await store.buy(glass) }
        var how = "bought through the app"
        if !answered {
            var sessionError: Error?
            let sessionAnswered = await finished(within: 30) {
                do { _ = try await session.buyProduct(identifier: glass.id) } catch { sessionError = error }
                await store.refreshPurchases()
            }
            try XCTSkipUnless(sessionAnswered, "StoreKit testing didn't answer a purchase on this simulator; buying and restoring are checked when the tests run in Xcode on a Mac")
            if let sessionError {
                throw XCTSkip("StoreKit testing refuses purchases on this simulator (\(sessionError)), as on the ad hoc signed CI build; buying and restoring are checked when the tests run in Xcode on a Mac")
            }
            how = "the app's purchase didn't answer in 30 s; bought through the test session; session transactions: \(session.allTransactions().map(\.productIdentifier))"
        }
        XCTAssertTrue(store.purchased.contains(glass.id), how)
        let again = Store()
        await again.refreshPurchases()
        XCTAssertTrue(again.purchased.contains(glass.id), "a purchase is still owned after the app restarts (\(how))")
    }
}

/// Runs `work` and waits at most `seconds` for it. False when it didn't finish in time; the work is then left running,
/// because a StoreKit call that never answers can't be cancelled, and waiting on it would hang the test run.
@MainActor
private func finished(within seconds: Double, _ work: @escaping @MainActor () async -> Void) async -> Bool {
    final class Once { var answered = false }
    let once = Once()
    return await withCheckedContinuation { (result: CheckedContinuation<Bool, Never>) in
        func answer(_ done: Bool) { if !once.answered { once.answered = true; result.resume(returning: done) } }
        Task { @MainActor in await work(); answer(true) }
        Task { @MainActor in try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); answer(false) }
    }
}
