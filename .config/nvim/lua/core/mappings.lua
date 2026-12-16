vim.g.mapleader = " "
vim.g.maplocalleader = "\\"
vim.keymap.set("n", "-", vim.cmd.Ex) -- need nvim 0.8+
vim.keymap.set("i", "jk", "<ESC>")

local repeat_move = require("core.repeat_move")
repeat_move.setup()

local newer_commit, older_commit = repeat_move.pair(
  function() require("commit_cursor").newer() end,
  function() require("commit_cursor").older() end
)
vim.keymap.set("n", "[g", older_commit, { desc = "Commit cursor: older commit" })
vim.keymap.set("n", "]g", newer_commit, { desc = "Commit cursor: newer commit" })
vim.keymap.set("n", "<leader>gw", function() require("commit_cursor").reset() end, { desc = "Commit cursor: back to working tree" })
vim.keymap.set("n", "<leader>gp", function() require("commit_cursor.panel").toggle() end, { desc = "Commit cursor: toggle the changes panel" })

-- LSP keybindings using Telescope (applied when LSP attaches)
vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("UserLspKeymaps", { clear = true }),
  callback = function(ev)
    local opts = { buffer = ev.buf }
    local telescope = require("telescope.builtin")

    vim.keymap.set("n", "<leader>cd", telescope.lsp_definitions, vim.tbl_extend("force", opts, { desc = "Go to definition" }))
    vim.keymap.set("n", "<leader>cr", telescope.lsp_references, vim.tbl_extend("force", opts, { desc = "Find references" }))
    vim.keymap.set("n", "<leader>ci", telescope.lsp_implementations, vim.tbl_extend("force", opts, { desc = "Go to implementation" }))
    vim.keymap.set("n", "<leader>cy", telescope.lsp_type_definitions, vim.tbl_extend("force", opts, { desc = "Go to type definition" }))
    vim.keymap.set("n", "<leader>sd", telescope.lsp_document_symbols, vim.tbl_extend("force", opts, { desc = "Document symbols" }))
    vim.keymap.set("n", "<leader>sw", telescope.lsp_workspace_symbols, vim.tbl_extend("force", opts, { desc = "Workspace symbols" }))

    vim.keymap.set("n", "<leader>cR", vim.lsp.buf.rename, vim.tbl_extend("force", opts, { desc = "Rename symbol" }))
    vim.keymap.set("n", "<leader>ca", vim.lsp.buf.code_action, vim.tbl_extend("force", opts, { desc = "Code action" }))
    vim.keymap.set("n", "<leader>cs", vim.lsp.buf.signature_help, vim.tbl_extend("force", opts, { desc = "Signature help" }))
  end,
})

