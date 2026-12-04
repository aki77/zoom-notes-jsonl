# zoom-notes-jsonl

Zoom の「自分用メモ」に表示される文字起こしを macOS Accessibility (AX) で監視し、会議セッション（自分用メモパネルを開いてから閉じるまで）ごとに1ファイルの JSON Lines として、指定したディレクトリへリアルタイムに追記するだけの常駐ツールです。

発話行（cue）をそのまま出力します。ターン結合・相槌スパニング・無音融合や、話者の自分/自分以外の写像は行いません。話者名は Zoom の表示名がそのまま入ります。Zoom 側が確定後の文字起こしを書き直した場合（音声認識の遅延訂正など）は、同じ `seq` の訂正版レコードを追記します（後述の `revision`）。

## 前提

- macOS 専用。
- **アクセシビリティ権限が必須**です。システム設定 > プライバシーとセキュリティ > アクセシビリティ で、ビルドしたバイナリ（またはそれを起動したターミナル）を許可してください。未許可の場合は起動時にエラーメッセージを表示して終了します（exit code 2）。
- 会議中に一度、Zoom の「自分用メモ」ウィンドウで文字起こしを開いてください。一度検出した後は、ウィンドウを最小化しても読み取りを続けます。一度も開いていない間は検出できません。
  - 環境変数 `ZOOM_NOTES_AUTO_OPEN=1` を付けて起動すると、自分用メモが閉じている間に出る小さな表示の「Expand My Notes」ボタンを押して、ウィンドウを自動で開きます（押し直しは60秒に1回まで。開いたウィンドウは閉じません）。launchd で常駐させる場合は `ZOOM_NOTES_AUTO_OPEN=1 scripts/launch-agent.sh install ~/zoom-transcripts` のように指定します。
- 会議が終わるか、自分用メモを終了すると、そのセッションのファイルが閉じられます。
- 文字起こしの行数が減った状態が 2 秒続いた（別の会議の文字起こしに入れ替わった）ときも、新しいファイルに切り替えます。

## ビルド

```sh
swift build -c release
```

## 実行

出力先は `--out` 引数または環境変数 `ZOOM_NOTES_OUTPUT_DIR` で指定します。どちらも未指定の場合はカレントディレクトリに出力します。

```sh
ZOOM_NOTES_OUTPUT_DIR=~/zoom-transcripts .build/release/zoom-notes-jsonl
# または
.build/release/zoom-notes-jsonl --out ~/zoom-transcripts
```

## 常駐させる（ログイン時に自動起動）

launchd の LaunchAgent として登録すると、ログイン時に自動起動し、異常終了しても再起動します。起動しておけば、Zoom の起動や会議参加を待って、自分用メモパネルを開くたびに新しいファイルを作ります。

```sh
scripts/launch-agent.sh install ~/zoom-transcripts   # ビルドして登録（出力先を変えるときも再実行）
scripts/launch-agent.sh status                       # 稼働状態と直近ログ
scripts/launch-agent.sh uninstall                    # 登録解除
```

- パネル待機中は負荷を抑えるため2秒間隔で確認します（パネル表示中は0.3秒間隔）。そのためファイルの作成は最大2秒遅れますが、その間に表示された行も取りこぼしません。
- 出力先は引数か環境変数 `ZOOM_NOTES_OUTPUT_DIR` で指定します（必須）。plist の `EnvironmentVariables` に書き込まれます。
- 確定待ち秒数を変えたい場合は `ZOOM_NOTES_TAIL_DEBOUNCE_SECONDS=2 scripts/launch-agent.sh install ~/zoom-transcripts` のように指定します。指定せずに `install` し直すと既定値（1.5秒）に戻ります。
- バイナリは `~/Library/Application Support/zoom-notes-jsonl/` にコピーされ、ログは `~/Library/Logs/zoom-notes-jsonl/zoom-notes-jsonl.log` に出ます。ログには発話テキストも含まれます。
- **アクセシビリティ権限はコピーしたバイナリに対して付与してください**（ターミナルへの許可は引き継がれません）。未許可の間は30秒ごとに再起動して許可を求め、許可されれば自動で動き始めます。
- `install` はキーチェーンにあるコード署名用の証明書（Apple Development など）でバイナリに署名します。これによりアクセシビリティの許可が証明書に紐づき、再ビルドして `install` し直しても許可が外れません。証明書は `ZOOM_NOTES_SIGNING_IDENTITY`（証明書名か SHA-1）で指定でき、見つからない場合は ad-hoc 署名になります（その場合は再インストールのたびに許可の付け直しが必要です）。
- 許可したのにダイアログが出続ける場合は、アクセシビリティの一覧に古い `zoom-notes-jsonl` が残っています。「−」で削除してから許可し直してください。

