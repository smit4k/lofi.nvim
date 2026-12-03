local uv = vim.uv
local original = {
  executable = vim.fn.executable,
  stdpath = vim.fn.stdpath,
  input = vim.ui.input,
  select = vim.ui.select,
  system = vim.system,
  notify = vim.notify,
  kill = uv.kill,
  uname = uv.os_uname,
}
local telescope_modules = {
  "telescope.pickers",
  "telescope.finders",
  "telescope.config",
  "telescope.actions",
  "telescope.actions.set",
  "telescope.actions.state",
}
local original_telescope = {}
for _, module in ipairs(telescope_modules) do
  original_telescope[module] = package.loaded[module]
end

vim.cmd.runtime("plugin/lofi.lua")

describe("lofi.nvim", function()
  local lofi, dir, first, second, jobs, messages
  local picker_title, picker_results, playlist_to_select

  local function wait_for_jobs(count)
    assert(vim.wait(1000, function()
      return #jobs == count
    end, 5))
  end

  local function select_playlist(name)
    playlist_to_select = name
    vim.cmd.Lofi()
  end

  local function enter()
    vim.api.nvim_exec_autocmds("VimEnter", { group = "LofiAutoplay" })
  end

  before_each(function()
    dir = assert(uv.fs_mkdtemp(vim.fn.tempname() .. "-lofi-test-XXXXXX"))
    first, second = dir .. "/first track.wav", dir .. "/second.wav"
    vim.fn.writefile({ "audio fixture" }, first)
    vim.fn.writefile({ "audio fixture" }, second)
    jobs, messages = {}, {}
    picker_title, picker_results, playlist_to_select = nil, nil, nil

    local select_entry, closed
    package.loaded["telescope.pickers"] = {
      new = function(opts, picker)
        return {
          find = function()
            assert.is_false(opts.previewer)
            closed = false
            picker_title = picker.prompt_title
            picker_results = picker.finder
            assert(picker.attach_mappings(7))
            if playlist_to_select then
              assert(vim.tbl_contains(picker_results, playlist_to_select))
              select_entry()
              assert.is_true(closed)
            end
          end,
        }
      end,
    }
    package.loaded["telescope.finders"] = {
      new_table = function(opts)
        return opts.results
      end,
    }
    package.loaded["telescope.config"] = { values = { generic_sorter = vim.deepcopy } }
    package.loaded["telescope.actions"] = {
      close = function(bufnr)
        assert.equals(7, bufnr)
        closed = true
      end,
    }
    package.loaded["telescope.actions.set"] =
      { select = {
        replace = function(_, callback)
          select_entry = callback
        end,
      } }
    package.loaded["telescope.actions.state"] = {
      get_selected_entry = function()
        return playlist_to_select and { value = playlist_to_select }
      end,
    }

    vim.fn.executable = function()
      return 1
    end
    vim.fn.stdpath = function(kind)
      return kind == "data" and dir or original.stdpath(kind)
    end
    vim.notify = function(message)
      messages[#messages + 1] = message
    end
    uv.os_uname = function()
      return { sysname = "Darwin" }
    end
    uv.kill = function(pid, signal)
      jobs[pid]:kill(signal)
      return true
    end
    vim.system = function(args, opts, callback)
      local job = { args = args, pid = #jobs + 1, signals = {}, stdout = opts.stdout }
      function job:is_closing()
        return self.exited
      end
      function job:kill(signal)
        self.signals[#self.signals + 1] = signal
      end
      function job:finish(code, signal, stdout)
        self.exited = true
        callback({ code = code or 0, signal = signal or 0, stdout = stdout })
      end
      jobs[#jobs + 1] = job
      return job
    end

    package.loaded.lofi = nil
    package.loaded["lofi.player"] = nil
    lofi = require("lofi")
  end)

  after_each(function()
    lofi.stop()
    vim.fn.executable, vim.fn.stdpath = original.executable, original.stdpath
    vim.ui.input, vim.ui.select = original.input, original.select
    vim.system, vim.notify = original.system, original.notify
    uv.kill, uv.os_uname = original.kill, original.uname
    for _, module in ipairs(telescope_modules) do
      package.loaded[module] = original_telescope[module]
    end
    vim.fn.delete(dir, "rf")
  end)

  it("provides built-in playlists and stays idle with default setup", function()
    lofi.setup()
    enter()
    assert.same({}, jobs)
    vim.cmd("Lofi play")
    assert.equals("Lofi playlists", picker_title)
    assert.same({ "City Nights", "Sleep Tight", "Tranquil Trails" }, picker_results)
    assert.same({}, jobs)
    assert.same({ "now" }, vim.fn.getcompletion("Lofi no", "cmdline"))
    assert.same({ "pause", "play", "prev" }, vim.fn.getcompletion("Lofi p", "cmdline"))
    assert.same({ "remove" }, vim.fn.getcompletion("Lofi r", "cmdline"))
  end)

  it("shows the current song on demand without changing playback", function()
    lofi.setup({ playlists = { Mix = { { source = first, title = "First", artist = "Artist" } } } })
    vim.cmd("Lofi now")
    assert.equals("No song is playing.", messages[1])

    select_playlist("Mix")
    vim.cmd("Lofi now")
    vim.wait(150)
    assert.same({ "No song is playing.", "First - Artist" }, messages)
    assert.same({}, jobs[1].signals)

    vim.cmd("Lofi pause")
    vim.cmd("Lofi now")
    assert.equals("First - Artist", messages[3])
    assert.same({ "sigstop" }, jobs[1].signals)

    vim.cmd("Lofi stop")
    vim.cmd("Lofi now")
    assert.equals("No song is playing.", messages[4])
  end)

  it("explains how to enable the picker when Telescope is unavailable", function()
    local module = "telescope.pickers"
    local preload = package.preload[module]
    package.loaded[module] = nil
    package.preload[module] = function()
      error("missing dependency")
    end
    local ok = pcall(vim.cmd.Lofi)
    package.preload[module] = preload
    assert.is_true(ok)
    assert.matches("needs telescope.nvim and plenary.nvim", messages[1], 1, true)
    assert.same({}, jobs)
  end)

  it("autoplays a named playlist once through the Linux backend", function()
    uv.os_uname = function()
      return { sysname = "Linux" }
    end
    local options = { autoplay = "Mix", playlists = { Mix = { { source = first } } } }
    lofi.setup(options)
    enter()
    wait_for_jobs(1)
    assert.same({ "pw-play", first }, jobs[1].args)
    lofi.setup(options)
    enter()
    assert.same({}, jobs[1].signals)
    assert.equals(1, #jobs)
  end)

  it("autoplays the first City Nights track for autoplay = true", function()
    lofi.setup({ autoplay = true })
    enter()
    wait_for_jobs(1)
    assert.equals("curl", jobs[1].args[1])
    assert.matches("/city%-nights/01%-crescent%-moon%.mp3$", jobs[1].args[#jobs[1].args])
  end)

  it("saves playlists across setup calls and refuses to replace a saved name", function()
    local answers = { "Mix", first, "The first track", "Artist", second, "", "", "" }
    vim.ui.input = function(_, confirm)
      confirm(table.remove(answers, 1))
    end
    vim.cmd("Lofi add")
    assert(vim.wait(1000, function()
      return messages[1] == "Saved playlist Mix"
    end))
    lofi.setup()
    select_playlist("Mix")
    assert.same({ "/usr/bin/afplay", first }, jobs[1].args)
    local files = vim.fn.glob(dir .. "/lofi/playlists/*.json", false, true)
    assert.equals(1, #files)
    local saved = vim.json.decode(vim.fn.readfile(files[1])[1])
    assert.same({
      { source = first, title = "The first track", artist = "Artist" },
      { source = second, title = "second.wav", artist = "Unknown artist" },
    }, saved.tracks)
    answers = { "Mix" }
    vim.cmd("Lofi add")
    assert.equals("A playlist named Mix already exists.", messages[2])
    assert.same(saved, vim.json.decode(vim.fn.readfile(files[1])[1]))
  end)

  it("discards canceled playlist drafts", function()
    local answers = { "Discard", first, "First", "Artist" }
    vim.ui.input = function(_, confirm)
      confirm(table.remove(answers, 1))
    end
    vim.cmd("Lofi add")
    assert(vim.wait(1000, function()
      return #answers == 0
    end))
    vim.wait(10)
    assert.equals(0, vim.fn.isdirectory(dir .. "/lofi"))
  end)

  it("removes a saved playlist when selected in the picker", function()
    local storage = require("lofi.playlists")
    local local_tracks = { { source = first } }
    local custom = { Configured = local_tracks }
    local configured = storage.configure(custom)
    local name = "Evening / jazz"
    assert(storage.save(name, local_tracks, configured))
    assert(storage.save("Morning", local_tracks, configured))
    lofi.setup({ playlists = custom })

    vim.ui.select = function()
      error("Unexpected confirmation prompt")
    end
    vim.cmd("Lofi remove")
    assert.equals("Remove Lofi playlist", picker_title)
    assert.same({ "City Nights", name, "Morning", "Sleep Tight", "Tranquil Trails" }, picker_results)
    assert(storage.load(configured)[name])
    assert.same({}, messages)

    playlist_to_select = name
    vim.cmd("Lofi remove")
    assert.same({ "Removed playlist " .. name }, messages)
    assert.is_nil(storage.load(configured)[name])
    assert.same({}, jobs)

    playlist_to_select = nil
    vim.cmd.Lofi()
    assert.same({ "City Nights", "Configured", "Morning", "Sleep Tight", "Tranquil Trails" }, picker_results)
  end)

  it("keeps a removed bundled playlist hidden across reloads", function()
    playlist_to_select = "City Nights"
    vim.cmd("Lofi remove")
    assert.same({ "Removed playlist City Nights" }, messages)

    package.loaded.lofi = nil
    package.loaded["lofi.playlists"] = nil
    lofi = require("lofi")
    lofi.setup({ autoplay = true })
    enter()
    assert.same({}, jobs)
    assert.same({ "Removed playlist City Nights" }, messages)

    playlist_to_select = nil
    vim.cmd.Lofi()
    assert.same({ "Sleep Tight", "Tranquil Trails" }, picker_results)

    local storage = require("lofi.playlists")
    assert(storage.save("City Nights", { { source = first } }, {}))
    select_playlist("City Nights")
    assert.same({ "/usr/bin/afplay", first }, jobs[1].args)
    vim.cmd("Lofi remove")
    assert.is_nil(storage.load({})["City Nights"])
  end)

  it("reports when all playlists have been removed", function()
    for _, name in ipairs({ "City Nights", "Sleep Tight", "Tranquil Trails" }) do
      playlist_to_select = name
      vim.cmd("Lofi remove")
    end
    messages, picker_results, playlist_to_select = {}, nil, nil
    vim.cmd("Lofi remove")
    vim.cmd("Lofi play")
    assert.same({ "No playlists to remove.", "No playlists to play." }, messages)
    assert.is_nil(picker_results)
  end)

  it("checks a livestream, retries invalid sources, and saves without a blank prompt", function()
    local invalid = "https://www.youtube.com/watch?v=unavailable"
    local youtube = "https://www.youtube.com/@claude/live"
    local answers = { "Claude FM", "not a link", invalid, youtube }
    vim.ui.input = function(_, confirm)
      assert(#answers > 0, "Unexpected extra input prompt")
      confirm(table.remove(answers, 1))
    end
    local notices = {}
    local original_notify = package.loaded.notify
    package.loaded.notify = function(message, level)
      notices[#notices + 1] = { message, level }
    end
    local ok, err = pcall(vim.cmd, "Lofi add")
    package.loaded.notify = original_notify
    assert(ok, err)

    wait_for_jobs(1)
    assert.same(
      { "The source must be an HTTP(S) URL or a readable audio file. Enter the source again.", vim.log.levels.ERROR },
      notices[1]
    )
    assert.equals(invalid, jobs[1].args[#jobs[1].args])
    assert(vim.tbl_contains(jobs[1].args, "--ao=null"))
    jobs[1]:finish(2)

    wait_for_jobs(2)
    assert.same(
      { "Could not play audio from that livestream. Enter the source again.", vim.log.levels.ERROR },
      notices[2]
    )
    assert.equals(0, vim.fn.isdirectory(dir .. "/lofi"))
    assert.equals(youtube, jobs[2].args[#jobs[2].args])
    jobs[2]:finish()
    assert(vim.wait(1000, function()
      return #notices == 3
    end))
    assert.same({ "Saved playlist Claude FM", vim.log.levels.INFO }, notices[3])
    select_playlist("Claude FM")
    assert.equals(youtube, jobs[3].args[#jobs[3].args])
    assert.is_false(vim.tbl_contains(jobs[3].args, "--ao=null"))
  end)

  it("saves direct livestreams after choosing Livestream", function()
    local radio = "https://radio.example.test/live.m3u8?station=lofi"
    local answers = { "Radio", radio }
    vim.ui.input = function(_, confirm)
      assert(#answers > 0, "Unexpected extra input prompt")
      confirm(table.remove(answers, 1))
    end
    vim.ui.select = function(choices, _, confirm)
      assert.same({ "Audio file", "Livestream" }, choices)
      confirm("Livestream")
    end
    vim.cmd("Lofi add")
    wait_for_jobs(1)
    assert.equals(radio, jobs[1].args[#jobs[1].args])
    jobs[1]:finish()
    assert(vim.wait(1000, function()
      return messages[1] == "Saved playlist Radio"
    end))
    select_playlist("Radio")
    assert.equals(radio, jobs[2].args[#jobs[2].args])
  end)

  it("advances through a saved YouTube playlist and shows the current song", function()
    local source = "https://www.youtube.com/watch?v=bri4Tb5p9Ts&list=OLAK5uy_keNHrF9W6XPVXu1vC77IbhEqFpogBR46g"
    local storage = require("lofi.playlists")
    assert(storage.save("Album", { { source = source, live = true } }, {}))
    select_playlist("Album")

    assert.equals("yt-dlp", jobs[1].args[1])
    assert(vim.tbl_contains(jobs[1].args, "--yes-playlist"))
    local entries = {
      { id = "bri4Tb5p9Ts", title = "Heaven.exe", channel = "Dusqk" },
      { id = "fjU7xOMCu7s", title = "Gods Garden", artist = "Dusqk" },
      { id = "fFq6ZQ088PY", title = "2 AM Lucid", artist = vim.NIL, channel = "Dusqk" },
    }
    jobs[1]:finish(0, 0, vim.json.encode({ entries = entries }))
    wait_for_jobs(2)
    assert.equals("https://www.youtube.com/watch?v=bri4Tb5p9Ts", jobs[2].args[#jobs[2].args])

    jobs[2]:finish()
    wait_for_jobs(3)
    assert.equals("https://www.youtube.com/watch?v=fjU7xOMCu7s", jobs[3].args[#jobs[3].args])

    vim.cmd("Lofi next")
    assert.same({ "sigterm" }, jobs[3].signals)
    jobs[3]:finish(0, 15)
    wait_for_jobs(4)
    assert.equals("https://www.youtube.com/watch?v=fFq6ZQ088PY", jobs[4].args[#jobs[4].args])
    assert(
      vim.wait(1000, function()
        return messages[#messages] == "2 AM Lucid - Dusqk"
      end, 5),
      vim.inspect(messages)
    )
    local count = #messages
    vim.cmd("Lofi now")
    assert.equals("2 AM Lucid - Dusqk", messages[count + 1])
  end)

  it("checks a YouTube playlist's tracks before saving its URL", function()
    local source = "https://www.youtube.com/playlist?list=PL123"
    local answers = { "Album", source, source }
    vim.ui.input = function(_, confirm)
      assert(#answers > 0, "Unexpected extra input prompt")
      confirm(table.remove(answers, 1))
    end
    vim.cmd("Lofi add")

    assert.equals("yt-dlp", jobs[1].args[1])
    jobs[1]:finish(0, 0, '{"entries":[]}')
    wait_for_jobs(2)
    assert.matches("Enter the source again", messages[1], 1, true)
    assert.equals(0, vim.fn.isdirectory(dir .. "/lofi"))

    jobs[2]:finish(0, 0, '{"entries":[{"id":"bri4Tb5p9Ts"}]}')
    assert(vim.wait(1000, function()
      return messages[2] == "Saved playlist Album"
    end))
    assert.equals(source, require("lofi.playlists").load({}).Album[1].source)
  end)

  it("controls audio-only livestreams and shows the YouTube title and channel", function()
    local youtube = "https://www.youtube.com/@claude/live"
    local radio = "https://radio.example.test/live.m3u8?station=lofi"
    vim.fn.executable = function(name)
      return (name == "mpv" or name == "yt-dlp") and 1 or 0
    end
    lofi.setup({ playlists = { Radio = { { source = youtube }, { source = radio, live = true } } } })
    select_playlist("Radio")
    local stream = jobs[1]
    assert.equals("mpv", stream.args[1])
    assert(vim.tbl_contains(stream.args, "--no-video"))
    assert.equals(youtube, stream.args[#stream.args])
    assert.same({}, messages)
    stream.stdout(nil, 'LOFI_METADATA {"title":"Music to Study To",')
    stream.stdout(nil, '"artist":"Claude FM"}\n')
    assert(vim.wait(1000, function()
      return messages[1] == "Music to Study To - Claude FM"
    end))
    vim.cmd("Lofi now")
    assert.equals("Music to Study To - Claude FM", messages[2])

    vim.cmd("Lofi pause")
    vim.cmd("Lofi play")
    vim.cmd("Lofi next")
    assert.same({ "sigstop", "sigcont", "sigterm" }, stream.signals)
    stream.stdout(nil, 'LOFI_METADATA {"title":"Stale stream","artist":"Claude FM"}\n')
    stream:finish(4)
    wait_for_jobs(2)
    assert.equals("mpv", jobs[2].args[1])
    assert.equals(radio, jobs[2].args[#jobs[2].args])
    vim.cmd("Lofi now")
    assert.equals("Livestream details are unavailable.", messages[3])
    vim.cmd("Lofi pause")
    vim.cmd("Lofi stop")
    assert.same({ "sigstop", "sigterm", "sigcont" }, jobs[2].signals)
  end)

  it("skips a YouTube livestream when yt-dlp is missing", function()
    local source = "https://youtu.be/tRsQsTMvPNg"
    vim.fn.executable = function(name)
      return name == "yt-dlp" and 0 or 1
    end
    lofi.setup({ playlists = { Mix = { { source = source }, { source = first } } } })
    select_playlist("Mix")
    wait_for_jobs(1)
    assert.matches("Install yt-dlp", messages[1], 1, true)
    assert.same({ "/usr/bin/afplay", first }, jobs[1].args)
  end)

  it("validates live sources and recognizes YouTube hosts", function()
    local track = require("lofi.playlists").track
    assert.is_nil(track({ source = first, live = true }))
    assert.is_nil(track({ source = "https://example.test/stream", live = "true" }))
    assert.is_true(track({ source = "https://www.YouTube.com/live/example" }).live)
    assert.is_nil(track({ source = "https://youtube.com.example.test/song.mp3" }).live)
  end)

  it("pauses, resumes, wraps in order, and restarts after stop", function()
    lofi.setup({ playlists = { Mix = { { source = first }, { source = second } } } })
    select_playlist("Mix")
    vim.cmd("Lofi pause")
    vim.cmd("Lofi play")
    assert.same({ "sigstop", "sigcont" }, jobs[1].signals)
    jobs[1]:finish()
    wait_for_jobs(2)
    assert.equals(second, jobs[2].args[2])
    jobs[2]:finish()
    wait_for_jobs(3)
    assert.equals(first, jobs[3].args[2])
    vim.cmd("Lofi stop")
    vim.cmd("Lofi play")
    assert.same({ "sigkill" }, jobs[3].signals)
    jobs[3]:finish(0, 9)
    wait_for_jobs(4)
    assert.equals(first, jobs[4].args[2])
  end)

  it("ignores stale downloads and playback exits after rapid skips", function()
    lofi.setup({
      playlists = { Mix = { { source = "https://example.test/song.mp3" }, { source = first }, { source = second } } },
    })
    select_playlist("Mix")
    local download = jobs[1]
    local file = download.args[#download.args - 2]
    vim.fn.writefile({ "partial audio" }, file)
    vim.cmd("Lofi next")
    vim.cmd("Lofi next")
    assert.equals(1, #jobs)
    assert.equals(0, vim.fn.isdirectory(vim.fs.dirname(file)))
    download:finish()
    wait_for_jobs(2)
    assert.equals(second, jobs[2].args[2])
    vim.cmd("Lofi prev")
    vim.cmd("Lofi stop")
    jobs[2]:finish()
    vim.wait(15)
    assert.equals(2, #jobs)
  end)

  it("holds a downloaded track when paused and removes it when stopped", function()
    select_playlist("City Nights")
    vim.cmd("Lofi now")
    assert.equals("No song is playing.", messages[1])
    local file = jobs[1].args[#jobs[1].args - 2]
    vim.fn.writefile({ "downloaded audio" }, file)
    vim.cmd("Lofi pause")
    jobs[1]:finish()
    vim.wait(15)
    assert.equals(1, #jobs)
    vim.cmd("Lofi play")
    wait_for_jobs(2)
    assert.same({ "/usr/bin/afplay", file }, jobs[2].args)
    vim.cmd("Lofi stop")
    assert.equals(0, vim.fn.filereadable(file))
  end)

  it("stops after a full pass of missing files", function()
    lofi.setup({ playlists = { Mix = { { source = first .. ".bad" }, { source = second .. ".bad" } } } })
    select_playlist("Mix")
    assert(vim.wait(1000, function()
      return #messages == 3
    end))
    assert.matches("Stopped after a full pass", messages[3])
    assert.same({}, jobs)
  end)
end)
