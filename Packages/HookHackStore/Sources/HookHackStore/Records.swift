import Foundation
import HookHackCore

public struct StoredPlanRevision: Codable, Equatable, Sendable {
    public let version: PlanRevision
    public let status: PlanStatus
    public var activeContent: PlanContent? { status == .active ? version.content : nil }
}

extension StoredPlanRevision: SQLRecord {
    static let table = "plan_revision"

    init(row: SQLRow) throws {
        version = try PlanRevision(planID: row.string("plan_id"), revision: row.int("revision"),
                                   validFrom: row.date("valid_from"), content: row.json("content"))
        status = try row.enumeration("status")
    }

    var fields: Fields {
        get throws {
            try [("plan_id", .text(version.planID)), ("revision", .int(version.revision)),
                 ("valid_from", .date(version.validFrom)), ("status", .text(status.rawValue)),
                 ("content", .json(version.content))]
        }
    }
}

struct CommandReceipt: Codable {
    let operationID: String
    let kind: String
    let result: String
    let createdAt: Date
}

extension Plan: SQLRecord {
    static let table = "plan"

    init(row: SQLRow) throws {
        try self.init(
            id: row.string("id"), status: row.enumeration("status"), sort: row.int("sort"),
            revision: row.int("revision"), content: row.json("content"), createdAt: row.date("created_at"),
            updatedAt: row.date("updated_at")
        )
        guard try row.string("kind") == kind.rawValue else { throw HookStoreError("計画の種類が内容と一致しません") }
    }

    var fields: Fields {
        get throws {
            [
                ("id", .text(id)), ("kind", .text(kind.rawValue)), ("status", .text(status.rawValue)),
                ("sort", .int(sort)), ("revision", .int(revision)), ("content", try .json(content)),
                ("created_at", .date(createdAt)), ("updated_at", .date(updatedAt))
            ]
        }
    }
}

extension HookBinding: SQLRecord {
    static let table = "hook_binding"

    init(row: SQLRow) throws {
        try self.init(
            id: row.string("id"), planID: row.string("plan_id"), source: row.enumeration("source"),
            label: row.string("label"), enabled: row.bool("enabled"),
            lastTestAt: row.optional("last_test_at", row.date), createdAt: row.date("created_at")
        )
    }

    var fields: Fields {
        get throws {
            [
                ("id", .text(id)), ("plan_id", .text(planID)), ("source", .text(source.rawValue)),
                ("label", .text(label)), ("enabled", .bool(enabled)), ("last_test_at", .date(lastTestAt)),
                ("created_at", .date(createdAt))
            ]
        }
    }
}

extension Opportunity: SQLRecord {
    static let table = "opportunity"

    init(row: SQLRow) throws {
        try self.init(
            id: row.string("id"), planID: row.string("plan_id"), revision: row.int("revision"),
            localDay: row.day("local_day"), origin: row.enumeration("origin"),
            occurredAt: row.date("occurred_at"), outcome: row.enumeration("outcome"),
            prompted: row.bool("prompted"), startedAt: row.optional("started_at", row.date),
            amount: row.optional("amount", row.double), unit: row.optional("unit", row.string),
            usedMini: row.bool("used_mini"), usedFallback: row.bool("used_fallback"),
            usedEnjoyment: row.bool("used_enjoyment"), oldBehavior: row.enumeration("old_behavior"),
            substitute: row.enumeration("substitute"), reliefTag: row.optional("relief_tag", row.string),
            automatic: row.optional("automatic", row.enumeration), note: row.optional("note", row.string),
            createdAt: row.date("created_at"), updatedAt: row.date("updated_at")
        )
    }

    var fields: Fields {
        get throws {
            [
                ("id", .text(id)), ("plan_id", .text(planID)), ("revision", .int(revision)),
                ("local_day", .text(localDay.description)), ("origin", .text(origin.rawValue)),
                ("occurred_at", .date(occurredAt)), ("outcome", .text(outcome.rawValue)),
                ("prompted", .bool(prompted)), ("started_at", .date(startedAt)), ("amount", .number(amount)),
                ("unit", .string(unit)), ("used_mini", .bool(usedMini)),
                ("used_fallback", .bool(usedFallback)), ("used_enjoyment", .bool(usedEnjoyment)),
                ("old_behavior", .text(oldBehavior.rawValue)), ("substitute", .text(substitute.rawValue)),
                ("relief_tag", .string(reliefTag)), ("automatic", .string(automatic?.rawValue)),
                ("note", .string(note)), ("created_at", .date(createdAt)), ("updated_at", .date(updatedAt))
            ]
        }
    }
}

