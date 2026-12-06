-- Text for a window that does not wrap its lines.

local M = {}

-- The text as lines no wider than `width`, broken between words. A word wider than that keeps a line
-- to itself, so a link stays in one piece.
function M.wrap(text, width)
  local lines, line = {}, ""
  for word in text:gmatch("%S+") do
    if line == "" then
      line = word
    elseif vim.fn.strdisplaywidth(line .. " " .. word) <= width then
      line = line .. " " .. word
    else
      table.insert(lines, line)
      line = word
    end
  end
  if line ~= "" then table.insert(lines, line) end
  return lines
end

return M
