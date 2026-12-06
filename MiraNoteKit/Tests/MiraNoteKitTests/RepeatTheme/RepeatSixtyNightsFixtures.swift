import XCTest
@testable import MiraNoteKit

/// What the sixty-night simulation runs on and what it records.
enum SixtyNights {
    static let count = 60
    /// Days with no life fragment (3b block 2): the fill pass has nights to fill.
    static let quietDays = 25..<45

    /// A photo the library shows once the clock passes its capture time, with its theme record.
    struct Photo {
        let asset: LibraryAsset
        let record: ThemePhoto?
    }

    struct Input {
        /// Midnight of the first night, in `zone`.
        let day0: Date
        let zone: TimeZone
        let photos: [Photo]
        let rows: [ThemeRow]
        /// Delivered repeat pushes from before the first night.
        let history: [LedgerEntry]
    }

    struct Night {
        let day: String
        /// The push delivered that night.
        var push: LedgerEntry?
        /// The push was planned by the fill pass (a night with no life fragment).
        var isFill = false
        /// The repeat themes that could go out that night as its 10:00 run
        /// began, the repeat turns planned for later nights left out.
        var eligible: [String] = []
        /// That run logged the night's repeat turn owed or unavailable.
        var loggedOwed = false
    }

    struct Result {
        var nights: [Night] = []
        /// Repeat push id -> the night whose 10:00 run planned it.
        var madeOn: [String: Int] = [:]
        var fills: Set<String> = []
        /// Nights after whose run two active pushes shared a photo.
        var sharedPhotoNights: [Int] = []
        var ledger: [LedgerEntry] = []

        var repeatNights: Set<Int> { Set(nights.indices.filter { nights[$0].push?.isRepeat == true }) }
        var lifeNights: Set<Int> { Set(nights.indices.filter { nights[$0].push.map { !$0.isRepeat } ?? false }) }
        /// The repeat pushes the simulated runs planned that stand.
        var planned: [LedgerEntry] { ledger.filter { madeOn[$0.pushId] != nil && SixtyNights.stands($0) } }
    }

    /// A repeat push not taken back: it rests its theme and holds its photos.
    static func stands(_ entry: LedgerEntry) -> Bool {
        entry.isRepeat && !entry.isDebug && entry.removedAt == nil && entry.removedReason == nil
            && entry.notDeliveredReason == nil
    }

    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// `hour:minute` on night `night` (negative: before the first).
    static func time(_ night: Int, _ hour: Int, _ minute: Int = 0, input: Input) -> Date {
        let calendar = calendar(input.zone)
        let day = calendar.date(byAdding: .day, value: night, to: input.day0)!
        let top = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
        return top.addingTimeInterval(Double(minute) * 60)
    }

    static func asset(_ id: String, at date: Date, location: GeoPoint? = nil) -> LibraryAsset {
        LibraryAsset(id: id, takenAt: date, location: location, isFavorite: false, isEdited: false,
                     isScreenshot: false, isHidden: false, isVideo: false, originalFilename: "IMG_0001.HEIC",
                     burstId: nil)
    }

    /// Three photos 5 min apart each morning from ten days before the first
    /// night, but on the quiet days. Such a fragment scores just over the
    /// bar up to 10 days old and under it from 11, so the nights take the
    /// fragments in day order and a fragment a repeat night skips is never
    /// pushed: the life nights are the same with repeat themes or without.
    static func lifePhotos(day0: Date, zone: TimeZone) -> [Photo] {
        let input = Input(day0: day0, zone: zone, photos: [], rows: [], history: [])
        return (-10..<count).filter { !quietDays.contains($0) }.flatMap { day in
            (0..<3).map { index in
                Photo(asset: asset("life-\(day)-\(index)", at: time(day, 6, 5 * index, input: input)), record: nil)
            }
        }
    }
}

