import MiraNoteKit
import SwiftUI

/// A shared page card's corner (design.md 5.3): the upload ring, the
/// cloud-slash while offline, a red dot when the server refused it, else
/// the "New" dot. Each on a small paper disk, so it reads on any cover.
struct SharedPageBadge: View {
    let state: SharedPageState
    let isNew: Bool

    var body: some View {
        switch state {
        case .uploading(let sent, let total):
            disk {
                ZStack {
                    Circle().stroke(Palette.hairline, lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: total > 0 ? CGFloat(sent) / CGFloat(total) : 0.1)
                        .stroke(Palette.forest, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 14, height: 14)
            }
        case .waitingForNetwork:
            disk {
                Image(systemName: "icloud.slash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.ink)
            }
        case .notSavedYet:
            disk {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.ink)
            }
        case .failed:
            // Red with a mark, so it never reads as the coral "New" dot.
            Image(systemName: "exclamationmark")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(Palette.onInk)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color(hex: 0xC4382F)))
                .overlay(Circle().strokeBorder(Palette.onInk, lineWidth: 1.5))
        case .synced:
            if isNew { NewDot() }
        }
    }

    private func disk(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(width: 24, height: 24)
            .background(Circle().fill(Palette.onInk.opacity(0.94)))
            .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: Metrics.hairline))
    }

    /// The line under the card, if the state has one.
    static func caption(_ state: SharedPageState) -> String? {
        switch state {
        case .synced:
            return nil
        case .uploading(let sent, let total):
            return total > 0 ? String(appCopy: "Uploading \(sent) of \(total)") : String(appCopy: "Uploading")
        case .waitingForNetwork:
            return String(appCopy: "Will upload when you're online")
        case .notSavedYet:
            return String(appCopy: "Couldn't save yet. Will try again.")
        case .failed:
            return String(appCopy: "Couldn't upload")
        }
    }

    /// What a refused page's red dot says when tapped.
    static func failureDetail(_ reason: String) -> String {
        switch reason {
        case "too_large": return String(appCopy: "Couldn't upload: the photo is too large")
        case "quota_exceeded": return String(appCopy: "Shared storage is full")
        case "forbidden_role", "not_member": return String(appCopy: "You can no longer add to this collection")
        case "suspended": return String(appCopy: "Your sharing is suspended.")
        default: return String(appCopy: "Couldn't upload this page")
        }
    }

    /// VoiceOver: who added it, who is adding to it now, then its state.
    static func accessibilityValue(byline: [String], state: SharedPageState, isNew: Bool,
                                   adding: String? = nil, draft: Bool = false) -> String {
        var parts = [byline.joined(separator: " + ")]
        if let adding { parts.append(adding) }
        if draft { parts.append(String(appCopy: "Draft")) }
        if let caption = caption(state) { parts.append(caption) }
        if state == .synced, isNew { parts.append(String(appCopy: "New")) }
        return parts.joined(separator: ", ")
    }
}

/// Members' names as the shared screens write them: the first name, "You"
/// for the writer, "A member" for someone without one.
@MainActor
enum SharedNames {
    static func first(_ userID: String, in collection: SharedCollection) -> String {
        if userID == SharedCollections.me { return String(appCopy: "You") }
        return collection.name(of: userID).map(SharedPeople.firstName) ?? String(appCopy: "A member")
    }

    /// "Sam is adding to this page", or "Sam and Ann are adding to this
    /// page" (design.md 2.3 and 5.3): the reader and the card of a page
    /// made together while others edit it; nil while nobody does.
    static func adding(_ editors: [String], in collection: SharedCollection) -> String? {
        let names = editors.map { first($0, in: collection) }
        guard let only = names.first else { return nil }
        if names.count == 1 { return String(appCopy: "\(only) is adding to this page") }
        return String(appCopy: "\(joined(names)) are adding to this page")
    }

    /// "Ann and Sam", "Ann, Sam, and Mia": in the app's language.
    static func joined(_ names: [String]) -> String {
        let list = ListFormatter()
        list.locale = AppSettings.shared.language.locale
        return list.string(from: names) ?? names.joined(separator: ", ")
    }

    /// A card's "Sam", or "Ann + Sam" for a page made together.
    static func cardLine(_ page: SharedPage, in collection: SharedCollection, hiding blocked: Set<String>) -> [String] {
        let authors = page.mode == .together ? page.authorIDs.filter { !blocked.contains($0) } : [page.author]
        return (authors.isEmpty ? [page.author] : authors).map { first($0, in: collection) }
    }
}
