-- :Keyrank stats — ranking in a floating window.
local M = {}

local MAX_DESC = 40

---@param s string
---@param w integer
local function pad(s, w, right)
  local n = w - vim.fn.strdisplaywidth(s)
  if n <= 0 then
    return s
  end
  return right and (" "):rep(n) .. s or s .. (" "):rep(n)
end

---@param s string
local function truncate(s, w)
  if vim.fn.strdisplaywidth(s) <= w then
    return s
  end
  return vim.fn.strcharpart(s, 0, w - 1) .. "…"
end

--- Build the text lines (exposed for tests).
---@param core table keyrank
---@param mode? string
---@return string[]
function M.lines(core, mode)
  local rows = core.top(mode)
  if #rows == 0 then
    return { mode and ("No keys recorded in mode %s yet."):format(mode) or "No keys recorded yet." }
  end
  local header = { "#", "Mode", "Keys", "Description", "Count", "Last used" }
  local cells = { header }
  for i, r in ipairs(rows) do
    cells[#cells + 1] = {
      tostring(i),
      r.mode,
      r.keys,
      truncate((core.desc(r.mode, r.keys):gsub("\n", " ")), MAX_DESC),
      tostring(r.count),
      r.last > 0 and os.date("%Y-%m-%d", r.last) or "-",
    }
  end
  local widths = {}
  for _, row in ipairs(cells) do
    for c, v in ipairs(row) do
      widths[c] = math.max(widths[c] or 0, vim.fn.strdisplaywidth(v))
    end
  end
  local right = { [1] = true, [5] = true }
  local lines = {}
  for _, row in ipairs(cells) do
    local parts = {}
    for c, v in ipairs(row) do
      parts[c] = pad(v, widths[c], right[c])
    end
    lines[#lines + 1] = (" " .. table.concat(parts, "  ")):gsub("%s+$", "")
  end
  return lines
end

---@param core table keyrank
---@param mode? string
function M.open(core, mode)
  local lines = M.lines(core, mode)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "keyrank"
  if #lines > 1 then
    vim.api.nvim_buf_set_extmark(buf, vim.api.nvim_create_namespace("keyrank_stats"), 0, 0, {
      end_col = #lines[1],
      hl_group = "Title",
    })
  end

  local width = 0
  for _, l in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(l))
  end
  width = math.min(width + 2, vim.o.columns - 4)
  local height = math.max(1, math.min(#lines, vim.o.lines - 6))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = "rounded",
    title = mode and (" keyrank (%s) "):format(mode) or " keyrank ",
    title_pos = "center",
  })
  vim.wo[win].cursorline = true
  for _, k in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", k, function()
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
    end, { buffer = buf, nowait = true, desc = "Close keyrank" })
  end
  return win, buf
end

return M
