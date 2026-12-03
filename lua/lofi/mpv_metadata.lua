local mp = require("mp")
local utils = require("mp.utils")

local function report_metadata()
  mp.unregister_event(report_metadata)
  -- Some stream formats do not copy YouTube's metadata into mpv tags.
  local result = mp.get_property_native("user-data/mpv/ytdl/json-subprocess-result")
  local info = result and result.stdout and utils.parse_json(result.stdout)
  info = type(info) == "table" and info or {}
  if type(info.entries) == "table" and #info.entries == 1 and type(info.entries[1]) == "table" then
    info = info.entries[1]
  end
  local title = info.title or mp.get_property("metadata/by-key/title") or mp.get_property("force-media-title", "")
  local artist = info.channel or info.uploader or mp.get_property("metadata/by-key/uploader", "")
  if title == "" and artist == "" then
    return
  end
  local json = utils.format_json({
    title = title,
    artist = artist,
  })
  if json then
    io.stdout:write("LOFI_METADATA " .. json .. "\n")
    io.stdout:flush()
  end
end

mp.register_event("playback-restart", report_metadata)
