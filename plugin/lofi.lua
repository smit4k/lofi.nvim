if vim.g.loaded_lofi == 1 then
  return
end
vim.g.loaded_lofi = 1

local actions = { "add", "next", "now", "pause", "play", "prev", "remove", "skip", "stop" }
vim.api.nvim_create_user_command("Lofi", function(command)
  local lofi = require("lofi")
  if command.args == "" then
    lofi.pick()
  elseif vim.tbl_contains(actions, command.args) then
    local action = command.args == "skip" and "next" or command.args
    lofi[action]()
  else
    vim.notify("Unknown Lofi command: " .. command.args, vim.log.levels.WARN, { title = "Lofi" })
  end
end, {
  nargs = "?",
  desc = "Manage lofi playlists or control playback",
  complete = function(prefix)
    return vim.tbl_filter(function(action)
      return vim.startswith(action, prefix)
    end, actions)
  end,
})
