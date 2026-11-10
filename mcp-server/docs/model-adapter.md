# 毎時分析のモデルアダプター

モデル未選定のため、v2はプロバイダーを固定しません。
analysis.commandに設定したプログラムが、標準入力のUTF-8 JSONを受け、選んだモデルへ依頼し、
下記の構造化JSONだけを標準出力へ返す契約です。認証はサービスの環境変数などで渡します。

入力はprotocol_version/model/prompt_version/instructions/contextを含みます。
contextには6時間足の直近最大50本、SMA、オブジェクト、観測時刻、入力イベントIDが入ります。
説明文を実行指示として扱わないこと、形成中と確定足を区別することをinstructionsで指示します。
この段階の個人理論や実売買統計は未接続です。数値を作って補ってはいけません。

出力例（構造のみ。以下の文はモデル結果の例ではありません）:

```json
{
  "observed_facts": ["入力から確認した事実"],
  "theory_alignment": ["登録理論が未接続なら、その旨"],
  "conditional_scenarios": ["条件付きのシナリオ"],
  "missing_information": ["不足している情報"]
}
```

4項目は必須、値は文字列の配列、追加項目は不可です。
診断ログを標準出力に混ぜず、失敗は非ゼロの終了コードで返してください。
サービスはアダプターの標準エラーを保存しません。
Pythonアダプター向けにPYTHONIOENCODING=utf-8を設定します。

設定例（my_adapter.pyは利用するモデルに合わせて作成するファイルです）:

```toml
[analysis]
enabled = true
model = '選んだモデル名'
command = ['C:\path\to\python.exe', 'C:\path\to\my_adapter.py']
timeout_seconds = 120
max_runs_per_day = 24
```

shell=falseで実行するため、パイプやリダイレクトなどのシェル構文は使えません。
ローカルモデルでもクラウドモデルでも同じ契約にできます。
この窓口自体に推論機能はありません。API連携と認証が設定されるまで自動分析は稼働しません。
モデル側の金額・トークン上限は別に設定してください。
