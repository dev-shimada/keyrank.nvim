local Store = require("keyrank.store")

local function tmpdir()
  local d = vim.fn.tempname()
  vim.fn.mkdir(d, "p")
  return d
end

local function readjson(path)
  return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
end

describe("store", function()
  local dir, path
  before_each(function()
    dir = tmpdir()
    path = dir .. "/sub/counts.json"
  end)
  after_each(function()
    vim.fn.delete(dir, "rf")
  end)

  it("starts empty when the file is missing", function()
    local s = Store.new({ path = path })
    assert.is_nil(s:load())
    assert.same({}, s.data)
  end)

  it("starts empty with an empty file", function()
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({}, path)
    local s = Store.new({ path = path })
    assert.is_nil(s:load())
    assert.same({}, s.data)
  end)

  it("moves a corrupt file to .bak", function()
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({ "{ not json" }, path)
    local s = Store.new({ path = path })
    local err = s:load()
    assert.truthy(err and err:find(".bak", 1, true))
    assert.same({}, s.data)
    assert.equals(1, vim.fn.filereadable(path .. ".bak"))
    assert.equals(0, vim.fn.filereadable(path))
  end)

  it("rejects a wrong version / shape as corrupt", function()
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({ vim.json.encode({ version = 1, modes = { n = { gg = "x" } } }) }, path)
    local s = Store.new({ path = path })
    assert.truthy(s:load())
    assert.equals(1, vim.fn.filereadable(path .. ".bak"))
  end)

  it("adds, flushes and reloads", function()
    local s = Store.new({
      path = path,
      now = function()
        return 1000
      end,
    })
    s:load()
    s:add("n", "gg")
    s:add("n", "gg", 2000)
    s:add("x", "gsa")
    assert.same({ count = 2, last = 2000 }, s:get("n", "gg"))
    assert.is_true((s:flush()))
    assert.is_false((s:flush())) -- nothing changed
    local j = readjson(path)
    assert.equals(1, j.version)
    assert.same({ count = 2, last = 2000 }, j.modes.n.gg)
    local s2 = Store.new({ path = path, prune_days = false })
    s2:load()
    assert.same({ count = 1, last = 1000 }, s2:get("x", "gsa"))
  end)

  it("merges two instances without losing counts", function()
    local a = Store.new({
      path = path,
      now = function()
        return 100
      end,
    })
    local b = Store.new({
      path = path,
      now = function()
        return 200
      end,
    })
    a:load()
    b:load()
    a:add("n", "gg")
    a:add("n", "gg")
    b:add("n", "gg")
    b:add("n", "zc")
    a:flush()
    b:flush()
    a:add("n", "zc")
    a:flush()
    local j = readjson(path)
    assert.same({ count = 3, last = 200 }, j.modes.n.gg)
    assert.same({ count = 2, last = 200 }, j.modes.n.zc)
    -- after flushing, each instance sees the merged totals
    assert.same({ count = 3, last = 200 }, a:get("n", "gg"))
  end)

  it("writes atomically (no temp files left behind)", function()
    local s = Store.new({ path = path })
    s:load()
    s:add("n", "gg")
    s:flush()
    local files = vim.fn.readdir(vim.fs.dirname(path))
    assert.same({ "counts.json" }, files)
  end)

  it("prunes single-use entries older than prune_days", function()
    local day = 86400
    local now = 1000 * day
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({
      vim.json.encode({
        version = 1,
        modes = {
          n = {
            old1 = { count = 1, last = now - 91 * day },
            old5 = { count = 5, last = now - 91 * day },
            new1 = { count = 1, last = now - 10 * day },
          },
        },
      }),
    }, path)
    local s = Store.new({
      path = path,
      prune_days = 90,
      now = function()
        return now
      end,
    })
    s:load()
    assert.is_nil(s:get("n", "old1"))
    assert.is_not_nil(s:get("n", "old5"))
    assert.is_not_nil(s:get("n", "new1"))
    s:add("n", "new1")
    s:flush()
    assert.is_nil(readjson(path).modes.n.old1)
  end)

  it("reset clears memory and file", function()
    local s = Store.new({ path = path })
    s:load()
    s:add("n", "gg")
    s:flush()
    s:reset()
    assert.same({}, s.data)
    local s2 = Store.new({ path = path })
    s2:load()
    assert.same({}, s2.data)
  end)
end)