/// The synthetic library: 12 themes over 150 days.
extension SixtyNights {
    private struct Theme {
        let id: String
        let name: String
        var kind: ThemeRow.Kind = .big
        var parent: String?
        var status: ThemeStatus = .active
        /// One photo on each of these days (night numbers).
        let days: [Int]
        var faces = 0
        var label = "food"
        /// Members of another theme it shares.
        var shared: [String] = []
    }

    private static let themes: [Theme] = [
        Theme(id: "dinner", name: "Dinners", days: [-75, -50, -30, -10]),
        Theme(id: "soup", name: "Soup", kind: .small, parent: "dinner", days: [-80, -60, -40, -20, -5, 4, 9],
              label: "soup"),
        Theme(id: "noodles", name: "Noodles", kind: .small, parent: "dinner",
              days: [-85, -65, -45, -25, -8, 6, 12], label: "noodles"),
        // Last shot 70 days before the first night: a stale companion throughout.
        Theme(id: "grandma", name: "Grandma", days: [-89, -85, -80, -75, -70], faces: 1),
        Theme(id: "gym", name: "Gym", status: .blocked, days: [-60, -50, -40, -30, -20, -10]),
        Theme(id: "clinic", name: "Clinic", status: .sensitive, days: [-58, -48, -38, -28, -18, -8]),
        Theme(id: "beach", name: "Beach", days: [-87, -77, -67, -57, -47, -37, -27, -17, -7, 1]),
        // Four of its ten members are Beach's: a 40% overlap.
        Theme(id: "coast", name: "Coast", days: [-82, -72, -62, -52, -42, -32],
              shared: [-87, -67, -47, -27].map { "beach-\($0)" }),
        Theme(id: "sunset", name: "Sunset", days: [-90, -70, -52, -34, -16, 2, 20, 38]),
        // Pushed 62 days before: its fifth new day comes on night 13.
        Theme(id: "coffee", name: "Coffee", days: [-85, -75, -65, -55, -45, 3, 8, 13]),
        // Pushed twice within a year: rests 80 days, to night 35.
        Theme(id: "park", name: "Park", days: [-89, -80, -70, -60, -50, -40, -30, -20, -10, 5, 15]),
        // Pushed twice within a year: rests 80 days, to night 40.
        Theme(id: "market", name: "Market", days: [-88, -78, -68, -58, -48, -35, -25, -15, -5, 7])
    ]

    /// A delivered push before the first night.
    private struct Before {
        let theme: String
        let night: Int
        /// The days of the photos shown; nil: photos no longer in the library.
        let photos: [Int]?
    }

    private static let pushedBefore = [
        Before(theme: "coffee", night: -62, photos: [-85, -75, -65]),
        Before(theme: "park", night: -125, photos: nil),
        Before(theme: "park", night: -45, photos: [-89, -80, -70, -60, -50]),
        Before(theme: "market", night: -110, photos: nil),
        Before(theme: "market", night: -40, photos: [-88, -78, -68, -58, -48])
    ]

