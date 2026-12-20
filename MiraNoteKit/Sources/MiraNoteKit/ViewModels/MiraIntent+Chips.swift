import Foundation

// The app's own chips' fast path ("Add a soft title"): a journal-mode turn
// with the app's fixed instruction, not the user's words. Typed asks for
// new words go to Mira instead (ios #166). Split from MiraIntent.swift for
// the type-body size cap.
extension MiraIntent {
    /// The chips' title and caption cues; typed words never reach these.
    /// "title" is a noun, not a request: only an add-shaped ask writes one.
    @MainActor
    static func chipWords(_ lowered: String, editor: CanvasViewModel) -> MiraIntent? {
        if lowered.contains("title"), Self.wantsANewTitle(lowered) {
            return .addTitle(pageNotes: [ChatNote(page: editor.composedMemory())])
        }
        if Self.captionCues.contains(where: lowered.contains) {
            return .addCaption(pageNotes: [ChatNote(page: editor.composedMemory())])
        }
        return nil
    }

    static func performAddTitle(chat: ChatService, pageNotes: [ChatNote]) async throws -> MiraOutcome {
        let reply = try await chat.reply(
            to: Self.writtenInChinese(pageNotes)
                // gei zhe yi ye qi yi ge jianduan, rouhe de biaoti: bu chaoguo
                // shi ge zi, wennuan er juti. zhi huida biaoti benshen.
                ? "\u{7ED9}\u{8FD9}\u{4E00}\u{9875}\u{8D77}\u{4E00}\u{4E2A}\u{7B80}\u{77ED}\u{3001}\u{67D4}"
                    + "\u{548C}\u{7684}\u{6807}\u{9898}\u{FF1A}\u{4E0D}\u{8D85}\u{8FC7}\u{5341}\u{4E2A}\u{5B57}"
                    + "\u{FF0C}\u{6E29}\u{6696}\u{800C}\u{5177}\u{4F53}\u{3002}\u{53EA}\u{56DE}\u{7B54}\u{6807}"
                    + "\u{9898}\u{672C}\u{8EAB}\u{3002}"
                : "Give this page a short, soft title: five words or fewer, "
                    + "warm and concrete. Answer with the title only.",
            sessionID: nil,
            notes: pageNotes
        )
        let title = MiraIntent.cleanTitle(reply.text)
        return .titleAdded(title.isEmpty ? String(appCopy: "A quiet moment") : title, MiraReceipt(
            changed: String(appCopy: "Added a soft title."),
            kept: String(appCopy: "Your words and photos are unchanged.")
        ))
    }

    static func performAddCaption(chat: ChatService, pageNotes: [ChatNote]) async throws -> MiraOutcome {
        let reply = try await chat.reply(
            to: Self.writtenInChinese(pageNotes)
                // wei zhe yi ye xie yi liang ju wennuan de hua, ruguo you
                // zhaopian, jiu xiexie zhaopian. zhi huida zhe ji ju hua, yong
                // zhe yi ye de yuyan xie. buyao pinglun, buyao markdown,
                // buyao biaoqing fuhao.
                ? "\u{4E3A}\u{8FD9}\u{4E00}\u{9875}\u{5199}\u{4E00}\u{4E24}\u{53E5}\u{6E29}\u{6696}\u{7684}"
                    + "\u{8BDD}\u{FF0C}\u{5982}\u{679C}\u{6709}\u{7167}\u{7247}\u{FF0C}\u{5C31}\u{5199}\u{5199}"
                    + "\u{7167}\u{7247}\u{3002}\u{53EA}\u{56DE}\u{7B54}\u{8FD9}\u{51E0}\u{53E5}\u{8BDD}\u{FF0C}"
                    + "\u{7528}\u{8FD9}\u{4E00}\u{9875}\u{7684}\u{8BED}\u{8A00}\u{5199}\u{3002}\u{4E0D}\u{8981}"
                    + "\u{8BC4}\u{8BBA}\u{FF0C}\u{4E0D}\u{8981} markdown\u{FF0C}\u{4E0D}\u{8981}\u{8868}\u{60C5}"
                    + "\u{7B26}\u{53F7}\u{3002}"
                : "Write one or two warm sentences for this page -- about "
                    + "its photo if it has one. Answer with the sentences only, "
                    + "in the language the page is written in. No commentary, "
                    + "no markdown, no emoji.",
            sessionID: nil,
            notes: pageNotes
        )
        let words = MiraIntent.cleanPlacedText(reply.text)
        guard !words.isEmpty else {
            throw MiraClarifyError(
                question: String(appCopy: "I could not find words for this page -- try again?"),
                chips: ["Try again"]
            )
        }
        return .textAdded(words, MiraReceipt(
            changed: String(appCopy: "Added a few words."),
            kept: String(appCopy: "Everything else stayed put.")
        ))
    }

    /// The page's own words are Chinese: at least as many Han characters
    /// as Latin words. The chips' instruction is then written in Chinese,
    /// because the server's language guard holds the reply to the
    /// message's language (phase 1, 4c: an English instruction had a
    /// Chinese page's words rewritten into English). Photo sentences are
    /// vision's, in English on every page, so they do not count.
    static func writtenInChinese(_ notes: [ChatNote]) -> Bool {
        var han = 0
        var latinWords = 0
        for note in notes {
            for line in [note.title] + note.body.components(separatedBy: "\n") where !line.hasPrefix("(photo) ") {
                han += line.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
                latinWords += line.split { !($0.isASCII && $0.isLetter) }.count
            }
        }
        return han > 0 && han >= latinWords
    }
}
