import SwiftUI
import HookHackCore

enum DayLabel {
    static func string(for date: Date, calendar: Calendar) -> String {
        date.formatted(Date.VerbatimFormatStyle(
            format: "\(month: .defaultDigits)月\(day: .defaultDigits)日 \(weekday: .wide)",
            locale: Locale(identifier: "ja_JP"), timeZone: calendar.timeZone, calendar: calendar
        ))
    }

    static func string(for day: LocalDay, calendar: Calendar) -> String {
        // 保存した暦日は、表示端末の時差で前後しないように復元する。
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = .gmt
        let parts = DateComponents(year: day.year, month: day.month, day: day.day)
        guard let date = iso.date(from: parts) else { return "\(day.month)月\(day.day)日" }
        var display = calendar
        display.timeZone = .gmt
        return string(for: date, calendar: display)
    }
}

extension PlanKind {
    static var ordered: [PlanKind] { [.build, .replace, .ritual] }
    var label: String {
        switch self { case .build: "身につける"; case .replace: "置き換える"; case .ritual: "儀式" }
    }
    var entry: String { self == .ritual ? "儀式をつくる" : label }
}

extension PlanContent {
    var sentence: String { "もし「\(cue.text)」なら、\(firstAction)" }
}

extension Outcome {
    var label: String {
        switch self { case .unknown: "未確認"; case .started: "始めた"; case .skipped: "見送った"; case .none: "機会なし" }
    }
}

enum Fixture {
    static let reading = Plan(id: "placeholder", content: PlanContent(
        title: "読書", kind: .build, cue: Cue(text: "夕食の食器を下げたら"),
        firstAction: "しおりのページを開く", fallbackCue: "湯を沸かしたら", environment: ["本を机に置く"], unit: "ページ"
    ), createdAt: .distantPast)
    static let plans = SampleData.make(reference: Date(timeIntervalSinceReferenceDate: 0),
                                       calendar: Calendar(identifier: .gregorian))?.plans ?? [reading]
}

struct PlanHeading: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let plan: Plan
    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            HStack(alignment: .firstTextBaseline) {
                Text(plan.content.title).font(.headline).skeletonInk()
                Spacer()
                if plan.status == .paused {
                    Text("休止中").font(.caption.weight(.semibold)).skeletonInk()
                        .foregroundStyle(Ink.sub(contrast))
                        .padding(.horizontal, Space.small)
                        .padding(.vertical, Space.tiny)
                        .background(Ink.mutedSurface, in: .rect(cornerRadius: Radius.choice))
                }
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Ink.sub(contrast))
            }
            Text("\(plan.content.cue.text) → \(plan.content.firstAction)")
                .font(.body).foregroundStyle(Ink.sub(contrast)).skeletonInk()
        }
        .frame(minHeight: Space.hit)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct KindEntries: View {
    let prefix: String
    let select: (PlanKind) -> Void
    var body: some View {
        ForEach(PlanKind.ordered, id: \.self) { kind in
            Button(kind.entry) { select(kind) }
                .buttonStyle(HookButton(primary: kind == .build))
                .accessibilityIdentifier("\(prefix).\(kind.rawValue)")
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nonempty: String? { trimmed.isEmpty ? nil : trimmed }
}

extension View {
    func operationAlert(_ error: Binding<String?>) -> some View {
        alert("操作を完了できませんでした", isPresented: Binding(
            get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } }
        )) { Button("閉じる") { error.wrappedValue = nil } }
        message: { Text(error.wrappedValue ?? "") }
    }
}
