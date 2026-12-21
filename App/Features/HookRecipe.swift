import Foundation
import HookHackCore

nonisolated enum HookRecipe: String, CaseIterable, Hashable {
    case manual, widget, control, siri, time, live
    case appOpened, grayscale, chargeElsewhere, charger, arrival, nfc, alarm, focus, bluetooth, workout, incoming
    case screenTime, nativeSensors

    var source: HookSource? {
        switch self {
        case .manual: .manual
        case .widget: .widget
        case .control: .control
        case .time: .notification
        case .live: .liveActivity
        case .chargeElsewhere, .screenTime, .nativeSensors: nil
        case .siri, .appOpened, .grayscale, .charger, .arrival, .nfc, .alarm, .focus, .bluetooth, .workout, .incoming:
            .shortcut
        }
    }

    var title: String {
        switch self {
        case .manual: "アプリの中"
        case .widget: "ホーム画面とロック画面"
        case .control: "コントロールセンター・アクションボタン"
        case .siri: "Siri・Spotlight・ショートカット"
        case .time: "時刻の知らせ"
        case .live: "実行中の儀式"
        case .appOpened: "動画やSNSを開いた"
        case .grayscale: "開いたら画面を白黒にする"
        case .chargeElsewhere: "寝る前は充電場所を移す"
        case .charger: "寝る前に充電した"
        case .arrival: "帰宅した、職場に着いた"
        case .nfc: "タグにかざした"
        case .alarm: "アラームを止めた、起きた"
        case .focus: "集中モードを切り替えた"
        case .bluetooth: "イヤホンをつないだ、車に乗った"
        case .workout: "運動を終えた"
        case .incoming: "特定の通知が届いた"
        case .screenTime: "選んだアプリの制限"
        case .nativeSensors: "アプリ内の場所・NFC"
        }
    }

    var condition: String? {
        switch self {
        case .appOpened: "「アプリ」で対象を選び、開いたときを条件にする"
        case .charger: "「充電器」で「接続されている」を選ぶ"
        case .arrival: "「到着」か「出発」で場所を選ぶ"
        case .nfc: "「NFC」でタグを読み取る"
        case .alarm: "「アラーム」か「睡眠」でタイミングを選ぶ"
        case .focus: "対象の集中モードと切り替わるタイミングを選ぶ"
        case .bluetooth: "「Bluetooth」か「CarPlay」で接続先を選ぶ"
        case .workout: "「Apple Watchワークアウト」で終了時を選ぶ"
        case .incoming: "「通知」で対象を選ぶ（iOS 27以降）"
        case .manual, .widget, .control, .siri, .time, .live, .grayscale, .chargeElsewhere, .screenTime, .nativeSensors:
            nil
        }
    }

    func availability(for plan: Plan) -> String? {
        switch self {
        case .screenTime: return "次の版で対応予定。Screen Timeの許可が必要です。"
        case .nativeSensors: return "次の版で対応予定。場所やタグはShortcutsの出来事でもつなげられます。"
        case .live where plan.kind != .ritual: return "儀式の計画で使えます。"
        case .time where plan.content.cue.kind != .time: return "きっかけが「時刻」の計画で使えます。"
        case .grayscale where !plan.content.strategies.contains(.friction):
            return "使う方法に「手に取りにくくする」を選んだ計画で使えます。"
        case .incoming:
            if #available(iOS 27.0, *) { return nil }
            return "通知を条件にするにはiOS 27以降が必要です。"
        case .manual, .widget, .control, .siri, .time, .live, .appOpened, .grayscale, .chargeElsewhere,
             .charger, .arrival, .nfc, .alarm, .focus, .bluetooth, .workout:
            return nil
        }
    }

    func steps(for plan: Plan) -> [String] {
        let action: String
        switch plan.kind {
        case .build: action = "機会を記録"
        case .replace: action = "1拍おく"
        case .ritual: action = "儀式を始める"
        }
        if let condition {
            return ["Shortcutsで「オートメーション」を開く", condition,
                    "フックハックの「\(action)」を追加する", "計画に「\(plan.content.title)」を選ぶ"]
        }
        switch self {
        case .manual: return ["フックハックの「今日」を開く", "「\(plan.content.title)」から記録する"]
        case .widget: return ["ホーム画面またはロック画面の編集を開く", "フックハックのウィジェットを追加する",
                              "ホーム画面には、今日まだ始めていない計画が自動で表示される"]
        case .control: return ["コントロールセンターの編集、または設定の「アクションボタン」を開く",
                               "フックハックの「\(plan.kind == .replace ? "1拍おく" : "機会を記録")」と計画を選ぶ"]
        case .siri: return ["Shortcutsでフックハックの操作を探す", "「\(action)」の計画を選んで保存する",
                            "Siriに名前を伝えるか、Spotlightで探す"]
        case .time: return ["計画の編集で、きっかけの種類を「時刻」にして時刻を入力する",
                            "通知で知らせるなら「毎回」か「間引く」を選び、通知を許可する",
                            "アラームで鳴らすなら「毎回」を選び、「アラームで鳴らす」をオンにしてアラームを許可する"]
        case .live: return ["儀式を始める", "ロック画面で今の手順と残り時間を見る"]
        case .grayscale:
            return [
                "設定の「アクセシビリティ」→「画面表示とテキストサイズ」→「カラーフィルタ」で「グレイスケール」を選び、カラーフィルタはオフに戻しておく",
                "Shortcutsの「オートメーション」で「アプリ」を選び、対象のアプリを「開いている」ときにする",
                "操作に「カラーフィルタを設定」を足してオンにし、続けてフックハックの「1拍おく」を足して、計画に「\(plan.content.title)」を選ぶ",
                "同じ形で、対象のアプリを「閉じている」ときに「カラーフィルタを設定」をオフにするオートメーションを作る"
            ]
        case .chargeElsewhere:
            return [
                "充電器を、寝る場所から手の届かない所に置く",
                "計画の編集で、環境の準備に置き場所を書いておく",
                "寝る前に充電したときに「1拍おく」を開くなら、「寝る前に充電した」のレシピも使う"
            ]
        default: return []
        }
    }

    var stop: String {
        if condition != nil { return "Shortcutsでこのオートメーションを開き、無効にする。" }
        switch self {
        case .manual: return "記録したいときだけ「今日」から開く。"
        case .widget: return "画面の編集からウィジェットを取り除く。"
        case .control: return "コントロールを取り除くか、アクションボタンの割り当てを変える。"
        case .siri: return "Shortcutsで作成したショートカットを削除する。"
        case .time: return "計画の編集で「時刻の知らせ」を「オフ」にする。"
        case .live: return "儀式を終えるか、設定でライブアクティビティをオフにする。"
        case .grayscale: return "2つのオートメーションを削除し、カラーフィルタをオフにする。"
        case .chargeElsewhere: return "充電器を元の場所に戻す。"
        default: return ""
        }
    }

    static func ordered(for kind: PlanKind) -> [Self] {
        let replaceOnly: [Self] = [.grayscale, .chargeElsewhere]
        let first: [Self]
        switch kind {
        case .build: first = [.manual, .nfc, .arrival, .widget, .focus, .bluetooth, .workout]
        case .replace: first = [.appOpened] + replaceOnly + [.control, .manual, .incoming]
        case .ritual: first = [.charger, .alarm, .live, .time, .focus]
        }
        return first + allCases.filter { !first.contains($0) && !replaceOnly.contains($0) }
    }
}

nonisolated struct RecipeSelection: Hashable {
    let recipe: HookRecipe
    var bindingID: String? = nil
}
