import XCTest
@testable import MiraNoteKit

/// Handoff 3b block 2: sixty nights on a fake clock. Each day the clock
/// is set to 10:00, the photos taken since show up in the library, the app
/// comes to the front, and at 23:00 the pushes that fired leave the
/// notification center and the reconcile marks them delivered. The theme
/// rows are built up front (ruling R13: the theme engine never runs); a
/// photo and its theme record appear once the clock passes its capture
/// time. Life fragments use the fake AI, round 2 a fake client that passes
/// every theme. The same nights run once more with no repeat themes.
///
/// The real-data variant runs on a copied device library when
/// `MIRANOTE_REPEAT_LIBRARY` and `MIRANOTE_REPEAT_PHOTOS` are set, and
/// prints counts only. `MIRANOTE_REPEAT_TABLE_OUT` receives the table of
/// nights (date, mode, theme name).
final class RepeatSixtyNightsTests: PushSchedulerThemeCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    private var realPaths: (library: String, photos: String)? {
        guard let library = environment["MIRANOTE_REPEAT_LIBRARY"],
              let photos = environment["MIRANOTE_REPEAT_PHOTOS"] else { return nil }
        return (library, photos)
    }

    func testSixtyNightsOfSyntheticThemes() async throws {
        let input = SixtyNights.synthetic(start: start)
        let lifeOnly = try await simulate(input, themes: false)
        let run = try await simulate(input, themes: true)
        let names = Dictionary(uniqueKeysWithValues: input.rows.map { ($0.id, $0.name) })
        let owed = check(run, lifeOnly: lifeOnly, input: input) { names[$0] ?? $0 }

        // The story the fixture is built to tell happened.
        let pushed = Set(run.planned.compactMap(\.themeId))
        XCTAssertTrue(pushed.isSuperset(of: ["soup", "noodles", "beach", "coast"]), "\(pushed.sorted())")
        XCTAssertTrue(pushed.isDisjoint(with: ["grandma", "gym", "clinic"]), "\(pushed.sorted())")
        XCTAssertFalse(owed.isEmpty, "some turn found no theme")
        XCTAssertTrue(run.repeatNights.contains { owed.contains($0 - 1) }, "an owed turn was filled")
        XCTAssertTrue(run.nights.contains(where: \.isFill), "the fill pass took a night with no life fragment")
        XCTAssertTrue(run.nights.contains { $0.push == nil }, "the quiet days left nights empty")
        if realPaths == nil { writeTable(run, owed: owed) }
    }

    func testSixtyNightsOfTheRealLibrary() async throws {
        guard let paths = realPaths else {
            throw XCTSkip("set MIRANOTE_REPEAT_LIBRARY and MIRANOTE_REPEAT_PHOTOS to run sixty nights on a copied "
                          + "theme library")
        }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: scratch) }
        let input = try SixtyNights.real(library: paths.library, photos: paths.photos, scratch: scratch)
        let lifeOnly = try await simulate(input, themes: false)
        let run = try await simulate(input, themes: true)
        // Failure messages name a theme by its place in the library, never by name or id.
        let places = Dictionary(uniqueKeysWithValues: input.rows.enumerated().map { ($1.id, "#\($0 + 1)") })
        let owed = check(run, lifeOnly: lifeOnly, input: input) { places[$0] ?? "#?" }
        let records = input.photos.filter { $0.record != nil }.count
        print("RepeatSixtyNightsTests: \(input.rows.count) themes, \(records) records; "
              + "\(SixtyNights.count) nights: \(run.lifeNights.count) life, \(run.repeatNights.count) repeat "
              + "(\(run.nights.filter(\.isFill).count) fill), \(run.nights.filter { $0.push == nil }.count) none; "
              + "engine off \(lifeOnly.lifeNights.count) life; \(owed.count) turns owed; "
              + "\(Set(run.planned.compactMap(\.themeId)).count) themes pushed")
        writeTable(run, owed: owed)
    }
}

// MARK: - The nights

extension RepeatSixtyNightsTests {
    /// A new folder, library, analyzer, notifier and clients, in `zone`.
    private func freshWorld(_ zone: TimeZone) {
        let old = folder!
        addTeardownBlock { try? FileManager.default.removeItem(at: old) }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        library = FakeLibrary(now: start, groups: [])
        analyzer = FakeAnalyzer()
        // Only the life photos make fragments: the theme photos stay out of the life side.
        analyzer.isUtility = { !$0.hasPrefix("life-") }
        notifier = FakeNotifier()
        client = FakeClient()
        rounds = FakeRoundClient()
        clock = TestClock(start)
        self.zone = ZoneBox(zone)
        fake = true
    }

