import SwiftUI
import HookHackCore

struct TodayScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var pendingStarts = Set<String>()
    @State private var expanded = false
    @State private var error: String?
    @State private var feedback = 0
    @State private var pickKind: PlanKind?
    let cards: Namespace.ID
    var focusedPlanID: String? = nil
    let detail: (String) -> Void
    let sheet: (AppSheet) -> Void
    let perform: (ActionDestination) -> Void

    var body: some View {
        let plans = model.data?.today ?? []
        let noPlans = model.data?.plans.isEmpty ?? true
        let candidates = model.data?.candidates ?? []
        let isEmpty = plans.isEmpty && candidates.isEmpty
        let captured = model.settings.capture
        ScreenState(key: "today", empty: isEmpty) {
            page(plans, candidates: candidates, empty: false, entries: false)
        } placeholder: {
            if model.settings.seed == .empty || captured == "today-empty" {
                page([], candidates: [], empty: true, entries: true)
            } else {
                page(Fixture.plans, candidates: [], empty: false, entries: false)
            }
        } emptyView: {
            page([], candidates: [], empty: true, entries: noPlans)
        }
        .onAppear { if captured == "today-dock-open" { expanded = true } }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { sheet(.scratchNotes(nil)) } label: { Label("脱線メモ", systemImage: "note.text") }
                    .accessibilityIdentifier("today.scratch")
                Button { sheet(.settings) } label: { Label("設定", systemImage: "gearshape") }
                    .accessibilityIdentifier("today.settings")
            }
        }
        .sensoryFeedback(.success, trigger: feedback)
        .operationAlert($error)
        .confirmationDialog("計画を選ぶ", isPresented: Binding(
            get: { pickKind != nil }, set: { if !$0 { pickKind = nil } }
        ), presenting: pickKind) { kind in
            ForEach(activePlans(kind), id: \.id) { plan in
                Button(plan.content.title) { openAction(plan) }.accessibilityIdentifier("dock.plan.\(plan.id)")
            }
        }
    }

    private func page(_ plans: [Plan], candidates: [Opportunity], empty: Bool, entries: Bool) -> some View {
        VStack(spacing: Space.small) {
            if let focusedPlanID {
                ScrollViewReader { proxy in
                    planList(plans, candidates: candidates, empty: empty, entries: entries)
                        .task(id: plans.contains { $0.id == focusedPlanID }) {
                            proxy.scrollTo(focusedPlanID, anchor: .top)
                        }
                }
            } else {
                planList(plans, candidates: candidates, empty: empty, entries: entries)
            }
            if !entries && (!empty || model.data?.plans.contains { $0.status == .active } == true) {
                TodayDock(expanded: $expanded,
                          hasRitual: !activePlans(.ritual).isEmpty || model.settings.hold,
                          hasReplace: !activePlans(.replace).isEmpty || model.settings.hold,
                          record: {
                              if let id = (plans.first ?? model.data?.plans.first { $0.status == .active })?.id {
                                  sheet(.record(id, nil, true))
                              }
                          }, choose: openKind)
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.small)
            }
        }
    }

    private var dateLine: some View {
        let calendar = model.settings.calendar
        let style = Date.VerbatimFormatStyle(
            format: "\(month: .defaultDigits)月\(day: .defaultDigits)日 \(weekday: .wide)",
            locale: Locale(identifier: "ja_JP"), timeZone: calendar.timeZone, calendar: calendar
        )
        return Text(verbatim: model.now.formatted(style))
            .font(.subheadline).foregroundStyle(Ink.sub(contrast)).lineLimit(1).skeletonInk()
            .accessibilityIdentifier("today.date")
    }

    private func planList(_ plans: [Plan], candidates: [Opportunity], empty: Bool, entries: Bool) -> some View {
        let firstUnrecorded = plans.first { model.data?.latest(for: $0) == nil }
        return PageColumn(scrollID: "today.scroll") {
            dateLine
            if empty {
                EmptyMessage(title: entries ? "最初の計画をつくる" : "今日の計画はありません")
                    .accessibilityIdentifier("today.empty")
                if entries { KindEntries(prefix: "today.create") { sheet(.editor($0, nil)) } }
            } else {
                if !candidates.isEmpty {
                    Text("未確認の機会").font(.headline).skeletonInk()
                    ForEach(candidates, id: \.id) { item in
                        if let plan = model.data?.plan(item.planID) {
                            PaperCard {
                                Text(item.occurredAt, format: .dateTime.month().day().hour().minute())
                                    .font(.subheadline).skeletonInk()
                                Button {
                                    sheet(.record(plan.id, item, false))
                                } label: {
                                    Label("\(plan.content.title)の結果を記録", systemImage: "square.and.pencil")
                                }
                                .buttonStyle(HookButton())
                                .accessibilityIdentifier("today.candidate.\(item.id)")
                            }
                        }
                    }
                }
                ForEach(Array(plans.enumerated()), id: \.element.id) { index, plan in
                    row(plan, primary: plan.id == firstUnrecorded?.id)
                        .enterRow("today.\(plan.id)", index: index)
                        .id(plan.id)
                }
            }
        }
    }

    private func row(_ plan: Plan, primary: Bool) -> some View {
        let last = model.data?.latest(for: plan)
        let started = last?.outcome == .started
        return PaperCard {
            Button { detail(plan.id) } label: { PlanHeading(plan: plan) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.detail.\(plan.id)")
            HStack(spacing: Space.small) {
                Image(systemName: started ? "checkmark" : (last == nil ? "circle" : "minus"))
                Text(last?.outcome.label ?? "未記録")
                if let last, let amount = last.amount { Text("\(amount.formatted())\(last.unit ?? "")") }
            }
            .font(.subheadline)
            .foregroundStyle(started ? Ink.accent : (last == nil ? Ink.ink : Ink.caution))
            .skeletonInk()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("today.result.\(plan.id)")
            Button {
                if started, let last { sheet(.record(plan.id, last, false)) }
                else { start(plan) }
            } label: {
                HStack {
                    StartMark(started: started)
                    Text(started ? "量を足す・記録を直す" : "始めた")
                }
            }
            .buttonStyle(HookButton(primary: primary))
            .accessibilityIdentifier(started ? "today.edit.\(plan.id)" : "today.start.\(plan.id)")
            if let last, !started {
                Button("記録を直す") { sheet(.record(plan.id, last, false)) }
                    .buttonStyle(HookButton()).accessibilityIdentifier("today.edit.\(plan.id)")
            }
        }
        .matchedTransitionSource(id: plan.id, in: cards)
    }

    private func activePlans(_ kind: PlanKind) -> [Plan] {
        model.data?.plans.filter { $0.kind == kind && $0.status == .active } ?? []
    }

    private func openKind(_ kind: PlanKind) {
        let choices = activePlans(kind)
        if choices.count == 1, let first = choices.first { openAction(first) }
        else if !choices.isEmpty { pickKind = kind }
    }

    private func openAction(_ plan: Plan) {
        perform(plan.kind == .ritual ? .ritual(plan.id, nil) : .pause(plan.id))
    }

    private func start(_ plan: Plan) {
        guard pendingStarts.insert(plan.id).inserted else { return }
        let candidate = model.data?.candidates.first { $0.planID == plan.id && $0.localDay == model.data?.day }
        Task {
            defer { pendingStarts.remove(plan.id) }
            do {
                let done = try await model.write("start.\(plan.id)") { db, now in
                    if var item = candidate {
                        item.outcome = .started
                        item.startedAt = now
                        try await db.saveOpportunity(item, replacing: candidate, at: now, operationID: UUID().uuidString)
                    } else {
                        try await db.recordStarted(planID: plan.id, at: now, operationID: UUID().uuidString)
                    }
                }
                if done { feedback += 1 }
            } catch { self.error = error.localizedDescription }
        }
    }
}
