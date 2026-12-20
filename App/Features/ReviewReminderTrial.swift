import SwiftUI
import HookHackCore
import HookHackStore

struct ReviewReminderTrial: View {
    @Environment(AppModel.self) private var model
    @State private var saving = false
    @State private var error: String?
    let review: PlanReview

    private var plan: Plan { review.plan }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            if let trial = plan.content.reminderTrial {
                if let result = review.trialResult {
                    finished(trial, result)
                } else {
                    VStack(alignment: .leading, spacing: Space.tiny) {
                        Text("通知なしの7日間（\(period(trial))）").font(.headline)
                        Text("通知はオフ。終わっても自動では戻さない").font(.subheadline)
                    }
                    .skeletonInk().accessibilityElement(children: .combine)
                    .accessibilityIdentifier("review.reminderTrial.running.\(plan.id)")
                }
            } else {
                Button("7日間、通知なしで試す") { save(.start) }
                    .accessibilityIdentifier("review.reminderTrial.start.\(plan.id)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .buttonStyle(HookButton())
        .disabled(saving)
        .operationAlert($error)
    }

    private func period(_ trial: ReminderTrial) -> String {
        let first = trial.firstDay
        let last = trial.lastDay
        let endMonth = first.month == last.month ? "" : "\(last.month)月"
        return "\(first.month)月\(first.day)日〜\(endMonth)\(last.day)日"
    }

    @ViewBuilder private func finished(_ trial: ReminderTrial, _ result: ReminderTrialResult) -> some View {
        let mode = trial.previousReminder == .every ? "毎回" : "間引く"
        VStack(alignment: .leading, spacing: Space.tiny) {
            Text("通知なしの7日間が終わった").font(.headline)
            Text("開始前の7日（\(mode)）　機会 \(result.before.opportunities)回・始めた \(result.before.started)回")
            Text("通知なしの7日　機会 \(result.during.opportunities)回・始めた \(result.during.started)回")
        }
        .font(.subheadline).monospacedDigit().skeletonInk()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("review.reminderTrial.result.\(plan.id)")

        AdaptiveActions {
            Button("通知なしを続ける") { save(.keep) }
                .accessibilityIdentifier("review.reminderTrial.keep.\(plan.id)")
            Button("\(mode)に戻す") { save(.restore) }
                .accessibilityIdentifier("review.reminderTrial.restore.\(plan.id)")
        }
    }

    private func save(_ action: ReminderTrial.Action) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                _ = try await model.write("review.reminderTrial.\(plan.id)") { db, date in
                    guard let day = LocalDay(date, calendar: model.settings.calendar),
                          let content = plan.content.applyingReminderTrial(action, on: day) else {
                        throw CocoaError(.coderInvalidValue)
                    }
                    try await db.editPlan(id: plan.id, content: content, expectedRevision: plan.revision, at: date)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
