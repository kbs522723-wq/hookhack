import Foundation

/// 自動で書き出したファイル1つ。名前だけから、日付、時刻、組の番号を読み戻せる。
public struct ExportFile: Codable, Equatable, Sendable {
    public let day: LocalDay
    /// 端末の時刻。6桁（時分秒）。
    public let time: String
    /// 組の番号。違う組のファイルには触れない。
    public let setID: String

    public var name: String { "HookHack-\(day)-\(time)-\(setID).json" }

    /// 画面に出す日時（例: 12月24日 8:12）。
    public var label: String {
        let hour = Int(time.prefix(2)) ?? 0
        return "\(day.month)月\(day.day)日 \(hour):\(time.dropFirst(2).prefix(2))"
    }

    public init?(at date: Date, calendar: Calendar, setID: String) {
        guard let day = LocalDay(date, calendar: calendar) else { return nil }
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        guard let hour = parts.hour, let minute = parts.minute, let second = parts.second else { return nil }
        let time = [hour, minute, second].map { $0 < 10 ? "0\($0)" : "\($0)" }.joined()
        self.init(day: day, time: time, setID: setID)
    }

    /// 自分が付ける名前と完全に同じ形のときだけ読む。本人が置いたファイルを取り違えないため。
    public init?(name: String) {
        guard name.hasPrefix("HookHack-"), name.hasSuffix(".json") else { return nil }
        let parts = name.dropFirst("HookHack-".count).dropLast(".json".count)
            .split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5, let day = LocalDay(parts[0...2].joined(separator: "-")) else { return nil }
        self.init(day: day, time: parts[3], setID: parts[4])
    }

    private init?(day: LocalDay, time: String, setID: String) {
        // 24時より大きい時刻などを読むと、片づけのときに正しいファイルより新しく見える。
        guard time.utf8.count == 6, time.utf8.allSatisfy({ (48...57).contains($0) }),
              time.prefix(2) < "24", time.dropFirst(2).prefix(2) < "60", time.suffix(2) < "60",
              setID.utf8.count == 8,
              setID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        self.day = day
        self.time = time
        self.setID = setID
    }

    /// 消してよいファイルの名前。`self` は、書けたことを確かめたばかりのファイル。
    /// 同じ組だけを対象に、同じ日のほかのファイルと、新しい日から `days` 日分より古いファイルを選ぶ。
    /// 過去の日に2つ以上あるときは選ばない。書き損じが混ざっていても、どれが正しいかは名前では分からない。
    public func obsolete(among names: [String], keeping days: Int = AutoExport.keptDays) -> [String] {
        let others = names.compactMap { ExportFile(name: $0) }.filter { $0.setID == setID && $0 != self }
        let pastDays = Set(others.map(\.day)).subtracting([day])
        let kept = Set(pastDays.sorted(by: >).prefix(max(0, days - 1)))
        return others.filter { !kept.contains($0.day) }.map(\.name)
    }
}

/// 自動の書き出しの設定と、最後に書けたファイル。書けたあとにだけ作る。
/// 端末に保存する。あとから項目を足すときは任意の項目にする（読めないと、黙ってオフになる）。
public struct AutoExport: Codable, Equatable, Sendable {
    public static let keptDays = 14
    /// 書けない日がこれだけ続いたら「今日」に出す。
    public static let noticeDays = 7

    public var id: String
    /// 選んだフォルダのブックマーク。
    public var bookmark: Data
    public var folder: String
    public var last: ExportFile
    /// 直近の失敗の理由。書けたら消す。
    public var failure: String?

    public init(id: String, bookmark: Data, folder: String, last: ExportFile, failure: String? = nil) {
        self.id = id
        self.bookmark = bookmark
        self.folder = folder
        self.last = last
        self.failure = failure
    }

    public static func newID() -> String { UUID().uuidString.prefix(8).lowercased() }

    public func isDue(on today: LocalDay) -> Bool { last.day != today }

    public func needsAttention(on today: LocalDay) -> Bool {
        guard failure != nil, let limit = last.day.adding(days: Self.noticeDays) else { return false }
        return limit <= today
    }
}
