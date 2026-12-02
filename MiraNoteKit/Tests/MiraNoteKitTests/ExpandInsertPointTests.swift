import XCTest
@testable import MiraNoteKit

/// Where Expand's sentences go with words selected (#238 E3, design.md
/// Q2): the end of the sentence in which the selection ends. The table is
/// the 33 cases the rule was refined on (`expand-insert-point-cases.txt`),
/// one row each: the selection in [brackets], and the block with ^ at the
/// insert point. A `.whole` row is today's Expand: only whitespace follows
/// its insert point. The server trusts this split, so these rows are the
/// contract; a change to the rule is a change here plus a row.
final class ExpandInsertPointTests: XCTestCase {
    private struct Row {
        let name: String
        let marked: String
        let expected: String
        let whole: Bool

        static func insert(_ name: String, _ marked: String, _ expected: String) -> Row {
            Row(name: name, marked: marked, expected: expected, whole: false)
        }

        static func whole(_ name: String, _ marked: String, _ expected: String) -> Row {
            Row(name: name, marked: marked, expected: expected, whole: true)
        }
    }

    // swiftlint:disable line_length
    private static let rows: [Row] = [
        .whole("mid-sentence, last sentence",
               "we walked until the [lights came on] and the street went quiet.",
               "we walked until the lights came on and the street went quiet.^"),
        .insert("mid-sentence, first of three",
                "Lunch with [Mei] by the river. The ducks were loud. We stayed till dark.",
                "Lunch with Mei by the river.^ The ducks were loud. We stayed till dark."),
        .insert("selection ends at a sentence end",
                "[Lunch with Mei by the river.] The ducks were loud. We stayed till dark.",
                "Lunch with Mei by the river.^ The ducks were loud. We stayed till dark."),
        .insert("selection ends before the closing quote",
                "She said \"[see you tomorrow.]\" Then she left for the station.",
                "She said \"see you tomorrow.\"^ Then she left for the station."),
        .insert("selection inside a quote",
                "She said \"see [you] tomorrow.\" Then she left for the station.",
                "She said \"see you tomorrow.\"^ Then she left for the station."),
        .insert("abbreviation after the selection",
                "Met [someone] with Dr. Lee at noon. Then home.",
                "Met someone with Dr. Lee at noon.^ Then home."),
        .insert("selection is the abbreviation",
                "Met [Dr.] Lee at noon. Then home.",
                "Met Dr. Lee at noon.^ Then home."),
        .insert("decimal",
                "Ran [3.5] km before work. Legs hurt all day.",
                "Ran 3.5 km before work.^ Legs hurt all day."),
        .insert("ellipsis then lowercase",
                "I [waited]... and waited. Nothing came.",
                "I waited... and waited.^ Nothing came."),
        .insert("ellipsis then capital",
                "We stayed [till dark]... The end of a good day.",
                "We stayed till dark...^ The end of a good day."),
        .insert("lowercase casual sentences",
                "we walked [home]. the street was quiet. i slept well.",
                "we walked home.^ the street was quiet. i slept well."),
        .insert("question and exclamation run",
                "Can you believe [it]?! We laughed the whole way back.",
                "Can you believe it?!^ We laughed the whole way back."),
        .insert("line without an end mark",
                "Lunch with [Mei] by the river\nThe ducks were loud",
                "Lunch with Mei by the river^\nThe ducks were loud"),
        .insert("paragraphs",
                "Lunch with [Mei] by the river\n\nIn the evening we went to the market.",
                "Lunch with Mei by the river^\n\nIn the evening we went to the market."),
        .insert("list item mid-list",
                "Packing for Lisbon:\n- sunscreen\n- [hats]\n- towels\n\nFlight at 7.",
                "Packing for Lisbon:\n- sunscreen\n- hats\n- towels^\n\nFlight at 7."),
        .whole("list item, last item",
               "Packing for Lisbon:\n- sunscreen\n- [towels]",
               "Packing for Lisbon:\n- sunscreen\n- towels^"),
        .insert("emoji after the end",
                "Best [day] ever! \u{1F389} Then we went home.",
                "Best day ever! \u{1F389}^ Then we went home."),
        .insert("url in the sentence",
                "Booked [the hotel] on site.com for Friday. Cheap too.",
                "Booked the hotel on site.com for Friday.^ Cheap too."),
        .insert("selection across two sentences",
                "[Lunch with Mei. The ducks] were loud. We left early.",
                "Lunch with Mei. The ducks were loud.^ We left early."),
        .whole("trailing spaces after the last sentence",
               "Lunch with [Mei] by the river.   ",
               "Lunch with Mei by the river.^   "),
        .insert("zh mid-sentence, first of two",
                "\u{4ECA}\u{5929}\u{548C}[\u{5C0F}\u{7F8E}]\u{5728}\u{6CB3}\u{8FB9}\u{5403}\u{5348}\u{996D}\u{3002}\u{9E2D}\u{5B50}\u{5F88}\u{5435}\u{3002}",
                "\u{4ECA}\u{5929}\u{548C}\u{5C0F}\u{7F8E}\u{5728}\u{6CB3}\u{8FB9}\u{5403}\u{5348}\u{996D}\u{3002}^\u{9E2D}\u{5B50}\u{5F88}\u{5435}\u{3002}"),
        .insert("zh comma then end",
                "\u{4ECA}\u{5929}[\u{4E0B}\u{96E8}]\u{FF0C}\u{6211}\u{4EEC}\u{6CA1}\u{51FA}\u{95E8}\u{3002}\u{665A}\u{4E0A}\u{770B}\u{4E86}\u{7535}\u{5F71}\u{3002}",
                "\u{4ECA}\u{5929}\u{4E0B}\u{96E8}\u{FF0C}\u{6211}\u{4EEC}\u{6CA1}\u{51FA}\u{95E8}\u{3002}^\u{665A}\u{4E0A}\u{770B}\u{4E86}\u{7535}\u{5F71}\u{3002}"),
        .whole("zh closing quote",
               "\u{5979}\u{8BF4}\u{201C}[\u{660E}\u{5929}\u{89C1}]\u{3002}\u{201D}\u{7136}\u{540E}\u{8D70}\u{4E86}\u{3002}",
               "\u{5979}\u{8BF4}\u{201C}\u{660E}\u{5929}\u{89C1}\u{3002}\u{201D}\u{7136}\u{540E}\u{8D70}\u{4E86}\u{3002}^"),
        .insert("zh ellipsis is no end",
                "\u{6211}[\u{7B49}\u{4E86}\u{5F88}\u{4E45}]\u{2026}\u{2026}\u{4ED6}\u{7EC8}\u{4E8E}\u{6765}\u{4E86}\u{3002}\u{5F88}\u{5F00}\u{5FC3}\u{3002}",
                "\u{6211}\u{7B49}\u{4E86}\u{5F88}\u{4E45}\u{2026}\u{2026}\u{4ED6}\u{7EC8}\u{4E8E}\u{6765}\u{4E86}\u{3002}^\u{5F88}\u{5F00}\u{5FC3}\u{3002}"),
        .insert("ja corner bracket",
                "\u{5F7C}\u{5973}\u{306F}\u{300C}[\u{307E}\u{305F}\u{306D}]\u{3002}\u{300D}\u{3068}\u{8A00}\u{3063}\u{305F}\u{3002}\u{5E30}\u{3063}\u{305F}\u{3002}",
                "\u{5F7C}\u{5973}\u{306F}\u{300C}\u{307E}\u{305F}\u{306D}\u{3002}\u{300D}\u{3068}\u{8A00}\u{3063}\u{305F}\u{3002}^\u{5E30}\u{3063}\u{305F}\u{3002}"),
        .insert("en quote then lowercase speaker",
                "\"[Hi]!\" she said, and we hugged. Then lunch.",
                "\"Hi!\" she said, and we hugged.^ Then lunch."),
        .insert("en parenthesis sentence",
                "We left [early]. (It was cold.) Then we found a cafe.",
                "We left early.^ (It was cold.) Then we found a cafe."),
        .whole("#132 beta note, no full stop",
               "Met [Dr. Lin] for my checkup today",
               "Met Dr. Lin for my checkup today^"),
        .whole("#139 beta note, stops on and",
               "Took the [kids] to the beach this afternoon and",
               "Took the kids to the beach this afternoon and^"),
        .whole("#132 beta note, list",
               "Packing for Lisbon:\n- [sunscreen]\n- hats\n- towels",
               "Packing for Lisbon:\n- sunscreen\n- hats\n- towels^"),
        .insert("line that ends on and, mid-block",
                "Took the [kids] to the beach and\nThe water was cold.",
                "Took the kids to the beach and^\nThe water was cold."),
        .insert("zh no final mark",
                "\u{6211}\u{4EEC}\u{53BB}\u{4E86}[\u{516C}\u{56ED}]\u{FF01}\u{592A}\u{5F00}\u{5FC3}\u{4E86}",
                "\u{6211}\u{4EEC}\u{53BB}\u{4E86}\u{516C}\u{56ED}\u{FF01}^\u{592A}\u{5F00}\u{5FC3}\u{4E86}"),
        .insert("mixed zh with English end",
                "\u{4ECA}\u{5929}[deploy]\u{4E86}\u{65B0}\u{7248}\u{672C}OK.\u{7136}\u{540E}\u{4E0B}\u{73ED}\u{3002}",
                "\u{4ECA}\u{5929}deploy\u{4E86}\u{65B0}\u{7248}\u{672C}OK.^\u{7136}\u{540E}\u{4E0B}\u{73ED}\u{3002}")
    ]
    // swiftlint:enable line_length

