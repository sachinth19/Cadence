<p align="center">
  <img src="Resources/AppIcon-1024.png" width="128" alt="Cadence">
</p>

<h1 align="center">Cadence</h1>

<p align="center">A native music player for macOS.</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-000?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white" alt="Swift 5.9">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT License">
</p>

## Features

- Local library: FLAC, ALAC, WAV, AIFF, MP3, AAC
- Playlists and Up Next queue
- 10-band equalizer with presets
- Live spectrum visualizer
- Themes: Terminal, Pitch Black, Normal, Retro Deck, Synthwave
- Media keys, Now Playing and a menu bar player

## Install

Download the latest build from [Releases](../../releases/latest), unzip, and move `Cadence.app` to Applications.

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
| Volume | <kbd>⌘</kbd><kbd>↑</kbd> / <kbd>⌘</kbd><kbd>↓</kbd> |
| Equalizer | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>E</kbd> |
| Up Next | <kbd>⌥</kbd><kbd>⌘</kbd><kbd>U</kbd> |
| Themes | <kbd>⌃</kbd><kbd>⌘</kbd><kbd>1</kbd>–<kbd>5</kbd> |
| Import | <kbd>⌘</kbd><kbd>O</kbd> |

## License

[MIT](LICENSE)
