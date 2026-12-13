import SwiftUI
import HookHackCore
import HookHackStore

struct ReflectionScreen: View {
    @Environment(AppModel.self) private var model
    let plan: Plan
    let week: WeekRange

    var body: some View {
        StorePage(key: "reflection-sheet", scope: "\(plan.id).\(week.start)", load: { db in
            try await db.reflection(planID: plan.id, weekStart: week.start)
        }, isEmpty: { $0 == nil || model.data?.plan(plan.id) == nil }) { saved in
            ReflectionForm(plan: plan, week: week, saved: saved)
        } placeholder: {
            ReflectionForm(plan: plan, week: week, saved: nil)
        } emptyView: {
            if model.data?.plan(plan.id) == nil {
                PageColumn { EmptyMessage(title: "計画が見つかりません") }
            } else {
                ReflectionForm(plan: plan, week: week, saved: nil)
            }
        }
        .navigationTitle("週のふりかえり").navigationBarTitleDisplayMode(.inline)
        .toolbar { SheetClose(id: "reflection.close") }
    }
}

private struct ReflectionForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let plan: Plan
    let week: WeekRange
    @State private var original: Reflection?
    @State private var scores: [Int?]
    @State private var note: String
    @State private var saving = false
    @State private var error: String?
    private let questions = ["自動的にしている", "意識して思い出さなくてもしている", "考える前にしている", "気づいたら始めている"]

    init(plan: Plan, week: WeekRange, saved: Reflection?) {
        self.plan = plan
        self.week = week
        _original = State(initialValue: saved)
        _scores = State(initialValue: saved?.srbai?.scores.map { (1...7).contains($0) ? $0 : nil }
            ?? Array(repeating: nil, count: 4))
        _note = State(initialValue: saved?.changeNote ?? "")
    }

    private func scorePicker(_ index: Int) -> some View {
        Picker(questions[index], selection: $scores[index]) {
            Text("未回答").tag(nil as Int?)
            ForEach(1...7, id: \.self) { score in Text("\(score)").tag(Optional(score)) }
        }
        .labelsHidden()
        .skeletonInk()
        .accessibilityIdentifier("reflection.question.\(index + 1)")
    }

    var body: some View {
        let answers = scores.compactMap { $0 }
        let partial = !answers.isEmpty && answers.count != questions.count
        PageColumn(scrollID: "reflection.scroll") {
            Text("\(plan.content.title)　\(week.start.month)/\(week.start.day)〜\(week.end.month)/\(week.end.day)")
                .font(.headline).skeletonInk()
            PaperCard {
                Text("4問の回答（任意）").font(.headline).skeletonInk()
                Text("1は「当てはまらない」、7は「当てはまる」").font(.footnote).skeletonInk()
                ForEach(questions.indices, id: \.self) { index in
                    // メニューの題は画面に出ないので、質問文を横に置く。
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Space.small) {
                            Text(questions[index]).skeletonInk()
                            Spacer(minLength: Space.small)
                            scorePicker(index)
                        }
                        VStack(alignment: .leading, spacing: Space.tiny) {
                            Text(questions[index]).skeletonInk()
                            scorePicker(index)
                        }
                    }
                    .frame(minHeight: Space.hit)
                }
                if !answers.isEmpty {
                    Button("4問を未回答に戻す") { scores = Array(repeating: nil, count: 4) }
                        .frame(minHeight: Space.hit)
                }
            }
            HookField(title: "来週変えること", text: $note, id: "reflection.note")
            if partial { Text("平均を残すには4問すべてに回答してください。").font(.footnote) }
            Button("保存") { save(ReflectionAnswers(answers)) }
                .buttonStyle(HookButton(primary: true)).disabled(saving || partial)
                .accessibilityIdentifier("reflection.save")
        }
        .interactiveDismissDisabled(saving)
        .operationAlert($error)
    }

    private func save(_ answers: ReflectionAnswers?) {
        guard !saving else { return }
        saving = true
        let change = note.nonempty
        Task {
            defer { saving = false }
            do {
                let done = try await model.write("reflection.\(plan.id).\(week.start)") { db, date in
                    try await db.saveReview(planID: plan.id, week: week, previous: original, answers: answers,
                                            note: change, at: date)
                }
                if done { dismiss() }
            } catch { self.error = error.localizedDescription }
        }
    }
}

private nonisolated struct ChangedReflection: LocalizedError {
    var errorDescription: String? { "この週の回答が変わりました。開き直してください。" }
}

private extension HookStore {
    func saveReview(planID: String, week: WeekRange, previous: Reflection?, answers: ReflectionAnswers?,
                    note: String?, at date: Date) throws {
        guard try reflection(planID: planID, weekStart: week.start) == previous else {
            throw ChangedReflection()
        }
        try saveReflection(planID: planID, in: week, answers: answers, changeNote: note, at: date)
    }
}
