if vim.g.loaded_keyrank then
  return
end
vim.g.loaded_keyrank = true

local function modes()
  return require("keyrank.config").options.modes
end

local function check_mode(mode)
  if mode == nil or vim.tbl_contains(modes(), mode) then
    return true
  end
  vim.notify(
    ("keyrank: unknown mode %q (recorded modes: %s)"):format(mode, table.concat(modes(), ", ")),
    vim.log.levels.ERROR
  )
  return false
end

---@type table<string, fun(kr: table, args: string[])>
local subcommands = {
  stats = function(kr, args)
    if check_mode(args[1]) then
      require("keyrank.ui.stats").open(kr, args[1])
    end
  end,
  pick = function(kr, args)
    if not kr.pick then
      vim.notify("keyrank: `:Keyrank pick` requires snacks.nvim", vim.log.levels.ERROR)
    elseif check_mode(args[1]) then
      kr.pick({ mode = args[1] })
    end
  end,
  flush = function(kr)
    vim.notify(kr.flush() and "keyrank: saved" or "keyrank: nothing to save")
  end,
  reset = function(kr)
    if vim.fn.confirm("Delete all keyrank data?", "&Yes\n&No", 2) == 1 then
      kr.reset()
      vim.notify("keyrank: all data deleted")
    end
  end,
}

vim.api.nvim_create_user_command("Keyrank", function(cmd)
  local kr = require("keyrank")
  if not kr.did_setup then
    vim.notify("keyrank: setup() has not been called", vim.log.levels.ERROR)
    return
  end
  local name = cmd.fargs[1] or "stats"
  local fn = subcommands[name]
  if not fn then
    vim.notify("keyrank: unknown subcommand " .. name, vim.log.levels.ERROR)
    return
  end
  fn(kr, vim.list_slice(cmd.fargs, 2))
end, {
  nargs = "*",
  desc = "Key usage ranking (:Keyrank [stats|pick|flush|reset] [mode])",
  complete = function(lead, line)
    local args = vim.split(line, "%s+", { trimempty = true })
    local n = #args - (line:match("%s$") and 0 or 1) -- completed words after the command
    local items = {}
    if n == 1 then
      items = { "stats", "flush", "reset" }
      if require("keyrank").pick then
        table.insert(items, 2, "pick")
      end
    elseif n == 2 and (args[2] == "stats" or args[2] == "pick") then
      items = vim.deepcopy(modes())
    end
    return vim.tbl_filter(function(s)
      return s:find(lead, 1, true) == 1
    end, items)
  end,
})
