import MiraNoteKit
import SwiftUI

/// The five numbers of the repeat plan (cooldown, step, sibling gap,
/// rotation, wait after a failed try). Each change is saved at once; the
/// plan runs again when the page is left, through the debug page's replan.
struct TriggerRepeatTuningScreen: View {
    let model: TriggerDebugModel
    @State private var tuning: RepeatTuning
    /// The numbers when the page opened: leaving with the same ones plans nothing.
    private let opened: RepeatTuning

    init(model: TriggerDebugModel) {
        self.model = model
        let stored = model.currentTuning
        _tuning = State(initialValue: stored)
        opened = stored
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    stepper(Text("A pushed theme rests \(tuning.cooldownDays) days"),
                            value: $tuning.cooldownDays, id: "cooldownDays")
                    stepper(Text("Each earlier push adds \(tuning.stepDays) days"),
                            value: $tuning.stepDays, id: "stepDays")
                    stepper(Text("Sibling themes rest \(tuning.siblingDays) days"),
                            value: $tuning.siblingDays, id: "siblingDays")
                    stepper(Text("One repeat theme after every \(tuning.rotationN) life pushes"),
                            value: $tuning.rotationN, id: "rotationN")
                    stepper(Text("A failed try waits \(tuning.tryCooldownDays) days"),
                            value: $tuning.tryCooldownDays, id: "tryCooldownDays")
                }
                .debugCard()
                Button("Reset") { tuning = .standard }
                    .buttonStyle(SoftPill())
                    .disabled(tuning == .standard)
                    .accessibilityIdentifier("tuning.reset")
                Text("The plan runs again when you leave this page.")
                    .font(.miraCaption).foregroundStyle(Palette.textSecondary)
            }
            .padding(Metrics.chromeInset)
        }
        .background(Palette.paper)
        .navigationTitle("Repeat plan numbers")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("tuning.screen")
        .onChange(of: tuning) { _, value in model.save(tuning: value) }
        .onDisappear {
            guard tuning != opened else { return }
            Task { await model.replan() }
        }
    }

    private func stepper(_ label: Text, value: Binding<Int>, id: String) -> some View {
        Stepper(value: value, in: 1...999) {
            label.font(.miraCaption).foregroundStyle(Palette.ink)
        }
        .accessibilityIdentifier("tuning.\(id)")
    }
}
