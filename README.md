# TorqueController

トラックパッドだけでキーボード操作を完結させる、Mac専用のスクリーンキーボード。日本語のフリック入力と、同心円で候補を選ぶかな漢字変換を持つ。仕様は [DESIGN.md](DESIGN.md) を参照。

## ビルドと起動

署名には、ログインキーチェーンの Developer ID Application の証明書を使う(Apple Developer Program の登録が要る)。開発用のビルドも配布用と同じ証明書で、Hardened Runtime とタイムスタンプ付きで署名する。証明書が変わるとアクセシビリティの許可が外れるため。キーチェーンに Developer ID Application が複数あるときは、環境変数 `TORQUE_SIGN_IDENTITY` で名前を指定する。

初回と、辞書を更新するときだけ、辞書データを取得してバイナリにする。元データは git に含めない。

```bash
scripts/fetch-dictionary.sh
```

```bash
scripts/build-dictionary.sh
```

ビルドして起動する。実行ファイルは Apple シリコンと Intel の両方を含む Universal にする。

```bash
scripts/build-app.sh
```

```bash
open .build/app/TorqueController.app
```

初回の起動時に、システム設定の「プライバシーとセキュリティ > アクセシビリティ」で TorqueController を許可する。

## 配布用の .dmg

配布する .dmg を作り、Apple の公証に出す。ビルドと署名もこの中で行う。渡す前に、[App/Info.plist](App/Info.plist) の CFBundleVersion を上げる。

公証の認証情報は、キーチェーンのプロファイル `torque-notary` から読む。初回だけ登録する(Apple ID、チーム ID、App 用パスワードを聞かれる)。

```bash
xcrun notarytool store-credentials torque-notary
```

```bash
scripts/build-dmg.sh
```

`.build/TorqueController-0.3.dmg` ができる。先に .app を公証に出してチケットを貼り(staple)、その .app で .dmg を作って署名し、.dmg も公証に出してチケットを貼る。.dmg の中の .app にもチケットが付くようにするため、公証は2回になる(待ち時間は数分から数十分)。最後に spctl で受け入れられることを確かめる。公証に通らなければ、ログを `.build/notary/` に取得して止まる。中身は TorqueController.app、アプリケーションフォルダへのリンク、受け取った人向けの案内([App/ReadMe-ja.html](App/ReadMe-ja.html) から作る)。macOS 15 以降の Mac(Apple シリコンと Intel)で動く。

GitHub の Releases には、版を問わず `TorqueController.dmg` の名前で添付する(紹介ページが `/releases/latest/download/TorqueController.dmg` を指している)。

アイコンの元データは [App/AppIcon.svg](App/AppIcon.svg) と [App/MenuBarIcon.svg](App/MenuBarIcon.svg) で、`scripts/build-icons.sh` が書き出す(build-app.sh から呼ぶ)。追加のインストールは要らない。

## 使い方

- **コンパクトパネル**: 常に表示する。Esc、修飾キー、十字キーと、QWERTYパネルとフリックパネルの切替キーがある。
- **フリックパネル**: 文字入力欄にフォーカスすると出る。キーを押してドラッグし、離した方向の文字を入力する。
- **変換**: 未確定のかながあるときに変換キーを押すと、候補が同心円で出る。クリックで選び、全て選ぶか送信キーで送る。
- **ショートカット**: 修飾キーをクリックして QWERTYパネルのキーを押すか、修飾キーからドラッグして同心円で選ぶ。一覧は設定の「ショートカット」で追加、削除、並べ替えする。
- **修飾キー付きのクリック**: コンパクトパネルの修飾キーを選んでから、画面のどこかをクリック、ドラッグ、スクロールすると、修飾キーを押しながらの操作として届く(例: ⇧ を選んでクリックすると ⇧+クリック)。使い終えると選択は外れる。固定した修飾キーは外すまで全ての操作に乗る。
- **全パネルのオン/オフ**: 画面の右下の隅に 0.5 秒カーソルを置く(隅と時間は設定で変える)。
- **移動、不透明度、倍率**: 各パネルの六点の持ち手をドラッグして動かす。クリックすると、そのパネルの不透明度と倍率を選ぶメニューが開く。

- **設定**: メニューバーのアイコンか、パネルの右クリックで開くメニューから「設定…」を選ぶ。タブは一般(四隅、ログイン時に起動)、パネル(不透明度、倍率、波紋、画面内に収める、位置)、フリック(自動で表示・隠す、Electron アプリ、候補の左右反転)、ショートカット、学習(件数と消去)。

メニューには、全パネルを隠す/表示、波紋、設定…、終了だけを置く。アクセシビリティが未許可の間は、メニューバーのアイコンが三角の警告の記号になる。

すでに動いているときにもう1つ起動すると、新しい方はパネルを出さずに終了する。

## 変換エンジンの確認

読みを渡すと、列ごとの候補とスコアの内訳を表示する。辞書を作ったあとに使える。

```bash
.build/release/torque-cli こんばんには
```

## テスト

```bash
swift test
```

## 使う権限

- アクセシビリティ: 対象アプリへキー入力を送る、フォーカスしている要素を調べる、Electron アプリに入力欄を出してもらう属性を設定する、ために使う。

## 止め方

通常はメニューバーのアイコンから「TorqueController を終了」を選ぶ。どのパネルの右クリックで開くメニューからも、同じ項目で終了できる(ノッチの裏にアイコンが隠れているときなど)。

メニューが使えないときは、ターミナルから止める。

```bash
pkill -x TorqueController
```

それでも止まらないときは、強制終了する。

```bash
pkill -9 -x TorqueController
```

修飾キーは押して離すまでを一続きで送るので、操作と操作の間に押下中の状態は残らない。

## ライセンス

辞書データは Mozc の dictionary_oss(語彙と接続コストは IPAdic と沖縄辞書に由来)を使う。著作権表示と許諾文は [ThirdParty/Mozc-LICENSE.txt](ThirdParty/Mozc-LICENSE.txt) にある。
