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

vim.cmd.runtime("plugin/lofi.lua")

describe("lofi.nvim", function()
  local lofi, dir, first, second, jobs, messages

  local function wait_for_jobs(count)
    assert(vim.wait(1000, function()
      return #jobs == count
    end, 5))
  end

  local function select_playlist(name)
    vim.ui.select = function(items, _, confirm)
      assert(vim.tbl_contains(items, name))
      confirm(name)
    end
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
    vim.system = function(args, _, callback)
      local job = { args = args, pid = #jobs + 1, signals = {} }
      function job:is_closing()
        return self.exited
      end
      function job:kill(signal)
        self.signals[#self.signals + 1] = signal
      end
      function job:finish(code, signal)
        self.exited = true
        callback({ code = code or 0, signal = signal or 0 })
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
    vim.fn.delete(dir, "rf")
  end)

  it("provides built-in playlists and stays idle with default setup", function()
    lofi.setup()
    enter()
    assert.same({}, jobs)
    vim.ui.select = function(names, _, confirm)
      assert.same({ "City Nights", "Sleep Tight", "Tranquil Trails" }, names)
      confirm(nil)
    end
    vim.cmd("Lofi play")
    assert.same({}, jobs)
    assert.same({ "pause", "play", "prev" }, vim.fn.getcompletion("Lofi p", "cmdline"))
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
