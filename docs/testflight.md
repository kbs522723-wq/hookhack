# iPhone に入れる（TestFlight）

2026-12-14 の時点で、署名したビルドはまだ作っていない。ここには、用意した仕組みと、Apple と Codemagic の側で要るものを書く。最初の1回が済んだら、実際の手順と結果に合わせて書き直す。

## 仕組み

署名するビルドは Codemagic の macOS 環境で作る。GitHub Actions は使わない。公開リポジトリでは実行の記録も公開され、署名の出力に氏名とチームが入るため。

`codemagic.yaml` に、手動で始めるワークフローが2つある。

| ワークフロー | すること |
|---|---|
| `signed-archive` | 署名してアーカイブし、IPA に書き出して検査する。送らない |
| `testflight` | 同じことをしてから、検査した IPA を1回だけ送る |

どちらも中身は `scripts/release/signed_build.py`。チーム、バンドル ID、App Group は、リポジトリにも Codemagic の変数にも置かない。登録したプロビジョニングプロファイルから読み取り、ビルドのときにだけ `xcodebuild` へ渡す。ウィジェット拡張のバンドル ID は、本体の ID に `.widgets` を足したもの。

始めるときに入力するもの。

| 入力 | 中身 |
|---|---|
| `approval` | 既定は `not-approved` で、そのままだと最初の段で止まる。`archive-only` か `archive-and-upload` を選ぶ |
| `approved_commit` | 中身を確かめたコミットの SHA（40 桁）。取り出されたコミットと違えば止まる |
| `build_number` | ビルド番号。同じ版でまだ送っていない番号にする |
| `certificate` | Codemagic に登録した配布用証明書の参照名 |
| `bundle_id` | 本体のバンドル ID。プロファイルから読み取った ID と違えば止まる |
| `api_key_name` | Codemagic に登録した App Store Connect API の鍵の名前（`testflight` だけ） |

識別子をプロファイルから読むので、プロファイルを取り違えると別のアプリとして署名される。`bundle_id` の入力は、その取り違えを止めるためにある。

## スクリプトが確かめること

署名の前。

- プロファイルが App Store 用である（端末の限定が無い、`get-task-allow` が false、`beta-reports-active` が true、期限まで1日より長い）
- 拡張用のプロファイルの ID が、本体の ID に `.widgets` を足したものである。チームと App Group が両方で同じ
- プロファイルから読み取ったバンドル ID が、入力した `bundle_id` と同じ
- 両方のプロファイルに入っている証明書と一致する署名 ID が、キーチェーンにちょうど1つある

書き出した IPA。

- 本体と拡張の署名が検証に通る。チーム、証明書、埋め込まれたプロファイル、権限（`application-identifier`、App Group、`get-task-allow`、`beta-reports-active`）が期待どおり
- `Info.plist` の ID、版、ビルド番号、対応端末（iPhone だけ）、対象（実機）、最低対応（iOS 26.0）、App Group、アイコンの名前、Live Activity の設定、暗号の申告（`ITSAppUsesNonExemptEncryption` が false）
- 本体と拡張の実行ファイルが、実機向けの arm64 である（実行ファイルの先頭にある対象の種類を読む。シミュレータ向けも arm64 なので、CPU の種類だけでは見分けられない）
- 本体と拡張の `PrivacyInfo.xcprivacy` が、リポジトリの `Shared/PrivacyInfo.xcprivacy` と同じ中身である

検査は成果物の置き場所の外で進め、通った IPA だけを置き場所へ移す。結果は `verification.json` に残る（IPA の SHA-256 を含む）。

送るとき。

- 承認の入力が `archive-and-upload` である
- 検査の記録が、同じ実行の中で送るために作られたものである。コミット、ビルド番号、バンドル ID、IPA の SHA-256 が合う。実行の見分けには Codemagic の実行の ID を使うので、送信は Codemagic の中でだけ動く
- 送信ツール（codemagic-cli-tools の `app-store-connect`）が 0.70.1 以上である。これより古い版は、Xcode 27 で成功した送信を失敗と報告する
- 読み取りだけの問い合わせで、認証が通ることと、このバンドル ID のアプリが App Store Connect に登録済みであることを確かめる。この確認は、アーカイブの前にも一度通す
- 送信ツールには、認証の3つと実行に要る環境変数だけを渡す。ツールは `APP_STORE_CONNECT_` で始まる変数から既定値を読むので、送信の省略や審査への提出が紛れ込まないようにする
- ワークフローの上限（120 分）までに、送信の制限時間（15 分）と記録の余裕を残せないときは、送信を始めない
- 送る前に `upload.json` を作る。送信が失敗したか時間切れになったら「結果は不明」と記録して止まり、自動では送り直さない。App Store Connect でビルドの有無を確かめてから次を決める

書き出しは社内テスト専用（`testFlightInternalTestingOnly`）にしてある。このビルドは外部テストにも App Store にも出せない。

## CI で確かめてあること

`ci.yml` が push のたびに次を確かめる。

- `Core (Linux)`: スクリプトの単体テスト。プロファイルの読み取り、検査の合否、送信の条件を、偽のプロファイルと偽の送信ツールで通す
- `iOS (実機向け Release)`: `signed_build.py rehearsal`。署名なしで同じアーカイブの道筋を通し、`Info.plist` などの検査をかける

署名、書き出し、送信は CI では動かない。Codemagic で初めて動く。

## Apple の側で用意するもの

| 用意するもの | 場所 | 補足 |
|---|---|---|
| App Group を1つ | Certificates, Identifiers & Profiles | 先に作る |
| App ID を2つ（本体、拡張） | 同じ | 両方で App Groups を有効にし、同じグループを割り当てる |
| 配布用の証明書 | 同じ | チームに既にあるものを使える |
| App Store 用のプロビジョニングプロファイルを2つ | 同じ | 本体用と拡張用。App Group を割り当てたあとに作る |
| アプリの登録 | App Store Connect | 名前、バンドル ID、SKU |
| App Store Connect API の鍵 | ユーザとアクセス → 統合 | 送信に使う。鍵の権限はアカウント内の全アプリに及ぶ |

## Codemagic の側で用意するもの

| 用意するもの | 補足 |
|---|---|
| アプリの追加 | このリポジトリを指定する。`codemagic.yaml` を読ませる |
| プロファイル2つ | 参照名は `hookhack_app_store_app` と `hookhack_app_store_widgets` |
| 配布用の証明書 | 秘密鍵つきで登録する。参照名は始めるときに入力する |
| App Store Connect API の鍵 | Developer Portal の integration として登録する。名前は始めるときに入力する |

## 入れたあとに実機で確かめること

シミュレータと CI では確かめられないもの。

- 本体で作った計画が、ホーム画面とロック画面のウィジェットに出る。出れば、本体と拡張が同じ共有フォルダを読めている
- 通知が予定の時刻に届き、「始めた」「あとで」「今日はしない」を通知から選べる
- コントロールセンターのコントロール、アクションボタン
- 儀式の実行中に Live Activity と Dynamic Island が出て、手順が進むと表示が変わる
- Shortcuts のオートメーション（NFC タグ、到着、集中モード、充電器など）から「機会を記録」が動く
- 記録した瞬間の触覚、屋外での文字とガラスの見え方
- アプリを閉じた直後に記録や通知の予約が走っても、アプリが強制終了されない。共有フォルダのファイルに鍵をかけたまま中断すると、iOS はそのアプリを終了させる
