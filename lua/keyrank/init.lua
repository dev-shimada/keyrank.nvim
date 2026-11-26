local Config = require("keyrank.config")
local Keys = require("keyrank.keys")
local Recorder = require("keyrank.recorder")
local Score = require("keyrank.score")
local Store = require("keyrank.store")

local uv = vim.uv or vim.loop

local M = {}

M.ns = vim.api.nvim_create_namespace("keyrank")
M.did_setup = false
M.enabled = false
---@type keyrank.Store?
M.store = nil
---@type keyrank.Recorder?
M.recorder = nil
M.timer = nil
--- Set by the which-key adapter: returns true while which-key reads keys.
---@type (fun(): boolean)?
M.wk_active = nil
--- Set by the which-key adapter: "group" | "leaf" | nil for a stored key string.
---@type (fun(mode: string, keys: string): ("group"|"leaf"|nil))?
M.wk_kind = nil
--- Set by the snacks adapter when snacks.nvim is available.
---@type (fun(opts?: { mode?: string }))?
M.pick = nil

local function now_ms()
  return uv.now()
end

local function warn(msg)
  vim.schedule(function()
    vim.notify(msg, vim.log.levels.WARN, { title = "keyrank" })
  end)
end

---@param mode string
---@param keys string stored form
local function is_mapped(mode, keys)
  local ok, m = pcall(vim.fn.maparg, keys, mode, false, true)
  return ok and type(m) == "table" and next(m) ~= nil
end

local function on_key(_, typed)
  if not typed or typed == "" then
    return -- produced by a mapping / feedkeys without "t", not by the user
  end
  local rec = M.recorder
  if not rec then
    return
  end
  local mode = vim.api.nvim_get_mode().mode
  if not Recorder.mode(mode) then
    -- never even translate keys typed in insert/cmdline/terminal mode
    rec:feed(mode, {}, 0)
    return
  end
  local wk = M.wk_active and M.wk_active() or false
  local ok, err = pcall(rec.feed, rec, mode, Keys.split(vim.fn.keytrans(typed)), now_ms(), wk)
  if not ok then
    M.disable()
    warn("keyrank: recorder error, recording disabled: " .. tostring(err))
  end
  -- returning nothing: never swallow the key
end

local function stop_timer()
  if M.timer then
    M.timer:stop()
    if not M.timer:is_closing() then
      M.timer:close()
    end
    M.timer = nil
  end
end

---@param opts? table
function M.setup(opts)
  if M.did_setup then
    M.flush()
    M.disable()
    stop_timer()
  end
  local o = Config.setup(opts)
  Keys.refresh()

  M.store = Store.new({ path = o.data_path, prune_days = o.prune_days })
  local err = M.store:load()
  if err then
    warn(err)
  end

  local prefixes = {}
  for _, p in ipairs(o.prefixes) do
    prefixes[#prefixes + 1] = Keys.from_notation(p)
  end
  M.recorder = Recorder.new({
    prefixes = prefixes,
    modes = o.modes,
    ignore = o.ignore,
    max_seq_len = o.max_seq_len,
    timeout_ms = function()
      return o.seq_timeout_ms or math.max(vim.o.timeoutlen, 1000)
    end,
    oracle = {
      is_mapped = is_mapped,
      wk_kind = function(mode, keys)
        return M.wk_kind and M.wk_kind(mode, keys)
      end,
      recording = function()
        return vim.fn.reg_recording() ~= ""
      end,
    },
    on_commit = function(mode, keys)
      M.store:add(mode, keys)
    end,
  })

  local group = vim.api.nvim_create_augroup("keyrank", { clear = true })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      M.flush()
    end,
  })

  M.timer = uv.new_timer()
  M.timer:start(
    o.flush_interval_ms,
    o.flush_interval_ms,
    vim.schedule_wrap(function()
      M.flush()
    end)
  )

  M.did_setup = true
  if o.enabled then
    M.enable()
  end

  if o.adapters.which_key then
    require("keyrank.adapters.which_key").setup(M)
  end
  if o.adapters.snacks then
    require("keyrank.adapters.snacks").setup(M)
  end
end

local function check()
  if not M.did_setup then
    error("keyrank: call require('keyrank').setup() first", 3)
  end
end

--- Start recording.
function M.enable()
  check()
  M.enabled = true
  vim.on_key(on_key, M.ns)
end

--- Pause recording.
function M.disable()
  M.enabled = false
  vim.on_key(nil, M.ns)
  if M.recorder then
    pcall(M.recorder.settle, M.recorder)
    M.recorder:reset()
  end
end

---@param mode string
---@param keys string e.g. "<leader>ff", "gsa"
---@return keyrank.Entry?
function M.get(mode, keys)
  check()
  local e = M.store:get(mode, keys)
  return e and { count = e.count, last = e.last }
end

---@param mode string
---@param keys string
---@return number
function M.score(mode, keys)
  local store = M.store
  if not store then
    return 0
  end
  local e = store:get(mode, keys)
  if not e then
    return 0
  end
  local o = Config.options
  if o.score == "count" then
    return e.count
  end
  return Score.compute(e, o.score, o.half_life_days, os.time())
end

---@class keyrank.Top
---@field mode string
---@field keys string
---@field count integer
---@field last integer
---@field score number

--- Highest scoring sequences. `mode` nil means all modes.
---@param mode? string
---@param n? integer
---@return keyrank.Top[]
function M.top(mode, n)
  check()
  local o = Config.options
  local now = os.time()
  local ret = {} ---@type keyrank.Top[]
  for m, entries in pairs(M.store.data) do
    if mode == nil or m == mode then
      for keys, e in pairs(entries) do
        ret[#ret + 1] = {
          mode = m,
          keys = keys,
          count = e.count,
          last = e.last,
          score = Score.compute(e, o.score, o.half_life_days, now),
        }
      end
    end
  end
  table.sort(ret, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    if a.last ~= b.last then
      return a.last > b.last
    end
    return a.mode .. a.keys < b.mode .. b.keys
  end)
  if n and #ret > n then
    for i = #ret, n + 1, -1 do
      ret[i] = nil
    end
  end
  return ret
end

--- Write pending counts to disk now.
---@return boolean written
function M.flush()
  if not M.store then
    return false
  end
  if M.recorder then
    pcall(M.recorder.settle, M.recorder)
  end
  local ok, written, err = pcall(M.store.flush, M.store)
  if not ok then
    warn("keyrank: flush failed: " .. tostring(written))
    return false
  end
  if err then
    warn(err)
  end
  if written then
    vim.api.nvim_exec_autocmds("User", { pattern = "KeyrankUpdated", modeline = false })
  end
  return written
end

--- Delete all recorded data.
function M.reset()
  check()
  M.recorder:reset()
  local err = M.store:reset()
  if err then
    warn(err)
  end
  vim.api.nvim_exec_autocmds("User", { pattern = "KeyrankUpdated", modeline = false })
end

--- Description for a stored key sequence: keymap desc, then which-key desc.
---@param mode string
---@param keys string
---@return string
function M.desc(mode, keys)
  local ok, m = pcall(vim.fn.maparg, keys, mode, false, true)
  if ok and type(m) == "table" and m.desc and m.desc ~= "" then
    return m.desc
  end
  if M.wk_desc then
    return M.wk_desc(mode, keys) or ""
  end
  return ""
end

return M
