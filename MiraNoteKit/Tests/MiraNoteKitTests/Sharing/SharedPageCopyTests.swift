import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import MiraNoteKit

/// ios #320: a saved journal page copied into a shared collection (design.md
/// 1.4, 4.2, 10.1): new ids, files cloned into `Shared/media`, nothing
/// local and no AI descriptions, every element the writer's, the copy's
/// own `createdAt`, and pages over the server's limits refused before
/// anything is written or queued.
@MainActor
final class SharedPageCopyTests: XCTestCase {
    let me = "00000000-0000-4000-8000-000000000001"
    var root: URL!
    var images: ImageFileStore!
    var sounds: SoundFileStore!

    var sharedFolder: URL { root.appendingPathComponent("Shared", isDirectory: true) }
    var media: URL { sharedFolder.appendingPathComponent("media", isDirectory: true) }
    var journalImages: URL { root.appendingPathComponent("MiraNoteImages", isDirectory: true) }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("copy-\(UUID().uuidString)")
        images = ImageFileStore(directory: journalImages, sharedMedia: media)
        sounds = SoundFileStore(directory: root.appendingPathComponent("MiraNoteSounds"), sharedMedia: media)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func copier(_ limits: SharedLimits = .server) -> SharedPageCopier {
        SharedPageCopier(images: images, sounds: sounds, media: media, me: me, limits: limits)
    }

    /// A saved page: a photo with its AI sentence, a sticker with its
    /// prompt, a voice clip, words, and a painted backdrop.
    func savedPage() throws -> Memory {
        let photo = try images.save(SharedImageFixtures.jpegWithEveryMetadataBlock(), id: UUID())
        let sticker = try images.save(SharedImageFixtures.png(alpha: true), id: UUID())
        let backdrop = try images.save(SharedImageFixtures.png(alpha: false), id: UUID())
        let clip = try sounds.save(SharedImageFixtures.mpeg4Audio, id: UUID())
        return Memory(
            title: "Tram 28", body: "up the hill", createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            memoryDate: Date(timeIntervalSince1970: 1_700_100_000), savedAt: Date(timeIntervalSince1970: 1_700_200_000),
            items: [
                CanvasItem(content: .text(TextBlock(text: "Lisbon")), position: CGPoint(x: 10, y: 20)),
                CanvasItem(content: .image(ImageRef(displayName: "Library photo", fileName: photo,
                                                    filterName: "warm", summary: "A yellow tram on a hill")),
                           position: CGPoint(x: 120, y: 340), size: CGSize(width: 170, height: 220),
                           rotation: 4, zIndex: 3),
                CanvasItem(content: .sticker(GeneratedSticker(prompt: "a tiny tram", symbolName: "tram",
                                                              fileName: sticker)), position: .zero),
                CanvasItem(content: .sound(SoundClip(duration: 3, note: "bell", fileName: clip)), position: .zero)
            ],
            backgroundFileName: backdrop, backgroundSummary: "dusk over the river", paper: .grid,
            pageColorName: "#FFEEDD")
    }

    // MARK: The copy

