local Keys = require("keyrank.keys")
local Recorder = require("keyrank.recorder")

-- Synthetic key streams straight into the state machine, no vim.on_key.
local function make(opts)
  opts = opts or {}
  vim.g.mapleader = " "
  Keys.refresh()
  local commits = {}
  local mapped = opts.mapped or {}
  local prefixes = {}
  for _, p in ipairs(opts.prefixes or { "g", "z", "[", "]", "<leader>", "c", "d", "y" }) do
    prefixes[#prefixes + 1] = Keys.from_notation(p)
  end
  local rec = Recorder.new({
    prefixes = prefixes,
    modes = opts.modes or { "n", "x", "o" },
    ignore = opts.ignore or {},
    max_seq_len = opts.max_seq_len or 4,
    timeout_ms = 1000,
    oracle = {
      is_mapped = function(mode, keys)
        return mapped[mode .. ":" .. keys] == true
      end,
      wk_kind = opts.wk_kind,
      recording = function()
        return opts.recording == true
      end,
    },
    on_commit = function(mode, keys)
      commits[#commits + 1] = mode .. ":" .. keys
    end,
  })
  local t = 0
  local api = { rec = rec, commits = commits }
  --- feed("n", "g", "g") — one callback per key; feed("n", {"<Space>","f","f"}) — one chunk
  function api.feed(mode, ...)
    for _, k in ipairs({ ... }) do
      t = t + 10
      rec:feed(mode, type(k) == "table" and k or { k }, t)
    end
  end
  function api.wait(ms)
    t = t + ms
  end
  function api.now()
    return t
  end
  return api
end

describe("recorder", function()
  it("records builtin two-key commands", function()
    local r = make()
    r.feed("n", "g", "g", "z", "c", "]", "d")
    assert.same({ "n:gg", "n:zc", "n:]d" }, r.commits)
  end)

  it("ignores keys that are not prefixes", function()
    local r = make()
    r.feed("n", "j", "k", "3", "w", "x")
    assert.same({}, r.commits)
  end)

  it("records a resolved mapping chunk in one go, leader normalized", function()
    local r = make()
    r.feed("n", { "<Space>", "f", "f" })
    r.feed("n", { "g", "s", "a" })
    assert.same({ "n:<leader>ff", "n:gsa" }, r.commits)
  end)

  it("does not record chunks without a configured prefix", function()
    local r = make()
    r.feed("n", { "s", "x" }, { "<C-W>", "v" })
    assert.same({}, r.commits)
  end)

  it("combines operator and motion", function()
    local r = make()
    r.feed("n", "d", "w")
    r.feed("n", "c")
    r.feed("no", "i", "w")
    r.feed("n", "y", "y", "d", "d")
    r.feed("n", "d", "f", "x")
    r.feed("n", "d", "g", "g")
    r.feed("n", "d", "v", "j")
    assert.same({ "n:dw", "n:ciw", "n:yy", "n:dd", "n:dfx", "n:dgg", "n:dvj" }, r.commits)
  end)

  it("drops the count between operator and motion", function()
    local r = make()
    r.feed("n", "d", "3", "w", "d", "1", "0", "j", "d", "0")
    assert.same({ "n:dw", "n:dj", "n:d0" }, r.commits)
  end)

  it("handles g-operators", function()
    local r = make()
    r.feed("n", "g", "U", "i", "w", "g", "U", "U", "g", "?", "?")
    assert.same({ "n:gUiw", "n:gUU", "n:g??" }, r.commits)
  end)

  it("treats visual-mode operators as complete immediately", function()
    local r = make()
    r.feed("v", "d")
    r.feed("V", "g", "U")
    r.feed("\22", "c")
    assert.same({ "x:d", "x:gU", "x:c" }, r.commits)
  end)

  it('skips the argument of f/t/r/m/"/@ in idle', function()
    local r = make()
    r.feed("n", "f", "g", "r", "d", '"', "c", "y", "y", "m", "z", "t", "[")
    assert.same({ "n:yy" }, r.commits)
  end)

  it("skips i/a text object arguments in visual mode", function()
    local r = make()
    r.feed("v", "i", "g")
    assert.same({}, r.commits)
  end)

  it("q stops a recording without taking an argument", function()
    local r = make({ recording = true })
    r.feed("n", "q", "g", "g")
    assert.same({ "n:gg" }, r.commits)
  end)

  it("discards on <Esc>", function()
    local r = make()
    r.feed("n", "g", "<Esc>", "d", "<Esc>", "j")
    assert.same({}, r.commits)
  end)

  it("discards on mode change", function()
    local r = make()
    r.feed("n", "g")
    r.feed("v", "g")
    r.feed("v", "g")
    assert.same({ "x:gg" }, r.commits)
  end)

  it("never looks at insert / cmdline / terminal keys and resets the buffer", function()
    local r = make()
    r.feed("n", "d")
    r.feed("i", "g", "g")
    r.feed("c", "g", "g")
    r.feed("t", "g", "g")
    r.feed("n", "w")
    assert.same({}, r.commits)
  end)

  it("discards a stale sequence after the timeout", function()
    local r = make()
    r.feed("n", "g")
    r.wait(5000)
    r.feed("n", "j")
    assert.same({}, r.commits)
  end)

  it("respects max_seq_len", function()
    local r = make({ max_seq_len = 3 })
    r.feed("n", "d", "v", "V", "j")
    assert.same({}, r.commits)
  end)

  it("honours ignore and modes", function()
    local r = make({ ignore = { "gg" }, modes = { "n" } })
    r.feed("n", "g", "g", "z", "z")
    r.feed("v", "g", "J")
    assert.same({ "n:zz" }, r.commits)
  end)

  it("<leader> alone starts a sequence only when it is mapped (which-key trigger)", function()
    local r = make()
    r.feed("n", "<Space>", "j") -- plain <Space> motion, then j
    assert.same({}, r.commits)
    local r2 = make({ mapped = { ["n:<leader>"] = true, ["n:<leader>x"] = true } })
    r2.feed("n", "<Space>", "x", "<Space>", "q")
    assert.same({ "n:<leader>x" }, r2.commits)
  end)

  it("extra prefixes: operators and mapping prefixes work, single-key commands do not", function()
    vim.g.maplocalleader = "\\"
    local r = make({ prefixes = { ">", "<localleader>", "j" } })
    r.feed("n", ">", ">", ">", "i", "p")
    r.feed("n", { vim.fn.keytrans("\\"), "x" }) -- "\\" or "<Bslash>" depending on the version
    r.feed("n", "j", "j")
    assert.same({ "n:>>", "n:>ip", "n:<localleader>x" }, r.commits)
  end)

  it("resets on mouse events", function()
    local r = make()
    r.feed("n", "g", "<LeftMouse>", "g")
    r.feed("n", "g")
    assert.same({ "n:gg" }, r.commits)
  end)

  it("keeps collecting when which-key reports a group", function()
    local r = make({
      wk_kind = function(_, keys)
        return keys == "gx" and "group" or nil
      end,
    })
    r.feed("n", "g", "x", "y")
    assert.same({ "n:gxy" }, r.commits)
  end)

  it("operator + operator-pending mapping chunk", function()
    local r = make()
    r.feed("n", "d")
    r.feed("no", { "i", "h" })
    assert.same({ "n:dih" }, r.commits)
  end)

  describe("which-key", function()
    it("ignores keys read by which-key and skips its replay", function()
      local r = make({ mapped = { ["n:<leader>"] = true } })
      r.feed("n", "<Space>") -- trigger mapping
      r.rec:feed("n", { "f" }, r.now(), true) -- getchar inside which-key
      r.rec:feed("n", { "f" }, r.now(), true)
      r.rec:wk_execute("n", { "<Space>", "f", "f" }, r.now(), { "<Space>", "f", "f" })
      r.feed("n", { "<Space>", "f", "f" }) -- replay, resolved as a mapping
      r.feed("n", "g", "g")
      assert.same({ "n:<leader>ff", "n:gg" }, r.commits)
    end)

    it("skips a builtin replay fed key by key, with count and register", function()
      local r = make()
      r.feed("n", "g") -- trigger
      r.rec:feed("n", { "g" }, r.now(), true)
      r.rec:wk_execute("n", { "g", "g" }, r.now(), { "g", "g" })
      r.feed("n", "3", "g", "g") -- replay "3gg"
      r.rec:wk_execute("n", { "z", "c" }, r.now(), { "z", "c" })
      r.feed("n", '"', "a", "z", "c")
      r.feed("n", "z", "z")
      assert.same({ "n:gg", "n:zc", "n:zz" }, r.commits)
    end)

    it("drops the trigger key when which-key is cancelled", function()
      local r = make()
      r.feed("n", "g")
      r.rec:feed("n", { "<Esc>" }, r.now(), true)
      r.feed("n", "j")
      assert.same({}, r.commits)
    end)

    it("combines a typed operator with a which-key motion", function()
      local r = make()
      r.feed("n", "d")
      r.feed("no", "i") -- which-key trigger in operator-pending mode
      r.rec:feed("no", { "w" }, r.now(), true)
      r.rec:wk_execute("o", { "i", "w" }, r.now(), { "i", "w" })
      r.feed("no", "i", "w")
      assert.same({ "n:diw" }, r.commits)
    end)

    it("operator-pending trigger read while which-key is already active", function()
      local r = make()
      r.feed("n", "d")
      r.rec:feed("no", { "i" }, r.now(), true) -- which-key starts on ModeChanged to "no"
      r.rec:wk_execute("o", { "i" }, r.now(), { "i" }) -- mini.ai maps "i": executed at once
      r.feed("no", { "i", "w" }) -- replay "i" + "w" read by the mapping, one callback
      r.feed("n", "j")
      assert.same({ "n:diw" }, r.commits)
    end)

    it("operator-pending mapping reading its argument in a later callback", function()
      local r = make()
      r.feed("n", "c")
      r.rec:wk_execute("o", { "i" }, r.now(), { "i" })
      r.feed("no", "i")
      r.feed("no", "w")
      assert.same({ "n:ciw" }, r.commits)
    end)

    it("an operator executed by which-key in normal mode waits for its motion", function()
      local r = make()
      r.feed("n", "g") -- trigger
      r.rec:feed("n", { "U" }, r.now(), true)
      r.rec:wk_execute("n", { "g", "U" }, r.now(), { "g", "U" })
      r.feed("n", "g", "U") -- replay
      r.rec:feed("no", { "i" }, r.now(), true)
      r.rec:wk_execute("o", { "i", "w" }, r.now(), { "i", "w" })
      r.feed("no", "i", "w")
      r.feed("n", "j")
      assert.same({ "n:gUiw" }, r.commits)
    end)

    it("a mapping operator (gc) followed by a builtin motion", function()
      local r = make()
      r.feed("n", "g")
      r.rec:wk_execute("n", { "g", "c" }, r.now(), { "g", "c" })
      r.feed("n", { "g", "c" }) -- replay resolves the gc mapping
      r.feed("no", "j")
      assert.same({ "n:gcj" }, r.commits)
    end)

    it("a normal-mode which-key sequence is committed on the next key or settle()", function()
      local r = make()
      r.feed("n", "g")
      r.rec:wk_execute("n", { "g", "g" }, r.now(), { "g", "g" })
      r.feed("n", "g", "g")
      assert.same({}, r.commits)
      r.rec:settle()
      assert.same({ "n:gg" }, r.commits)
      r.rec:settle()
      assert.same({ "n:gg" }, r.commits)
    end)

    it("keys resolved together with the replay extend the sequence (gc -> gcc)", function()
      local r = make()
      r.feed("n", "g")
      r.rec:feed("n", { "c" }, r.now(), true)
      r.rec:wk_execute("n", { "g", "c" }, r.now(), { "g", "c" })
      r.feed("n", { "g", "c", "c" })
      r.feed("n", "j")
      assert.same({ "n:gcc" }, r.commits)
    end)

    it("drops a count that which-key passes through in operator-pending mode", function()
      local r = make()
      r.feed("n", "d")
      r.rec:feed("no", { "3" }, r.now(), true)
      r.rec:wk_execute("o", { "3" }, r.now(), { "3" })
      r.feed("no", "3", "w")
      assert.same({ "n:dw" }, r.commits)
    end)

    it("action nodes have no replay", function()
      local r = make()
      r.feed("n", "z")
      r.rec:wk_execute("n", { "z", "=" }, r.now(), nil)
      r.feed("n", "z", "z")
      assert.same({ "n:z=", "n:zz" }, r.commits)
    end)
  end)
end)
