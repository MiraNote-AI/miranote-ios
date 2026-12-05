import XCTest
@testable import MiraNoteKit

/// Selected words in the block being written (#238): widened to whole
/// words, trimmed, and split from the rest of the block by UTF-16 ranges
/// as the field gives them. Non-ASCII is written as escapes (committed
/// source stays ASCII).
final class TextSelectionScopeTests: XCTestCase {
    private let walk = "we walked until the lights came on"

    private func range(of words: String, in block: String) -> NSRange {
        (block as NSString).range(of: words)
    }

    // MARK: Widening

    func testPartOfAWordWidensToTheWholeWord() throws {
        let parts = [20, 21, 22].map { NSRange(location: $0, length: 24 - $0) }
        for part in parts {
            let scope = try XCTUnwrap(TextSelectionScope(block: walk, selection: part))
            XCTAssertEqual(scope.selected, "lights", "\(part)")
            XCTAssertEqual(scope.range, NSRange(location: 20, length: 6))
            XCTAssertEqual(scope.before, "we walked until the ")
            XCTAssertEqual(scope.after, " came on")
        }
        let across = try XCTUnwrap(TextSelectionScope(block: walk, selection: NSRange(location: 22, length: 7)))
        XCTAssertEqual(across.selected, "lights came", "both ends widen")
    }

    func testAnApostropheInsideAWordIsPartOfIt() throws {
        let block = "I don't know, she\u{2019}s late."
        let dont = try XCTUnwrap(TextSelectionScope(block: block, selection: NSRange(location: 2, length: 3)))
        XCTAssertEqual(dont.selected, "don't")
        let shes = try XCTUnwrap(TextSelectionScope(block: block, selection: range(of: "s late", in: block)))
        XCTAssertEqual(shes.selected, "she\u{2019}s late")
        let quoted = "say 'hi' now"
        let hi = try XCTUnwrap(TextSelectionScope(block: quoted, selection: range(of: "h", in: quoted)))
        XCTAssertEqual(hi.selected, "hi", "a quote around a word is not part of it")
    }

    /// Han and kana have no spaces between words: kept as selected. A
    /// Latin word inside Chinese still widens, up to the Han.
    func testChineseAndJapaneseAreKeptAsSelected() throws {
        let lunch = "\u{4ECA}\u{5929}\u{548C}\u{5C0F}\u{7F8E}\u{5728}\u{6CB3}\u{8FB9}\u{5403}\u{5348}\u{996D}\u{3002}"
        let partOfAName = try XCTUnwrap(TextSelectionScope(block: lunch, selection: NSRange(location: 4, length: 2)))
        XCTAssertEqual(partOfAName.selected, "\u{7F8E}\u{5728}")
        XCTAssertEqual(partOfAName.range, NSRange(location: 4, length: 2))

        let kana = "\u{307E}\u{305F}\u{306D}\u{3068}\u{8A00}\u{3063}\u{305F}"
        let mata = try XCTUnwrap(TextSelectionScope(block: kana, selection: NSRange(location: 1, length: 1)))
        XCTAssertEqual(mata.selected, "\u{305F}")

        let mixed = "\u{4ECA}\u{5929}deploy\u{4E86}\u{65B0}\u{7248}\u{672C}"
        let deploy = try XCTUnwrap(TextSelectionScope(block: mixed, selection: NSRange(location: 3, length: 2)))
        XCTAssertEqual(deploy.selected, "deploy")
        XCTAssertEqual(deploy.range, NSRange(location: 2, length: 6))
    }

    // MARK: Trimming and the splice

    func testSpacesAreTrimmedAndComeBackAroundTheSplice() throws {
        let block = "we walked\n lights \ncame on"
        let scope = try XCTUnwrap(TextSelectionScope(block: block, selection: NSRange(location: 9, length: 9)))
        XCTAssertEqual(scope.selected, "lights")
        XCTAssertEqual(scope.before, "we walked\n ")
        XCTAssertEqual(scope.after, " \ncame on")
        XCTAssertEqual(scope.range, NSRange(location: 11, length: 6))

        let (text, range) = scope.splice("(cleaned -- mock) lights")
        XCTAssertEqual(text, "we walked\n (cleaned -- mock) lights \ncame on")
        XCTAssertEqual(range, NSRange(location: 11, length: 24))
        XCTAssertEqual((text as NSString).substring(with: range), "(cleaned -- mock) lights")
    }

