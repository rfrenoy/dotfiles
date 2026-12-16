-- A Telescope picker of the files changed at the commit cursor.
local cursor = require("commit_cursor")

local M = {}

local function map_stepping(prompt_bufnr, map)
  local function switch(delta)
    return function()
      if cursor.step(delta) then
        require("telescope.actions").close(prompt_bufnr)
        M.open()
      end
    end
  end
  map({ "i", "n" }, "<C-h>", switch(1), { desc = "older commit" })
  map({ "i", "n" }, "<C-l>", switch(-1), { desc = "newer commit" })
end

function M.open()
  local actions = require("telescope.actions")
  local action_set = require("telescope.actions.set")
  local action_state = require("telescope.actions.state")
  local previewers = require("telescope.previewers")
  local putils = require("telescope.previewers.utils")
  local panel = require("commit_cursor.panel")
  local changes = cursor.changes()
  local root = cursor.root()
  -- Names the preview buffers, so each commit's diffs are cached apart.
  local key = changes.commit and changes.commit.sha or "working-tree"

  require("telescope.pickers")
    .new({}, {
      prompt_title = cursor.describe(changes),
      results_title = "Changed files",
      finder = require("telescope.finders").new_table({
        results = changes.files,
        entry_maker = function(file)
          local name = file.old_path and file.old_path .. " → " .. file.path or file.path
          return {
            value = file,
            ordinal = name,
            path = root .. "/" .. file.path,
            display = function()
              return file.status .. "  " .. name, { { { 0, 1 }, cursor.status_highlight(file.status) } }
            end,
          }
        end,
      }),
      sorter = require("telescope.config").values.file_sorter({}),
      previewer = previewers.new_buffer_previewer({
        title = "Diff",
        get_buffer_by_name = function(_, entry)
          return key .. ":" .. entry.value.path
        end,
        define_preview = function(self, entry)
          putils.job_maker(cursor.diff_command(changes, entry.value), self.state.bufnr, {
            value = key .. ":" .. entry.value.path,
            bufname = self.state.bufname,
            callback = function(bufnr)
              if vim.api.nvim_buf_is_valid(bufnr) then
                putils.highlighter(bufnr, "diff")
              end
            end,
          })
        end,
      }),
      attach_mappings = function(prompt_bufnr, map)
        action_set.select:replace(function(_, type)
          local entry = action_state.get_selected_entry()
          if not entry then
            return
          end
          if vim.fn.filereadable(entry.path) == 0 then
            cursor.warn_missing(changes, entry.value)
            return
          end
          action_set.edit(prompt_bufnr, action_state.select_key_to_edit_key(type))
          panel.open()
        end)
        if changes.commit then
          map({ "i", "n" }, "<C-o>", function()
            local entry = action_state.get_selected_entry()
            if entry then
              actions.close(prompt_bufnr)
              vim.api.nvim_set_current_win(panel.file_window())
              cursor.open_at_commit(changes.commit, entry.value)
              panel.open()
            end
          end, { desc = "open file as in commit" })
        end
        map_stepping(prompt_bufnr, map)
        return true
      end,
    })
    :find()
end

return M
