-- The commit cursor: a position among the current branch's recent commits,
-- from the working tree back through HEAD, HEAD~1, and so on. The picker and
-- the panel list the files changed at the cursor.
local M = {}

-- 0 is the working tree, 1 is HEAD, 2 is HEAD~1...
local position = 0

local status_highlights = { A = "Added", C = "Added", D = "Removed", ["?"] = "Added", U = "DiagnosticWarn" }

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

local function at(commits)
  if position == 0 then
    return { label = "Working tree" }
  end
  return { label = position == 1 and "HEAD" or "HEAD~" .. (position - 1), commit = commits[position] }
end

local function commit_files(commit)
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

-- One letter for git status's two (staged, unstaged): what happened to the file
-- since HEAD, whether staged or not.
local function working_tree_status(xy)
  local staged, unstaged = xy:sub(1, 1), xy:sub(2, 2)
  if xy == "??" then
    return "?"
  end
  if staged == "U" or unstaged == "U" or xy == "AA" or xy == "DD" then
    return "U"
  end
  if staged:match("[ARCD]") or unstaged == " " then
    return staged
  end
  return unstaged
end

local function working_tree_files()
  local out = git({ "status", "--porcelain=v1", "-z", "--untracked-files=all" }) or ""
  local fields = vim.split(out, "\0", { trimempty = true })
  local files = {}
  local i = 1
  while i <= #fields do
    local xy = fields[i]:sub(1, 2)
    local file = { status = working_tree_status(xy), path = fields[i]:sub(4) }
    -- A rename or copy is followed by the path it came from.
    if xy:match("[RC]") then
      file.old_path = fields[i + 1]
      i = i + 1
    end
    table.insert(files, file)
    i = i + 1
  end
  return files
end

local function step(delta)
  local commits = recent_commits()
  position = math.min(position, #commits)
  local target = position + delta
  if target < 0 or target > #commits then
    local message = delta < 0 and "Already at the working tree"
      or #commits == 0 and "No commits to step through"
      or "Already at the oldest commit: " .. M.describe(at(commits))
    vim.notify(message, vim.log.levels.WARN)
    return nil
  end
  position = target
  vim.api.nvim_exec_autocmds("User", { pattern = "CommitCursorMoved" })
  return at(commits)
end

local function move(delta)
  local changes = step(delta)
  if changes then
    vim.notify(M.describe(changes))
  end
end

-- The paths of a file, as pathspecs: both sides of a rename, so git can pair them.
local function pathspecs(file)
  local specs = {}
  if file.old_path then
    table.insert(specs, ":(top,literal)" .. file.old_path)
  end
  table.insert(specs, ":(top,literal)" .. file.path)
  return specs
end

local function show_file_args(commit, file, ...)
  local args = { "show", "--format=", "-M", "--diff-merges=first-parent", ... }
  vim.list_extend(args, { commit.sha, "--" })
  return vim.list_extend(args, pathspecs(file))
end

-- Has gitsigns mark the lines the commit changed in a buffer holding the file
-- as in that commit, by diffing it against the parent commit. A file the
-- commit added is only marked while it is still on disk.
local function mark_changed_lines(buf, commit, file)
  local ok, gitsigns = pcall(require, "gitsigns")
  if not ok then
    return
  end
  gitsigns.attach({
    bufnr = buf,
    ctx = {
      -- A renamed file is in the parent under its old path.
      file = file.old_path or file.path,
      toplevel = M.root(),
      -- Given both folders, gitsigns stays quiet when the parent has no such file.
      gitdir = vim.trim(git({ "rev-parse", "--absolute-git-dir" }) or ""),
      base = commit.sha .. "^",
    },
  })
end

local function first_changed_line(commit, file)
  local diff = git(show_file_args(commit, file, "-U0")) or ""
  local old, new = diff:match("@@ %-(%d+)[,%d]* %+(%d+)")
  return math.max(tonumber(file.status == "D" and old or new) or 1, 1)
end

--- The changes at the cursor: its label, its commit (nil at the working tree)
--- and the files changed there.
function M.changes()
  local commits = position > 0 and recent_commits() or {}
  position = math.min(position, #commits)
  local changes = at(commits)
  changes.files = changes.commit and commit_files(changes.commit) or working_tree_files()
  return changes
end

function M.describe(changes)
  if not changes.commit then
    return changes.label
  end
  return ("%s · %s · %s"):format(changes.label, changes.commit.short, changes.commit.subject)
end

function M.root()
  return vim.trim(git({ "rev-parse", "--show-toplevel" }) or "")
end

function M.status_highlight(status)
  return status_highlights[status] or "Changed"
end

--- The git command that prints one file's change at the cursor.
function M.diff_command(changes, file)
  if changes.commit then
    return vim.list_extend({ "git" }, show_file_args(changes.commit, file))
  end
  if file.status == "?" then
    return { "git", "diff", "--no-index", "--", "/dev/null", M.root() .. "/" .. file.path }
  end
  return vim.list_extend({ "git", "diff", "-M", "HEAD", "--" }, pathspecs(file))
end

function M.warn_missing(changes, file)
  local hint = changes.commit and " <C-o> opens it from the commit." or ""
  vim.notify(file.path .. " is no longer on disk." .. hint, vim.log.levels.WARN)
end

--- Opens, in the current window, the file as it was in the commit, at its first
--- changed line.
function M.open_at_commit(commit, file)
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
    vim.b[buf].commit_cursor_path = file.path
    vim.b[buf].commit_cursor_sha = commit.sha
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].modifiable = false
    vim.bo[buf].readonly = true
    vim.api.nvim_win_set_buf(0, buf)
    vim.bo[buf].filetype = vim.filetype.match({ filename = file.path, buf = buf }) or ""
    -- A deleted file shows as in the parent: it has no changed lines to mark.
    if file.status ~= "D" then
      mark_changed_lines(buf, commit, file)
    end
  else
    vim.api.nvim_win_set_buf(0, buf)
  end
  local line = math.min(first_changed_line(commit, file), vim.api.nvim_buf_line_count(buf))
  vim.api.nvim_win_set_cursor(0, { line, 0 })
end

--- Moves the cursor one step: older with 1, newer with -1. Returns the new
--- position's label and commit, or nil when there is no commit that way.
M.step = step

function M.older()
  move(1)
end

function M.newer()
  move(-1)
end

function M.reset()
  position = 0
  vim.api.nvim_exec_autocmds("User", { pattern = "CommitCursorMoved" })
  vim.notify(M.describe(at({})))
end

return M
