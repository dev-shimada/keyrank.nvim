# keyrank.nvim

<p align="center">
  <a href="https://github.com/dev-shimada/keyrank.nvim/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/dev-shimada/keyrank.nvim/ci.yml?branch=main&style=flat-square&logo=githubactions&logoColor=white&label=CI"></a>
  <a href="https://neovim.io"><img alt="Neovim 0.10+" src="https://img.shields.io/badge/Neovim-0.10%2B-57A143?style=flat-square&logo=neovim&logoColor=white"></a>
  <a href="https://github.com/dev-shimada/keyrank.nvim/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/dev-shimada/keyrank.nvim?style=flat-square&logo=github&logoColor=white"></a>
  <a href="https://github.com/dev-shimada/keyrank.nvim/blob/main/LICENSE"><img alt="MIT License" src="https://img.shields.io/github/license/dev-shimada/keyrank.nvim?style=flat-square"></a>
</p>

A Neovim plugin that ranks your key sequences by how often you use them, and sorts the [which-key](https://github.com/folke/which-key.nvim) popup and a keymap picker by that rank, so the keys you actually use come first.

keyrank counts **multi-key sequences that start with a prefix** such as `g`, `z`, `[`, `]`, `<leader>` or an operator (`gg`, `zc`, `]d`, `<leader>ff`, `diw`). Single-key commands such as `j`, `w` or `x` are not counted: they never appear in a which-key popup, so they have nothing to sort. See [What is recorded](#what-is-recorded).

[日本語](README.ja.md)

## Features

- Records key sequences in normal, visual and operator-pending mode (`gg`, `zc`, `<leader>ff`, `diw`, `gcc`, ...)
- Sorts the which-key v3 popup by usage; unrecorded keys keep which-key's own order
- `:Keyrank` shows the ranking in a floating window
- `:Keyrank pick` opens a [snacks.picker](https://github.com/folke/snacks.nvim) of all keymaps, most used first
- Counts persist across sessions in a JSON file and are merged safely when several Neovim instances run at once
- Optional frecency scoring, so keys you stopped using slowly sink
- Never reads keys typed in insert, replace, command-line or terminal mode

## Requirements

- Neovim 0.10+
- Optional: [which-key.nvim](https://github.com/folke/which-key.nvim) v3 for popup sorting
- Optional: [snacks.nvim](https://github.com/folke/snacks.nvim) for `:Keyrank pick`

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

Load order does not matter. If which-key is not loaded yet, keyrank waits for lazy.nvim's `LazyLoad` event, and it re-applies its sorter when which-key's `setup()` runs again.

## What is recorded

- Modes: normal, visual and operator-pending (`modes`)
- Sequences that start with one of `prefixes` (default `g`, `z`, `[`, `]`, `<leader>`, `c`, `d`, `y`)
  - Mappings: anything whose lhs starts with a prefix, e.g. `<leader>ff`, `gsa`, `]b`
  - Builtin commands: `g`, `z`, `[`, `]` followed by one key (`gg`, `zc`), and operators with their motion (`dw`, `ciw`, `gUiw`, `yy`)
- Not recorded: single-key commands (`j`, `w`, `x`, `p`, ...), sequences that start with a key that is not a prefix, and anything typed in insert, replace, command-line or terminal mode

`prefixes` can be extended with mapping prefixes such as `<localleader>` and with the operators `<`, `>`, `=` and `!`. Adding a single-key command such as `"j"` has no effect.

## Configuration

Defaults:

```lua
require("keyrank").setup({
  enabled = true,
  modes = { "n", "x", "o" },
  -- only sequences starting with one of these are recorded
  prefixes = { "g", "z", "[", "]", "<leader>", "c", "d", "y" },
  max_seq_len = 4,           -- max length when assembling a builtin command
  seq_timeout_ms = nil,      -- drop a half-typed sequence after this long (nil = max(timeoutlen, 1000))
  flush_interval_ms = 30000,
  data_path = vim.fn.stdpath("data") .. "/keyrank/counts.json",
  score = "count",           -- "count" | "frecency"
  half_life_days = 14,       -- frecency half-life
  prune_days = 90,           -- drop entries used once and unused for this many days (false to disable)
  ignore = {},               -- sequences never to record, in stored form, e.g. { "gg", "<leader>ff" }
  adapters = { which_key = true, snacks = true },
})
```

## Usage

| Command | Description |
|---|---|
| `:Keyrank` / `:Keyrank stats [mode]` | Show the ranking in a floating window (`q` / `<Esc>` to close) |
| `:Keyrank pick [mode]` | Pick a keymap, most used first. Selecting a normal-mode mapping runs it. Requires snacks.nvim |
| `:Keyrank flush` | Save now |
| `:Keyrank reset` | Delete all data (asks for confirmation) |

### Lua API

```lua
local kr = require("keyrank")
kr.get("n", "<leader>ff")   -- { count = 120, last = 1764131000 } or nil
kr.score("n", "gsa")        -- sort score, 0 when never recorded
kr.top("n", 10)             -- { { mode, keys, count, last, score }, ... } (mode = nil for all modes)
kr.flush()
kr.reset()
kr.disable() / kr.enable()  -- pause / resume recording
```

The `User KeyrankUpdated` autocommand fires after a save that changed data (once per flush, not on every key).

## Data

Counts are stored in `data_path`:

```json
{ "version": 1, "modes": { "n": { "<leader>ff": { "count": 120, "last": 1764131000 } } } }
```

- A leading `mapleader` / `maplocalleader` is stored as `<leader>` / `<localleader>`
- An operator and its motion are one sequence, without the count: `d3w` is stored as `dw`, `"ayy` as `yy`
- Only the changes since the last save are kept in memory. A save re-reads the file, adds them, writes a temporary file and renames it over the original, so instances sharing the file do not lose counts
- An unreadable file is moved to `counts.json.bak` and recording starts from scratch

## Privacy

- Keys are read only in normal, visual and operator-pending mode, and only sequences that start with a configured prefix are stored. Text you type in insert mode, command lines, search patterns and terminal input are never looked at
- Data stays in the local JSON file. Nothing is sent anywhere

## How it works

keyrank uses the `typed` argument of `vim.on_key` (the keys the user actually typed):

- A **mapping** arrives in one callback with its whole lhs (`<Space>ff`) once Neovim resolves it, so it is recorded as is
- **Builtin commands** (`gg`, `zc`, `diw`) arrive one key at a time. A small state machine decides when the command is complete: after an operator it reads the motion, and motions such as `i`, `a`, `f`, `t` and `g` wait for one more key. `<Esc>`, a mode change or `seq_timeout_ms` discards the sequence. Arguments of idle commands such as `f`, `t`, `r`, `m`, `"` and `@` (the `g` in `fg`) are skipped
- **which-key** reads keys itself with `getchar()` and then replays the chosen keys with `nvim_feedkeys(keys, "mit")`. Because of the `t` flag the replay looks typed, so keyrank ignores keys while which-key is reading, takes the chosen sequence from a wrapper around which-key's `State.execute`, and skips the replay, so nothing is counted twice

The callback only does table operations (no I/O) and takes under 1 µs per key.

### which-key sorting

which-key v3's `sort` option accepts functions (`fun(item): string|number`, ascending). keyrank puts one in front that returns the negated score. Unrecorded keys and ties fall through to your configured sorters (default `local, order, group, alphanum, mod`). In the operator-pending popup (`iw` after `d`), the score of the full normal-mode sequence (`diw`) is used.

## Limitations

- `:Keyrank pick` lists keymaps (`nvim_get_keymap`) only, so which-key groups (such as `<leader>q`) and builtin commands do not appear
- Builtin command detection covers the common cases; rare ones such as `g'x` or `z{count}<CR>` are approximated
- The which-key integration relies on which-key v3 internals. If a which-key update breaks it, keyrank shows one warning and disables only the integration; recording and `:Keyrank` keep working

## Development

```sh
make test     # headless Neovim + plenary.busted (NVIM=/path/to/nvim to choose the binary)
make lint     # stylua --check and luacheck
make format   # format with stylua
```

plenary.nvim is looked up in `$PLENARY_DIR`, `.tests/plenary.nvim` and the lazy.nvim install directory, and cloned if missing.

CI runs the tests on Neovim v0.10.4, stable and nightly plus stylua and luacheck for every push and pull request. Pushing a `v*` tag creates a GitHub release.

## License

[MIT](LICENSE)
