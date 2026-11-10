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

毎時AI分析はモデル未設定のため無効です。MCPのCodexへの接続登録もまだ行っていません。
MCPを登録する際は、同じconfig.local.tomlをFX_ANALYZER_CONFIGで指定してください。
