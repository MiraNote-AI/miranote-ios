import XCTest
@testable import MiraNoteKit

/// The repeat tests of a theme in trouble -- its photos unreadable (still
/// in iCloud; user decision 11-30), or round 2 or the compose erring on its
/// request (owner decision C, 12-02) -- and their fixtures.
class PushSchedulerTroubleCase: PushSchedulerThemeCase {
    /// The photos round 2 cannot read.
    let roundUnreadable = PhotoSwitch()

    static let roundTwoUnreadable = "First: no photo could be read for round 2"
    static let rested = "First: photos unreadable or request erred 3 times in a row"

    /// First ranked above Second; three life pushes delivered: tonight is a
    /// repeat turn. Returns First's photos.
    @discardableResult
    func twoThemes() throws -> [String] {
        let first = try seed("f", days: Array(10...21))
        let second = try seed("s", days: Array(10...17))
        try themeLibrary.save([big("first", name: "First", members: first),
                               big("second", name: "Second", members: second)])
        try deliveredLife(3)
        return first
    }

    /// A scheduler whose round 2 cannot read `roundUnreadable`'s photos.
    func reading() -> PushScheduler {
        let unreadable = roundUnreadable
        return makeScheduler(themeEngine: engine(imageData: { id in
            unreadable.contains(id) ? nil : PushSchedulerThemeCase.bigJPEG
        }))
    }

    var lastNight: ScheduleRun.RepeatNight? { log.runs().first?.repeatNights?.first }

    /// One run that ends in trouble for First, then three hours on (past the backoff).
    func troubledRun(_ scheduler: PushScheduler, _ count: Int, reason: String,
                     file: StaticString = #filePath, line: UInt = #line) async throws {
        let began = clock.now
        await scheduler.appBecameActive()
        XCTAssertTrue(themeTries.load().isEmpty, "trouble \(count): no theme rests", file: file, line: line)
        // Set when the turn failed: the run's compose polls move the clock on a few seconds.
        let since = try XCTUnwrap(state.load().repeatUnavailableAt, "trouble \(count): held back",
                                  file: file, line: line)
        XCTAssertTrue((began...clock.now).contains(since), file: file, line: line)
        XCTAssertEqual(state.load().repeatTroubles, ["first": count], file: file, line: line)
        let night = try XCTUnwrap(lastNight, file: file, line: line)
        XCTAssertEqual(night.outcome, .unavailable, file: file, line: line)
        XCTAssertEqual(night.tries.last, reason, file: file, line: line)
        clock.advance(PushScheduler.repeatBackoff)
    }

    /// The third troubled ending in a row: First rests at once, no
    /// backoff is set, its count is gone and the night is a life night.
    func assertRested(since held: Date?, reason: String,
                      file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(Set(themeTries.load().keys), ["first"], "First rests", file: file, line: line)
        XCTAssertNil(state.load().repeatTroubles, "its count starts over", file: file, line: line)
        XCTAssertEqual(state.load().repeatUnavailableAt, held, "no new backoff", file: file, line: line)
        let night = try XCTUnwrap(lastNight, file: file, line: line)
        XCTAssertEqual(night.outcome, .owed, file: file, line: line)
        XCTAssertEqual(Array(night.tries.suffix(2)), [reason, Self.rested], file: file, line: line)
        XCTAssertFalse(row(on: slots[0])?.isRepeat ?? true, "tonight falls back to life", file: file, line: line)
    }
}

/// A set of photo ids a fake reader can be asked about from any task.
final class PhotoSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Set<String> = []

    var ids: Set<String> {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func contains(_ id: String) -> Bool { lock.withLock { stored.contains(id) } }
}