    /// Chicago from 2025-10-31 (a daylight-saving change on night 2).
    static func synthetic(start: Date) -> Input {
        let zone = TimeZone(identifier: "America/Chicago")!
        let day0 = calendar(zone).startOfDay(for: start)
        let frame = Input(day0: day0, zone: zone, photos: [], rows: [], history: [])
        var photos = lifePhotos(day0: day0, zone: zone)
        var rows: [ThemeRow] = []
        for (index, theme) in themes.enumerated() {
            let look = index % 8
            for day in theme.days {
                var raw = [Float](repeating: 0, count: 8)
                raw[look] = 1
                raw[(look + 1 + (day + 100) % 7) % 8] = 0.3
                let id = "\(theme.id)-\(day)"
                let takenAt = time(day, 12, 10 * index, input: frame)
                let record = ThemePhoto(id: id, takenAt: takenAt, location: nil,
                                        labels: [LabelScore(id: theme.label, confidence: 0.9)],
                                        aesthetics: 0.5 + Double((day + 100) % 4) / 10, faces: theme.faces,
                                        isTheme: true, print: ThemePhoto.normalized(raw), printRevision: 1)
                photos.append(Photo(asset: asset(id, at: takenAt), record: record))
            }
            var center = [Float](repeating: 0, count: 8)
            center[look] = 1
            var members = theme.days.map { "\(theme.id)-\($0)" } + theme.shared
            if theme.id == "dinner" {
                let smalls = themes.filter { $0.parent == "dinner" }
                members += smalls.flatMap { small in small.days.map { "\(small.id)-\($0)" } }
            }
            rows.append(ThemeRow(
                id: theme.id, kind: theme.kind, parentId: theme.parent, name: theme.name, noun: theme.label,
                samePart: "the same", split: theme.kind == .big ? "A" : nil, status: theme.status,
                center: theme.kind == .big ? center : nil,
                rule: theme.kind == .small ? .content(evidence: [theme.label]) : nil, members: members,
                lastAskedCount: members.count, flagged: false, followRatio: nil, where: nil))
        }
        let history = pushedBefore.enumerated().map { index, push in
            historyRow(push.theme, at: time(push.night, 21, input: frame),
                       photos: push.photos?.map { "\(push.theme)-\($0)" } ?? ["\(push.theme)-gone-\(index)"])
        }
        return Input(day0: day0, zone: zone, photos: photos, rows: rows, history: history)
    }

    private static func historyRow(_ theme: String, at date: Date, photos: [String]) -> LedgerEntry {
        var row = LedgerEntry(pushId: "before-\(theme)-\(Int(date.timeIntervalSince1970))", belongsTo: "2025-01-01",
                              groupKey: "repeat_\(theme)", photoIds: photos, bucket: .other, place: nil,
                              score: PushScheduler.themeScore, body: "Body", question: "Q?", questionType: "zoom",
                              scheduledFor: date)
        row.mode = RepeatComposeMeta.mode
        row.themeId = theme
        row.themeName = themes.first { $0.id == theme }?.name
        row.deliveredAt = date
        return row
    }
}

/// The device copy: a theme `library.json` and the `photos/YYYY-MM.json` records.
extension SixtyNights {
    /// Reads copies made in `scratch`, so nothing is ever written beside the
    /// originals. The sixty nights end on the day of the newest record, in
    /// this Mac's time zone; the life side is the synthetic one.
    static func real(library: String, photos: String, scratch: URL) throws -> Input {
        let files = FileManager.default
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        let libraryCopy = scratch.appendingPathComponent("library.json")
        try files.copyItem(at: URL(fileURLWithPath: library), to: libraryCopy)
        var source = URL(fileURLWithPath: photos, isDirectory: true)
        let nested = source.appendingPathComponent("photos", isDirectory: true)
        if files.fileExists(atPath: nested.path) { source = nested }
        let photosCopy = scratch.appendingPathComponent("photos", isDirectory: true)
        try files.createDirectory(at: photosCopy, withIntermediateDirectories: true)
        for name in try files.contentsOfDirectory(atPath: source.path) where name.hasSuffix(".json") {
            try files.copyItem(at: source.appendingPathComponent(name), to: photosCopy.appendingPathComponent(name))
        }
        let rows = ThemeLibrary(file: libraryCopy).load()
        let records = ThemePhotoStore(directory: photosCopy).loadAll()
        let zone = TimeZone.current
        let newest = try XCTUnwrap(records.values.map(\.takenAt).max(), "no theme records")
        let day0 = calendar(zone).date(byAdding: .day, value: 1 - count, to: calendar(zone).startOfDay(for: newest))!
        let shown = records.values.map { Photo(asset: asset($0.id, at: $0.takenAt, location: $0.location), record: $0) }
        return Input(day0: day0, zone: zone, photos: lifePhotos(day0: day0, zone: zone) + shown, rows: rows,
                     history: [])
    }
}