    /// A [bracketed] row's block, and its selection in UTF-16.
    private struct Unmarked {
        let block: String
        let selected: String
        let selection: NSRange

        init(_ marked: String) {
            let open = marked.firstIndex(of: "[")!
            let close = marked.firstIndex(of: "]")!
            selected = String(marked[marked.index(after: open)..<close])
            block = String(marked[..<open]) + selected + String(marked[marked.index(after: close)...])
            selection = NSRange(location: marked[..<open].utf16.count, length: selected.utf16.count)
        }
    }

    func testTheThirtyThreeCases() throws {
        XCTAssertEqual(Self.rows.count, 33)
        for row in Self.rows {
            let unmarked = Unmarked(row.marked)
            let (block, selection, selected) = (unmarked.block, unmarked.selection, unmarked.selected)
            let caret = try XCTUnwrap(row.expected.firstIndex(of: "^"), row.name)
            XCTAssertEqual(block, row.expected.replacingOccurrences(of: "^", with: ""), row.name)
            let point = row.expected[..<caret].utf16.count

            let scope = try XCTUnwrap(TextSelectionScope(block: block, selection: selection), row.name)
            let end = String.Index(utf16Offset: NSMaxRange(scope.range), in: block)
            let found = ExpandInsertPoint.insertPoint(in: block, selectionEnd: end)
            XCTAssertEqual(found.utf16Offset(in: block), point, "\(row.name): the insert point")

            let split = ExpandInsertPoint.split(block: block, selection: selection)
            if row.whole {
                XCTAssertEqual(split, .wholeBlock, row.name)
                continue
            }
            guard case let .insert(before, words, untilInsert, after, at) = split else {
                XCTFail("\(row.name): expected insert mode, got \(split)")
                continue
            }
            XCTAssertEqual(words, selected, row.name)
            XCTAssertEqual(before + words + after, block, row.name)
            XCTAssertTrue(after.hasPrefix(untilInsert), row.name)
            XCTAssertEqual(before + words + untilInsert, String(row.expected[..<caret]), row.name)
            XCTAssertEqual(at, point, row.name)
        }
    }

