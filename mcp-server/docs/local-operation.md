# このPCの収集サービス

2026-11-10に起動し、MT4のGOLD# / mt4-local / chart-1から実データの保存を確認。
baseline再同期と、その後のdelta更新要求の両方でDB保存完了を確認しました。

- 設定: mcp-server/config.local.toml（バージョン管理対象外）
- DB: C:\Users\<user>\AppData\Local\FXAnalyzer\data\fx-analyzer-v2.sqlite3
- ログ: C:\Users\<user>\AppData\Local\FXAnalyzer\logs
- PID記録: C:\Users\<user>\AppData\Local\FXAnalyzer\service.pid

プロジェクトのルートでPowerShellから実行できます。

```powershell
.\mcp-server\start-service.ps1
.\mcp-server\stop-service.ps1
```

start-service.ps1はウィンドウを表示せず起動します。既に同じサービスが動いていれば再起動しません。
停止はPIDと実行内容を確認して、この収集サービスだけを停止します。
Windows再起動後の自動起動は未登録です。PC再起動後は起動スクリプトを実行してください。
実行Pythonは既存のCodex付属Pythonを使用しています。変更する場合は-PythonPathで指定します。

毎時AI分析はモデル未設定のため無効です。

## Codex MCP接続

2026-11-10、Codexのユーザー設定にfx-analyzerをstdioで登録しました。
既存の設定は変更前に同じ.codexフォルダへバックアップしています。

- Python: C:\Users\<user>\AppData\Local\FXAnalyzer\mcp-venv\Scripts\python.exe
- 引数: -m fx_analyzer_mcp.server
- FX_ANALYZER_CONFIG: このプロジェクトのmcp-server/config.local.tomlの絶対パス
- PYTHONPATH: このプロジェクトのmcp-server/srcの絶対パス
- SDK: 専用仮想環境にmcp 2.3.0を導入。一時SDKフォルダへの依存は解消

登録設定を読んだ実stdioクライアントで、8つの道具の検出、GOLD#の6時間足・30オブジェクトの読み出し、
EAへの更新要求とDB保存完了（freshness=ready）を確認しました。
確認用コマンド（EAと収集サービスが稼働中の場合）:

```powershell
& 'C:\Users\<user>\AppData\Local\FXAnalyzer\mcp-venv\Scripts\python.exe' .\mcp-server\tests\verify_registered_mcp.py
```

既存チャットに道具がまだ表示されない場合は、Codexを再起動して設定を読み込み直してください。
