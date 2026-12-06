-- Attaches Ruby buffers to `ra lsp`, the language server that answers from the recording: hover, the
-- way to a class, code lens, references, implementations and diagnostics. Neovim starts one server
-- per project and reuses it for every buffer under the same root.

local project = require("runtime_analysis.project")

local M = {}

local config = {
  inlay_hints = true, -- show observed types beside parameters, assignments and signatures
  code_lens = true,   -- show how many examples reached each method, with a lens to record them again
  value_popup = 500,  -- milliseconds the cursor rests on a value before its popup shows. false for none.
  hover_key = "K",    -- shows the same on demand, and the method when not on a value. false to leave the key.
  class_key = "gf",   -- goes to the class under the cursor, or does what the key did before. false to leave the key.
}

function M.setup(options)
  config = vim.tbl_extend("force", config, options or {})
end

function M.attach(bufnr)
  if vim.bo[bufnr].buftype ~= "" or vim.api.nvim_buf_get_name(bufnr) == "" then return end
  local root = project.root(bufnr)
  if not project.has_recording(root) then return end
  vim.lsp.start({
    name = "runtime_analysis",
    cmd = vim.list_extend(project.ra(root), { "lsp" }),
    cmd_cwd = root, -- the recording and the bundle are found from here, wherever Neovim was started
    root_dir = root,
    on_init = function(client) require("runtime_analysis.inline").enable(client) end,
    on_attach = function(client, attached)
      if config.inlay_hints then vim.lsp.inlay_hint.enable(true, { bufnr = attached }) end
      if config.code_lens and client:supports_method("textDocument/codeLens") then
        require("runtime_analysis.lens").enable(attached)
      end
      if config.value_popup then require("runtime_analysis.value_popup").enable(client, attached, config.value_popup) end
      if config.class_key then require("runtime_analysis.go_to_class").enable(attached, config.class_key) end
      if config.hover_key and vim.fn.maparg(config.hover_key, "n") == "" then
        vim.keymap.set("n", config.hover_key, vim.lsp.buf.hover, { buffer = attached, desc = "What the recording knows" })
      end
    end,
  }, { bufnr = bufnr })
end

-- Shows or hides the inline types in every buffer attached to the server, and in ones attached later.
function M.toggle_types()
  config.inlay_hints = not config.inlay_hints
  for _, client in ipairs(vim.lsp.get_clients({ name = "runtime_analysis" })) do
    for bufnr in pairs(client.attached_buffers) do
      vim.lsp.inlay_hint.enable(config.inlay_hints, { bufnr = bufnr })
    end
  end
  vim.notify("ra: types " .. (config.inlay_hints and "shown" or "hidden"))
end

-- For buffers that were open before the plugin loaded.
function M.attach_open_buffers()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].filetype == "ruby" then M.attach(bufnr) end
  end
end

local function related_places(diagnostic)
  local lsp = diagnostic.user_data and diagnostic.user_data.lsp
  return lsp and lsp.relatedInformation
end

local function trail_items(diagnostic, places)
  local raised = vim.split(diagnostic.message, "\n")[1]
  local items = { { bufnr = diagnostic.bufnr, lnum = diagnostic.lnum + 1, text = raised } }
  for _, place in ipairs(places) do
    local start = place.location.range.start
    table.insert(items, { filename = vim.uri_to_fname(place.location.uri), lnum = start.line + 1, text = place.message })
  end
  return items
end

-- Puts the trail of the diagnostic on the cursor's line in the location list: the line that raised,
-- then each place the nil passed through, ending at the method it came from.
function M.trail()
  local line = vim.api.nvim_win_get_cursor(0)[1] - 1
  for _, diagnostic in ipairs(vim.diagnostic.get(0, { lnum = line })) do
    local places = related_places(diagnostic)
    if places then
      vim.fn.setloclist(0, {}, " ", { title = "Nil trail", items = trail_items(diagnostic, places) })
      return vim.cmd.lopen()
    end
  end
  vim.notify("No recorded trail on this line", vim.log.levels.INFO)
end

return M
