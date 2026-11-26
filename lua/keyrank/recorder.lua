-- Turns the stream of typed keys into completed key sequences.
--
-- How keys reach vim.on_key (verified on Neovim 0.12):
--   * A resolved mapping arrives as ONE callback whose `typed` holds the whole
--     lhs ("<Space>ff"). Such multi-key chunks are complete by construction.
--   * Builtin commands ("gg", "dw", "zc") arrive one key per callback, so the
--     state machine below decides when they are complete.
--   * which-key reads keys itself with getchar() and then replays them with
--     feedkeys(..., "mit"). The "t" flag makes the replay look typed, so keys
--     read while which-key is active are ignored, the which-key adapter reports
--     the final sequence through `wk_execute`, and the replay is skipped.
--
-- Everything here is table work only (no I/O): it runs on every keystroke.
local Keys = require("keyrank.keys")

---@class keyrank.Oracle
---@field is_mapped fun(mode: string, keys: string): boolean
---@field wk_kind? fun(mode: string, keys: string): "group"|"leaf"|nil
---@field recording? fun(): boolean

---@class keyrank.Buffer
---@field mode string
---@field tokens string[]
---@field t integer start time (ms)
---@field builtin boolean started with a builtin command key
---@field wk? boolean which-key took over this sequence
---@field counting? boolean inside a count after an operator ("d3w")

---@class keyrank.Recorder
---@field buf? keyrank.Buffer
---@field replay? { tokens: string[], i: integer, t: integer, reg: boolean }
---@field skip_next boolean
local R = {}
R.__index = R

local OPS = { c = true, d = true, y = true, ["<"] = true, [">"] = true, ["="] = true, ["!"] = true }
local G_OPS = { u = true, U = true, ["~"] = true, ["?"] = true, q = true, w = true, ["@"] = true }
local BUILTIN_START = { g = true, z = true, ["["] = true, ["]"] = true }
-- motions that take one more key: "diw", "dfx", "dgg", "d]}"
local MOTION_ARG = {
  i = true,
  a = true,
  f = true,
  F = true,
  t = true,
  T = true,
  ["'"] = true,
  ["`"] = true,
  g = true,
  ["["] = true,
  ["]"] = true,
}
local FORCE = { v = true, V = true, ["<C-V>"] = true }
-- idle commands whose next key is an argument, not a new command ("rd", "\"cyy", "fg")
local IDLE_ARG = {
  f = true,
  F = true,
  t = true,
  T = true,
  r = true,
  m = true,
  ["'"] = true,
  ["`"] = true,
  ['"'] = true,
  q = true,
  ["@"] = true,
  ["<C-W>"] = true,
}
local IDLE_ARG_XO = { i = true, a = true }
local CANCEL = { ["<Esc>"] = true, ["<C-C>"] = true, ["<C-[>"] = true }
local REPLAY_WINDOW_MS = 1000

--- Keys that are never part of a command sequence.
---@param tok string
local function is_noise(tok)
  return tok:find("Mouse", 1, true)
    or tok:find("Scroll", 1, true)
    or tok:find("Drag", 1, true)
    or tok:find("Release", 1, true)
    or tok:find("Focus", 1, true)
    or tok == "<Ignore>"
    or tok == "<Cmd>"
    or tok == "<Nop>"
    or tok:find("^<Plug>")
    or tok:find("^<SNR>")
end

--- nvim_get_mode().mode -> "n" | "x" | "o" | nil (nil = not recordable)
---@param raw string
---@return string?
function R.mode(raw)
  local c = raw:sub(1, 1)
  if c == "n" then
    return raw:sub(2, 2) == "o" and "o" or "n"
  elseif c == "v" or c == "V" or c == "\22" then
    return "x"
  end
  return nil -- insert, replace, cmdline, terminal, select, prompts...
end

---@class keyrank.RecorderOpts
---@field prefixes string[][] raw tokens of each configured prefix
---@field modes string[]
---@field ignore string[]
---@field max_seq_len integer
---@field timeout_ms integer|fun(): integer
---@field oracle keyrank.Oracle
---@field on_commit fun(mode: string, keys: string)

