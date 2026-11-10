# FX Analyzer Collector v2

5分ごと、相談時の更新要求、手動ボタンで差分をファイル出力するMT4用EAです。
HTTP・AI呼び出し・売買注文は行いません。

## 導入

1. ソースsrc/FxAnalyzerCollector.mq4をコンパイルするか、下記のコンパイル済みEX4を使用します。
2. MT4の「ファイル→データフォルダを開く」からMQL4/ExpertsへEX4をコピー。
3. 対象のチャートに設置し、SourceId/ChartKey、ブローカーUTC時差、SMA適用価格を設定。
4. ../mcp-server/README.mdに従いファイル収集サービスを起動。
5. EAログのFILE_COMMONパスとサービスのbridge_rootを一致させ、デモ環境で時刻・SMAを照合。

WebRequestの許可リストやHTTPトークンは不要です。
6時間足の価格は1つのEAで取得できますが、オブジェクトは設置したメインチャートのものだけを取得します。
別のチャートに引いたラインも集める場合は、別ChartKeyのEAを設置します。
1チャートに複数EAは置けないため、既存の売買EAを置き換えないよう設置先を選んでください。

## ビルド

```powershell
.\build.ps1 -MetaEditor 'C:\Program Files (x86)\MetaTrader 4\metaeditor.exe'
```

エラー・警告0件でコンパイルしたものだけを出力します。
Windowsがプロジェクトへのコピーを拒否する場合、スクリプトに表示される一時フォルダのEX4を使えます。
今回の出力:

```text
C:\Users\<user>\AppData\Local\Temp\fx-analyzer-build-5a9dd6be938945f4a15fd4e46d494859\FxAnalyzerCollector.ex4
```

一時ファイルが消えた場合はソースから再ビルドできます。チャートへの自動設置はしていません。

## 入力

| 入力 | 意味 |
|---|---|
| InpSourceId | MT4環境の固定ID。既定mt4-local。端末ごとに別名 |
| InpChartKey | 固定チャートID。既定chart-1。チャートごとに別名 |
| InpBrokerUtcOffsetMinutes | ブローカー時刻－UTCの分数。必須。UTC+2なら120 |
| InpOffsetSchedule | 夏時間などの変更履歴。下記参照 |
| InpSmaAppliedPrice | SMA適用価格。既定PRICE_CLOSE。表示中のSMAと合わせる |
| InpClosedBarsPerTimeframe | 初回確定足数。既定100、1〜499。形成中1本も取得 |
| InpPollSeconds | M5切り替わり・要求ファイル確認間隔。既定2秒、1〜10 |
| InpMaxQueuedSnapshots | 未保存通知のファイル上限。既定1000。復旧用baselineに追加1枠 |
| InpUpDownArrowsAsTradeDirections | 上矢印=buy、下矢印=sellの規約。既定true |

SourceId/ChartKeyは1〜40文字の英数字・ハイフン・アンダースコア。
同じsource/chartの二重起動はファイルロックで拒否します。

## 更新と差分

- 起動・再同期時だけ初期履歴とオブジェクト全体を出力します。
- 通常はM5の新しい足を検知した時に、各時間足の更新分を出力します。
- 相談時の要求ファイルを受けた時は、次のタイマーで取得します。
- 「FX: Save snapshot」ボタンは手動での更新です。
- オブジェクト編集そのものでは即時取得せず、次回更新時の最終状態を記録します。

待機中はM5開始時刻・要求・保存通知を確認し、毎回の足コピーやオブジェクト走査は行いません。
通常取得では前回の足以降＋直近の少数の足を再比較し、変更された足だけ出力します。
SMAは同じ足配列から計算し、履歴不足ならnull。shift=0は形成中、shift>=1は確定です。
初回は6時間足に最低2本がそろうまで待ち、必要本数に満たない場合はhistory_complete=falseを付けます。
5分間に作成・削除された印や途中の文章変更までは記録できません。

再起動時は新しいstreamのbaselineを出し、旧outboxを消しません。
稼働中の遅延は最大497本の新規足まで追跡します。それを超える欠損はbaseline再同期が必要です。
再同期は最新の指定本数を復旧する処理であり、範囲外の欠損を完全に埋めるものではありません。
通常走査より古い価格訂正もbaselineで確認します。

矢印・水平線・トレンドラインの座標と説明欄、トレンドラインの右延長を記録します。
インジケーターのバッファ描画やサブウィンドウの印は対象外。
任意Wingdingsコードの矢印は方向unknownです。矢印位置は約定価格と別で、実売買の判定はしません。
説明欄に「実売買/候補/振り返り」「判断時間足」「根拠」を普段の言葉で残せます。

## 共有ファイル

```text
Terminal/Common/Files/FxAnalyzer/<SourceId>/<ChartKey>/
  sequence.bin
  instance.lock
  requests/       サービス→EA
  outbox/         EA→サービス。書き終わった.jsonだけ公開
  receipts/       DB保存後の通知
  rejected/       検証に失敗したデータ
```

EAはファイル保存まで行い、サービスやAIの応答を待ちません。
保存通知を受け取ったイベントだけoutboxから削除します。
キュー上限やディスク不足では取得を保留し、Expertsログに記録します。
sequence.binを消すとIDが再利用されるため、継続運用中は削除しないでください。
全面リセット時はSourceIdを新しくします。

## 時差と夏時間

PC時計を合わせ、ブローカーの時差を明示設定します。推測はしません。
夏時間がある場合、取得する足・オブジェクトまで含む履歴を指定します。

```text
InpBrokerUtcOffsetMinutes = 120
InpOffsetSchedule = 2026.03.29 01:00=180;2026.10.25 01:00=120
```

これは架空の説明例です。日時はUTC、古い順、最大32件。
最初の変更より前にはInpBrokerUtcOffsetMinutesを、それ以降には指定した新しい時差を使います。
週足100本なら約2年の時差履歴が必要です。曖昧な時刻は推測せず取得を保留します。
captured_atは観測時刻、矢印の時刻は描画座標であり、後付けの印を過去の観測として扱いません。

## 移行・確認

v1の個別MQL4/Filesにあるキューは新しい共通領域へ自動移動しません。
先に旧EAを止め、mcp-serverの移行コマンドでv1キューを保存してください。原本は保持されます。

コンパイル・模擬EAを使ったファイル/MCP連携は確認済みです。
実際のMT4での説明文・UTC時差・SMA照合、再起動、CPU使用率・保存量の測定はこれからです。
ストラテジーテスターでの起動は拒否し、実チャートのデモ環境で確認する前提です。