    func testTheCopyHasNewIdsAndItsOwnFilesInSharedMedia() throws {
        let original = try savedPage()
        let first = try copier().copy(original)
        let second = try copier().copy(original)

        let doc = first.page.doc
        XCTAssertNotEqual(first.page.id, original.id)
        XCTAssertEqual(doc.memory.id, first.page.id)
        XCTAssertTrue(Set(doc.memory.items.map(\.id)).isDisjoint(with: original.items.map(\.id)))
        XCTAssertEqual(doc.memory.items.map(\.position), original.items.map(\.position))
        XCTAssertEqual(doc.memory.items[1].rotation, 4)
        XCTAssertEqual(doc.memory.items[1].zIndex, 3)
        guard case .image(let ref) = doc.memory.items[1].content,
              case .image(let old) = original.items[1].content else { return XCTFail("the photo") }
        XCTAssertNotEqual(ref.id, old.id)
        XCTAssertEqual(ref.filterName, "warm")

        XCTAssertEqual(doc.fileNames.count, 4)
        XCTAssertEqual(first.newFiles.count, 4, "photo, sticker, clip, backdrop")
        for upload in first.newFiles {
            XCTAssertEqual(upload.fileName, "\(upload.assetID.uuidString).\(upload.fileName.suffix(3))")
            XCTAssertEqual(upload.pageID, first.page.id)
            XCTAssertTrue(FileManager.default.fileExists(atPath: media.appendingPathComponent(upload.fileName).path))
            XCTAssertFalse(original.imageFileNames.contains(upload.fileName))
        }
        XCTAssertTrue(Set(first.newFiles.map(\.assetID)).isDisjoint(with: second.newFiles.map(\.assetID)),
                      "a file belongs to one page: two copies never share one")
        XCTAssertEqual(Dictionary(grouping: first.newFiles, by: \.kind).mapValues(\.count),
                       [.photo: 1, .sticker: 1, .audio: 1, .backdrop: 1])
        XCTAssertEqual(first.newFiles.first { $0.kind == .sticker }?.contentType, "image/png", "its cut-out kept")
        XCTAssertEqual(first.newFiles.first { $0.kind == .backdrop }?.contentType, "image/jpeg")
        XCTAssertEqual(first.newFiles.first { $0.kind == .photo }?.contentType, "image/jpeg")
        for name in original.imageFileNames {
            XCTAssertTrue(images.exists(fileName: name), "the original's files stay")
        }
    }

    func testLocalFieldsAndAIDescriptionsStayHomeAndEveryElementIsTheWriters() throws {
        let original = try savedPage()
        let before = Date()
        let copy = try copier().copy(original)
        let memory = copy.page.doc.memory

        XCTAssertNil(memory.savedAt)
        XCTAssertFalse(memory.isDraft)
        XCTAssertEqual(memory.backgroundSummary, "")
        guard case .image(let ref) = memory.items[1].content,
              case .sticker(let sticker) = memory.items[2].content,
              case .sound(let clip) = memory.items[3].content else { return XCTFail("the elements") }
        XCTAssertEqual(ref.summary, "")
        XCTAssertEqual(ref.displayName, "Library photo")
        XCTAssertEqual(sticker.prompt, "")
        XCTAssertEqual(sticker.symbolName, "tram")
        XCTAssertEqual(clip.note, "bell")
        XCTAssertEqual(clip.duration, 3)
        XCTAssertEqual([memory.title, memory.body, memory.pageColorName], ["Tram 28", "up the hill", "#FFEEDD"])
        XCTAssertEqual(memory.paper, .grid)
        XCTAssertEqual(memory.memoryDate, original.memoryDate, "the day it is about stays")
        XCTAssertGreaterThanOrEqual(memory.createdAt, before, "\"Added by ...\" says when it was added")

        XCTAssertEqual(copy.page.doc.authors, Dictionary(uniqueKeysWithValues: memory.items.map {
            ($0.id.uuidString, me)
        }))
        XCTAssertEqual(copy.page.mode, .own)
        XCTAssertEqual(copy.page.author, me)

        let json = try XCTUnwrap(String(data: SharingJSON.encoder.encode(copy.page.doc), encoding: .utf8))
        for key in ["savedAt", "isDraft", "hasBeenSaved", "A yellow tram", "a tiny tram", "dusk over"] {
            XCTAssertFalse(json.contains(key), key)
        }
    }

    func testAJournalFileThatIsMissingOrNotWhatItShouldBeGoesWithout() throws {
        let garbage = try sounds.save(Data("mock-audio".utf8), id: UUID())
        let memory = Memory(title: "Odd", savedAt: .now, items: [
            CanvasItem(content: .image(ImageRef(displayName: "gone", fileName: "\(UUID().uuidString).png")),
                       position: .zero),
            CanvasItem(content: .sound(SoundClip(duration: 1, fileName: garbage)), position: .zero)
        ])
        let copy = try copier().copy(memory)
        XCTAssertEqual(copy.page.doc.fileNames, [], "drawn as its placeholder, as the journal draws it")
        XCTAssertEqual(copy.newFiles, [])
        XCTAssertEqual(copy.page.doc.memory.items.count, 2)
    }

