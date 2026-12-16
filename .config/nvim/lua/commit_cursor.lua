local M = {}

local position = 0

local status_highlights = { A = "Added", C = "Added", D = "Removed" }

local function git(args)
  local result = vim.system(vim.list_extend({ "git" }, args), { text = true }):wait()
  if result.code ~= 0 then
    return nil
  end
  return result.stdout
end

local function base_ref()
  local default = git({ "rev-parse", "--abbrev-ref", "origin/HEAD" })
  if default then
    return vim.trim(default)
  end
  for _, ref in ipairs({ "origin/main", "origin/master" }) do
    if git({ "rev-parse", "--verify", "--quiet", ref }) then
      return ref
    end
  end
end

local function recent_commits()
  local format = "--format=%H%x09%h%x09%s"
  local base = base_ref()
  local out = base and git({ "log", "--first-parent", format, base .. "..HEAD" })
  if not out or out == "" then
    out = git({ "log", "--first-parent", format, "-n", "20" }) or ""
  end
  local commits = {}
  for _, line in ipairs(vim.split(out, "\n", { trimempty = true })) do
    local sha, short, subject = line:match("^(%x+)\t(%x+)\t(.*)$")
    table.insert(commits, { sha = sha, short = short, subject = subject })
  end
  return commits
end

local function describe(commits)
  if position == 0 then
    return "Working tree"
  end
  local commit = commits[position]
  local label = position == 1 and "HEAD" or "HEAD~" .. (position - 1)
  return ("%s · %s · %s"):format(label, commit.short, commit.subject)
end

local function step(delta)
  local commits = recent_commits()
  position = math.min(position, #commits)
  local target = position + delta
  if target < 0 or target > #commits then
    local message = delta < 0 and "Already at the working tree"
      or #commits == 0 and "No commits to step through"
      or "Already at the oldest commit: " .. describe(commits)
    vim.notify(message, vim.log.levels.WARN)
    return nil
  end
  position = target
  return commits
end

local function move(delta)
  local commits = step(delta)
  if commits then
    vim.notify(describe(commits))
  end
end

local function changed_files(commit)
  local out = git({ "show", "-z", "--format=", "--name-status", "-M", "--diff-merges=first-parent", commit.sha }) or ""
  local fields = vim.split(out, "\0", { trimempty = true })
  local files = {}
  local i = 1
  while i <= #fields do
    local status = fields[i]:sub(1, 1)
    if status == "R" or status == "C" then
      table.insert(files, { status = status, old_path = fields[i + 1], path = fields[i + 2] })
      i = i + 3
    else
      table.insert(files, { status = status, path = fields[i + 1] })
      i = i + 2
    end
  end
  return files
end

local function show_file_args(commit, file, ...)
  local args = { "show", "--format=", "-M", "--diff-merges=first-parent", ... }
  vim.list_extend(args, { commit.sha, "--" })
  if file.old_path then
    table.insert(args, ":(top,literal)" .. file.old_path)
  end
  table.insert(args, ":(top,literal)" .. file.path)
  return args
end

local function first_changed_line(commit, file)
  local diff = git(show_file_args(commit, file, "-U0")) or ""
  local old, new = diff:match("@@ %-(%d+)[,%d]* %+(%d+)")
  return math.max(tonumber(file.status == "D" and old or new) or 1, 1)
end

local function open_at_commit(commit, file)
  local rev = file.status == "D" and commit.sha .. "^" or commit.sha
  local name = (file.status == "D" and commit.short .. "^" or commit.short) .. ":" .. file.path
  local buf
  for _, candidate in ipairs(vim.api.nvim_list_bufs()) do
    if vim.b[candidate].commit_cursor_file == name then
      buf = candidate
    end
  end
  if not buf then
    local content = git({ "show", rev .. ":" .. file.path }) or ""
    local lines = vim.split(content, "\n", { plain = true })
    if lines[#lines] == "" then
      table.remove(lines)
    end
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_buf_set_name(buf, name)
    vim.b[buf].commit_cursor_file = name
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].modifiable = false
    vim.bo[buf].readonly = true
    vim.api.nvim_win_set_buf(0, buf)
    vim.bo[buf].filetype = vim.filetype.match({ filename = file.path, buf = buf }) or ""
  else
    vim.api.nvim_win_set_buf(0, buf)
  end
  local line = math.min(first_changed_line(commit, file), vim.api.nvim_buf_line_count(buf))
  vim.api.nvim_win_set_cursor(0, { line, 0 })
end

local function map_stepping(prompt_bufnr, map)
  local function switch(delta)
    return function()
      if step(delta) then
        require("telescope.actions").close(prompt_bufnr)
        M.changes()
      end
    end
  end
  map({ "i", "n" }, "<C-h>", switch(1), { desc = "older commit" })
  map({ "i", "n" }, "<C-l>", switch(-1), { desc = "newer commit" })
  return true
end

local function commit_picker(commit, title)
  local actions = require("telescope.actions")
  local action_set = require("telescope.actions.set")
  local action_state = require("telescope.actions.state")
  local previewers = require("telescope.previewers")
  local putils = require("telescope.previewers.utils")
  local root = vim.trim(git({ "rev-parse", "--show-toplevel" }) or "")

  require("telescope.pickers")
    .new({}, {
      prompt_title = title,
      results_title = "Changed files",
      finder = require("telescope.finders").new_table({
        results = changed_files(commit),
        entry_maker = function(file)
          local name = file.old_path and file.old_path .. " → " .. file.path or file.path
          return {
            value = file,
            ordinal = name,
            path = root .. "/" .. file.path,
            display = function()
              return file.status .. "  " .. name, { { { 0, 1 }, status_highlights[file.status] or "Changed" } }
            end,
          }
        end,
      }),
      sorter = require("telescope.config").values.file_sorter({}),
      previewer = previewers.new_buffer_previewer({
        title = "Commit diff",
        get_buffer_by_name = function(_, entry)
          return commit.sha .. ":" .. entry.value.path
        end,
        define_preview = function(self, entry)
          putils.job_maker(vim.list_extend({ "git" }, show_file_args(commit, entry.value)), self.state.bufnr, {
            value = commit.sha .. ":" .. entry.value.path,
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
        action_set.select:replace_if(function()
          local entry = action_state.get_selected_entry()
          return entry ~= nil and vim.fn.filereadable(entry.path) == 0
        end, function()
          local file = action_state.get_selected_entry().value
          vim.notify(file.path .. " is no longer on disk. <C-o> opens it from the commit.", vim.log.levels.WARN)
        end)
        map({ "i", "n" }, "<C-o>", function()
          local entry = action_state.get_selected_entry()
          if entry then
            actions.close(prompt_bufnr)
            open_at_commit(commit, entry.value)
          end
        end, { desc = "open file as in commit" })
        return map_stepping(prompt_bufnr, map)
      end,
    })
    :find()
end

function M.older()
  move(1)
end

function M.newer()
  move(-1)
end

function M.reset()
  position = 0
  vim.notify(describe({}))
end

function M.changes()
  local commits = position > 0 and recent_commits() or {}
  position = math.min(position, #commits)
  if position == 0 then
    require("telescope.builtin").git_status({ attach_mappings = map_stepping })
  else
    commit_picker(commits[position], describe(commits))
  end
end

return M
