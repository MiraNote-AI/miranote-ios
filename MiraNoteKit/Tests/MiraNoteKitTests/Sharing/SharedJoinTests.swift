import XCTest
@testable import MiraNoteKit

/// ios #318 (IOS-3) on the in-memory server: a link's invite (route 11),
/// then the join (route 12): signed in, signed out through sign-in and
/// the name, a member straight in, and every refusal in design.md 1.2's
/// terms.
@MainActor
final class SharedJoinTests: SharingSyncCase {
    private let porto = UUID()
    private var signedIn = true

    /// A token as the server makes them: 43 characters of base64url.
    private func token(_ name: String) -> String {
        name + String(repeating: "_", count: 43 - name.count)
    }

    /// Ann's "Porto" with Sam and one page with a snapshot; the writer is
    /// not in it, and has a name on the server unless `named` is false.
    private func porto(named: Bool = true) {
        api.now = { [unowned self] in clock }
        api.serverSetName("Ann Lee", for: ann)
        api.serverCreate(porto, title: "Porto", owner: ann, members: [ann: .owner, "sam": .editor])
        annSaves("Ribeira", in: porto, snapshot: UUID())
        api.serverLink(token("porto_editor"), to: porto, role: .editor)
        api.serverLink(token("porto_viewer"), to: porto, role: .viewer)
        if named { api.serverSetName("Mia", for: me) }
    }

    private func signedOutEngine() -> SharingEngine {
        signedIn = false
        return SharingEngine(store: SharedStore(directory: folder), api: api,
                             accountID: { [unowned self] in signedIn ? me : nil },
                             now: { [unowned self] in clock }, runsOnItsOwn: false)
    }

    private func calls(_ route: String) -> Int { api.calls.filter { $0 == route }.count }

    // MARK: Joining

    func testTheInviteShowsWhatTheLinkOpensThenTheJoinPullsAndOpensIt() async throws {
        porto()
        let engine = engine()
        let join = SharedJoin(token: token("porto_editor"), engine: engine)
        await join.load()
        XCTAssertEqual(join.step, .invite)
        let info = try XCTUnwrap(join.info)
        XCTAssertEqual(info.collection.title, "Porto")
        XCTAssertEqual(info.collection.ownerName, "Ann Lee")
        XCTAssertEqual(info.collection.memberCount, 2)
        XCTAssertEqual(info.collection.pageCount, 1)
        XCTAssertEqual(info.role, .editor)
        XCTAssertFalse(info.member)
        XCTAssertEqual(join.cover, Data("snapshot Ribeira".utf8), "the cover's bytes")
        XCTAssertEqual(calls("GET storage"), 1, "fetched once")
        XCTAssertEqual(calls("POST join"), 0, "nothing joined before Join")

        await join.join(permit: { true })
        XCTAssertEqual(join.step, .joined(porto))
        let joined = try XCTUnwrap(engine.library.collection(porto))
        XCTAssertEqual(joined.role, .editor)
        XCTAssertEqual(joined.ownerID, ann, "pulled")
        XCTAssertEqual(titles(engine, porto), ["Ribeira"])
        XCTAssertEqual(calls("POST sync"), 1, "pull(.joined)")
        XCTAssertEqual(join.token, token("porto_editor"), "kept for Report (IOS-8)")
    }

    func testAViewerLinkJoinsAsAViewer() async {
        porto()
        let engine = engine()
        let join = SharedJoin(token: token("porto_viewer"), engine: engine)
        await join.load()
        XCTAssertEqual(join.info?.role, .viewer)
        await join.join(permit: { true })
        XCTAssertEqual(engine.library.collection(porto)?.role, .viewer)
    }

    func testAMemberGoesStraightInAlsoThroughAnOldLink() async {
        porto()
        let engine = await joinedAlready()
        let join = SharedJoin(token: token("porto_viewer"), engine: engine)
        await join.load()
        XCTAssertEqual(join.step, .joined(porto), "no invite")
        XCTAssertEqual(engine.library.collection(porto)?.role, .editor, "their own role, not the link's")

        api.serverLink(token("porto_old"), to: porto, role: .editor, expiresAt: clock.addingTimeInterval(-60))
        api.serverLink(token("porto_reset"), to: porto, role: .editor, revoked: true)
        for old in ["porto_old", "porto_reset"] {
            let again = SharedJoin(token: token(old), engine: engine)
            await again.load()
            XCTAssertEqual(again.step, .joined(porto), old)
        }
    }