## 出力

会議セッション（自分用メモパネルの検出〜クローズ）ごとに、セッション開始時刻を元にしたファイル名で JSON Lines ファイルが作成されます。

```
2026-07-02T113105-transcript.jsonl
```

各行は1発話（cue）を表す JSON オブジェクトです。

```json
{"speaker":"山田太郎","text":"今日は。","start":1751433065.12,"end":1751433065.12,"seq":1,"revision":1}
```

- `speaker`: Zoom の表示名（自分/自分以外の判定はしません）
- `text`: 発話テキスト
- `start` / `end`: 検出時の epoch 秒（同値になります）
- `seq`: セッション内の通し番号
- `revision`: 訂正版番号（1 始まり）。Zoom 側が確定後に文字起こしを書き直した場合、同じ `seq` を持つ行が `revision` を上げて追記されます。**読み出す際は同一 `seq` の中で `revision` が最大の行を最新の内容として採用してください。**

進捗・状態（`waiting_panel` / `active` / `panel_closed` 等）は標準エラー出力にのみログされ、JSONL ファイルには混ざりません。

## デバッグ用ツール

`ax-dump` は Zoom の AX ツリーを調査するための補助ツールです。Zoom 側の AX 構造が変わった場合の調査に使えます。

```sh
swift run ax-dump               # 全ウィンドウの AX ツリーをダンプ
swift run ax-dump --watch       # 1秒ごとにテキスト要素の差分を表示
swift run ax-dump --text-only   # テキスト要素のみ列挙
swift run ax-dump --find-notes  # 「自分用メモ」ウィンドウを全プロセス横断で探索
swift run ax-dump --dump-notes  # 「自分用メモ」ウィンドウの構造をダンプ
```

## 再生スクリプト

`scripts/replay.py` は過去の出力 JSONL をリアルタイム追記のように `./replay/live.jsonl` へ再生します。出力を tail して処理するツールの開発・テスト用です（Python 3、標準ライブラリのみ）。

```sh
scripts/replay.py ~/zoom-transcripts/xxx-transcript.jsonl                 # 等倍で再生
scripts/replay.py xxx-transcript.jsonl --speed 10 --start 12:30           # 10倍速、12分30秒地点から
scripts/replay.py xxx-transcript.jsonl --dedupe --partial-prob 0.3        # 重複除去＋途中書きを混ぜる
```

| オプション | 説明 |
|---|---|
| `--out PATH` | 出力先（既定 `./replay/live.jsonl`、開始時に truncate） |
| `--speed N` | 再生速度の倍率（既定 1.0） |
| `--start POS` | 開始位置。分（`10`、`2.5`）または `mm:ss`。それより前の行は起動時に一括書き出し |
| `--partial-prob P` | 1行を2回の write に分割する確率（既定 0） |
| `--partial-delay SEC` | 分割 write の間の待ち秒（既定 0.05、speed 非適用） |
| `--seed N` | 乱数シード（再現用） |
| `--dedupe` | `revision==1` で出力済みの (speaker, text) の行をスキップ |
