import MiraNoteKit
import SwiftUI

/// Settings' SHARING section (ios #322): Blocked people, where sharing
/// exists (`SharedCollections.engine`) and the writer is signed in.
struct SettingsSharingSection: View {
    var account: Account

    var body: some View {
        if SharedCollections.engine != nil, account.isSignedIn {
            SettingsEyebrow(text: "SHARING", size: 12, tracking: 1.5)
                .padding(.top, 21)
            NavigationLink(value: HomeFlow.AccountRoute.blocked) {
                HStack(spacing: 8) {
                    Text("Blocked people")
                        .font(Sans.font(size: 16, weight: 650))
                        .foregroundStyle(Palette.ink)
                    Spacer(minLength: 8)
                    Image("row.chevron")
                        .renderingMode(.template)
                        .foregroundStyle(SettingsStyle.value)
                        .frame(width: 16, height: 16)
                }
                .frame(minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.blocked")
            .padding(.horizontal, 19)
            .settingsCard()
        }
    }
}

/// Settings' ABOUT section (design.md 11, Q15, ios #322): the safety
/// address, only where sharing exists, so a build without it is unchanged.
struct SettingsAboutSection: View {
    var body: some View {
        if SharedCollections.engine != nil {
            SettingsEyebrow(text: "ABOUT", size: 12, tracking: 1.5)
                .padding(.top, 21)
            SafetyContactCard()
                .padding(.horizontal, 19)
                .settingsCard()
        }
    }
}

/// Settings > About where sharing exists (design.md 11, Q15): the safety
/// address, which opens Mail.
struct SafetyContactCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Safety contact")
                .font(Sans.font(size: 16, weight: 650))
                .foregroundStyle(Palette.ink)
                .frame(minHeight: 32, alignment: .bottom)
            Link(destination: MiraNoteConfig.Legal.safetyContact) {
                Text(verbatim: MiraNoteConfig.Legal.safetyEmail)
                    .underline()
            }
            .font(Sans.font(size: 16, weight: 650))
            .foregroundStyle(Palette.ink)
            .frame(minHeight: 44)
            .accessibilityIdentifier("settings.safety")
            Text("Write to us about shared pages or people that break the community rules.")
                .font(Sans.font(size: 13, weight: 600))
                .lineSpacing(AIDataLines.spacing(for: 13))
                .foregroundStyle(SettingsStyle.value)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
        .padding(.bottom, 14)
    }
}
