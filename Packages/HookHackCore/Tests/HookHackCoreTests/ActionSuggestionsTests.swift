import Testing
import HookHackCore

@Test func suggestionsTrimAndJoinNonemptyLinesBeforeComparing() {
    let result = ActionSuggestions(
        first: ["　 本を開く\n", "\t本を \r\n　\n 手に取る　", "本を 手に取る", "しおりに触れる"],
        mini: ["本を\n手に取る", " 表紙に指を置く ", "表紙に指を置く", "本を開く"],
        currentFirst: " 本を開く ", currentMini: "\nしおりに触れる"
    )
    #expect(result.first == ["本を 手に取る"])
    #expect(result.mini == ["表紙に指を置く"])
}

@Test func suggestionsCountCharactersAfterTrimmingAndKeepThreePerField() {
    let limit = String(repeating: "か\u{3099}", count: 30)
    let result = ActionSuggestions(
        first: [limit + "る", "  \(limit)\n", "表紙を開く", "表紙を開く", "1行読む", "本を持つ"],
        mini: ["", "本に触れる", "本に手を伸ばす", "しおりをつまむ", "表紙に触れる"],
        currentFirst: "1ページ読む", currentMini: nil
    )
    #expect(result.first == [limit, "表紙を開く", "1行読む"])
    #expect(result.mini == ["本に触れる", "本に手を伸ばす", "しおりをつまむ"])
}

@Test func suggestionsCanHaveOnlyOneGroupOrNoUsableActions() {
    let miniOnly = ActionSuggestions(first: [], mini: ["鉛筆に触れる"], currentFirst: "書く", currentMini: nil)
    #expect(!miniOnly.isEmpty)
    #expect(miniOnly.first.isEmpty)
    #expect(miniOnly.mini == ["鉛筆に触れる"])

    let empty = ActionSuggestions(
        first: ["", " \n \t　", "書く", String(repeating: "字", count: 31)],
        mini: ["鉛筆を持つ", "書こう！", "書こう!", "鉛筆を持つ✏️", "1️⃣行書く"],
        currentFirst: "書く", currentMini: "鉛筆を持つ"
    )
    #expect(empty.isEmpty)
}

@Test func suggestionsOmitEncouragementPraiseAndPressure() {
    let result = ActionSuggestions(
        first: ["がんばって", "すごいですね", "本を持つ"],
        mini: ["今すぐ本を持つ", "急いで表紙を開く", "表紙に触れる"],
        currentFirst: "本を開く", currentMini: nil
    )
    #expect(result.first == ["本を持つ"])
    #expect(result.mini == ["表紙に触れる"])
}
