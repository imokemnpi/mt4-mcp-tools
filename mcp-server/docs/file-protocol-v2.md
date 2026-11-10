# File protocol v2

EAとサービスは同じFxAnalyzer共通領域を使います。対象フォルダはsource_id/chart_id。
source/chart/request IDは1〜40文字のASCII英数字・ハイフン・アンダースコアです。

## outbox/00000000000000000001.json

UTF-8、最大2 MiB。event_sequenceは永続カウンターの正整数、ファイル名は20桁ゼロ埋めです。
書込中は.partとし、flush・close後に.jsonへ変更します。

必須項目:

```text
schema_version = 2
source_id, chart_id, symbol
event_id, event_sequence, stream_id, previous_event_id
mode = baseline | delta
captured_at (UTC ISO 8601)
chart_timeframe = M5 | M15 | H1 | H4 | D1 | W1
sma_applied_price = close | open | high | low | median | typical | weighted
settings_version
request_ids[]
bars_upsert[]
objects_upsert[]
objects_delete[]
observation_status = {connected: bool, history_complete: bool, last_tick_at: ISO8601 | null}
```

足・オブジェクトの各要素はmt4-data-contract.mdのv1の形と同じです。
bars_upsertは最大3000、objects_upsertとobjects_deleteは各最大1000、request_idsは最大32。
deltaは変更ゼロでも空配列で送れます。baselineは足が必要で、previous_event_id=nullです。
baselineのオブジェクト集合は全体像、deltaは明示的な追加/変更/削除です。
deltaは現在headと同じstream_id・設定でprevious_event_idが一致している必要があります。
同じID・内容の再送は再適用せず通知を再発行。同じIDで別内容は拒否します。
新世代に切り替えた後の旧イベントはsupersededとして記録し、現在状態を上書きしません。

EAは成功したファイル公開を比較の基準にします。途中失敗では基準を進めません。
EA再起動時は新streamのbaselineで開始し、以前のoutboxは保持します。
時差・SMA設定のハッシュをsettings_versionとします。時刻や数値の意味を変える設定変更はbaselineが必要です。

## requests/r<ランダムID>.req

ASCIIの3行テキストです。

```text
有効期限のUTC Unix秒
delta または baseline
発行時刻のUTC Unix秒
```

通常の有効期限は15秒、最大60秒。EAは有効な要求をまとめて次の取得に含め、request_idsで応答します。
IDは同じファイルを再読込しても変わりません。EAが停止している間の古い要求は失効します。
要求の完了は、対象・ID・観測時刻・受信時刻を確認してDBコミットされた場合だけです。
同じ秒内の要求とMQL4の秒精度時刻を扱うため、発行時刻は秒にそろえ、request_idの照合で因果関係を確認します。

## receipts/00000000000000000001.ack

DBコミット後にサービスが公開するASCIIテキスト `ok` と改行です。
EAは対応するoutboxを削除し、その後通知を削除します。
DB保存後・通知前にサービスが落ちた場合は、元ファイルの再読込から通知を再作成します。

## 障害

不正なJSONやID衝突はrejectedに原本と検証エラーを保存します。
前提が欠けた差分はoutboxに保持し、baseline要求を出します。
大量の未適用イベントがあっても後続のbaselineを処理できるよう、収集走査を循環させます。
EA側はキュー上限に加えてbaseline復旧用の1枠を確保します。
現在状態を復旧しても、欠けた過去の観測が復元されたとは扱いません。
