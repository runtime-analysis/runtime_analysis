-- Commands for Runtime Analysis. Each module is loaded on first use.
vim.api.nvim_create_user_command("Ra", function()
  require("runtime_analysis.menu").open()
end, { desc = "Pick a tool to ask the recording, from all of them" })

vim.keymap.set("n", "<Plug>(Ra)", function()
  require("runtime_analysis.menu").open()
end, { desc = "Pick a tool to ask the recording" })

vim.api.nvim_create_user_command("RaConnected", function()
  require("runtime_analysis.connected").toggle()
end, { desc = "Toggle the list of files connected to this one by recorded calls" })

vim.api.nvim_create_user_command("RaConnectedDepth", function(opts)
  require("runtime_analysis.connected").set_depth(opts.args)
end, { nargs = 1, desc = "How many hops the connected-files list follows: a number, or all" })

vim.api.nvim_create_user_command("RaNilTrail", function()
  require("runtime_analysis.lsp").trail()
end, { desc = "List the trail a nil took to the crash on this line" })

vim.api.nvim_create_user_command("RaRerun", function()
  require("runtime_analysis.rerun").run()
end, { desc = "Record again the examples that reach this file" })

vim.keymap.set("n", "<Plug>(RaRerun)", function()
  require("runtime_analysis.rerun").run()
end, { desc = "Record again the examples that reach this file" })

vim.api.nvim_create_user_command("RaTypes", function()
  require("runtime_analysis.lsp").toggle_types()
end, { desc = "Show or hide the inline types" })

vim.keymap.set("n", "<Plug>(RaTypes)", function()
  require("runtime_analysis.lsp").toggle_types()
end, { desc = "Show or hide the inline types" })

-- <leader>ra opens the menu of every tool, <leader>rc toggles the sidebar, <leader>rr records again
-- and <leader>rt shows or hides the inline types, unless the key is taken or mappings are turned off
-- with vim.g.runtime_analysis_no_mappings. Map <Plug>(Ra), <Plug>(RaConnected), <Plug>(RaRerun) and
-- <Plug>(RaTypes) to use other keys.
if not vim.g.runtime_analysis_no_mappings and vim.fn.maparg("<leader>ra", "n") == "" then
  vim.keymap.set("n", "<leader>ra", "<Plug>(Ra)", { desc = "Pick a tool to ask the recording" })
end

vim.keymap.set("n", "<Plug>(RaConnected)", function()
  require("runtime_analysis.connected").toggle()
end, { desc = "Toggle files connected by recorded calls" })

if not vim.g.runtime_analysis_no_mappings and vim.fn.maparg("<leader>rc", "n") == "" then
  vim.keymap.set("n", "<leader>rc", "<Plug>(RaConnected)", { desc = "Toggle files connected by recorded calls" })
end

if not vim.g.runtime_analysis_no_mappings and vim.fn.maparg("<leader>rr", "n") == "" then
  vim.keymap.set("n", "<leader>rr", "<Plug>(RaRerun)", { desc = "Record again the examples that reach this file" })
end

if not vim.g.runtime_analysis_no_mappings and vim.fn.maparg("<leader>rt", "n") == "" then
  vim.keymap.set("n", "<leader>rt", "<Plug>(RaTypes)", { desc = "Show or hide the inline types" })
end

-- Ruby buffers in a project with a recording are attached to `ra lsp`. Set
-- vim.g.runtime_analysis_no_lsp to keep the sidebar and leave the language server off.
if not vim.g.runtime_analysis_no_lsp then
  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("runtime_analysis_lsp", { clear = true }),
    pattern = "ruby",
    callback = function(event) require("runtime_analysis.lsp").attach(event.buf) end,
  })
  require("runtime_analysis.lsp").attach_open_buffers()
end
