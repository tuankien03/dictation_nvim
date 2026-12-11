-- Reads dailydictation.com's pages. Two things are only in its /api/, which
-- robots.txt closes to crawlers: the sentences of newer lesson pages and saving
-- progress and study time. Call those only for a lesson the user opened, never in bulk.
local config = require("dictation.config")
local store = require("dictation.store")

local M = {}

local entities = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " ", middot = "·" }

local function unescape(text)
  return (
    text:gsub("&(#?)([xX]?)(%w+);", function(hash, hex, name)
      if hash == "" then
        return entities[hex .. name]
      end
      local code = tonumber(name, hex ~= "" and 16 or 10)
      return code and vim.fn.nr2char(code, true)
    end)
  )
end

--- HTML fragment to plain text, keeping paragraph breaks.
function M.plain(html)
  local text = html:gsub("%s+", " "):gsub("<[bB][rR]%s*/?>", "\n"):gsub("</?[pP]>", "\n"):gsub("</[lL][iI]>", "\n")
  text = unescape(text:gsub("<[^>]+>", ""))
  return vim.trim((text:gsub("[ \t]*\n%s*", "\n")))
end

function M.parse_topics(html)
  local topics = {}
  for path, name, rest in html:gmatch('<a class="fs%-4" href="(/exercises/[%w%-]+)">(.-)</a>(.-)course%-desc%-') do
    -- The IPA course has its own kind of exercise, not dictation.
    if path ~= "/exercises/english-pronunciation" then
      topics[#topics + 1] = {
        path = path,
        name = M.plain(name),
        levels = rest:match("Levels?:%s*([^<]-)%s*<"),
        count = tonumber(rest:match("(%d+) lessons?")),
      }
    end
  end
  return topics
end

