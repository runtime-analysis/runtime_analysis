-- Shows what is known about the value under the cursor once the cursor has rested on it: its
-- classes and the messages it was later sent. It asks the language server's hover and shows the
-- answer only when it is about the text under the cursor, so resting anywhere else shows nothing.

local M = {}

local GROUP = vim.api.nvim_create_augroup("runtime_analysis_value_popup", { clear = true })
local timer = nil

local function covers(range, line, character)
  return range and range.start.line == line and range.start.character <= character
    and character < range["end"].character
end

local function position_now(client)
  return vim.lsp.util.make_position_params(0, client.offset_encoding)
end

-- The answer is dropped when the cursor has moved on since it was asked for.
local function show(client, bufnr, asked, result)
  if vim.api.nvim_get_current_buf() ~= bufnr or not vim.deep_equal(position_now(client).position, asked) then return end
  if not (result and covers(result.range, asked.line, asked.character)) then return end
  vim.lsp.util.open_floating_preview(vim.split(result.contents.value, "\n"), "markdown", {
    border = "rounded", focusable = false, close_events = { "CursorMoved", "InsertEnter", "BufLeave" },
  })
end

local function ask(client, bufnr)
  if vim.api.nvim_get_mode().mode ~= "n" or vim.api.nvim_get_current_buf() ~= bufnr then return end
  local params = position_now(client)
  client:request("textDocument/hover", params, function(_, result)
    show(client, bufnr, params.position, result)
  end, bufnr)
end

-- `delay` is how long the cursor must rest, in milliseconds.
function M.enable(client, bufnr, delay)
  vim.api.nvim_clear_autocmds({ group = GROUP, buffer = bufnr })
  vim.api.nvim_create_autocmd("CursorMoved", { group = GROUP, buffer = bufnr, callback = function()
    if timer then timer:stop() end
    timer = vim.defer_fn(function() ask(client, bufnr) end, delay)
  end })
end

return M
