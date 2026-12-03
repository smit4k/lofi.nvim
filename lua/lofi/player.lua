local uv = vim.uv
local notice = require("lofi.notify")
local playlists = require("lofi.playlists")
local M = {}

local stream_timeout = 20000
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

local function show_notice(request)
  stop_notice(request)
  request.notified = true
  request.stop_notice = notice.now_playing(request.stream_info or request.track)
end

local function uses_mpv(track)
  return track.live or playlists.is_youtube(track.source)
end

local function activate(request)
  if current then
    stop_notice(current)
  end
  if job and current and current.process == job and not job:is_closing() then
    if uses_mpv(current.track) then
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

local function run(request, args, done, timeout, on_stdout)
  local ok, process = pcall(
    vim.system,
    args,
    { text = true, stdout = on_stdout or uses_mpv(request.track), timeout = timeout },
    vim.schedule_wrap(function(result)
      job = nil
      if current ~= request then
        if current then
          prepare(current)
        end
      elseif result.code == 0 and result.signal == 0 then
        done(result.stdout)
      else
        local stdout = vim.trim(result.stdout or request.mpv_error or ""):match("^[^\r\n]+")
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

local function stream_output(request)
  local pending = ""
  return vim.schedule_wrap(function(_, chunk)
    if current ~= request then
      return
    end
    local lines = vim.split(pending .. (chunk or "\n"), "\n", { plain = true })
    pending = table.remove(lines)
    for _, line in ipairs(lines) do
      local json = line:match("^LOFI_METADATA (.+)$")
      if json then
        local ok, info = pcall(vim.json.decode, json)
        if ok and type(info) == "table" and type(info.title) == "string" and type(info.artist) == "string" then
          local track = request.track
          request.stream_info = playlists.track({
            source = track.source,
            title = vim.trim(info.title) ~= "" and info.title or track.title,
            artist = vim.trim(info.artist) ~= "" and info.artist or track.artist,
          })
          if not request.paused and not request.notified and not request.playback:is_closing() then
            show_notice(request)
          end
        end
      elseif not request.mpv_error and vim.trim(line) ~= "" then
        request.mpv_error = line
      end
    end
  end)
end

local function play_audio(request, args, on_stdout)
  local playback = run(request, args, function()
    failures = 0
    advance(1)
  end, nil, on_stdout)
  request.playback = playback
  if not playback or request.track.live then
    return
  end
  vim.defer_fn(function()
    if current == request and not request.paused and not request.notified and not playback:is_closing() then
      show_notice(request)
    end
  end, 120)
end

local function stream_args(source)
  if vim.fn.executable("mpv") == 0 then
    return nil, "Install mpv to play YouTube links and livestreams."
  end

  local args = { "mpv", "--no-config", "--no-video", "--no-input-terminal", "--msg-level=all=error" }
  if playlists.is_youtube(source) then
    if vim.fn.executable("yt-dlp") == 0 then
      return nil, "Install yt-dlp to play YouTube links."
    end
    args[#args + 1] = "--script-opts=ytdl_hook-try_ytdl_first=yes,ytdl_hook-ytdl_path=yt-dlp"
  end
  return args
end

local function youtube_playlist_args(source)
  local query = source:match("^[^?#]*%?([^#]*)")
  if query and ("&" .. query):find("&list=[^&]+") and playlists.is_youtube(source) then
    return { "yt-dlp", "--ignore-config", "--yes-playlist", "--flat-playlist", "--dump-single-json", "--", source }
  end
end

local function youtube_playlist_tracks(output)
  local ok, data = pcall(vim.json.decode, output or "")
  if not ok or type(data) ~= "table" or type(data.entries) ~= "table" then
    return
  end
  local items = {}
  for _, entry in ipairs(data.entries) do
    local id = type(entry) == "table" and entry.id
    if type(id) == "string" and #id == 11 and id:match("^[%w_-]+$") then
      local track = playlists.track({
        source = "https://www.youtube.com/watch?v=" .. id,
        title = entry.title,
        artist = type(entry.artist) == "string" and entry.artist or entry.channel,
      })
      track.live = entry.live_status == "is_live" or entry.live_status == "is_upcoming" or nil
      items[#items + 1] = track
    end
  end
  return #items > 0 and items or nil
end

function M.check_stream(source, callback)
  local args, err = stream_args(source)
  if not args then
    callback(err)
    return
  end
  local playlist_args = youtube_playlist_args(source)
  args = playlist_args or vim.list_extend(args, { "--ao=null", "--length=1", "--", source })
  local ok = pcall(
    vim.system,
    args,
    { timeout = stream_timeout, stdout = playlist_args ~= nil, stderr = false },
    vim.schedule_wrap(function(result)
      if result.code == 0 and result.signal == 0 and (not playlist_args or youtube_playlist_tracks(result.stdout)) then
        callback()
      elseif playlist_args then
        callback("Could not load tracks from that YouTube playlist.")
      else
        callback("Could not play audio from that livestream.")
      end
    end)
  )
  if not ok then
    callback(
      playlist_args and "Could not start yt-dlp to check the playlist."
        or "Could not start mpv to check the livestream."
    )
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
  local source = request.track.source
  if uses_mpv(request.track) then
    local args, err = stream_args(source)
    if not args then
      failed(request, err)
      return
    end
    local playlist_args = youtube_playlist_args(source)
    if playlist_args then
      run(request, playlist_args, function(output)
        local items = youtube_playlist_tracks(output)
        if not items then
          failed(request, "Could not load tracks from that YouTube playlist.")
          return
        end
        local expanded = vim.list_extend(vim.list_slice(tracks, 1, index - 1), items)
        tracks = vim.list_extend(expanded, tracks, index + 1)
        request.track = items[1]
        prepare(request)
      end, stream_timeout)
    else
      local on_stdout
      if request.track.live and playlists.is_youtube(source) then
        local script = vim.api.nvim_get_runtime_file("lua/lofi/mpv_metadata.lua", false)[1]
        if script then
          args[#args + 1] = "--script=" .. script
          on_stdout = stream_output(request)
        end
      end
      play_audio(request, vim.list_extend(args, { "--", source }), on_stdout)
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

function M.now()
  local playback = current and current.playback
  if not playback or playback:is_closing() then
    vim.notify("No song is playing.", vim.log.levels.INFO, { title = "Lofi" })
  elseif current.track.live and not current.stream_info then
    vim.notify("Livestream details are unavailable.", vim.log.levels.INFO, { title = "Lofi" })
  else
    show_notice(current)
  end
end

function M.skip(offset)
  if tracks then
    start(offset)
  end
end

vim.api.nvim_create_autocmd("VimLeavePre", { callback = M.stop })

return M
