#if DEBUG
import MiraNoteKit
import UIKit

/// -UITEST `-SHARED-STORY` (ios #319): the writer is an editor of Ann's
/// "Lisbon" with Sam, on the in-memory server. Ann added "Tram 28" (a
/// photo), Sam "Pasteis" (a voice clip), and they made "Sintra" together;
/// the writer's own "Alfama" waits to upload its second photo. Ann then
/// deleted "Porto", which the writer was in. Once the collection screen
/// first shows, Sam adds "Late swim" on the server, for pull to refresh.
/// `UITestSharedPresence` (ios #340) has Sam edit and save "Sintra".
/// `-SHARED-STORY-VIEWER`: the writer is a viewer of "Lisbon" instead,
/// with no page of their own (ios #340). `-SHARED-STORY-SAVES`: no
/// "Alfama" (its failing upload once held back every save in Lisbon;
/// since ios #344 it holds back only its own page).
@MainActor
enum UITestSharedStory {
    static let ann = "00000000-0000-4000-8000-0000000000a1"
    static let sam = "00000000-0000-4000-8000-0000000000b2"
    private static var api: FakeSharingAPI?
    private(set) static var lisbon = UUID()
    /// "Sintra", made together, and Sam's own "Pasteis", once on the server.
    private(set) static var sintra: UUID?
    private(set) static var pasteis: UUID?
    private static var lateSwimSaved = false

    static func tell(engine: SharingEngine, store: SharedStore, api: FakeSharingAPI) {
        self.api = api
        let porto = UUID()
        api.serverSetName("Ann Lee", for: ann)
        api.serverSetName("Sam Park", for: sam)
        let viewer = ProcessInfo.processInfo.arguments.contains("-SHARED-STORY-VIEWER")
        api.serverCreate(lisbon, title: "Lisbon", owner: ann,
                         members: [ann: .owner, sam: .editor, api.me: viewer ? .viewer : .editor],
                         joined: [ann: day(9), sam: day(10), api.me: day(11)])
        api.serverCreate(porto, title: "Porto", owner: ann, members: [ann: .owner, api.me: .editor])
        serverPages(api)
        Task {
            await engine.pull(.joined)
            api.serverRemoveMe(from: porto, why: .deleted)
            await engine.pull(.refresh)
            if !viewer, !ProcessInfo.processInfo.arguments.contains("-SHARED-STORY-SAVES") {
                saveAlfama(engine: engine, store: store, api: api)
            }
        }
    }

    /// The collection screen showed: Sam's next page waits on the server.
    static func collectionAppeared() {
        guard let api, !lateSwimSaved else { return }
        lateSwimSaved = true
        api.serverSave(page: page("Late swim", author: sam, day: 13, items: [text("Cold water", top: 80)]), in: lisbon)
    }

    private static func serverPages(_ api: FakeSharingAPI) {
        let tramPhoto = UUID()
        api.serverStore(asset: tramPhoto, data: picture(UIColor(red: 0.79, green: 0.62, blue: 0.42, alpha: 1)))
        api.serverSave(page: page("Tram 28", author: ann, day: 9, items: [
            text("Tram 28", top: 60), photo(tramPhoto, top: 250)
        ]), in: lisbon)

        let voice = UUID()
        api.serverStore(asset: voice, data: silence(seconds: 4))
        let pasteis = page("Pasteis", author: sam, day: 10, items: [
            text("Pasteis de nata", top: 60),
            CanvasItem(content: .sound(SoundClip(duration: 4, note: "Sam laughing", fileName: "\(voice).wav")),
                       position: CGPoint(x: 180, y: 160), size: CGSize(width: 220, height: 44))
        ])
        api.serverSave(page: pasteis, in: lisbon)
        self.pasteis = pasteis.id

        let annLine = text("Sintra in the fog", top: 60), samLine = text("We got lost twice", top: 140)
        let sintra = page("Sintra", author: ann, day: 11, mode: .together, items: [annLine, samLine],
                          authors: [annLine.id: ann, samLine.id: sam])
        api.serverSave(page: sintra, in: lisbon)
        self.sintra = sintra.id
    }

