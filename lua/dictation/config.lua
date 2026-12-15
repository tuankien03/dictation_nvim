local M = {}

M.defaults = {
  base_url = "https://dailydictation.com",
  speed = 1.0,
  autoplay = true, -- play each sentence as soon as it is shown
  input_height = 4,
  daily_goal = nil, -- sentences a day, e.g. 150: shows 37/150 and tells you when it is reached
  mpv = "mpv",
  mpv_args = {}, -- extra arguments, e.g. { "--volume=80" }
  -- Lists show what you completed on the website, so they expire sooner once logged in.
  cache_ttl = { list = 24 * 3600, account_list = 10 * 60, lesson = 7 * 24 * 3600 },
  -- Active in the answer window, in both insert and normal mode (quit: normal only).
  keys = {
    submit = "<CR>", -- check the answer; once correct, go to the next sentence
    replay = "<C-r>",
    hint = "<C-l>", -- uncover the first word that is still wrong
    reveal = "<C-g>", -- show the whole sentence
    next = "<C-n>",
    prev = "<C-p>",
    slower = "<M-,>",
    faster = "<M-.>",
    quit = "q",
  },
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
end

return M