    /// The sixty nights, with repeat themes or without.
    private func simulate(_ input: SixtyNights.Input, themes: Bool) async throws -> SixtyNights.Result {
        freshWorld(input.zone)
        try ledger.save(input.history)
        if themes { try themeLibrary.save(input.rows) }
        let themeEngine = themes ? engine() : nil
        let scheduler = makeScheduler(themeEngine: themeEngine)
        let calendar = zone.calendar
        let taken = { (photo: SixtyNights.Photo) in photo.asset.takenAt ?? .distantPast }
        var waiting = input.photos.sorted { taken($0) < taken($1) }[...]
        var result = SixtyNights.Result()
        for index in 0..<SixtyNights.count {
            let morning = SixtyNights.time(index, 10, input: input)
            clock.now = morning
            try reveal(&waiting, records: themes)
            let slot = try XCTUnwrap(slots.first)
            var night = SixtyNights.Night(day: slotDay(slot))
            if let themeEngine {
                // The turns planned for later nights could have gone out tonight: they are left out.
                let later = Set(active.filter { $0.isRepeat && !result.fills.contains($0.pushId)
                    && !calendar.isDate($0.scheduledFor, inSameDayAs: slot) }.map(\.pushId))
                night.eligible = await eligibleThemes(at: slot, scheduler: scheduler, engine: themeEngine,
                                                      ignoring: later)
            }
            let before = Set(ledger.load().map(\.pushId))

            await scheduler.appBecameActive()
            let run = try XCTUnwrap(log.runs().first)
            XCTAssertEqual(run.startedAt, morning, "night \(index): the 10:00 run ran")
            night.loggedOwed = run.repeatNights?.contains {
                $0.slotDay == night.day && ($0.outcome == .owed || $0.outcome == .unavailable)
            } ?? false
            await noteRepeats(of: scheduler, newSince: before, night: index, in: &result)
            let photos = active.flatMap(\.photoIds)
            if Set(photos).count != photos.count { result.sharedPhotoNights.append(index) }

            clock.now = SixtyNights.time(index, 23, input: input)
            fire()
            await scheduler.reconcile(allowed: true)
            let delivered = ledger.load().filter {
                $0.deliveredAt != nil && !$0.isDebug && calendar.isDate($0.scheduledFor, inSameDayAs: slot)
            }
            XCTAssertLessThanOrEqual(delivered.count, 1, "night \(index): one push a night")
            night.push = delivered.first
            night.isFill = delivered.first.map { result.fills.contains($0.pushId) } ?? false
            result.nights.append(night)
        }
        result.ledger = ledger.load()
        return result
    }

    /// Notes the repeat pushes the run of `night` planned, and which the fill pass planned.
    private func noteRepeats(of scheduler: PushScheduler, newSince before: Set<String>, night: Int,
                             in result: inout SixtyNights.Result) async {
        let lifeEmpty = await Set(scheduler.work.days.filter {
            if case .empty("noCandidate") = $0.state { return true }
            return false
        }.map(\.plan.slotDay))
        for row in ledger.load() where row.isRepeat && !before.contains(row.pushId) {
            result.madeOn[row.pushId] = night
            // A night the life walk left with no fragment: the fill pass planned it.
            if lifeEmpty.contains(slotDay(row.scheduledFor)) { result.fills.insert(row.pushId) }
        }
    }

    /// Puts the photos taken by now in the library, and their theme records in the store.
    private func reveal(_ waiting: inout ArraySlice<SixtyNights.Photo>, records: Bool) throws {
        var shown: [ThemePhoto] = []
        while let next = waiting.first, (next.asset.takenAt ?? .distantPast) <= clock.now {
            library.assetsList.append(next.asset)
            if let record = next.record { shown.append(record) }
            waiting = waiting.dropFirst()
        }
        if records, !shown.isEmpty { try themePhotos.upsert(shown, calendar: zone.calendar) }
    }

    /// The requests whose time has come fire: they are no longer pending.
    private func fire() {
        let calendar = zone.calendar
        let now = clock.now
        let fired = zip(notifier.scheduledIdentifiers, notifier.scheduledAt).compactMap { identifier, at in
            at.flatMap { calendar.date(from: $0) }.flatMap { $0 <= now ? identifier : nil }
        }
        notifier.pendingIds = notifier.pendingIds.subtracting(fired)
    }

