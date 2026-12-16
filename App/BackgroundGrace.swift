import UIKit

/// アプリが画面から消えても、始めた処理が終わるまで iOS に中断を待ってもらう。
/// 共有フォルダのファイルに鍵をかけたまま中断されると、iOS はアプリを終了させる。
/// 待ってもらえる時間には限りがある。時間切れのあとは、いままでと同じく中断される。
@MainActor
final class BackgroundGrace {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // 時間切れ。ここで返さないと、iOS がアプリを終了させる。
            self?.end()
        }
    }

    func end() {
        guard id != .invalid else { return }
        let finished = id
        id = .invalid
        UIApplication.shared.endBackgroundTask(finished)
    }
}
