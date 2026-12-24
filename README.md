# フックハック

習慣と儀式のための iOS アプリ。「もし〈きっかけ〉なら、〈最初の一動作〉をする」という計画を作り、機会・着手・実行量を分けて記録する。悪い習慣は、起きる場面を特定して、同じ場面でする別の一動作に置き換える。

- 計画は3種類: 身につける、置き換える、儀式（順番のある手順）
- 記録するもの: その場面があったか、始めたか、量、通知に促されたか、休んだ次の機会に戻れたか
- 作らないもの: 一律の「21日」「66日」の目標、途切れると 0 に戻る連続日数、ポイントやバッジ

仕様は [docs/spec.md](docs/spec.md)、見た目と動きは [docs/design-system.md](docs/design-system.md)、iPhone の外からの入口は [docs/hooks.md](docs/hooks.md)、実機へ入れる手順は [docs/testflight.md](docs/testflight.md)。

## 技術と選んだ理由

| 層 | 採ったもの | 理由 |
|---|---|---|
| 言語と UI | Swift 6、SwiftUI | Liquid Glass の変形と融合をそのまま使える。ウィジェット、コントロール、App Intents、通知を同じ言語と同じ型で書ける。データの競合をコンパイル時に見つけられる |
| 最低対応 | iOS 26.0（ビルドは Xcode 27.2） | Liquid Glass を標準で使える下限。それより前の OS のために別の見た目を保たずに済む |
| 状態管理 | `@Observable` と `@MainActor` | 標準の機能だけで済み、Swift 6 の検査と素直に合う |
| 保存 | OS に入っている SQLite を直接。App Group の共有フォルダ | 本体とウィジェット拡張が別のプロセスから同じ記録を書く。同じ操作が2回届いても1件にする保証を、DB の一意制約で持てる。保存形式の移行を自分で書くので、失敗の原因を読める |
| 動き | SwiftUI 標準（spring、`navigationTransition(.zoom)`、`contentTransition`、`phaseAnimator`、`sensoryFeedback`） | ガラスの変形や数の変化と同じ仕組みで動く。「視差効果を減らす」への切り替えが短い |
| プロジェクト定義 | XcodeGen（`project.yml`） | `.xcodeproj` を置かず、差分を読める1つのファイルから毎回生成する |
| 依存ライブラリ | なし（Apple 標準のみ） | OS や Xcode が上がったときに壊れる箇所が減る |
| テスト | Swift Testing（判定と集計、保存）、XCUITest（画面） | 判定と集計は Linux でも走る。画面は名前を付けたスクリーンショットと録画を残す |
| CI | GitHub Actions（`xcode-27`、`ubuntu-24.04`） | Mac が無くてもビルドと画面の確認ができる。公開リポジトリは標準ランナーが無料 |

採らなかったもの。

- Expo（React Native）、Flutter: ウィジェットと App Intents は結局 Swift を別に書くことになる。Flutter は自前で描画するので標準のガラスを継がない
- SwiftData: 別のプロセスからの更新が画面に届かない、移行が読みにくい、一意制約が CloudKit と両立しない
- TCA、Lottie、外部の UI 部品: 依存が増える割に、この規模では標準の機能で足りる

## 構成

| 場所 | 中身 |
|---|---|
| `project.yml` | Xcode プロジェクトの定義 |
| `Packages/HookHackCore/` | 画面にも保存にも依存しない判定と集計（予定、週の数、所見、儀式の進行、通知の予定） |
| `Packages/HookHackStore/` | SQLite の保存層 |
| `App/` | アプリ本体。`DesignSystem/` に色・ガラス・動き・スケルトン、`Features/` に画面 |
| `Shared/` | 本体と拡張の両方に入れるもの（保存先、App Intents、通知の予約、Live Activity の属性） |
| `Widgets/` | ウィジェット拡張（ホーム画面、ロック画面、コントロール、Live Activity） |
| `UITests/` | 画面のテスト。各画面の通常の表示と骨格を撮る |
| `scripts/ci/` | CI の補助スクリプト |

## 作るのに要るもの

- Xcode 27.2（iOS 27 SDK）。Xcode 26.6 でもビルドでき、iOS 26.5 のシミュレータで主なテストが通る（手動のワークフロー `iOS 26` で確認）
- XcodeGen 2.49.1

```sh
xcodegen generate
open HookHack.xcodeproj
```

