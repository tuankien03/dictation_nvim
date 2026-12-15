-- The practice screen: the lesson on top, the answer window below.
local api = require("dictation.api")
local check = require("dictation.check")
local config = require("dictation.config")
local player = require("dictation.player")
local store = require("dictation.store")
local sync = require("dictation.sync")

local M = {}

local ns = vim.api.nvim_create_namespace("dictation")
local ns_input = vim.api.nvim_create_namespace("dictation.input")

local S ---@type table? the open session

local function set_highlights()
  for name, link in pairs({
    Title = "Title",
    Muted = "Comment",
    Ok = "DiagnosticOk",
    Wrong = "DiagnosticError",
    Hint = "DiagnosticInfo",
    Bar = "DiagnosticOk",
  }) do
    vim.api.nvim_set_hl(0, "Dictation" .. name, { link = link, default = true })
  end
end

local function valid()
  return S ~= nil
    and vim.api.nvim_buf_is_valid(S.view_buf)
    and vim.api.nvim_buf_is_valid(S.input_buf)
    and vim.api.nvim_win_is_valid(S.view_win)
    and vim.api.nvim_win_is_valid(S.input_win)
end

local function challenge()
  return S.lesson.challenges[S.index]
end

local function save()
  store.save_lesson(S.path, {
    current = S.index,
    total = #S.lesson.challenges,
    done = S.done,
    finished = S.finished or nil,
    completed = S.completed or S.finished or nil, -- stays set when practised again
  })
end

--- Number of sentences done from the start without a gap.
local function done_in_a_row()
  local n = 0
  while S.done[tostring(n + 1)] do
    n = n + 1
  end
  return n
end

local function send_progress()
  local position = done_in_a_row()
  if store.cookie() and position > S.sent then
    S.sent = position
    local total = #S.lesson.challenges
    sync.save(S.path, { id = S.lesson.challenges[position].id, position = position, total = total })
  end
end

-- Rendering -----------------------------------------------------------------

