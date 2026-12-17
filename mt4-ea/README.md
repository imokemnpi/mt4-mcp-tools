# MT4 の EA

| フォルダ | EA | 役目 |
|---|---|---|
| `ai-trader/` | FxAiTrader | AI の注文を MT4 の**デモ口座**に出し、結果を返す。持っているポジションの損切りを、損失が減る方向にだけ動かす |
| `sub-pc/` | FxAnalyzerCollector | 相場データをファイルに書き出し、方向パネルを表示する（`sub-pc/README.md` は初期の v2 の説明） |
| `main-pc/` | FxAnalyzerDrawings | 別の PC の MT4 から手描きラインを送り、Claude の方向パネルを表示する |
| `practice/` | FxAnalyzerPractice | 練習用のトレードと記録 |

ソースだけを置いている。MetaEditor で各 `src/` の .mq4 をコンパイルして使う。
`main-pc/` と `practice/` の接続先アドレスは例示用の値なので、自分の環境に合わせる。証明書とトークンは含まない。

**FxAiTrader は実際に注文を出す EA です。** デモ口座での実験用で、使う場合は自己責任でお願いします。
