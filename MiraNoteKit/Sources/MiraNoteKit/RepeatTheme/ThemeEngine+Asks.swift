import CryptoKit
import Foundation

/// Round 1 inside a theme run (spec 6.5, D1-D7): which piles and themes are
/// asked, the sample and request, a stored answer reused for the same
/// question, the checks, one shorten round, and the library update.
extension ThemeEngine {
    /// A grown theme's list over the list Qwen last saw: at this, re-ask (C5).
    static let growth = 1.5
    /// The backend's limits for one round-1 call.
    static let maxSample = 20
    static let maxOldGroups = 12
    static let maxShorten = 7
    /// Round images, long side.
    static let imagePixels = 336

    /// What tonight's clustering gave, for the asks.
    struct Scene {
        let piles: [Pile]
        let moments: [String: Moment]
        let photos: [String: ThemePhoto]
        let calendar: Calendar
    }

    /// One round-1 question: a pile no theme follows (`big` nil), or a
    /// grown theme's own part of the pile it follows.
    struct Ask {
        let pile: Pile
        let big: ThemeRow?
        /// For the run's failure lines.
        let label: String
    }

    struct AskOutcome {
        var sent = false
        var failure: String?
        /// A call (round 1 or its shorten round) failed for a reason not
        /// about the pile (`AskFailure.stopsTheRun`): the run asks nothing
        /// more, as round 2's chain stops. A failure about the pile cools it
        /// instead (`AskFailure.coolsThePile`) and the run goes on.
        var stopsRun = false
        /// The whole library after the answer; nil when nothing changed.
        var rows: [ThemeRow]?
    }

    /// The questions of tonight (D1): every pile no theme follows (piles
    /// have 5 days by construction), and every followed big theme whose list
    /// is at least 1.5 times what Qwen last saw, sampled from its own part
    /// of the pile. A sensitive or blocked theme is never asked (D5).
    static func asks(_ claim: ClaimResult, rows: [ThemeRow], scene: Scene) -> [Ask] {
        var asks = claim.newPiles.map { Ask(pile: scene.piles[$0], big: nil, label: "New pile \($0 + 1)") }
        for row in rows where row.kind == .big && row.status != .sensitive && row.status != .blocked {
            guard let index = claim.follows[row.id], row.lastAskedCount > 0,
                  Double(row.members.count) >= growth * Double(row.lastAskedCount) else { continue }
            let pile = scene.piles[index]
            let followers = claim.follows.values.filter { $0 == index }.count
            guard let part = followers == 1 ? pile : Self.part(of: row, in: pile, moments: scene.moments) else {
                continue
            }
            asks.append(Ask(pile: part, big: row, label: "Theme \(row.name)"))
        }
        return asks
    }

    /// The moments of `pile` that hold a photo of the row's list, as a pile.
    static func part(of row: ThemeRow, in pile: Pile, moments: [String: Moment]) -> Pile? {
        let members = Set(row.members)
        let own = pile.momentIds.compactMap { moments[$0] }
            .filter { $0.photoIds.contains(where: members.contains) }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        guard !own.isEmpty else { return nil }
        var perDay: [String: Int] = [:]
        for moment in own { perDay[moment.day, default: 0] += 1 }
        return Pile(momentIds: own.map(\.id), days: perDay.count,
                    maxDayShare: Double(perDay.values.max() ?? 0) / Double(own.count), height: pile.height,
                    center: MomentBuilder.meanCenter(own.map(\.vector)))
    }

    /// The ids of every photo in the pile's moments.
    static func photoIds(of pile: Pile, scene: Scene) -> [String] {
        pile.momentIds.flatMap { scene.moments[$0]?.photoIds ?? [] }
    }

    /// Asks one question and folds the answer into `rows`.
    func ask(_ ask: Ask, rows: [ThemeRow], scene: Scene) async -> AskOutcome {
        let groups = PileSplits.make(ask.pile, moments: scene.moments, calendar: scene.calendar)
        var aesthetics: [String: Double] = [:]
        for id in ask.pile.momentIds { aesthetics[id] = scene.photos[id]?.aesthetics }
        let sample = Array(ThemeSampler.pick(ask.pile, moments: scene.moments, a: groups.a, b: groups.b,
                                             aesthetics: aesthetics, max: Self.maxSample).prefix(Self.maxSample))
        guard !sample.isEmpty else { return AskOutcome(failure: "\(ask.label): no photo to send") }
        let old = ask.big.flatMap { Self.oldNames($0, rows: rows) }
        let request = RoundOneRequest.make(pile: ask.pile, moments: scene.moments, a: groups.a, b: groups.b,
                                           photos: sample, old: old)
        let key = Self.key(themeId: ask.big?.id, sample: sample, old: old, offered: groups)
        // The theme the answer is about, logged with it: a new pile's is made
        // now (or kept from its stored answer), so the debug page links by id.
        let themeId = ask.big?.id ?? Self.newThemeId(stored: deps.rounds.answer(for: key)?.themeId, rows: rows)

        var outcome = AskOutcome()
        let answer: RoundOneAnswer
        switch await roundOne(request, key: key, offered: groups, themeId: themeId, sent: &outcome.sent) {
        case .success(let valid): answer = valid
        case .failure(let reason):
            outcome.failure = "\(ask.label): \(reason.text)"
            outcome.stopsRun = reason.stopsTheRun
            coolIfAboutThePile(reason, ask: ask, scene: scene)
            return outcome
        }
        let named: RoundOneAnswer
        switch await shortened(answer, key: key, themeId: themeId) {
        case .success(let short): named = short
        case .failure(let reason):
            outcome.failure = "\(ask.label): \(reason.text)"
            outcome.stopsRun = reason.stopsTheRun
            coolIfAboutThePile(reason, ask: ask, scene: scene)
            return outcome
        }

        var updated = ThemeLibrary.apply(named, to: ask.big, pile: ask.pile, moments: scene.moments, groups: groups,
                                         sample: sample, existing: rows, newId: themeId)
        if let parent = updated.first(where: { $0.id == themeId }) {
            // Small lists as every later run will make them.
            let lists = SubThemeRule.lists(children: updated.filter { $0.parentId == themeId }, parent: parent,
                                           in: parent.members, moments: scene.moments, photosById: scene.photos,
                                           calendar: scene.calendar)
            for index in updated.indices {
                if let list = lists[updated[index].id] { updated[index].members = list }
            }
        }
        outcome.rows = updated
        return outcome
    }