---@param opts keyrank.RecorderOpts
---@return keyrank.Recorder
function R.new(opts)
  local self = setmetatable({}, R)
  self.prefixes = opts.prefixes
  self.max_seq_len = opts.max_seq_len
  self.timeout_ms = opts.timeout_ms
  self.oracle = opts.oracle
  self.on_commit = opts.on_commit
  self.modes = {}
  for _, m in ipairs(opts.modes) do
    self.modes[m] = true
  end
  self.ignore = {}
  for _, k in ipairs(opts.ignore) do
    self.ignore[k] = true
  end
  self.starts = {}
  for _, p in ipairs(self.prefixes) do
    if p[1] then
      self.starts[p[1]] = true
    end
  end
  self.skip_next = false
  return self
end

function R:reset()
  self.buf = nil
  self.skip_next = false
end

---@param tokens string[]
function R:_matches_prefix(tokens)
  for _, p in ipairs(self.prefixes) do
    if #p <= #tokens then
      local ok = true
      for i = 1, #p do
        if p[i] ~= tokens[i] then
          ok = false
          break
        end
      end
      if ok then
        return true
      end
    end
  end
  return false
end

---@param mode string
---@param tokens string[]
function R:commit(mode, tokens)
  if #tokens == 0 or not self.modes[mode] or not self:_matches_prefix(tokens) then
    return
  end
  local keys = Keys.store_form(tokens)
  if self.ignore[keys] then
    return
  end
  self.on_commit(mode, keys)
end

--- Number of leading tokens that form an operator ("d" = 1, "gU" = 2), or nil.
---@param tokens string[]
---@return integer?
local function op_len(tokens)
  local t1, t2 = tokens[1], tokens[2]
  if OPS[t1] then
    return 1
  elseif (t1 == "g" and t2 and G_OPS[t2]) or (t1 == "z" and t2 == "f") then
    return 2
  end
end

---@param buf keyrank.Buffer
---@return "complete"|"pending"|"invalid"
function R:classify(buf)
  local tokens, mode, n = buf.tokens, buf.mode, #buf.tokens
  if not buf.builtin then
    -- a non-builtin prefix (e.g. <leader>) that is itself mapped, typically a
    -- which-key trigger. Complete only when the sequence is a known mapping.
    if n == 1 then
      return "pending"
    end
    local s = Keys.store_form(tokens)
    if self.oracle.is_mapped(mode, s) then
      return "complete"
    end
    local kind = self.oracle.wk_kind and self.oracle.wk_kind(mode, s)
    if kind == "leaf" then
      return "complete"
    end
    return kind == "group" and "pending" or "invalid"
  end

  local opl = buf.opl or op_len(tokens)
  if opl then
    if mode == "x" then
      return "complete" -- visual operators act immediately
    end
    local k = opl + 1
    while tokens[k] and FORCE[tokens[k]] do
      k = k + 1
    end
    local m = tokens[k]
    if not m then
      return "pending"
    end
    if MOTION_ARG[m] then
      return tokens[k + 1] and "complete" or "pending"
    end
    return "complete"
  end

  if n == 1 then
    return "pending"
  end
  if n == 2 and tokens[1] == "g" and (tokens[2] == "'" or tokens[2] == "`") then
    return "pending"
  end
  -- "gg", "zc", "]d": builtins take one key. Consult the mappings / which-key
  -- tree only to keep collecting when a longer sequence is known to exist.
  if self.oracle.wk_kind then
    local s = Keys.store_form(tokens)
    if self.oracle.wk_kind(mode, s) == "group" and not self.oracle.is_mapped(mode, s) then
      return "pending"
    end
  end
  return "complete"
end

---@param now integer
function R:_timeout(now)
  local t = self.timeout_ms
  if type(t) == "function" then
    t = t()
  end
  return now - self.buf.t > t
end

