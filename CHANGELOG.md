# Changelog

## Unreleased

- Sharper clips: when the best match is a low-resolution upload, the same clip is looked for in
  1080p or, failing that, in the highest resolution there is.
- Fixed: with **Similar video** on, an official clip YouTube has only blank preview frames for was
  taken for an album cover and passed over.

## 2.3

- On macOS 26 Loopscape is always the wallpaper macOS itself shows, lock screen included, and the
  switch for it is gone. The desktop window is left for macOS 13 to 15 and for when macOS does not
  load the extension. It takes over with the first video in the folder; **Put mine back** in the
  settings returns the wallpaper from before.
- Fixed: after an update by itself Loopscape sometimes did not start again, and the wallpaper was gone
  until the next login. Coming from 2.1 or 2.2 this can still happen once: open Loopscape by hand.
- Fixed: the system wallpaper could stay on a still after Loopscape restarted, which it took for
  another wallpaper chosen in System Settings.
- The permissions are asked for when Loopscape opens, or when clips are switched on, and no longer in
  the middle of the first song. macOS can ask about Spotify or Music only while it runs, so for a
  player that is closed the question comes when it opens.

## 2.2

- Loopscape listens to the player only while something on screen moves to it: not while it is
  paused, not while the displays sleep, and not for a clip it cannot line up because Automation was
  declined.
- macOS asks for the permissions in Russian on a Russian system, and so do the file dialog's buttons.
- Choosing the **Loopscape** tile in System Settings switches the system wallpaper on. It used to
  show a still.
- A paused music scene stands still in the panel's preview too.

## 2.1

- Clips follow Apple's Music app as well as Spotify: the same search, sync and controls, for
  library and Apple Music tracks. With both open, the one that started playing last counts, and
  the other takes over when it pauses or stops.
- **A panel instead of the menu**: a live preview, transitions included, tinted by the wallpaper; a grid of
  all packs that play under the pointer, previous / pause / next, and settings. Videos are added by dragging
  them onto the icon or the panel. A clip can be put away for the pack and brought back, opened
  on YouTube, or searched for again. A right click on the icon still gives a short menu.
- Packs without an entry in `packs.json` get a readable title from the file name.
- The setting is now called **Music clips** and carries over.
- **Similar video when there is no clip**, a new option, off by default: a track without a
  music video gets the closest thing to one — a fan video, a live take, a lyric video — but never
  an album cover, which is told apart by its three identical preview frames.
- Wallpaper windows no longer stay on screen, black, after they are closed on macOS 26 — seen
  when a song ended with no packs installed.
- With no packs installed, the desktop picture is left alone. A clip used to leave its still
  there for good, in place of your own wallpaper.
- **System wallpaper** *(experimental, macOS 26, off by default)*: Loopscape can be the
  wallpaper macOS itself shows, on every space and the lock screen, instead of a window over
  the desktop. Packs, clips and transitions work the same. The wallpaper chosen before
  is put back when the mode is switched off.
- **Music scene**: a track without a clip gets silk ribbons moved by the song, in the colours
  of its cover, instead of the pack. macOS 14.2+; switched in the settings.
- **Displays**: a display can keep a pack of its own while the rest follow the common
  one and its rotation.
- Fixed: when YouTube asked to wait, Loopscape went on asking, which prolonged it. It now pauses
  for 5 minutes at a time and the panel says so. A rate limit could also have been remembered
  as "this song has no clip" for a month.
- **Updates by itself**: a new version is installed while no music is playing, or with one click
  when that is switched off in the settings. This is the last version to be fetched by hand.
- Loopscape now uses and updates its own copy of `yt-dlp` even when Homebrew has one, which went
  stale until clips stopped. It looks for a newer one daily, and right after a failed search.
