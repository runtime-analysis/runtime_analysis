-- A `gf` that goes to a class. On a constant it opens where the class is declared. On a variable, a
-- parameter or a call it opens the class the recording saw there, and for an Array the class it
-- held. Where the language server knows no class, the key does what it did before.

local M = {}

local TAKEN = "runtime_analysis_class_key"

local function client_for(bufnr)
  return vim.lsp.get_clients({ bufnr = bufnr, name = "runtime_analysis" })[1]
end

-- The first place is opened, with the jump list and the tag stack able to come back. When the
-- recording saw several classes, they are all in the location list.
local function open(client, places)
  vim.lsp.util.show_document(places[1], client.offset_encoding, { focus = true })
  if #places == 1 then return end
  local items = vim.lsp.util.locations_to_items(places, client.offset_encoding)
  vim.fn.setloclist(0, {}, " ", { title = "Classes seen here", items = items })
  vim.notify(("ra: %d classes were seen here. :lopen lists them"):format(#places))
end

local function feed(keys, remap)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, true, true), remap and "m" or "n", false)
end

-- A mapping another plugin gave the key is run as it was written: its Lua function, or its keys
-- with <SID> pointed back at the script that defined it.
local function replay(prior)
  local expr = prior.expr == 1
  if prior.callback and not expr then return prior.callback() end
  local keys = prior.callback and prior.callback() or prior.rhs:gsub("<[Ss][Ii][Dd]>", "<SNR>" .. (prior.sid or 0) .. "_")
  if expr and not prior.callback then keys = vim.api.nvim_eval(keys) end
  feed(keys, prior.noremap ~= 1)
end

local function as_before(key, prior)
  if prior.callback or (prior.rhs and prior.rhs ~= "") then return replay(prior) end
  local ok, problem = pcall(vim.cmd, "normal! " .. key)
  if not ok then vim.notify(tostring(problem):gsub("^.-(E%d+:)", "%1"), vim.log.levels.ERROR) end
end

local function go(key, prior)
  local bufnr = vim.api.nvim_get_current_buf()
  local client = client_for(bufnr)
  if not client then return as_before(key, prior) end
  local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
  client:request("textDocument/typeDefinition", params, function(_, places)
    if type(places) == "table" and #places > 0 then open(client, places) else as_before(key, prior) end
  end, bufnr)
end

-- Takes `key` in a buffer, once. The language server can attach again after a restart, and the
-- mapping that is remembered must stay the one from before this plugin.
function M.enable(bufnr, key)
  bufnr = bufnr == 0 and vim.api.nvim_get_current_buf() or bufnr
  if vim.b[bufnr][TAKEN] then return end
  vim.b[bufnr][TAKEN] = key
  local prior = vim.api.nvim_buf_call(bufnr, function() return vim.fn.maparg(key, "n", false, true) end)
  vim.keymap.set("n", key, function() go(key, prior) end, { buffer = bufnr, desc = "Go to the class under the cursor" })
end

return M
