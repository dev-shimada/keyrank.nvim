---@class keyrank.Config
---@field enabled boolean
---@field modes string[]
---@field prefixes string[]
---@field max_seq_len integer
---@field seq_timeout_ms? integer abandon a half-typed builtin sequence after this long (default: max(timeoutlen, 1000))
---@field flush_interval_ms integer
---@field data_path string
---@field score "count"|"frecency"
---@field half_life_days number
---@field prune_days integer|false drop entries with count 1 unused for this many days
---@field ignore string[]
---@field adapters { which_key: boolean, snacks: boolean }

local M = {}

---@type keyrank.Config
M.defaults = {
  enabled = true,
  modes = { "n", "x", "o" },
  prefixes = { "g", "z", "[", "]", "<leader>", "c", "d", "y" },
  max_seq_len = 4,
  seq_timeout_ms = nil,
  flush_interval_ms = 30000,
  data_path = vim.fn.stdpath("data") .. "/keyrank/counts.json",
  score = "count",
  half_life_days = 14,
  prune_days = 90,
  ignore = {},
  adapters = {
    which_key = true,
    snacks = true,
  },
}

---@type keyrank.Config
M.options = vim.deepcopy(M.defaults)

---@param opts? table
---@return keyrank.Config
function M.setup(opts)
  local o = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  -- list-valued options are replaced, not merged index-by-index
  for _, k in ipairs({ "modes", "prefixes", "ignore" }) do
    if opts and opts[k] ~= nil then
      o[k] = vim.deepcopy(opts[k])
    end
  end
  assert(o.score == "count" or o.score == "frecency", "keyrank: score must be 'count' or 'frecency'")
  M.options = o
  return o
end

return M
