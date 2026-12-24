import Foundation
import HookHackCore
import HookHackStore
import Observation

nonisolated struct EmptyExport: LocalizedError {
    var errorDescription: String? { "書き出す計画やメモがありません。" }
}

/// 本人が選んだフォルダへ、1日1回、すべての記録を書き出す。
@MainActor @Observable
final class AutoExporter {
    /// オンの間だけ値が入る。
    private(set) var state: AutoExport?
    private(set) var busy = false
    private(set) var cloud: ArchiveFolder.Cloud = .unknown
    @ObservationIgnored private let settings: LaunchSettings
    @ObservationIgnored private var written = 0
    private static let key = "autoExport"

    init(settings: LaunchSettings) {
        self.settings = settings
        if let sample = settings.sampleExport {
            state = Self.sample(sample, settings: settings)
        } else if settings.seed == nil, let data = HookPreferences.defaults(settings).data(forKey: Self.key) {
            state = try? JSONDecoder().decode(AutoExport.self, from: data)
        }
    }

    /// その日にまだ書いていなければ書く。失敗は設定に残し、次に画面へ戻ったときにやり直す。
    func runIfDue(_ store: HookStore) {
        guard let state, !busy, let today = LocalDay(settings.now, calendar: settings.calendar),
              state.isDue(on: today) else { return }
        Task { try? await run(store) }
    }

    func run(_ store: HookStore) async throws {
        try await exclusively {
            guard let before = state else { return }
            do {
                try await write(store, id: before.id, bookmark: before.bookmark, replacing: before.id)
            } catch {
                // 途中でやめたときと、書くものが無いときは、失敗に数えない。
                if var current = state, current.id == before.id, !(error is EmptyExport) {
                    current.failure = error.localizedDescription
                    save(current)
                }
                throw error
            }
        }
    }

    /// 選んだフォルダに1回書けたときだけ、書き出し先として覚える。
    func choose(_ folder: URL, store: HookStore) async throws {
        try await exclusively {
            let before = state?.id
            let bookmark = try await Task.detached {
                let scoped = folder.startAccessingSecurityScopedResource()
                defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                return try folder.bookmarkData(options: .minimalBookmark)
            }.value
            try await write(store, id: before ?? AutoExport.newID(), bookmark: bookmark, replacing: before)
        }
    }

    /// 書いたファイルは残す。次にオンにすると別の組になるので、残したファイルをあとから消すこともない。
    func stop() { save(nil) }

    /// 記録を丸ごと置き換える前に呼ぶ。これまでの組を片づけの対象から外し、置き換え前の内容を残す。
    func startNewSet() {
        guard var next = state else { return }
        next.id = AutoExport.newID()
        save(next)
    }

    func refreshCloud() async {
        guard let state, !busy else { return }
        let bookmark = state.bookmark
        let file = state.last
        let value = await Task.detached { () -> ArchiveFolder.Cloud in
            let read = try? Self.open(bookmark) { folder, _ in ArchiveFolder.cloud(of: file, in: folder) }
            return read ?? .unknown
        }.value
        if self.state?.last == file { cloud = value }
    }

    private func exclusively(_ work: @MainActor () async throws -> Void) async throws {
        guard !busy else { return }
        busy = true
        let grace = BackgroundGrace("hook.autoExport")
        defer {
            busy = false
            grace.end()
        }
        try await work()
    }

    /// `before` は、始めたときの組の番号。途中でやめたか組が替わっていたら、書かないか、結果を反映しない。
    private func write(_ store: HookStore, id: String, bookmark: Data, replacing before: String?) async throws {
        let data = try await store.exportJSON()
        // 読み込めない内容や空の内容で、前のファイルを片づけない。
        let counts = try await store.inspectImport(data)
        guard counts.plans > 0 || counts.scratchNotes > 0 else { throw EmptyExport() }
        let file = try await nextFile(id: id)
        guard state?.id == before else { throw CancellationError() }
        let (next, sent) = try await Task.detached { () -> (AutoExport, ArchiveFolder.Cloud) in
            try Self.open(bookmark) { folder, stale in
                try ArchiveFolder.save(data, as: file, in: folder)
                var current = bookmark
                if stale, let fresh = try? folder.bookmarkData(options: .minimalBookmark) { current = fresh }
                let name = try? folder.resourceValues(forKeys: [.localizedNameKey]).localizedName
                let next = AutoExport(id: id, bookmark: current, folder: name ?? folder.lastPathComponent, last: file)
                return (next, ArchiveFolder.cloud(of: file, in: folder))
            }
        }.value
        guard state?.id == before else { throw CancellationError() }
        save(next)
        written += 1
        cloud = sent
    }

    private func nextFile(id: String) async throws -> ExportFile {
        func current() throws -> ExportFile {
            // 見本は時計が止まっているので、書くたびに1分進める。
            let now = settings.now.addingTimeInterval(settings.sampleExport == nil ? 0 : Double(written) * 60)
            guard let file = ExportFile(at: now, calendar: settings.calendar, setID: id) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return file
        }
        let file = try current()
        guard file == state?.last else { return file }
        // 続けて押して同じ秒になった。名前を変えられるまで待つ。
        try await Task.sleep(for: .seconds(1))
        return try current()
    }

    private func save(_ next: AutoExport?) {
        state = next
        let defaults = HookPreferences.defaults(settings)
        if let next, let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: Self.key) }
        else { defaults.removeObject(forKey: Self.key) }
    }

    private nonisolated static func open<T>(_ bookmark: Data, perform: (URL, Bool) throws -> T) throws -> T {
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        return try perform(folder, stale)
    }

    /// 画面のテスト用。フォルダの選択は OS の画面なので、8日前に書いたことにして始める。
    private static func sample(_ kind: LaunchSettings.SampleExport, settings: LaunchSettings) -> AutoExport? {
        guard let date = settings.calendar.date(byAdding: .day, value: -8, to: settings.now),
              let last = ExportFile(at: date, calendar: settings.calendar, setID: "00000000") else { return nil }
        var bookmark = Data()
        if kind == .working {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("HookHack-export-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            bookmark = (try? folder.bookmarkData(options: .minimalBookmark)) ?? bookmark
        }
        return AutoExport(id: last.setID, bookmark: bookmark, folder: "控え", last: last)
    }
}
