import CryptoKit
import Foundation

/// What the server takes on a shared page (api #175, design.md 6.5).
/// Sizes are decimal: 8 MB is 8,000,000 bytes.
public struct SharedLimits: Equatable, Sendable {
    public var elements: Int
    /// The page document as compact UTF-8 JSON.
    public var documentBytes: Int
    /// A photo, a sticker or a backdrop.
    public var imageBytes: Int
    public var audioBytes: Int
    public var snapshotBytes: Int

    public static let server = SharedLimits(elements: 200, documentBytes: 256_000, imageBytes: 8_000_000,
                                            audioBytes: 20_000_000, snapshotBytes: 12_000_000)

    public init(elements: Int, documentBytes: Int, imageBytes: Int, audioBytes: Int, snapshotBytes: Int) {
        self.elements = elements
        self.documentBytes = documentBytes
        self.imageBytes = imageBytes
        self.audioBytes = audioBytes
        self.snapshotBytes = snapshotBytes
    }

    public func bytes(for kind: SharedAssetUpload.Kind) -> Int {
        switch kind {
        case .photo, .sticker, .backdrop: return imageBytes
        case .audio: return audioBytes
        case .snapshot: return snapshotBytes
        }
    }
}

/// Why a page cannot be shared: the writer is told before anything is
/// queued, and the copy leaves nothing behind.
public enum SharedCopyProblem: Error, Equatable, Sendable {
    case tooManyElements
    case documentTooLarge
    case fileTooLarge(SharedAssetUpload.Kind)
}

/// Copies a saved journal page for a shared collection (design.md 1.4,
/// 4.2, 4.4, 10.1). The original is not touched. The copy has:
///
/// - new ids for the page, every element and every file, so it never
///   shares a file with another page (api #175);
/// - its files in `Shared/media` as `<asset_id>.<ext>`, every image drawn
///   again without metadata (`SharedImageCleaning`);
/// - no `savedAt`, `isDraft` or `hasBeenSaved` (the doc leaves them out);
/// - on an `own` page, no AI descriptions: `ImageRef.summary`,
///   `backgroundSummary` and a sticker's `prompt` are emptied. A page made
///   together keeps them: Mira helps anyone editing it (Q11, ios #340);
/// - every element the writer's in `authors` (api #175 refuses less);
/// - `createdAt` the time of the copy: the reader's "Added by Ann, Dec 9".
///
/// Update (`replacing:`) keeps the shared page's id and `createdAt`, and
/// a file whose bytes are unchanged (same sha256) keeps its asset id, so
/// it is not uploaded again.
public struct SharedPageCopier: Sendable {
    public var images: ImageFileStore
    public var sounds: SoundFileStore
    /// `Shared/media`: where the copy's files go.
    public var media: URL
    /// The signed-in writer.
    public var me: String
    public var limits: SharedLimits

    public struct Copy: Equatable, Sendable {
        public var page: SharedPage
        /// Files this copy wrote into `media`, to upload before the page.
        public var newFiles: [SharedAssetUpload]
    }

    public init(images: ImageFileStore, sounds: SoundFileStore, media: URL, me: String,
                limits: SharedLimits = .server) {
        self.images = images
        self.sounds = sounds
        self.media = media
        self.me = me
        self.limits = limits
    }

    /// The quick look before the picker: too many elements, a document
    /// too large, or a file over its limit as the journal holds it. The
    /// copy checks again with the files as they will go.
    public func check(_ memory: Memory) -> SharedCopyProblem? {
        var files = FileCopies(copier: self, pageID: UUID(), reusable: [:], dryRun: true)
        do {
            _ = try document(memory, pageID: UUID(), createdAt: memory.createdAt, mode: .own, files: &files)
        } catch {
            return error as? SharedCopyProblem
        }
        for (name, kind) in Self.sources(of: memory) {
            let url = kind == .audio ? sounds.url(forFileName: name) : images.url(forFileName: name)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > limits.bytes(for: kind) { return .fileTooLarge(kind) }
        }
        return nil
    }

    /// The copy, its new files written into `media`. Throws before
    /// writing anything when the page is over a limit. The snapshot is
    /// added afterwards (`addSnapshot`), drawn from the files written here.
    public func copy(_ memory: Memory, replacing previous: SharedPage? = nil, mode: SharedPageMode = .own,
                     now: Date = .now) throws -> Copy {
        let pageID = previous?.id ?? UUID()
        var files = FileCopies(copier: self, pageID: pageID, reusable: reusable(previous))
        let doc = try document(memory, pageID: pageID, createdAt: previous?.doc.memory.createdAt ?? now, mode: mode,
                               files: &files)
        try files.write(to: media)
        let page = SharedPage(id: pageID, mode: mode, author: me, version: previous?.version ?? 0, doc: doc,
                              status: .pending, lastSeenVersion: previous?.lastSeenVersion ?? 0)
        return Copy(page: page, newFiles: files.uploads)
    }

