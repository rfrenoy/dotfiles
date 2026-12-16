-- Makes ; and , repeat the last ]x / [x move, the way they repeat f and t:
-- ; moves the same way again, , the other way. After f, F, t or T, they
-- repeat that search again.
local M = {}

-- The last move, as { same = fn, other = fn }; nil after f, F, t or T.
local last

--- Wraps a pair of moves, forward (]x) and backward ([x), so that ; and ,
--- repeat them. Returns the wrapped forward and backward moves.
function M.pair(forward, backward)
  local function wrap(same, other)
    return function()
      last = { same = same, other = other }
      same()
    end
  end
  return wrap(forward, backward), wrap(backward, forward)
end

-- Neovim's own ]x / [x pairs that move to the next / previous item.
local DEFAULT_PAIRS = { "q", "l", "t", "a", "b", "d", "<C-Q>", "<C-L>", "<C-T>" }

local function repeat_last(direction, native)
  return function()
    if last then
      last[direction]()
    else
      vim.cmd.normal({ vim.v.count1 .. native, bang = true })
    end
  end
end

function M.setup()
  vim.keymap.set("n", ";", repeat_last("same", ";"), { desc = "Repeat the last ]x / [x move or f / t search" })
  vim.keymap.set("n", ",", repeat_last("other", ","), { desc = "Repeat the last ]x / [x move or f / t search, the other way" })
  for _, key in ipairs({ "f", "F", "t", "T" }) do
    vim.keymap.set({ "n", "x", "o" }, key, function()
      last = nil
      return key
    end, { expr = true })
  end
  for _, key in ipairs(DEFAULT_PAIRS) do
    local forward = vim.fn.maparg("]" .. key, "n", false, true)
    local backward = vim.fn.maparg("[" .. key, "n", false, true)
    if forward.callback and backward.callback then
      local next, previous = M.pair(forward.callback, backward.callback)
      vim.keymap.set("n", "]" .. key, next, { desc = forward.desc })
      vim.keymap.set("n", "[" .. key, previous, { desc = backward.desc })
    end
  end
end

return M