- **Retry** and **Look for a clip again** work once a minute.
- Displays showing the same pack share one decoder.
- Fixed: Loopscape froze while macOS waited for an answer to the System Audio Recording prompt.
- Fixed, from 2.0:
  - A clip whose network died at its start or during a seek left a black or frozen desktop for
    the rest of the song. It now gives way to the pack.
  - Switching clips off and on quickly, or skipping forward and back, could leave the pack in
    place of the clip.
  - A pack changed while the song was paused cost that song its clip.
  - With no packs installed the desktop could turn black after the displays slept.
  - A typing slip in `clips.json` erased everything remembered in it.

## 2.0

### Spotify clips

- The track playing in the Spotify desktop app brings its music video onto every display,
  from where the track is. Off by default; switched on from the menu.
- The video is found on YouTube with `yt-dlp` and checked against the track — artist,
  title, length, channel — so lyric videos, live cuts, covers by strangers and reactions are
  ruled out. Artists Spotify spells in Latin and YouTube in Cyrillic ("MakSim" / "МакSим")
  match.
- Streamed over HLS, never downloaded: VP9 up to 1440p where the Mac decodes it in hardware,
  H.264 otherwise, through one player shared by every display.
- Follows Spotify: pause, resume, skip, seek and stop. After 10 seconds of pause the packs
  come back until playback resumes.
- Kept in sync with the song:
  - Spotify's exact position is read directly, so seeks inside a track are caught within
    seconds.
  - The video holds on its frame until the song reaches it, so it starts and lands after a
    seek in step, not wherever buffering happened to finish.
  - Small drift is corrected by nudging the video's speed, invisibly.
  - On macOS 14.2+, Loopscape listens to Spotify and finds what it hears in the video's own
    soundtrack every few seconds. Intros, scenes without music and cuts in the video are
    measured, placed where the video makes them, and remembered for the next play.
- Every failure ends at the regular packs, never at a black or frozen screen: a missing
  video, a failed stream, no network, no `yt-dlp`. Failed lookups are retried when the
  network returns and back off after repeated failures.
- The track → video mapping and measured offsets live in `clips.json`, editable by hand.
- Nothing to install: switching clips on downloads `yt-dlp` and `deno` once (~90 MB) from
  their GitHub releases, verified against their published checksums, with progress in the
  menu, and keeps them up to date every few days. A Homebrew `yt-dlp` is used when present.

### Transitions

- Every switch — pack to clip, clip to pack, pack to pack — passes behind a white fabric
  curtain. Four styles in the new **Transition** menu: Silk, Loom, Fabric in the wind,
  Satin; or **No animation**.

### Other

- The menu shows the current Spotify track.
- Quitting restores the regular pack as the desktop picture; a playing clip survives display
  sleep and replugging.

## 1.6

- No more "Loopscape would like to access data from other apps" prompt at login: the
  screen saver plays straight from the wallpapers folder.

## 1.5

- The wallpapers folder is watched: new clips play without a restart, and deleting the
  clip on screen switches to another.
- The still behind the menu bar no longer lags one clip behind on a second display.
- `build.sh` waits for the previous instance to exit before relaunching.

## 1.4

- Stills are generated automatically from a clip's first frame; your own
  `.jpg`/`.png`/`.heic` still takes precedence.
- Rotation actually rotates; the **Interval** submenu is the only switch, **Off** keeps the
  pack across restarts.
- The library folder is now `~/Library/Application Support/Loopscape/Wallpapers/`.
- The app version is shown at the bottom of the menu.

## 1.2

- The default macOS wallpaper no longer flashes through.
- Wallpaper windows are re-anchored to their screens after wake and on space changes.
- The still wallpaper is re-asserted on wake and on resume.
- The screen saver picks the current pack on every activation.

## 1.1

- Launch at login is a menu checkbox backed by `SMAppService`.
- A fresh install opens with an empty state instead of quitting.
- New app artwork and menu bar icon.
- The rotation interval can be turned off.
- The video keeps playing behind fullscreen apps.

## 1.0

- Live video wallpapers on every display, packs from `packs.json`, rotation, a lock-screen
  screen saver.
