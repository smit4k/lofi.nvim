# lofi.nvim

Play lofi music in the background while you edit in Neovim. Pick a playlist, control playback with `:Lofi`, and see the artist, song, and animated bars when a new track starts.

## Installation

Use Neovim 0.10 or later. For local and downloaded tracks, macOS uses the included `afplay`, and Linux uses `pw-play` with MP3 support and a running PipeWire session. Direct audio URLs, including the bundled tracks, need `curl`. Install [nvim-notify](https://github.com/rcarriga/nvim-notify) for the animated popup. With Neovim's notifier, you still get the song and artist.

Add the repository with your plugin manager. The playlist picker uses [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim) and its dependency [plenary.nvim](https://github.com/nvim-lua/plenary.nvim). On Neovim 0.10, use [Telescope 0.1.8](https://github.com/nvim-telescope/telescope.nvim/tree/0.1.8).

In a lazy.nvim spec, add Telescope to your `dependencies` list alongside nvim-notify.

```lua
dependencies = {
  { "nvim-telescope/telescope.nvim", dependencies = { "nvim-lua/plenary.nvim" } },
  "rcarriga/nvim-notify",
},
```

Open `:Lofi`, type to filter the playlists, and press Enter to play one. Call `setup()` if you want autoplay or playlists in your Lua configuration.

## Commands

| Command | Action |
| --- | --- |
| `:Lofi` | Pick a playlist in Telescope and play it from the start. |
| `:Lofi play` | Resume, restart the selected playlist after stopping, or open the picker. |
| `:Lofi pause` | Pause playback. A pending download can finish while playback waits. |
| `:Lofi stop` | Stop playback or cancel the pending download. |
| `:Lofi next` or `:Lofi skip` | Play the next track. |
| `:Lofi prev` | Play the previous track. |
| `:Lofi now` | Show the current song or YouTube stream details again, even while paused. |
| `:Lofi add` | Create and save a playlist. |
| `:Lofi remove` | Select a saved or bundled playlist in Telescope and press Enter to remove it. |

Playlists play in order and wrap at the end. The now-playing bars are a short decorative animation. Direct audio files are downloaded one track at a time, with a 60-second timeout and a 64 MiB limit. Local formats depend on your system player.

Removing a bundled playlist hides it across Neovim sessions.

## Custom playlists and autoplay

Run `:Lofi add`, enter a unique name, and provide each track's local path or HTTP(S) URL. Choose **Audio file** for direct audio file URLs. The title and artist prompts are optional for songs. For playlists of audio files, enter a blank source after the last track to save. Cancel a prompt to discard the draft.

### YouTube playlists

Paste a YouTube playlist link or a watch link that includes `list=` into `:Lofi add`. Lofi checks the track list and saves the link automatically. Songs play in playlist order, and `:Lofi next` and `:Lofi prev` move between them. Saved and configured YouTube playlist links are loaded when you play them.

### Livestreams

Paste a YouTube livestream URL into `:Lofi add`, for example `https://www.youtube.com/@claude/live` for Claude FM. For other HTTP(S) feeds such as HLS or internet radio, choose **Livestream** when prompted. Lofi checks that the stream plays audio, then saves the playlist automatically. If the check fails, enter the source again. Open `:Lofi` to play the saved playlist. Live entries play audio only. The Now Playing toast shows the YouTube stream title and channel when available.

Livestreams and YouTube links require [mpv](https://mpv.io/installation/) on your `PATH`. YouTube also requires [yt-dlp and its YouTube dependencies](https://github.com/yt-dlp/yt-dlp/wiki/EJS), including a JavaScript runtime such as Deno. For example, on macOS with Homebrew, run `brew install mpv yt-dlp deno`.

### Lua configuration

Playlists created in Neovim are stored under `stdpath("data")/lofi/playlists`. You can also define them in your Lua configuration. Configured playlists take precedence over saved playlists with the same name. Relative file paths are resolved when entered or configured.

```lua
require("lofi").setup({
  autoplay = false,
  playlists = {
    ["My mixes"] = {
      { source = "~/Music/lofi/late-night.mp3", title = "Late Night", artist = "My favorite artist" },
      { source = "~/Music/lofi/morning.wav" },
    },
    ["Claude FM"] = {
      { source = "https://www.youtube.com/@claude/live" },
    },
    ["Internet radio"] = {
      { source = "https://radio.example.org/live.m3u8", live = true },
    },
  },
})
```

Set `autoplay = true` to play City Nights when available or `autoplay = "My mixes"` for a named playlist. With autoplay off, playback starts when you choose a playlist.

## Music credits

Music by [Purrple Cat](https://purrplecat.com/), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

- [City Nights](https://freelofi.com/albums/city-nights/). Crescent Moon, Star Bright, Solitude.
- [Sleep Tight](https://www.freelofi.com/albums/sleep-tight/). Comfy, Everchanging, Still of the Night.
- [Tranquil Trails](https://www.freelofi.com/albums/tranquil-trails/). Serenity Now, Under the Canopy, Birdhouse.
