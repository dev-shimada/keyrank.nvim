local M = {}

---@param entry? { count: integer, last: integer }
---@param method "count"|"frecency"
---@param half_life_days number
---@param now integer UNIX seconds
---@return number
function M.compute(entry, method, half_life_days, now)
  if not entry then
    return 0
  end
  if method == "frecency" then
    local days = math.max(0, now - (entry.last or now)) / 86400
    return entry.count * 0.5 ^ (days / half_life_days)
  end
  return entry.count
end

return M
