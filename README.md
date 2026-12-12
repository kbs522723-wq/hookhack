# フックハック

習慣と儀式のための iOS アプリ。「この場面が来たら、この一動作をする」という計画を作り、機会・着手・実行量を分けて記録する。

現在は、ビルドと画面確認の経路を通すための最小構成だけがある。

## 構成

| 場所 | 中身 |
|---|---|
| `project.yml` | Xcode プロジェクトの定義。`.xcodeproj` は置かず、XcodeGen で毎回生成する |
| `App/` | アプリ本体（SwiftUI） |
| `Packages/HookHackCore/` | 画面にも保存にも依存しない判定と集計（Linux でもテストできる） |
| `UITests/` | 画面のテスト。スクリーンショットを添付として残す |
| `scripts/ci/` | CI で使う補助スクリプト |
| `.github/workflows/ci.yml` | ビルド、テスト、スクリーンショットと録画の取り出し |

## 作るのに要るもの

- Xcode 27.2（iOS 27 SDK）。最低対応は iOS 26.0
- XcodeGen 2.49.1

```sh
xcodegen generate
open HookHack.xcodeproj
```

識別子は仮の `com.example.HookHack` を入れてある。実機へ入れるときは `HOOKHACK_BUNDLE_ID` と `HOOKHACK_APP_GROUP` を自分のものに差し替える。

## 確かめ方

`main` へ push すると GitHub Actions が動く。

- `Core (Linux)`: `swift test --package-path Packages/HookHackCore`
- `iOS (Simulator)`: シミュレータ向けにビルドし、画面のテストを実行する。スクリーンショットと録画は成果物 `ios-artifacts` に入る
