import XCTest
@testable import MiraNoteKit

/// ios #318 (IOS-3): which URLs are share links, and which tokens the
/// server could take (api #174: 43 characters of base64url).
final class SharedLinkTokenTests: XCTestCase {
    private let token = "Xb3kQ9-r_T0aZ8mNpL2vW7yH4cD6eF1gJ5uK0oS3tA9"

    private func url(_ text: String) -> URL { URL(string: text)! }

    func testBothLinkFormsGiveTheToken() {
        XCTAssertEqual(token.count, 43)
        XCTAssertEqual(SharedLinkToken.token(in: url("https://share.miranote.app/s/\(token)")), token)
        XCTAssertEqual(SharedLinkToken.token(in: url("miranote://s/\(token)")), token)
        // As messaging apps and the web page may pass them on.
        XCTAssertEqual(SharedLinkToken.token(in: url("https://share.miranote.app/s/\(token)/")), token)
        XCTAssertEqual(SharedLinkToken.token(in: url("https://share.miranote.app/s/\(token)?utm=x")), token)
        XCTAssertEqual(SharedLinkToken.token(in: url("HTTPS://Share.MiraNote.app/s/\(token)")), token)
        XCTAssertEqual(SharedLinkToken.token(in: url("MIRANOTE://s/\(token)")), token)
    }

    func testOtherURLsAreNotOurs() {
        for other in [
            "http://share.miranote.app/s/\(token)",
            "https://miranote.app/s/\(token)",
            "https://share.miranote.app.evil.test/s/\(token)",
            "https://share.miranote.app/x/\(token)",
            "https://share.miranote.app/s/",
            "https://share.miranote.app/s/\(token)/more",
            "https://share.miranote.app/",
            "miranote://x/\(token)",
            "miranote://s/",
            "miranote://s",
            "otherapp://s/\(token)",
            "mailto:ann@example.com"
        ] {
            XCTAssertNil(SharedLinkToken.token(in: url(other)), other)
        }
    }

    func testATokenIs43Base64URLCharacters() {
        XCTAssertTrue(SharedLinkToken.isValid(token))
        XCTAssertTrue(SharedLinkToken.isValid(String(repeating: "-", count: 21) + String(repeating: "_", count: 22)))
        XCTAssertFalse(SharedLinkToken.isValid(String(token.dropLast())), "42")
        XCTAssertFalse(SharedLinkToken.isValid(token + "A"), "44")
        XCTAssertFalse(SharedLinkToken.isValid(String(token.dropLast()) + "="), "padding")
        XCTAssertFalse(SharedLinkToken.isValid(String(token.dropLast()) + "+"), "base64, not base64url")
        XCTAssertFalse(SharedLinkToken.isValid(String(token.dropLast()) + "\n"), "a trailing newline")
        XCTAssertFalse(SharedLinkToken.isValid(String(token.dropLast()) + "\u{00E9}"), "not ASCII")
        XCTAssertFalse(SharedLinkToken.isValid(""))
        // A link cut short still reads as a share link: the app says it no
        // longer works, and asks the server nothing.
        XCTAssertEqual(SharedLinkToken.token(in: url("https://share.miranote.app/s/Xb3k")), "Xb3k")
    }

    func testAPastedLinkIsFoundInTheText() {
        XCTAssertEqual(SharedLinkToken.token(inText: "https://share.miranote.app/s/\(token)"), token)
        XCTAssertEqual(SharedLinkToken.token(inText: "  miranote://s/\(token)\n"), token)
        XCTAssertEqual(SharedLinkToken.token(inText: "Join Lisbon: https://share.miranote.app/s/\(token)."), token)
        XCTAssertEqual(SharedLinkToken.token(inText: "<https://share.miranote.app/s/\(token)>"), token)
        XCTAssertNil(SharedLinkToken.token(inText: "Lisbon, May"))
        XCTAssertNil(SharedLinkToken.token(inText: "https://example.com/s/\(token)"))
        XCTAssertNil(SharedLinkToken.token(inText: ""))
    }
}
