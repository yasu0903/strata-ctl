# strata-ctl

Windows 側で動かしている [Strata](https://github.com/Niko1221/Strata) の推論サーバーを、WSL から起動・停止・確認するためのシェルスクリプトです。

> Strata 本体とは無関係の非公式ツールです。Strata のインストールやモデルのダウンロードは行いません。

## 前提

- Windows 10 / 11 + WSL2（WSL の相互運用で `powershell.exe` が呼べること）
- Windows 側に Strata Terminal がインストール済み（PowerShell で実行）:
  ```powershell
  irm https://github.com/Niko1221/Strata/releases/latest/download/install.ps1 | iex
  ```
- 起動したいモデルを一度 `strata launch` で起動し、プリセットとして保存済み:
  ```powershell
  strata launch --family qwen36 --model ud-q4_k_xl --context 32k --save-preset Qwen36
  ```
- WSL から `127.0.0.1` で Windows のポートに届くこと（`.wslconfig` の `networkingMode=mirrored` を推奨）
- WSL 側に `curl` と `python3`

## 使い方

```bash
./strata-ctl.sh start [-w]   # 新しい PowerShell ウィンドウ（既定は最小化、-w で通常表示）で起動し、準備完了まで待つ
./strata-ctl.sh stop         # 停止（VRAM / RAM を解放）
./strata-ctl.sh restart [-w]
./strata-ctl.sh status       # API の応答、Strata の状態、GPU メモリ
./strata-ctl.sh monitor      # Strata のモニターを別ウィンドウで開く
./strata-ctl.sh logs [server|engine] [-f]
./strata-ctl.sh test ["質問"]  # 1 回リクエストして答えと速度を表示
```

`start` が開く PowerShell ウィンドウを閉じるとモデルも止まります。止めるときは `stop` を使ってください。

### 環境変数

| 変数 | 既定値 | 内容 |
| --- | --- | --- |
| `STRATA_PRESET` | `Qwen36` | `strata launch --save-preset` で保存したプリセット名 |
| `STRATA_PORT` | `8080` | サーバーのポート |
| `STRATA_START_TIMEOUT` | `300` | `start` で準備完了を待つ秒数 |

## OpenCode から使う

[`examples/opencode.json`](examples/opencode.json) の `provider.strata` を `~/.config/opencode/opencode.json` にマージします。
`limit.input` を入れておかないと OpenCode が会話を圧縮しません。モデル ID はプリセットのモデルに合わせてください
（`curl -s http://127.0.0.1:8080/v1/models` で確認できます）。

## メモ

- Strata の Qwen3.6 エンジンは MTP（投機的デコード）を **greedy なリクエストにしか使いません**。サーバーはモデルカードの
  推奨サンプリング（`temperature 1.0`, `presence_penalty 1.5` など）を既定で入れるため、通常のリクエストでは MTP が効きません。
  リクエストで `"temperature": 0, "presence_penalty": 0` を指定すると MTP が効きます（RTX 5060 Ti 16GB で約 50 → 76 tok/s）。
- Qwen3.6 は回答の前に thinking を出力するので、`max_tokens` が小さいと回答が空になります。

## ライセンス

[MIT](LICENSE)