    /// Save of a page made together edited in the editor (ios #340): the
    /// page keeps its id, its `createdAt` and every element's id (the
    /// merge matches them). A file the page already had, as the base or
    /// this phone holds it, keeps its name; any other is a file the editor
    /// wrote, copied into `media` as a new asset, an image drawn again
    /// without metadata. AI descriptions stay. An element the base has
    /// keeps its author there; any other is the writer's.
    public func edit(_ memory: Memory, of page: SharedPage, base: SharedPageDoc) throws -> Copy {
        var files = FileCopies(copier: self, pageID: page.id, reusable: [:])
        files.kept = Set(base.fileNames + page.doc.fileNames)
        var doc = try document(memory, pageID: page.id, createdAt: page.doc.memory.createdAt, mode: .together,
                               keepsIDs: true, files: &files)
        let before = SharedPageMerge.authors(base)
        doc.authors = Dictionary(doc.memory.items.map { ($0.id.uuidString, before[$0.id] ?? me) },
                                 uniquingKeysWith: { first, _ in first })
        try files.write(to: media)
        var edited = page
        edited.doc = doc
        edited.snapshotAssetID = nil
        edited.status = .pending
        return Copy(page: edited, newFiles: files.uploads)
    }

    /// The shared page's document: new ids (`keepsIDs`: the elements'
    /// own), the files' new names, nothing local, no AI descriptions on an
    /// own page, every element the writer's.
    private func document(_ memory: Memory, pageID: UUID, createdAt: Date, mode: SharedPageMode,
                          keepsIDs: Bool = false, files: inout FileCopies) throws -> SharedPageDoc {
        guard memory.items.count <= limits.elements else { throw SharedCopyProblem.tooManyElements }
        // An own page: nobody else edits it, so the AI's words about the
        // pictures stay home (design.md 10.1). A page made together keeps
        // them for Mira, disclosed on its sheet (Q11).
        files.keepsDescriptions = mode == .together
        var items: [CanvasItem] = []
        for item in memory.items {
            var copied = CanvasItem(id: keepsIDs ? item.id : UUID(), content: try files.content(item.content),
                                    position: item.position, size: item.size, rotation: item.rotation,
                                    zIndex: item.zIndex)
            copied.clearance = item.clearance
            copied.fitOffset = item.fitOffset
            items.append(copied)
        }
        let shared = Memory(
            id: pageID, title: memory.title, body: memory.body, createdAt: createdAt,
            memoryDate: memory.memoryDate, items: items,
            backgroundFileName: try files.name(memory.backgroundFileName, kind: .backdrop),
            backgroundSummary: mode == .together ? memory.backgroundSummary : "", paper: memory.paper,
            pageColorName: memory.pageColorName)
        let doc = SharedPageDoc(memory: shared,
                                authors: Dictionary(uniqueKeysWithValues: items.map { ($0.id.uuidString, me) }))
        guard doc.compactSize <= limits.documentBytes else { throw SharedCopyProblem.documentTooLarge }
        return doc
    }

    /// The page drawn as a JPEG (`PageExporter`'s 2x render), cleaned and
    /// named like any file. Unchanged since the page being replaced, it
    /// keeps that snapshot. Over the limit, it throws and the copy is
    /// discarded.
    public func addSnapshot(_ jpeg: Data?, to copy: inout Copy, replacing previous: SharedPage? = nil) throws {
        guard let jpeg, let clean = SharedImageCleaning.clean(jpeg, jpegOnly: true) else { return }
        guard clean.data.count <= limits.snapshotBytes else {
            discard(copy)
            throw SharedCopyProblem.fileTooLarge(.snapshot)
        }
        if let old = previous?.snapshotAssetID, let name = previous?.snapshotFileName,
           let bytes = try? Data(contentsOf: media.appendingPathComponent(name)),
           Self.sha256(bytes) == Self.sha256(clean.data) {
            copy.page.snapshotAssetID = old
            return
        }
        let id = UUID()
        let name = "\(id.uuidString).jpg"
        try SharedStore.prepareMediaDirectory(media)
        try clean.data.write(to: media.appendingPathComponent(name), options: .atomic)
        copy.page.snapshotAssetID = id
        copy.newFiles.append(SharedAssetUpload(assetID: id, pageID: copy.page.id, kind: .snapshot,
                                               contentType: clean.contentType, fileName: name))
    }

