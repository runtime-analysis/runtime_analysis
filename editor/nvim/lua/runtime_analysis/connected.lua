-- A sidebar listing what is connected to the code under the cursor by recorded calls: the methods
-- that reach it and the methods it reaches, nearest first, each heading with how many files that is. With the cursor inside a method it shows
-- that method alone; outside any method it shows the whole file. It follows the buffer and the
-- cursor, asking `ra whats_connected` and redrawing.

local project = require("runtime_analysis.project")
local preview = require("runtime_analysis.preview")

local M = {}

local NAMESPACE = vim.api.nvim_create_namespace("runtime_analysis_connected")
local GROUP = "runtime_analysis_connected"

-- Change any of these with require("runtime_analysis.connected").setup({ ... }).
local config = {
  width = 64,        -- columns
  depth = "all",     -- how many files away to follow: a number, or "all"
  debounce = 150,    -- milliseconds the cursor must rest before asking
  theme = "vivid",   -- "vivid": the sidebar's own palette. "scheme": follow the colour scheme's groups.
  heat = { warm = 100, hot = 1000 }, -- call counts at which the number at the right changes colour
  highlights = {},   -- group name -> highlight definition, applied over the theme
}

-- Every colour is a highlight group. A theme gives each group a definition, and anything in
-- setup({ highlights = ... }) is applied over it.
--
-- "vivid" is the palette of the code samples on the website (VS Code's Dark+ and Light+), chosen by
-- 'background'. It spends colour where it carries meaning: namespace against class, directory against
-- file, callers against callees, and a call count that warms as it grows.
local VIVID = {
  dark = {
    RuntimeAnalysisCallers = { fg = "#569CD6", bold = true },
    RuntimeAnalysisCallees = { fg = "#C586C0", bold = true },
    RuntimeAnalysisTally = { fg = "#6A9955" },
    RuntimeAnalysisNamespace = { fg = "#2E8B7A" },
    RuntimeAnalysisClass = { fg = "#4EC9B0" },
    RuntimeAnalysisMethod = { fg = "#DCDCAA" },
    RuntimeAnalysisBangMethod = { fg = "#FF7B72" },
    RuntimeAnalysisPredicateMethod = { fg = "#9CDCFE" },
    RuntimeAnalysisClassMethod = { fg = "#D2A8FF" },
    RuntimeAnalysisClassBangMethod = { fg = "#FF7B72", bold = true },
    RuntimeAnalysisClassPredicateMethod = { fg = "#9CDCFE", bold = true },
    RuntimeAnalysisDirectory = { fg = "#6E7681" },
    RuntimeAnalysisFile = { fg = "#CE9178" },
    RuntimeAnalysisLine = { fg = "#B5CEA8" },
    RuntimeAnalysisCalls = { fg = "#6E7681" },
    RuntimeAnalysisCallsWarm = { fg = "#DCDCAA" },
    RuntimeAnalysisCallsHot = { fg = "#F0883E", bold = true },
    RuntimeAnalysisMessage = { fg = "#6A9955", italic = true },
  },
  light = {
    RuntimeAnalysisCallers = { fg = "#0000FF", bold = true },
    RuntimeAnalysisCallees = { fg = "#AF00DB", bold = true },
    RuntimeAnalysisTally = { fg = "#008000" },
    RuntimeAnalysisNamespace = { fg = "#5B9FB0" },
    RuntimeAnalysisClass = { fg = "#267F99" },
    RuntimeAnalysisMethod = { fg = "#795E26" },
    RuntimeAnalysisBangMethod = { fg = "#CD3131" },
    RuntimeAnalysisPredicateMethod = { fg = "#0070C1" },
    RuntimeAnalysisClassMethod = { fg = "#AF00DB" },
    RuntimeAnalysisClassBangMethod = { fg = "#CD3131", bold = true },
    RuntimeAnalysisClassPredicateMethod = { fg = "#0070C1", bold = true },
    RuntimeAnalysisDirectory = { fg = "#8E8E8E" },
    RuntimeAnalysisFile = { fg = "#A31515" },
    RuntimeAnalysisLine = { fg = "#098658" },
    RuntimeAnalysisCalls = { fg = "#8E8E8E" },
    RuntimeAnalysisCallsWarm = { fg = "#795E26" },
    RuntimeAnalysisCallsHot = { fg = "#CD3131", bold = true },
    RuntimeAnalysisMessage = { fg = "#008000", italic = true },
  },
}

-- "scheme" links each group to a standard one, so the sidebar looks like the rest of the editor. A
-- table borrows another group's colour and adds to it.
local SCHEME = {
  RuntimeAnalysisCallers = "Title",
  RuntimeAnalysisCallees = "Title",
  RuntimeAnalysisTally = "Comment",
  RuntimeAnalysisNamespace = "Type",
  RuntimeAnalysisClass = "Type",
  RuntimeAnalysisMethod = "Function",
  RuntimeAnalysisBangMethod = "DiagnosticWarn",
  RuntimeAnalysisPredicateMethod = "Boolean",
  RuntimeAnalysisClassMethod = "Special",
  RuntimeAnalysisClassBangMethod = { like = "DiagnosticWarn", bold = true },
  RuntimeAnalysisClassPredicateMethod = { like = "Boolean", bold = true },
  RuntimeAnalysisDirectory = "Comment",
  RuntimeAnalysisFile = "Comment",
  RuntimeAnalysisLine = "LineNr",
  RuntimeAnalysisCalls = "Number",
  RuntimeAnalysisCallsWarm = "Number",
  RuntimeAnalysisCallsHot = { like = "Number", bold = true },
  RuntimeAnalysisMessage = "Comment",
}

-- The group for a method, from how it is called (# or .) and how its name ends.
local METHOD_GROUPS = {
  ["#"] = { [""] = "RuntimeAnalysisMethod", ["!"] = "RuntimeAnalysisBangMethod", ["?"] = "RuntimeAnalysisPredicateMethod" },
  ["."] = { [""] = "RuntimeAnalysisClassMethod", ["!"] = "RuntimeAnalysisClassBangMethod",
            ["?"] = "RuntimeAnalysisClassPredicateMethod" },
}

local function method_group(separator, name)
  local ending = name:match("[!?]$") or ""
  return (METHOD_GROUPS[separator] or METHOD_GROUPS["#"])[ending]
end

local function borrowed(definition)
  local colours = vim.api.nvim_get_hl(0, { name = definition.like, link = false })
  local extra = vim.tbl_extend("force", {}, definition)
  extra.like = nil
  return vim.tbl_extend("force", { fg = colours.fg, ctermfg = colours.ctermfg }, extra)
end

local function theme_definitions()
  if config.theme ~= "scheme" then
    return VIVID[vim.o.background == "light" and "light" or "dark"]
  end
  local definitions = {}
  for group, target in pairs(SCHEME) do
    definitions[group] = type(target) == "string" and { link = target } or borrowed(target)
  end
  return definitions
end

local function apply_highlights()
  for group, definition in pairs(theme_definitions()) do
    vim.api.nvim_set_hl(0, group, definition)
  end
  for group, definition in pairs(config.highlights) do
    vim.api.nvim_set_hl(0, group, definition)
  end
end

-- `stack` is set while the sidebar shows one call stack to step through instead of the connections.
local state = { buf = nil, win = nil, target = nil, file = nil, root = nil,
                places = {}, cache = {}, shown = nil, request = 0, timer = nil, help = false, stack = nil }

local HELP = {
  connections = {
    "<CR>: open the method",
    "o: step through the call stack to it",
    "1 2 3: follow that many files away",
    "a: follow all the way",
    "q: close",
  },
  stack = {
    "j k: move, showing each frame",
    "<CR>: open the frame and stay there",
    "<Esc>: back to where you were",
    "q: close",
  },
}

-- The first lines, the way NERDTree does it: a pointer to the help, or the help itself.
local function help_lines(lines, marks)
  local text = { '" Press ? for help' }
  if state.help then
    text = { '" Runtime Analysis', '" ================' }
    for _, key in ipairs(HELP[state.stack and "stack" or "connections"]) do table.insert(text, '" ' .. key) end
    table.insert(text, '" ?: close help')
  end
  for _, line in ipairs(text) do
    table.insert(lines, line)
    table.insert(marks, { line = #lines - 1, col = 0, opts = { end_col = #line, hl_group = "RuntimeAnalysisMessage" } })
  end
  table.insert(lines, "")
end

local function sidebar_open()
  return state.win and vim.api.nvim_win_is_valid(state.win)
end

-- The answer's blocks: an optional "lines 12 to 30" naming the method in scope, then a heading and
-- a table for each direction.
local function parse(document)
  local sections, first, last = {}, nil, nil
  for _, block in ipairs(document.blocks or {}) do
    local text = block.type == "text" and block.lines and block.lines[1]
    if text and text:match("^lines %d+ to %d+$") then
      first, last = text:match("^lines (%d+) to (%d+)$")
    elseif text then
      table.insert(sections, { heading = text, rows = {} })
    elseif block.type == "table" and sections[#sections] then
      sections[#sections].rows = block.rows or {}
    end
  end
  return { title = document.title, summary = document.summary or "", sections = sections,
           first = tonumber(first), last = tonumber(last) }
end

local function draw(lines, marks, places)
  if not (state.buf and vim.api.nvim_buf_is_valid(state.buf)) then return end
  vim.bo[state.buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.bo[state.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(state.buf, NAMESPACE, 0, -1)
  for _, mark in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(state.buf, NAMESPACE, mark.line, mark.col or 0, mark.opts)
  end
  state.places = places
end

-- The sidebar does not wrap, and it is as narrow as the screen makes it, so a message is broken to
-- the width it has now.
local function message(text)
  text = vim.split(text, "\n", { plain = true })[1] or ""
  local width = state.win and vim.api.nvim_win_is_valid(state.win) and vim.api.nvim_win_get_width(state.win)
  local lines = require("runtime_analysis.text").wrap(text, width or config.width)
  local marks = {}
  for index, line in ipairs(lines) do
    table.insert(marks, { line = index - 1, opts = { end_col = #line, hl_group = "RuntimeAnalysisMessage" } })
  end
  state.shown = nil
  draw(#lines > 0 and lines or { "" }, marks, {})
end

local function mark(marks, line, from, to, group)
  table.insert(marks, { line = line, col = from, opts = { end_col = to, hl_group = group } })
end

local function calls_group(calls)
  local count = tonumber(calls) or 0
  if count >= config.heat.hot then return "RuntimeAnalysisCallsHot" end
  return count >= config.heat.warm and "RuntimeAnalysisCallsWarm" or "RuntimeAnalysisCalls"
end

-- One row: indented a step per file crossed, Namespace::Class#method, then directory/file:line, with
-- the call count as virtual text at the end of the line. The row remembers where the method is
-- defined, for Enter.
local function row_line(row, lines, marks, places, section)
  local identity, path, line_number, hops, calls = row[1], row[2], row[3], tonumber(row[4]) or 1, row[5] or ""
  local indent = string.rep("  ", hops + 1)
  local class, separator, name = identity:match("^(.-)([#.])(.+)$")
  class, separator, name = class or "", separator or "#", name or identity
  local namespace = class:match("^(.*::)") or ""
  local file = path
  path = path:match(".*/gems/(.+)$") or path -- a gem's file is shown from the gem's own directory
  local directory = path:match("^(.*/)") or ""
  local text = indent .. identity .. "  " .. path .. (line_number and (":" .. line_number) or "")
  table.insert(lines, text)
  local line, at, path_at = #lines - 1, #indent, #indent + #identity + 2
  places[#lines] = { file = file, line = tonumber(line_number), identity = identity, section = section }
  mark(marks, line, at, at + #namespace, "RuntimeAnalysisNamespace")
  mark(marks, line, at + #namespace, at + #class, "RuntimeAnalysisClass")
  mark(marks, line, at + #class, at + #identity, method_group(separator, name))
  mark(marks, line, path_at, path_at + #directory, "RuntimeAnalysisDirectory")
  mark(marks, line, path_at + #directory, path_at + #path, "RuntimeAnalysisFile")
  mark(marks, line, path_at + #path, #text, "RuntimeAnalysisLine")
  table.insert(marks, { line = line, opts = { virt_text = { { tostring(calls), calls_group(calls) } }, virt_text_pos = "right_align" } })
end

local function file_count(rows)
  local seen, count = {}, 0
  for _, row in ipairs(rows) do
    if not seen[row[2]] then seen[row[2]], count = true, count + 1 end
  end
  return count == 1 and "1 file" or (count .. " files")
end

-- "reaches unlock_next (3 files)" above the callers, "unlock_next reaches (5 files)" above the callees.
local function heading_line(section, subject, lines, marks)
  local words = section.heading == "reaches it" and ("▲ reaches " .. subject) or ("▼ " .. subject .. " reaches")
  local tally = "  (" .. file_count(section.rows) .. ")"
  table.insert(lines, words .. tally)
  mark(marks, #lines - 1, 0, #words, section.heading == "reaches it" and "RuntimeAnalysisCallers" or "RuntimeAnalysisCallees")
  mark(marks, #lines - 1, #words, #words + #tally, "RuntimeAnalysisTally")
end

local function show(answer)
  if state.shown == answer then return end
  local subject = answer.first and (answer.title:match("[#.]([^#.]+)$") or answer.title) or "this file"
  local lines, marks, places = {}, {}, {}
  help_lines(lines, marks)
  for _, section in ipairs(answer.sections) do
    heading_line(section, subject, lines, marks)
    for _, row in ipairs(section.rows) do
      row_line(row, lines, marks, places, section.heading)
    end
    table.insert(lines, "")
  end
  draw(lines, marks, places)
  state.shown = answer
end

local function cache_key(file, line)
  return table.concat({ file, line, config.depth }, ":")
end

-- An answer for a method holds for every line of that method; one for the whole file, only for the
-- line that was asked about.
local function remember(file, line, answer)
  for covered = answer.first or line, answer.last or line do
    state.cache[cache_key(file, covered)] = answer
  end
end

local function query(root, file, line)
  state.request = state.request + 1
  local request = state.request
  local asked = { "whats_connected", file, "--line", tostring(line), "--json", "--top", "all" }
  local command = vim.list_extend(project.ra(root), asked)
  if config.depth ~= "all" then
    vim.list_extend(command, { "--depth", tostring(config.depth) })
  end
  vim.system(command, { cwd = root, text = true }, vim.schedule_wrap(function(result)
    if request ~= state.request or state.stack then return end -- the cursor moved on while ra was answering
    if result.code ~= 0 then
      return message(vim.trim((result.stderr or ""):gsub("^ra: ", "")))
    end
    local ok, document = pcall(vim.json.decode, result.stdout)
    if not ok then return message("ra returned something that is not JSON") end
    local answer = parse(document)
    remember(file, line, answer)
    show(answer)
  end))
end

-- Show what is connected to the cursor's line in the window being followed.
function M.refresh()
  if state.stack then return end
  if not (sidebar_open() and state.file and state.target and vim.api.nvim_win_is_valid(state.target)) then return end
  local line = vim.api.nvim_win_get_cursor(state.target)[1]
  local cached = state.cache[cache_key(state.file, line)]
  if cached then
    state.request = state.request + 1 -- drop any answer still on its way
    return show(cached)
  end
  query(state.root, state.file, line)
end

local function refresh_soon()
  if state.timer then state.timer:stop() end
  state.timer = vim.defer_fn(M.refresh, config.debounce)
end

local function followable(bufnr)
  return sidebar_open() and bufnr ~= state.buf and vim.bo[bufnr].buftype == "" and vim.api.nvim_buf_get_name(bufnr) ~= ""
end

-- Called on every buffer change. Ignores the sidebar itself, unnamed buffers and special buffers.
function M.follow(bufnr, window)
  if state.stack or not followable(bufnr) then return end
  local name = vim.api.nvim_buf_get_name(bufnr)
  state.target = window or vim.api.nvim_get_current_win()
  local root = project.root(bufnr)
  local file = vim.startswith(name, root .. "/") and name:sub(#root + 2) or name
  if file ~= state.file or root ~= state.root then
    state.file, state.root = file, root
    message("asking ra…")
  end
  M.refresh()
end

-- Open the method under the cursor, at its definition, in the window the sidebar is following.
local function jump()
  local place = state.places[vim.api.nvim_win_get_cursor(0)[1]]
  if not place then return end
  local target = state.target and vim.api.nvim_win_is_valid(state.target) and state.target
  if target then vim.api.nvim_set_current_win(target) else vim.cmd("wincmd l") end
  local path = vim.startswith(place.file, "/") and place.file or (state.root .. "/" .. place.file)
  vim.cmd.edit(vim.fn.fnameescape(path))
  if place.line then
    pcall(vim.api.nvim_win_set_cursor, 0, { place.line, 0 })
    vim.cmd("normal! zz")
  end
end

local function absolute(file)
  return vim.startswith(file, "/") and file or (state.root .. "/" .. file)
end

local function cursor_place()
  return state.places[vim.api.nvim_win_get_cursor(state.win)[1]]
end

-- The stack, one frame a line. The window being followed shows the frame under the cursor.
local function draw_stack()
  local stack = state.stack
  local lines, marks, places = {}, {}, {}
  help_lines(lines, marks)
  local heading = "◆ stack to " .. (stack.title:match("[#.]([^#.]+)$") or stack.title)
  table.insert(lines, heading .. "  (" .. stack.summary:gsub(" through %S+", "") .. ")")
  mark(marks, #lines - 1, 0, #heading, "RuntimeAnalysisCallees")
  mark(marks, #lines - 1, #heading, #lines[#lines], "RuntimeAnalysisTally")
  for _, frame in ipairs(stack.frames) do
    row_line({ frame[1], frame[2], frame[3], 0 }, lines, marks, places)
  end
  draw(lines, marks, places)
end

local function show_frame()
  local place = state.stack and cursor_place()
  if place then preview.show(absolute(place.file), place.line) end
end

-- Start on the frame for the row the stack was asked from, or the last frame when it is not in it.
local function enter_stack(document, asked)
  local frames = {}
  for _, block in ipairs(document.blocks or {}) do
    if block.type == "table" then frames = block.rows or {} end
  end
  if #frames == 0 then return message("no recorded call stack for this row") end
  state.stack = { title = document.title, summary = document.summary or "", frames = frames,
                  back = vim.api.nvim_win_get_cursor(state.win) }
  preview.start(state.target)
  draw_stack()
  local at = #state.places
  for line, place in pairs(state.places) do
    if place.identity == asked.identity then at = line end
  end
  vim.api.nvim_win_set_cursor(state.win, { at, 0 })
  show_frame()
end

local function leave_stack()
  local back = state.stack.back
  state.stack, state.shown = nil, nil
  return back
end

-- The stack leads to the deeper of the two methods and passes through the other: a row above the
-- subject reaches it, a row beneath is reached from it. With the whole file in view there is no subject.
local function stack_ends(place)
  local subject = state.shown and state.shown.first and state.shown.title
  if not subject then return place.identity, nil end
  if place.section == "reaches it" then return subject, place.identity end
  return place.identity, subject
end

local function ask_stack(place, method, through)
  local command = vim.list_extend(project.ra(state.root), { "call_stack", method, "--json", "--top", "all" })
  if through then vim.list_extend(command, { "--through", through }) end
  vim.system(command, { cwd = state.root, text = true }, vim.schedule_wrap(function(result)
    if not sidebar_open() or state.stack then return end
    local ok, document = pcall(vim.json.decode, result.stdout or "")
    if result.code == 0 and ok then return enter_stack(document, place) end
    -- The subject may be an example rather than a method, which no stack can pass through.
    if through then return ask_stack(place, place.identity, nil) end
    message(vim.trim((result.stderr or ""):gsub("^ra: ", "")))
  end))
end

local function open_stack()
  local place = not state.stack and cursor_place()
  if not (place and place.identity) or vim.startswith(place.identity, "(") then return end
  if not (state.target and vim.api.nvim_win_is_valid(state.target)) then return end
  ask_stack(place, stack_ends(place))
end

-- Back to the connections, with the followed window as it was before the stack was opened.
local function close_stack()
  if not state.stack then return end
  preview.cancel()
  local back = leave_stack()
  M.refresh()
  pcall(vim.api.nvim_win_set_cursor, state.win, back)
end

-- Stay on the frame being shown, with the cursor in it.
local function accept_frame()
  local window = preview.accept()
  leave_stack()
  if window and vim.api.nvim_win_is_valid(window) then vim.api.nvim_set_current_win(window) end
end

local function toggle_help()
  state.help = not state.help
  if state.stack then return draw_stack() end
  local answer = state.shown
  state.shown = nil
  if answer then show(answer) end
end

local function create_buffer()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = "nofile", "wipe", false
  vim.bo[buf].filetype = "runtime_analysis"
  vim.api.nvim_buf_set_name(buf, "ra://connected")
  vim.keymap.set("n", "<CR>", function()
    if state.stack then accept_frame() else jump() end
  end, { buffer = buf, desc = "Open this method or frame" })
  vim.keymap.set("n", "o", open_stack, { buffer = buf, desc = "Step through the call stack to this method" })
  vim.keymap.set("n", "<Esc>", close_stack, { buffer = buf, desc = "Leave the call stack" })
  vim.keymap.set("n", "?", toggle_help, { buffer = buf, desc = "Show or hide the keys" })
  vim.api.nvim_create_autocmd("CursorMoved", { buffer = buf, callback = show_frame })
  vim.keymap.set("n", "q", M.close, { buffer = buf, desc = "Close the sidebar" })
  for _, depth in ipairs({ "1", "2", "3" }) do
    vim.keymap.set("n", depth, function() M.set_depth(depth) end, { buffer = buf, desc = "Follow " .. depth .. " files away" })
  end
  vim.keymap.set("n", "a", function() M.set_depth("all") end, { buffer = buf, desc = "Follow all the way" })
  return buf
end

local function watch()
  local group = vim.api.nvim_create_augroup(GROUP, { clear = true })
  vim.api.nvim_create_autocmd("BufEnter", { group = group, callback = function(event) M.follow(event.buf) end })
  vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = apply_highlights })
  vim.api.nvim_create_autocmd("CursorMoved", { group = group, callback = function(event)
    if followable(event.buf) and vim.api.nvim_get_current_win() == state.target then refresh_soon() end
  end })
  -- Saving can move every method, so answers remembered by line are dropped.
  vim.api.nvim_create_autocmd("BufWritePost", { group = group, callback = function(event)
    if followable(event.buf) then
      state.cache = {}
      refresh_soon()
    end
  end })
end

-- Opened from a file tree or another special window, there is no file under the cursor to follow,
-- so take the first window on screen that holds one.
local function follow_something(origin)
  M.follow(vim.api.nvim_win_get_buf(origin), origin)
  for _, window in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if state.file then return end
    M.follow(vim.api.nvim_win_get_buf(window), window)
  end
  if not state.file then message("move to a file to see what it is connected to") end
end

function M.setup(options)
  config = vim.tbl_deep_extend("force", config, options or {})
  apply_highlights()
end

function M.open()
  if sidebar_open() then return end
  apply_highlights()
  local origin = vim.api.nvim_get_current_win()
  state.buf = create_buffer()
  vim.cmd("topleft vertical " .. config.width .. "split")
  state.win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.win, state.buf)
  for option, value in pairs({ number = false, relativenumber = false, wrap = false, winfixwidth = true,
                               signcolumn = "no", cursorline = true, foldcolumn = "0" }) do
    vim.wo[state.win][option] = value
  end
  vim.api.nvim_set_current_win(origin)
  watch()
  state.file, state.shown = nil, nil
  follow_something(origin)
end

function M.close()
  if state.stack then
    preview.cancel()
    state.stack = nil
  end
  if sidebar_open() then vim.api.nvim_win_close(state.win, true) end
  pcall(vim.api.nvim_del_augroup_by_name, GROUP)
  state.win, state.buf, state.file, state.shown = nil, nil, nil, nil
end

function M.toggle()
  if sidebar_open() then M.close() else M.open() end
end

function M.set_depth(depth)
  config.depth = depth == "all" and "all" or (tonumber(depth) or "all")
  state.shown = nil
  M.refresh()
end

return M
