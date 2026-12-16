-- A side panel listing the files changed at the commit cursor. It follows the
-- cursor, and opens files in the window last used beside it: the main window.
local cursor = require("commit_cursor")

local M = {}

local FILETYPE = "commit_cursor"
local WIDTH = 35
local WINDOW_OPTIONS = {
  number = false,
  relativenumber = false,
  signcolumn = "no",
  foldcolumn = "0",
  foldenable = false,
  list = false,
  spell = false,
  wrap = false,
  cursorline = true,
  winfixwidth = true,
  winfixbuf = true,
}

local ns = vim.api.nvim_create_namespace("commit_cursor_panel")
local open_ns = vim.api.nvim_create_namespace("commit_cursor_panel_open")
local group = vim.api.nvim_create_augroup("CommitCursorPanel", { clear = true })

-- What each panel buffer shows: the changes at the cursor, the line of the
-- first file and the repository root.
local shown = {}
-- The main window of each tab page.
local main_wins = {}

local function is_float(win)
  return vim.api.nvim_win_get_config(win).relative ~= ""
end

local function is_panel(win)
  return vim.bo[vim.api.nvim_win_get_buf(win)].filetype == FILETYPE
end

local function find_panel(tab)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if is_panel(win) then
      return win
    end
  end
end

local function set_window_options(win, value_of)
  for name, value in pairs(WINDOW_OPTIONS) do
    vim.api.nvim_set_option_value(name, value_of(name, value), { scope = "local", win = win })
  end
end

-- The window the panel opens files in: the main window, else any other window
-- of the tab, else a new one.
local function main_window(panel)
  local tab = vim.api.nvim_win_get_tabpage(panel)
  local win = main_wins[tab]
  if win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_tabpage(win) == tab and not is_panel(win) then
    return win
  end
  for _, other in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if other ~= panel and not is_float(other) then
      main_wins[tab] = other
      return other
    end
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  win = vim.api.nvim_open_win(buf, false, { split = "right", win = -1 })
  -- The new window inherits the panel's window options: give it the defaults.
  set_window_options(win, function(name)
    return vim.api.nvim_get_option_value(name, { scope = "global" })
  end)
  vim.api.nvim_win_set_width(panel, WIDTH)
  main_wins[tab] = win
  return win
end

local function line_of(view, path)
  for i, file in ipairs(view.files) do
    if file.path == path then
      return view.first + i - 1
    end
  end
end

-- The path, from the repository root, of the file in a window.
local function path_in(win, view)
  local buf = vim.api.nvim_win_get_buf(win)
  if vim.b[buf].commit_cursor_path then
    return vim.b[buf].commit_cursor_path
  end
  local name = vim.api.nvim_buf_get_name(buf)
  local real = view.root and name ~= "" and vim.uv.fs_realpath(name)
  if real and real:sub(1, #view.root + 1) == view.root .. "/" then
    return real:sub(#view.root + 2)
  end
end

-- The path of the file in the panel's main window.
local function open_path(panel, view)
  local win = main_wins[vim.api.nvim_win_get_tabpage(panel)]
  return win and vim.api.nvim_win_is_valid(win) and path_in(win, view) or nil
end

-- Marks the file open in the main window, and returns its line.
local function mark_open_file(panel)
  local buf = vim.api.nvim_win_get_buf(panel)
  local view = shown[buf]
  if not view then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, open_ns, 0, -1)
  local line = line_of(view, open_path(panel, view))
  if line then
    vim.api.nvim_buf_set_extmark(buf, open_ns, line - 1, 0, {
      virt_text = { { "▶", "Special" } },
      virt_text_pos = "overlay",
    })
  end
  return line
end

local function selected(panel)
  local view = shown[vim.api.nvim_win_get_buf(panel)]
  return view, view and view.files[vim.api.nvim_win_get_cursor(panel)[1] - view.first + 1]
end

-- Moves the panel cursor without previewing: the preview only follows the
-- moves you make.
local function place_cursor(panel, view, line)
  line = math.min(line, vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(panel)))
  view.line = line
  vim.api.nvim_win_set_cursor(panel, { line, 0 })
