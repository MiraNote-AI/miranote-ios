import Foundation
import MiraNoteKit
import XCTest

/// What lets a share link open the app on a phone (ios #315, design.md
/// 8.4-8.5): the built app registers the `miranote` scheme that the web
/// page's "Open in MiraNote" opens, and the opt-in entitlement files for
/// universal links are MiraNote.entitlements plus the share host.
final class ShareLinkSetupTests: XCTestCase {
    private static let entitlements = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Entitlements")

    private static let associatedDomains = "com.apple.developer.associated-domains"

    private func entitlements(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.entitlements.appendingPathComponent("\(name).entitlements"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(plist as? [String: Any], name)
    }

    /// Without it, "Open in MiraNote" (`miranote://s/<token>`) does nothing.
    func testTheBuiltAppRegistersTheShareScheme() throws {
        let types = try XCTUnwrap(Bundle.main.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]])
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        XCTAssertTrue(schemes.contains(SharedLinkToken.scheme), "\(schemes)")
    }

    /// The default file keeps signing on a team whose App ID has no
    /// Associated Domains; the two link files add exactly the share host
    /// (the developer one skips Apple's CDN) and nothing else.
    func testTheLinkEntitlementsAreTheDefaultOnesPlusTheShareHost() throws {
        let base = try entitlements("MiraNote")
        XCTAssertNil(base[Self.associatedDomains])
        let host = "applinks:" + SharedLinkToken.host
        for (name, domain) in [("MiraNote+Links", host), ("MiraNote+LinksDev", host + "?mode=developer")] {
            var links = try entitlements(name)
            XCTAssertEqual(links.removeValue(forKey: Self.associatedDomains) as? [String], [domain], name)
            XCTAssertEqual(NSDictionary(dictionary: links), NSDictionary(dictionary: base), name)
        }
    }
}
