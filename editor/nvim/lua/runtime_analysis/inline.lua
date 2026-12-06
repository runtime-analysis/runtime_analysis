-- Draws a finding beneath the line it is about: its message, then each related place, such as the
-- methods a nil passed through on its way to the line that raised. Neovim's own float shows the
-- message alone and leaves the related places out.

local M = {}

local HANDLER = "runtime_analysis_inline"
local severity = vim.diagnostic.severity

local config = {
  severity = "WARN", -- the mildest severity drawn beneath the code: ERROR, WARN, INFO or HINT. false draws none.
}

local LOOK = {
  [severity.ERROR] = { icon = "✗", group = "RuntimeAnalysisInlineError", link = "DiagnosticError" },
  [severity.WARN] = { icon = "⚠", group = "RuntimeAnalysisInlineWarn", link = "DiagnosticWarn" },
  [severity.INFO] = { icon = "ℹ", group = "RuntimeAnalysisInlineInfo", link = "DiagnosticInfo" },
  [severity.HINT] = { icon = "·", group = "RuntimeAnalysisInlineHint", link = "DiagnosticHint" },
}
local TITLE = "RuntimeAnalysisInlineTitle"

local marks = {}

local function define_highlights()
  for _, look in pairs(LOOK) do
    vim.api.nvim_set_hl(0, look.group, { link = look.link, default = true })
  end
  vim.api.nvim_set_hl(0, TITLE, { bold = true, default = true })
end

local function wrap(text, width)
  local lines, line = {}, ""
  for word in text:gmatch("%S+") do
    if line ~= "" and vim.fn.strdisplaywidth(line .. " " .. word) > width then
      table.insert(lines, line)
      line = word
    else
      line = line == "" and word or (line .. " " .. word)
    end
  end
  if line ~= "" then table.insert(lines, line) end
  return lines
end

-- The columns left for text in the window showing the buffer, once the code's indentation is taken off.
local function room(bufnr, indent)
  local window = vim.fn.bufwinid(bufnr)
  if window == -1 then return 100 end
  return math.max(40, vim.api.nvim_win_get_width(window) - vim.fn.getwininfo(window)[1].textoff - indent - 6)
end

-- A place as the buffer would call it: a line of its own, a file beside it by name, anything else by
-- its path from the working directory.
local function label(location, bufnr)
  local line = location.range.start.line + 1
  local file = vim.uri_to_fname(location.uri)
  local here = vim.api.nvim_buf_get_name(bufnr)
  if file == here then return "line " .. line end
  if vim.fs.dirname(file) == vim.fs.dirname(here) then return vim.fs.basename(file) .. ":" .. line end
  return vim.fn.fnamemodify(file, ":.") .. ":" .. line
end

local function names(text, place)
  local from, to = text:find(place, 1, true)
  return from ~= nil and not text:sub(to + 1, to + 1):match("%d")
end

-- The related places, one line each. They are left out when the headline already names every one of
-- them, as it does for a nil that came straight from one method.
local function related_lines(diagnostic, bufnr, headline)
  local lsp = diagnostic.user_data and diagnostic.user_data.lsp
  local lines, unnamed = {}, false
  for _, place in ipairs(lsp and lsp.relatedInformation or {}) do
    local where = label(place.location, bufnr)
    unnamed = unnamed or not names(headline, where)
    table.insert(lines, "↳ " .. place.message .. " (" .. where .. ")")
  end
  return unnamed and lines or {}
end

-- The first row of the first paragraph carries the icon and is bold. Rows a paragraph wraps onto
-- are indented under it.
local function rows_for(diagnostic, bufnr)
  local look = LOOK[diagnostic.severity]
  local code = vim.api.nvim_buf_get_lines(bufnr, diagnostic.lnum, diagnostic.lnum + 1, false)[1] or ""
  local indent = #code:match("^%s*")
  local paragraphs = vim.split(diagnostic.message, "\n")
  vim.list_extend(paragraphs, related_lines(diagnostic, bufnr, paragraphs[1]))
  local rows = {}
  for index, paragraph in ipairs(paragraphs) do
    for part, text in ipairs(wrap(paragraph, room(bufnr, indent))) do
      local title = index == 1 and part == 1
      local lead = title and (look.icon .. " ") or (part == 1 and "  " or "    ")
      table.insert(rows, { { string.rep(" ", indent) .. lead .. text, title and { look.group, TITLE } or look.group } })
    end
  end
  return rows
end

local function drawn(diagnostic)
  local floor = config.severity and severity[config.severity]
  return floor and diagnostic.severity <= floor
end

local function show(namespace, bufnr, diagnostics)
  marks[namespace] = marks[namespace] or vim.api.nvim_create_namespace(HANDLER .. "_" .. namespace)
  vim.api.nvim_buf_clear_namespace(bufnr, marks[namespace], 0, -1)
  for _, diagnostic in ipairs(diagnostics) do
    if drawn(diagnostic) then
      vim.api.nvim_buf_set_extmark(bufnr, marks[namespace], diagnostic.lnum, 0, { virt_lines = rows_for(diagnostic, bufnr) })
    end
  end
end

local function hide(namespace, bufnr)
  if marks[namespace] and vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_clear_namespace(bufnr, marks[namespace], 0, -1)
  end
end

function M.setup(options)
  config = vim.tbl_deep_extend("force", config, options or {})
end

-- Turns the drawing on for one language client's diagnostics and leaves every other source as it is.
function M.enable(client)
  define_highlights()
  vim.diagnostic.handlers[HANDLER] = { show = show, hide = hide }
  local namespace = vim.lsp.diagnostic.get_namespace(client.id, false)
  vim.diagnostic.config({ [HANDLER] = true, virtual_text = false, virtual_lines = false }, namespace)
end

vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup(HANDLER, { clear = true }),
  callback = define_highlights,
})

return M