-- Each line is a list of { text, highlight } chunks.
local function build_lines()
  local c, total = challenge(), #S.lesson.challenges
  local lines = {}
  local function add(...)
    lines[#lines + 1] = { ... }
  end

  local goal, today = config.options.daily_goal, store.today()
  local status = { goal and ("Today: %d/%d sentences"):format(today, goal) or ("Today: %d sentences"):format(today) }
  if store.cookie() then
    status[#status + 1] = sync.today
    status[#status + 1] = sync.is_pending(S.path) and "web: waiting" or "web: ok"
  end
  local width = 24
  local count = vim.tbl_count(S.done)
  local filled = math.floor(width * count / total)
  add({ S.lesson.name or S.path, "DictationTitle" })
  add(
    { ("Sentence %d/%d  "):format(S.index, total) },
    { ("━"):rep(filled), "DictationBar" },
    { ("━"):rep(width - filled), "DictationMuted" },
    { ("  %d done  ·  %.2fx"):format(count, player.speed()), "DictationMuted" }
  )
  add(
    { table.concat(status, "  ·  "), goal and today >= goal and "DictationOk" or "DictationMuted" },
    { goal and today >= goal and "  ✓" or "", "DictationOk" }
  )
  add()

  if #c.hints > 0 then
    add({ "Names and hints: " .. table.concat(c.hints, ", "), "DictationHint" })
    add()
  end

  if S.passed or S.revealed then
    add({ c.content, S.passed and "DictationOk" or "DictationHint" })
  elseif S.result then
    local chunks = {}
    for i, slot in ipairs(S.result.slots) do
      if i > 1 and not slot.glued then
        chunks[#chunks + 1] = { " " }
      end
      if slot.ok then
        chunks[#chunks + 1] = { slot.text, "DictationOk" }
      elseif S.hinted[i] then
        chunks[#chunks + 1] = { slot.text, "DictationHint" }
      else
        chunks[#chunks + 1] = { check.mask(slot.text), "DictationWrong" }
      end
    end
    lines[#lines + 1] = chunks
  else
    add({ "Listen, then type what you hear.", "DictationMuted" })
  end
  add()

  local submit = config.options.keys.submit or ":Dictation check"
  if S.passed and S.finished and S.index == total then
    add({ "✓ Lesson complete! ", "DictationOk" }, { S.lesson.next_path and submit .. " for the next lesson" or "" })
  elseif S.passed then
    add({ "✓ Correct. ", "DictationOk" }, { submit .. (S.index < total and " for the next sentence" or " to go on") })
  elseif S.result then
    add({ "✗ Not quite. Fix the marked parts and try again.", "DictationWrong" })
  end

  if S.passed and c.explanation ~= "" then
    add()
    for _, text in ipairs(vim.split(c.explanation, "\n")) do
      add({ text, "DictationMuted" })
    end
  end

  local header = false
  for i = total, 1, -1 do
    if S.done[tostring(i)] and i ~= S.index then
      if not header then
        header = true
        add()
        add({ "Completed sentences", "DictationTitle" })
      end
      add({ ("%3d  "):format(i), "DictationMuted" }, { S.lesson.challenges[i].content })
    end
  end
  return lines
end

local function render()
  if not valid() then
    return
  end
  local text, marks = {}, {}
  for row, chunks in ipairs(build_lines()) do
    local line = ""
    for _, chunk in ipairs(chunks) do
      local from = #line
      line = line .. chunk[1]:gsub("\n", " ")
      if chunk[2] then
        marks[#marks + 1] = { row - 1, from, #line, chunk[2] }
      end
    end
    text[row] = line
  end
  vim.bo[S.view_buf].modifiable = true
  vim.api.nvim_buf_set_lines(S.view_buf, 0, -1, false, text)
  vim.bo[S.view_buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(S.view_buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(S.view_buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4] })
  end
  vim.api.nvim_win_set_cursor(S.view_win, { 1, 0 })
end

-- Answer --------------------------------------------------------------------

local function answer()
  return table.concat(vim.api.nvim_buf_get_lines(S.input_buf, 0, -1, false), " ")
end

local function set_answer(text)
  vim.api.nvim_buf_set_lines(S.input_buf, 0, -1, false, { text })
end

local function cursor_to_end()
  local line = vim.api.nvim_buf_get_lines(S.input_buf, 0, 1, false)[1] or ""
  vim.api.nvim_win_set_cursor(S.input_win, { 1, #line })
end

local function show(index)
  S.index = index
  S.result, S.revealed, S.passed, S.hinted = nil, false, false, {}
  local c = challenge()
  vim.api.nvim_buf_clear_namespace(S.input_buf, ns_input, 0, -1)
  set_answer((c.default:gsub("\n", " ")))
  cursor_to_end()
  save()
  render()
  sync.active()
  if config.options.autoplay then
    M.replay()
  end
end

-- Actions -------------------------------------------------------------------

local function action(fn)
  return function(...)
    if not valid() then
      vim.notify("Dictation: no lesson is open", vim.log.levels.WARN)
      return
    end
    sync.active()
    return fn(...)
  end
end

M.replay = action(function()
  local audio = challenge().audio
  if audio then
    player.play(audio)
  else
    vim.notify("Dictation: this sentence has no audio", vim.log.levels.WARN)
  end
end)

local function grade()
  local text = answer()
  if vim.api.nvim_buf_line_count(S.input_buf) > 1 then
    set_answer(text) -- keep error positions on one line
    cursor_to_end()
  end
  S.result = check.run(S.lesson, challenge(), text)
  vim.api.nvim_buf_clear_namespace(S.input_buf, ns_input, 0, -1)
  for _, e in ipairs(S.result.errors) do
    vim.api.nvim_buf_set_extmark(S.input_buf, ns_input, 0, e.from, { end_col = e.to, hl_group = "DictationWrong" })
  end
  S.checked_tick = vim.api.nvim_buf_get_changedtick(S.input_buf)
end

M.check = action(function()
  if S.passed then
    return M.next()
  end
  if vim.trim(answer()) == "" then
    return M.replay()
  end
  grade()
  if S.result.ok then
    S.passed = true
    -- Counted once per sentence, also when a finished lesson is practised again.
    if not S.done[tostring(S.index)] then
      local today, goal = store.add_today(), config.options.daily_goal
      if goal and today == goal then
        vim.notify(("Dictation: %d sentences today. Goal reached!"):format(goal))
      end
    end
    S.done[tostring(S.index)] = true
    S.finished = S.finished or vim.tbl_count(S.done) == #S.lesson.challenges
    save()
    send_progress()
  end
  render()
end)

M.hint = action(function()
  if S.passed or S.revealed then
    return
  end
  grade()
  for i, slot in ipairs(S.result.slots) do
    if not slot.ok and not S.hinted[i] then
      S.hinted[i] = true
      break
    end
  end
  render()
end)

M.reveal = action(function()
  S.revealed = true
  render()
end)

M.next = action(function()
  if S.index < #S.lesson.challenges then
    return show(S.index + 1)
  end
  if not S.finished then
    for i = 1, #S.lesson.challenges do
      if not S.done[tostring(i)] then
        vim.notify(("Dictation: sentence %d is still to do"):format(i))
        return show(i)
      end
    end
  end
  if S.lesson.next_path then
    M.open(S.lesson.next_path)
  else
    vim.notify("Dictation: this was the last lesson")
  end
end)

M.prev = action(function()
  if S.index > 1 then
    show(S.index - 1)
  end
end)

M.go = action(function(index)
  if index and index >= 1 and index <= #S.lesson.challenges and index % 1 == 0 then
    show(index)
  else
    vim.notify("Dictation: choose a sentence from 1 to " .. #S.lesson.challenges, vim.log.levels.WARN)
  end
end)

M.speed = action(function(value)
  player.set_speed(value)
  render()
end)

M.browse = action(function()
  vim.ui.open(config.options.base_url .. S.path)
end)

function M.close()
  local old = S
  if not old then
    return
  end
  S = nil
  player.stop()
  pcall(vim.api.nvim_del_augroup_by_id, old.group)
  vim.cmd.stopinsert()
  if vim.api.nvim_tabpage_is_valid(old.tab) and #vim.api.nvim_list_tabpages() > 1 then
    vim.cmd.tabclose(vim.api.nvim_tabpage_get_number(old.tab))
  end
  for _, buf in ipairs({ old.view_buf, old.input_buf }) do
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
end

-- Windows -------------------------------------------------------------------

local function scratch(filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].filetype = filetype
  return buf
end

local function set_keys()
  local keys = config.options.keys
  local actions = {
    submit = { M.check, "Check / next" },
    replay = { M.replay, "Replay" },
    hint = { M.hint, "Hint" },
    reveal = { M.reveal, "Show the sentence" },
    next = { M.next, "Next sentence" },
    prev = { M.prev, "Previous sentence" },
    slower = {
      function()
        M.speed(player.speed() - 0.1)
      end,
      "Slower",
    },
    faster = {
      function()
        M.speed(player.speed() + 0.1)
      end,
      "Faster",
    },
  }
  for name, item in pairs(actions) do
    if keys[name] then
      vim.keymap.set({ "n", "i" }, keys[name], item[1], { buffer = S.input_buf, desc = item[2] })
    end
  end
  if keys.quit then
    for _, buf in ipairs({ S.view_buf, S.input_buf }) do
      vim.keymap.set("n", keys.quit, M.close, { buffer = buf, desc = "Close the lesson", nowait = true })
    end
  end
end

local function winbar()
  local keys, parts = config.options.keys, {}
  for _, item in ipairs({
    { "submit", "check" },
    { "replay", "replay" },
    { "hint", "hint" },
    { "reveal", "reveal" },
    { "next", "skip" },
    { "prev", "back" },
    { "slower", "slower" },
    { "faster", "faster" },
  }) do
    if keys[item[1]] then
      parts[#parts + 1] = (keys[item[1]] .. " " .. item[2]):gsub("%%", "%%%%")
    end
  end
  return "%#DictationMuted# " .. table.concat(parts, "  ")
end

local function create_windows()
  vim.cmd.tabnew()
  local empty = vim.api.nvim_get_current_buf()
  S.tab = vim.api.nvim_get_current_tabpage()
  S.view_buf, S.input_buf = scratch("dictation"), scratch("dictation_input")

  S.view_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(S.view_win, S.view_buf)
  vim.api.nvim_buf_delete(empty, { force = true })
  S.input_win = vim.api.nvim_open_win(S.input_buf, true, {
    split = "below",
    win = S.view_win,
    height = config.options.input_height,
  })

  for _, win in ipairs({ S.view_win, S.input_win }) do
    local wo = vim.wo[win][0]
    wo.number, wo.relativenumber, wo.signcolumn = false, false, "no"
    wo.wrap, wo.linebreak, wo.list, wo.spell = true, true, false, false
    wo.cursorline, wo.foldenable = false, false
  end
  vim.wo[S.input_win][0].winfixheight = true
  vim.wo[S.input_win][0].winbar = winbar()

  -- Completion and auto-closed quotes would get in the way of dictation.
  vim.b[S.input_buf].completion = false -- blink.cmp
  vim.b[S.input_buf].minipairs_disable = true

  S.group = vim.api.nvim_create_augroup("dictation.session", { clear = true })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = S.group,
    buffer = S.input_buf,
    callback = function()
      -- Marks describe the last checked text; drop them once it is edited.
      if S and S.result and vim.api.nvim_buf_get_changedtick(S.input_buf) ~= S.checked_tick then
        vim.api.nvim_buf_clear_namespace(S.input_buf, ns_input, 0, -1)
      end
    end,
  })
  local id = S
  vim.api.nvim_create_autocmd("WinClosed", {
    group = S.group,
    pattern = { tostring(S.view_win), tostring(S.input_win) },
    callback = function()
      vim.schedule(function()
        if S == id then
          M.close()
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", { group = S.group, callback = player.stop })
  set_keys()
end

---@param position integer? sentences the site has as done
local function start(path, lesson, position)
  set_highlights()
  local saved = store.progress().lessons[path] or {}
  local fresh = {
    path = path,
    lesson = lesson,
    done = saved.done or {},
    finished = saved.finished,
    completed = saved.completed or saved.finished,
    sent = position or 0,
  }
  if valid() then
    for _, key in ipairs({ "tab", "view_buf", "input_buf", "view_win", "input_win", "group" }) do
      fresh[key] = S[key]
    end
    -- WinClosed compares against the session table, so reuse it.
    for key in pairs(S) do
      S[key] = nil
    end
    for key, value in pairs(fresh) do
      S[key] = value
    end
    vim.api.nvim_set_current_tabpage(S.tab)
  else
    M.close()
    S = fresh
    create_windows()
  end
  vim.api.nvim_set_current_win(S.input_win)
  -- A finished lesson starts over; otherwise continue where it was left.
  local index = 1
  if saved.finished then
    S.done, S.finished = {}, nil
  elseif saved.current and saved.current <= #lesson.challenges then
    index = saved.current
  end
  -- Pick up from the website when it is further along.
  if position and position > done_in_a_row() and position < #lesson.challenges then
    for i = 1, position do
      S.done[tostring(i)] = true
    end
    index = position + 1
  end
  sync.set_verified(path, position ~= nil)
  show(index)
  vim.cmd("startinsert!")
end

sync.on_change = function()
  if S then
    render()
  end
end

local function load(path)
  api.lesson(path, function(lesson, err, position)
    if lesson then
      start(path, lesson, position)
    else
      vim.notify("Dictation: " .. err, vim.log.levels.WARN)
    end
  end)
end

function M.open(path)
  -- Send what is left first, so the position read from the site is up to date.
  if store.cookie() and next(store.pending()) then
    sync.flush(function()
      load(path)
    end)
  else
    load(path)
  end
end

return M
