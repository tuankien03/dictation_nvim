local M = {}

function M.check()
  local mpv = require("dictation.config").options.mpv
  vim.health.start("dictation")
  for _, tool in ipairs({
    { "curl", "error", "needed to load lessons" },
    { mpv, "error", "needed to play audio" },
    { "yt-dlp", "warn", "needed for lessons based on YouTube videos" },
  }) do
    if vim.fn.executable(tool[1]) == 1 then
      vim.health.ok(tool[1] .. " found")
    else
      vim.health[tool[2]](tool[1] .. " not found: " .. tool[3])
    end
  end
end

return M
