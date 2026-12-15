# Windows別PCへの引っ越し

構成：**別PCにMT4・EA・収集サービス・DB・LAN MCP、このPCにAI**。
Dockerは不要です。Python 3.12 x64＋固定したライブラリで専用環境を作ります。

## 1. 別PCを準備

- WindowsにMT4とPython 3.12 x64をインストール。
- 配布ZIPを任意のフォルダへ展開。仮想環境のフォルダ自体をコピーする必要はありません。
- 別PCのIPv4アドレスを確認。以後変わらないようルーターのDHCP予約を推奨します。
- 以下の10.0.0.50は**MT4側PCの例**、10.0.0.20は**AI側PCの例**です。

展開したmcp-server/windowsでPowerShellを開きます。

```powershell
.\Setup.ps1 -BindAddress 10.0.0.50 -Symbol 'GOLD#'
```

Pythonが自動検出できない場合は-PythonPathでpython.exeを指定します。
実行ポリシーでブロックされる場合は、その実行だけ `powershell -NoProfile -ExecutionPolicy Bypass -File .\Setup.ps1 ...` を使用できます。
初回はPyPIへのインターネット接続が必要です。ライブラリは全てrequirements-windows.lock.txtで固定しています。

既定の保存先は `%LOCALAPPDATA%\FXAnalyzer`。-DataDirで変更可能です。
設定、DB、専用Python、証明書、ログをまとめます。-BridgeRootでMT4の共通領域を変更できます。
設定が既にある場合は上書きせず停止します。現在のPCで試す場合は別のDataDirとBridgeRootを指定してください。
セットアップだけでは常駐起動、ファイアウォール変更、自動起動登録は行いません。

## 2. データを引き継ぐ場合

**旧PCのEAと収集サービスを止めてから**移行アーカイブを作成します。
DBだけでなく、送信番号sequence.binと未保存のoutboxも一緒に保存します。

新しいスクリプトでセットアップした環境なら:

```powershell
.\Stop.ps1
# MT4のチャートからEAも外して停止します。
.\Export-Migration.ps1 -Output 'D:\transfer\fx-data.zip'
```

現在このチャットで稼働させた旧環境は、プロジェクトルートで次のように移行できます。
実際に移すタイミングまで、稼働中のサービスを停止する必要はありません。

```powershell
.\mcp-server\stop-service.ps1
# MT4のEAも停止してから続けます。
$env:PYTHONPATH = Join-Path $PWD 'mcp-server\src'
& "$env:LOCALAPPDATA\FXAnalyzer\mcp-venv\Scripts\python.exe" -m fx_analyzer_mcp.deployment export-state `
  --config .\mcp-server\config.local.toml --output 'D:\transfer\fx-data.zip'