    private func joinedAlready() async -> SharingEngine {
        let engine = engine()
        try? await engine.join(token: token("porto_editor"), title: "Porto")
        return engine
    }

    func testSignedOutSignInThenTheNameThenTheJoin() async throws {
        porto(named: false)
        let engine = signedOutEngine()
        let join = SharedJoin(token: token("porto_editor"), engine: engine)
        await join.load()
        XCTAssertEqual(join.step, .invite, "the public invite")

        await join.join(permit: { false })
        XCTAssertEqual(join.step, .invite, "Not now on the sign-in sheet")
        XCTAssertEqual(calls("POST join"), 0)

        await join.join(permit: { [unowned self] in
            signedIn = true
            return true
        })
        XCTAssertEqual(join.step, .name, "profile_required: How should others see you?")

        await join.join(name: "   ")
        XCTAssertEqual(join.step, .name)
        XCTAssertTrue(join.nameRefused)
        XCTAssertEqual(calls("POST join"), 1, "a name the server would refuse is not sent")

        await join.join(name: " Mia Chen ")
        XCTAssertEqual(join.step, .joined(porto))
        XCTAssertFalse(join.nameRefused)
        XCTAssertEqual(api.serverDisplayName, "Mia Chen")
        XCTAssertEqual(engine.library.displayName, "Mia Chen", "not asked again at the first share")
    }

    func testTheJoinedCollectionStaysWhenThePullFails() async {
        porto()
        let engine = engine()
        api.failures["POST sync"] = [.network(.offline)]
        let id = try? await engine.join(token: token("porto_editor"), title: "Porto")
        XCTAssertEqual(id, porto)
        XCTAssertEqual(engine.library.collection(porto)?.title, "Porto", "on Home at once")
        XCTAssertTrue(engine.isSharing, "so the next pull asks for it")
        await engine.pull(.foreground)
        XCTAssertEqual(engine.library.collection(porto)?.ownerID, ann)
        XCTAssertEqual(titles(engine, porto), ["Ribeira"])
    }

    func testJoiningNeedsASignIn() async {
        porto()
        do {
            try await signedOutEngine().join(token: token("porto_editor"), title: nil)
            XCTFail("signed out")
        } catch {
            XCTAssertEqual(error as? SharingError, .signedOut)
        }
        XCTAssertEqual(calls("POST join"), 0)
    }

    // MARK: What goes wrong

    func testALinkCutShortAsksNothing() async {
        let join = SharedJoin(token: "Xb3k", engine: engine())
        await join.load()
        XCTAssertEqual(join.step, .problem(.linkGone(owner: nil)))
        XCTAssertTrue(api.calls.isEmpty)
    }

    func testExpiredResetAndDeletedLinksNoLongerWork() async {
        porto()
        api.serverLink(token("porto_old"), to: porto, role: .editor, expiresAt: clock.addingTimeInterval(-60))
        api.serverLink(token("porto_reset"), to: porto, role: .editor, revoked: true)
        let gone = UUID()
        api.serverCreate(gone, title: "Gone", owner: ann, members: [ann: .owner])
        api.serverLink(token("gone"), to: gone, role: .editor)
        api.serverDeleteCollection(gone)
        for name in ["porto_old", "porto_reset", "gone", "nobody"] {
            let join = SharedJoin(token: token(name), engine: engine())
            await join.load()
            XCTAssertEqual(join.step, .problem(.linkGone(owner: nil)), name)
        }
        XCTAssertFalse(JoinProblem.linkGone(owner: nil).canRetry)
    }

