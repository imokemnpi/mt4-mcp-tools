# FX Analyzerの現行Docker運用

本番は n8n と fx-analyzer の2コンテナ。FX AnalyzerはMCP、チャートDB読み取り、Codexランナーをまとめる。EA出力の反映はn8nの内部HTTP依頼を受けたときのみ同じコンテナで一度実行する。既存のn8nの接続先、MCPのHTTPS、MT4のWindows共有フォルダ、認証とDBのボリュームを引き継ぐ。

編集の正本は fx-analyzer_source ボリューム。作業用コンテナを開く場合は、サブPCで docker start fx-analyzer-dev を実行してから作業する。ソースをWindowsの一時フォルダに取り出すには docker cp fx-analyzer-dev:/workspace/mcp-server/. <作業フォルダ> を使う。

本番の fx-analyzer はComposeを使わない単体コンテナ。既存コンテナは docker start fx-analyzer で起動する。作り直す場合はソースを取り出して docker build -f Dockerfile.unified -t fx-analyzer-unified:local . でビルドし、deployment/unified/start-fx-analyzer.ps1 で起動する。以降の旧Composeコマンドは移行時の記録。指示書はWindowsのデスクトップにある docker-shared/prompts を編集すると次回実行で反映される。

## 以前の構成の移行記録

# FX AnalyzerのDocker運用

MT4とEAはWindowsで実行する。収集サービスとMCPサーバーはDocker Composeの `fx-analyzer` プロジェクトで管理する。n8nは既存のDockerコンテナで管理する。

## 起動とデータの場所

編集対象のソースはDockerボリューム `fx-analyzer_source` に置く。サブPCへSSHで入り、`docker exec -it fx-analyzer-dev sh` で `/workspace/mcp-server` を操作できる。個別ファイルは `docker cp` で取り出し、編集後に同じパスへ戻せる。

Composeを実行する場合は、サブPCのPowerShellでボリュームから一時作業フォルダへ取り出す。

```powershell
$buildDir = Join-Path $env:TEMP ('fx-analyzer-build-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $buildDir | Out-Null
docker cp fx-analyzer-dev:/workspace/mcp-server/. $buildDir
Set-Location -LiteralPath $buildDir
docker compose -f compose.yaml -f compose.codex.yaml up -d --build --no-deps codex
```

上の例はCodex指示書の変更を反映する。設定の変更は先にボリューム内のソースへ保存する。移行元のデスクトップフォルダは控えとして保持する。

このリポジトリをカレントフォルダにして実行する。

```powershell
docker compose --profile collection up -d
docker compose --profile collection ps
docker compose --profile collection logs --tail 50
```

- チャートDB、分析DB、ナレッジはDockerボリューム `fx-analyzer_fx-data` に保存する。
- Docker用の設定と公開CAは `fx-analyzer_fx-runtime` に保存する。MCP認証用の証明書・TLS秘密鍵・BearerトークンはDockerボリューム `fx-analyzer_credentials` に保存し、MCPだけに読み取り専用でマウントする。Windows側の元ファイルは移行時の控え。
- 移行元のWindows設定とDBは `%LOCALAPPDATA%\FXAnalyzer` に保存している。Compose稼働中は旧収集サービスを起動しない。
- MT4の共通フォルダは `%APPDATA%\MetaQuotes\Terminal\Common\Files\FxAnalyzer`。MT4のEAとComposeがこのフォルダでデータをやり取りする。
- MCPの接続先は `https://10.0.0.9:8766/mcp`。2026年11月27日に既存のCAとBearer認証で状態取得、チャート履歴と分析履歴の取得、および本番MT4フォルダへの収集サービスの稼働記録の書き込みを確認した。

## 未解決

- **AI自動分析**。従来は3時間ごとにWindows版Codex CLIを使っていた。Docker側は自動分析を停止した設定で運用する。元のモデル名、コマンド、上限、対象チャートはWindowsの `config.toml` に保持している。n8n側のスケジュール、モデルの認証、既存の結果保存と失敗時の扱いを引き継ぐ。
- **レビュー出力**。Windows側の保存先は `G:\マイドライブ\FX-Reviews`。Docker側の生成先は `fx-analyzer_fx-runtime` 内の `/runtime/reviews`。Google Driveへの同期と既存の公開・レビュー手順の連携を確認する。
- **n8nのMCP認証**。n8nコンテナから既存CAを使ったHTTPS到達を確認した。n8nの実行環境にCAを設定し、MCP Clientノードの認証情報に既存のBearerトークンを登録する。トークンをワークフローの入力やリポジトリに記載しない。
- **外部トンネル**。既存の認証はWindowsユーザーに結び付いている。トンネルをDockerへ移行する場合は、使うクライアントと認証方法を確認する。
- **Windows操作画面**。起動・停止とログ表示にはDocker Desktopを使う。旧コントロール画面の状態表示や設定の切り替えはCompose用に移植していない。

