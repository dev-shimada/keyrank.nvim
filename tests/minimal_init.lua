-- Headless test init: this plugin + plenary.nvim, nothing else (no which-key / snacks).
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local plenary = vim.env.PLENARY_DIR or (root .. "/.tests/plenary.nvim")
if vim.fn.isdirectory(plenary) == 0 then
  local lazy = vim.fn.stdpath("data") .. "/lazy/plenary.nvim"
  if vim.fn.isdirectory(lazy) == 1 then
    plenary = lazy
  else
    vim.fn.system({ "git", "clone", "--depth=1", "https://github.com/nvim-lua/plenary.nvim", plenary })
  end
end
vim.opt.rtp:prepend(plenary)
vim.opt.rtp:prepend(root)
vim.cmd("runtime plugin/plenary.vim")
vim.cmd("runtime plugin/keyrank.lua")
