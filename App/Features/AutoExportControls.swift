import SwiftUI
import UniformTypeIdentifiers
import HookHackCore
import HookHackStore

struct AutoExportControls: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.scenePhase) private var scene
    @State private var picking = false
    @State private var error: String?

    var body: some View {
        let exporter = model.autoExport
        PaperCard {
            Text("自動の書き出し").font(.headline).skeletonInk().accessibilityAddTraits(.isHeader)
            if let state = exporter.state {
                line("書き出し先：\(state.folder)", id: "settings.autoExport.folder")
                line("最後の書き出し：\(state.last.label)", id: "settings.autoExport.last")
                line("iCloud への送信：\(cloudLabel(exporter.cloud))", id: "settings.autoExport.cloud")
                if let failure = state.failure {
                    line("書き出せなかった：\(failure)", id: "settings.autoExport.failure", color: Ink.caution)
                }
                line("新しい\(AutoExport.keptDays)日分を残す。戻すときは「JSONを読み込む」で選ぶ。",
                     id: "settings.autoExport.note", color: Ink.sub(contrast))
                Button(exporter.busy ? "書き出している" : "今すぐ書き出す") { attempt { try await exporter.run($0) } }
                    .buttonStyle(HookButton()).accessibilityIdentifier("settings.autoExport.now")
                Button("書き出し先を変える") { picking = true }
                    .buttonStyle(HookButton()).accessibilityIdentifier("settings.autoExport.choose")
                Button("自動の書き出しをやめる") { exporter.stop() }
                    .buttonStyle(HookButton()).accessibilityIdentifier("settings.autoExport.stop")
            } else {
                line("1日1回、アプリを開いたときに、すべての記録とメモを選んだフォルダへ書き出す。機種変更や紛失に備えるなら、iCloud Drive のフォルダを選ぶ。",
                     id: "settings.autoExport.note", color: Ink.sub(contrast))
                Button(exporter.busy ? "書き出している" : "書き出し先を選ぶ") { picking = true }
                    .buttonStyle(HookButton()).accessibilityIdentifier("settings.autoExport.choose")
            }
        }
        .disabled(exporter.busy)
        .task(id: scene) { if scene == .active { await exporter.refreshCloud() } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            switch result {
            case let .success(url): attempt { try await exporter.choose(url, store: $0) }
            case let .failure(problem):
                if (problem as? CocoaError)?.code != .userCancelled { error = problem.localizedDescription }
            }
        }
        .operationAlert($error)
    }

    private func line(_ text: String, id: String, color: Color = Ink.ink) -> some View {
        Text(verbatim: text)
            .font(.subheadline).foregroundStyle(color).skeletonInk()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }

    private func cloudLabel(_ cloud: ArchiveFolder.Cloud) -> String {
        switch cloud {
        case .sent: "済み"
        case .waiting: "まだ"
        case .failed: "できていない。iCloud の空きと通信を確かめる"
        case .outside: "iCloud Drive の外のフォルダ"
        case .unknown: "確かめられない"
        }
    }

    private func attempt(_ action: @escaping @MainActor (HookStore) async throws -> Void) {
        guard let store = model.store else { return }
        Task {
            do { try await action(store) }
            catch is CancellationError {}
            catch { self.error = error.localizedDescription }
        }
    }
}
