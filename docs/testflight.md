# iPhone に入れる（TestFlight）

2026-12-15 に、最初のビルド（0.1.0、ビルド番号 1）を TestFlight へ送り、内部テストに配った。Mac は使っていない。ここには、実際に通した手順、その結果、仕組みを書く。実機での確認は、まだ結果が無い（末尾の表）。

## 通した手順

Apple Developer Program に登録済みで、Codemagic に配布用の証明書と App Store Connect API の鍵を登録してある状態から始めた。操作はすべてブラウザで行った。

1. Apple の Certificates, Identifiers & Profiles で、App Group を1つ作る。Identifier の欄は先頭の `group.` を自動で付けるので、その後ろだけを入力する。
2. 同じ場所で App ID を2つ作る。本体用と、本体の ID に `.widgets` を足した拡張用。どちらも App Groups を有効にし、1 のグループを割り当てる。新規登録の画面は、直前に見ていた種類（App Groups など）を選んだ状態で開くので、App IDs を選び直す。
3. App Store 用のプロビジョニングプロファイルを2つ作る。本体用と拡張用。証明書は、Codemagic に登録してある配布用の証明書と同じものを選ぶ。別の証明書を選ぶと、スクリプトが署名の前に止まる。プロファイルのファイルは手元にダウンロードしなくてよい。
4. App Store Connect でアプリを登録する。プラットフォーム（iOS）、名前、プライマリ言語、バンドル ID、SKU を決める。バンドル ID はビルドを一度送ると変えられない。
5. Codemagic にアプリを追加する。このリポジトリの URL を指定し、`codemagic.yaml` を読ませる。
6. Codemagic の Code signing identities → iOS provisioning profiles → Fetch profiles で、3 のプロファイルを取り込む。参照名は `hookhack_app_store_app` と `hookhack_app_store_widgets` にする。
7. `signed-archive` を1回実行する。記録の最後に `IPA を検査した: …` が出れば、署名、書き出し、検査が通っている。
8. `testflight` を1回実行する。記録に `送信ツール: … 認証が通り、アプリは登録済み` と `送信が終わった。Apple の処理が済むと TestFlight に出る` が出る。
9. App Store Connect の TestFlight でビルドが「テスト準備完了」になったら、内部テストのグループを作り、ビルドとテスターを入れる。自動配信を付けるかどうかは、グループを作るときにしか決められない。付けなければ、ビルドを送るたびに手でグループへ入れる。
10. テスターの iPhone で TestFlight アプリを開き、インストールする。

7 と 8 を始めるときの入力は「仕組み」の表にある。

## 最初の実行の結果

2026-12-15 に、コミット `3989206` を Codemagic の Mac mini M2、Xcode 27.2（27B52）で実行した。

| | `signed-archive` | `testflight` |
|---|---|---|
| 順番待ち | 約 63 分 | 約 7 分 |
| 実行 | 1 分 39 秒 | 5 分 8 秒（うち送信 2 分 34 秒） |
| IPA | 2,658,058 バイト | 2,658,053 バイト |
| 結果 | 検査に合格 | 検証と送信がどちらもエラーなしで終了 |

- 送信ツールは codemagic-cli-tools 0.73.2。
- 送信の2〜3分後には、App Store Connect にビルドが「テスト準備完了」で出ていた。輸出コンプライアンスの質問は出なかった。
- 内部テストのグループに入れると、ビルドは「テスト中」、テスターは「招待済み」になった。
- Codemagic の無料枠（月 500 分）の消費は、2回の実行で 7 分。順番待ちの時間は数えられない。

## Codemagic で動かして分かったこと

- `environment.ios_signing` を書くと、スクリプトの前に Codemagic がキーチェーンを用意して証明書を入れる。`keychain` の手順は書かなくてよい。この段の記録に `security: SecKeychainItemImport: Unable to decode the provided data.` が1行出るが、続けて取り込みに成功する。
- プロファイルはビルド機に保存され、`environment_variable` に書いた名前の変数に、そのパスが入る。
- 証明書の参照名と integration の名前は、入力の式（`${{ inputs.certificate }}` など）で渡せる。
- integration が渡す `APP_STORE_CONNECT_PRIVATE_KEY` の値は `@file:<パス>` の形だった。鍵の本文は入っていない（同じ integration を使った別の実行で確かめた）。送信ツールに引数を付けず、環境変数から読ませれば、ツールがそのファイルを読む。`--private-key @env:APP_STORE_CONNECT_PRIVATE_KEY` のように別の変数を経由させると、その先の `@file:` は解かれない（ツールのソースで確かめた）。
- `app-store-connect` は、どのコマンドでも標準エラーに `CryptographyDeprecationWarning` を2件出す。版は `--version` の標準出力の最後の行に出る（`app-store-connect 0.73.2`。ツールのソースで確かめた）。
- `app-store-connect publish` は、`--testflight` も `--beta-group` も付けなければ、検証と送信だけで終わる。Apple の処理は待たない。
- 無料枠では、ビルド機が空くまで順番を待つ。待ち時間は2回の実行で大きく違った。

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
- 送信ツール（codemagic-cli-tools の `app-store-connect`）が 0.70.1 以上である。これより古い版は、Xcode 27 で成功した送信を失敗と報告する。版は `--version` の標準出力の最後の行だけから読む。開発版の印が付いた版（`0.70.1.dev` など）では送らない
- 読み取りだけの問い合わせで、認証が通ることと、このバンドル ID のアプリが App Store Connect に登録済みであることを確かめる。この確認はアーカイブの前にも一度行う
- 送信ツールには、認証の3つと実行に要る環境変数だけを渡す。ツールは `APP_STORE_CONNECT_` で始まる変数から既定値を読むので、送信の省略や審査への提出が紛れ込まないようにする
- ワークフローの上限（120 分）までに、送信の制限時間（15 分）と記録の余裕を残せないときは、送信を始めない
- 送る前に `upload.json` を作る。送信が失敗したか時間切れになったら「結果は不明」と記録して止まり、自動では送り直さない。App Store Connect でビルドの有無を確かめてから次を決める