end

local function render(panel)
  local buf = vim.api.nvim_win_get_buf(panel)
  local _, was_selected = selected(panel)
  local changes = cursor.changes()
  local view = { changes = changes, files = changes.files, root = vim.uv.fs_realpath(cursor.root()) }

  local lines, highlights = {}, {}
  local function add(line, ...)
    table.insert(lines, line)
    for _, highlight in ipairs({ ... }) do
      table.insert(highlights, { #lines - 1, highlight[1], highlight[2] or #line, highlight[3] })
    end
  end
  if changes.commit then
    add(changes.label .. " · " .. changes.commit.short, { 0, nil, "Title" })
    add(changes.commit.subject)
  else
    add(changes.label, { 0, nil, "Title" })
  end
  add("")
  view.first = #lines + 1
  for _, file in ipairs(view.files) do
    local line = "  " .. file.status .. "  " .. vim.fs.basename(file.path)
    local status = { 2, 3, cursor.status_highlight(file.status) }
    local details = {}
    if vim.fs.dirname(file.path) ~= "." then
      table.insert(details, vim.fs.dirname(file.path))
    end
    if file.old_path then
      table.insert(details, "← " .. file.old_path)
    end
    if #details > 0 then
      local start = #line + 2
      add(line .. "  " .. table.concat(details, "  "), status, { start, nil, "Comment" })
    else
      add(line, status)
    end
  end
  if #view.files == 0 then
    add("  No changes", { 0, nil, "Comment" })
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, h in ipairs(highlights) do
    vim.api.nvim_buf_set_extmark(buf, ns, h[1], h[2], { end_col = h[3], hl_group = h[4] })
  end
  shown[buf] = view

  place_cursor(panel, view, mark_open_file(panel) or (was_selected and line_of(view, was_selected.path)) or view.first)
end

local function render_all()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if is_panel(win) then
      render(win)
    end
  end
end

local function on_disk(view, file)
  return vim.fn.filereadable(view.root .. "/" .. file.path) == 1
end

-- Shows the file in the main window, as in the commit or, without one, on
-- disk, unless the main window already shows it. Returns the main window.
local function show(panel, view, file, commit)
  local main = main_window(panel)
  local buf = vim.api.nvim_win_get_buf(main)
  if path_in(main, view) == file.path and vim.b[buf].commit_cursor_sha == (commit and commit.sha) then
    return main
  end
  vim.api.nvim_win_call(main, function()
    if commit then
      cursor.open_at_commit(commit, file)
    else
      vim.cmd.edit(vim.fn.fnameescape(view.root .. "/" .. file.path))
    end
  end)
  return main
end

-- Shows the file under the panel cursor in the main window: as in the commit,
-- or the file on disk on the working tree.
local function preview(panel)
  local view, file = selected(panel)
  if file and (view.changes.commit or on_disk(view, file)) then
    show(panel, view, file, view.changes.commit)
  end
end

-- Previews once the cursor rests, so holding j stays smooth.
local preview_timer = assert(vim.uv.new_timer())
local function preview_when_still()
  local panel = vim.api.nvim_get_current_win()
  local view = shown[vim.api.nvim_win_get_buf(panel)]
  local line = vim.api.nvim_win_get_cursor(panel)[1]
  if not view or line == view.line then
    return
  end
  view.line = line
  preview_timer:stop()
  preview_timer:start(100, 0, vim.schedule_wrap(function()
    if vim.api.nvim_get_current_win() == panel then
      preview(panel)
    end
  end))
end

local function open_on_disk()
  local panel = vim.api.nvim_get_current_win()
  local view, file = selected(panel)
  if not file then
    return
  end
  if not on_disk(view, file) then
    cursor.warn_missing(view.changes, file)
    return
  end
  vim.api.nvim_set_current_win(show(panel, view, file, nil))
end

local function open_as_in_commit()
  local panel = vim.api.nvim_get_current_win()
  local view, file = selected(panel)
  if not file then
    return
  end
  if not view.changes.commit then
    vim.notify("The cursor is on the working tree: there is no commit to open the file from", vim.log.levels.WARN)
    return
  end
  vim.api.nvim_set_current_win(show(panel, view, file, view.changes.commit))
end

local function create()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = FILETYPE
  vim.keymap.set("n", "<CR>", open_on_disk, { buffer = buf, desc = "Open the file" })
  vim.keymap.set("n", "<C-o>", open_as_in_commit, { buffer = buf, desc = "Open the file as in the commit" })
  vim.keymap.set("n", "q", "<cmd>quit<CR>", { buffer = buf, desc = "Close the panel" })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buf,
    callback = function()
      shown[buf] = nil
    end,
  })
  vim.api.nvim_create_autocmd("CursorMoved", { group = group, buffer = buf, callback = preview_when_still })
  local win = vim.api.nvim_open_win(buf, false, { split = "left", win = -1, width = WIDTH })
  set_window_options(win, function(_, value)
    return value
  end)
  return win
