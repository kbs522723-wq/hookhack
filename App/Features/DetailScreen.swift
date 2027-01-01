import SwiftUI
import HookHackCore

struct DetailScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var metrics: WeeklyMetrics?
    @State private var actualTimes: [String: StepActualTime] = [:]
    @State private var adopting = false
    @State private var failure: String?
    @State private var error: String?
    @State private var deleting = false
    @State private var rehearsing = false
    @State private var reload = 0
    let id: String
    let sheet: (AppSheet) -> Void
    let open: (PlanDestination) -> Void
    let perform: (ActionDestination) -> Void

    var body: some View {
        let plan = model.data?.plan(id)
        let currentMetrics = metrics ?? model.previousMetrics[id]
        ScreenState(key: "plan-detail", ready: currentMetrics != nil || plan == nil, failure: failure,
                    retry: { reload += 1 }, empty: plan == nil) {
            if let plan { page(plan, metrics: currentMetrics) }
        } placeholder: { page(plan ?? Fixture.reading, metrics: nil) } emptyView: {
            PageColumn { EmptyMessage(title: "計画が見つかりません", symbol: "list.bullet") }
        }
        .navigationTitle("計画の詳細")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: [model.generation, reload]) {
            guard let plan, let day = model.data?.day, let db = model.store else { return }
            do {
                let value = try await db.weekMetrics(for: plan, day: day)
                let times = try await db.stepActualTimes(for: plan)
                try Task.checkCancellation()
                model.previousMetrics[id] = value
                metrics = value
                actualTimes = times
                failure = nil
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
        // 題は既定では出ない。記録も消えることを伝えるため、出すように指定する。
        .confirmationDialog("計画とこの計画の記録を削除しますか？", isPresented: $deleting, titleVisibility: .visible) {
            Button("削除する", role: .destructive) { remove() }.accessibilityIdentifier("detail.confirmDelete")
            Button("キャンセル", role: .cancel) {}
        }
        .operationAlert($error)
    }

    private func page(_ plan: Plan, metrics: WeeklyMetrics?) -> some View {
        PageColumn(scrollID: "detail.scroll") {
            PaperCard {
                Text(plan.content.title).font(.title2.weight(.semibold)).skeletonInk()
                Text(plan.content.sentence).skeletonInk().accessibilityIdentifier("detail.sentence")
                if let notice = model.planAlarmNotices[plan.id] {
                    PlanAlarmMessage(issue: notice.issue, usesNotification: notice.usesNotification)
                }
                if plan.status == .paused { Label("休止中", systemImage: "pause").skeletonInk() }
                if plan.kind != .ritual && plan.status == .active {
                    Button("1拍おく") { perform(.pause(id)) }.buttonStyle(HookButton())
                        .accessibilityIdentifier("detail.pause")
                }
                Button("試す") { rehearsing = true }.buttonStyle(HookButton())
                    .accessibilityIdentifier("detail.rehearse")
            }
            PaperCard {
                Text("今週").font(.headline).skeletonInk()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.section) { counts(metrics) }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: Space.gap) { counts(metrics) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(plan.content.title)、機会\(metrics?.opportunities ?? 0)回、始めた\(metrics?.started ?? 0)回")
                .accessibilityIdentifier("detail.week")
            }
            PaperCard {
                Text("環境の準備").font(.headline).skeletonInk()
                Text(plan.content.environment.isEmpty ? "未設定" : plan.content.environment.joined(separator: "\n"))
                    .foregroundStyle(Ink.sub(contrast)).skeletonInk()
                Text("崩れた日の機会").font(.headline).skeletonInk()
                Text(plan.content.fallbackCue ?? "未設定").foregroundStyle(Ink.sub(contrast)).skeletonInk()
            }
            if plan.kind == .ritual {
                PaperCard {
                    Text("手順").font(.headline)
                    ForEach(plan.content.steps.indices, id: \.self) { index in
                        stepRow(in: plan, at: index)
                    }
                }
            }
            PaperCard {
                Button { open(.hooks(id)) } label: {
                    Label("フックの接続", systemImage: "link")
                        .frame(maxWidth: .infinity, minHeight: Space.hit, alignment: .leading).contentShape(Rectangle())
                }
                    .accessibilityIdentifier("detail.hooks")
                Divider()
                Button { open(.history(id)) } label: {
                    Label("履歴", systemImage: "clock")
                        .frame(maxWidth: .infinity, minHeight: Space.hit, alignment: .leading).contentShape(Rectangle())
                }
                    .accessibilityIdentifier("detail.history")
            }
            .buttonStyle(.plain).foregroundStyle(Ink.accent)
            Button("編集") { sheet(.editor(plan.kind, plan)) }.buttonStyle(HookButton())
                .accessibilityIdentifier("detail.edit")
            Button(plan.status == .active ? "休止" : "再開") { toggle(plan) }.buttonStyle(HookButton())
                .accessibilityIdentifier("detail.status")
            Button("削除") { deleting = true }.buttonStyle(HookButton())
                .accessibilityIdentifier("detail.delete")
        }
        .sheet(isPresented: $rehearsing) {
            NavigationStack {
                RehearsalView(content: plan.content) { rehearsing = false }
            }
        }
    }

    private func stepRow(in plan: Plan, at index: Int) -> some View {
        let step = plan.content.steps[index]
        let planned = step.seconds.map { max(0, $0) }
        let actual = actualTimes[step.id]
        return VStack(alignment: .leading, spacing: Space.tiny) {
            Text(step.essential ? "\(step.title)（短縮版にも残す）" : step.title).skeletonInk()
            if let label = timeLabel(planned: planned, actual: actual) {
                Text(verbatim: label)
                    .font(.subheadline).foregroundStyle(Ink.sub(contrast)).skeletonInk()
                    .accessibilityIdentifier("detail.stepTime.\(step.id)")
            }
            if let planned, let actual, abs(planned - actual.seconds) >= 10 {
                Button("予定を\(StepTimeLabel.string(actual.seconds))にする") {
                    adopt(actual.seconds, at: index, in: plan)
                }
                .buttonStyle(HookButton()).disabled(adopting)
                .accessibilityIdentifier("detail.adoptActual.\(step.id)")
            }
        }
    }

    private func timeLabel(planned: Int?, actual: StepActualTime?) -> String? {
        let plan = planned.map { "予定 \(StepTimeLabel.string($0))" }
        guard let actual else { return plan }
        let result = "実際 \(StepTimeLabel.string(actual.seconds))"
        guard let plan else { return result }
        return "\(plan)・\(result)（直近\(actual.sampleCount)回の中央値）"
    }

    private func adopt(_ seconds: Int, at index: Int, in plan: Plan) {
        guard !adopting else { return }
        adopting = true
        var content = plan.content
        content.steps[index].seconds = seconds
        Task {
            defer { adopting = false }
            do {
                _ = try await model.write("editor.\(plan.id)") { db, date in
                    try await db.editPlan(id: plan.id, content: content, expectedRevision: plan.revision, at: date)
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder private func counts(_ metrics: WeeklyMetrics?) -> some View {
        metric("機会", metrics?.opportunities ?? 0)
        metric("始めた", metrics?.started ?? 0)
        metric("見送り", metrics?.skipped ?? 0)
    }

    private func metric(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.tiny) {
            Text(label).font(.subheadline).foregroundStyle(Ink.sub(contrast)).skeletonInk()
            MetricText(value: value).font(.title2.weight(.semibold))
        }
    }

    private func toggle(_ plan: Plan) {
        Task {
            do {
                _ = try await model.write("status.\(id)") { db, date in
                    try await db.setPlanStatus(id: id, status: plan.status == .active ? .paused : .active, at: date)
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func remove() {
        Task {
            do {
                let done = try await model.write("delete.\(id)") { db, date in try await db.deletePlan(id: id, at: date) }
                if done { dismiss() }
            } catch { self.error = error.localizedDescription }
        }
    }
}
