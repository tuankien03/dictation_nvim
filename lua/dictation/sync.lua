-- Sends progress to the website, for logged-in users.
--
-- The site keeps one position per lesson: saving a sentence means "done up to
-- here". Saving an earlier sentence moves the position back, and saving the last
-- one counts the lesson as completed. So only ever send a position that is ahead
-- of the site's, and send each one once.
local api = require("dictation.api")
local store = require("dictation.store")

local M = {}

local busy = false
local warned = false
local verified = {} -- lessons whose position on the site is known to be behind ours
local waiting = {} -- callbacks for when the queue is empty or stuck

M.on_change = function() end

-- Study time -----------------------------------------------------------------

M.today = nil ---@type string? study time today, as last told by the site

local active_at = 0

--- Call whenever the user does something in a lesson. The site works out the study
--- time from these calls; like its own page, send at most one every 40 seconds.
--- A failed one is not kept for later: the site counts time as it happens.
function M.active()
  local now = os.time()
  if now - active_at < 40 or not store.cookie() then
    return
  end
  active_at = now
  api.update_progress(function(today)
    if not today then
      active_at = now - 35 -- try again soon
    elseif today ~= M.today then
      M.today = today
      M.on_change()
    end
  end)
end

-- Position in a lesson --------------------------------------------------------

local function finish(err)
  busy = false
  local callbacks = waiting
  waiting = {}
  if err and not warned then
    warned = true
    vim.notify("Dictation: progress not sent yet.\n" .. err .. "\nIt is kept and sent later.", vim.log.levels.WARN)
  elseif not err then
    warned = false
  end
  M.on_change()
  for _, cb in ipairs(callbacks) do
    cb(err)
  end
end

local function run()
  local path, item = next(store.pending())
  if not path then
    return finish()
  elseif not store.cookie() then
    return finish("You are not logged in.")
  end
  busy = true

  local function drop()
    store.update_pending(function(pending)
      -- A newer position may have been queued in the meantime.
      if pending[path] and pending[path].id == item.id then
        pending[path] = nil
      end
    end)
    run()
  end

  local function failed(err)
    verified[path] = nil -- the site may have moved on by the next attempt
    if err:find("error: 404", 1, true) then
      return drop() -- the lesson is gone; do not hold up the others
    end
    finish(err)
  end

  local function send()
    api.save_challenge(item.id, item.position == item.total, function(err)
      if err then
        return failed(err)
      end
      verified[path] = true
      if item.position == item.total then
        api.forget_list(path) -- its completion count changed
      end
      drop()
    end)
  end

  if verified[path] then
    return send()
  end
  api.position(path, function(position, err)
    if err then
      failed(err)
    elseif position >= item.position then
      drop()
    else
      send()
    end
  end)
end

--- Send whatever is queued. `cb` gets an error if something is left.
function M.flush(cb)
  waiting[#waiting + 1] = cb
  verified = {}
  if not busy then
    run()
  end
end

---@param item { id: integer, position: integer, total: integer }
function M.save(path, item)
  store.update_pending(function(pending)
    pending[path] = item
  end)
  if not busy then
    run()
  end
  M.on_change()
end

--- Tell whether the site's position in this lesson has just been read.
function M.set_verified(path, value)
  verified[path] = value or nil
end

function M.is_pending(path)
  return store.pending()[path] ~= nil
end

-- Let a request in progress end before Neovim exits; otherwise it would be sent
-- again next time, and a lesson could be counted twice.
vim.api.nvim_create_autocmd("VimLeavePre", {
  group = vim.api.nvim_create_augroup("dictation.sync", { clear = true }),
  callback = function()
    vim.wait(5000, function()
      return not busy
    end, 20)
  end,
})

return M
