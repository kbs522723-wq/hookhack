import SwiftUI
import HookHackCore
import UserNotifications

enum EditorStep: String { case cue, action, summary }

struct EditorScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.hookReduceMotion) private var reduced
    @State private var draft: PlanContent
    @State private var step: EditorStep = .cue
    @State private var expanded = false
    @State private var saving = false
    @State private var rehearsal: PlanContent?
    @State private var error: String?
    @FocusState private var focused: Bool
    let plan: Plan?
    let reviewField: ReviewEditField?

    init(kind: PlanKind, plan: Plan?, reviewField: ReviewEditField? = nil, defaultReminder: ReminderMode = .off) {
        self.plan = plan
        self.reviewField = reviewField
        _draft = State(initialValue: plan?.content ?? PlanContent(title: "", kind: kind, cue: Cue(),
                                                                  firstAction: "", reminder: defaultReminder))
    }

    var body: some View {
        if let rehearsal {
            RehearsalView(content: rehearsal) { dismiss() }
        } else {
            editor
        }
    }

    private var editor: some View {
        let missing = plan.map { model.data?.plan($0.id) == nil } ?? false
        return ScreenState(key: reviewField == nil ? "editor-\(step.rawValue)" : "editor-finding", empty: missing) {
            fields($draft)
        } placeholder: { fields(.constant(plan?.content ?? Fixture.reading.content)) } emptyView: {
            PageColumn { EmptyMessage(title: "計画が見つかりません", symbol: "list.bullet") }
        }
        .id(step)
        .navigationTitle(plan == nil ? "計画をつくる" : "計画を編集")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("閉じる") { dismiss() }.accessibilityIdentifier("editor.close")
            }
            if step != .cue {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("前へ") { move(step == .summary ? .action : .cue) }
                        .accessibilityIdentifier("editor.back")
                }
            }
        }
        .onAppear {
            if model.settings.capture == "editor-summary" { step = .summary }
        }
        .operationAlert($error)
        .interactiveDismissDisabled(saving)
    }

    private func fields(_ value: Binding<PlanContent>) -> some View {
        PageColumn {
            if let reviewField {
                EditorOptions(draft: value).reviewFields(reviewField)
                Button("保存") { save() }.buttonStyle(HookButton(primary: true))
                    .disabled(saving || value.wrappedValue.cue.text.nonempty == nil).accessibilityIdentifier("editor.save")
            } else {
                wizard(value)
            }
        }
    }

    @ViewBuilder private func wizard(_ value: Binding<PlanContent>) -> some View {
        switch step {
        case .cue:
            HookField(title: "きっかけ", text: value.cue.text, prompt: "夕食の食器を下げたら", id: "editor.cue")
                .focused($focused).submitLabel(.next)
                .onSubmit { if value.wrappedValue.cue.text.nonempty != nil { move(.action) } }
            next(disabled: value.wrappedValue.cue.text.nonempty == nil, to: .action)
        case .action:
            HookField(title: "最初の一動作", text: value.firstAction, prompt: "しおりのページを開く", id: "editor.action")
                .focused($focused).submitLabel(.next)
                .onSubmit { if value.wrappedValue.firstAction.nonempty != nil { move(.summary) } }
            next(disabled: value.wrappedValue.firstAction.nonempty == nil, to: .summary)
        case .summary:
            PaperCard {
                Text("計画の確認").font(.headline).skeletonInk()
                Text(value.wrappedValue.sentence).font(.title3).skeletonInk()
                    .accessibilityIdentifier("editor.summary")
            }
            DisclosureGroup("必要なら足す", isExpanded: $expanded) {
                EditorOptions(draft: value).padding(.top, Space.pad)
            }
            .padding(Space.pad)
            .background(Ink.paper, in: .rect(cornerRadius: Radius.card))
            .accessibilityIdentifier("editor.options")
            Button("保存") { save() }.buttonStyle(HookButton(primary: true))
                .disabled(saving).accessibilityIdentifier("editor.save")
            if plan == nil {
                Button("保存して試す") { save(rehearse: true) }.buttonStyle(HookButton())
                    .disabled(saving).accessibilityIdentifier("editor.saveAndRehearse")
            }
        }
    }

    private func next(disabled: Bool, to step: EditorStep) -> some View {
        Button(step == .summary ? "確認へ" : "次へ") { move(step) }
            .buttonStyle(HookButton(primary: true)).disabled(disabled).accessibilityIdentifier("editor.next")
    }

    private func move(_ next: EditorStep) {
        focused = false
        if next == .summary, draft.kind == .ritual, draft.steps.isEmpty {
            draft.steps = [RitualStep(id: UUID().uuidString, title: draft.firstAction.trimmed, essential: true)]
        }
        withAnimation(reduced ? Motion.fade : Motion.quiet) { step = next }
    }

    private func save(rehearse: Bool = false) {
        guard !saving else { return }
        var content = draft
        content.cue.text = content.cue.text.trimmed
        content.firstAction = content.firstAction.trimmed
        guard !content.cue.text.isEmpty, !content.firstAction.isEmpty else { return }
        content.title = content.title.nonempty ?? content.firstAction
        content.environment = content.environment.compactMap { $0.nonempty }
        if content.cue.kind == .time {
            let parts = (content.cue.time ?? "").split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
                  (0..<24).contains(hour), (0..<60).contains(minute) else {
                error = "時刻は「22:00」の形で入力してください。"
                expanded = true
                return
            }
            content.cue.time = String(format: "%02d:%02d", hour, minute)
        } else {
            content.cue.time = nil
        }
        if !content.cue.kind.hasSchedule { content.cue.weekdays = []; content.reminder = .off }
        // 通知を選び直したときと、通知の出ないきっかけに変えたときは、試しを終える。
        if let plan, content.reminder != plan.content.reminder || !content.cue.kind.hasSchedule {
            content.reminderTrial = nil
        }
        if content.kind == .ritual {
            guard content.steps.allSatisfy({ $0.title.nonempty != nil }) else {
                error = "手順の名前を入力してください。"
                expanded = true
                return
            }
            if content.steps.isEmpty {
                content.steps = [RitualStep(id: UUID().uuidString, title: content.firstAction, essential: true)]
            }
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                if content.reminder != .off, content.reminder != (plan?.content.reminder ?? .off) {
                    let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                    guard granted else {
                        error = "通知を使うには設定で許可してください。通知をオフにして保存することもできます。"
                        return
                    }
                }
                let done = try await model.write("editor.\(plan?.id ?? "new")") { db, date in
                    if let plan {
                        try await db.editPlan(id: plan.id, content: content, expectedRevision: plan.revision, at: date)
                    } else {
                        try await db.createPlan(content, at: date)
                    }
                }
                guard done else { return }
                if rehearse {
                    rehearsal = content
                } else {
                    dismiss()
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
