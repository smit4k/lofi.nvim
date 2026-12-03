local uv = vim.uv
local M = {}

local function album(slug, titles, files)
  local tracks = {}
  for i, title in ipairs(titles) do
    tracks[i] = {
      title = title,
      artist = "Purrple Cat",
      source = ("https://purrplecat-audio.pages.dev/audio/%s/%02d-%s.mp3"):format(slug, i, files[i]),
    }
  end
  return tracks
end

local bundled = {
  ["City Nights"] = album(
    "city-nights",
    { "Crescent Moon", "Star Bright", "Solitude" },
    { "crescent-moon", "star-bright", "solitude" }
  ),
  ["Tranquil Trails"] = album(
    "tranquil-trails",
    { "Serenity Now", "Under the Canopy", "Birdhouse" },
    { "serenity-now", "under-the-canopy", "birdhouse" }
  ),
  ["Sleep Tight"] = album(
    "sleep-tight",
    { "Comfy", "Everchanging", "Still of the Night" },
    { "comfy", "everchanging", "still-of-the-night" }
  ),
}

local function directory()
  return vim.fn.stdpath("data") .. "/lofi/playlists"
end

local function disabled_bundled_path(name)
  return directory() .. "/" .. vim.fn.sha256(name) .. ".disabled"
end

function M.valid_name(name)
  return type(name) == "string" and name ~= "" and vim.trim(name) == name and not name:find("%c")
end

function M.is_youtube(source)
  local authority = source:match("^https?://([^/%s?#]+)") or ""
  local host = authority:gsub("^.*@", ""):gsub(":%d+$", ""):gsub("%.$", ""):lower()
  return host == "youtube.com" or host == "youtu.be" or host:match("%.youtube%.com$") ~= nil
end

function M.track(track)
  if type(track) ~= "table" or type(track.source) ~= "string" or vim.trim(track.source) == "" then
    return nil, "Each track needs an audio URL or file path."
  end
  if track.source:find("%c") then
    return nil, "Audio URLs and paths cannot contain control characters."
  end

  local source = track.source
  local remote = source:match("^https?://[^/%s?#]+") ~= nil
  if not remote and source:match("^%a[%w+.-]*://") then
    return nil, "Use an HTTP(S) URL or a local path."
  end
  if track.live ~= nil and type(track.live) ~= "boolean" then
    return nil, "The live option must be a boolean."
  end
  local live = track.live or M.is_youtube(source)
  if live and (not remote or source:find("%s")) then
    return nil, "Livestreams need an HTTP(S) URL without spaces."
  end
  if not remote then
    source = vim.fn.fnamemodify(source, ":p")
  end

  local function label(value)
    return type(value) == "string" and vim.trim(value:gsub("%c", " ")) or ""
  end

  local title, artist = label(track.title), label(track.artist)
  if title == "" then
    local path = remote and (source:match("^https?://[^/?#]+(/[^?#]*)") or "") or source
    local filename = vim.fs.basename(path) or ""
    if remote then
      filename = filename:gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
      end)
    end
    title = label(filename)
  end
  return {
    source = source,
    title = title ~= "" and title or "Untitled track",
    artist = artist ~= "" and artist or "Unknown artist",
    live = live or nil,
  }
end

local function read_tracks(tracks)
  if type(tracks) ~= "table" or not vim.islist(tracks) or #tracks == 0 then
    return nil, "Expected a nonempty list of tracks."
  end
  local normalized = {}
  for i, track in ipairs(tracks) do
    local item, err = M.track(track)
    if not item then
      return nil, err
    end
    normalized[i] = item
  end
  return normalized
end

function M.configure(custom)
  local playlists = {}
  for name, tracks in pairs(custom) do
    assert(M.valid_name(name), "lofi.nvim: Invalid playlist name.")
    assert(
      not bundled[name] or vim.fn.isdirectory(disabled_bundled_path(name)) == 1,
      "lofi.nvim: Duplicate playlist name " .. name
    )
    local normalized, err = read_tracks(tracks)
    assert(normalized, "lofi.nvim: " .. name .. ": " .. (err or ""))
    playlists[name] = normalized
  end
  return playlists
end

function M.load(configured)
  local playlists = vim.tbl_extend("keep", configured, {})
  local removable = {}
  for name, tracks in pairs(bundled) do
    local path = disabled_bundled_path(name)
    if not playlists[name] and vim.fn.isdirectory(path) == 0 then
      playlists[name] = tracks
      removable[name] = path
    end
  end

  local dir = directory()
  local entries = uv.fs_scandir(dir)
  if not entries then
    return playlists, removable
  end
  while true do
    local filename, kind = uv.fs_scandir_next(entries)
    if not filename then
      return playlists, removable
    end
    if kind == "file" and filename:match("^%x+%.json$") then
      local path = dir .. "/" .. filename
      local ok, saved = pcall(function()
        return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
      end)
      if ok and type(saved) == "table" and M.valid_name(saved.name) and not playlists[saved.name] then
        local tracks = read_tracks(saved.tracks)
        if tracks then
          playlists[saved.name] = tracks
          removable[saved.name] = path
        end
      end
    end
  end
end

function M.save(name, tracks, configured)
  if M.load(configured)[name] then
    return nil, "A playlist named " .. name .. " already exists."
  end

  local dir = directory()
  local ok, err = pcall(vim.fn.mkdir, dir, "p", tonumber("700", 8))
  if not ok then
    return nil, err
  end
  local payload = vim.json.encode({ name = name, tracks = tracks })
  local fd, temp = uv.fs_mkstemp(dir .. "/.lofi-XXXXXX")
  if not fd then
    return nil, temp
  end
  local bytes, write_err = uv.fs_write(fd, payload, 0)
  local closed, close_err = uv.fs_close(fd)
  local saved
  if bytes == #payload and closed then
    local path = dir .. "/" .. vim.fn.sha256(name) .. ".json"
    -- Publish the complete file without overwriting a simultaneous save.
    saved, err = uv.fs_link(temp, path)
  else
    err = write_err or close_err or "Incomplete playlist write."
  end
  uv.fs_unlink(temp)
  return saved, err
end

function M.remove(name, path)
  if path == disabled_bundled_path(name) then
    local ok, result = pcall(vim.fn.mkdir, path, "p", tonumber("700", 8))
    if not ok then
      return nil, result
    end
    if result == 0 and vim.fn.isdirectory(path) == 0 then
      return nil, "Could not create " .. path .. "."
    end
    return true
  end
  return uv.fs_unlink(path)
end

return M