    /// The themes that can be pushed in `slot` as the scheduler sees them now
    /// (cooldowns, family, photos held by standing pushes), best first, with
    /// the pushes in `ignoring` left out of the ledger.
    private func eligibleThemes(at slot: Date, scheduler: PushScheduler, engine: ThemeEngine,
                                ignoring: Set<String>) async -> [String] {
        let rows = themeLibrary.load()
        let loading = rows.filter { $0.status == .active || $0.status == .frozen }
        let context = await scheduler.themePushContext(loading: loading, rows: rows, engine: engine)
        let ledger = context.ledger.filter { !ignoring.contains($0.pushId) }
        let standing = ledger.filter(SixtyNights.stands)
        let resting = ThemeCooldown.blocked(rows: rows, ledger: ledger, records: context.records,
                                            tries: themeTries.load(), tuning: repeatTuning.load(), at: slot,
                                            now: clock.now, calendar: context.calendar)
        return ThemeCandidates.ranked(
            rows: rows, records: context.records, library: context.library,
            occupied: Set(standing.flatMap(\.photoIds)).union(preferences.load().blockedPhotoIds),
            excluded: Set(resting.keys), everPushed: Set(standing.compactMap(\.themeId)), at: slot,
            calendar: context.calendar).map(\.row.id)
    }

    /// The table of nights, to `MIRANOTE_REPEAT_TABLE_OUT` only.
    private func writeTable(_ run: SixtyNights.Result, owed: Set<Int>) {
        guard let path = environment["MIRANOTE_REPEAT_TABLE_OUT"] else { return }
        var lines = ["night\tdate\tmode\ttheme"]
        for (index, night) in run.nights.enumerated() {
            let mode: String
            switch night.push {
            case nil: mode = "none"
            case let push? where push.isRepeat: mode = night.isFill ? "repeat (fill)" : "repeat"
            default: mode = owed.contains(index) ? "life (turn owed)" : "life"
            }
            lines.append("\(index + 1)\t\(night.day)\t\(mode)\t\(night.push?.themeName ?? "-")")
        }
        XCTAssertNoThrow(try (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true,
                                                                          encoding: .utf8))
    }
}

// MARK: - The checks

extension RepeatSixtyNightsTests {
    /// Every check on `run`; returns the life nights that were owed repeat turns.
    private func check(_ run: SixtyNights.Result, lifeOnly: SixtyNights.Result, input: SixtyNights.Input,
                       label: (String) -> String) -> Set<Int> {
        // Life pushes: the engine-off nights, minus those repeat pushes took.
        XCTAssertTrue(lifeOnly.repeatNights.isEmpty)
        XCTAssertEqual(run.lifeNights, lifeOnly.lifeNights.subtracting(run.repeatNights),
                       "life \(run.lifeNights.count), engine off \(lifeOnly.lifeNights.count), "
                       + "repeat \(run.repeatNights.count)")
        let takenBack = run.ledger.filter { run.madeOn[$0.pushId] != nil && $0.removedReason != nil }
        XCTAssertTrue(takenBack.isEmpty, "\(takenBack.count) repeat pushes taken back")
        let owed = checkRotation(run, history: input.history)
        let standing = run.ledger.filter(SixtyNights.stands)
        checkCooldowns(standing, rows: input.rows, label: label)
        XCTAssertEqual(run.sharedPhotoNights, [], "two active pushes shared a photo")
        let photos = standing.flatMap(\.photoIds)
        XCTAssertEqual(Set(photos).count, photos.count, "two repeat pushes showed the same photo")
        checkRefused(run, input: input, label: label)
        return owed
    }