識別子は仮の `com.example.HookHack` と `group.com.example.HookHack` を入れてある。配布用のビルドでは、署名に使うプロビジョニングプロファイルから識別子を読み取り、ビルドのときにだけ渡す（[docs/testflight.md](docs/testflight.md)）。手元の Mac から実機へ入れるなら、`project.yml` の `HOOKHACK_BUNDLE_ID` と `HOOKHACK_APP_GROUP` を自分のものに差し替える。

## 確かめ方

`main` へ push すると GitHub Actions が動く。

- `Core (Linux)`: `swift test --package-path Packages/HookHackCore` と、配布用のスクリプトの単体テスト
- `iOS (Simulator)`: シミュレータ向けにビルドし、保存層のテストと画面のテストを実行する。スクリーンショットと録画は成果物 `ios-artifacts` に入る。落ちたテストは1回だけやり直し、失敗した試行は `failed-attempts.txt` に残す
- `iOS (実機向け Release)`: 配布用のビルドと同じスクリプト（`scripts/release/signed_build.py rehearsal`）で、署名なしで実機向けにアーカイブし、配布物の中身を確かめる

文書と、手動でだけ動かすワークフローの変更では CI は動かない。

2026-12-15 に、TestFlight のビルド 0.1.0 (1) を iPhone に入れて実機で確かめた。2026-12-17 に、ビルド 0.1.0 (2) で、あとから足した2点に関する手順を試した。試した手順と結果は [docs/testflight.md](docs/testflight.md) の「入れたあとに実機で確かめること」の最初の2つの表にある。

画面のテストは起動引数で状態を固定する。

| 引数 | 働き |
|---|---|
| `-seed sample` / `-seed empty` | 架空の計画と記録を入れる／何も無い状態にする |
| `-now 2026-12-17T09:41:00+09:00` | 今の時刻を固定する |
| `-skeletonHold`、`-skeletonPhase 0.5` | 骨格のまま止める、光の帯を止める |
| `-stillBackdrop` | 地のゆっくりした動きを止める |
| `-reduceMotion` | 「視差効果を減らす」と同じ動きにする |
| `-pendingRoute scratch` | コントロール「脱線メモ」と同じ入力欄を開く（`-seed sample` または `-seed empty` のときだけ） |
| `-openURL hookhack://record` | ロック画面のウィジェットを押したときと同じ URL を、起動の直後に渡す（`-seed sample` のときだけ） |
| `-fakeSuggestions` | 「もっと小さく」で端末のモデルを呼ばず、決まった案を出す（`-seed sample` のときだけ） |
| `-fakeAlarms authorized` / `-fakeAlarms denied` | 見本でアラームの許可・拒否を試す。実際のアラームは予約しない（`-seed sample` のときだけ） |

## まだ無いもの

- 実機での確認の残り。アクションボタンなど、最初の確認で結果が分かっていない操作がある（[docs/testflight.md](docs/testflight.md) の「入れたあとに実機で確かめること」の表で「未確認」としたもの）
  - 日本語の Siri に「フックハックに脱線メモを預ける」と話すと「何を預けますか？」と聞き返し、返答を保存するか
  - アクションボタンにショートカット「脱線メモを預ける」を割り当てて使えるか
  - コントロールセンターの「脱線メモ」で入力欄にすぐ打てるか。儀式の途中なら、追加したあとに同じ手順へ戻れるか
  - Apple Intelligence 対応機種で、モデルが使えて現在の言語に対応し、最初の一動作を入力したときだけ「もっと小さく」が出るか。非対応機種や設定をオフにした端末では出ないか
  - [もっと小さく](docs/spec.md#もっと小さく)の日本語の案が元の一動作より小さく、短縮版はさらに短い動作になっているか。励ましや評価、急がせる文が混じらないか
- [儀式のライブアクティビティ](docs/spec.md#ライブアクティビティ)は、Face ID で認証したあとにロック画面のままボタンを押せるか、押してから表示が変わるまでにどれくらいかかるかを実機でまだ確認していない
- Screen Time API による制限（配布には Apple への申請と承認が要る）
- AlarmKit のアラーム（[計画の時刻](docs/spec.md#時刻の知らせ)と[休憩の終わり](docs/spec.md#休憩の知らせ)）の[実機での確認](docs/testflight.md#計画の時刻のアラーム)。消音時の音や翌週の繰り返しは未確認
- 位置情報、NFC をアプリの中で扱うこと（初版は Shortcuts のオートメーションからつなぐ）
- [自動の書き出し](docs/spec.md#自動の書き出し)の[実機での確認](docs/testflight.md#自動の書き出し)。iCloud Drive のフォルダに書けるか、再起動のあとも続くかは未確認
- 複数の端末の同期。書き出しと読み込み（JSON）で移す
