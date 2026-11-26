-- :Keyrank pick — keymap picker (snacks.picker) ordered by usage.
local Keys = require("keyrank.keys")

local M = {}

---@param core table keyrank
---@param modes string[]
local function collect(core, modes)
  local items, seen = {}, {}
  for _, mode in ipairs(modes) do
    -- buffer-local first so they shadow global maps with the same lhs
    local maps = vim.api.nvim_buf_get_keymap(0, mode)
    vim.list_extend(maps, vim.api.nvim_get_keymap(mode))
    for _, km in ipairs(maps) do
      local lhs = km.lhs or ""
      local id = mode .. "\0" .. lhs
      if
        not seen[id]
        and lhs ~= ""
        and not lhs:find("^<Plug>")
        and not lhs:find("^<SNR>")
        and km.desc ~= "which_key_ignore"
        and not (km.desc and km.desc:find("which-key-trigger", 1, true))
      then
        seen[id] = true
        local keys = Keys.store_form(Keys.from_notation(lhs))
        local entry = core.get(mode, keys)
        local desc = km.desc or (type(km.rhs) == "string" and km.rhs) or ""
        items[#items + 1] = {
          text = keys .. " " .. desc,
          mode = mode,
          lhs = lhs,
          keys = keys,
          desc = desc,
          buffer = km.buffer,
          count = entry and entry.count or 0,
          kf_score = core.score(mode, keys),
        }
      end
    end
  end
  table.sort(items, function(a, b)
    if a.kf_score ~= b.kf_score then
      return a.kf_score > b.kf_score
    end
    if a.mode ~= b.mode then
      return a.mode < b.mode
    end
    return a.keys < b.keys
  end)
  return items
end

---@param core table keyrank
---@param opts? { mode?: string }
function M.pick(core, opts)
  opts = opts or {}
  local modes = opts.mode and { opts.mode } or require("keyrank.config").options.modes
  local Snacks = require("snacks")
  local align = Snacks.picker.util.align
  return Snacks.picker.pick({
    title = "Keymaps by usage",
    items = collect(core, modes),
    preview = "none",
    layout = { preset = "select" },
    -- keep the usage order when the query is empty, and as tie-breaker otherwise
    matcher = { sort_empty = false },
    sort = { fields = { "score:desc", "idx" } },
    format = function(item)
      return {
        { align(tostring(item.count), 6, { align = "right" }), "Number" },
        { " " },
        { item.mode, "SnacksPickerKeymapMode" },
        { " " },
        { align(item.keys, 18), "SnacksPickerKeymapLhs" },
        { " " },
        { item.desc, "SnacksPickerDesc" },
        { item.buffer and item.buffer > 0 and "  [buf]" or "", "Comment" },
      }
    end,
    confirm = function(picker, item)
      picker:close()
      if not item then
        return
      end
      vim.schedule(function()
        if item.mode == "n" then
          vim.api.nvim_feedkeys(vim.keycode(item.lhs), "m", false)
        else
          vim.notify(("keyrank: %s is a %s-mode mapping; run it from that mode"):format(item.keys, item.mode))
        end
      end)
    end,
  })
end

---@param core table keyrank
function M.setup(core)
  core.pick = nil
  if not package.loaded["snacks"] and not pcall(require, "snacks") then
    return
  end
  core.pick = function(opts)
    return M.pick(core, opts)
  end
end

return M