    // MARK: Edges

    private let lunch = "Lunch with Mei by the river. The ducks were loud."

    /// A caret, only whitespace, the whole block, and words an input
    /// method is still composing are today's Expand.
    func testNoWordsOrTheWholeBlockIsTodaysExpand() {
        let block = lunch
        let everything = NSRange(location: 0, length: block.utf16.count)
        XCTAssertEqual(ExpandInsertPoint.split(block: block, selection: NSRange(location: 11, length: 0)), .wholeBlock)
        XCTAssertEqual(ExpandInsertPoint.split(block: block, selection: NSRange(location: 28, length: 1)), .wholeBlock)
        XCTAssertEqual(ExpandInsertPoint.split(block: block, selection: everything), .wholeBlock)
        XCTAssertEqual(ExpandInsertPoint.split(block: block + "\n", selection: everything), .wholeBlock)
        let mei = NSRange(location: 11, length: 3)
        let composing = ExpandInsertPoint.split(block: block, selection: mei, composing: true)
        XCTAssertEqual(composing, .wholeBlock)
        XCTAssertEqual(ExpandInsertPoint.split(nil), .wholeBlock)
    }

    /// Only the selection's end matters, after the trim and the widening:
    /// part of "Mei", or "Mei" with the spaces around it, splits as "Mei".
    func testTrimmedAndWidenedSelectionsSplitAsTheWords() {
        let mei = ExpandInsertPoint.split(block: lunch, selection: NSRange(location: 11, length: 3))
        XCTAssertEqual(ExpandInsertPoint.split(block: lunch, selection: NSRange(location: 11, length: 1)), mei)
        XCTAssertEqual(ExpandInsertPoint.split(block: lunch, selection: NSRange(location: 10, length: 5)), mei)
        XCTAssertEqual(mei, .insert(before: "Lunch with ", selected: "Mei", untilInsert: " by the river.",
                                    after: " by the river. The ducks were loud.", at: 28))
    }