```

別PCではSetup後、EAやサービスを起動する**前**に:

```powershell
.\Import-Migration.ps1 -Archive 'D:\transfer\fx-data.zip'
```

既存データは上書きしません。移行先は空のDB/チャート出力先が必要です。
移行アーカイブには相場と説明文などの個人データが含まれます。配布用ZIPとは別に保管してください。
TLS証明書、秘密鍵、接続トークンは移行せず、別PCで新しく生成します。
停止中に発生した値動きや未取得の説明文変更を完全に復元することはできません。

## 3. 別PCで起動

- 配布ZIP内にmt4-ea/FxAnalyzerCollector.ex4がある場合、MT4のMQL4/Expertsへコピー。
- EX4がない場合は、現在使っているEX4をコピーするか、mt4-ea/build.ps1でソースをコンパイルします。
- EAのSourceId/ChartKeyを移行前と合わせ、ブローカーUTC時差と夏時間履歴を設定。
- `mcp-server/windows/FX-Analyzer-Control.cmd` をダブルクリックすると、起動・停止と稼働状況の確認ができます。セットアップで別の保存先を指定した場合は、PowerShellから `Control.ps1 -DataDir 'D:\FXAnalyzer'` を実行します。
- 画面では、このPCでのMCPの待受とMT4収集サービスの状態を確認できます。画面を閉じても起動中のサービスは動き続けます。停止する場合は「停止」を押してください。
- PowerShellから操作する場合は、以下を実行します。

```powershell
.\Start.ps1
.\Stop.ps1
```

バックグラウンドで収集サービスとHTTPS MCPの2プロセスを起動します。ログはDataDir/logs。
既存の毎時分析はモデル未設定なら無効のままです。
モデルのAPI認証やアダプターの実行パスは移行アーカイブに含めないため、使用する場合は新PCで再設定してください。
必要ならRegister-Autostart.ps1でユーザーログオン時の起動を登録できます（任意）。
MT4の起動・ログインは別に行ってください。

## 4. LANから接続

MT4側PCのネットワークをPrivateにした上で、管理者PowerShellから一度だけ:

```powershell
.\Enable-LanFirewall.ps1 -ClientAddress 10.0.0.20
```

指定したAI側PCからの接続だけを許可します。ルーターのポート開放は不要です。
このスクリプトは現在のPCではまだ実行していません。

MT4側DataDirに生成された以下の3ファイルを、AI側PCの専用フォルダにコピーします。

- client-profile.json
- ca.pem
- secrets/mcp-token.txt（コピー先ではmcp-token.txtで可）

秘密鍵server-key.pemは持ち出す必要がありません。
profileとCAの指紋を確認し、トークンはチャットや共有リポジトリに貼らず扱ってください。
AI側PCでConnect-Client.ps1を実行します（このPCにも同じスクリプトをコピーできます）。

```powershell
.\Connect-Client.ps1 -ProfileFile 'C:\FXConnection\client-profile.json' -TokenFile 'C:\FXConnection\mcp-token.txt'
```

CodexのPATHが通っていない場合は-CodexCommandでcodex.exeを指定します。
接続名はfx-analyzer-lanです。既存のローカルfx-analyzerは自動で削除しません。
切り替えが確認できたらCodex設定で古い接続を無効化できます。

Codexを完全終了して開き直し、LAN側のget_server_statusと最新更新を確認します。
接続トークンはユーザー環境変数FX_ANALYZER_LAN_TOKEN、信頼するCAはCODEX_CA_CERTIFICATEに設定します。
既存の別CA設定がある場合は上書きしません。手動でCAバンドルに追加してください。
profileとCAは恒久フォルダへ置き、登録後に移動しないでください。
証明書は生成から1年間有効です。IP変更や証明書更新時は接続用証明書/プロファイルも作り直します。

## 普段のバックアップ

```powershell
.\Backup.ps1 -Output 'D:\backups\fx-20261110.sqlite3'
```

これは稼働中でも取得できる整合したDBバックアップです。
別PCへの完全移行では送信番号も必要なので、停止した上でExport-Migration.ps1を使ってください。

## 確認範囲

Pythonの構文・import、PowerShellの構文、および33件のテストを確認済みです。
TLS/トークン認証、HTTPS MCPでの道具呼び出し、移行アーカイブと送信番号の復元、DBバックアップを隔離環境で検証しました。
2026-11-10には、このPC自身からLAN IP（10.0.0.6）へ接続し、実際のGOLD#の6時間足・30オブジェクトとEAへの最新更新も確認しました。
テスト用LANサーバーは確認後に停止し、現在の収集サービスとstdio接続は継続しています。
Windowsセットアップ一式の新規PCでの実行と、別端末からのLANファイアウォールを含む疎通は、移行時に確認が必要です。
一時的なLAN確認用スクリプトはtests/check_lan_live.pyです。接続先IPを--hostに指定します。
現在動作しているEAとローカルMCPは、この準備作業では停止・置換しません。

公式参照:
- https://py.sdk.modelcontextprotocol.io/run/
- https://learn.chatgpt.com/docs/extend/mcp
- https://learn.chatgpt.com/docs/auth#custom-ca-bundles
