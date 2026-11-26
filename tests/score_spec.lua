local Score = require("keyrank.score")

describe("score", function()
  local day = 86400
  local now = 1000 * day

  it("count returns the count", function()
    assert.equals(7, Score.compute({ count = 7, last = 0 }, "count", 14, now))
  end)

  it("returns 0 without an entry", function()
    assert.equals(0, Score.compute(nil, "frecency", 14, now))
  end)

  it("frecency halves every half_life_days", function()
    local e = { count = 8, last = now - 14 * day }
    assert.near(4, Score.compute(e, "frecency", 14, now), 1e-9)
    e.last = now - 28 * day
    assert.near(2, Score.compute(e, "frecency", 14, now), 1e-9)
    e.last = now
    assert.near(8, Score.compute(e, "frecency", 14, now), 1e-9)
  end)

  it("recent beats frequent-but-old under frecency", function()
    local old = { count = 100, last = now - 140 * day }
    local recent = { count = 5, last = now - day }
    assert.is_true(Score.compute(recent, "frecency", 14, now) > Score.compute(old, "frecency", 14, now))
  end)
end)
