import Foundation

/// 編集中にだけ使う案。先に出たものを残し、2つの欄の間でも重複を除く。
public struct ActionSuggestions: Equatable, Sendable {
    public let first: [String]
    public let mini: [String]

    public var isEmpty: Bool { first.isEmpty && mini.isEmpty }

    public init(first: [String], mini: [String], currentFirst: String, currentMini: String?) {
        var seen = Set([currentFirst, currentMini ?? ""].compactMap { RitualRun.oneLine($0) })

        func cleaned(_ candidates: [String]) -> [String] {
            var result: [String] = []
            for candidate in candidates {
                guard let line = RitualRun.oneLine(candidate), line.count <= 30, Self.canDisplay(line),
                      seen.insert(line).inserted else { continue }
                result.append(line)
                if result.count == 3 { break }
            }
            return result
        }

        self.first = cleaned(first)
        self.mini = cleaned(mini)
    }

    private static func canDisplay(_ line: String) -> Bool {
        // モデルへの指示に加え、よくある励ましや評価、急かす表現は表示前にも除く。
        let comments = ["頑張", "がんば", "ガンバ", "すごい", "えらい", "偉い", "素晴らし", "すばらし",
                        "さすが", "いいですね", "今すぐ", "急いで"]
        guard !comments.contains(where: { line.contains($0) }) else { return false }
        // 数字単体は残し、キーキャップ付きの数字は絵文字として除く。
        return !line.unicodeScalars.contains { scalar in
            scalar == "!" || scalar == "！" || scalar == "\u{20E3}"
                || (!scalar.isASCII && scalar.properties.isEmoji)
        }
    }
}