    /// A window of `rotationN + 1` delivered pushes holds one repeat push,
    /// unless a turn is owed: a life night that was a turn had no theme to
    /// push (or its turn was logged owed), so an owed turn is filled the
    /// first night a theme qualifies. A turn's repeat push came when the
    /// run that planned it counted `rotationN` life nights before it: those
    /// delivered by then, and the nights from that run on, which it assumed
    /// life (decision 6) -- so a night that later stayed empty, or got a
    /// fill, can bring it early. Fill pushes take nights with no life
    /// fragment and only restart the count. Returns the owed life nights.
    private func checkRotation(_ run: SixtyNights.Result, history: [LedgerEntry]) -> Set<Int> {
        let rotation = repeatTuning.load().rotationN
        let nights = run.nights
        let before = RepeatRotation(ledger: history, n: rotation).lifeSinceRepeat
        var count = before
        var owed: Set<Int> = []
        for (index, night) in nights.enumerated() {
            guard let push = night.push else { continue }
            guard push.isRepeat else {
                if count >= rotation {
                    owed.insert(index)
                    XCTAssertTrue(night.eligible.isEmpty || night.loggedOwed,
                                  "night \(index): a turn with a theme to push went to life")
                }
                count += 1
                continue
            }
            count = 0
            guard !night.isFill, let made = run.madeOn[push.pushId] else { continue }
            // The repeat nights already planned when the run of night `made` planned this one.
            let previous = nights.indices.filter { other in
                guard other < index, let earlier = nights[other].push, earlier.isRepeat,
                      let when = run.madeOn[earlier.pushId] else { return false }
                return when < made || (when == made && !nights[other].isFill)
            }.max()
            let from = previous.map { $0 + 1 } ?? 0
            let past = (from < made ? nights[from..<made].filter { $0.push.map { !$0.isRepeat } ?? false }.count : 0)
                + (previous == nil ? before : 0)
            let ahead = index - max(made, from)
            XCTAssertGreaterThanOrEqual(past + ahead, rotation,
                                        "night \(index): a repeat push before its turn (planned on night \(made))")
        }
        return owed
    }

    /// One theme's pushes are `cooldownDays + stepDays * (n - 1)` days apart,
    /// n its pushes in the year before; a family's at least `siblingDays`.
    private func checkCooldowns(_ standing: [LedgerEntry], rows: [ThemeRow], label: (String) -> String) {
        let tuning = repeatTuning.load()
        let calendar = zone.calendar
        func days(_ from: Date, _ to: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: from),
                                    to: calendar.startOfDay(for: to)).day ?? 0
        }
        for (theme, pushes) in Dictionary(grouping: standing, by: { $0.themeId ?? "" }) {
            let sorted = pushes.sorted { $0.scheduledFor < $1.scheduledFor }
            for index in sorted.indices.dropFirst() {
                let push = sorted[index]
                let year = sorted[..<index].filter { days($0.scheduledFor, push.scheduledFor) < 365 }.count
                let wait = tuning.cooldownDays + tuning.stepDays * (max(1, year) - 1)
                let gap = days(sorted[index - 1].scheduledFor, push.scheduledFor)
                XCTAssertGreaterThanOrEqual(gap, wait, "\(label(theme)): push \(index + 1) after \(gap) days")
            }
        }
        let parents = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.parentId) })
        func family(_ first: String, _ second: String) -> Bool {
            if let parent = parents[first] ?? nil, parent == parents[second] ?? nil { return true }
            return parents[first] ?? nil == second || parents[second] ?? nil == first
        }
        for (index, first) in standing.enumerated() {
            for second in standing[(index + 1)...] {
                guard let one = first.themeId, let two = second.themeId, one != two, family(one, two) else { continue }
                let gap = abs(days(first.scheduledFor, second.scheduledFor))
                XCTAssertGreaterThanOrEqual(gap, tuning.siblingDays, "\(label(one)) and \(label(two)): \(gap) days")
            }
        }
    }

    /// No push of a blocked or sensitive theme (or of a small theme under
    /// one), nor of a stale companion as its photos stood when it was planned.
    private func checkRefused(_ run: SixtyNights.Result, input: SixtyNights.Input, label: (String) -> String) {
        let byId = Dictionary(uniqueKeysWithValues: input.rows.map { ($0.id, $0) })
        let records = themePhotos.loadAll()
        let refused: Set<ThemeStatus> = [.blocked, .sensitive]
        let history = Set(input.history.flatMap(\.photoIds))
        for push in run.planned {
            guard let id = push.themeId, let row = byId[id], let made = run.madeOn[push.pushId] else {
                XCTFail("a repeat push of no theme in the library")
                continue
            }
            XCTAssertFalse(refused.contains(row.status), "\(label(id)) is \(row.status)")
            if let parent = row.parentId.flatMap({ byId[$0] }) {
                XCTAssertFalse(refused.contains(parent.status), "\(label(id))'s big theme is \(parent.status)")
            }
            let seen = SixtyNights.time(made, 10, input: input)
            let held = history.union(run.planned.filter { (run.madeOn[$0.pushId] ?? .max) < made }.flatMap(\.photoIds))
            let photos = row.members.filter { (records[$0]?.takenAt).map { $0 <= seen } ?? false && !held.contains($0) }
            let stale = ThemeCandidates.isStaleCompanion(photos: photos, records: records, at: push.scheduledFor,
                                                         calendar: zone.calendar)
            XCTAssertFalse(stale, "\(label(id)) is a stale companion")
        }
    }
}