    /// A line break written as CRLF is one Character: the insert point is
    /// just before it.
    func testACRLFLineEndIsTheInsertPoint() {
        let block = "Lunch with Mei by the river\r\nThe ducks were loud"
        let split = ExpandInsertPoint.split(block: block, selection: NSRange(location: 11, length: 3))
        XCTAssertEqual(split, .insert(before: "Lunch with ", selected: "Mei", untilInsert: " by the river",
                                      after: " by the river\r\nThe ducks were loud", at: 27))
    }

    /// The service takes at most 4000 code points of `until_insert`: a
    /// longer run before the insert point cannot be sent in insert mode,
    /// so it is today's Expand.
    func testARunPastTheServicesCapBeforeTheInsertPointIsTodaysExpand() {
        let long = "Lunch with Mei " + String(repeating: "x", count: 3999) + ". The ducks were loud."
        let fits = "Lunch with Mei " + String(repeating: "x", count: 3998) + ". The ducks were loud."
        XCTAssertEqual(ExpandInsertPoint.split(block: long, selection: NSRange(location: 11, length: 3)), .wholeBlock)
        guard case let .insert(_, _, untilInsert, _, _) = ExpandInsertPoint.split(
            block: fits, selection: NSRange(location: 11, length: 3)
        ) else { return XCTFail("expected insert mode") }
        XCTAssertEqual(untilInsert.unicodeScalars.count, 4000)
    }

    // MARK: The request and the splice