--- Feed one typed key.
---@param tok string raw key
---@param mode string "n"|"x"|"o"
---@param now integer ms
function R:_step(tok, mode, now)
  local buf = self.buf
  if buf then
    local compatible = buf.mode == mode or (buf.mode == "n" and mode == "o")
    if buf.wk or not compatible then
      self.buf = nil
    elseif self:_timeout(now) then
      if not buf.builtin and self.oracle.is_mapped(buf.mode, Keys.store_form(buf.tokens)) then
        self:commit(buf.mode, buf.tokens)
      end
      self.buf = nil
    end
  end

  buf = self.buf
  if buf then
    if CANCEL[tok] then
      self.buf = nil
      return
    end
    -- a count between operator and motion: "d3w" is stored as "dw"
    local opl = buf.builtin and (buf.opl or op_len(buf.tokens))
    if opl and #buf.tokens == opl and (tok:match("^[1-9]$") or (buf.counting and tok:match("^%d$"))) then
      buf.counting = true
      return
    end
    buf.counting = false
    buf.tokens[#buf.tokens + 1] = tok
    local state = self:classify(buf)
    if state == "complete" then
      self.buf = nil
      self:commit(buf.mode, buf.tokens)
    elseif state == "invalid" or #buf.tokens >= self.max_seq_len then
      self.buf = nil
    end
    return
  end

  -- idle
  if self.skip_next then
    self.skip_next = false
    return
  end
  if self.starts[tok] then
    local builtin = BUILTIN_START[tok] or OPS[tok] or false
    if builtin or self.oracle.is_mapped(mode, Keys.store_form({ tok })) then
      self.buf = { mode = mode, tokens = { tok }, t = now, builtin = builtin }
      if self:classify(self.buf) == "complete" then
        local b = self.buf
        self.buf = nil
        self:commit(b.mode, b.tokens)
      end
      return
    end
  end
  if IDLE_ARG[tok] or (mode ~= "n" and IDLE_ARG_XO[tok]) then
    if tok == "q" and self.oracle.recording and self.oracle.recording() then
      return -- "q" stops a recording and takes no argument
    end
    self.skip_next = true
  end
end

--- Operator tokens of the current buffer ("d", "gU"), if it holds an operator.
--- Anything typed after the operator is dropped: the caller has the full motion.
---@return string[]?
function R:_operator()
  local buf = self.buf
  local opl = buf and buf.builtin and buf.mode == "n" and (buf.opl or op_len(buf.tokens))
  if opl and #buf.tokens >= opl then
    return vim.list_slice(buf.tokens, 1, opl)
  end
end

--- A which-key operator-pending sequence is fully replayed: put it together with
--- the operator and let the state machine decide whether more keys follow.
---@param r table replay
---@param now integer
function R:_finish_replay(r, now)
  local o = r.o
  if not o then
    return
  end
  -- which-key passes a count typed after the operator through as keys ("d3w")
  local k = 1
  if o.tokens[1] and o.tokens[1]:match("^[1-9]$") then
    while o.tokens[k] and o.tokens[k]:match("^%d$") do
      k = k + 1
    end
  end
  if k > 1 then
    o = { base = o.base, tokens = vim.list_slice(o.tokens, k) }
  end
  if not o.base then
    self:commit("o", o.tokens) -- operator was not a configured prefix
    return
  end
  self.buf = {
    mode = "n",
    tokens = vim.list_extend(vim.deepcopy(o.base), o.tokens),
    t = now,
    builtin = true,
    opl = #o.base,
  }
  local state = self:classify(self.buf)
  if state ~= "pending" then
    local b = self.buf
    self.buf = nil
    if state == "complete" then
      self:commit(b.mode, b.tokens)
    end
  end
end

--- Consume keys that are which-key's replay of a sequence it already reported.
--- Returns the index of the first token that is not part of the replay.
---@param tokens string[]
---@param now integer
---@return integer
function R:_consume_replay(tokens, now)
  local r = self.replay
  if not r then
    return 1
  end
  local i, done = 1, false
  if now - r.t > REPLAY_WINDOW_MS then
    done = true
  else
    while i <= #tokens do
      local tok = tokens[i]
      if tok == r.tokens[r.i] then
        r.i = r.i + 1
        i = i + 1
        if r.i > #r.tokens then
          done = true
          break
        end
      elseif r.i == 1 and (r.reg or tok == '"' or tok:match("^%d$")) then
        -- which-key prefixes the replay with v:count / v:register
        r.reg = tok == '"'
        i = i + 1
      else
        done = true -- not the replay after all
        break
      end
    end
  end
  if done then
    self.replay = nil
    self:_finish_replay(r, now)
  end
  return i
end

--- A which-key normal-mode sequence waits for the next key: if that key is in
--- operator-pending mode, the sequence was an operator ("gU", "gc") and the
--- motion still has to be collected.
---@param mode string
---@param now integer
function R:_resolve_deferred(mode, now)
  local d = self.deferred
  if not d then
    return
  end
  self.deferred = nil
  if mode == "o" and d.mode == "n" then
    self.buf = { mode = "n", tokens = d.tokens, t = now, builtin = true, opl = #d.tokens }
  else
    self:commit(d.mode, d.tokens)
  end
end

--- Commit whatever is held back (call before saving).
function R:settle()
  if self.replay then
    local r = self.replay
    self.replay = nil
    self:_finish_replay(r, 0)
    self.buf = nil
  end
  if self.deferred then
    local d = self.deferred
    self.deferred = nil
    self:commit(d.mode, d.tokens)
  end
end

--- Entry point for vim.on_key.
---@param raw_mode string nvim_get_mode().mode
---@param tokens string[] typed keys of this callback (raw form)
---@param now integer ms
---@param wk_active? boolean which-key is currently reading keys
function R:feed(raw_mode, tokens, now, wk_active)
  local mode = R.mode(raw_mode)
  if not mode then
    -- insert / cmdline / terminal...: never look at these keys
    self:settle()
    self:reset()
    return
  end

  local first = 1
  if self.replay and not wk_active then
    first = self:_consume_replay(tokens, now)
    if self.replay or first > #tokens then
      return -- the whole callback was replay
    end
    if first > 1 and self.deferred then
      -- keys resolved together with the replay belong to the same mapping:
      -- which-key fed "gc", Neovim then matched "gcc" using the typed "c"
      local d = self.deferred
      self.deferred = nil
      self:commit(d.mode, vim.list_extend(d.tokens, { unpack(tokens, first) }))
      return
    end
  end
  self:_resolve_deferred(mode, now)

  if wk_active then
    if self.buf then
      self.buf.wk = true
    end
    return
  end

  local n = #tokens - first + 1
  if n <= 0 then
    return
  end
  for i = first, #tokens do
    if is_noise(tokens[i]) then
      self:reset()
      return
    end
  end

  if n >= 2 then
    -- a resolved mapping: the whole lhs at once
    local chunk = first == 1 and tokens or { unpack(tokens, first) }
    local op = mode == "o" and self:_operator()
    local buf_mode = self.buf and self.buf.mode
    self.buf = nil
    self.skip_next = false
    if op then
      -- operator followed by an operator-pending mapping ("d" + "ih")
      self:commit(buf_mode, vim.list_extend(op, chunk))
    else
      self:commit(mode, chunk)
    end
    return
  end

  self:_step(tokens[first], mode, now)
end

--- Called by the which-key adapter when which-key executes a sequence.
---@param wk_mode string which-key mode ("n", "x", "o", ...)
---@param tokens string[] raw keys the user typed for this node
---@param now integer ms
---@param replay? string[] keys which-key is about to feed back (nil: none)
function R:wk_execute(wk_mode, tokens, now, replay)
  local mode = R.mode(wk_mode == "o" and "no" or wk_mode == "x" and "v" or wk_mode)
  self:settle()
  local base = mode == "o" and self:_operator() or nil
  self.buf = nil
  self.skip_next = false
  self.replay = nil
  if not mode then
    return
  end
  local r = replay and #replay > 0 and { tokens = replay, i = 1, t = now, reg = false } or nil

  if mode == "o" then
    local o = { base = base, tokens = tokens }
    if r then
      -- finish after the replay: an operator-pending mapping may read more keys
      -- ("i" from mini.ai reads "w" itself)
      r.o = o
      self.replay = r
    else
      self:_finish_replay({ o = o }, now)
    end
  elseif mode == "n" and r then
    self.deferred = { mode = mode, tokens = tokens }
    self.replay = r
  else
    self.replay = r
    self:commit(mode, tokens)
  end
end

return R