extension Signal: SQLRecord {
    static let table = "signal"

    init(row: SQLRow) throws {
        try self.init(
            id: row.string("id"), planID: row.string("plan_id"),
            bindingID: row.optional("binding_id", row.string), source: row.enumeration("source"),
            receivedAt: row.date("received_at"), isTest: row.bool("is_test"),
            operationID: row.string("operation_id"),
            opportunityID: row.optional("opportunity_id", row.string)
        )
    }

    var fields: Fields {
        get throws {
            [
                ("id", .text(id)), ("plan_id", .text(planID)), ("binding_id", .string(bindingID)),
                ("source", .text(source.rawValue)), ("received_at", .date(receivedAt)),
                ("is_test", .bool(isTest)), ("operation_id", .text(operationID)),
                ("opportunity_id", .string(opportunityID))
            ]
        }
    }
}

extension RitualRun: SQLRecord {
    static let table = "ritual_run"

    init(row: SQLRow) throws {
        let stored = try row.json("results", as: StoredStepResults.self)
        try self.init(
            id: row.string("id"), planID: row.string("plan_id"), revision: row.int("revision"),
            opportunityID: row.string("opportunity_id"), state: row.enumeration("state"),
            steps: row.json("steps"), results: stored.steps,
            currentIndex: row.int("current_index"),
            shortened: row.bool("shortened"), handoffNote: row.optional("handoff_note", row.string),
            startedAt: row.date("started_at"), updatedAt: row.date("updated_at"),
            endedAt: row.optional("ended_at", row.date), stepElapsedAtUpdate: stored.elapsed, returnNote: stored.returnNote
        )
    }

    var fields: Fields {
        get throws {
            [
                ("id", .text(id)), ("plan_id", .text(planID)), ("revision", .int(revision)),
                ("opportunity_id", .text(opportunityID)), ("state", .text(state.rawValue)),
                ("steps", try .json(steps)),
                ("results", try .json(StoredStepResults(steps: results, elapsed: stepElapsedAtUpdate, returnNote: returnNote))),
                ("current_index", .int(currentIndex)), ("shortened", .bool(shortened)),
                ("handoff_note", .string(handoffNote)), ("started_at", .date(startedAt)),
                ("updated_at", .date(updatedAt)), ("ended_at", .date(endedAt))
            ]
        }
    }
}

extension Reflection: SQLRecord {
    static let table = "reflection"

    init(row: SQLRow) throws {
        try self.init(
            id: row.string("id"), planID: row.string("plan_id"), weekStart: row.day("week_start"),
            srbai: row.optional("srbai") { try row.json($0) },
            changeNote: row.optional("change_note", row.string), createdAt: row.date("created_at")
        )
    }

    var fields: Fields {
        get throws {
            [
                ("id", .text(id)), ("plan_id", .text(planID)), ("week_start", .text(weekStart.description)),
                ("srbai", try srbai.map { try SQLValue.json($0) } ?? .null),
                ("change_note", .string(changeNote)), ("created_at", .date(createdAt))
            ]
        }
    }
}

extension ScratchNote: SQLRecord {
    static let table = "scratch_note"

    init(row: SQLRow) throws {
        try self.init(
            id: row.string("id"), text: row.string("text"), runID: row.optional("run_id", row.string),
            createdAt: row.date("created_at"), resolvedAt: row.optional("resolved_at", row.date)
        )
    }

    var fields: Fields {
        get throws {
            [
                ("id", .text(id)), ("text", .text(text)), ("run_id", .string(runID)),
                ("created_at", .date(createdAt)), ("resolved_at", .date(resolvedAt))
            ]
        }
    }
}

extension CommandReceipt: SQLRecord {
    static let table = "command_receipt"

    init(row: SQLRow) throws {
        try self.init(
            operationID: row.string("operation_id"), kind: row.string("kind"), result: row.string("result"),
            createdAt: row.date("created_at")
        )
    }

    var fields: Fields {
        get throws {
            [
                ("operation_id", .text(operationID)), ("kind", .text(kind)), ("result", .text(result)),
                ("created_at", .date(createdAt))
            ]
        }
    }
}
