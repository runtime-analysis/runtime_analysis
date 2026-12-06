-- Records again the examples that reached the current file, or a code lens's spec files, with `ra rerun`. The language server
-- notices the new run and refreshes the diagnostics, so a fixed crash goes and one put back returns.

local project = require("runtime_analysis.project")

local M = {}

-- The test runner's own summary when it printed one, otherwise the last thing ra said.
local function summary(result)
  local lines = vim.split(vim.trim((result.stdout or "") .. "\n" .. (result.stderr or "")), "\n")
  for index = #lines, 1, -1 do
    if lines[index]:match("%d+ examples?, ") or lines[index]:match("%d+ runs, ") then return lines[index] end
  end
  return lines[#lines]
end

function M.run(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local root = project.root(bufnr)
  local file = vim.api.nvim_buf_get_name(bufnr):sub(#root + 2)
  local unsaved = vim.bo[bufnr].modified and " (unsaved changes are not in the run)" or ""
  M.files(root, { file }, "the examples that reach " .. file .. unsaved)
end

-- Records again the examples that reach each file, one `ra rerun` after another.
function M.files(root, files, what)
  vim.notify("ra: recording " .. what)
  local function next(index)
    if index > #files then return end
    local command = vim.list_extend(project.ra(root), { "rerun", files[index] })
    vim.system(command, { cwd = root, text = true }, vim.schedule_wrap(function(result)
      vim.notify("ra: " .. summary(result), result.code == 0 and vim.log.levels.INFO or vim.log.levels.WARN)
      next(index + 1)
    end))
  end
  next(1)
end

return M