    func testAVoiceClipGoesAsRecordedAsAudioMP4() throws {
        let copy = try copier().copy(try savedPage())
        let clip = try XCTUnwrap(copy.newFiles.first { $0.kind == .audio })
        XCTAssertEqual(clip.contentType, "audio/mp4")
        XCTAssertTrue(clip.fileName.hasSuffix(".m4a"))
        XCTAssertEqual(try Data(contentsOf: media.appendingPathComponent(clip.fileName)),
                       SharedImageFixtures.mpeg4Audio)
    }

    // MARK: No metadata leaves the phone

    func testNoGPSExifTIFFIPTCOrXMPBlockSurvivesReencoding() throws {
        let fixture = SharedImageFixtures.jpegWithEveryMetadataBlock()
        // The fixture has them all, read back with ImageIO.
        let before = try XCTUnwrap(SharedImageFixtures.properties(fixture))
        for block in [kCGImagePropertyGPSDictionary, kCGImagePropertyExifDictionary,
                      kCGImagePropertyTIFFDictionary, kCGImagePropertyIPTCDictionary] {
            XCTAssertNotNil(before[block], "fixture has \(block)")
        }
        XCTAssertTrue(SharedImageFixtures.hasXMPTag(fixture), "fixture has XMP")
        XCTAssertTrue(fixture.range(of: Data("http://ns.adobe.com/xap/1.0/".utf8)) != nil)

        for clean in [SharedImageCleaning.clean(fixture), SharedImageCleaning.clean(fixture, jpegOnly: true),
                      SharedImageCleaning.clean(SharedImageFixtures.png(alpha: true))] {
            let data = try XCTUnwrap(clean?.data)
            XCTAssertTrue(SharedImageFixtures.decodes(data), "still an image")
            let after = try XCTUnwrap(SharedImageFixtures.properties(data))
            for block in [kCGImagePropertyGPSDictionary, kCGImagePropertyTIFFDictionary,
                          kCGImagePropertyIPTCDictionary, kCGImagePropertyExifAuxDictionary,
                          kCGImagePropertyMakerAppleDictionary] {
                XCTAssertNil(after[block], "\(block) survived")
            }
            // ImageIO describes any image's pixels as {Exif} when reading:
            // nothing from a camera may be in it.
            let exif = after[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
            XCTAssertTrue(Set(exif.keys.map { $0 as String }).isSubset(of: [
                kCGImagePropertyExifColorSpace, kCGImagePropertyExifPixelXDimension,
                kCGImagePropertyExifPixelYDimension
            ].map { $0 as String }), "\(exif)")
            XCTAssertFalse(SharedImageFixtures.hasXMPTag(data), "XMP survived")
            for marker in ["Exif", "http://ns.adobe.com/xap", "Photoshop 3.0", "TestCam", "Lisbon", "2026:05:01"] {
                XCTAssertNil(data.range(of: Data(marker.utf8)), "\(marker) in the bytes")
            }
            // In the file itself: no metadata segment or chunk at all.
            XCTAssertEqual(Set(SharedImageFixtures.blocks(data)).subtracting(["APP0", "APP2", "APP14", "DQT",
                "SOF0", "SOF2", "DHT", "DRI", "IHDR", "IDAT", "IEND", "iCCP", "sRGB", "pHYs", "gAMA", "cHRM"]),
                           [], "\(SharedImageFixtures.blocks(data))")
        }
        XCTAssertTrue(SharedImageFixtures.blocks(fixture).contains("APP1"), "the fixture's Exif and XMP")
        XCTAssertTrue(SharedImageFixtures.blocks(fixture).contains("APP13"), "the fixture's IPTC")
    }

    func testTheOrientationIsDrawnIntoThePixels() throws {
        let fixture = SharedImageFixtures.jpegWithEveryMetadataBlock()
        XCTAssertEqual(SharedImageFixtures.properties(fixture)?[kCGImagePropertyOrientation] as? Int, 6)
        let clean = try XCTUnwrap(SharedImageCleaning.clean(fixture))
        let after = try XCTUnwrap(SharedImageFixtures.properties(clean.data))
        XCTAssertEqual(after[kCGImagePropertyPixelWidth] as? Int, 48, "turned as it was shown")
        XCTAssertEqual(after[kCGImagePropertyPixelHeight] as? Int, 64)
        XCTAssertNotEqual(after[kCGImagePropertyOrientation] as? Int, 6, "no tag turns it again")
    }

    // MARK: Too big to share

    func testAPageOverTheServersLimitsIsRefusedBeforeAnythingIsWritten() throws {
        let many = Memory(title: "Busy", savedAt: .now, items: (0...200).map {
            CanvasItem(content: .text(TextBlock(text: "\($0)")), position: .zero)
        })
        XCTAssertEqual(copier().check(many), .tooManyElements)
        XCTAssertThrowsError(try copier().copy(many)) { XCTAssertEqual($0 as? SharedCopyProblem, .tooManyElements) }
        let fits = Memory(title: "Busy", savedAt: .now, items: Array(many.items.prefix(200)))
        XCTAssertNil(copier().check(fits), "200 elements fit")

        let long = Memory(title: "Essay", savedAt: .now, items: [
            CanvasItem(content: .text(TextBlock(text: String(repeating: "a", count: 256_000))), position: .zero)
        ])
        XCTAssertEqual(copier().check(long), .documentTooLarge)
        XCTAssertThrowsError(try copier().copy(long)) {
            XCTAssertEqual($0 as? SharedCopyProblem, .documentTooLarge)
        }

        let page = try savedPage()
        let small = SharedLimits(elements: 200, documentBytes: 256_000, imageBytes: 100, audioBytes: 20_000_000,
                                 snapshotBytes: 12_000_000)
        XCTAssertEqual(copier(small).check(page), .fileTooLarge(.photo))
        XCTAssertThrowsError(try copier(small).copy(page)) {
            XCTAssertEqual($0 as? SharedCopyProblem, .fileTooLarge(.photo))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: media.path), "nothing written")
        XCTAssertNil(copier().check(page))
    }

