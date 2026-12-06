-- Shows a place in a window while the cursor stays somewhere else, the way a quickfix preview does.
-- The window can be put back as it was, or left on what it shows.

local M = {}

local NAMESPACE = vim.api.nvim_create_namespace("runtime_analysis_preview")
local session = nil

local function clear_mark()
  if session and session.marked and vim.api.nvim_buf_is_valid(session.marked) then
    vim.api.nvim_buf_clear_namespace(session.marked, NAMESPACE, 0, -1)
  end
end

-- Buffers that exist only because they were previewed are closed again, except one to keep.
local function drop_created(keep)
  for buf in pairs(session.created) do
    if buf ~= keep and vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, {}) end
  end
end

function M.active()
  return session ~= nil
end

function M.start(window)
  vim.api.nvim_set_hl(0, "RuntimeAnalysisFrame", { link = "Visual", default = true })
  session = { win = window, buf = vim.api.nvim_win_get_buf(window), created = {},
              view = vim.api.nvim_win_call(window, vim.fn.winsaveview) }
end

function M.show(path, line)
  if not (session and vim.api.nvim_win_is_valid(session.win)) then return end
  local existed = vim.fn.bufexists(path) == 1
  local buf = vim.fn.bufadd(path)
  if not existed then session.created[buf] = true end
  vim.fn.bufload(buf)
  clear_mark()
  vim.api.nvim_win_set_buf(session.win, buf)
  local at = math.min(math.max(line or 1, 1), vim.api.nvim_buf_line_count(buf))
  vim.api.nvim_win_set_cursor(session.win, { at, 0 })
  vim.api.nvim_win_call(session.win, function() vim.cmd("normal! zz") end)
  vim.api.nvim_buf_set_extmark(buf, NAMESPACE, at - 1, 0, { line_hl_group = "RuntimeAnalysisFrame" })
  session.marked, session.shown = buf, buf
end

-- Puts the window back on the buffer and view it had when the preview started.
function M.cancel()
  if not session then return end
  clear_mark()
  if vim.api.nvim_win_is_valid(session.win) and vim.api.nvim_buf_is_valid(session.buf) then
    vim.api.nvim_win_set_buf(session.win, session.buf)
    vim.api.nvim_win_call(session.win, function() vim.fn.winrestview(session.view) end)
  end
  drop_created(nil)
  session = nil
end

-- Leaves the window on what it shows and returns it, for the caller to move the cursor there.
function M.accept()
  if not session then return nil end
  clear_mark()
  if session.shown and vim.api.nvim_buf_is_valid(session.shown) then vim.bo[session.shown].buflisted = true end
  drop_created(session.shown)
  local window = session.win
  session = nil
  return window
end

return M
