-- Where a buffer's project is and how to run `ra` in it.

local M = {}

-- The nearest directory above the file that holds a recording, else the project's Gemfile or .git.
function M.root(bufnr)
  for dir in vim.fs.parents(vim.api.nvim_buf_get_name(bufnr)) do
    if vim.uv.fs_stat(dir .. "/tmp/runtime_analysis") then return dir end
  end
  return vim.fs.root(bufnr, { "Gemfile", ".git" }) or vim.fn.getcwd()
end

function M.has_recording(root)
  return vim.uv.fs_stat(root .. "/tmp/runtime_analysis") ~= nil
end

-- The start of a command line that runs `ra` in the project. Neovim starts it as a process, so a
-- shell function or alias called `ra` is not there. The `ra` binary on PATH comes first: it answers
-- every tool and hands recording to the gem. Without one, the project's own binstub. The gem ships
-- no `ra`, so the project's bundle is never asked for one.
function M.ra(root)
  if vim.fn.executable("ra") == 1 then return { "ra" } end
  local binstub = root .. "/bin/ra"
  if vim.fn.executable(binstub) == 1 then return { binstub } end
  return { "ra" }
end

return M