    func testTheSpliceDropsTheReplacementsOwnSpacesAndReturnsItsRange() throws {
        let scope = try XCTUnwrap(TextSelectionScope(block: walk, selection: range(of: "lights", in: walk)))
        let (text, range) = scope.splice("  streetlamps\n")
        XCTAssertEqual(text, "we walked until the streetlamps came on")
        XCTAssertEqual(range, NSRange(location: 20, length: 11))
        XCTAssertEqual(scope.before + scope.selected + scope.after, walk, "the scope is the block")
    }

    // MARK: No scope, the whole block

    func testNoWordsSelectedIsNoScope() {
        XCTAssertNil(TextSelectionScope(block: walk, selection: NSRange(location: 20, length: 0)), "a caret")
        XCTAssertNil(TextSelectionScope(block: "we walked   home", selection: NSRange(location: 9, length: 3)),
                     "spaces")
        XCTAssertNil(TextSelectionScope(block: "we walked\n\nhome", selection: NSRange(location: 9, length: 2)),
                     "line breaks")
        XCTAssertNil(TextSelectionScope(block: walk, selection: NSRange(location: 20, length: 6), composing: true),
                     "an input method composing")
        XCTAssertNil(TextSelectionScope(block: walk, selection: NSRange(location: NSNotFound, length: 0)))
        XCTAssertNil(TextSelectionScope(block: walk, selection: NSRange(location: 40, length: 2)), "past the end")
        XCTAssertNil(TextSelectionScope(block: "", selection: NSRange(location: 0, length: 1)))
    }

    func testTheWholeBlockIsMarkedSo() throws {
        let all = try XCTUnwrap(TextSelectionScope(block: walk, selection: NSRange(location: 0, length: 34)))
        XCTAssertTrue(all.isWholeBlock)
        let paragraph = "  \(walk)\n"
        let tripleTap = try XCTUnwrap(TextSelectionScope(
            block: paragraph, selection: NSRange(location: 0, length: paragraph.utf16.count)
        ))
        XCTAssertTrue(tripleTap.isWholeBlock, "a triple tap takes the line break too")
        XCTAssertEqual(tripleTap.selected, walk)

        let start = try XCTUnwrap(TextSelectionScope(block: walk, selection: range(of: "we walked", in: walk)))
        XCTAssertFalse(start.isWholeBlock)
        XCTAssertEqual(start.before, "", "touching the start")
        let end = try XCTUnwrap(TextSelectionScope(block: walk, selection: range(of: "came on", in: walk)))
        XCTAssertFalse(end.isWholeBlock)
        XCTAssertEqual(end.after, "", "touching the end")
        XCTAssertEqual(end.surroundings, TextSurroundings(before: "we walked until the lights ", after: ""))
    }

    // MARK: UTF-16

