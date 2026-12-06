-- Every tool in one menu: pick a tool, pick what to ask it about, read the answer. The picking is
-- vim.ui.select, so it is whatever picker the editor has: Telescope, fzf-lua, snacks, or the plain
-- numbered list.

local project = require("runtime_analysis.project")

local M = {}

local RECORDED = { methods = true, classes = true, namespaces = true }
local EVERYTHING = { name = "", note = "everything recorded" }

local function ra(root, args, done)
  vim.system(vim.list_extend(project.ra(root), args), { cwd = root, text = true }, vim.schedule_wrap(done))
end

local function tool_label(tool)
  return string.format("%-24s %s%s", tool.name, tool.description, tool.pro and " (Pro)" or "")
end

local function name_label(item)
  return item.note ~= "" and (item.name .. "  " .. item.note) or item.name
end

-- An answer is read in a window of its own, opened below. Paths in it are relative to the project,
-- so the window's directory is the project's and Enter on `file:line` goes there.
local function show(root, asked, result)
  local wrap = require("runtime_analysis.text").wrap
  local lines = vim.split(vim.trim(result.stdout or ""), "\n", { plain = true })
  local said = vim.trim((result.stderr or ""):gsub("^ra: ", ""))
  if said ~= "" then
    if lines[1] ~= "" then table.insert(lines, "") end
    vim.list_extend(lines, wrap(said, math.max(vim.o.columns - 4, 20)))
  end
  vim.cmd("botright " .. math.min(math.max(#lines, 3), 18) .. "new")
  vim.cmd("lcd " .. vim.fn.fnameescape(root))
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  for option, value in pairs({ buftype = "nofile", bufhidden = "wipe", swapfile = false, modifiable = false,
                               filetype = "runtime_analysis" }) do
    vim.bo[buf][option] = value
  end
  pcall(vim.api.nvim_buf_set_name, buf, "ra " .. asked)
  vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = buf, desc = "Close this answer" })
  vim.keymap.set("n", "<cr>", "gF", { buffer = buf, desc = "Go to the file and line under the cursor" })
end

local function answer(root, tool, argument)
  local args = { tool.name }
  if argument and argument ~= "" then table.insert(args, argument) end
  ra(root, args, function(result) show(root, table.concat(args, " "), result) end)
end

-- A method, class or namespace is picked from the ones the recording holds.
local function pick_recorded(root, tool, done)
  ra(root, { "completion", tool.argument.completes }, function(result)
    local names = tool.argument.required and {} or { EVERYTHING }
    for line in (result.stdout or ""):gmatch("[^\n]+") do
      local name, note = line:match("^([^\t]*)\t?(.*)$")
      table.insert(names, { name = name, note = note })
    end
    vim.ui.select(names, { prompt = tool.name .. ": " .. tool.argument.name, format_item = name_label },
      function(choice) if choice then done(choice.name) end end)
  end)
end

-- A file or directory starts as the one being edited, and can be typed over. What only the person
-- can say starts empty.
local function type_path(root, tool, bufnr, done)
  local file = vim.api.nvim_buf_get_name(bufnr)
  local here = vim.startswith(file, root .. "/") and file:sub(#root + 2) or ""
  if tool.argument.completes == "directories" then here = vim.fs.dirname(here) end
  if tool.argument.completes == "" then here = "" end
  vim.ui.input({ prompt = tool.name .. " " .. tool.argument.name .. ": ", default = here },
    function(typed) if typed then done(typed) end end)
end

local function ask(root, tool, bufnr)
  local done = function(argument) answer(root, tool, argument) end
  if not tool.argument or tool.argument == vim.NIL then return done(nil) end
  if RECORDED[tool.argument.completes] then return pick_recorded(root, tool, done) end
  type_path(root, tool, bufnr, done)
end

function M.open()
  local bufnr = vim.api.nvim_get_current_buf()
  local root = project.root(bufnr)
  ra(root, { "tools", "--json" }, function(result)
    local ok, tools = pcall(vim.json.decode, result.stdout or "")
    if not ok or type(tools) ~= "table" then
      return vim.notify("ra: " .. vim.trim(result.stderr or "the tools could not be listed"), vim.log.levels.WARN)
    end
    vim.ui.select(tools, { prompt = "Ask the recording", format_item = tool_label }, function(tool)
      if tool then ask(root, tool, bufnr) end
    end)
  end)
end

return M