    /// Sam saves "Sintra" on his phone (ios #340): a line and a photo of
    /// his, added to what was there, through route 13's checks.
    static func samSavesSintra(_ api: FakeSharingAPI) {
        guard let sintra else { return }
        let sun = UUID()
        api.serverStore(asset: sun, data: picture(UIColor(red: 0.93, green: 0.74, blue: 0.33, alpha: 1)))
        _ = try? api.serverEdit(page: sintra, in: lisbon, by: sam) { memory in
            memory.items += [text("The sun came out", top: 220), photo(sun, top: 400)]
        }
    }

    /// The writer's own page: its first photo is up, the second keeps
    /// failing with 503 (retried, so the page keeps uploading). Only that
    /// file fails: the writer's other saves in Lisbon go (ios #344).
    private static func saveAlfama(engine: SharingEngine, store: SharedStore, api: FakeSharingAPI) {
        let first = UUID(), second = UUID()
        let firstData = picture(UIColor(red: 0.35, green: 0.47, blue: 0.40, alpha: 1))
        let secondData = picture(UIColor(red: 0.55, green: 0.45, blue: 0.62, alpha: 1))
        try? store.saveMedia(firstData, fileName: "\(first).png")
        try? store.saveMedia(secondData, fileName: "\(second).png")
        api.serverStore(asset: first, data: firstData)
        api.failingAssets[second] = .unavailable(status: 503)
        guard let doc = page("Alfama", author: api.me, day: 12, items: [
            text("Alfama", top: 60), photo(first, top: 220), photo(second, top: 420)
        ]).doc else { return }
        let id = UUID()
        let newFile = SharedAssetUpload(assetID: second, pageID: id, kind: .photo, contentType: "image/png",
                                        fileName: "\(second).png")
        engine.savePage(SharedPage(id: id, author: api.me, doc: doc), newFiles: [newFile], in: lisbon)
    }

    // MARK: Pages and files

    private static func day(_ number: Int) -> Date {
        DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "UTC"),
                       year: 2026, month: 12, day: number, hour: 12).date ?? Date()
    }

    private static func page(_ title: String, author: String, day number: Int, mode: SharedPageMode = .own,
                             items: [CanvasItem], authors: [UUID: String] = [:]) -> SharedPageChange {
        let date = day(number)
        let memory = Memory(title: title, createdAt: date, memoryDate: date, items: items)
        let byElement = Dictionary(uniqueKeysWithValues: items.map { ($0.id.uuidString, authors[$0.id] ?? author) })
        return SharedPageChange(id: UUID(), seq: 0, mode: mode, authorID: author, version: 1,
                                doc: SharedPageDoc(memory: memory, authors: byElement))
    }

    private static func text(_ words: String, top: CGFloat) -> CanvasItem {
        CanvasItem(content: .text(TextBlock(text: words, pointSize: 24)), position: CGPoint(x: 180, y: top),
                   size: CGSize(width: 300, height: 60))
    }

    private static func photo(_ asset: UUID, top: CGFloat) -> CanvasItem {
        CanvasItem(content: .image(ImageRef(displayName: "Photo", fileName: "\(asset).png")),
                   position: CGPoint(x: 180, y: top), size: CGSize(width: 260, height: 180))
    }

    private static func picture(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 260, height: 180)).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 260, height: 180))
        }
    }

    /// A WAV of silence (8 kHz, 16-bit mono): enough for the player to
    /// start and say so.
    private static func silence(seconds: Int) -> Data {
        let samples = 8000 * seconds
        var data = Data()
        func add(_ value: UInt32, bytes: Int) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0.prefix(bytes)) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        add(UInt32(36 + samples * 2), bytes: 4)
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        add(16, bytes: 4)
        add(1, bytes: 2)
        add(1, bytes: 2)
        add(8000, bytes: 4)
        add(16000, bytes: 4)
        add(2, bytes: 2)
        add(16, bytes: 2)
        data.append(contentsOf: Array("data".utf8))
        add(UInt32(samples * 2), bytes: 4)
        data.append(Data(count: samples * 2))
        return data
    }
}
#endif
