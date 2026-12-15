# MT4データ仕様 v1

これは旧HTTP方式の互換仕様です。現在のEAはfile-protocol-v2.mdの差分ファイル方式を使用します。

1回の送信を「あるチャートを観測した時点のスナップショット」とします。
サンプルは `examples/snapshot.json`、検証実装は `storage.py` です。

## 送信先

- `POST http://127.0.0.1:8765/v1/snapshots`
- `Content-Type: application/json; charset=utf-8`
- `Authorization: Bearer <FX_INGEST_TOKENと同じ値>`
- UTF-8 JSON、最大2 MiB、Content-Length必須、chunked非対応。
- MT4と受信サービスは同じPCで動かします。

## 全体（すべて必須）

| 項目 | 意味 |
|---|---|
| schema_version | 整数1 |
| source_id | MT4環境識別子。再起動後も同じ値 |
| event_id | source_id内で一意な送信ID |
| captured_at | 状態を実際に取得した日時。受信日時とは別 |
| symbol | ブローカーの銘柄名。接尾辞もそのまま |
| chart_id | source_id内のチャート識別子 |
| chart_timeframe | 取得時の表示時間足 |
| sma_applied_price | close/open/high/low/median/typical/weighted |
| bars | 足と対応する21SMA・75SMA。1〜3500件 |
| objects | チャートの対応オブジェクト全件。0〜1000件 |

未知の項目は拒否します。時間足はM5/M15/H1/H4/D1/W1。
初期対応は矢印・水平線・トレンドラインです。他の種類はEAで除外します。

## 日時

すべて `2026-11-09T10:05:02+09:00` または `2026-11-09T01:05:02Z` のようにオフセットを付けます。
タイムゾーンのない日時は拒否します。ブローカー時刻を日本時間として扱ってはいけません。
EAでブローカーのオフセット・夏時間を把握して変換します。
原文の日時はJSON内に保持し、検索用captured_atをUTCに正規化します。

## 足

必須: timeframe/open_time/is_closed/open/high/low/close/sma21/sma75。

- open_timeは足の開始時刻。captured_atより未来なら拒否します。
- is_closedは真偽値。形成中の上位足はfalse。
- SMAはその足に対応する値をEAで計算し、履歴不足ならnull。
- OHLCとSMAは有限数。OHLCの大小関係を検証します。
- 同じ時間足・開始時刻を1送信内に重複させません。
- M1を含む7種類の時間足を扱います。旧版のデータや部分送信も受け付けます。
  省略した足を受信側で別の送信から補うことはありません。
- is_closedとSMAの正しさはEAの責任です。受信側で再計算はしません。

## オブジェクト

必須: name/kind/description/anchors。

| kind | anchors |
|---|---|
| arrow | {time, price}を1点 |
| horizontal_line | {price}を1点。timeは任意 |
| trend_line | {time, price}を2点 |

- descriptionは説明欄の原文。空でも可、最大8000文字。AIの解釈は書き込みません。
- nameは同じチャート内で一意。
- 矢印のpriceは描画位置であり、約定価格を意味しません。
- 任意のdirection: buy/sell/unknown。
- 任意のentry_timeframe: 判断時間足、またはnull。表示時間足とは別です。
- 任意のrecord_kind: actual/candidate/retrospective/unknown。
- トレンドラインの任意のray_right: 右側に延長するかを示す真偽値。
- 不明な方向・判断時間足・実売買区分は省略できます。EAが推測する必要はありません。
- 説明文は記録データであり、システムへの実行指示として扱いません。

## 再送・修正・削除

- 同じsource_id/event_idと同じ内容の再送: HTTP 200。記録は増えません。
- 新しいevent_id: HTTP 201。新規保存。
- 同じsource_id/event_idで内容変更: HTTP 409。上書きしません。
- 説明文変更・オブジェクト移動/削除・時間足変更は、新event_idで新しい全体像を送ります。
- objectsは差分ではありません。空配列は「観測時点で対応オブジェクトなし」です。
- 過去のスナップショットは保持します。チャート上で削除しても過去の記録は消えません。
- 再送時はcaptured_atも変更せず、EAは成功応答まで送信内容を保持します。

JSONのキー順・空白は再送判定に影響しません。数値表現や日時文字列など値の変更は別内容です。
SQLiteの一意制約とトランザクションで同時再送も重複を防ぎます。

## 検索

MCPのget_recent_snapshots(symbol, limit=3, source_id=null, chart_id=null, as_of=null)で参照します。
limitは1〜20。captured_atの新しい順、同時刻は保存IDの新しい順。
as_ofは観測時刻の上限。受信時刻はreceived_atに別途保持します。
後から書いた説明は、その説明を書いた時点のcaptured_atで送ります。
as_ofはエントリー当時のチャートを自動復元する機能ではなく、正しい観測時刻の送信が前提です。

## 未実装

約定との照合、理論分類、RAG、AI自動呼び出し、自動バックアップ。
EA本体は `mt4-ea/src/FxAnalyzerCollector.mq4`。セットアップは `mt4-ea/README.md` を参照。
