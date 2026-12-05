import MiraNoteKit
import SwiftUI

/// The handoff's save receipt (screen 38): a 222 x 38 near-black capsule
/// with a check and "Saved to Files" in Bold 14 white; a failed save
/// takes the same capsule in #8C4A3A. Home borrows it for a page kept
/// as a draft (#137), for a saved page's star that went into another
/// month's jar than the one its header shows (#259), and for a page's
/// first Save away from Home, where no fold shows its star going in.
struct SaveToast: View {
    enum Message: Hashable {
        /// `photosFailed`: denied Photos access is the usual cause, so the
        /// toast names the remedy.
        case savedToFiles, savedToPhotos, failed, photosFailed, keptAsDraft
        /// "Saved to October's star jar": the month as `StarJar.monthName`
        /// names it.
        case savedToMonthJar(String)
        /// A page's first Save away from Home, where no fold shows it.
        case savedToJar

        var text: String {
            switch self {
            case .savedToFiles: return String(appCopy: "Saved to Files")
            case .savedToPhotos: return String(appCopy: "Saved to Photos")
            case .failed: return String(appCopy: "Couldn't save -- try again")
            case .photosFailed: return String(appCopy: "Couldn't save -- allow Photos access in Settings.")
            case .keptAsDraft: return String(appCopy: "Kept as draft")
            case .savedToMonthJar(let month): return String(appCopy: "Saved to \(month)'s star jar")
            case .savedToJar: return String(appCopy: "Saved to your star jar")
            }
        }

        var isFailure: Bool { self == .failed || self == .photosFailed }

        /// UI tests find each of Home's toasts by its own name.
        fileprivate var identifier: String {
            switch self {
            case .keptAsDraft: return "draft.toast"
            case .savedToMonthJar, .savedToJar: return "jar.toast"
            default: return "export.toast"
            }
        }
    }

    let message: Message

    var body: some View {
        // As drawn: the glyph near the leading end, the words centred.
        Text(message.text)
            .font(Sans.font(size: 14, weight: 700))
            .lineLimit(1)
            .padding(.horizontal, 44)
            .frame(minWidth: 222, minHeight: 38)
            .overlay(alignment: .leading) {
                Image(systemName: message.isFailure ? "exclamationmark" : "checkmark")
                    .font(.system(size: 14, weight: .bold))
                    .padding(.leading, 22)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.white)
            .background(
                Capsule()
                    .fill(message.isFailure ? Color(hex: 0x8C4A3A) : Color(hex: 0x211F1A))
                    .shadow(color: Color(hex: 0x1F1A14).opacity(0.16), radius: 11, y: 8)
            )
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier(message.identifier)
            .onAppear {
                AccessibilityNotification.Announcement(message.text).post()
                #if DEBUG
                UITestAnnouncement.said(message.text)
                #endif
            }
    }
}
