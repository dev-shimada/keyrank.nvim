-- Key string helpers.
--
-- "raw" form: what vim.fn.keytrans() produces, e.g. "<Space>ff". Used inside the
-- recorder and by which-key (node.keys).
-- "stored" form: raw form with a leading mapleader/maplocalleader replaced by
-- "<leader>"/"<localleader>", e.g. "<leader>ff". Used in counts.json and the API.
local M = {}

M.leader = "\\"
M.localleader = "\\"

function M.refresh()
  local l = vim.g.mapleader
  local ll = vim.g.maplocalleader
  M.leader = vim.fn.keytrans(l == nil and "\\" or l)
  M.localleader = vim.fn.keytrans(ll == nil and "\\" or ll)
  M._memo = {}
end

--- Split a keytrans()-style string into keys. Pure Lua, safe to call per keystroke.
---@param s string
---@return string[]
function M.split(s)
  local ret, i, n = {}, 1, #s
  while i <= n do
    local c = s:sub(i, i)
    local j = c == "<" and s:find(">", i + 1, true)
    if j then
      -- "<C->>" style: a modifier followed by a literal ">"
      if s:sub(j - 1, j - 1) == "-" and s:sub(j + 1, j + 1) == ">" then
        j = j + 1
      end
      ret[#ret + 1] = s:sub(i, j)
      i = j + 1
    else
      local tok = s:match("^[%z\1-\127\194-\244][\128-\191]*", i) or c
      ret[#ret + 1] = tok
      i = i + #tok
    end
  end
  return ret
end

--- Raw keys -> stored string.
---@param tokens string[]
---@return string
function M.store_form(tokens)
  local first = tokens[1]
  if first == M.leader then
    first = "<leader>"
  elseif first == M.localleader then
    first = "<localleader>"
  end
  if #tokens == 1 then
    return first or ""
  end
  return first .. table.concat(tokens, "", 2)
end

M._memo = {}

--- keytrans string (e.g. which-key's node.keys) -> stored string, memoized.
---@param raw string
---@return string
function M.from_raw(raw)
  local v = M._memo[raw]
  if not v then
    v = M.store_form(M.split(raw))
    M._memo[raw] = v
  end
  return v
end

--- Vim key notation (e.g. a config prefix or a keymap lhs) -> raw tokens.
---@param lhs string
---@return string[]
function M.from_notation(lhs)
  return M.split(vim.fn.keytrans(vim.keycode(lhs)))
end

return M
