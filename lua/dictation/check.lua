-- Grades an answer. Case and punctuation are ignored, as on the website.
local M = {}

local accents = {}
for base, list in pairs({
  a = "àáâãäå",
  c = "ç",
  e = "èéêë",
  i = "ìíîï",
  n = "ñ",
  o = "òóôõö",
  u = "ùúûü",
  y = "ýÿ",
}) do
  for char in list:gmatch("[\194-\244][\128-\191]+") do
    accents[char] = base
  end
end

function M.normalize(text)
  text = vim.fn.tolower(text)
  text = text:gsub("\226\128[\128-\191]", "") -- curly quotes, dashes, ellipsis
  text = text:gsub("[\195][\128-\191]", accents)
  return (text:gsub("[%z\1-\127]", function(c)
    return c:match("%w") or ""
  end))
end

-- An alternative may be several words ("she is"), and a hyphenated word may be
-- typed as separate ones ("twenty sixth" for "twenty-sixth").
local function alternative(text)
  local words = #vim.split(vim.trim(text), "%s+")
  local _, hyphens = text:gsub("%w%-%w", "")
  return { norm = M.normalize(text), min = words, max = words + hyphens }
end

---@class dictation.Result
---@field ok boolean
---@field slots { text: string, ok: boolean }[] the expected sentence, piece by piece
---@field errors { from: integer, to: integer }[] wrong byte ranges in the answer (0-based, end-exclusive)

--- Align the typed words with the expected ones using the fewest edits, so one
--- missed word does not make the rest of the sentence wrong.
---@return dictation.Result
function M.words(solution, answer)
  local typed = {}
  for from, word, to in answer:gmatch("()(%S+)()") do
    local norm = M.normalize(word)
    if norm ~= "" then
      typed[#typed + 1] = { norm = norm, from = from - 1, to = to - 1 }
    end
  end

  -- One slot per word. A part of the solution may hold several words ("we are",
  -- or "we're"): its words are also checked one by one, so that typing half of it
  -- is half right, and `whole[i]` matches it all at once with any of its options.
  local slots, alts, whole = {}, {}, {}
  for _, options in ipairs(solution) do
    local words = vim.split(vim.trim(options[1]), "%s+")
    local first = #slots + 1
    if #words > 1 then
      whole[first] = { alts = vim.tbl_map(alternative, options), count = #words }
    end
    for _, word in ipairs(words) do
      slots[#slots + 1] = { text = word, ok = false }
      alts[#slots] = #words > 1 and { alternative(word) } or vim.tbl_map(alternative, options)
    end
  end

  -- Calls `found(n)` for each number of typed words, from j on, that fit one of `list`.
  local function fit(list, j, found)
    for _, alt in ipairs(list) do
      if alt.norm == "" then
        found(0) -- only punctuation: nothing to type
      end
      for n = math.max(alt.min, 1), math.min(alt.max, #typed - j + 1) do
        local joined = ""
        for k = j, j + n - 1 do
          joined = joined .. typed[k].norm
        end
        if joined == alt.norm then
          found(n)
        end
      end
    end
  end

  -- Calls `found(n, count)` when n typed words, from j on, fit `count` slots from i on.
  local function match(i, j, found)
    fit(alts[i], j, function(n)
      found(n, 1)
    end)
    if whole[i] then
      fit(whole[i].alts, j, function(n)
        found(n, whole[i].count)
      end)
    end
  end

  -- cost[i][j]: cheapest way to turn the typed words from j on into the slots from
  -- i on. Fewest edits come first, then most matches. It is built from the end so
  -- that it can be followed from the start: of equal ways, the one that matches the
  -- earliest words wins, which is what someone who typed half a sentence expects.
  local EDIT, MATCH = 10000, -1
  local cost, step = {}, {}
  for i = #slots + 1, 1, -1 do
    cost[i], step[i] = {}, {}
    for j = #typed + 1, 1, -1 do
      local best, how = math.huge, nil
      local function try(value, action)
        if value < best then
          best, how = value, action
        end
      end
      if i > #slots and j > #typed then
        best = 0
      end
      if i <= #slots then
        match(i, j, function(n, count)
          try(cost[i + count][j + n] + MATCH * count, { count, n, true })
        end)
        if j <= #typed then
          try(cost[i + 1][j + 1] + EDIT, { 1, 1 })
        end
        try(cost[i + 1][j] + EDIT, { 1, 0 })
      end
      if j <= #typed then
        try(cost[i][j + 1] + EDIT, { 0, 1 })
      end
      cost[i][j], step[i][j] = best, how
    end
  end

  local ok, errors = true, {}
  local i, j = 1, 1
  while i <= #slots or j <= #typed do
    local s = step[i][j]
    if s[3] then
      for k = i, i + s[1] - 1 do
        slots[k].ok = true
      end
    else
      ok = false
      if s[2] == 1 then
        errors[#errors + 1] = { from = typed[j].from, to = typed[j].to }
      end
    end
    i, j = i + s[1], j + s[2]
  end

  return { ok = ok, slots = slots, errors = errors }
end

--- Spelling and number lessons: compare characters and ignore spacing.
---@return dictation.Result
function M.characters(solution, answer)
  local options = solution[1]
  if #solution > 1 then
    local first = vim.tbl_map(function(o)
      return o[1]
    end, solution)
    options = { table.concat(first, " ") }
  end

  local typed = M.normalize(answer)
  local best, common = options[1], -1
  for _, option in ipairs(options) do
    local want = M.normalize(option)
    if want == typed then
      return { ok = true, slots = { { text = option, ok = true } }, errors = {} }
    end
    local n = 0
    while n < #want and want:byte(n + 1) == typed:byte(n + 1) do
      n = n + 1
    end
    if n > common then
      best, common = option, n
    end
  end

  -- Byte length of the prefix of `text` holding `n` normalized bytes.
  local function prefix(text, n)
    if n == 0 then
      return 0
    end
    for _, pos in ipairs(vim.str_utf_pos(text)) do
      local to = pos + vim.str_utf_end(text, pos)
      if #M.normalize(text:sub(1, to)) >= n then
        return to
      end
    end
    return #text
  end

  local cut = prefix(best, common)
  local slots = {}
  if cut > 0 then
    slots[1] = { text = best:sub(1, cut), ok = true }
  end
  if cut < #best then
    slots[#slots + 1] = { text = best:sub(cut + 1), ok = false, glued = cut > 0 }
  end
  local from = prefix(answer, common)
  return { ok = false, slots = slots, errors = from < #answer and { { from = from, to = #answer } } or {} }
end

function M.run(lesson, challenge, answer)
  return (lesson.characters and M.characters or M.words)(challenge.solution, answer)
end

--- Hide letters but keep punctuation and length as a clue.
function M.mask(text)
  local out = {}
  for _, pos in ipairs(vim.str_utf_pos(text)) do
    local char = text:sub(pos, pos + vim.str_utf_end(text, pos))
    out[#out + 1] = M.normalize(char) ~= "" and "•" or char
  end
  return table.concat(out)
end

return M
