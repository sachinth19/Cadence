# Changelog

All notable changes to this project are documented here.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.13.0] - 2026-12-17

### Added
- Internet radio (⇧⌘R) with live stations in Malayalam, Hindi, Tamil, Telugu, Kannada, Bengali, Marathi, Punjabi, Gujarati, Odia, Assamese and Urdu, all of India and the world. Station search, favourite and recent stations, and the song that's on where the station sends it.
- Missing lyrics are looked up on LRCLIB and saved. Can be turned off in Settings → Playback.
- Full-screen lyrics over the blurred cover (⌥⌘L), lit word by word where the lyrics have word times.
- Lyrics timing correction for each song.
- The line being sung is shown in the player bar.
- Skip Silence leaves out quiet gaps at the start and end of songs.
- Sound Details (⌥⌘D) shows what's in the file, what Cadence does to it and where it plays.
- Updates are checked once a day while Cadence is open, and can download by themselves and install when you quit.

## [0.12.0] - 2026-12-16

### Added
- Reopens on the song, position and queue you left off.
- Paper theme: chalk and red ink on dark paper, with a hand-drawn wave as the seek bar (⌃⌘6).
- Now Playing window (⌥⌘P) with a spinning turntable, a live wave and synced lyrics from .lrc files or the song's tags.
- Wave option for the small visualizer (View → Wave Visualizer).
- Crossfade between songs, up to 12 seconds.
- Even Volume: loud and quiet songs play at a similar level.
- Hi-Res output: switches your Mac's output to each song's sample rate, with a Bit-Perfect mode that skips every effect. Lossless, Hi-Res and output rate badges.
- Saved equalizer presets, AutoEq headphone import (ParametricEQ.txt and GraphicEQ.txt), auto preamp and a treble control. Response curve in every mode; parametric mode now has up to 10 bands.
- Artists page; songs with several singers appear under each of them.
- Favourites, with a heart on every song (⌘L).
- Smart playlists that fill themselves by rules, with three ready-made examples.
- Edit song details and covers inside Cadence (⌘I). Music files are not modified.
- Your Year in Music: top songs, artists and albums, minutes listened and busiest month.
- Share cards: the cover and song name as a picture to copy or save.
- Backup and restore of playlists, favourites, play history, edits and settings.
- Settings → Playback and Settings → Library.

## [0.11.0] - 2026-12-15

### Added
- Automatic updates: Cadence checks GitHub for a new version when it opens and shows what's new, with Update, Remind Me Later (asks again after 5 launches) and Cancel.
- Settings window (⌘,) with update options, and Cadence → Check for Updates….

### Changed
- New app icon, shared with Cadence for Android.

## [0.10.0] - 2026-12-07

### Added
- Playback speed (0.5×–2×) without changing pitch.
- Skip forward and back 10 seconds (⌥⌘→ / ⌥⌘←).
- Sleep timer: 15–90 minutes or end of the current song.
- A-B repeat (⌥⌘A) and per-song bookmarks (⌘D).
- Balance control and a peak limiter.
- Equalizer modes: 10-band, 32-band and parametric (type, frequency, gain, Q) with a live response curve.
- Bass boost.
- Play counts with Recently Played, Most Played and Least Played lists.
- Duplicate finder.
- Plays, Format and Date Added columns, plus a format filter in Songs.
- Folders are watched: new and deleted files are picked up automatically, including at launch.
- Accent colour choice and album-colour tinted player backgrounds (View menu).
- Floating mini player (⇧⌘M).
- Playback options popover in the toolbar.

### Changed
- Retro Deck is the default theme.
- Equalizer on/off switch in the player bar and menu bar player for every theme.
- Visualizers pause, and audio analysis stops, while their window is hidden.
- Play-count updates are batched into fewer library writes.

### Fixed
- Playback sometimes stopped at the end of a song instead of moving to the next one.
- Opening a single song from Finder now continues through the rest of its folder.

### Removed
- Unused release-notes script and the pre-0.8 settings migration.

## [0.9.0] - 2026-12-07

### Added
- Folders: every imported folder appears under Folders in the sidebar. Select one to browse and play only its songs.
- Add Folder (⇧⌘O), plus Rescan to pick up new files and drop deleted ones.

## [0.8.1] - 2026-12-07

### Added
- Open audio files and folders from Finder: Open With, double-click, or drop on the Dock icon. Files are added to the library and start playing.

## [0.8.0] - 2026-12-06

First public release.

### Added
- Local library with tag and artwork import (FLAC, ALAC, WAV, AIFF, MP3, AAC).
- Songs, Albums and Playlists views with search and sorting.
- Up Next queue with reordering.
- 10-band equalizer with preamp and 13 presets.
- Live spectrum visualizer.
- Themes: Terminal, Pitch Black, Normal, Retro Deck, Synthwave.
- Media keys, Now Playing integration and a menu bar player.
