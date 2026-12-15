-- JSON files on disk: the page cache, lesson progress and the login cookie.
local M = {}

local function cache_dir()
  return vim.fn.stdpath("cache") .. "/dictation"
end

local function data_dir()
  return vim.fn.stdpath("data") .. "/dictation"
end

local function read(path)
  local f = io.open(path, "r")
  if not f then
    return nil
  end
  local text = f:read("*a")
  f:close()
  return text
end

-- Write to a temporary file first so a crash never leaves a half-written one.
local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local tmp = path .. ".tmp"
  local fd = assert(vim.uv.fs_open(tmp, "w", 384)) -- 0600
  assert(vim.uv.fs_write(fd, text))
  vim.uv.fs_close(fd)
  assert(vim.uv.fs_rename(tmp, path))
end

local function decode(text)
  local ok, value = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  return ok and value or nil
end

-- Cache ---------------------------------------------------------------------

local function cache_path(key)
  return cache_dir() .. "/" .. vim.fn.sha256(key) .. ".json"
end

function M.cache_get(key, ttl)
  local text = read(cache_path(key))
  local entry = text and decode(text)
  if entry and os.time() - entry.time < ttl then
    return entry.value
  end
end

function M.cache_set(key, value)
  write(cache_path(key), vim.json.encode({ time = os.time(), value = value }))
end

function M.cache_delete(key)
  vim.fn.delete(cache_path(key))
end

function M.cache_clear()
  vim.fn.delete(cache_dir(), "rf")
end

-- Progress ------------------------------------------------------------------

local function progress_path()
  return data_dir() .. "/progress.json"
end

---@return { last: string?, lessons: table<string, { current: integer, total: integer, done: table<string, boolean>, finished: boolean? }> }
function M.progress()
  local text = read(progress_path())
  if not text then
    return { lessons = {} }
  end
  local value = decode(text)
  if not value then
    -- Keep the unreadable file instead of overwriting it on the next save.
    vim.uv.fs_rename(progress_path(), progress_path() .. ".broken")
    return { lessons = {} }
  end
  value.lessons = value.lessons or {}
  return value
end

function M.save_lesson(path, lesson)
  local progress = M.progress()
  progress.last = path
  progress.lessons[path] = lesson
  write(progress_path(), vim.json.encode(progress))
end

--- Sentences done today, by the local date.
function M.today()
  local today = M.progress().today
  return today and today.date == os.date("%Y-%m-%d") and today.count or 0
end

--- Count one more sentence done today and return the new total.
function M.add_today()
  local progress, date = M.progress(), os.date("%Y-%m-%d")
  if not progress.today or progress.today.date ~= date then
    progress.today = { date = date, count = 0 }
  end
  progress.today.count = progress.today.count + 1
  write(progress_path(), vim.json.encode(progress))
  return progress.today.count
end

-- Progress still to be sent to the website, by lesson ------------------------

local function pending_path()
  return data_dir() .. "/pending.json"
end

---@return table<string, { id: integer, position: integer, total: integer }>
function M.pending()
  local text = read(pending_path())
  return text and decode(text) or {}
end

function M.update_pending(change)
  local pending = M.pending()
  change(pending)
  if next(pending) then
    write(pending_path(), vim.json.encode(pending))
  else
    vim.fn.delete(pending_path())
  end
end

-- Cookie --------------------------------------------------------------------

local function cookie_path()
  return data_dir() .. "/cookie"
end

function M.cookie()
  local text = read(cookie_path())
  return text and text ~= "" and text or nil
end

function M.set_cookie(value)
  -- Pages differ by account, so cached ones no longer apply.
  M.cache_clear()
  if value then
    write(cookie_path(), value)
  else
    vim.fn.delete(cookie_path())
    vim.fn.delete(pending_path()) -- belongs to the account just left
  end
end

return M
