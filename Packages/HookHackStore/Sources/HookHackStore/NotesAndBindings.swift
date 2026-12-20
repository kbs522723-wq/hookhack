import Foundation
import HookHackCore

extension HookStore {
    public func reflection(planID: String, weekStart: LocalDay) throws -> Reflection? {
        try db.records(Reflection.self, "WHERE plan_id = ? AND week_start = ?",
                       [.text(planID), .text(weekStart.description)]).first
    }

    @discardableResult
    public func saveReflection(planID: String, in week: WeekRange, answers: ReflectionAnswers?, changeNote: String?,
                               at date: Date, operationID: String? = nil) throws -> Reflection {
        try command("saveReflection", operationID: operationID, at: date) {
            if var current = try reflection(planID: planID, weekStart: week.start) {
                current.srbai = answers
                current.changeNote = changeNote
                try db.update(current, id: current.id)
                return current
            }
            let item = Reflection(id: UUID().uuidString, planID: planID, weekStart: week.start,
                                  srbai: answers, changeNote: changeNote, createdAt: date)
            try db.insert(item)
            return item
        }
    }

    @discardableResult
    public func addScratchNote(_ text: String, runID: String? = nil, at date: Date, operationID: String? = nil) throws -> ScratchNote {
        try command("addScratchNote", operationID: operationID, at: date) {
            try insertScratchNote(text, runID: runID, at: date)
        }
    }

    /// 外から預けるときは、実行を選んでから保存するまでに別の接続が進行を変えないようにする。
    @discardableResult
    public func captureScratchNote(_ text: String, target: ScratchNote.CaptureTarget = .automatic,
                                   at date: Date) throws -> ScratchNote {
        try command("addScratchNote", operationID: nil, at: date) {
            let runID = try target.runID(in: ongoingRuns())
            return try insertScratchNote(text, runID: runID, at: date)
        }
    }

    private func insertScratchNote(_ text: String, runID: String?, at date: Date) throws -> ScratchNote {
        let note = ScratchNote(id: UUID().uuidString, text: text, runID: runID, createdAt: date)
        try db.insert(note)
        return note
    }

    @discardableResult
    public func resolveScratchNote(id: String, at date: Date, operationID: String? = nil) throws -> ScratchNote {
        try command("resolveScratchNote", operationID: operationID, at: date) {
            var item = try required(ScratchNote.self, id: id)
            item.resolvedAt = item.resolvedAt ?? date
            try db.update(item, id: id)
            return item
        }
    }

    public func scratchNotes(unresolvedOnly: Bool = false) throws -> [ScratchNote] {
        let filter = unresolvedOnly ? "WHERE resolved_at IS NULL" : ""
        return try db.records(ScratchNote.self, filter + " ORDER BY created_at DESC, id")
    }

    public func unresolvedScratchNotes(runID: String) throws -> [ScratchNote] {
        try db.records(ScratchNote.self, "WHERE run_id = ? AND resolved_at IS NULL ORDER BY created_at DESC, id",
                       [.text(runID)])
    }

    @discardableResult
    public func addBinding(planID: String, source: HookSource, label: String, at date: Date,
                           operationID: String? = nil) throws -> HookBinding {
        try command("addBinding", operationID: operationID, at: date) {
            let binding = HookBinding(id: UUID().uuidString, planID: planID, source: source, label: label, createdAt: date)
            try db.insert(binding)
            return binding
        }
    }

    public func bindings(planID: String) throws -> [HookBinding] {
        try db.records(HookBinding.self, "WHERE plan_id = ? ORDER BY created_at, id", [.text(planID)])
    }

    @discardableResult
    public func setBindingEnabled(id: String, enabled: Bool, at date: Date, operationID: String? = nil) throws -> HookBinding {
        try command("setBindingEnabled", operationID: operationID, at: date) {
            var binding = try required(HookBinding.self, id: id)
            binding.enabled = enabled
            try db.update(binding, id: id)
            return binding
        }
    }
}