    /// A failure about the pile (an unusable answer, or its request refused
    /// or failed by the model) puts the ask on cooldown; any other does not.
    private func coolIfAboutThePile(_ reason: AskFailure, ask: Ask, scene: Scene) {
        guard reason.coolsThePile else { return }
        try? deps.cooldown.record(FailedAsk(at: deps.now(), photoIds: Self.photoIds(of: ask.pile, scene: scene)))
    }

    /// A new pile's theme id: the one its stored answer was logged with,
    /// while no row holds it (the library was lost), else a new UUID.
    static func newThemeId(stored: String?, rows: [ThemeRow]) -> String {
        guard let stored, !rows.contains(where: { $0.id == stored }) else { return UUID().uuidString }
        return stored
    }

    /// The names Qwen gave last time (spec 6.5): the big row's and its small
    /// rows', blank ones left out, at most 12 groups; nil without a name.
    static func oldNames(_ big: ThemeRow, rows: [ThemeRow]) -> RoundOneRequest.Old? {
        guard !big.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var seen = Set<String>()
        let groups = rows.filter { $0.kind == .small && $0.parentId == big.id }.map(\.name)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0).inserted }
        return RoundOneRequest.Old(pileName: big.name, groups: Array(groups.prefix(maxOldGroups)))
    }

    /// The re-ask key (decision 10): the same theme (or a new pile), the
    /// same sampled moments, the same old names and the same offered groups
    /// (id, key and member moments) ask the same question.
    static func key(themeId: String?, sample: [SampledPhoto], old: RoundOneRequest.Old?,
                    offered: (a: [SplitGroup], b: [SplitGroup])) -> String {
        let names = old.map { ([$0.pileName] + $0.groups).joined(separator: "|") } ?? ""
        let groups = (offered.a + offered.b).map { "\($0.id):\($0.key):\($0.momentIds.joined(separator: ","))" }
        let text = [themeId ?? "new", sample.map(\.momentId).joined(separator: ","), names,
                    groups.joined(separator: ";")].joined(separator: "\n")
        let digest = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        return "round1-" + digest.prefix(16)
    }

    // MARK: - Calls

    /// Why an ask did not give an answer to use.
    enum AskFailure: Error {
        case unreadableImage
        case call(ThemeRoundError)
        case answer(RoundOneProblem)

        var text: String {
            switch self {
            case .unreadableImage: return "a photo could not be read for round 1"
            case .call(let error): return "round 1 call failed (\(Self.describe(error)))"
            case .answer(let problem): return "round 1 answer not used (\(problem.rawValue))"
            }
        }

        /// The call failed for a reason not about the pile: no connection, a
        /// timeout (the model's too), 401, 429, 404 or another HTTP error.
        var stopsTheRun: Bool {
            if case .call(let error) = self { return !error.isAboutTheRequest }
            return false
        }

        /// About the pile itself, so the ask cools down: an unusable answer,
        /// or its request refused (400) or failed by the model other than by
        /// a timeout (`ThemeRoundError.isAboutTheRequest`, as round 2 judges).
        var coolsThePile: Bool {
            switch self {
            case .answer: return true
            case .call(let error): return error.isAboutTheRequest
            case .unreadableImage: return false
            }
        }

        static func describe(_ error: ThemeRoundError) -> String {
            switch error {
            case .unreachable: return "unreachable"
            case .unauthorized: return "unauthorized"
            case .rateLimited: return "rate limited"
            case .badRequest: return "bad request"
            case .model(let reason, _): return "model \(reason)"
            case .server(let status): return "server \(status)"
            }
        }
    }

    /// The checked answer: from the round log when this question was answered
    /// before (D4) and that answer still passes tonight's checks, else from
    /// the backend. Every answer the backend gives is
    /// logged, with its problem when it is not usable (so it is never
    /// reused); a failed call is simply asked again, and logs only the
    /// usage a model failure (502) reports, with no reply (never reused).
    private func roundOne(_ request: RoundOneRequest, key: String, offered: (a: [SplitGroup], b: [SplitGroup]),
                          themeId: String?, sent: inout Bool) async -> Result<RoundOneAnswer, AskFailure> {
        if let stored = deps.rounds.answer(for: key),
           case .success(let answer) = Self.checked(stored.reply, offered: offered) {
            return .success(answer)
        }
        var images: [(n: Int, jpeg: Data)] = []
        for number in request.photoIds.keys.sorted() {
            guard let id = request.photoIds[number], let data = await deps.imageData(id),
                  let jpeg = UploadImage.prepare(data, maxPixel: Self.imagePixels) else {
                return .failure(.unreadableImage)
            }
            images.append((number, jpeg))
        }
        sent = true
        let reply: RoundReply
        do {
            reply = try await deps.client.roundOne(request, images: images)
        } catch {
            let failure = error as? ThemeRoundError ?? .unreachable
            if case .model(_, let spent) = failure {
                try? deps.rounds.append(RoundLogEntry(at: deps.now(), kind: "round1", themeId: themeId, key: key,
                                                      reply: "", usage: spent, problem: nil, where: [:]))
            }
            return .failure(.call(failure))
        }
        let result = Self.checked(reply.reply, offered: offered)
        try? deps.rounds.append(RoundLogEntry(at: deps.now(), kind: "round1", themeId: themeId, key: key,
                                              reply: reply.reply, usage: reply.usage, problem: Self.problem(result),
                                              where: reply.where))
        return result.mapError { .answer($0) }
    }

    private static func checked(_ text: String, offered: (a: [SplitGroup], b: [SplitGroup]))
        -> Result<RoundOneAnswer, RoundOneProblem> {
        RoundOneAnswer.parse(text).flatMap { RoundOneValidator.validate($0, offered: offered) }
    }

    /// Names over 10 characters (or a same-part over 20) are sent once to be
    /// shortened (D6). A group still too long after that is dropped; a pile
    /// name still too long fails the ask (`tooLong`, asked again next run).
    private func shortened(_ answer: RoundOneAnswer, key: String,
                           themeId: String?) async -> Result<RoundOneAnswer, AskFailure> {
        let long = RoundOneValidator.tooLong(answer)
        guard !long.isEmpty else { return .success(answer) }
        let shortenKey = key + "-shorten"
        let text: String
        if let stored = deps.rounds.answer(for: shortenKey) {
            text = stored.reply
        } else {
            let reply: RoundReply
            do {
                reply = try await deps.client.shorten(Array(long.prefix(Self.maxShorten)))
            } catch {
                return .failure(.call(error as? ThemeRoundError ?? .unreachable))
            }
            text = reply.reply
            var problem: RoundOneProblem?
            if let fixed = Self.applyShortened(text, to: answer) {
                problem = Self.pileTooLong(fixed) ? .tooLong : nil
            } else {
                problem = .notJSON
            }
            try? deps.rounds.append(RoundLogEntry(at: deps.now(), kind: "shorten", themeId: themeId, key: shortenKey,
                                                  reply: text, usage: reply.usage, problem: problem, where: [:]))
        }
        var fixed = Self.applyShortened(text, to: answer) ?? answer
        fixed.groups = fixed.groups.filter {
            $0.name.count <= RoundOneValidator.maxNameCharacters
                && ($0.samePart ?? "").count <= RoundOneValidator.maxSamePartCharacters
        }
        return Self.pileTooLong(fixed) ? .failure(.answer(.tooLong)) : .success(fixed)
    }

    private static func problem(_ result: Result<RoundOneAnswer, RoundOneProblem>) -> RoundOneProblem? {
        if case .failure(let problem) = result { return problem }
        return nil
    }

    private static func pileTooLong(_ answer: RoundOneAnswer) -> Bool {
        (answer.pileName?.count ?? 0) > RoundOneValidator.maxNameCharacters
    }

    /// `answer` with the shortened names put back by key (`pile`, or a
    /// group's first `from` id); nil when the reply has no items object.
    static func applyShortened(_ text: String, to answer: RoundOneAnswer) -> RoundOneAnswer? {
        struct Item: Decodable {
            let key: String?
            let name: String?
            let samePart: String?
            private enum CodingKeys: String, CodingKey {
                case key, name
                case samePart = "same_part"
            }
        }
        struct Items: Decodable {
            let items: [Item]
        }
        guard let object = RoundOneAnswer.firstObject(in: text),
              let decoded = try? JSONDecoder().decode(Items.self, from: Data(object.utf8)) else { return nil }
        var fixed = answer
        for item in decoded.items {
            guard let key = item.key, let name = item.name, !name.isEmpty else { continue }
            if key == "pile" {
                fixed.pileName = name
            } else if let index = fixed.groups.firstIndex(where: { $0.from.first == key }) {
                fixed.groups[index].name = name
                if let samePart = item.samePart { fixed.groups[index].samePart = samePart }
            }
        }
        return fixed
    }
}
