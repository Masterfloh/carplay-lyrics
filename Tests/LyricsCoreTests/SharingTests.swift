import Foundation
import XCTest
@testable import LyricsCore

final class SharingTests: XCTestCase {
    private let info: [String: Any] = ["LyricsAppGroup": "group.original", "LyricsKeychainSuffix": "org.example.shared"]

    func testRenamedGroupsAreFoundInTheProfile() throws {
        let plist: [String: Any] = ["Name": "Free profile", "Entitlements": [
            "com.apple.security.application-groups": ["group.original.TEAM123"], "keychain-access-groups": ["TEAM123.*", "TEAM123.org.other.shared"]]]
        let xml = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        // Real profiles have binary signature data around the XML.
        let entitlements = SharingCandidates.entitlements(inProfile: Data([0x30, 0x82, 0, 0xFF]) + xml + Data([0, 1, 2, 0xFE]))
        XCTAssertEqual(SharingCandidates.appGroups(info: info, entitlements: entitlements), ["group.original", "group.original.TEAM123"])
        XCTAssertEqual(SharingCandidates.keychainGroups(teamPrefix: "TEAM123", info: info, entitlements: entitlements),
                       ["TEAM123.org.example.shared", "TEAM123.org.other.shared", "org.example.shared"])
    }
    func testAppAndWidgetAgreeWhateverTheOrder() {
        var other = info; other["ALTAppGroups"] = ["group.z", "group.a", "group.original"]
        var reversed = info; reversed["ALTAppGroups"] = ["group.original", "group.a", "group.z", "group.a"]
        XCTAssertEqual(SharingCandidates.appGroups(info: other, entitlements: [:]), ["group.a", "group.original", "group.z"])
        XCTAssertEqual(SharingCandidates.appGroups(info: other, entitlements: [:]), SharingCandidates.appGroups(info: reversed, entitlements: [:]))
    }
    func testMissingAndBrokenProfiles() {
        for text in ["", "<?xml", "</plist><?xml", "<?xml broken </plist>", "<?xml version=\"1.0\"?><plist><array/></plist>"] {
            XCTAssertTrue(SharingCandidates.entitlements(inProfile: Data(text.utf8)).isEmpty, text)
        }
        XCTAssertEqual(SharingCandidates.appGroups(info: [:], entitlements: [:]), [])
        XCTAssertEqual(SharingCandidates.keychainGroups(teamPrefix: "TEAM", info: [:], entitlements: ["keychain-access-groups": ["TEAM.*"]]), [])
        XCTAssertEqual(SharingCandidates.keychainGroups(teamPrefix: nil, info: info, entitlements: [:]), ["org.example.shared"])
    }
}
