import Foundation
import HookHackCore

/// 本人が選んだフォルダに、書き出しを置く。フォルダへのアクセスは、呼ぶ側が始めて終える。
/// iCloud Drive などのフォルダはほかのプロセスも触るので、読み書きは NSFileCoordinator を通す。
public enum ArchiveFolder {
    /// 書いたファイルが iCloud に送られたか。送るのは iOS で、アプリは状態を読むだけ。
    public enum Cloud: Equatable, Sendable { case sent, waiting, failed, outside, unknown }

    /// 前のファイルに上書きせずに書き、読み戻して確かめてから、古いファイルを片づける。
    public static func save(_ data: Data, as file: ExportFile, in folder: URL) throws {
        guard !isInTrash(folder) else {
            throw HookStoreError("書き出し先のフォルダが削除されています。選び直してください。")
        }
        let manager = FileManager.default
        // 書きかけを選んだフォルダに残さないよう、アプリの一時フォルダに書いてから移す。
        // moveItem は、同じ名前のファイルがあると失敗する。前のファイルは変わらない。
        let draft = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: false)
        defer { try? manager.removeItem(at: draft) }
        try data.write(to: draft, options: .atomic)
        let target = folder.appendingPathComponent(file.name, isDirectory: false)
        try write(target, options: .forReplacing) { try manager.moveItem(at: draft, to: $0) }
        // 確かめられなければ、何も消さずに終える。
        guard try read(target) == data else { throw HookStoreError("書き出した内容を確かめられませんでした。") }
        // 片づけられなくても、書き出しは済んでいる。残った分は次の回に消す。
        // 同じ形の名前のフォルダは数えず、消しもしない。
        let items = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        let names = items.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
            .map(\.lastPathComponent)
        for name in file.obsolete(among: names) {
            let old = folder.appendingPathComponent(name, isDirectory: false)
            try? write(old, options: .forDeleting) { try manager.removeItem(at: $0) }
        }
    }

    /// iCloud にだけあるファイルは、ここで iPhone に取り寄せてから読む。
    public static func read(_ url: URL) throws -> Data {
        var problem: NSError?
        var result: Result<Data, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &problem) { actual in
            result = Result { try Data(contentsOf: actual) }
        }
        if let problem { throw problem }
        guard let result else { throw HookStoreError("ファイルを開けませんでした。") }
        return try result.get()
    }

    public static func cloud(of file: ExportFile, in folder: URL) -> Cloud {
        let url = folder.appendingPathComponent(file.name, isDirectory: false)
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey,
                                                             .ubiquitousItemUploadingErrorKey]),
              let inCloud = values.isUbiquitousItem else { return .unknown }
        guard inCloud else { return .outside }
        if values.ubiquitousItemUploadingError != nil { return .failed }
        guard let sent = values.ubiquitousItemIsUploaded else { return .unknown }
        return sent ? .sent : .waiting
    }

    private static func write(_ url: URL, options: NSFileCoordinator.WritingOptions,
                              perform: (URL) throws -> Void) throws {
        var problem: NSError?
        var result: Result<Void, any Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &problem) { actual in
            result = Result { try perform(actual) }
        }
        if let problem { throw problem }
        guard let result else { throw HookStoreError("ファイルに書けませんでした。") }
        try result.get()
    }

    /// 選んだフォルダを削除しても、ブックマークはゴミ箱の中のフォルダを指し続けることがある。
    private static func isInTrash(_ folder: URL) -> Bool {
        var relation = FileManager.URLRelationship.other
        if (try? FileManager.default.getRelationship(&relation, of: .trashDirectory, in: [], toItemAt: folder)) != nil,
           relation != .other { return true }
        return folder.pathComponents.contains(".Trash")
    }
}
