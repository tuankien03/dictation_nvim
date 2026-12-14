-- Run from the project root: nvim --clean --headless -l tests/run.lua
vim.opt.rtp:prepend(vim.fn.getcwd())
local api, check = require("dictation.api"), require("dictation.check")

local failed = 0
local function eq(name, got, want)
  if vim.deep_equal(got, want) then
    print("ok    " .. name)
  else
    failed = failed + 1
    print(("FAIL  %s\n  got  %s\n  want %s"):format(name, vim.inspect(got), vim.inspect(want)))
  end
end

local function shown(result)
  return table.concat(
    vim.tbl_map(function(s)
      return s.ok and s.text or check.mask(s.text)
    end, result.slots),
    " "
  )
end

local cat = { { "She is", "She's" }, { "feeding" }, { "the" }, { "old" }, { "cat." } }
eq("exact", check.words(cat, "She is feeding the old cat.").ok, true)
eq("alternative, case, punctuation", check.words(cat, "she’s feeding, THE old cat").ok, true)
eq("empty", check.words(cat, "").ok, false)
local r = check.words(cat, "she is feeding old cat")
eq("missing word: not ok", r.ok, false)
eq("missing word: rest stays right", shown(r), "She is feeding ••• old cat.")
eq("missing word: nothing typed is wrong", r.errors, {})
r = check.words(cat, "she is feeding the odd cat")
eq("wrong word", shown(r), "She is feeding the ••• cat.")
eq("wrong word position", r.errors, { { from = 19, to = 22 } })
r = check.words(cat, "she is feeding the very old cat")
eq("extra word", { r.ok, shown(r), r.errors }, { false, "She is feeding the old cat.", { { from = 19, to = 23 } } })
eq("hyphen typed as space", check.words({ { "26th", "twenty-sixth" } }, "twenty sixth").ok, true)
eq("hyphen typed as hyphen", check.words({ { "26th", "twenty-sixth" } }, "twenty-sixth").ok, true)
eq("lone dash is free", check.words({ { "yes" }, { "-" }, { "no" } }, "yes no").ok, true)
eq("accents", check.words({ { "café" } }, "cafe").ok, true)
eq("longer alternative", check.words({ { "am", "I am" }, { "here" } }, "I am here").ok, true)

local bucket = vim.tbl_map(function(word)
  return { word }
end, vim.split("I put a bucket under a cow.", " "))
eq(
  "half a sentence: first of equal words",
  shown(check.words(bucket, "i put a")),
  "I put a •••••• ••••• • •••."
)
eq(
  "half a sentence: typo",
  shown(check.words(bucket, "i put a bukcet")),
  "I put a •••••• ••••• • •••."
)
eq("both equal words", shown(check.words(bucket, "i put a under a cow")), "I put a •••••• under a cow.")
eq("match beats replacing", shown(check.words({ { "a" }, { "cow" } }, "um a")), "a •••")
local thanks = { { "that" }, { "we are", "we're" }, { "lucky." } }
r = check.words(thanks, "that we all")
eq(
  "words of one part: half right",
  { shown(r), r.errors },
  { "that we ••• •••••.", { { from = 8, to = 11 } } }
)
eq("words of one part: either option", check.words(thanks, "that we're lucky").ok, true)
eq("words of one part: in full", check.words(thanks, "That we are lucky.").ok, true)
eq(
  "words of one part: half of the other option",
  shown(check.words(thanks, "that we lucky")),
  "that we ••• lucky."
)

local phone = { { "(555)" }, { "010-9999" } }
eq("characters", check.characters(phone, "5550109999").ok, true)
r = check.characters(phone, "555 018")
eq("characters: prefix", { r.slots[1].text, check.mask(r.slots[2].text) }, { "(555) 01", "•-••••" })
eq("characters: error", r.errors, { { from = 6, to = 7 } })
eq("characters: empty", check.characters(phone, "").errors, {})

local function page(body, globals)
  return body .. "<script>window.appGlobals = " .. vim.json.encode(globals) .. ";</script>"
end
local globals = {
  lessonId = 7,
  lessonName = "Test",
  youtubeVideoId = "abc_-1",
  challenges = {
    { content = "Hi.", solution = { { "Hi." } }, audioSrc = "https://x.test/1.mp3", hint = vim.NIL },
    { content = "Yo.", solution = { { "Yo." } }, audioSrc = vim.NIL, timeStart = 1.5, timeEnd = 2 },
  },
}
local lesson = assert(api.parse_lesson(page('<div id="app-dictation">', globals)))
eq("lesson: mp3", lesson.challenges[1].audio, { url = "https://x.test/1.mp3" })
eq("lesson: video", lesson.challenges[2].audio, { url = "ytdl://abc_-1", start = 1.5, stop = 2 })
local gated = { api.parse_lesson(page("You must <strong>upgrade</strong> your account", globals)) }
eq("lesson: gated lessons stay closed", gated, { nil, "gated" })
local function item(id, star)
  local link = '<a href="/exercises/t/%s.%d/listen-and-type"> <span class="x">L%d</span></a> <small>3 parts</small>'
  return (star and '<i title="Completions: ' .. star .. '"></i>' or "") .. link:format("l", id, id)