    /// Deletes the files a copy wrote: it was refused, or its collection went.
    public func discard(_ copy: Copy) {
        for file in copy.newFiles {
            try? FileManager.default.removeItem(at: media.appendingPathComponent(file.fileName))
        }
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The files of the page being replaced, by the sha256 of their bytes.
    private func reusable(_ previous: SharedPage?) -> [String: String] {
        var byHash: [String: String] = [:]
        for name in previous?.doc.fileNames ?? [] {
            guard let bytes = try? Data(contentsOf: media.appendingPathComponent(name)) else { continue }
            byHash[Self.sha256(bytes)] = name
        }
        return byHash
    }

    /// Every file a page names, with the kind it is registered as.
    static func sources(of memory: Memory) -> [(String, SharedAssetUpload.Kind)] {
        var sources: [(String, SharedAssetUpload.Kind)] = memory.items.compactMap { item in
            switch item.content {
            case .image(let ref): return (ref.fileName, .photo)
            case .sticker(let sticker): return (sticker.fileName, .sticker)
            case .sound(let clip): return (clip.fileName, .audio)
            case .text: return nil
            }
        }
        sources.append((memory.backgroundFileName, .backdrop))
        return sources.filter { !$0.0.isEmpty }
    }
}

/// The files of one copy: each source file once per kind, cleaned,
/// checked against its limit, and named by a new asset id unless the page
/// being replaced has the same bytes.
private struct FileCopies {
    let copier: SharedPageCopier
    let pageID: UUID
    /// sha256 to a file name already in `media` for this page.
    var reusable: [String: String]
    /// "<kind>/<journal file name>" to the copy's file name.
    var named: [String: String] = [:]
    var pending: [(name: String, data: Data)] = []
    var uploads: [SharedAssetUpload] = []
    /// The quick check: a name of the right length, nothing read.
    let dryRun: Bool
    /// A page made together: AI descriptions stay.
    var keepsDescriptions = false
    /// Names that stay as they are: the page's own files, on an edit.
    var kept: Set<String> = []

    init(copier: SharedPageCopier, pageID: UUID, reusable: [String: String], dryRun: Bool = false) {
        self.copier = copier
        self.pageID = pageID
        self.reusable = reusable
        self.dryRun = dryRun
    }

    mutating func content(_ content: CanvasItem.Content) throws -> CanvasItem.Content {
        switch content {
        case .text(let block):
            return .text(block)
        case .image(let ref):
            return .image(ImageRef(displayName: ref.displayName, fileName: try name(ref.fileName, kind: .photo),
                                   filterName: ref.filterName, frameName: ref.frameName,
                                   summary: keepsDescriptions ? ref.summary : ""))
        case .sticker(let sticker):
            return .sticker(GeneratedSticker(prompt: keepsDescriptions ? sticker.prompt : "",
                                             symbolName: sticker.symbolName,
                                             fileName: try name(sticker.fileName, kind: .sticker), kind: sticker.kind))
        case .sound(let clip):
            return .sound(SoundClip(duration: clip.duration, note: clip.note,
                                    fileName: try name(clip.fileName, kind: .audio)))
        }
    }

    /// The copy's name for a journal file; "" when there is none, or it
    /// does not read as what it should be (the journal draws that as its
    /// placeholder too).
    mutating func name(_ source: String, kind: SharedAssetUpload.Kind) throws -> String {
        guard !source.isEmpty, !kept.contains(source) else { return source }
        guard !dryRun else { return "\(UUID().uuidString).jpg" }
        let key = "\(kind.rawValue)/\(source)"
        if let done = named[key] { return done }
        guard let file = prepared(source, kind: kind) else {
            named[key] = ""
            return ""
        }
        guard file.data.count <= copier.limits.bytes(for: kind) else {
            throw SharedCopyProblem.fileTooLarge(kind)
        }
        let hash = SharedPageCopier.sha256(file.data)
        if let same = reusable[hash] {
            named[key] = same
            return same
        }
        let id = UUID()
        let name = "\(id.uuidString).\(file.fileExtension)"
        pending.append((name, file.data))
        uploads.append(SharedAssetUpload(assetID: id, pageID: pageID, kind: kind, contentType: file.contentType,
                                         fileName: name))
        reusable[hash] = name
        named[key] = name
        return name
    }

    /// The bytes as they go: a voice clip as recorded (an MPEG-4 file),
    /// an image drawn again without metadata.
    private func prepared(_ source: String, kind: SharedAssetUpload.Kind) -> SharedImageCleaning.Clean? {
        if kind == .audio {
            guard let data = try? Data(contentsOf: copier.sounds.url(forFileName: source)),
                  SharedSoundCheck.isMPEG4(data) else { return nil }
            return SharedImageCleaning.Clean(data: data, fileExtension: "m4a", contentType: "audio/mp4")
        }
        guard let data = copier.images.data(forFileName: source) else { return nil }
        return SharedImageCleaning.clean(data)
    }

    func write(to media: URL) throws {
        guard !pending.isEmpty else { return }
        try SharedStore.prepareMediaDirectory(media)
        for file in pending {
            try file.data.write(to: media.appendingPathComponent(file.name), options: .atomic)
        }
    }
}