書き出しは社内テスト専用（`testFlightInternalTestingOnly`）にしてある。このビルドは外部テストにも App Store にも出せない。

## CI で確かめてあること

`ci.yml` が push のたびに次を確かめる。

- `Core (Linux)`: スクリプトの単体テスト。プロファイルの読み取り、検査の合否、送信の条件を、偽のプロファイルと偽の送信ツールで確かめる
- `iOS (実機向け Release)`: `signed_build.py rehearsal`。署名なしで同じアーカイブの道筋を進み、`Info.plist` などの検査をかける

署名、書き出し、送信は CI では動かない。Codemagic でだけ動く。

## Apple の側で用意するもの

| 用意するもの | 場所 | 補足 |
|---|---|---|
| App Group を1つ | Certificates, Identifiers & Profiles | 先に作る |
| App ID を2つ（本体、拡張） | 同じ | 両方で App Groups を有効にし、同じグループを割り当てる |
| 配布用の証明書 | 同じ | チームに既にあるものを使える |
| App Store 用のプロビジョニングプロファイルを2つ | 同じ | 本体用と拡張用。App Group を割り当てたあとに作る |
| アプリの登録 | App Store Connect | 名前、バンドル ID、SKU |
| App Store Connect API の鍵 | ユーザとアクセス → 統合 | 送信に使う。鍵の権限はアカウント内の全アプリに及ぶ |
| 内部テストのグループ | App Store Connect の TestFlight | ビルドとテスターを入れる |

## Codemagic の側で用意するもの

| 用意するもの | 補足 |
|---|---|
| アプリの追加 | このリポジトリを指定する。`codemagic.yaml` を読ませる |
| プロファイル2つ | 参照名は `hookhack_app_store_app` と `hookhack_app_store_widgets` |
| 配布用の証明書 | 秘密鍵つきで登録する。参照名は始めるときに入力する |
| App Store Connect API の鍵 | Developer Portal の integration として登録する。名前は始めるときに入力する |

## 次のビルドを送るとき

- `build_number` を、その版でまだ送っていない番号にする。同じ版の同じ番号は、Apple が受け付けない。
- 署名に関わるもの（プロファイル、証明書、`project.yml` の署名の設定）を変えたあとは、先に `signed-archive` を実行する。
- 送信が失敗したか時間切れになったら、送り直す前に App Store Connect でビルドの有無を確かめる。
- 自動配信を付けていないグループには、新しいビルドを手で入れる。
- TestFlight のビルドは、送ってから 90 日で期限が切れる。

## 入れたあとに実機で確かめること

シミュレータと CI では確かめられないもの。2026-12-15 の時点で、どれもまだ確かめていない。

| 確かめること | 結果 |
|---|---|
| 本体で作った計画が、ホーム画面とロック画面のウィジェットに出る。出れば、本体と拡張が同じ共有フォルダを読めている | 未確認 |
| 通知が予定の時刻に届き、「始めた」「あとで」「今日はしない」を通知から選べる | 未確認 |
| コントロールセンターのコントロール、アクションボタン | 未確認 |
| 儀式の実行中に Live Activity と Dynamic Island が出て、手順が進むと表示が変わる | 未確認 |
| Shortcuts のオートメーション（NFC タグ、到着、集中モード、充電器など）から「機会を記録」が動く | 未確認 |
| 記録した瞬間の触覚、屋外での文字とガラスの見え方 | 未確認 |
| アプリを閉じた直後に記録や通知の予約が走っても、アプリが強制終了されない。共有フォルダのファイルに鍵をかけたまま中断すると、iOS はそのアプリを終了させる | 未確認 |
