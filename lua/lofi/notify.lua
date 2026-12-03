local M = {}
local namespace = vim.api.nvim_create_namespace("lofi-now-playing")

local frames = {
  "▂▃▆▅▂▁▃▂",
  "▁▄▅▇▃▂▄▁",
  "▂▅▇▅▄▃▂▂",
  "▃▅▆▃▂▄▃▁",
  "▁▃▅▆▅▂▁▃",
  "▂▄▃▅▆▄▂▁",
}

function M.now_playing(track)
  local heading = "Lofi | Now playing"
  local gap = "  "
  local song = track.title .. " - " .. track.artist
  local ok, notify = pcall(require, "notify")
  if not ok then
    vim.notify(song, vim.log.levels.INFO, { title = heading })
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

  notify({ song }, vim.log.levels.INFO, {
    title = { heading, gap .. frames[1] },
    icon = "",
    timeout = 3000,
    render = function(buf, notification, highlights, config)
      require("notify.render").default(buf, notification, highlights, config)
      vim.api.nvim_set_hl(0, "LofiNowPlayingTitle", { bold = true, default = true })
      vim.api.nvim_buf_set_extmark(buf, namespace, 2, 0, {
        id = 1,
        end_col = #track.title,
        hl_group = "LofiNowPlayingTitle",
        priority = 60, -- Layer bold over the default body highlight.
      })
    end,
    on_open = function(win)
      if stopped then
        return
      end
      local buf = vim.api.nvim_win_get_buf(win)
      -- Update nvim-notify's right title so it stays aligned to the window edge.
      local render_namespace = require("notify.render.base").namespace()
      local header_marks = vim.api.nvim_buf_get_extmarks(buf, render_namespace, { 0, 0 }, { 0, 0 }, { details = true })
      local visualizer
      for _, mark in ipairs(header_marks) do
        if mark[4].virt_text_pos == "right_align" then
          visualizer = mark
          break
        end
      end
      if not visualizer then
        return
      end
      if vim.api.nvim_win_get_width(win) < vim.api.nvim_strwidth(heading .. gap .. frames[1]) + 2 then
        vim.api.nvim_buf_del_extmark(buf, render_namespace, visualizer[1])
        return
      end
      local decoration = {
        id = visualizer[1],
        virt_text = visualizer[4].virt_text,
        virt_text_pos = "right_align",
        priority = visualizer[4].priority,
      }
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
          decoration.virt_text[2][1] = gap .. frames[(tick % #frames) + 1]
          vim.api.nvim_buf_set_extmark(buf, render_namespace, 0, 0, decoration)
        end)
      )
    end,
    on_close = stop,
  })
  return stop
end

return M
