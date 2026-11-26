# keyrank.nvim

<p align="center">
  <a href="https://github.com/dev-shimada/keyrank.nvim/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/dev-shimada/keyrank.nvim/ci.yml?branch=main&style=flat-square&logo=githubactions&logoColor=white&label=CI"></a>
  <a href="https://neovim.io"><img alt="Neovim 0.10+" src="https://img.shields.io/badge/Neovim-0.10%2B-57A143?style=flat-square&logo=neovim&logoColor=white"></a>
  <a href="https://github.com/dev-shimada/keyrank.nvim/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/dev-shimada/keyrank.nvim?style=flat-square&logo=github&logoColor=white"></a>
  <a href="https://github.com/dev-shimada/keyrank.nvim/blob/main/LICENSE"><img alt="MIT License" src="https://img.shields.io/github/license/dev-shimada/keyrank.nvim?style=flat-square"></a>
</p>

キーシーケンスを使用回数で順位付けし、その順位で [which-key](https://github.com/folke/which-key.nvim) のポップアップやキーマップピッカーを並び替える Neovim プラグイン。よく使うキーが一覧の上に来る。

数えるのは `g`、`z`、`[`、`]`、`<leader>`、オペレータなどの**プレフィックスで始まる複数キーのシーケンス**（`gg`、`zc`、`]d`、`<leader>ff`、`diw`）。`j`、`w`、`x` のような 1 キーのコマンドは数えない。これらは which-key のポップアップに出てこないので、並び替える対象がないため。詳しくは[記録の対象](#記録の対象)を参照。

[English](README.md)

## Features

- ノーマル・ビジュアル・オペレータ待ちモードのキーシーケンスを記録（`gg`、`zc`、`<leader>ff`、`diw`、`gcc` など）
- which-key v3 のポップアップを使用回数順に並べる。記録の無いキーは which-key 本来の順序のまま
- `:Keyrank` でランキングを浮動ウィンドウに表示
- `:Keyrank pick` で全キーマップを使用回数順に並べた [snacks.picker](https://github.com/folke/snacks.nvim) を開く
- 回数は JSON ファイルに保存してセッションをまたいで蓄積する。複数の Neovim を同時に開いても回数が失われない
- frecency スコア（任意）で、使わなくなったキーは徐々に順位が下がる
- 挿入・置換・コマンドライン・ターミナルモードで打ったキーは読まない

## 必要なもの

- Neovim 0.10 以上
- 任意: ポップアップの並び替えに [which-key.nvim](https://github.com/folke/which-key.nvim) v3
- 任意: `:Keyrank pick` に [snacks.nvim](https://github.com/folke/snacks.nvim)

## Install

### lazy.nvim / LazyVim

```lua
-- ~/.config/nvim/lua/plugins/keyrank.lua
return {
  "dev-shimada/keyrank.nvim",
  event = "VeryLazy",
  opts = {},
}
```

which-key との読み込み順は問わない。which-key がまだ読み込まれていなければ lazy.nvim の `LazyLoad` イベントを待ち、which-key が `setup()` し直した場合もソート関数を入れ直す。

## 記録の対象

- モード: ノーマル・ビジュアル・オペレータ待ち（`modes`）
- `prefixes`（デフォルト `g`、`z`、`[`、`]`、`<leader>`、`c`、`d`、`y`）のどれかで始まるシーケンス
  - マッピング: lhs がプレフィックスで始まるもの全部（`<leader>ff`、`gsa`、`]b` など）
  - 組み込みコマンド: `g`・`z`・`[`・`]` に 1 キー続くもの（`gg`、`zc`）と、オペレータとそのモーション（`dw`、`ciw`、`gUiw`、`yy`）
- 記録しないもの: 1 キーのコマンド（`j`、`w`、`x`、`p` など）、プレフィックス以外のキーで始まるシーケンス、挿入・置換・コマンドライン・ターミナルモードで打ったキー

`prefixes` には `<localleader>` のようなマッピングのプレフィックスや、オペレータ `<`・`>`・`=`・`!` を追加できる。`"j"` のような 1 キーのコマンドを追加しても記録されない。

## 設定

デフォルト値:

```lua
require("keyrank").setup({
  enabled = true,
  modes = { "n", "x", "o" },
  -- このいずれかで始まるシーケンスだけを記録する
  prefixes = { "g", "z", "[", "]", "<leader>", "c", "d", "y" },
  max_seq_len = 4,           -- 組み込みコマンドを組み立てるときの最大長
  seq_timeout_ms = nil,      -- 入力途中のシーケンスを捨てるまでの時間（nil = max(timeoutlen, 1000)）
  flush_interval_ms = 30000,
  data_path = vim.fn.stdpath("data") .. "/keyrank/counts.json",
  score = "count",           -- "count" | "frecency"
  half_life_days = 14,       -- frecency の半減期
  prune_days = 90,           -- 回数 1 でこの日数使っていないエントリを削除（false で無効）
  ignore = {},               -- 記録しないシーケンス（保存形式で指定。例: { "gg", "<leader>ff" }）
  adapters = { which_key = true, snacks = true },
})
```

## 使い方

| コマンド | 説明 |
|---|---|
| `:Keyrank` / `:Keyrank stats [mode]` | ランキングを浮動ウィンドウで表示（`q` / `<Esc>` で閉じる） |
| `:Keyrank pick [mode]` | キーマップを使用回数順に並べたピッカーを開く。ノーマルモードのマッピングを選ぶとそのキーを実行する。snacks.nvim が必要 |
| `:Keyrank flush` | すぐに保存する |
| `:Keyrank reset` | 確認のうえ全データを削除する |

### Lua API

```lua
local kr = require("keyrank")
kr.get("n", "<leader>ff")   -- { count = 120, last = 1764131000 } または nil
kr.score("n", "gsa")        -- ソート用スコア（記録が無ければ 0）
kr.top("n", 10)             -- { { mode, keys, count, last, score }, ... }（mode = nil なら全モード）
kr.flush()
kr.reset()
kr.disable() / kr.enable()  -- 記録の一時停止・再開
```

保存して内容が変わったときに `User KeyrankUpdated` を発火する（毎キーではなく保存ごとに 1 回）。

## 保存データ

回数は `data_path` に保存する:

```json
{ "version": 1, "modes": { "n": { "<leader>ff": { "count": 120, "last": 1764131000 } } } }
```

- 先頭の `mapleader` / `maplocalleader` は `<leader>` / `<localleader>` として保存する
- オペレータとモーションは 1 シーケンスとして、間のカウントを除いて保存する（`d3w` → `dw`、`"ayy` → `yy`）
- メモリ上には前回の保存以降の差分だけを持つ。保存時にファイルを読み直して差分を加算し、一時ファイルに書いてから `rename` で置き換えるので、同じファイルを共有する複数の Neovim の間で回数が失われない
- 読めないファイルは `counts.json.bak` に退避して、空の状態から記録を始める

## プライバシー

- キーを読むのはノーマル・ビジュアル・オペレータ待ちモードだけで、保存するのは設定したプレフィックスで始まるシーケンスだけ。挿入モードで打った文字、コマンドライン、検索パターン、ターミナルへの入力は一切見ない
- データはローカルの JSON ファイルにだけ保存する。外部には何も送らない

## 記録の仕組み

`vim.on_key` の第 2 引数 `typed`（ユーザーが実際に打ったキー）を使う:

- **マッピング**は Neovim が解決した時点で lhs 全体（`<Space>ff`）が 1 回のコールバックで届くので、そのまま記録する
- **組み込みコマンド**（`gg`、`zc`、`diw`）は 1 キーずつ届く。小さな状態機械でコマンドの完結を判定する。オペレータの後はモーションを読み、`i`・`a`・`f`・`t`・`g` などのモーションはもう 1 キー待つ。`<Esc>`、モードの変化、`seq_timeout_ms` の超過があれば破棄する。`f`・`t`・`r`・`m`・`"`・`@` などの引数（`fg` の `g`）は読み飛ばす
- **which-key** はキーを `getchar()` で自分で読み、選ばれたキーを `nvim_feedkeys(keys, "mit")` で流し直す。`t` フラグのせいでこの流し直しも打たれたキーに見える。そこで which-key が読んでいる間のキーは無視し、which-key の `State.execute` のラッパーで選ばれたシーケンスを受け取り、流し直し分は読み飛ばす。これで二重に数えない

コールバック内はテーブル操作だけ（I/O なし）で、1 キーあたり 1 µs 未満で終わる。

### which-key の並び替え

which-key v3 の `sort` オプションは関数（`fun(item): string|number`、昇順）を受け付ける。keyrank はその先頭に、スコアの符号を反転した値を返す関数を入れる。記録の無いキーや同点のものは、設定済みのソート（デフォルト `local, order, group, alphanum, mod`）で並ぶ。オペレータ待ちのポップアップ（`d` の後の `iw` など）では、ノーマルモードのシーケンス全体（`diw`）のスコアを使う。

## 既知の制限

- `:Keyrank pick` に並ぶのはキーマップ（`nvim_get_keymap`）だけなので、which-key のグループ（`<leader>q` など）や組み込みコマンドは出てこない
- 組み込みコマンドの判定はよく使うものに対応している。`g'x` や `z{count}<CR>` のような珍しいものは近似になる
- which-key 連携は which-key v3 の内部 API に依存する。which-key の更新で壊れた場合は警告を 1 回出して連携だけを無効にする。記録と `:Keyrank` はそのまま動く

## 開発

```sh
make test     # headless Neovim + plenary.busted（NVIM=/path/to/nvim で実行する Neovim を指定できる）
make lint     # stylua --check と luacheck
make format   # stylua で整形
```

plenary.nvim は `$PLENARY_DIR`、`.tests/plenary.nvim`、lazy.nvim のインストール先の順に探し、無ければ clone する。

CI は push と pull request のたびに Neovim v0.10.4・stable・nightly でテストし、stylua と luacheck を実行する。`v*` のタグを push すると GitHub Release を作成する。

## License

[MIT](LICENSE)
