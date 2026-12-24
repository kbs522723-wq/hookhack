import Foundation
import HookHackCore
@testable import HookHackStore
import Testing

private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveFolder-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func exportFile(_ day: String, _ time: String, set: String = "1a2b3c4d") throws -> ExportFile {
    try #require(ExportFile(name: "HookHack-\(day)-\(time)-\(set).json"))
}

@Test func savedArchiveCanBeRestored() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try HookStore(inMemory: .current)
    _ = try await store.addScratchNote("牛乳を買う", at: Date(timeIntervalSince1970: 1_800_000_000))
    let data = try await store.exportJSON()
    let file = try exportFile("2026-12-24", "081205")
    try ArchiveFolder.save(data, as: file, in: folder)

    let saved = try ArchiveFolder.read(folder.appendingPathComponent(file.name))
    #expect(saved == data)
    let fresh = try HookStore(inMemory: .current)
    let inspected = try await fresh.inspectImport(saved)
    #expect(inspected.scratchNotes == 1)
    let counts = try await fresh.replaceFromJSON(saved)
    #expect(counts.scratchNotes == 1)
    let again = try await fresh.exportJSON()
    #expect(again == data)
}

@Test func savingRemovesOnlyOlderFilesOfTheSameSet() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let otherSet = try exportFile("2026-12-01", "070000", set: "ffffffff")
    let others = ["日記.json", "HookHack-3F2504E0-4F89-41D3-9A0C-0305E82C3301.json", otherSet.name]
    for name in others { try Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
    let previous = try (1...16).map { try exportFile($0 < 10 ? "2026-12-0\($0)" : "2026-12-\($0)", "070000") }
    for file in previous { try ArchiveFolder.save(Data(file.name.utf8), as: file, in: folder) }
    let evening = try exportFile("2026-12-16", "210000")
    try ArchiveFolder.save(Data("夜".utf8), as: evening, in: folder)

    let left = try Set(FileManager.default.contentsOfDirectory(atPath: folder.path))
    // 12月3日〜15日の13日分と、いま書いた16日の夜。1日・2日と16日の朝は消える。
    let kept = previous[2..<15].map(\.name) + [evening.name]
    #expect(left == Set(others + kept))
    let saved = try ArchiveFolder.read(folder.appendingPathComponent(evening.name))
    #expect(saved == Data("夜".utf8))
}

@Test func savingNeverOverwritesAnExistingFile() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let morning = try exportFile("2026-12-24", "070000")
    let file = try exportFile("2026-12-24", "210000")
    try ArchiveFolder.save(Data("朝".utf8), as: morning, in: folder)
    try Data("前から".utf8).write(to: folder.appendingPathComponent(file.name))
    #expect(throws: (any Error).self) { try ArchiveFolder.save(Data("夜".utf8), as: file, in: folder) }
    let kept = try ArchiveFolder.read(folder.appendingPathComponent(file.name))
    #expect(kept == Data("前から".utf8))
    // 書けなかった回は、古いファイルも片づけない。
    let left = try Set(FileManager.default.contentsOfDirectory(atPath: folder.path))
    #expect(left == [morning.name, file.name])
}

@Test func cleanupLeavesFoldersWithTheSameKindOfName() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let decoyName = try exportFile("2026-12-24", "070000").name
    let decoy = folder.appendingPathComponent(decoyName)
    try FileManager.default.createDirectory(at: decoy, withIntermediateDirectories: true)
    let inside = decoy.appendingPathComponent("写真.txt")
    try Data("x".utf8).write(to: inside)
    let evening = try exportFile("2026-12-24", "210000")
    try ArchiveFolder.save(Data("夜".utf8), as: evening, in: folder)
    #expect(FileManager.default.fileExists(atPath: inside.path))
}

@Test func nextDayKeepsTheGoodFileBesideABrokenOne() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let good = try exportFile("2026-12-23", "070000")
    let broken = try exportFile("2026-12-23", "210000")
    try ArchiveFolder.save(Data("朝".utf8), as: good, in: folder)
    try Data("途中まで".utf8).write(to: folder.appendingPathComponent(broken.name))
    let next = try exportFile("2026-12-24", "070000")
    try ArchiveFolder.save(Data("翌朝".utf8), as: next, in: folder)
    let kept = try ArchiveFolder.read(folder.appendingPathComponent(good.name))
    #expect(kept == Data("朝".utf8))
}

@Test func missingFolderFailsWithoutCreatingIt() throws {
    let folder = try temporaryFolder()
    try FileManager.default.removeItem(at: folder)
    let file = try exportFile("2026-12-24", "081205")
    #expect(throws: (any Error).self) { try ArchiveFolder.save(Data("x".utf8), as: file, in: folder) }
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    #expect(throws: (any Error).self) { try ArchiveFolder.read(folder.appendingPathComponent(file.name)) }
}

@Test func deletedFolderIsRejected() throws {
    let parent = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: parent) }
    let folder = parent.appendingPathComponent(".Trash/控え")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = try exportFile("2026-12-24", "081205")
    #expect(throws: HookStoreError.self) { try ArchiveFolder.save(Data("x".utf8), as: file, in: folder) }
    let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    #expect(left.isEmpty)
}