    /// The request is cut to the service's 4000 code points on each far
    /// side; the splice is built from the block's full words, and selects
    /// the added words without the joint's spaces.
    func testTheRequestIsCutAndTheSpliceUsesTheFullBlock() throws {
        let opening = String(repeating: "a", count: 4100) + ". "
        let closing = " " + String(repeating: "b", count: 4100) + "."
        let block = opening + lunch + closing
        let split = ExpandInsertPoint.split(
            block: block, selection: NSRange(location: opening.utf16.count + 11, length: 3)
        )
        let request = try XCTUnwrap(split.request)
        XCTAssertEqual(request.before.unicodeScalars.count, 4000)
        XCTAssertTrue((opening + "Lunch with ").hasSuffix(request.before), "the near side is kept")
        XCTAssertEqual(request.text, "Mei")
        XCTAssertEqual(request.untilInsert, " by the river.")
        XCTAssertEqual(request.after.unicodeScalars.count, 4000)
        XCTAssertTrue((" by the river. The ducks were loud." + closing).hasPrefix(request.after))
        XCTAssertEqual(request.head, request.before + "Mei by the river.")
        XCTAssertEqual(request.tail, String(request.after.dropFirst(" by the river.".count)))

        let (text, range) = try XCTUnwrap(split.splice(" It felt like old times."))
        let middle = "Lunch with Mei by the river. It felt like old times. The ducks were loud."
        XCTAssertEqual(text, opening + middle + closing)
        XCTAssertEqual((text as NSString).substring(with: range), "It felt like old times.")
        XCTAssertNil(ExpandSplit.wholeBlock.request)
        XCTAssertNil(ExpandSplit.wholeBlock.splice(" It felt like old times."))
    }

    /// Emoji and Han outside the Basic Multilingual Plane take two UTF-16
    /// units: `at` and the splice's range count them.
    func testOffsetsCountUTF16() throws {
        let block = "\u{1F389}\u{20BB7} Lunch with Mei. Then home."
        let mei = (block as NSString).range(of: "Mei")
        let split = ExpandInsertPoint.split(block: block, selection: mei)
        guard case let .insert(_, _, untilInsert, _, at) = split else { return XCTFail("got \(split)") }
        XCTAssertEqual(untilInsert, ".")
        XCTAssertEqual(at, NSMaxRange(mei) + 1)
        let (text, range) = try XCTUnwrap(split.splice(" Added by Mira."))
        XCTAssertEqual((text as NSString).substring(with: range), "Added by Mira.")
        XCTAssertEqual(range.location, at + 1)
    }

    // MARK: The mock

    /// The mock's insert follows the service's joints: one space after an
    /// English sentence end, none after a Chinese one, its own line after
    /// a line with no end mark or a list, one space before words that
    /// follow with none.
    func testTheMockAddsWithTheServicesJoints() {
        XCTAssertEqual(MockTextTransformService.added(after: "Lunch with Mei by the river.", before: " The ducks"),
                       " Added by Mira.")
        XCTAssertEqual(MockTextTransformService.added(after: "She said \"see you tomorrow.\"", before: " Then"),
                       " Added by Mira.")
        XCTAssertEqual(MockTextTransformService.added(after: "Lunch with Mei by the river.", before: "The ducks"),
                       " Added by Mira. ")
        XCTAssertEqual(MockTextTransformService.added(after: "Lunch with Mei by the river", before: "\nThe ducks"),
                       "\nAdded by Mira.")
        XCTAssertEqual(MockTextTransformService.added(after: "- sunscreen\n- hats", before: "\n\nFlight at 7."),
                       "\nAdded by Mira.")
        XCTAssertEqual(MockTextTransformService.added(after: "\u{5348}\u{996D}\u{3002}", before: "\u{9E2D}\u{5B50}"),
                       "Added by Mira.")
    }

    /// PR 3's UI test 6 reads this: "Mei" selected, Expand.
    func testTheMockExpandsAfterTheSentence() async throws {
        let split = ExpandInsertPoint.split(block: lunch, selection: NSRange(location: 11, length: 3))
        let added = try await MockTextTransformService().expand(inserting: try XCTUnwrap(split.request))
        let (text, range) = try XCTUnwrap(split.splice(added))
        XCTAssertEqual(text, "Lunch with Mei by the river. Added by Mira. The ducks were loud.")
        XCTAssertEqual((text as NSString).substring(with: range), "Added by Mira.")
    }
}
