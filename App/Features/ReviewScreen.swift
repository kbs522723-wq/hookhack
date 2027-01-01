import SwiftUI
import HookHackCore

enum ReviewSheet: Identifiable {
    case reflection(Plan, WeekRange)
    case edit(Plan, ReviewEditField)

    var id: String {
        switch self {
        case let .reflection(plan, week): "reflection.\(plan.id).\(week.start)"
        case let .edit(plan, field): "edit.\(plan.id).\(field)"
        }
    }
}

struct ReviewScreen: View {
    @Environment(AppModel.self) private var model
    @State private var period: ReviewPeriod = .current
    @State private var expanded: String?
    @State private var sheet: ReviewSheet?

    var body: some View {
        let target = model.settings.capture
        StorePage(key: target == "review-empty" ? "review-empty" : target == "review-row-open" ? "review-row-open" : "review",
                  load: { try await $0.reviews(at: model.now, calendar: model.settings.calendar) },
                  isEmpty: { $0.isEmpty }) { reviews in
            page(reviews)
        } placeholder: {
            if target == "review-empty" { emptyPage } else { page(placeholders) }
        } emptyView: { emptyPage }
        .navigationTitle("ふりかえり")
        .sheet(item: $sheet) { item in
            NavigationStack {
                switch item {
                case let .reflection(plan, week): ReflectionScreen(plan: plan, week: week)
                case let .edit(plan, field): EditorScreen(kind: plan.kind, plan: plan, reviewField: field)
                }
            }
        }
        .task(id: model.data != nil) {
            guard target == "reflection-sheet", let plan = model.data?.plans.first,
                  let week = WeekRange(containing: model.now, calendar: model.settings.calendar) else { return }
            sheet = .reflection(plan, week)
        }
    }

    private var emptyPage: some View {
        PageColumn { EmptyMessage(title: "まだ記録がない").accessibilityIdentifier("review.empty") }
    }

    private var placeholders: [PlanReview] {
        let calendar = model.settings.calendar
        let now = model.now
        guard let ranges = try? PlanReview.ranges(endingAt: now, calendar: calendar) else { return [] }
        let sample = SampleData.make(reference: now, calendar: calendar)
        return (sample?.plans ?? [Fixture.reading]).map { plan in
            let weeks = ranges.map { week in
                let days = Schedule.days(for: plan, in: week, calendar: calendar)
                let metrics = WeeklyMetrics.calculate(for: plan, in: week, scheduledDays: days,
                                                      opportunities: sample?.opportunities ?? [], calendar: calendar)
                return ReviewWeek(range: week, metrics: metrics, reflection: nil)
            }
            return PlanReview(plan: plan, weeks: weeks, calendar: calendar)
        }
    }

    private func page(_ reviews: [PlanReview]) -> some View {
        VStack(spacing: 0) {
            AdaptiveActions {
                ForEach(ReviewPeriod.allCases, id: \.self) { option in
                    Button {
                        period = option
                    } label: {
                        // 暗い外観では背景がガラスの地とほぼ同じ明るさになるので、選んだ期間は文字の色でも示す。
                        Text(option.title).font(.subheadline.weight(.semibold)).skeletonInk()
                            .foregroundStyle(period == option ? Ink.accent : Ink.ink)
                            .frame(maxWidth: .infinity, minHeight: Space.hit)
                            .background(period == option ? Ink.mutedSurface : .clear, in: .rect(cornerRadius: Radius.choice))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(period == option ? .isSelected : [])
                    .accessibilityIdentifier("review.period.\(option.rawValue)")
                }
            }
            .padding(Space.tiny).hookGlass(radius: Radius.dock)
            .padding(.horizontal, Space.page)
            PageColumn(scrollID: "review.scroll") {
                ForEach(reviews, id: \.plan.id) { review in
                    let open = expanded == review.plan.id ||
                        (model.settings.capture == "review-row-open" && review.plan.id == reviews.first?.plan.id)
                    ReviewCard(review: review, period: period, expanded: open, toggle: {
                        expanded = open ? nil : review.plan.id
                    }, sheet: { sheet = $0 })
                }
            }
        }
    }
}
