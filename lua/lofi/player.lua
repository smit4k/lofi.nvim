local uv = vim.uv
local notice = require("lofi.notify")
local playlists = require("lofi.playlists")
local M = {}

local tracks, index
local failures = 0
local current, job
local prepare

local function warn(message)
  vim.notify(message, vim.log.levels.WARN, { title = "Lofi" })
end

local function stop_notice(request)
  if request.stop_notice then
    request.stop_notice()
    request.stop_notice = nil
  end
end

local function activate(request)
  if current then
    stop_notice(current)
  end
  if job and current and current.process == job and not job:is_closing() then
    if current.track.live then
      -- Let mpv cancel its extractor before exiting.
      job:kill("sigterm")
      if current.paused then
        job:kill("sigcont")
      end
    else
      job:kill("sigkill")
    end
  end
  if current and current.tempdir then
    vim.fn.delete(current.tempdir, "rf")
  end
  current = request
  if not job and request then
    prepare(request)
  end
end

local function advance(offset)
  index = (index + offset - 1) % #tracks + 1
  activate({ track = tracks[index] })
end

local function failed(request, message)
  -- Defer synchronous failures so skipping a playlist cannot recurse on the Lua stack.
  vim.schedule(function()
    if current ~= request then
      return
    end
    warn(request.track.title .. ": " .. message)
    failures = failures + 1
    if failures >= #tracks then
      activate(nil)
      warn("Stopped after a full pass without a playable track.")
    else
      advance(1)
    end
  end)
end

local function run(request, args, done)
  local ok, process = pcall(
    vim.system,
    args,
    { text = true, stdout = request.track.live == true },
    vim.schedule_wrap(function(result)
      job = nil
      if current ~= request then
        if current then
          prepare(current)
        end
      elseif result.code == 0 and result.signal == 0 then
        done()
      else
        local stdout = vim.trim(result.stdout or ""):match("^[^\r\n]+")
        local stderr = vim.trim(result.stderr or ""):match("^[^\r\n]+")
        failed(request, stdout or stderr or ("%s exited with code %d."):format(args[1], result.code))
      end
    end)
  )
  if not ok then
    failed(request, tostring(process))
    return
  end
  job = process
  request.process = process
  return process
end

local function play_audio(request, args)
  local playback = run(request, args, function()
    failures = 0
    advance(1)
  end)
  request.playback = playback
  if not playback or request.track.live then
    return
  end
  vim.defer_fn(function()
    if current == request and not request.paused and not playback:is_closing() then
      request.stop_notice = notice.now_playing(request.track)
    end
  end, 120)
end

local function stream_args(source)
  if vim.fn.executable("mpv") == 0 then
    return nil, "Install mpv to play livestreams."
  end

  local args = { "mpv", "--no-config", "--no-video", "--no-input-terminal", "--msg-level=all=error" }
  if playlists.is_youtube(source) then
    if vim.fn.executable("yt-dlp") == 0 then
      return nil, "Install yt-dlp to play YouTube livestreams."
    end
    args[#args + 1] = "--script-opts=ytdl_hook-try_ytdl_first=yes,ytdl_hook-ytdl_path=yt-dlp"
  end
  return args
end

function M.check_stream(source, callback)
  local args, err = stream_args(source)
  if not args then
    callback(err)
    return
  end
  vim.list_extend(args, { "--ao=null", "--length=1", "--", source })
  local ok = pcall(
    vim.system,
    args,
    { timeout = 20000, stdout = false, stderr = false },
    vim.schedule_wrap(function(result)
      if result.code == 0 and result.signal == 0 then
        callback()
      else
        callback("Could not play audio from that livestream.")
      end
    end)
  )
  if not ok then
    callback("Could not start mpv to check the livestream.")
  end
end

prepare = function(request)
  if request.paused then
    return
  end

  local platform = uv.os_uname().sysname
  if platform ~= "Darwin" and platform ~= "Linux" then
    failed(request, "Playback is available on macOS and Linux.")
    return
  end
  if request.track.live then
    local args, err = stream_args(request.track.source)
    if args then
      play_audio(request, vim.list_extend(args, { "--", request.track.source }))
    else
      failed(request, err)
    end
    return
  end
  local executable = platform == "Darwin" and "/usr/bin/afplay" or "pw-play"
  if vim.fn.executable(executable) == 0 then
    failed(request, "Audio player unavailable: " .. executable)
    return
  end
  if request.path then
    play_audio(request, { executable, request.path })
    return
  end

  local source = request.track.source
  if not source:match("^https?://") then
    local stat = uv.fs_stat(source)
    if stat and stat.type == "file" then
      play_audio(request, { executable, source })
    else
      failed(request, "File does not exist or is not a regular file.")
    end
    return
  end

  if vim.fn.executable("curl") == 0 then
    failed(request, "Install curl to play direct audio URLs.")
    return
  end
  local dir, err = uv.fs_mkdtemp(vim.fn.tempname() .. "-lofi-XXXXXX")
  if not dir then
    failed(request, "Could not create a temporary audio directory: " .. err)
    return
  end
  request.tempdir = dir
  local url_path = source:match("^https?://[^/?#]+(/[^?#]*)") or ""
  local extension = url_path:match("/[^/]*%.(%w+)$")
  local path = dir .. "/track" .. (extension and "." .. extension:sub(1, 10) or "")
  run(request, {
    "curl",
    "--disable",
    "--fail",
    "--silent",
    "--show-error",
    "--location",
    "--globoff",
    "--proto",
    "=http,https",
    "--proto-redir",
    "=http,https",
    "--connect-timeout",
    "10",
    "--max-time",
    "60",
    "--max-filesize",
    "67108864",
    "--output",
    path,
    "--",
    source,
  }, function()
    request.path = path
    prepare(request)
  end)
end

local function start(offset)
  failures = 0
  advance(offset)
end

function M.play(playlist)
  if playlist then
    tracks, index = playlist, 1
    start(0)
  elseif current then
    if current.paused then
      local playback = current.playback
      if playback then
        if not playback:is_closing() and uv.kill(playback.pid, "sigcont") then
          current.paused = false
        end
      else
        current.paused = false
        if not job then
          prepare(current)
        end
      end
    end
  elseif tracks then
    index = 1
    start(0)
  else
    return false
  end
  return true
end

function M.pause()
  if not current or current.paused then
    return
  end
  local playback = current.playback
  if not playback or (not playback:is_closing() and uv.kill(playback.pid, "sigstop")) then
    current.paused = true
    stop_notice(current)
  end
end

function M.stop()
  activate(nil)
end

function M.skip(offset)
  if tracks then
    start(offset)
  end
end

vim.api.nvim_create_autocmd("VimLeavePre", { callback = M.stop })

return M
