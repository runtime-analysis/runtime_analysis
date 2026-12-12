-- What the two code lenses `ra lsp` puts over a recorded method do when run with
-- vim.lsp.codelens.run(): the example count lists those examples in the quickfix list, and
-- "▶ Record again" records them again with `ra rerun`. Their command ids are the editor's to answer,
-- so without this module Neovim says the server does not support them.

local project = require("runtime_analysis.project")
local rerun = require("runtime_analysis.rerun")

local M = {}

-- `ra rerun` records a spec file whole, so example ids come down to their files, each once.
function M.spec_files(ids)
  local files, seen = {}, {}
  for _, id in ipairs(ids) do
    local file = id:gsub("^%./", ""):gsub("%[[%d:]+%]$", ""):gsub(":%d+$", "")
    if not seen[file] then
      seen[file] = true
      table.insert(files, file)
    end
  end
  return files
end

-- The arguments are the method's document, its position and an LSP Location for each example.
function M.show_examples(command)
  local examples = command.arguments[3]
  vim.fn.setqflist({}, " ", { title = "Examples", items = vim.lsp.util.locations_to_items(examples, "utf-16") })
  vim.cmd.copen()
end

function M.run_specs(command, context)
  local files = M.spec_files(command.arguments)
  local what = #files == 1 and files[1] or (#files .. " spec files")
  rerun.files(project.root(context.bufnr), files, what)
end

vim.lsp.commands["runtime_analysis.showExamples"] = M.show_examples
vim.lsp.commands["runtime_analysis.runSpecs"] = M.run_specs
-- The count over a method no example reached has nothing to run and is sent with an empty id.
-- Neovim 0.10 runs it all the same and, with no answer here, says the server does not support it.
vim.lsp.commands[""] = function() end

-- Draws the lenses in a buffer and keeps them current as it changes and as new recordings land.
function M.enable(bufnr)
  vim.lsp.codelens.refresh({ bufnr = bufnr })
  vim.api.nvim_create_autocmd({ "BufEnter", "InsertLeave", "BufWritePost" }, {
    group = vim.api.nvim_create_augroup("runtime_analysis_lens_" .. bufnr, { clear = true }),
    buffer = bufnr,
    callback = function() vim.lsp.codelens.refresh({ bufnr = bufnr }) end,
  })
end

return M
