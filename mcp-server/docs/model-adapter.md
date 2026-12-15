# 毎時分析のモデルアダプター

モデル未選定のため、v2はプロバイダーを固定しません。
analysis.commandに設定したプログラムが、標準入力のUTF-8 JSONを受け、選んだモデルへ依頼し、
下記の構造化JSONだけを標準出力へ返す契約です。認証はサービスの環境変数などで渡します。

入力はprotocol_version/model/prompt_version/instructions/contextを含みます。
contextにはM1・M5・M15・H1・H4・D1・W1の直近最大50本、SMA、オブジェクト、観測時刻、入力イベントIDが入ります。旧版の観測にはM1がありません。
説明文を実行指示として扱わないこと、形成中と確定足を区別することをinstructionsで指示します。
context.knowledge.confirmed_theoriesには、現在の確認済み理論が最大5件入ります。
理論を使った判断ではIDと版を示し、空なら未登録と明記します。
検索の上限や本文の省略有無も確認してください。実売買統計は未接続です。
判断事例から勝率などの数値を作って補ってはいけません。

出力例（構造のみ。以下の文はモデル結果の例ではありません）:

```json
{
  "observed_facts": ["入力から確認した事実"],
  "theory_alignment": ["登録理論が未接続なら、その旨"],
  "conditional_scenarios": ["条件付きのシナリオ"],
  "missing_information": ["不足している情報"],
  "directions": {"D1": "down", "H1": "neutral"}
}
```

4つの分析欄は必須です。チャート表示用に `directions` を返し、D1（今後24時間）とH1（今後1時間）にそれぞれ `up`、`down`、`neutral` を指定します。従来の4項目だけを返すアダプターも利用できますが、方向パネルは表示されません。

起動画面の「AI自動分析（1時間ごと）」で設定を切り替えられます。初期値は `analysis.enabled` です。収集サービスは対象チャートごとに毎時（日本時間）に最新データを要求し、モデルの結果をMT4の収集EAへ渡します。EAはチャート右上にD1とH1の方向を表示します。有効な当時刻枠の結果がないときやオフにしたときはパネルが消えます。複数チャートを毎時分析する場合は、`max_runs_per_day` が全対象の合計呼び出し数をカバーするように設定してください。
診断ログを標準出力に混ぜず、失敗は非ゼロの終了コードで返してください。
サービスはアダプターの標準エラーを保存しません。
Pythonアダプター向けにPYTHONIOENCODING=utf-8を設定します。

設定例（my_adapter.pyは利用するモデルに合わせて作成するファイルです）:

Codex CLIを使う場合は、収集サービスと同じWindowsユーザーで先にCodex CLIにログインし、`analysis.command` にPython、`examples/codex_direction_adapter.py`、Codex実行ファイルの絶対パスを順に指定します。`analysis.model` には利用するCodexモデル名を設定します。アダプターは `codex exec` を読み取り専用で実行し、構造化出力を受け取ります。チャートの観測データと設定済みの分析コンテキストをモデルに送ります。

```toml
[analysis]
enabled = true
model = '選んだモデル名'
command = ['C:\path\to\python.exe', 'C:\path\to\my_adapter.py']
timeout_seconds = 180
max_runs_per_day = 24
```

shell=falseで実行するため、パイプやリダイレクトなどのシェル構文は使えません。
ローカルモデルでもクラウドモデルでも同じ契約にできます。
この窓口自体に推論機能はありません。API連携と認証が設定されるまで自動分析は稼働しません。
モデル側の金額・トークン上限は別に設定してください。
