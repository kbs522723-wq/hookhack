import SwiftUI
import UniformTypeIdentifiers
import UIKit
import HookHackStore

private struct ImportPreview {
    let data: Data
    let counts: ArchiveCounts

    var message: String {
        let c = counts
        return """
        計画 \(c.plans)件、計画の版 \(c.revisions)件
        接続 \(c.bindings)件、信号 \(c.signals)件
        記録 \(c.opportunities)件、儀式の実行 \(c.runs)件
        ふりかえり \(c.reflections)件、脱線メモ \(c.scratchNotes)件
        操作の控え \(c.receipts)件

        この内容で端末の記録を置き換えます。
        """
    }
}

private struct SharedArchive: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct ArchiveShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ArchiveControls: View {
    @Environment(AppModel.self) private var model
    let empty: Bool
    let resetPreferences: () -> Void
    @State private var picking = false
    @State private var preview: ImportPreview?
    @State private var shared: SharedArchive?
    @State private var tempURL: URL?
    @State private var deleting = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        PaperCard {
            Text("データ").font(.headline).skeletonInk()
            if empty { Text("保存した計画やメモはありません。").font(.subheadline).skeletonInk() }
            Button("JSONを書き出す") { export() }
                .buttonStyle(HookButton()).accessibilityIdentifier("settings.export")
            Button("JSONを読み込む") { picking = true }
                .buttonStyle(HookButton()).accessibilityIdentifier("settings.import")
            Button { deleting = true } label: {
                Text("すべて削除").foregroundStyle(Ink.caution)
            }
            .buttonStyle(HookButton()).accessibilityIdentifier("settings.delete")
        }
        .disabled(busy || model.autoExport.busy)
        .interactiveDismissDisabled(busy)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
            switch result {
            case let .success(url): inspect(url)
            case let .failure(problem):
                if (problem as? CocoaError)?.code != .userCancelled { error = problem.localizedDescription }
            }
        }
        .sheet(item: $shared, onDismiss: {
            if let tempURL { try? FileManager.default.removeItem(at: tempURL) }
            tempURL = nil
        }) { archive in ArchiveShareSheet(url: archive.url) }
        .alert("読み込みを反映しますか？", isPresented: Binding(
            get: { preview != nil }, set: { if !$0 { preview = nil } }
        ), presenting: preview) { item in
            Button("置き換える", role: .destructive) { apply(item.data) }
                .accessibilityIdentifier("settings.confirmImport")
            Button("キャンセル", role: .cancel) {}
        } message: { Text($0.message) }
        .confirmationDialog("すべての計画・記録・メモを削除し、設定を初期化しますか？", isPresented: $deleting,
                            titleVisibility: .visible) {
            Button("すべて削除する", role: .destructive) { erase() }.accessibilityIdentifier("settings.confirmDelete")
            Button("キャンセル", role: .cancel) {}
        } message: {
            if model.autoExport.state != nil { Text("書き出したファイルはフォルダに残る。") }
        }
        .operationAlert($error)
    }

    private func export() {
        guard let db = model.store, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let data = try await db.exportJSON()
                let url = try await Task.detached {
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("HookHack-\(UUID().uuidString).json")
                    try data.write(to: url, options: .atomic)
                    return url
                }.value
                tempURL = url
                shared = SharedArchive(url: url)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func inspect(_ url: URL) {
        guard let db = model.store, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let data = try await Task.detached {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try ArchiveFolder.read(url)
                }.value
                let counts = try await db.inspectImport(data)
                preview = ImportPreview(data: data, counts: counts)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func apply(_ data: Data) {
        replace { _ in data }
    }

    private func erase() {
        replace(reset: true) { calendar in
            let empty = try HookStore(inMemory: calendar)
            return try await empty.exportJSON()
        }
    }

    private func replace(reset: Bool = false, data: @escaping (Calendar) async throws -> Data) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let archive = try await data(model.settings.calendar)
                model.autoExport.startNewSet()
                let changed = try await model.write("settings.replace") { db, _ in
                    try await db.replaceFromJSON(archive)
                    // 読み込み前と同じ ID の休止中の実行があっても、端末の予約は引き継がない。
                    if model.settings.seed == nil { await BreakReminder.cancelAll() }
                    await model.breakAlarms.cancelAll()
                }
                if changed, reset { resetPreferences() }
            } catch { self.error = error.localizedDescription }
        }
    }
}