    func testTheDocumentIsMeasuredAsCompactJSONTheWayTheServerDoes() throws {
        let doc = SharedPageDoc(memory: Memory(title: "a/b", createdAt: Date(timeIntervalSince1970: 0)))
        let compact = try XCTUnwrap(String(data: {
            let encoder = SharingJSON.encoder
            encoder.outputFormatting = [.withoutEscapingSlashes]
            return try encoder.encode(doc)
        }(), encoding: .utf8))
        XCTAssertEqual(doc.compactSize, compact.utf8.count)
        XCTAssertTrue(compact.contains("\"a/b\""), "slashes as Python writes them")
    }

    func testTheSnapshotIsACleanJPEGAndOverItsLimitTheCopyLeavesNothing() throws {
        var copy = try copier().copy(try savedPage())
        try copier().addSnapshot(SharedImageFixtures.jpegWithEveryMetadataBlock(), to: &copy)
        let snapshot = try XCTUnwrap(copy.newFiles.last)
        XCTAssertEqual(snapshot.kind, .snapshot)
        XCTAssertEqual(snapshot.contentType, "image/jpeg")
        XCTAssertEqual(copy.page.snapshotAssetID, snapshot.assetID)
        XCTAssertEqual(copy.page.snapshotFileName, snapshot.fileName)
        let bytes = try Data(contentsOf: media.appendingPathComponent(snapshot.fileName))
        XCTAssertNil(SharedImageFixtures.properties(bytes)?[kCGImagePropertyGPSDictionary])

        let tight = SharedLimits(elements: 200, documentBytes: 256_000, imageBytes: 8_000_000,
                                 audioBytes: 20_000_000, snapshotBytes: 10)
        var refused = try copier(tight).copy(try savedPage())
        XCTAssertThrowsError(try copier(tight).addSnapshot(SharedImageFixtures.png(alpha: false), to: &refused)) {
            XCTAssertEqual($0 as? SharedCopyProblem, .fileTooLarge(.snapshot))
        }
        for file in refused.newFiles {
            XCTAssertFalse(FileManager.default.fileExists(atPath: media.appendingPathComponent(file.fileName).path))
        }
    }
}
