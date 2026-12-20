import Foundation

public struct PlanTemplate: Identifiable, Sendable {
    public let id: String
    private let content: PlanContent

    public var heading: String { content.title }
    public var kind: PlanKind { content.kind }

    public func draft(defaultReminder: ReminderMode) -> PlanContent {
        var draft = content
        draft.reminder = defaultReminder
        // 同じひな形から作った計画どうしで手順の id が重ならないよう、編集画面と同じく入れるたびに振る。
        draft.steps = draft.steps.map {
            RitualStep(id: UUID().uuidString, title: $0.title, seconds: $0.seconds, essential: $0.essential)
        }
        return draft
    }

    public static let all: [PlanTemplate] = [
        PlanTemplate(id: "morningWork", content: PlanContent(
            title: "朝の仕事の入り", kind: .build,
            cue: Cue(kind: .routine, text: "席に着いてパソコンを開いたら"),
            firstAction: "今日いちばん先にやる作業のファイルを開く",
            miniAction: "作業の名前を1行書く",
            fallbackCue: "昼休みから席に戻ったら",
            environment: ["前の日の終わりに、最初に開くファイルを決めておく"]
        )),
        PlanTemplate(id: "heavyReply", content: PlanContent(
            title: "重い返信の1行目", kind: .build,
            cue: Cue(kind: .event, text: "返信しにくいメッセージを開いたら"),
            firstAction: "宛名と1行目だけ書いて、下書きに保存する",
            miniAction: "返す内容を3語だけメモする",
            fallbackCue: "その日の夕方にメールを開いたら"
        )),
        PlanTemplate(id: "returnFromBreak", content: PlanContent(
            title: "休憩から戻る", kind: .ritual,
            cue: Cue(kind: .event, text: "休憩から席に戻ったら"),
            firstAction: "休憩の前に開いていた画面を前に出す",
            miniAction: "次にやることを1行読む",
            fallbackCue: "次の休憩から戻ったら",
            steps: [
                RitualStep(id: "returnFromBreak.drink", title: "飲み物を机に置く", seconds: 30),
                RitualStep(id: "returnFromBreak.screen", title: "休憩の前に開いていた画面を前に出す",
                           seconds: 30, essential: true),
                RitualStep(id: "returnFromBreak.note", title: "次にやることを1行書く", seconds: 60, essential: true)
            ]
        )),
        PlanTemplate(id: "nightSocial", content: PlanContent(
            title: "夜の SNS の置き換え", kind: .replace,
            cue: Cue(kind: .urge, text: "寝る前に SNS を開きたくなったら"),
            firstAction: "本を1ページ開く",
            miniAction: "スマホを机に伏せる",
            oldBehavior: "寝る前に SNS を見続ける",
            relief: "退屈",
            strategies: [.substitute, .friction]
        ))
    ]
}
