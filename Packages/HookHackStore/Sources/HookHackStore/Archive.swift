import Foundation
import HookHackCore

public struct ArchiveCounts: Equatable, Sendable {
    public let plans: Int
    public let revisions: Int
    public let bindings: Int
    public let signals: Int
    public let opportunities: Int
    public let runs: Int
    public let reflections: Int
    public let scratchNotes: Int
    public let deferrals: Int
    public let receipts: Int
}

private struct StoreArchive: Codable {
    let version: Int
    let plans: [Plan]
    let revisions: [StoredPlanRevision]
    let bindings: [HookBinding]
    let signals: [Signal]
    let opportunities: [Opportunity]
    let runs: [RitualRun]
    let elapsedByRun: [String: TimeInterval]?
    let reflections: [Reflection]
    let scratchNotes: [ScratchNote]
    let deferrals: [ReminderDeferral]?
    let receipts: [CommandReceipt]

    var counts: ArchiveCounts {
        ArchiveCounts(plans: plans.count, revisions: revisions.count, bindings: bindings.count,
                      signals: signals.count, opportunities: opportunities.count, runs: runs.count,
                      reflections: reflections.count, scratchNotes: scratchNotes.count, deferrals: deferrals?.count ?? 0, receipts: receipts.count)
    }

    init(snapshot db: SQLiteConnection) throws {
        version = 2
        deferrals = try db.records(ReminderDeferral.self, "ORDER BY plan_id, local_day")
        plans = try db.records(Plan.self, "ORDER BY id")
        revisions = try db.records(StoredPlanRevision.self, "ORDER BY plan_id, revision")
        bindings = try db.records(HookBinding.self, "ORDER BY id")
        signals = try db.records(Signal.self, "ORDER BY id")
        opportunities = try db.records(Opportunity.self, "ORDER BY id")
        runs = try db.records(RitualRun.self, "ORDER BY id")
        // 旧版も予定のある手順の時計を復元できるよう、従来の欄にも残す。
        var clocks: [String: TimeInterval] = [:]
        for run in runs where run.currentStep?.seconds != nil {
            clocks[run.id] = run.stepElapsedAtUpdate
        }
        elapsedByRun = clocks.isEmpty ? nil : clocks
        reflections = try db.records(Reflection.self, "ORDER BY id")
        scratchNotes = try db.records(ScratchNote.self, "ORDER BY id")
        receipts = try db.records(CommandReceipt.self, "ORDER BY operation_id")
    }

    static func read(_ data: Data) throws -> Self {
        let archive = try JSONDecoder().decode(Self.self, from: data)
        guard archive.version == 1 || (archive.version == 2 && archive.deferrals != nil) else { throw HookStoreError("未対応の書き出し形式です (\(archive.version))") }
        let history = Dictionary(grouping: archive.revisions, by: { $0.version.planID })
            .mapValues { $0.sorted { $0.version.revision < $1.version.revision } }
        for plan in archive.plans {
            let versions = history[plan.id] ?? []
            guard let last = versions.last, versions.first?.version.validFrom == plan.createdAt,
                  versions.count == plan.revision, last.status == plan.status, last.version.content == plan.content else {
                throw HookStoreError("計画と版の履歴が一致しません")
            }
            var previousDate = plan.createdAt
            for (offset, item) in versions.enumerated() {
                guard item.version.revision == offset + 1, item.version.validFrom >= previousDate else {
                    throw HookStoreError("計画の版が連続していません")
                }
                previousDate = item.version.validFrom
            }
        }
        let timed = Set(archive.runs.filter { $0.currentStep?.seconds != nil }.map(\.id))
        for (id, seconds) in archive.elapsedByRun ?? [:] {
            guard timed.contains(id), seconds.isFinite, seconds >= 0 else { throw HookStoreError("経過時間が不正です") }
        }
        for run in archive.runs {
            guard let versions = history[run.planID], run.revision > 0, run.revision <= versions.count else {
                throw HookStoreError("儀式の開始時の版がありません")
            }
            let content = versions[run.revision - 1].version.content
            guard content.kind == .ritual, content.steps == run.steps else { throw HookStoreError("儀式の手順の写しが違います") }
            if let elapsed = run.stepElapsedAtUpdate, let legacy = archive.elapsedByRun?[run.id], elapsed != legacy {
                throw HookStoreError("経過時間が不正です")
            }
            try run.validateProgress()
        }
        for reflection in archive.reflections {
            guard WeekRange(containing: reflection.weekStart)?.start == reflection.weekStart else {
                throw HookStoreError("ふりかえりの週の開始日が不正です")
            }
        }
        var received: [String: Signal] = [:]
        for receipt in archive.receipts {
            if let original = try receipt.validateResult() { received[receipt.operationID] = original }
        }
        for signal in archive.signals {
            guard var original = received[signal.operationID] else { throw HookStoreError("信号の操作の控えがありません") }
            // 受信後に機会が消えても、再送には最初の結果を返す。
            if signal.opportunityID == nil { original.opportunityID = nil }
            guard original == signal else { throw HookStoreError("信号と操作の控えが一致しません") }
        }
        return archive
    }

