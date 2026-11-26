-- In-memory counts plus JSON persistence.
--
-- `data` is what queries read: the file contents as of the last load/flush plus
-- everything recorded since. `delta` holds only what was recorded since the last
-- flush. A flush re-reads the file, adds `delta` on top and atomically replaces
-- the file, so several Neovim instances can share one counts.json without
-- overwriting each other.
local uv = vim.uv or vim.loop

local VERSION = 1

local apply -- defined below, used by load/add/flush

---@alias keyrank.Entry { count: integer, last: integer }
---@alias keyrank.Modes table<string, table<string, keyrank.Entry>>

---@class keyrank.Store
---@field path string
---@field prune_days integer|false
---@field now fun(): integer
---@field data keyrank.Modes
---@field delta keyrank.Modes
---@field changed boolean
local Store = {}
Store.__index = Store

---@param opts { path: string, prune_days?: integer|false, now?: fun(): integer }
---@return keyrank.Store
function Store.new(opts)
  local self = setmetatable({}, Store)
  self.path = opts.path
  self.prune_days = opts.prune_days == nil and 90 or opts.prune_days
  self.now = opts.now or os.time
  self.data = {}
  self.delta = {}
  self.changed = false
  return self
end

---@param path string
---@return string?
local function read_file(path)
  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local stat = uv.fs_fstat(fd)
  local content = stat and uv.fs_read(fd, stat.size, 0) or ""
  uv.fs_close(fd)
  return content
end

---@param modes any
---@return boolean
local function valid_modes(modes)
  if type(modes) ~= "table" then
    return false
  end
  for mode, entries in pairs(modes) do
    if type(mode) ~= "string" or type(entries) ~= "table" then
      return false
    end
    for keys, e in pairs(entries) do
      if type(keys) ~= "string" or type(e) ~= "table" or type(e.count) ~= "number" then
        return false
      end
    end
  end
  return true
end

--- Read and parse the data file. A corrupt file is moved to `<path>.bak`.
---@return keyrank.Modes modes, string? err
function Store:read()
  local content = read_file(self.path)
  if content == nil or content == "" then
    return {}
  end
  local ok, decoded = pcall(vim.json.decode, content, { luanil = { object = true, array = true } })
  local modes = ok and type(decoded) == "table" and decoded.modes
  if ok and type(decoded) == "table" and decoded.version == VERSION and (modes == nil or valid_modes(modes)) then
    -- vim.json.decode turns {} into an empty list; that is fine for pairs()
    local ret = {}
    for mode, entries in pairs(modes or {}) do
      ret[mode] = {}
      for keys, e in pairs(entries) do
        ret[mode][keys] = { count = math.floor(e.count), last = tonumber(e.last) or 0 }
      end
    end
    return ret
  end
  local bak = self.path .. ".bak"
  uv.fs_rename(self.path, bak)
  return {}, ("keyrank: %s was unreadable and has been moved to %s"):format(self.path, bak)
end

---@param modes keyrank.Modes
---@return keyrank.Modes
function Store:prune(modes)
  if not self.prune_days then
    return modes
  end
  local cutoff = self.now() - self.prune_days * 86400
  for mode, entries in pairs(modes) do
    for keys, e in pairs(entries) do
      if e.count <= 1 and (e.last or 0) < cutoff then
        entries[keys] = nil
      end
    end
    if next(entries) == nil then
      modes[mode] = nil
    end
  end
  return modes
end

---@return string? err
function Store:load()
  local modes, err = self:read()
  self.data = self:prune(modes)
  -- re-apply anything recorded before load (e.g. load called twice)
  for mode, entries in pairs(self.delta) do
    for keys, d in pairs(entries) do
      apply(self.data, mode, keys, d.count, d.last)
    end
  end
  return err
end

---@param modes keyrank.Modes
function apply(modes, mode, keys, count, last)
  local m = modes[mode]
  if not m then
    m = {}
    modes[mode] = m
  end
  local e = m[keys]
  if e then
    e.count = e.count + count
    if last > e.last then
      e.last = last
    end
  else
    m[keys] = { count = count, last = last }
  end
end

--- Record one use. Table operations only: safe to call from vim.on_key.
---@param mode string
---@param keys string
---@param t? integer
function Store:add(mode, keys, t)
  t = t or self.now()
  apply(self.data, mode, keys, 1, t)
  apply(self.delta, mode, keys, 1, t)
  self.changed = true
end

---@return keyrank.Entry?
function Store:get(mode, keys)
  local m = self.data[mode]
  return m and m[keys]
end

---@param modes keyrank.Modes
---@return string? err
function Store:write(modes)
  local dir = vim.fs.dirname(self.path)
  vim.fn.mkdir(dir, "p")
  local json = vim.json.encode({ version = VERSION, modes = next(modes) and modes or vim.empty_dict() })
  local tmp = ("%s.%d.%d.tmp"):format(self.path, uv.os_getpid(), uv.hrtime())
  local fd, err = uv.fs_open(tmp, "w", 420)
  if not fd then
    return "keyrank: cannot write " .. tmp .. ": " .. tostring(err)
  end
  local ok, werr = uv.fs_write(fd, json, 0)
  uv.fs_fsync(fd)
  uv.fs_close(fd)
  if not ok then
    uv.fs_unlink(tmp)
    return "keyrank: write failed: " .. tostring(werr)
  end
  local rok, rerr = uv.fs_rename(tmp, self.path)
  if not rok then
    uv.fs_unlink(tmp)
    return "keyrank: rename failed: " .. tostring(rerr)
  end
end

--- Merge the delta into the file. Returns true when something was written.
---@param force? boolean write even if nothing changed
---@return boolean written, string? err
function Store:flush(force)
  if not self.changed and not force then
    return false
  end
  local modes, rerr = self:read()
  for mode, entries in pairs(self.delta) do
    for keys, d in pairs(entries) do
      apply(modes, mode, keys, d.count, d.last)
    end
  end
  modes = self:prune(modes)
  local werr = self:write(modes)
  if werr then
    return false, werr
  end
  self.data = modes
  self.delta = {}
  self.changed = false
  return true, rerr
end

--- Delete everything, in memory and on disk.
---@return string? err
function Store:reset()
  self.data = {}
  self.delta = {}
  self.changed = false
  return self:write({})
end

return Store
