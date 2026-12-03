local playlists = require("lofi.playlists")
local player = require("lofi.player")
local M = {}

local configured = playlists.configure({})
local autoplay = false
local started, manual

local function start_autoplay()
  if not autoplay or started or manual then
    return
  end
  started = true
  local name = autoplay == true and "City Nights" or autoplay
  local tracks = playlists.load(configured)[name]
  if tracks then
    player.play(tracks)
  else
    vim.notify("Unknown autoplay playlist: " .. name, vim.log.levels.WARN, { title = "Lofi" })
  end
end

function M.setup(opts)
  opts = opts or {}
  local mode = opts.autoplay
  assert(mode == nil or type(mode) == "boolean" or playlists.valid_name(mode), "lofi.nvim: Invalid autoplay option.")
  configured = playlists.configure(opts.playlists or {})
  autoplay = mode
  local group = vim.api.nvim_create_augroup("LofiAutoplay", { clear = true })
  if autoplay then
    if vim.v.vim_did_enter == 1 then
      vim.schedule(start_autoplay)
    else
      vim.api.nvim_create_autocmd("VimEnter", { group = group, once = true, callback = start_autoplay })
    end
  end
end

local function pick_playlist(title, choices, on_select)
  local ok, pickers = pcall(require, "telescope.pickers")
  if not ok then
    vim.notify("The playlist picker needs telescope.nvim and plenary.nvim.", vim.log.levels.WARN, { title = "Lofi" })
    return
  end

  local names = vim.tbl_keys(choices)
  table.sort(names)

  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local opts = { previewer = false }
  pickers
    .new(opts, {
      prompt_title = title,
      finder = require("telescope.finders").new_table({ results = names }),
      sorter = require("telescope.config").values.generic_sorter(opts),
      attach_mappings = function(prompt_bufnr)
        require("telescope.actions.set").select:replace(function()
          local entry = action_state.get_selected_entry()
          if entry then
            actions.close(prompt_bufnr)
            on_select(entry.value)
          end
        end)
        return true
      end,
    })
    :find()
  return true
end

function M.pick()
  local choices = playlists.load(configured)
  if pick_playlist("Lofi playlists", choices, function(name)
    player.play(choices[name])
  end) then
    manual = true
  end
end

function M.remove()
  local _, saved_paths = playlists.load(configured)
  if not next(saved_paths) then
    vim.notify("No saved playlists to remove.", vim.log.levels.INFO, { title = "Lofi" })
    return
  end

  pick_playlist("Remove Lofi playlist", saved_paths, function(name)
    local removed, err = playlists.remove(name, configured)
    if removed then
      vim.notify("Removed playlist " .. name, vim.log.levels.INFO, { title = "Lofi" })
    else
      vim.notify("Could not remove playlist: " .. tostring(err), vim.log.levels.ERROR, { title = "Lofi" })
    end
  end)
end

function M.play()
  manual = true
  if not player.play() then
    M.pick()
  end
end

function M.stop()
  manual = true
  player.stop()
end

M.pause = player.pause

function M.next()
  player.skip(1)
end

function M.prev()
  player.skip(-1)
end

function M.add()
  local function warn(message)
    vim.notify(message, vim.log.levels.WARN, { title = "Lofi" })
  end

  vim.ui.input({ prompt = "Playlist name: " }, function(name)
    if not name then
      return
    end
    name = vim.trim(name)
    if not playlists.valid_name(name) then
      warn("Enter a valid playlist name.")
      return
    end
    if playlists.load(configured)[name] then
      warn("A playlist named " .. name .. " already exists.")
      return
    end

    local tracks = {}
    local function prompt_track()
      local prompt = #tracks == 0 and "Audio path or URL: " or "Audio path or URL (blank to save): "
      vim.ui.input({ prompt = prompt }, function(source)
        if source == nil then
          return
        end
        if vim.trim(source) == "" then
          if #tracks == 0 then
            warn("Add at least one track.")
            vim.schedule(prompt_track)
            return
          end
          local saved, err = playlists.save(name, tracks, configured)
          if saved then
            vim.notify("Saved playlist " .. name, vim.log.levels.INFO, { title = "Lofi" })
          else
            warn("Could not save playlist: " .. tostring(err))
          end
          return
        end

        local track, err = playlists.track({ source = source })
        if not track then
          warn(err)
          vim.schedule(prompt_track)
          return
        end
        local function add_track(entry)
          local item, track_err = playlists.track(entry)
          if item then
            tracks[#tracks + 1] = item
          else
            warn(track_err)
          end
          vim.schedule(prompt_track)
        end
        local function add_source(kind)
          if kind == "Livestream" then
            add_track({ source = track.source, title = name, live = true })
            return
          end
          if kind ~= "Audio file" then
            return
          end
          vim.ui.input({ prompt = "Song title (optional): " }, function(title)
            if title == nil then
              return
            end
            vim.ui.input({ prompt = "Artist (optional): " }, function(artist)
              if artist == nil then
                return
              end
              add_track({ source = track.source, title = title, artist = artist })
            end)
          end)
        end

        if track.live then
          add_source("Livestream")
        elseif track.source:match("^https?://") then
          vim.ui.select({ "Audio file", "Livestream" }, { prompt = "URL type" }, add_source)
        else
          add_source("Audio file")
        end
      end)
    end
    prompt_track()
  end)
end

return M