    func insert(into db: SQLiteConnection) throws {
        for item in plans { try db.insert(item) }
        for item in deferrals ?? [] { try db.insert(item) }
        for item in revisions { try db.insert(item) }
        for item in bindings { try db.insert(item) }
        for item in opportunities { try db.insert(item) }
        for item in signals { try db.insert(item) }
        for item in runs {
            try db.insert(item)
            if item.stepElapsedAtUpdate == nil, let elapsed = elapsedByRun?[item.id] {
                try db.execute("UPDATE ritual_run SET results = ? WHERE id = ?",
                               [try .json(StoredStepResults(steps: item.results, elapsed: elapsed, returnNote: item.returnNote)),
                                .text(item.id)])
            }
        }
        for item in reflections { try db.insert(item) }
        for item in scratchNotes { try db.insert(item) }
        for item in receipts { try db.insert(item) }
    }
}

private extension CommandReceipt {
    func validateResult() throws -> Signal? {
        func decode<T: Decodable>(_ type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: Data(result.utf8))
        }
        switch kind {
        case "createPlan", "editPlan", "setPlanStatus": _ = try decode(Plan.self)
        case "reorderPlans": _ = try decode([String].self)
        case "deletePlan", "deleteOpportunity", "notificationResponse": _ = try decode(Bool.self)
        case "receiveSignal":
            let signal = try decode(Signal.self)
            guard signal.operationID == operationID else { throw HookStoreError("信号の操作 ID が一致しません") }
            return signal
        case "recordStarted", "saveOpportunity": _ = try decode(Opportunity.self)
        case "startRitual", "saveRitualRun", "endRitual": _ = try decode(RitualRun.self)
        case "saveReflection": _ = try decode(Reflection.self)
        case "addScratchNote", "resolveScratchNote": _ = try decode(ScratchNote.self)
        case "addBinding", "setBindingEnabled": _ = try decode(HookBinding.self)
        default: throw HookStoreError("未対応の操作の控えです (\(kind))")
        }
        return nil
    }
}

extension HookStore {
    public func exportJSON() throws -> Data {
        let archive = try db.transaction(write: false) { try StoreArchive(snapshot: db) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(archive)
    }

    public func inspectImport(_ data: Data) throws -> ArchiveCounts {
        let archive = try StoreArchive.read(data)
        // 本番と同じ索引・外部キーで、表示する件数が実際に復元できるかを検査する。
        let staging = try SQLiteConnection(path: ":memory:")
        try staging.transaction(write: true) { try archive.insert(into: staging) }
        return archive.counts
    }

    @discardableResult
    public func replaceFromJSON(_ data: Data) throws -> ArchiveCounts {
        let archive = try StoreArchive.read(data)
        try db.transaction(write: true) {
            try db.execute("DELETE FROM scratch_note")
            try db.execute("DELETE FROM plan")
            try db.execute("DELETE FROM command_receipt")
            try archive.insert(into: db)
        }
        notifyChange()
        return archive.counts
    }
}
