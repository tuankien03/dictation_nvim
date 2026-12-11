local api = require("dictation.api")
local config = require("dictation.config")
local player = require("dictation.player")
local session = require("dictation.session")
local store = require("dictation.store")
local sync = require("dictation.sync")

local M = {}

M.setup = config.setup

local function fail(err)
  vim.notify("Dictation: " .. err, vim.log.levels.ERROR)
end

local function pick_lesson(topic)
  api.lessons(topic.path, function(lessons, err)
    if not lessons then
      return fail(err)
    end
    local progress = store.progress().lessons
    vim.ui.select(lessons, {
      prompt = topic.name,
      format_item = function(lesson)
        local saved = progress[lesson.path]
        local times = lesson.completions or 0
        local done = times > 0 or saved and (saved.finished or saved.completed)
        local mark = done and "✓" or saved and "…" or " "
        local details = {}
        details[#details + 1] = lesson.level
        details[#details + 1] = lesson.parts and lesson.parts .. " parts"
        details[#details + 1] = lesson.section
        details[#details + 1] = times > 1 and "done " .. times .. " times" or nil
        local pro = lesson.pro and "  [PRO]" or ""
        return ("%s %s%s  (%s)"):format(mark, lesson.name, pro, table.concat(details, " · "))
      end,
    }, function(lesson)
      if lesson then
        session.open(lesson.path)
      end
    end)
  end)
end

local function pick_topic(cb)
  api.topics(function(topics, err)
    if not topics then
      return fail(err)
    end
    vim.ui.select(topics, {
      prompt = "Daily Dictation",
      format_item = function(topic)
        local details = {}
        details[#details + 1] = topic.levels
        details[#details + 1] = topic.count and topic.count .. " lessons"
        return ("%s  (%s)"):format(topic.name, table.concat(details, " · "))
      end,
    }, function(topic)
      if topic then
        cb(topic)
      end
    end)
  end)
end

local commands = {
  topics = function()
    pick_topic(pick_lesson)
  end,
  continue = function()
    local last = store.progress().last
    if last then
      session.open(last)
    else
      pick_topic(pick_lesson)
    end
  end,
  random = function()
    pick_topic(function(topic)
      api.lessons(topic.path, function(lessons, err)
        if not lessons then
          return fail(err)
        end
        -- PRO lessons need an upgraded account, so most users could not open them.
        local free = vim.tbl_filter(function(lesson)
          return not lesson.pro
        end, lessons)
        lessons = #free > 0 and free or lessons
        session.open(lessons[math.random(#lessons)].path)
      end)
    end)
  end,
  check = session.check,
  replay = session.replay,
  hint = session.hint,
  reveal = session.reveal,
  next = session.next,
  prev = session.prev,
  browser = session.browse,
  quit = session.close,
  ["goto"] = function(arg)
    session.go(tonumber(arg))
  end,
  speed = function(arg)
    local value = tonumber(arg)
    if value then
      session.speed(value)
    else
      vim.notify(("Dictation: speed is %.2fx"):format(player.speed()))
    end
  end,
  sync = function()
    if not store.cookie() then
      return vim.notify("Dictation: not logged in. Use :Dictation cookie")
    end
    sync.flush(function(err)
      vim.notify("Dictation: " .. (err and "not everything was sent.\n" .. err or "everything is on the website"))
    end)
  end,
  refresh = function()
    store.cache_clear()
    vim.notify("Dictation: cache cleared")
  end,
  cookie = function(arg)
    if arg == "delete" then
      store.set_cookie(nil)
      return vim.notify("Dictation: logged out (cookie deleted)")
    elseif arg == "check" then
      local saved = store.cookie()
      if not saved then
        return vim.notify("Dictation: not logged in")
      end
      return api.check_cookie(saved, function(accepted, err)
        if err then
          fail("could not check the login: " .. err)
        elseif accepted then
          vim.notify("Dictation: logged in")
        else
          vim.notify("Dictation: your login has expired.\nRenew it with :Dictation cookie", vim.log.levels.WARN)
        end
      end)
    elseif arg then
      return fail("use :Dictation cookie, cookie check or cookie delete")
    end

    -- inputsecret keeps the cookie off the screen and out of the history.
    local ok, text = pcall(vim.fn.inputsecret, "Paste the Cookie header: ")
    if not ok or vim.trim(text) == "" then
      return
    end
    local cookie = api.parse_cookie(text)
    if not cookie then
      return fail("that is not a Cookie header.\nExpected: name=value; name=value")
    end
    vim.notify("Dictation: checking the cookie...")
    api.check_cookie(cookie, function(accepted, err)
      if err then
        fail("could not check the cookie, not saved.\n" .. err)
      elseif accepted then
        store.set_cookie(cookie)
        vim.notify("Dictation: logged in")
      else
        fail("the site rejected this cookie.\nCopy the whole Cookie header\nwhile logged in. Nothing was saved.")
      end
    end)
  end,
}

function M.command(args)
  local name = args[1] or "topics"
  if commands[name] then
    commands[name](args[2])
  else
    fail("unknown command: " .. name)
  end
end

function M.complete(lead, line)
  if line:match("^%s*%S+%s+%S*$") then
    local names = vim.tbl_filter(function(name)
      return vim.startswith(name, lead)
    end, vim.tbl_keys(commands))
    table.sort(names)
    return names
  end
  return line:match("cookie%s+%S*$") and { "check", "delete" } or {}
end

return M