end

--- Opens the panel in the current tab page, or refreshes it, and returns its
--- window. The current window becomes the main window.
function M.open()
  local tab = vim.api.nvim_get_current_tabpage()
  local win = vim.api.nvim_get_current_win()
  if not is_float(win) and not is_panel(win) then
    main_wins[tab] = win
  end
  local panel = find_panel(tab) or create()
  render(panel)
  return panel
end

function M.toggle()
  local panel = find_panel(vim.api.nvim_get_current_tabpage())
  if not panel then
    vim.api.nvim_set_current_win(M.open())
    return
  end
  local ok, err = pcall(vim.api.nvim_win_close, panel, false)
  if not ok then
    vim.notify(err, vim.log.levels.WARN)
  end
end

--- The window to open a file in: the current one, or the main window when the
--- panel has focus.
function M.file_window()
  local win = vim.api.nvim_get_current_win()
  return is_panel(win) and main_window(win) or win
end

vim.api.nvim_create_autocmd("User", {
  group = group,
  pattern = "CommitCursorMoved",
  callback = function()
    render_all()
    -- Stepping from the panel previews the file at the new position.
    local win = vim.api.nvim_get_current_win()
    if is_panel(win) then
      preview(win)
    end
  end,
})
vim.api.nvim_create_autocmd({ "BufWritePost", "FocusGained" }, { group = group, callback = render_all })

vim.api.nvim_create_autocmd({ "WinEnter", "BufEnter" }, {
  group = group,
  callback = function(args)
    local win = vim.api.nvim_get_current_win()
    if is_float(win) then
      return
    end
    if is_panel(win) then
      if args.event == "WinEnter" then
        render(win)
      end
      return
    end
    local tab = vim.api.nvim_get_current_tabpage()
    main_wins[tab] = win
    local panel = find_panel(tab)
    local line = panel and mark_open_file(panel)
    if line then
      place_cursor(panel, shown[vim.api.nvim_win_get_buf(panel)], line)
    end
  end,
})

-- Closing the last window beside the panel closes the panel too.
vim.api.nvim_create_autocmd("WinClosed", {
  group = group,
  callback = function(args)
    local closing = tonumber(args.match)
    if closing ~= vim.api.nvim_get_current_win() or is_float(closing) or is_panel(closing) then
      return
    end
    local tab = vim.api.nvim_win_get_tabpage(closing)
    vim.schedule(function()
      if not vim.api.nvim_tabpage_is_valid(tab) then
        return
      end
      local wins = vim.tbl_filter(function(win)
        return not is_float(win)
      end, vim.api.nvim_tabpage_list_wins(tab))
      if #wins == 1 and is_panel(wins[1]) then
        vim.api.nvim_set_current_win(wins[1])
        local ok, err = pcall(vim.cmd.quit)
        if not ok then
          vim.notify(err, vim.log.levels.ERROR)
        end
      end
    end)
  end,
})

return M
