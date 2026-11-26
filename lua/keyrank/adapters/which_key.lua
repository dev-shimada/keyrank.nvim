-- which-key v3 integration.
--
-- * Prepends a sorter to which-key's `sort` option (which accepts functions:
--   `fun(item: wk.Item): string|number`, ascending) so frequent keys come first.
--   Ties and unrecorded keys fall through to the user's configured sorters.
-- * Wraps which-key's internal State.execute to learn which sequence was chosen
--   and to tell the recorder to ignore which-key's typed-looking replay.
--
-- The second part relies on which-key internals; any failure disables the
-- adapter with a single warning instead of breaking which-key.
local Keys = require("keyrank.keys")

local uv = vim.uv or vim.loop

local M = {}

M.core = nil
M.hooked = false
M.failed = false

local function fail(err)
  M.failed = true
  if M.core then
    M.core.wk_active = nil
    M.core.wk_kind = nil
    M.core.wk_desc = nil
  end
  vim.schedule(function()
    vim.notify("keyrank: which-key integration disabled: " .. tostring(err), vim.log.levels.WARN, { title = "keyrank" })
  end)
end

---@param item wk.Item
---@return number
function M.sorter(item)
  local cached = rawget(item, "_keyrank")
  if cached then
    return cached
  end
  local s = 0
  local ok = pcall(function()
    local st = M.State.state
    if not st then
      return
    end
    -- the parent group's keys + the item's keys relative to it. This is what
    -- the user types, also for proxy groups like LazyVim's <leader>w -> <C-w>.
    local raw = st.node.keys .. (item.raw_key or item.key or "")
    local mode = st.mode.mode
    s = M.core.score(mode, Keys.from_raw(raw))
    if s == 0 and mode == "o" then
      -- operator-pending popup ("d" then "i"): look up the full "diw" in normal mode
      s = M.core.score("n", Keys.from_raw(vim.v.operator .. raw))
    end
  end)
  s = ok and -s or 0
  rawset(item, "_keyrank", s)
  return s
end

---@param Config table which-key.config
function M.inject_sort(Config)
  local opts = rawget(Config, "options") -- plain access would run which-key's setup()
  if type(opts) ~= "table" or type(opts.sort) ~= "table" then
    return
  end
  for _, f in ipairs(opts.sort) do
    if f == M.sorter then
      return
    end
  end
  table.insert(opts.sort, 1, M.sorter)
end

--- Called just before which-key executes a node.
function M.on_execute(state, key, node)
  local core = M.core
  if not (core and core.enabled and core.recorder) then
    return
  end
  -- what the user typed (state.node is the current group, key the last key)
  local typed = key and (state.node.keys .. key) or (node and node.keys) or state.node.keys
  -- what which-key is going to feed back (nothing for action nodes)
  local replay = nil
  if not (node and node.action) then
    replay = Keys.split(node and node.keys or typed)
  end
  core.recorder:wk_execute(state.mode.mode, Keys.split(typed), uv.now(), replay)
end

--- "group" | "leaf" | nil for a stored key string.
function M.kind(mode, keys)
  local ok, ret = pcall(function()
    local m = require("which-key.buf").get({ mode = mode })
    local node = m and m.tree:find(keys)
    if node then
      return node:count() > 0 and "group" or "leaf"
    end
  end)
  return ok and ret or nil
end

function M.desc(mode, keys)
  local ok, ret = pcall(function()
    local m = require("which-key.buf").get({ mode = mode })
    local node = m and m.tree:find(keys)
    return node and node.desc
  end)
  return ok and ret or nil
end

function M.hook()
  if M.hooked or M.failed then
    return
  end
  local ok, err = pcall(function()
    local Config = require("which-key.config")
    local State = require("which-key.state")
    assert(type(State.execute) == "function", "which-key.state.execute not found")
    M.State = State

    M.inject_sort(Config)
    -- which-key replaces `options` on every setup(); re-inject afterwards
    local orig_setup = Config.setup
    Config.setup = function(...)
      local ret = orig_setup(...)
      M.inject_sort(Config)
      return ret
    end

    local orig_execute = State.execute
    State.execute = function(state, key, node)
      local eok, eerr = pcall(M.on_execute, state, key, node)
      if not eok and not M.failed then
        fail(eerr)
      end
      return orig_execute(state, key, node)
    end

    M.core.wk_active = function()
      return not M.failed and State.state ~= nil
    end
    M.core.wk_kind = M.kind
    M.core.wk_desc = M.desc
  end)
  if ok then
    M.hooked = true
  else
    fail(err)
  end
end

---@param core table keyrank
function M.setup(core)
  M.core = core
  if M.hooked then
    -- setup() called again: the hooks stay, just point them at the new core
    core.wk_active = function()
      return not M.failed and M.State.state ~= nil
    end
    core.wk_kind = M.kind
    core.wk_desc = M.desc
    return
  end
  if package.loaded["which-key"] then
    return M.hook()
  end
  if package.loaded["lazy"] then
    -- lazy.nvim will load which-key later (or never, if it is not installed)
    local ok, plugins = pcall(function()
      return require("lazy.core.config").plugins
    end)
    if ok and plugins and not plugins["which-key.nvim"] then
      return
    end
    vim.api.nvim_create_autocmd("User", {
      pattern = "LazyLoad",
      group = vim.api.nvim_create_augroup("keyrank_which_key", { clear = true }),
      callback = function(ev)
        if ev.data == "which-key.nvim" then
          M.hook()
          return true
        end
      end,
    })
    return
  end
  if pcall(require, "which-key") then
    M.hook()
  end
end

return M
