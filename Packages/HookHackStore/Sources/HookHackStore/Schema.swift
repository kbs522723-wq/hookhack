import Foundation

extension SQLiteConnection {
    func migrate() throws {
        try transaction(write: true) {
            let version = try rows("PRAGMA user_version").first?.int("user_version")
            switch version {
            case 2: return
            case 0:
                for statement in Self.versionOne { try execute(statement) }
                fallthrough
            case 1:
                try execute("""
                    CREATE TABLE reminder_deferral (
                        plan_id TEXT NOT NULL REFERENCES plan(id) ON DELETE CASCADE,
                        local_day TEXT NOT NULL, fire_at REAL NOT NULL, PRIMARY KEY(plan_id, local_day)
                    ) STRICT
                    """)
                try execute("PRAGMA user_version = 2")
            default: throw HookStoreError("SQLite: 未対応の保存形式です (\(String(describing: version)))")
            }
        }
    }

    private static let versionOne = [
        """
        CREATE TABLE plan (
            id TEXT PRIMARY KEY, kind TEXT NOT NULL CHECK(kind IN ('build','replace','ritual')),
            status TEXT NOT NULL CHECK(status IN ('active','paused','archived')),
            sort INTEGER NOT NULL, revision INTEGER NOT NULL CHECK(revision >= 1),
            content TEXT NOT NULL, created_at REAL NOT NULL, updated_at REAL NOT NULL
        ) STRICT
        """,
        """
        CREATE TABLE plan_revision (
            plan_id TEXT NOT NULL REFERENCES plan(id) ON DELETE CASCADE,
            revision INTEGER NOT NULL CHECK(revision >= 1), valid_from REAL NOT NULL,
            status TEXT NOT NULL CHECK(status IN ('active','paused','archived')), content TEXT NOT NULL,
            PRIMARY KEY(plan_id, revision)
        ) STRICT
        """,
        "CREATE INDEX plan_history ON plan_revision(plan_id, valid_from DESC, revision DESC)",
        """
        CREATE TABLE hook_binding (
            id TEXT PRIMARY KEY, plan_id TEXT NOT NULL REFERENCES plan(id) ON DELETE CASCADE,
            source TEXT NOT NULL, label TEXT NOT NULL, enabled INTEGER NOT NULL CHECK(enabled IN (0,1)),
            last_test_at REAL, created_at REAL NOT NULL, UNIQUE(plan_id, id)
        ) STRICT
        """,
        """
        CREATE TABLE opportunity (
            id TEXT PRIMARY KEY, plan_id TEXT NOT NULL, revision INTEGER NOT NULL,
            local_day TEXT NOT NULL, origin TEXT NOT NULL CHECK(origin IN ('scheduled','signal','manual','fallback')),
            occurred_at REAL NOT NULL, outcome TEXT NOT NULL CHECK(outcome IN ('unknown','started','skipped','none')),
            prompted INTEGER NOT NULL CHECK(prompted IN (0,1)), started_at REAL, amount REAL, unit TEXT,
            used_mini INTEGER NOT NULL CHECK(used_mini IN (0,1)), used_fallback INTEGER NOT NULL CHECK(used_fallback IN (0,1)),
            used_enjoyment INTEGER NOT NULL CHECK(used_enjoyment IN (0,1)),
            old_behavior TEXT NOT NULL CHECK(old_behavior IN ('unknown','yes','no')),
            substitute TEXT NOT NULL CHECK(substitute IN ('unknown','yes','no')), relief_tag TEXT,
            automatic TEXT CHECK(automatic IN ('yes','partly','no')), note TEXT, created_at REAL NOT NULL, updated_at REAL NOT NULL,
            UNIQUE(plan_id, id), FOREIGN KEY(plan_id, revision) REFERENCES plan_revision(plan_id, revision) ON DELETE CASCADE
        ) STRICT
        """,
        "CREATE UNIQUE INDEX scheduled_daily ON opportunity(plan_id, local_day) WHERE origin = 'scheduled'",
        "CREATE INDEX opportunity_by_time ON opportunity(plan_id, outcome, occurred_at)",
        "CREATE INDEX opportunity_by_day ON opportunity(local_day, plan_id)",
        """
        CREATE TABLE signal (
            id TEXT PRIMARY KEY, plan_id TEXT NOT NULL REFERENCES plan(id) ON DELETE CASCADE,
            binding_id TEXT REFERENCES hook_binding(id) ON DELETE SET NULL,
            source TEXT NOT NULL, received_at REAL NOT NULL, is_test INTEGER NOT NULL CHECK(is_test IN (0,1)),
            operation_id TEXT NOT NULL UNIQUE REFERENCES command_receipt(operation_id) DEFERRABLE INITIALLY DEFERRED,
            opportunity_id TEXT REFERENCES opportunity(id) ON DELETE SET NULL,
            FOREIGN KEY(plan_id, binding_id) REFERENCES hook_binding(plan_id, id),
            FOREIGN KEY(plan_id, opportunity_id) REFERENCES opportunity(plan_id, id),
            CHECK(is_test = 0 OR opportunity_id IS NULL)
        ) STRICT
        """,
        "CREATE INDEX signal_by_plan ON signal(plan_id, received_at)",
        """
        CREATE TABLE ritual_run (
            id TEXT PRIMARY KEY, plan_id TEXT NOT NULL, revision INTEGER NOT NULL,
            opportunity_id TEXT NOT NULL, state TEXT NOT NULL CHECK(state IN ('running','paused','finished','abandoned')),
            steps TEXT NOT NULL, results TEXT NOT NULL, current_index INTEGER NOT NULL CHECK(current_index >= 0),
            shortened INTEGER NOT NULL CHECK(shortened IN (0,1)), handoff_note TEXT,
            started_at REAL NOT NULL, updated_at REAL NOT NULL, ended_at REAL,
            FOREIGN KEY(plan_id, revision) REFERENCES plan_revision(plan_id, revision) ON DELETE CASCADE,
            FOREIGN KEY(plan_id, opportunity_id) REFERENCES opportunity(plan_id, id) ON DELETE CASCADE
        ) STRICT
        """,
        "CREATE INDEX ritual_by_plan ON ritual_run(plan_id, state)",
        """
        CREATE TABLE reflection (
            id TEXT PRIMARY KEY, plan_id TEXT NOT NULL REFERENCES plan(id) ON DELETE CASCADE,
            week_start TEXT NOT NULL, srbai TEXT, change_note TEXT, created_at REAL NOT NULL,
            UNIQUE(plan_id, week_start)
        ) STRICT
        """,
        """
        CREATE TABLE scratch_note (
            id TEXT PRIMARY KEY, text TEXT NOT NULL, run_id TEXT REFERENCES ritual_run(id) ON DELETE SET NULL,
            created_at REAL NOT NULL, resolved_at REAL
        ) STRICT
        """,
        """
        CREATE TABLE command_receipt (
            operation_id TEXT PRIMARY KEY, kind TEXT NOT NULL, result TEXT NOT NULL, created_at REAL NOT NULL
        ) STRICT
        """
    ]
}