    func testRefusalsAfterTheInviteSayWhy() async {
        struct Case {
            let name: String
            let refuse: (FakeSharingAPI) -> Void
            let problem: JoinProblem
            init(_ name: String, _ refuse: @escaping (FakeSharingAPI) -> Void, _ problem: JoinProblem) {
                self.name = name
                self.refuse = refuse
                self.problem = problem
            }
        }
        let cases: [Case] = [
            Case("removed or blocked", { [porto, me] api in api.serverBar(me, from: porto) }, .cannotJoin),
            Case("full", { [porto] api in
                for index in 0..<8 { api.serverAddMember("m\(index)", to: porto) }
            }, .full),
            Case("suspended", { api in api.suspended = true }, .suspended),
            Case("in 100 collections", { api in api.failures["POST join"] = [.refused(status: 409,
                                                                              reason: .collectionLimit,
                                                                              detail: nil)] }, .tooMany),
            Case("rate limited", { api in api.failures["POST join"] = [.rateLimited(retryAfter: 30)] }, .rateLimited),
            Case("reset between invite and join", { [unowned self, porto] api in
                api.serverLink(token("porto_editor"), to: porto, role: .editor, revoked: true)
            }, .linkGone(owner: "Ann Lee"))
        ]
        for item in cases {
            let (name, refuse, problem) = (item.name, item.refuse, item.problem)
            try? FileManager.default.removeItem(at: folder)
            api = FakeSharingAPI(me: me)
            porto()
            let join = SharedJoin(token: token("porto_editor"), engine: engine())
            await join.load()
            XCTAssertEqual(join.step, .invite, name)
            refuse(api)
            await join.join(permit: { true })
            XCTAssertEqual(join.step, .problem(problem), name)
        }
    }

    func testOfflineSaysSoAndTryAgainGoesOn() async {
        porto()
        let engine = engine()
        let join = SharedJoin(token: token("porto_editor"), engine: engine)
        api.failures["GET link"] = [.network(.offline)]
        await join.load()
        XCTAssertEqual(join.step, .problem(.offline))
        XCTAssertTrue(JoinProblem.offline.canRetry)
        await join.retry()
        XCTAssertEqual(join.step, .invite)

        api.failures["POST join"] = [.network(.unreachable)]
        await join.join(permit: { true })
        XCTAssertEqual(join.step, .problem(.offline))
        await join.retry()
        XCTAssertEqual(join.step, .joined(porto))
    }

    func testACoverThatFailsLeavesThePlaceholder() async {
        porto()
        api.failures["GET storage"] = [.unavailable(status: 403)]
        let join = SharedJoin(token: token("porto_editor"), engine: engine())
        await join.load()
        XCTAssertEqual(join.step, .invite)
        XCTAssertNil(join.cover)
        XCTAssertEqual(calls("GET storage"), 1, "not asked again")
    }

    func testEveryRefusalReadsAsAProblem() {
        func problem(_ status: Int, _ reason: SharingReason, owner: String? = "Ann") -> JoinProblem {
            JoinProblem(.refused(status: status, reason: reason, detail: nil), owner: owner)
        }
        XCTAssertEqual(problem(404, .notFound), .linkGone(owner: "Ann"))
        XCTAssertEqual(problem(410, .linkExpired), .linkGone(owner: "Ann"))
        XCTAssertEqual(problem(410, .linkRevoked, owner: nil), .linkGone(owner: nil))
        XCTAssertEqual(problem(410, .collectionDeleted), .linkGone(owner: "Ann"))
        XCTAssertEqual(problem(403, .cannotJoin), .cannotJoin)
        XCTAssertEqual(problem(409, .collectionFull), .full)
        XCTAssertEqual(problem(409, .collectionLimit), .tooMany)
        XCTAssertEqual(problem(403, .suspended), .suspended)
        XCTAssertEqual(problem(422, .other("new_rule")), .failed)
        XCTAssertEqual(JoinProblem(.rateLimited(retryAfter: nil), owner: nil), .rateLimited)
        XCTAssertEqual(JoinProblem(.network(.offline), owner: nil), .offline)
        XCTAssertEqual(JoinProblem(.unavailable(status: 503), owner: nil), .failed)
        XCTAssertEqual(SharingReason(status: 403, body: ["reason": "suspended"]), .suspended)
        XCTAssertEqual(SharingReason.suspended.code, "suspended")
    }
}

private extension FakeSharingAPI {
    func serverAddMember(_ userID: String, to collection: UUID) {
        collections[collection]?.members[userID] = .viewer
    }
}
