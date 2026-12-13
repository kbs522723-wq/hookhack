# iPhone に入れる（TestFlight）

2026-12-13 の時点で、このアプリを TestFlight へ送ったことはまだ無い。ここには、送るために要るものと、確かめてある範囲を書く。署名と送信の手順は、最初の1回を通したあとで実際の手順に書き直す。

## アプリの側で済んでいること

CI のジョブ `iOS (実機向け Release)` が、push のたびに次を確かめる。

- 実機向けの Release 構成で、署名なしのアーカイブができる
- アーカイブの中に本体 `HookHack.app` とウィジェット拡張 `HookHackWidgets.appex` が入っている
- 本体と拡張の両方に `PrivacyInfo.xcprivacy` が入っている（UserDefaults を使う理由の申告）
- `ITSAppUsesNonExemptEncryption` が `false`、対応する端末は iPhone、最低対応は iOS 26.0

アイコンは 1024px で透過なし。通信はしないので、送信先の申告は要らない。

## 識別子を差し替える

公開リポジトリには仮の識別子を置いてある。配布するビルドでは、自分の識別子を外から渡す。

```sh
xcodebuild archive \
  -project HookHack.xcodeproj -scheme HookHack -configuration Release \
  -destination "generic/platform=iOS" \
  HOOKHACK_BUNDLE_ID=<本体のバンドル ID> \
  HOOKHACK_APP_GROUP=<App Group の ID> \
  CURRENT_PROJECT_VERSION=<ビルド番号>
```

ウィジェット拡張のバンドル ID は、本体の ID に `.widgets` を足したものになる。App Group の ID は、本体と拡張の権限ファイルと `Info.plist` の両方へ入る。

## Apple の側で用意するもの

| 用意するもの | 場所 | 補足 |
|---|---|---|
| App ID を2つ（本体、拡張） | Certificates, Identifiers & Profiles | 両方で App Groups を有効にする |
| App Group を1つ | 同じ | 2つの App ID に割り当てる |
| 配布用の証明書 | 同じ | チームに既にあるものを使える |
| App Store 用のプロビジョニングプロファイルを2つ | 同じ | 本体用と拡張用 |
| アプリの登録 | App Store Connect | 名前、バンドル ID、SKU |
| App Store Connect API の鍵 | ユーザとアクセス → 統合 | 送信に使う。鍵の権限はアカウント内の全アプリに及ぶ |

## 署名と送信の経路

2つの経路がある。どちらもこのアプリではまだ通していない。

| 経路 | 向いている場合 | 気をつける点 |
|---|---|---|
| Codemagic などの外部 CI で、証明書とプロファイルを登録して署名する | 証明書とプロファイルを自分で管理したい。実行の記録を非公開にしたい | 無料枠に月ごとの上限がある |
| GitHub Actions で、API の鍵を使って自動で署名する | CI を1か所にまとめたい | 公開リポジトリでは実行の記録も公開される。署名の出力には氏名、チーム、識別子が入るので、記録へ出さない作りにする。自動の署名には、権限の広い鍵が要るという報告がある |

Xcode 27.2 の `xcodebuild -help` で確かめた書き出しの指定は次のとおり。

- `method` は `app-store-connect`（`app-store` は廃止予定の別名）
- `destination` は `export` か `upload`
- `testFlightInternalTestingOnly` を `true` にすると、そのビルドは社内テスト専用になり、外部テストと App Store には出せない
- `signingStyle` は `manual` か `automatic`

## 入れたあとに実機で確かめること

シミュレータと CI では確かめられないもの。

- 通知が予定の時刻に届き、「始めた」「あとで」「今日はしない」を通知から選べる
- ロック画面とホーム画面のウィジェット、コントロールセンターのコントロール、アクションボタン
- 儀式の実行中に Live Activity と Dynamic Island が出て、手順が進むと表示が変わる
- Shortcuts のオートメーション（NFC タグ、到着、集中モード、充電器など）から「機会を記録」が動く
- 記録した瞬間の触覚、屋外での文字とガラスの見え方
- アプリを閉じた直後に記録や通知の予約が走っても、アプリが強制終了されない。共有フォルダのファイルに鍵をかけたまま中断すると、iOS はそのアプリを終了させる