## n8nのCodexレビュー

`FX Analyzer · Codex 6時間レビュー` は日本時間の0時、6時、12時、18時の起動と手動テストに対応する。Docker内の読み取り専用サービスが各対象チャートの最新保存データと鮮度をn8nに返し、n8nがCodexに渡す。Codexの最終出力はMarkdownで `/runtime/reviews` に保存される。同じ6時間枠に成功済みのファイルがあれば再利用する。

Codexコンテナは既存のWindows版Codexとは別に認証する。このリポジトリをカレントフォルダにして次を実行し、表示される手順に従う。

```powershell
docker compose -f compose.yaml -f compose.codex.yaml exec codex codex login --device-auth
```

n8nの編集画面から手動実行し、Codexノードが返す `path` を確認してからワークフローを公開する。MCPノードは接続先を設定した無効状態で、実行経路から外してある。既存の分析DBへの結果登録とGoogle Drive同期は未設定。

### 買い・売りCodexとClaude判定

`FX Analyzer · 買い・売りCodexとClaude判定` は同じチャートスナップショットで2つのCodexを同時に実行する。Claudeの判定理由と両方の候補を `/runtime/reviews/fx-decision-6h-…Z.md` にまとめる。指示書はWindowsのデスクトップにある `docker-shared/prompts` の `common.md`、`buy.md`、`sell.md`、`claude-review.md`。次回実行時に読み込む。Codexのコードを変更した場合は以下で再ビルドする。

```powershell
docker compose -f compose.yaml -f compose.codex.yaml up -d --build --no-deps codex
```

Codexのコンテナ認証に加えて、n8nの「Claudeが採用案を判定」ノードにAnthropicの認証情報を設定する。保存まで手動確認してから公開する。


## Windows側の共有フォルダ

デスクトップの docker-shared/prompts が指示書の編集場所。コンテナは /app/prompts に読み取り専用でマウントする。docker-shared/mt4-output がEA出力の実体で、Dockerの /bridge はこのフォルダを直接マウントする。MT4の旧共通フォルダ内の FxAnalyzer はここを指すWindowsジャンクション。

## Docker DesktopのMCP Toolkit

サブPCでプロファイル `fx-analyzer` を使用する。 `docker mcp gateway run --profile fx-analyzer` でstdio接続できる。FX Analyzerへは既存のHTTPSとBearer認証を使う。BearerトークンはDocker Desktopのシークレット保管に登録済み。Toolkitのローカルアダプターは `toolkit/` にある。

メインPCのクライアントでは、SSHでサブPC上のゲートウェイを起動するstdio接続が使える。既存のn8nワークフローはそのまま稼働する。


## n8nの新着相場通知

毎時のEA出力反映後にDBを読み、M15・H1・H4の確定足で、直前10本の高値／安値を終値で更新した場合と、値幅が直前10本の中央値の2倍以上になった場合を記録する。鮮度が ready の観測だけを使う。通知はチャートDBと同じボリューム内の fx-market-alerts.sqlite3 に保存する。

MCP の get_market_alerts(after_id, limit) で読み取る。取得側は next_after_id を次回の after_id として保存する。has_more が true のときは続きがある。このツールの取得で既読状態は変化しない。Museへの登録と定期取得は別途設定する。



2026-11-28: EA出力の実体をデスクトップの docker-shared/mt4-output へ移した。Docker用の FX_BRIDGE はこの実体フォルダ。EAが使う従来のパスは同じ場所へのジャンクション。

## 6時間分析のHTML出力

n8nはMarkdown保存のあとに、保存結果と分析時のチャートJSONを使ってHTMLを生成する。ひな形は Windows 側の docker-shared/FX-Review.HTML。生成先は従来のMarkdownと同じ /runtime/reviews で、同じ6時間枠のHTMLがあれば再利用する。分析ログにはHTMLのパスと保存結果を記録する。

