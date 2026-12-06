import XCTest
@testable import MiraNoteKit

/// The repeat-pass fixtures: nights, rows and stores.
extension PushSchedulerThemeCase {
    /// The seven nights planned from now.
    var slots: [Date] { PushSlots.make(now: clock.now, calendar: zone.calendar) }

    /// Is each night's active push a repeat push, night by night.
    var nightModes: [Bool] { active.map(\.isRepeat) }

    var activeRepeat: [LedgerEntry] { active.filter(\.isRepeat) }

    func row(on slot: Date) -> LedgerEntry? {
        active.first { zone.calendar.isDate($0.scheduledFor, inSameDayAs: slot) }
    }

    func slotDay(_ slot: Date) -> String { SchedulePlanner.day(slot, calendar: zone.calendar) }

    /// `count` life pushes delivered before the test starts, of days no group has.
    func deliveredLife(_ count: Int) throws {
        let rows = (0..<count).map { index -> LedgerEntry in
            let date = start.addingTimeInterval(-Double(count - index) * 86_400)
            var row = LedgerEntry(pushId: "life-\(index)", belongsTo: "2020-01-0\(index + 1)",
                                  groupKey: "old-\(index)", photoIds: ["old-\(index)"], bucket: .other, place: nil,
                                  score: PushLedgerTests.score(), body: "Body", question: "Q?", questionType: "zoom",
                                  scheduledFor: date)
            row.deliveredAt = date
            return row
        }
        try ledger.save(ledger.load() + rows)
    }

    /// An active repeat row of an old build at `date`. Its five photos are
    /// in the library (400 days old: no life fragment), so the run keeps it.
    func oldRepeat(_ id: String, at date: Date) -> LedgerEntry {
        let photos = (0..<5).map { "old-\(id)-\($0)" }
        for (index, photo) in photos.enumerated() {
            library.assetsList.append(LibraryAsset(
                id: photo, takenAt: start.addingTimeInterval(-400 * 86_400 + Double(index) * 86_400), location: nil,
                isFavorite: false, isEdited: false, isScreenshot: false, isHidden: false, isVideo: false,
                originalFilename: "IMG_\(photo).HEIC", burstId: nil))
        }
        var row = LedgerEntry(pushId: id, belongsTo: "2020-02-01", groupKey: "repeat_\(id)", photoIds: photos,
                              bucket: .other, place: nil, score: PushScheduler.themeScore, body: "Body", question: "Q?",
                              questionType: "zoom", scheduledFor: date)
        row.mode = RepeatComposeMeta.mode
        row.themeId = "old"
        row.themeName = "Old"
        return row
    }

    /// A new folder, notifier, compose client and round client, the clock
    /// back at the start; the theme records and library are carried over.
    func freshStores() throws {
        let records = Array(themePhotos.loadAll().values)
        let rows = themeLibrary.load()
        let old = folder!
        addTeardownBlock { try? FileManager.default.removeItem(at: old) }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        notifier = FakeNotifier()
        client = FakeClient()
        rounds = FakeRoundClient()
        clock.now = start
        try themePhotos.upsert(records, calendar: zone.calendar)
        if !rows.isEmpty { try themeLibrary.save(rows) }
    }

    /// Answers "same as Scale" for the themes named in `names`.
    func similar(for names: Set<String>) {
        rounds.roundTwoReply = { request, _ in
            FakeRoundClient.roundTwoAnswer(request, similar: names.contains(request.theme.name) ? ["Scale"] : [])
        }
    }
}
