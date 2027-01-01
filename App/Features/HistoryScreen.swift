import SwiftUI
import HookHackCore
import HookHackStore

nonisolated struct HistoricalRecord: Sendable {
    let row: Opportunity
    let version: PlanContent
}

extension HookStore {
    func historicalRecord(_ id: String) throws -> HistoricalRecord? {
        guard let row = try opportunity(id: id) else { return nil }
        guard let version = try planRevision(planID: row.planID, revision: row.revision) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return HistoricalRecord(row: row, version: version.version.content)
    }

    func history(planID: String) throws -> [Opportunity] {
        guard let start = LocalDay("0001-01-01"), let end = LocalDay("9999-12-31") else {
            throw CocoaError(.coderInvalidValue)
        }
        return Array(try opportunities(in: start...end, planID: planID).reversed())
    }
}

struct HistoryScreen: View {
    @Environment(AppModel.self) private var model
    let planID: String
    let edit: (Opportunity) -> Void
    @State private var deleting: Opportunity?
    @State private var error: String?

    var body: some View {
        let sample = SampleData.make(reference: model.now, calendar: model.settings.calendar)
        let skeletonRows = Array((sample?.opportunities ?? []).filter { $0.planID == sample?.plans.first?.id }.reversed())
        StorePage(key: "history", scope: planID, load: { try await $0.history(planID: planID) }, isEmpty: { $0.isEmpty }) { rows in
            page(rows)
        } placeholder: {
            page(skeletonRows)
        } emptyView: {
            PageColumn { EmptyMessage(title: "まだ記録がありません").accessibilityIdentifier("history.empty") }
        }
        .navigationTitle("履歴").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("この記録を削除しますか？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { row in
            Button("削除する", role: .destructive) { remove(row) }.accessibilityIdentifier("history.confirmDelete")
            Button("キャンセル", role: .cancel) {}
        }
        .operationAlert($error)
    }

    private func page(_ rows: [Opportunity]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.gap) {
                ForEach(rows, id: \.id) { row in
                    PaperCard {
                        HStack {
                            Button {
                                edit(row)
                            } label: {
                                VStack(alignment: .leading, spacing: Space.small) {
                                    Text(verbatim: DayLabel.string(for: row.localDay, calendar: model.settings.calendar))
                                        .font(.subheadline)
                                    Label(row.outcome == .unknown ? "候補・結果不明" : "確定・\(row.outcome.label)",
                                          systemImage: row.outcome == .unknown ? "questionmark.circle" : "checkmark.circle")
                                        .font(.headline)
                                    if let amount = row.amount { Text("\(amount.formatted())\(row.unit ?? "")") }
                                    if let note = row.note { Text(note).lineLimit(2) }
                                }
                                .frame(maxWidth: .infinity, minHeight: Space.hit, alignment: .leading)
                                .contentShape(Rectangle()).skeletonInk()
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("history.row.\(row.id)")
                            Button { deleting = row } label: {
                                Image(systemName: "trash").frame(width: Space.hit, height: Space.hit).skeletonInk()
                            }
                            .foregroundStyle(Ink.caution).accessibilityLabel("記録を削除")
                            .accessibilityIdentifier("history.delete.\(row.id)")
                        }
                    }
                }
            }
            .padding(Space.page)
        }
        .accessibilityIdentifier("history.scroll")
    }

    private func remove(_ row: Opportunity) {
        Task {
            do {
                _ = try await model.write("history.delete.\(row.id)") { db, date in
                    try await db.deleteOpportunity(id: row.id, at: date)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
