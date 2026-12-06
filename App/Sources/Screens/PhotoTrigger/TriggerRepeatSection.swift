import MiraNoteKit
import SwiftUI

/// "Repeat themes": where the rotation stands, the next repeat turn among
/// the seven nights, what the last run's turns came to, and the link to the
/// numbers that steer them.
struct TriggerRepeatSection: View {
    let model: TriggerDebugModel

    var body: some View {
        if let plan = model.snapshot?.repeatPlan {
            TriggerDebugSection(id: "repeat", title: "Repeat themes") {
                Text("Life pushes since the last repeat theme: \(plan.lifeSinceRepeat) of \(plan.tuning.rotationN)")
                    .font(.miraCaption).foregroundStyle(Palette.textSecondary)
                    .accessibilityIdentifier("debug.repeat.rotation")
                next(plan)
                ForEach(Array(lastNights.enumerated()), id: \.offset) { _, night in
                    TriggerRepeatNightRow(night: night)
                }
                NavigationLink {
                    TriggerRepeatTuningScreen(model: model)
                } label: {
                    TriggerDebugLinkRow(title: "Repeat plan numbers", detail: nil)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("debug.repeat.tuning")
            }
        }
    }

    @ViewBuilder private func next(_ plan: RepeatPlanSnapshot) -> some View {
        Group {
            if let night = model.night(of: plan.nextTurnDay) {
                Text("Next repeat turn: night \(night)")
            } else {
                Text("No repeat turn in the next seven nights")
            }
        }
        .font(.miraCaption).foregroundStyle(Palette.ink)
        .accessibilityIdentifier("debug.repeat.next")
    }

    /// The newest run's repeat turns and repeat-held nights.
    private var lastNights: [ScheduleRun.RepeatNight] {
        model.snapshot?.runs.first?.repeatNights ?? []
    }
}

/// One night of the last run's repeat pass: what it came to, and the
/// round-2 tries that failed (one line each).
struct TriggerRepeatNightRow: View {
    let night: ScheduleRun.RepeatNight

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            outcome
                .font(.miraCaption).foregroundStyle(night.outcome == .unavailable ? Color.debugError : Palette.ink)
            ForEach(Array(night.tries.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line).font(.miraCaption).foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("debug.repeat.night.\(night.slotDay)")
    }

    private var outcome: Text {
        let day = TriggerWords.shortDate(night.slotDay)
        let name = night.themeName ?? "-"
        switch night.outcome {
        case .kept: return Text("\(day): kept \(name)")
        case .scheduled: return Text("\(day): scheduled \(name), \(night.calls) calls")
        case .owed: return Text("\(day): no theme passed, \(night.calls) calls")
        // Unreachable, an error, unreadable photos...: the tries below say which.
        case .unavailable:
            return Text("\(day): no theme could be tried now; repeat turns wait 3 hours, \(night.calls) calls")
        case .notScheduled: return Text("\(day): \(name) passed but was not scheduled, \(night.calls) calls")
        }
    }
}
