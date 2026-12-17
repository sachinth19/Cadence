<p align="center">
  <img src="Resources/AppIcon-1024.png" width="128" alt="Cadence">
</p>

<h1 align="center">Cadence</h1>

<p align="center">A native music player for macOS. Also available for <a href="https://github.com/sachinth19/Cadence-Android">Android</a>.<br><a href="https://sachinth19.github.io/Cadence/">sachinth19.github.io/Cadence</a></p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-000?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white" alt="Swift 5.9">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT License">
</p>

## Features

- Local library: FLAC, ALAC, WAV, AIFF, MP3, AAC
- Songs, albums, artists, favourites, folders, playlists and smart playlists
- Recently, Most and Least Played, Year in Music, duplicate finder
- Automatic folder watching; reopens where you stopped
- 10-band, 32-band and parametric equalizer with saved presets, AutoEq import, auto preamp, bass and treble
- Crossfade, Even Volume, limiter, balance
- Hi-Res output: matches your Mac's sample rate to each song, with an optional bit-perfect mode
- Playback speed, sleep timer, A-B repeat, bookmarks, 10-second skip
- Internet radio: Indian languages and the world, with favourites and live song titles
- Synced lyrics from .lrc files, tags or LRCLIB, word by word, full screen
- Turntable Now Playing window, Sound Details, Skip Silence
- Live spectrum and wave visualizers
- Themes: Retro Deck, Pitch Black, Normal, Synthwave, Terminal, Paper; custom accent colours
- Edit song details, share cards, backup and restore
- Floating mini player, menu bar player, media keys and Now Playing
- Built-in updates from GitHub Releases

## Install

Download the latest build from [Releases](../../releases/latest), unzip, and move `Cadence.app` to Applications. From then on, Cadence updates itself.

Cadence is not notarized. On first launch, right-click the app and choose **Open**, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Cadence.app
```

## Build

Requires macOS 14 and Xcode 15 or later (or the Command Line Tools).

```sh
scripts/build-app.sh
open build/Cadence.app
```

## Shortcuts

| Action | Keys |
| --- | --- |
| Play / Pause | <kbd>Space</kbd> |
| Next / Previous | <kbd>⌘</kbd><kbd>→</kbd> / <kbd>⌘</kbd><kbd>←</kbd> |
| Skip 10 seconds | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>→</kbd> / <kbd>⌥</kbd><kbd>⌘</kbd><kbd>←</kbd> |
| A-B repeat | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>A</kbd> |
| Add bookmark | <kbd>⌘</kbd><kbd>D</kbd> |
| Mini player | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>M</kbd> |
| Now Playing | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd> |
| Lyrics | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>L</kbd> |
| Radio | <kbd>⇧</kbd><kbd>⌘</kbd><kbd>R</kbd> |
| Sound Details | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>D</kbd> |
| Favourite | <kbd>⌘</kbd><kbd>L</kbd> |
| Edit details | <kbd>⌘</kbd><kbd>I</kbd> |
| Volume | <kbd>⌘</kbd><kbd>↑</kbd> / <kbd>⌘</kbd><kbd>↓</kbd> |
| Equalizer | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>E</kbd> |
| Up Next | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>U</kbd> |
| Themes | <kbd>⌃</kbd><kbd>⌘</kbd><kbd>1</kbd>–<kbd>6</kbd> |
| Import / Add folder | <kbd>⌘</kbd><kbd>O</kbd> / <kbd>⇧</kbd><kbd>⌘</kbd><kbd>O</kbd> |
| New smart playlist | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>N</kbd> |

## License

[MIT](LICENSE)