end
local function completions(html)
  return vim.tbl_map(function(l)
    return l.completions or "none"
  end, api.parse_lessons(html))
end
eq("list: completions", completions(item(1, 1) .. item(2, 0) .. item(3, 12)), { 1, 0, 12 })
eq("list: guest", completions(item(1) .. item(2)), { "none", "none" })
eq("list: star belongs to the next link", completions(item(1) .. item(2, 4)), { "none", 4 })
local started = vim.uv.hrtime()
api.parse_lessons((" "):rep(50000) .. item(1))
eq("list: a long page without stars is quick", vim.uv.hrtime() - started < 5e8, true)
local badge = '<span class=" fs-4" title="PRO lesson">💎</span>'
eq(
  "list: PRO badge belongs to the link before it",
  vim.tbl_map(function(l)
    return l.pro
  end, api.parse_lessons(item(1) .. item(2, 0) .. badge .. item(3, 1) .. item(4) .. badge)),
  { false, true, false, true }
)
eq(
  "lesson: no sentences",
  { api.parse_lesson(page('<div id="app-dictation">', { lessonId = 1 })) },
  { nil, "no_sentences", { lessonId = 1 } }
)
eq("position", api.parse_position('{"completedChallengeIndex":4,"userId":42}'), 5)
eq("position: none yet", api.parse_position('{"completedChallengeIndex":-1,"userId":42}'), 0)
eq("position: guest", api.parse_position('{"completedChallengeIndex":-1,"userId":null}'), nil)
eq("signed in: number", api.signed_in('{"lessonId":1,"userId":42,"userSsoId":null}'), true)
eq("signed in: string", api.signed_in('{"userId":"42"}'), true)
eq("signed in: guest", api.signed_in('{"userId":null}'), false)
eq("signed in: unknown page", api.signed_in("<html>"), false)
eq("cookie: header", api.parse_cookie(" Cookie: a=1; b=x=y\r\n"), "a=1; b=x=y")
eq("cookie: value only", api.parse_cookie("a=1"), "a=1")
eq("cookie: something else", api.parse_cookie("hello world"), nil)
eq("plain", api.plain("<p>It&#039;s&nbsp;<b>ok</b></p>\n<p>a &amp; b</p>"), "It's ok\na & b")

-- Sending progress, with the site and the files on disk replaced by tables.
local store, sync = require("dictation.store"), require("dictation.sync")
local pending, requests, site = {}, {}, 0
local cookie = "a=1"
store.cookie = function()
  return cookie
end
store.pending = function()
  return vim.deepcopy(pending)
end
store.update_pending = function(change)
  change(pending)
end
store.cache_delete = function() end
vim.system = function(cmd, _, cb)
  requests[#requests + 1] = cmd[#cmd]:match("^https://[^/]+(.*)")
  if vim.tbl_contains(cmd, "--data") then
    requests[#requests] = "POST " .. requests[#requests]
    return cb({ code = 0, stderr = "", stdout = '{"timeSpentToday":" 5 minutes\\n"}' })
  end
  cb({ code = 0, stderr = "", stdout = ('{"completedChallengeIndex":%d,"userId":42}'):format(site - 1) })
end
local function sent(position)
  requests = {}
  sync.save("/exercises/t/l.1/listen-and-type", { id = 100 + position, position = position, total = 3 })
  vim.wait(1000, function()
    return next(pending) == nil
  end, 5)
  return requests
end
local lesson_page = "/exercises/t/l.1/listen-and-type"
eq("sync: checks the position first", sent(2), { lesson_page, "/api/user/save-challenge/102?complete=0" })
eq("sync: the last sentence completes the lesson", sent(3), { "/api/user/save-challenge/103?complete=1" })
site = 3
sync.set_verified(lesson_page, false)
eq("sync: never moves the site back", sent(2), { lesson_page })

requests, cookie = {}, nil
sync.active()
eq("study time: nothing sent for guests", requests, {})
cookie = "a=1"
local real_time, clock = os.time, os.time()
os.time = function()
  return clock
end
sync.active()
clock = clock + 39
sync.active()
eq("study time: at most once every 40 seconds", requests, { "POST /api/user/update-progress" })
vim.wait(1000, function()
  return sync.today ~= nil
end, 5)
eq("study time: today", sync.today, "5 minutes")
clock = clock + 1
sync.active()
eq("study time: sent again after 40 seconds", #requests, 2)
os.time = real_time

print(failed == 0 and "all passed" or failed .. " failed")
os.exit(failed == 0 and 0 or 1)
