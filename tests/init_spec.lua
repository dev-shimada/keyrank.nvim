local Keys = require("keyrank.keys")

describe("keys", function()
  it("splits keytrans strings", function()
    assert.same({ "<Space>", "f", "f" }, Keys.split("<Space>ff"))
    assert.same({ "<C-W>", "v" }, Keys.split("<C-W>v"))
    assert.same({ "g", "<lt>", "x" }, Keys.split("g<lt>x"))
    assert.same({ "ä", "b" }, Keys.split("äb"))
  end)

  it("normalizes leader in the first position only", function()
    vim.g.mapleader = " "
    vim.g.maplocalleader = "\\"
    Keys.refresh()
    assert.equals("<leader>ff", Keys.store_form({ "<Space>", "f", "f" }))
    -- keytrans("\\") is "\\" up to Neovim 0.12 and "<Bslash>" from 0.13
    assert.equals("<localleader>x", Keys.store_form({ vim.fn.keytrans("\\"), "x" }))
    assert.equals("d<Space>", Keys.store_form({ "d", "<Space>" }))
    assert.equals("<leader>ff", Keys.from_raw("<Space>ff"))
    assert.same({ "<Space>" }, Keys.from_notation("<leader>"))
  end)
end)

describe("keyrank (no which-key / snacks installed)", function()
  local kr = require("keyrank")
  local dir

  before_each(function()
    dir = vim.fn.tempname()
    vim.g.mapleader = " "
    kr.setup({ data_path = dir .. "/counts.json", flush_interval_ms = 3600000 })
  end)
  after_each(function()
    kr.disable()
    vim.fn.delete(dir, "rf")
  end)

  it("sets up without errors; pick is unavailable without snacks", function()
    assert.is_true(kr.did_setup)
    assert.is_true(kr.enabled)
    assert.equals(2, vim.fn.exists(":Keyrank"))
    assert.is_nil(kr.pick)
    assert.is_nil(kr.wk_active)
    assert.same({ "stats", "flush", "reset" }, vim.fn.getcompletion("Keyrank ", "cmdline"))
    assert.same({ "n", "x", "o" }, vim.fn.getcompletion("Keyrank stats ", "cmdline"))
  end)

  it("exposes get / score / top / flush / reset", function()
    kr.store:add("n", "gg")
    kr.store:add("n", "gg")
    kr.store:add("n", "zc")
    kr.store:add("x", "gsa")
    assert.equals(2, kr.get("n", "gg").count)
    assert.is_nil(kr.get("n", "nope"))
    assert.equals(2, kr.score("n", "gg"))
    assert.equals(0, kr.score("n", "nope"))
    local top = kr.top("n", 1)
    assert.equals(1, #top)
    assert.equals("gg", top[1].keys)
    assert.equals(3, #kr.top())

    local fired = 0
    vim.api.nvim_create_autocmd("User", {
      pattern = "KeyrankUpdated",
      callback = function()
        fired = fired + 1
      end,
    })
    assert.is_true(kr.flush())
    assert.is_false(kr.flush())
    assert.equals(1, fired)
    assert.equals(1, vim.fn.filereadable(dir .. "/counts.json"))

    kr.reset()
    assert.same({}, kr.top())
  end)

  it("records real keystrokes through vim.on_key", function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a", "b", "c", "d" })
    vim.api.nvim_feedkeys("Gggjjzz", "tx", false)
    vim.api.nvim_feedkeys("idd\27", "tx", false) -- "dd" typed in insert mode: not recorded
    vim.api.nvim_feedkeys("dd", "tx", false)
    assert.equals(1, kr.get("n", "gg").count)
    assert.equals(1, kr.get("n", "zz").count)
    assert.equals(1, kr.get("n", "dd").count)
  end)

  it("disable() stops recording", function()
    kr.disable()
    vim.api.nvim_feedkeys("gg", "tx", false)
    assert.is_nil(kr.get("n", "gg"))
    kr.enable()
    vim.api.nvim_feedkeys("gg", "tx", false)
    assert.equals(1, kr.get("n", "gg").count)
  end)

  it("frecency scoring via config", function()
    kr.setup({ data_path = dir .. "/counts.json", score = "frecency", half_life_days = 1 })
    kr.store:add("n", "gg", os.time() - 86400)
    assert.near(0.5, kr.score("n", "gg"), 0.01)
  end)

  it(":Keyrank renders a ranking", function()
    kr.store:add("n", "gg")
    kr.store:add("n", "zc")
    kr.store:add("n", "zc")
    local lines = require("keyrank.ui.stats").lines(kr)
    assert.equals(3, #lines)
    assert.truthy(lines[1]:find("Keys"))
    assert.truthy(lines[2]:find("zc"))
    assert.truthy(lines[3]:find("gg"))
    vim.cmd("Keyrank")
    assert.equals("keyrank", vim.bo.filetype)
    vim.cmd("close")
    vim.cmd("Keyrank stats n")
    assert.equals("keyrank", vim.bo.filetype)
    vim.cmd("close")
  end)
end)
