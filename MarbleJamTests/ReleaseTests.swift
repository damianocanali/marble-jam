import XCTest
@testable import MarbleJam

/// What App Store upload and review check before anyone plays the game.
final class ReleaseTests: XCTestCase {
    private func info(_ key: String) -> Any? { Bundle.main.object(forInfoDictionaryKey: key) }

    /// The app's Info.plist as built, with the device-specific keys (`~ipad`, `~iphone`) as they are in the file: at run
    /// time the bundle folds them into the plain key for the device it runs on.
    private func builtInfoPlist() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Info", withExtension: "plist"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
    }

    func testInfoPlistIsReadyForTheAppStore() throws {
        XCTAssertEqual(info("ITSAppUsesNonExemptEncryption") as? Bool, false, "no encryption beyond iOS's own")
        XCTAssertEqual(info("CFBundleShortVersionString") as? String, "1.2", "raise it for every App Store update")
        XCTAssertEqual(info("CADisableMinimumFrameDurationOnPhone") as? Bool, true, "ProMotion iPhones can play the run at 120 frames a second")
        XCTAssertEqual(info("CFBundleDisplayName") as? String, "Marble Beats", "the generated keys are still there after the merge")
        XCTAssertNotNil(try builtInfoPlist()["UILaunchScreen"], "uploads built with the iOS 27 SDK need a launch screen (ITMS-90870)")
    }

    /// iOS 27 SDK (TN3192): UIRequiresFullScreen no longer keeps the app out of resizable windows, so the app is resizable
    /// on iPad, turns every way there (multitasking needs all four orientations, ITMS-90474) and stays portrait on iPhone.
    func testResizableOnIPadInEveryOrientation() throws {
        let plist = try builtInfoPlist()
        for key in ["UIRequiresFullScreen", "UIRequiresFullScreen~ipad", "UIRequiresFullScreenIgnoredStartingWithVersion"] {
            XCTAssertNil(plist[key], "\(key): the game handles any window size itself")
        }
        let all = ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown",
                   "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"]
        XCTAssertEqual(Set(plist["UISupportedInterfaceOrientations~ipad"] as? [String] ?? []), Set(all), "iPad: every orientation")
        let phone = plist["UISupportedInterfaceOrientations~iphone"] ?? plist["UISupportedInterfaceOrientations"]
        XCTAssertEqual(phone as? [String], ["UIInterfaceOrientationPortrait"], "iPhone: portrait")
        let here = info("UISupportedInterfaceOrientations") as? [String] ?? []          // what this device was given
        XCTAssertEqual(Set(here), UIDevice.current.userInterfaceIdiom == .pad ? Set(all) : ["UIInterfaceOrientationPortrait"])
    }

    func testPrivacyManifestDeclaresWhatTheAppUses() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"), "PrivacyInfo.xcprivacy ships in the app")
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((plist["NSPrivacyTrackingDomains"] as? [String])?.count, 0)
        XCTAssertEqual((plist["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0, "the developer collects no data")
        let apis = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let defaults = apis.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults" }
        XCTAssertEqual(defaults?["NSPrivacyAccessedAPITypeReasons"] as? [String], ["CA92.1"], "settings the app reads and writes for itself")
    }

    func testTheTestStoreCatalogueDoesNotShip() {
        XCTAssertNil(Bundle.main.url(forResource: "Products", withExtension: "storekit"), "only the tests and the Run scheme use it")
    }

    func testPacksFitAppStoreConnectLimits() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Products", withExtension: "storekit"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let products = try XCTUnwrap(json["products"] as? [[String: Any]])
        XCTAssertEqual(products.count, Skins.packs.count)
        for p in products {
            for l in (p["localizations"] as? [[String: Any]]) ?? [] {
                let name = l["displayName"] as? String ?? "", text = l["description"] as? String ?? ""
                XCTAssertLessThanOrEqual(name.count, 30, name)
                XCTAssertLessThanOrEqual(text.count, 45, "\(name): \(text)")
                XCTAssertFalse(text.isEmpty, name)
            }
        }
    }

    func testThePrivacyPolicyIsReadableInTheApp() {
        let text = PrivacyPolicy.text
        for phrase in ["does not collect", "iCloud", "Game Center", "purchases", "children"] {
            XCTAssertTrue(text.localizedCaseInsensitiveContains(phrase), phrase)
        }
        XCTAssertTrue(text.contains(AppLinks.email), "the policy gives the contact address")
        XCTAssertEqual(AppLinks.email, "support@marblebeats.com")
        XCTAssertEqual(AppLinks.support.absoluteString, "https://marblebeats.com/support/")
        XCTAssertEqual(AppLinks.privacy.absoluteString, "https://marblebeats.com/privacy/")
    }
}
