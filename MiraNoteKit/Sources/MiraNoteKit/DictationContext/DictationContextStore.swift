import Foundation

/// The single place that owns the on-device dictation lexicon and
/// correction list: builds and updates them from saved pages and edits,
/// and answers the transcription client's request for the current
/// context. An actor, not `@MainActor`: the canvas editor and home view
/// model (both main-actor) just fire a `Task` into it and move on, so
/// term extraction and disk writes never touch the UI thread. The
/// lexicon and corrections are loaded once, at construction, so
/// `currentContext()` is always a cached, in-memory read.
public actor DictationContextStore {
    public static let shared = DictationContextStore()

    private let lexiconStore: LexiconStore
    private let correctionStore: CorrectionStore
    /// Several page saves in a row (autosave ticks) coalesce into one
    /// rebuild instead of writing the lexicon file after every one.
    private let debounce: Duration

    private var lexicon: [LexiconEntry]
    private var corrections: [CorrectionPair]
    private var dictationBaselines: [UUID: String] = [:]
    private var pendingLexiconWrite: Task<Void, Never>?

    public init(
        lexiconStore: LexiconStore = LexiconStore(),
        correctionStore: CorrectionStore = CorrectionStore(),
        debounce: Duration = .seconds(1.5)
    ) {
        self.lexiconStore = lexiconStore
        self.correctionStore = correctionStore
        self.debounce = debounce
        self.lexicon = lexiconStore.load()
        self.corrections = correctionStore.load()
    }

    /// Call on every page save with that page's own text, not the whole
    /// library -- the store already holds every term seen before, this
    /// just folds in what is new or more recent. Returns the scheduled
    /// write so callers that want to (tests) can await it; production
    /// call sites fire it and move on.
    @discardableResult
    public func rebuildLexicon(fromPageText text: String) -> Task<Void, Never> {
        pendingLexiconWrite?.cancel()
        let task = Task { [debounce] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            await self.mergeAndSaveLexicon(terms: LexiconBuilder.extractTerms(from: text))
        }
        pendingLexiconWrite = task
        return task
    }

    private func mergeAndSaveLexicon(terms: [String]) {
        guard !terms.isEmpty else { return }
        lexicon = LexiconStore.merging(terms, into: lexicon)
        try? lexiconStore.save(lexicon)
    }

    /// The raw text just after a dictation insertion landed in `itemID`'s
    /// block -- the baseline a later edit is diffed against. A second
    /// dictation into the same block before it is edited just replaces
    /// the baseline with the newer text.
    public func noteDictationBaseline(itemID: UUID, text: String) {
        dictationBaselines[itemID] = text
    }

    /// Called once an editing session on `itemID` ends: diffs its current
    /// text against the dictation baseline (if any), records a correction
    /// pair when the edit is a single short replacement, and always
    /// clears the baseline -- a second edit without new dictation has
    /// nothing to diff against.
    public func captureCorrection(itemID: UUID, currentText: String) {
        guard let baseline = dictationBaselines.removeValue(forKey: itemID) else { return }
        guard let found = CorrectionStore.diff(baseline: baseline, edited: currentText) else { return }
        corrections = CorrectionStore.recording(from: found.from, to: found.to, into: corrections)
        try? correctionStore.save(corrections)
        mergeAndSaveLexicon(terms: [found.to])
    }

    /// A cached read: the lexicon and corrections are already in memory,
    /// so building the request's context never waits on disk.
    public func currentContext() -> TranscriptionContext? {
        TranscriptionContext.build(lexicon: lexicon.map(\.text), corrections: corrections)
    }
}
