import Foundation

/// A share link's token (design.md 1.2, 8.5; api #174's link tokens): the
/// last part of `https://share.miranote.app/s/<token>` (the universal
/// link) or `miranote://s/<token>` (the web page's "Open in MiraNote").
public enum SharedLinkToken {
    /// base64url of 32 bytes, without padding.
    public static let length = 43
    public static let host = "share.miranote.app"
    public static let scheme = "miranote"

    /// Exactly 43 characters of `[A-Za-z0-9_-]`, as the server reads a
    /// token: anything else is refused before any call.
    public static func isValid(_ token: String) -> Bool {
        token.utf8.count == length && token.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"):
                return true
            default:
                return false
            }
        }
    }

    /// The token of a share link in either form, as it stands (check it
    /// with `isValid`: a link cut short still reads as a share link); nil
    /// for every other URL, which is not ours to open. A query or a
    /// trailing slash, as messaging apps sometimes add, is ignored.
    public static func token(in url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased() else { return nil }
        var path = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if path.last == "", path.count > 2 { path.removeLast() }
        switch (scheme, host) {
        case ("https", Self.host):
            guard path.count == 3, path[0].isEmpty, path[1] == "s", !path[2].isEmpty else { return nil }
            return path[2]
        case (Self.scheme, "s"):
            guard path.count == 2, path[0].isEmpty, !path[1].isEmpty else { return nil }
            return path[1]
        default:
            return nil
        }
    }

    /// The first share link in what the writer pasted: the link alone, or
    /// a message around it ("Join Lisbon: https://...").
    public static func token(inText text: String) -> String? {
        for word in text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }) {
            let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: "<>\"'()[],."))
            if let url = URL(string: trimmed), let token = token(in: url) { return token }
        }
        return nil
    }
}
