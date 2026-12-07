if vim.g.loaded_dictation then
  return
end
vim.g.loaded_dictation = true

vim.api.nvim_create_user_command("Dictation", function(opts)
  require("dictation").command(opts.fargs)
end, {
  nargs = "*",
  desc = "Practise dictation from dailydictation.com",
  complete = function(lead, line)
    return require("dictation").complete(lead, line)
  end,
})
