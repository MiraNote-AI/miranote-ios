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
    private let styleStore: DictationStyleStore
    /// Several page saves in a row (autosave ticks) coalesce into one
    /// rebuild instead of writing the lexicon file after every one.
    private let debounce: Duration

    private var lexicon: [LexiconEntry]
    private var corrections: [CorrectionPair]
    private var style: DictationStyle
    /// Transcripts whose two versions differ, waiting to be matched to the
    /// insertion that landed them; a few, since chat dictation also passes
    /// through here and never lands in a block.
    private var recentTranscripts: [DictatedTranscript] = []
    private var dictationBaselines: [UUID: (text: String, transcript: DictatedTranscript?)] = [:]
    private var pendingLexiconWrite: Task<Void, Never>?

    public init(
        lexiconStore: LexiconStore = LexiconStore(),
        correctionStore: CorrectionStore = CorrectionStore(),
        styleStore: DictationStyleStore = DictationStyleStore(),
        debounce: Duration = .seconds(1.5)
    ) {
        self.lexiconStore = lexiconStore
        self.correctionStore = correctionStore
        self.styleStore = styleStore
        self.debounce = debounce
        self.lexicon = lexiconStore.load()
        self.corrections = correctionStore.load()
        self.style = styleStore.load()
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

    /// Which of a transcript's two versions to insert (the learned style
    /// preference); remembers the pair when they differ, so the edit that
    /// follows can vote on the preference.
    public func chooseText(raw: String, clean: String?) -> String {
        let shown = style.choose(raw: raw, clean: clean)
        if let clean, !clean.isEmpty, clean != raw {
            recentTranscripts.append(DictatedTranscript(raw: raw, clean: clean, shown: shown))
            recentTranscripts = Array(recentTranscripts.suffix(8))
        }
        return shown
    }

    /// The block's text just after a dictation insertion landed in
    /// `itemID`'s block -- the baseline a later edit is diffed against --
    /// and the dictated `words` it carried. A second dictation into the
    /// same block before it is edited just replaces the baseline with the
    /// newer text.
    public func noteDictationBaseline(itemID: UUID, text: String, words: String? = nil) {
        let key = words?.trimmingCharacters(in: .whitespacesAndNewlines)
        let index = recentTranscripts.lastIndex {
            $0.shown.trimmingCharacters(in: .whitespacesAndNewlines) == key
        }
        dictationBaselines[itemID] = (text, index.map { recentTranscripts.remove(at: $0) })
    }

    /// Called once an editing session on `itemID` ends: casts the
    /// dictation's style vote (when its two versions differed), diffs the
    /// current text against the dictation baseline (if any), records a
    /// correction pair when the edit is a single short replacement, and
    /// always clears the baseline -- a second edit without new dictation
    /// has nothing to diff against.
    public func captureCorrection(itemID: UUID, currentText: String) {
        guard let baseline = dictationBaselines.removeValue(forKey: itemID) else { return }
        var diffBase = baseline.text
        if let transcript = baseline.transcript,
           let review = DictationStyle.review(baseline: baseline.text, edited: currentText, transcript: transcript) {
            style = style.recording(wantsRaw: review.wantsRaw)
            try? styleStore.save(style)
            diffBase = review.diffBase
        }
        guard let found = CorrectionStore.diff(baseline: diffBase, edited: currentText) else { return }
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
