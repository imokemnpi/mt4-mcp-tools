# FX Analyzer v2

**Windows別PCへの移行は [Windows移行ガイド](docs/windows-migration.md) と windows/Setup.ps1 を使用してください。**
依存関係を固定し、Codexに依存しない専用環境とTLS付きLAN MCPを構成できます。
下記のstart-service.ps1などは、現在のPCで使っている既存のローカル構成です。

MT4から5分ごとの差分をファイルで回収し、相談時には更新要求を送る構成です。
毎時分析ワーカーも用意しています。モデルと認証の接続は設定が必要です。

```text
MT4 EA ← 要求ファイル ← 常駐サービス ← MCP ← 対話するAI
  └─ 差分ファイル ───→ SQLite ←───────┘
                         └─ 毎時ジョブ → 設定したモデル → 結果保存
```

## セットアップ

このREADMEのあるフォルダで実行します（Python 3.11以上）。

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -e .
Copy-Item config.example.toml config.local.toml
$env:FX_ANALYZER_CONFIG = Join-Path $PWD 'config.local.toml'
```

config.local.tomlのtargetsをEAのsource/chart/銘柄に合わせます。
bridge_rootが空ならWindowsのAPPDATAからMT4の共通ファイル領域を選びます。
EAのExpertsログに表示するFILE_COMMONのパスと一致することを確認してください。
データ領域が異なる場合はbridge_rootへ絶対パスを指定します。

v2のDBは既定でdata/fx-analyzer-v2.sqlite3。v1のDBとは分離しています。
パスは設定ファイルのあるフォルダが基準です。MCP側にも同じ設定ファイルを渡してください。

## 常駐サービス

```powershell
.\.venv\Scripts\python.exe -m fx_analyzer_mcp.service
```

Ctrl+Cで停止。同じ共通領域では1プロセスだけ起動します。
受信・保存処理は標準ライブラリだけで動きます。SDKなしで試す場合はPYTHONPATHをsrcに設定して手元のPythonを使えます。

```powershell
$env:PYTHONPATH = Join-Path $PWD 'src'
python -m fx_analyzer_mcp.service --once
```

--onceはファイル回収を1回だけ行い、AIは呼びません。
常駐サービスが動いていない間もEAはファイルをため、サービス再開後に回収します。
DB保存成功通知を受け取るまでEAはファイルを保持します。

## MCPの起動設定

- command：.venv/Scripts/python.exeの絶対パス
- args：["-m", "fx_analyzer_mcp.server"]
- env：FX_ANALYZER_CONFIGにconfig.local.tomlの絶対パス

MCPへの登録、MT4へのEA設置、サービスの自動起動登録は別途です。今回は自動登録していません。
MCPだけを起動しても、EAや常駐サービスは自動起動しません。

| 道具 | 用途 |
|---|---|
| prepare_analysis_context | 相談時の更新要求。pendingならrequest_idを使って後で確認 |
| get_refresh_status | 対応する観測がDBに保存されたか確認し、その時点の入力を返す |
| get_market_context | 保存済みの相場を取得。as_ofで過去の観測を選択可能 |
| get_chart_objects | ライン・矢印・日本語説明文を取得 |
| get_latest_analysis | 最新の定時ジョブと最後の成功分析を区別して取得 |
| get_server_status | サービスの観測状況、取得対象、毎時分析の設定状況 |
| get_analysis_settings | 対象時間足などの方針 |
| get_recent_snapshots | v1の旧スナップショット参照 |

対話側の指示には「最新相場の相談ではprepare_analysis_contextを呼び、pendingならget_refresh_statusで完了を確認する」を組み込んでください。
completeは対応する観測のDB保存完了を意味しますが、freshnessも確認します。
stale/disconnected/history_incomplete/no_dataを最新の完全な相場として扱わないでください。
過去の相談はrefresh=falseやas_ofで、記録時点を明示して分析できます。

## 毎時分析

analysis.enabled=trueで有効化します。設定が不足している間はneeds_configurationです。
日本時間の毎正時に更新を要求し、保存完了後に分析入力を固定してモデルを呼びます。
起動・スリープ復帰時は現在の時間枠を1回実行し、過去の各時間の結果は後から作りません。

現在はモデルを選べるよう、外部コマンド方式のアダプター窓口にしています。
特定プロバイダーへのAPI接続コードや認証はまだ設定していません。
モデルの選定後、そのAPIを呼ぶアダプターを接続する必要があります。

- model：利用するモデル名
- command：アダプターの実行ファイルと引数の配列。シェルを経由しません
- 認証情報：サービスに渡す環境変数などで管理。引数・TOML・ログへ直接書かない
- アダプター仕様：docs/model-adapter.md
- max_runs_per_day：全対象を合計した1日あたりの呼び出し上限。既定24回
- timeout_seconds：1回の上限。既定120秒

金額・トークンの上限は利用するモデル側でも設定してください。呼び出し回数だけでは金額を保証できません。
最新の観測・最終ティックが古い場合、取得に失敗した場合、前回から相場に変更がない場合は分析をスキップします。
毎回の通知は行わず、結果をDBに保存します。本人の理論とは別のAI見解として扱います。
現段階では個人理論のRAG・実売買統計は未接続なので、分析入力にも未登録と明示します。
初版はモデル呼び出しを自動再試行しません。通信切断やサービス再起動で結果が不明なときの二重課金を避けるためです。

## v1からの移行

旧HTTP受信機能と旧DB参照は残しています。新EAはschema_version=2でFILE_COMMONを使い、旧キューと混ぜません。
旧EAを停止し、MT4の個別データフォルダに残ったv1 outboxを、削除せずアーカイブできます。

```powershell
python -m fx_analyzer_mcp.service --import-v1-outbox '旧MT4データフォルダ\MQL4\Files\FxAnalyzer\mt4-local\chart-1\outbox'
```

この操作は旧DBへ保存し、元ファイルは保持します。--legacy-dbで旧DBパスを変更できます。
新EAの設置は ../mt4-ea/README.md を参照してください。

## 検証

```powershell
.\.venv\Scripts\python.exe -m unittest discover -s tests -p 'test_*.py' -v
.\.venv\Scripts\python.exe tests/smoke.py
.\.venv\Scripts\python.exe tests/smoke_v2.py
```

保存・差分・再送・履歴・更新要求・定時ジョブを一時DBで検証します。
テストで使うモデルはローカルの固定出力であり、実際のモデルや外部APIは呼びません。
smoke_v2は実stdio接続から要求ファイル・模擬EA・DB・MCP応答までを確認します。
実ブローカーへの設置、時差・SMAの一致、CPU使用率と保存量の計測は別途必要です。

設計：../docs/collection-analysis-design.md
