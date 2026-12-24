import SwiftUI
import HookHackCore

struct TodayScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var pendingStarts = Set<String>()
    @State private var pendingCandidates = Set<String>()
    @State private var expanded = false
    @State private var error: String?
    @State private var feedback = 0
    @State private var pickKind: PlanKind?
    let cards: Namespace.ID
    var focusedPlanID: String? = nil
    let showPlans: () -> Void
    let detail: (String) -> Void
    let sheet: (AppSheet) -> Void
    let perform: (ActionDestination) -> Void

    var body: some View {
        let plans = model.data?.today ?? []
        let noPlans = model.data?.plans.isEmpty ?? true
        let candidates = model.data?.candidates ?? []
        let captured = model.settings.capture
        ScreenState(key: "today", empty: noPlans) {
            page(plans, candidates: candidates)
        } placeholder: {
            if model.settings.seed == .empty || captured == "today-empty" {
                page([], candidates: [], entries: true)
            } else {
                page(Fixture.plans, candidates: [])
            }
        } emptyView: {
            page([], candidates: [], entries: true)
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

    private func page(_ plans: [Plan], candidates: [Opportunity], entries: Bool = false) -> some View {
        VStack(spacing: Space.small) {
            if let focusedPlanID {
                ScrollViewReader { proxy in
                    planList(plans, candidates: candidates, entries: entries)
                        .task(id: plans.contains { $0.id == focusedPlanID }) {
                            proxy.scrollTo(focusedPlanID, anchor: .top)
                        }
                }
            } else {
                planList(plans, candidates: candidates, entries: entries)
            }
            if !entries && (!plans.isEmpty || !candidates.isEmpty || model.data?.plans.contains { $0.status == .active } == true) {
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
        Text(verbatim: DayLabel.string(for: model.now, calendar: model.settings.calendar))
            .font(.subheadline).foregroundStyle(Ink.sub(contrast)).skeletonInk()
            .accessibilityIdentifier("today.date")
    }

    private func planList(_ plans: [Plan], candidates: [Opportunity], entries: Bool) -> some View {
        let firstUnrecorded = plans.first { model.data?.latest(for: $0) == nil }
        return PageColumn(scrollID: "today.scroll") {
            dateLine
            if let day = model.data?.day, model.autoExport.state?.needsAttention(on: day) == true { exportNotice }
            if entries {
                EmptyMessage(title: "最初の計画をつくる")
                    .accessibilityIdentifier("today.empty")
                KindEntries(prefix: "today.create") { sheet(.editor($0, nil)) }
            } else {
                if plans.isEmpty {
                    PaperCard {
                        Text("今日の予定はない").font(.title3.weight(.semibold)).skeletonInk()
                            .accessibilityIdentifier("today.empty")
                        Button("計画を見る", action: showPlans)
                            .buttonStyle(HookButton()).accessibilityIdentifier("today.showPlans")
                    }
                }
                if let data = model.data {
                    let suggestions = PlanChain.suggestions(on: data.day, plans: data.plans, opportunities: data.records,
                                                            runs: data.ongoingRuns, hiddenPlanIDs: model.hiddenNextPlanIDs,
                                                            pendingPlanIDs: Set(data.candidates.map(\.planID)))
                    ForEach(suggestions, id: \.target.id) { suggestion in
                        nextPlanRow(suggestion, day: data.day)
                    }
                }
                if !candidates.isEmpty {
                    Text("未確認の機会").font(.headline).skeletonInk()
                    ForEach(candidates, id: \.id) { item in
                        if let plan = model.data?.plan(item.planID) {
                            candidate(item, plan: plan)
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

    private var exportNotice: some View {
        PaperCard {
            Text("自動の書き出しが\(AutoExport.noticeDays)日以上できていない").font(.headline).skeletonInk()
                .accessibilityIdentifier("today.autoExport")
            Button("設定を開く") { sheet(.settings) }
                .buttonStyle(HookButton()).accessibilityIdentifier("today.autoExport.settings")
        }
    }

    private func nextPlanRow(_ suggestion: PlanChain.Suggestion, day: LocalDay) -> some View {
        let target = suggestion.target
        let title = switch target.kind {
        case .build: "記録する"
        case .ritual: "儀式を始める"
        case .replace: "1拍おく"
        }
        return PaperCard {
            Text(verbatim: "\(suggestion.source.content.title)のあとに、\(target.content.title)")
                .font(.headline).skeletonInk()
                .accessibilityIdentifier("today.next.\(target.id)")
            AdaptiveActions {
                Button(title) { openAction(target) }
                    .accessibilityIdentifier("today.next.open.\(target.id)")
                Button("今日は出さない") { model.hideNextPlan(target.id, on: day) }
                    .accessibilityIdentifier("today.next.hide.\(target.id)")
            }
            .buttonStyle(HookButton())
        }
    }

    private func candidate(_ item: Opportunity, plan: Plan) -> some View {
        PaperCard {
            Text(plan.content.title).font(.headline).skeletonInk()
            Text(item.occurredAt, format: .dateTime.month().day().hour().minute())
                .font(.subheadline).skeletonInk()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.small) { candidateActions(item, plan: plan) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(spacing: Space.small) { candidateActions(item, plan: plan) }
            }
            .buttonStyle(HookButton())
            .disabled(pendingCandidates.contains(item.id))
            Button {
                sheet(.record(plan.id, item, false))
            } label: {
                Label("量やメモを足して記録", systemImage: "square.and.pencil")
            }
            .buttonStyle(HookButton())
            .accessibilityIdentifier("today.candidate.\(item.id)")
        }
    }

    @ViewBuilder private func candidateActions(_ item: Opportunity, plan: Plan) -> some View {
        Button("始めた") { confirm(item, plan: plan, result: .started) }
            .accessibilityIdentifier("today.candidate.started.\(item.id)")
        Button("見送り") { confirm(item, plan: plan, result: .skipped) }
            .accessibilityIdentifier("today.candidate.skipped.\(item.id)")
        Button("機会なし") { confirm(item, plan: plan, result: .none) }
            .accessibilityIdentifier("today.candidate.none.\(item.id)")
    }

    private func confirm(_ item: Opportunity, plan: Plan, result: Outcome) {
        guard pendingCandidates.insert(item.id).inserted else { return }
        let version = model.data?.recordVersions[item.id] ?? plan.content
        Task {
            defer { pendingCandidates.remove(item.id) }
            do {
                let write = try RecordWrite(candidate: item, result: result)
                let done = try await write.save(in: model, plan: plan, version: version,
                                                revision: item.revision, original: item)
                if done { feedback += 1 }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func row(_ plan: Plan, primary: Bool) -> some View {
        let last = model.data?.latest(for: plan)
        let started = last?.outcome == .started
        let mini = last == nil ? plan.content.miniAction?.nonempty : nil
        let fallback = last == nil ? plan.content.fallbackCue?.nonempty : nil
        return PaperCard {
            Button { detail(plan.id) } label: { PlanHeading(plan: plan) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.detail.\(plan.id)")
            if let mini {
                hint("短縮版：\(mini)", id: "today.miniText.\(plan.id)")
            }
            if let fallback {
                hint("崩れた日の機会：\(fallback)", id: "today.fallbackText.\(plan.id)")
            }
            if last == nil, let previous = model.data?.previous[plan.id], previous.outcome == .skipped {
                let day = previous.localDay
                hint("前回は見送り（\(day.month)月\(day.day)日）。今日が戻る機会", id: "today.return.\(plan.id)")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.small) { result(last) }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: Space.tiny) { result(last) }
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
            if mini != nil {
                Button("短縮版で始めた") { start(plan, usedMini: true) }
                    .buttonStyle(HookButton())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("today.mini.\(plan.id)")
            }
            if fallback != nil {
                Button("崩れた日の機会で始めた") { start(plan, usedFallback: true) }
                    .buttonStyle(HookButton())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("today.fallback.\(plan.id)")
            }
            if plan.kind == .build, plan.status == .active, last == nil {
                Button("1拍おく") { perform(.pause(plan.id)) }
                    .buttonStyle(HookButton())
                    .disabled(pendingStarts.contains(plan.id))
                    .accessibilityIdentifier("today.pause.\(plan.id)")
            }
            if let last, !started {
                Button("記録を直す") { sheet(.record(plan.id, last, false)) }
                    .buttonStyle(HookButton()).accessibilityIdentifier("today.edit.\(plan.id)")
            }
        }
        .matchedTransitionSource(id: plan.id, in: cards)
    }

    private func hint(_ text: String, id: String) -> some View {
        Text(verbatim: text)
            .font(.subheadline).foregroundStyle(Ink.sub(contrast)).skeletonInk()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }

    @ViewBuilder private func result(_ last: Opportunity?) -> some View {
        Label(last?.outcome.label ?? "未記録",
              systemImage: last?.outcome == .started ? "checkmark" : (last == nil ? "circle" : "minus"))
        if let last, let amount = last.amount { Text("\(amount.formatted())\(last.unit ?? "")") }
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
        switch plan.kind {
        case .build: sheet(.record(plan.id, nil, false))
        case .ritual: perform(.ritual(plan.id, nil))
        case .replace: perform(.pause(plan.id))
        }
    }

    private func start(_ plan: Plan, usedMini: Bool = false, usedFallback: Bool = false) {
        guard pendingStarts.insert(plan.id).inserted else { return }
        Task {
            defer { pendingStarts.remove(plan.id) }
            do {
                let done = try await RecordWrite.start(in: model, plan: plan, usedMini: usedMini,
                                                       usedFallback: usedFallback)
                if done { feedback += 1 }
            } catch { self.error = error.localizedDescription }
        }
    }
}
