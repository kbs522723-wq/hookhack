import Foundation
import HookHackCore
import HookHackStore

nonisolated struct LaunchSettings: Sendable {
    enum Seed: String, Sendable { case sample, empty }
    enum FakeAlarms: String, Sendable { case authorized, denied }
    enum SampleExport: String, Sendable { case working, broken }

    let seed: Seed?
    let fixedDate: Date?
    let calendar: Calendar
    let hold: Bool
    let phase: Double?
    let reduceMotion: Bool
    let reduceTransparency: Bool
    /// 地の明暗を止める。画面のテストが、終わらない動きを待ち続けないようにする。
    let stillBackdrop: Bool
    let capture: String?
    let pendingRoute: PendingRoute.Kind?
    /// 画面のテストが、ウィジェットからのリンクの代わりに渡す URL。
    let openURL: URL?
    /// 見本の計画でだけ、端末のモデルを呼ばずに決まった案を使う。
    let fakeSuggestions: Bool
    let fakeAlarms: FakeAlarms?
    /// 見本の計画でだけ、自動の書き出しをオンにして始める。書ける一時フォルダか、開けないフォルダを使う。
    let sampleExport: SampleExport?
    /// 見本の起動でだけ、外観を明るい表示か暗い表示に決める。無ければ端末の設定に従う。
    let darkAppearance: Bool?
    private let seedSession: UUID

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        func value(_ key: String) -> String? {
            guard let index = arguments.firstIndex(of: key), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        seed = arguments.contains("-seed") ? (value("-seed").flatMap(Seed.init(rawValue:)) ?? .empty) : nil
        seedSession = value("-seedSession").flatMap(UUID.init(uuidString:)) ?? UUID()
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
        reduceTransparency = arguments.contains("-reduceTransparency")
        stillBackdrop = arguments.contains("-stillBackdrop")
        // 骨格を操作せず、撮影対象の画面へ直接入る。
        capture = seed != nil && hold ? value("-captureScreen") : nil
        let route = value("-pendingRoute").flatMap(PendingRoute.Kind.init(rawValue:))
        pendingRoute = seed == .sample || (seed == .empty && route == .scratch) ? route : nil
        openURL = seed == .sample ? value("-openURL").flatMap { URL(string: $0) } : nil
        fakeSuggestions = seed == .sample && arguments.contains("-fakeSuggestions")
        fakeAlarms = seed == .sample ? value("-fakeAlarms").flatMap(FakeAlarms.init(rawValue:)) : nil
        sampleExport = seed == .sample ? value("-seedAutoExport").flatMap(SampleExport.init(rawValue:)) : nil
        let appearance = seed == nil ? nil : value("-appearance")
        darkAppearance = appearance == "dark" ? true : (appearance == "light" ? false : nil)
    }

    var now: Date { fixedDate ?? Date() }

    var presentedRitualID: String? {
        get { UserDefaults.standard.string(forKey: presentationKey) }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: presentationKey) }
    }

    private var presentationKey: String {
        seed == nil ? "presentedRitualID" : "seedPresentedRitualID"
    }

    func openStore() throws -> HookStore {
        if seed != nil {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("HookHack-seed-\(seedSession).sqlite")
            return try HookStore(fileURL: url, calendar: calendar)
        }
        return try HookEnvironment.openStore(calendar: calendar)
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
