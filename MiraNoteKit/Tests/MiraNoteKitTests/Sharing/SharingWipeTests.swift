import XCTest
@testable import MiraNoteKit

/// ios #316 part 6: sign-out and Delete account wipe `Documents/Shared/`
/// and the outbox; another account signing in starts empty; an ended
/// sign-in keeps them. The journal is never touched.
@MainActor
final class SharingWipeTests: XCTestCase {
    var root: URL!
    var folder: URL { root.appendingPathComponent("Shared", isDirectory: true) }
    /// A journal folder beside it, as `MiraNoteImages` is in Documents.
    var journal: URL { root.appendingPathComponent("MiraNoteImages", isDirectory: true) }
    let me = "00000000-0000-4000-8000-000000000001"
    let other = "00000000-0000-4000-8000-0000000000b2"
    var api: FakeSharingAPI!
    var accounts: FakeAccountsAPI!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("wipe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: true)
        try Data("journal photo".utf8).write(to: journal.appendingPathComponent("A1.jpg"))
        api = FakeSharingAPI(me: me)
        accounts = FakeAccountsAPI()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func tokens(_ userID: String) -> AccountTokens {
        AccountTokens(accessToken: "access-\(userID)", refreshToken: "refresh-\(userID)", userID: userID,
                      accessExpiresAt: Date().addingTimeInterval(3600))
    }

    /// Signed in as `me`, with a shared collection, a file and a waiting write.
    func sharing() throws -> (Account, SharingEngine) {
        let account = Account(store: InMemoryTokenStore(tokens(me)), api: accounts, apple: FakeApple())
        let engine = SharingEngine(store: SharedStore(directory: folder), api: api,
                                   accountID: { account.userID }, runsOnItsOwn: false)
        engine.attach(to: account)
        let collection = try XCTUnwrap(engine.createCollection(title: "Lisbon"))
        try engine.store.saveMedia(Data("shared photo".utf8), fileName: "B2.jpg")
        engine.savePage(SharedPage(id: UUID(), author: me, doc: SharedPageDoc(memory: Memory(title: "x"))),
                        in: collection)
        XCTAssertTrue(FileManager.default.fileExists(atPath: engine.store.fileURL.path))
        return (account, engine)
    }

    func assertWiped(_ engine: SharingEngine, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(engine.library, SharedLibrary(), file: file, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "Documents/Shared/ is gone",
                       file: file, line: line)
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.appendingPathComponent("A1.jpg").path),
                      "the journal is not touched", file: file, line: line)
        XCTAssertEqual(SharingEngine(store: SharedStore(directory: folder), api: api, accountID: { nil },
                                     runsOnItsOwn: false).library, SharedLibrary(), "and stays gone after a relaunch",
                       file: file, line: line)
    }

    func testSignOutWipesTheSharedStoreAndTheOutbox() async throws {
        let (account, engine) = try sharing()
        await account.signOut()
        assertWiped(engine)
    }

    func testDeletingTheAccountWipesThem() async throws {
        let (account, engine) = try sharing()
        _ = try await account.deleteAccount()
        assertWiped(engine)
    }

    /// The server's 401 to a delete: the account may be gone already.
    func testADeleteAnsweredWithAnEndedSignInWipesThemToo() async throws {
        let (account, engine) = try sharing()
        accounts.deleteResult = .failure(BackendError.server(status: 401, detail: nil))
        do {
            _ = try await account.deleteAccount()
            XCTFail("signed out")
        } catch {}
        assertWiped(engine)
    }

    func testADeleteThatNeverReachedTheServerKeepsThem() async throws {
        let (account, engine) = try sharing()
        accounts.deleteResult = .failure(BackendError.offline)
        _ = try? await account.deleteAccount()
        XCTAssertEqual(engine.library.collections.count, 1)
        XCTAssertEqual(engine.library.outbox.count, 2)
    }

    /// The server refused the renewed token: the same writer signs in
    /// again, and their unsent writes go then.
    func testAnEndedSignInKeepsThemAndTheSameWriterGoesOn() async throws {
        let (account, engine) = try sharing()
        account.endSignIn(refused: "access-\(me)")
        XCTAssertFalse(account.isSignedIn)
        XCTAssertEqual(engine.library.outbox.count, 2)
        await engine.drain()
        XCTAssertEqual(api.calls, [], "paused while signed out")

        accounts.signInResult = tokens(me)
        try await account.signIn()
        await engine.drain()
        XCTAssertEqual(engine.library.collections.count, 1)
        XCTAssertEqual(engine.library.outbox, [])
        XCTAssertEqual(api.calls, ["PUT collection", "PUT page"])
    }

    func testAnotherAccountSigningInStartsEmpty() async throws {
        let (account, engine) = try sharing()
        account.endSignIn(refused: "access-\(me)")
        accounts.signInResult = tokens(other)
        try await account.signIn()
        assertWiped(engine)
    }

    func testAtLaunchALibraryOfAnotherAccountGoesAndSignedOutItStays() throws {
        let (_, engine) = try sharing()
        XCTAssertEqual(engine.library.accountID, me)

        let signedOut = SharingEngine(store: SharedStore(directory: folder), api: api, accountID: { nil },
                                      runsOnItsOwn: false)
        XCTAssertEqual(signedOut.library.collections.count, 1, "whoever signs in next decides")

        let someoneElse = SharingEngine(store: SharedStore(directory: folder), api: api,
                                        accountID: { [other] in other }, runsOnItsOwn: false)
        XCTAssertEqual(someoneElse.library, SharedLibrary())
        assertWiped(someoneElse)
    }

    /// A pull out when the wipe comes records nothing of what it brings.
    func testAPullOutDuringAWipeRecordsNothing() async throws {
        let (_, engine) = try sharing()
        await engine.drain()
        var held: CheckedContinuation<Void, Never>?
        api.gate = { route in
            guard route == "POST sync" else { return }
            await withCheckedContinuation { held = $0 }
        }
        async let pulled: Void = engine.pull(.refresh)
        await eventually { held != nil }
        engine.wipe()
        held?.resume()
        await pulled
        assertWiped(engine)
    }
}
