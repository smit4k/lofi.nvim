local M = {}

local frames = {
  "▂▃▆▅▂▁▃▂",
  "▁▄▅▇▃▂▄▁",
  "▂▅▇▅▄▃▂▂",
  "▃▅▆▃▂▄▃▁",
  "▁▃▅▆▅▂▁▃",
  "▂▄▃▅▆▄▂▁",
}

function M.now_playing(track)
  local ok, notify = pcall(require, "notify")
  if not ok then
    vim.notify(track.title .. " — " .. track.artist, vim.log.levels.INFO, { title = "Lofi" })
    return
  end

  local timer, stopped
  local function stop()
    stopped = true
    if timer then
      timer:close()
      timer = nil
    end
  end

  notify({ track.title, track.artist, frames[1] }, vim.log.levels.INFO, {
    title = "Lofi",
    timeout = 3000,
    render = function(buf, notification)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, notification.message)
    end,
    on_open = function(win)
      if stopped then
        return
      end
      local buf = vim.api.nvim_win_get_buf(win)
      local tick = 0
      timer = assert(vim.uv.new_timer())
      timer:start(
        125,
        125,
        vim.schedule_wrap(function()
          if stopped or tick == 23 or not vim.api.nvim_win_is_valid(win) then
            stop()
            return
          end
          tick = tick + 1
          vim.bo[buf].modifiable = true
          vim.api.nvim_buf_set_lines(buf, 2, 3, false, { frames[(tick % #frames) + 1] })
          vim.bo[buf].modifiable = false
        end)
      )
    end,
    on_close = stop,
  })
  return stop
end

return M
