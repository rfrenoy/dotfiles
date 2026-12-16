return {
  "lewis6991/gitsigns.nvim",
  event = { "BufReadPre", "BufNewFile" },
  opts = {},
  keys = {
    -- In diff mode, ]c / [c keep jumping between the diff's changes.
    {
      "]c",
      function()
        if vim.wo.diff then
          vim.cmd.normal({ vim.v.count1 .. "]c", bang = true })
        else
          require("gitsigns").nav_hunk("next", { target = "all" })
        end
      end,
      desc = "Next changed block",
    },
    {
      "[c",
      function()
        if vim.wo.diff then
          vim.cmd.normal({ vim.v.count1 .. "[c", bang = true })
        else
          require("gitsigns").nav_hunk("prev", { target = "all" })
        end
      end,
      desc = "Previous changed block",
    },
    { "<leader>gb", function() require("gitsigns").blame_line({ full = true }) end, desc = "Git blame line" },
    {
      "<leader>go",
      function()
        local file = vim.fn.expand("%")
        local line = vim.fn.line(".")
        local blame_output = vim.fn.system(string.format("git blame -L %d,%d --porcelain %s", line, line, file))
        local sha = blame_output:match("^(%x+)")
        if sha and sha ~= string.rep("0", 40) then
          local remote = vim.fn.system("git remote get-url origin"):gsub("%s+$", "")
          local url = remote:gsub("git@github.com:", "https://github.com/"):gsub("%.git$", "")
          vim.ui.open(url .. "/commit/" .. sha)
        else
          vim.notify("No commit info for this line", vim.log.levels.WARN)
        end
      end,
      desc = "Open commit in browser",
    },
  },
}
