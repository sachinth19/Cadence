# Changelog

All notable changes to this project are documented here.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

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
