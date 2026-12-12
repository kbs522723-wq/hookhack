import Foundation
import HookHackCore
import HookHackStore

nonisolated struct LaunchSettings: Sendable {
    enum Seed: String, Sendable { case sample, empty }

    let seed: Seed?
    let fixedDate: Date?
    let calendar: Calendar
    let hold: Bool
    let phase: Double?
    let reduceMotion: Bool
    /// 地の明暗を止める。画面のテストが、終わらない動きを待ち続けないようにする。
    let stillBackdrop: Bool
    let capture: String?
    let group: String?

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        func value(_ key: String) -> String? {
            guard let index = arguments.firstIndex(of: key), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        seed = arguments.contains("-seed") ? (value("-seed").flatMap(Seed.init(rawValue:)) ?? .empty) : nil
        let raw = value("-now") ?? ""
        fixedDate = ISO8601DateFormatter().date(from: raw)
        var cal = Calendar.autoupdatingCurrent
        if fixedDate != nil, let offset = DateFormatter.offset(in: raw) {
            cal.timeZone = offset
        }
        calendar = cal
        hold = arguments.contains("-skeletonHold")
        phase = value("-skeletonPhase").flatMap(Double.init).flatMap { (0...1).contains($0) ? $0 : nil }
        reduceMotion = arguments.contains("-reduceMotion")
        stillBackdrop = arguments.contains("-stillBackdrop")
        // 骨格を操作せず、撮影対象の画面へ直接入る。
        capture = seed != nil && hold ? value("-captureScreen") : nil
        group = Bundle.main.object(forInfoDictionaryKey: "HookHackAppGroup") as? String
    }

    var now: Date { fixedDate ?? Date() }

    func openStore() throws -> HookStore {
        if seed != nil { return try HookStore(inMemory: calendar) }
        let manager = FileManager.default
        let shared = group.flatMap { manager.containerURL(forSecurityApplicationGroupIdentifier: $0) }
        let directory = try shared ?? manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return try HookStore(fileURL: directory.appendingPathComponent("HookHack.sqlite"), calendar: calendar)
    }
}

private extension DateFormatter {
    nonisolated static func offset(in text: String) -> TimeZone? {
        if text.hasSuffix("Z") { return .gmt }
        let offset = Array(text.suffix(6))
        guard offset.count == 6, offset[0] == "+" || offset[0] == "-", offset[3] == ":",
              let hours = Int(String(offset[1...2])), let minutes = Int(String(offset[4...5])) else { return nil }
        return TimeZone(secondsFromGMT: (offset[0] == "-" ? -1 : 1) * (hours * 3600 + minutes * 60))
    }
}