    /// Ranges are UTF-16, as the field counts: an emoji, a flag, a family
    /// and Han outside the Basic Multilingual Plane take several units. A
    /// range that ends inside one of them takes all of it.
    func testRangesCountUTF16OverEmojiAndCJK() throws {
        let family = "\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        let block = "\u{1F389} Best day with \(family) and \u{20BB7}\u{91CE}\u{5BB6} \u{1F1EF}\u{1F1F5} ever"
        let day = try XCTUnwrap(TextSelectionScope(block: block, selection: range(of: "day", in: block)))
        XCTAssertEqual(day.range, NSRange(location: 8, length: 3))
        XCTAssertEqual(day.selected, "day")

        let familyRange = range(of: family, in: block)
        let halfFamily = NSRange(location: familyRange.location + 1, length: 2)
        let wholeFamily = try XCTUnwrap(TextSelectionScope(block: block, selection: halfFamily))
        XCTAssertEqual(wholeFamily.selected, family)
        XCTAssertEqual(wholeFamily.range, familyRange)

        let han = range(of: "\u{20BB7}", in: block)
        XCTAssertEqual(han.length, 2)
        let firstHalf = NSRange(location: han.location, length: 1)
        let halfHan = try XCTUnwrap(TextSelectionScope(block: block, selection: firstHalf))
        XCTAssertEqual(halfHan.selected, "\u{20BB7}", "Han is not widened past the character")

        let ever = try XCTUnwrap(TextSelectionScope(block: block, selection: range(of: "ev", in: block)))
        XCTAssertEqual(ever.selected, "ever")
        XCTAssertEqual(NSMaxRange(ever.range), block.utf16.count)
        let (text, newRange) = ever.splice("always")
        XCTAssertEqual((text as NSString).substring(with: newRange), "always")
        XCTAssertTrue(text.hasSuffix("\u{1F1EF}\u{1F1F5} always"))
    }

    // MARK: What is sent around the words

    /// Each side is cut to the service's 4000 code points on its far side,
    /// at whole Characters: e + combining acute is one Character but two
    /// code points, and is never split. The full words stay for the splice.
    func testTheSidesAreCutOnTheirFarSidesAtWholeCharacters() throws {
        let accent = "e\u{301}"
        let before = "a" + String(repeating: accent, count: 2000) + " "
        let after = " " + String(repeating: "x", count: 3998) + accent + " tail"
        let block = before + "lights" + after
        let scope = try XCTUnwrap(TextSelectionScope(block: block, selection: range(of: "lights", in: block)))
        XCTAssertEqual(scope.before, before)
        XCTAssertEqual(scope.after, after)

        let sent = scope.surroundings
        XCTAssertEqual(sent.before.unicodeScalars.count, 3999)
        XCTAssertEqual(sent.before, String(repeating: accent, count: 1999) + " ", "the near side is kept")
        XCTAssertEqual(sent.after, " " + String(repeating: "x", count: 3998), "no half accent")

        let short = TextSurroundings(before: "we walked until the ", after: " came on")
        XCTAssertEqual(short.before, "we walked until the ")
        XCTAssertEqual(short.after, " came on")
        let exact = String(repeating: "\u{4E00}", count: 4000)
        XCTAssertEqual(TextSurroundings(before: exact, after: exact), TextSurroundings(before: exact, after: exact))
        XCTAssertEqual(TextSurroundings(before: exact + "\u{4E00}", after: "").before, exact, "Han counts one each")

        let (text, _) = scope.splice("streetlamps")
        XCTAssertEqual(text, before + "streetlamps" + after, "the splice uses the full words")
    }

    // MARK: The mock

    /// Under -UITEST, selected words are answered distinctly, and whole
    /// blocks as before.
    func testTheMockAnswersSelectedWordsDistinctly() async throws {
        let mock = MockTextTransformService()
        let around = TextSurroundings(before: "we walked until the ", after: " came on")
        let cleaned = try await mock.transform("lights", mode: .clean, around: around)
        XCTAssertEqual(cleaned, "(cleaned -- mock) lights")
        let rewritten = try await mock.rewrite("lights", instruction: "warmer", around: around)
        XCTAssertEqual(rewritten, "(rewritten -- mock) lights")
        let wholeClean = try await mock.transform(walk + " ", mode: .clean)
        XCTAssertEqual(wholeClean, walk, "unchanged: the block, trimmed")
        let wholeExpand = try await mock.transform(walk, mode: .expand)
        XCTAssertEqual(wholeExpand, walk + "\n\n(expanded draft -- mock)")
        do {
            _ = try await mock.transform("lights", mode: .polish, around: around)
            XCTFail("Polish takes whole blocks")
        } catch {
            XCTAssertEqual(error as? SelectedWordsUnsupported, SelectedWordsUnsupported(mode: .polish))
        }
    }
}