function M.parse_lessons(html)
  local sections = {}
  for pos, name in html:gmatch('()<span class="fw%-bolder fs%-5[^"]*">(.-)</span>') do
    sections[#sections + 1] = { pos = pos, name = M.plain(name) }
  end

  local lessons, seen, s, previous = {}, {}, 0, 1
  local pattern = '()href="(/exercises/[^"]+/listen%-and%-type)"[^>]*>%s*<span[^>]*>(.-)</span>()'
  for pos, path, name, stop in html:gmatch(pattern) do
    while sections[s + 1] and sections[s + 1].pos < pos do
      s = s + 1
    end
    if not seen[path] then
      seen[path] = true
      -- Details sit between this link and the next one.
      local after = html:find('href="/exercises/', stop, true) or #html
      local details = html:sub(stop, after)
      -- Logged in, each link follows a star titled with how often it was completed.
      -- The ^ matters: without it, a miss is retried from every character.
      local completions = html:sub(previous, pos):match('^.*title="Completions: (%d+)"')
      lessons[#lessons + 1] = {
        path = path,
        name = M.plain(name),
        section = sections[s] and sections[s].name,
        parts = tonumber(details:match("(%d+) parts?")),
        level = details:match("Vocab level:%s*(%w+)"),
        completions = tonumber(completions),
        pro = details:find('title="PRO lesson"', 1, true) ~= nil,
      }
    end
    previous = stop
  end
  return lessons
end

local function decode(text)
  local ok, data = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  return ok and type(data) == "table" and data or nil
end

---@param data table lesson details, from the page or from /api/lessons
local function build_lesson(data, next_path)
  local video = data.youtubeVideoId
  video = type(video) == "string" and video:match("^[%w_-]+$")

  local lesson = {
    name = data.lessonName or data.name or data.lessonDiscussionName,
    characters = data.isCharacterLesson == true,
    next_path = next_path,
    challenges = {},
  }
  for i, c in ipairs(data.challenges) do
    local audio
    if c.audioSrc and c.audioSrc:match("^https://") then
      audio = { url = c.audioSrc }
    elseif video then
      audio = { url = "ytdl://" .. video, start = c.timeStart, stop = c.timeEnd }
    end
    lesson.challenges[i] = {
      id = c.id,
      content = c.content,
      solution = c.solution,
      default = c.defaultInput or "",
      hints = c.hints or {},
      explanation = c.explanation and M.plain(c.explanation) or "",
      audio = audio,
    }
  end
  return lesson
end

local function has_sentences(data)
  return type(data.challenges) == "table" and #data.challenges > 0
end

---@return table? lesson, string? err, table? globals the page's data, when it has no sentences
function M.parse_lesson(html)
  -- The exercise container is left out when the account may not practise this
  -- lesson. The transcript is still in the page, but the lesson is not ours to open.
  if not html:find('id="app-dictation"', 1, true) then
    if html:find("<strong>upgrade</strong>", 1, true) then
      return nil, "gated"
    end
    return nil, "this page has no dictation exercise"
  end

  local _, start = html:find("window.appGlobals = ", 1, true)
  local stop = start and html:find(";</script>", start, true)
  local data = stop and decode(html:sub(start + 1, stop - 1))
  if not data then
    return nil, "could not read the lesson;\nthe site may have changed"
  end
  if not has_sentences(data) then
    return nil, "no_sentences", data
  end
  return build_lesson(data, data.nextExerciseUrl)
end

--- How many sentences the site has as done, or nil for guests.
function M.parse_position(html)
  local index = html:match('"completedChallengeIndex":(%-?%d+)')
  return M.signed_in(html) and index and tonumber(index) + 1 or nil
end

--- Whether a lesson page was made for a logged-in user.
function M.signed_in(html)
  local id = html:match('"userId":"?([%w%-]+)')
  return id ~= nil and id ~= "null"
end

--- Accepts a Cookie header as copied from the browser, with or without its name.
---@return string? cookie
function M.parse_cookie(text)
  text = vim.trim((text:gsub("%c", "")))
  text = text:gsub("^[Cc]ookie:%s*", "")
  return text:match("^[^%s=;]+=.+") and text or nil
end

---@param cookie string|false|nil defaults to the saved one; false for none
---@param post boolean? send an empty POST instead of a GET
local function fetch(path, cb, cookie, post)
  -- Passed on stdin so the cookie never shows up in the process list.
  if cookie == nil then
    cookie = store.cookie()
  end
  local stdin = cookie and ('header = "Cookie: %s"\n'):format(cookie:gsub('[\\"]', "\\%0")) or ""
  local cmd = { "curl", "-sSL", "--fail", "--compressed", "--max-time", "30", "--proto", "=https", "--config", "-" }
  if post then
    vim.list_extend(cmd, { "--data", "" })
  end
  cmd[#cmd + 1] = config.options.base_url .. path
  vim.system(cmd, { stdin = stdin, text = true }, function(out)
    vim.schedule(function()
      if out.code ~= 0 then
        cb(nil, vim.trim(out.stderr ~= "" and out.stderr or ("curl exited with code " .. out.code)))
      else
        cb(out.stdout)
      end
    end)
  end)
end

local function cache_key(path)
  return "v4:" .. path -- raise when the stored fields change
end

local function list(path, ttl, parse, cb)
  local hit = store.cache_get(cache_key(path), ttl)
  if hit then
    return cb(hit)
  end
  fetch(path, function(html, err)
    if not html then
      return cb(nil, err)
    end
    local items = parse(html)
    if #items == 0 then
      return cb(nil, "nothing to practise on this page")
    end
    store.cache_set(cache_key(path), items)
    cb(items)
  end)
end

function M.topics(cb)
  list("/exercises", config.options.cache_ttl.list, M.parse_topics, cb)
end

function M.lessons(topic_path, cb)
  local ttl = config.options.cache_ttl
  list(topic_path, store.cookie() and ttl.account_list or ttl.list, M.parse_lessons, cb)
end

--- Drop the cached list a lesson is in.
function M.forget_list(lesson_path)
  store.cache_delete(cache_key(lesson_path:match("^/exercises/[^/]+") or lesson_path))
end

local function gated_message(html)
  local message = "lesson needs an upgraded account.\n"
  if not store.cookie() then
    return message .. "Have one? Use :Dictation cookie"
  elseif M.signed_in(html) then
    return message .. "Yours does not include it."
  end
  return message .. "Your login has expired.\nRenew it with :Dictation cookie"
end

---@param cb fun(lesson: table?, err: string?, position: integer?)
--- `position` is how many sentences the site has as done, if it could be read.
function M.lesson(path, cb)
  local key = cache_key(path)
  local hit = store.cache_get(key, config.options.cache_ttl.lesson)
  if hit and not store.cookie() then
    return cb(hit)
  end

  -- Logged in, always load the page: it has the position on the site.
  fetch(path, function(html, err)
    if not html then
      return cb(hit, not hit and err or nil)
    end
    local lesson, parse_err, globals = M.parse_lesson(html)
    local position = M.parse_position(html)
    if parse_err == "gated" then
      return cb(nil, gated_message(html))
    elseif hit then
      return cb(hit, nil, position)
    elseif lesson then
      store.cache_set(key, lesson)
      return cb(lesson, nil, position)
    elseif parse_err ~= "no_sentences" then
      return cb(nil, parse_err)
    end

    local id = tonumber(globals.lessonId)
    if not id then
      return cb(nil, "could not read the lesson;\nthe site may have changed")
    end
    fetch(("/api/lessons/%d"):format(id), function(text, api_err)
      local data = text and decode(text)
      if not data or not has_sentences(data) then
        return cb(nil, api_err or "the site sent no sentences for this lesson")
      end
      lesson = build_lesson(data, globals.nextExerciseUrl)
      store.cache_set(key, lesson)
      cb(lesson, nil, position)
    end)
  end)
end

local expired = "Your login has expired.\nRenew it with :Dictation cookie"

--- Read how many sentences of a lesson the site has as done.
function M.position(path, cb)
  fetch(path, function(html, err)
    local position = html and M.parse_position(html)
    if position then
      cb(position)
    else
      cb(nil, err or expired)
    end
  end)
end

--- Set the position in a lesson to this sentence. See sync.lua before calling it.
---@param complete boolean whether it is the last one. The site reports success but
--- does not save the last sentence, nor count the lesson, without being told.
function M.save_challenge(id, complete, cb)
  fetch(("/api/user/save-challenge/%d?complete=%d"):format(id, complete and 1 or 0), function(text, err)
    if err then
      cb(err:find("error: 40[13]") and expired or err)
    else
      -- A login page instead of JSON also means the login is gone.
      cb(not decode(text) and expired or nil)
    end
  end)
end

--- Tell the site that the user is practising now. See sync.lua before calling it.
---@param cb fun(today: string?) study time today as the site words it, nil if it failed
function M.update_progress(cb)
  fetch("/api/user/update-progress", function(text)
    local data = text and decode(text)
    local today = data and data.timeSpentToday
    cb(today and M.plain(tostring(today)))
  end, nil, true)
end

--- Ask the site whether it accepts a cookie. There is no page just for this, but
--- every lesson page names its user, so load a free one.
---@param cb fun(accepted: boolean?, err: string?)
function M.check_cookie(cookie, cb)
  fetch("/exercises/short-stories/1-first-snowfall.1/listen-and-type", function(html, err)
    if html then
      cb(M.signed_in(html))
    else
      cb(nil, err)
    end
  end, cookie)
end

return M
