# Loopscape

Live video wallpapers for macOS, on every display — and, from 2.0, the music video of
whatever Spotify or Apple Music is playing, in step with the song.

macOS 26 (Tahoe) has no way to use your own video as a desktop wallpaper. The aerials
catalog under `~/Library/Application Support/com.apple.wallpaper/aerials/` is no longer
wired to the wallpaper picker, and the pickers themselves read from
`/System/Library/Desktop Pictures`, which lives on the read-only system volume.

Loopscape is a menu bar app that fills the gap. It places one borderless window per
`NSScreen` at desktop window level — below the desktop icons, above the wallpaper — and
loops a video in each.

## Features

- **Video wallpapers on every display**, one window per screen, re-anchored on wake and
  display changes, paused while the displays sleep.
- **Packs and rotation** — pick a clip in the panel or rotate every 5 / 15 / 30 / 60 minutes.
- **Music clips** *(2.0, Apple Music from 2.1)* — the playing track's music video becomes the wallpaper, streamed
  from YouTube and kept in sync with the song by ear. See below.
- **Music scene** — a track without a clip gets a scene that moves to the song, in the colours
  of its cover.
- **A pack per display** — a display can keep its own pack while the rest rotate.
- **Fabric transitions** *(2.0)* — every switch, pack to clip or pack to pack, passes behind
  a white fabric curtain: Silk, Loom, Fabric in the wind, Satin, or no animation.
- **A seamless menu bar** — the system wallpaper is set to each clip's still, so the
  translucent menu bar blends in.
- **Lock screen** through the bundled screen saver, playing the same pack.
- **System wallpaper** *(macOS 26)* — Loopscape as the wallpaper macOS itself shows, lock screen
  included. See below.
- **Launch at login**, updates by itself, Russian and English UI.

## Install

Download the DMG from the [latest release](https://github.com/akklimoff/loopscape/releases/latest),
open it, and drag Loopscape onto the Applications folder.

### Gatekeeper

The app is signed with a certificate of its own and **not notarized** — there is no paid Apple
Developer account behind it, so macOS blocks the first launch with "Apple could not verify that
this app is free of malware". To allow it:

1. Open Loopscape once and let the warning appear
2. System Settings -> Privacy & Security -> scroll down -> **Open Anyway**

Or strip the quarantine flag yourself:

```sh
xattr -dr com.apple.quarantine /Applications/Loopscape.app
```

### Updates

Once a day Loopscape asks GitHub for its latest release. A newer one is downloaded, checked
against the digest GitHub publishes and the certificate the running copy is signed with, put in place of the running app
and started, all while no music is playing and the panel is closed. **Update automatically** in the
settings turns that off; the gear then gets a dot when a version is out, and one click installs
it. Run from the disk image, or from a folder it cannot write to, Loopscape opens the release
page instead.

- Every release is signed with the same certificate, so the audio and Automation permissions carry
  over. A copy built from source is signed ad hoc, and macOS asks again after each rebuild.
- The screen saver is not updated along with the app; take it from the disk image.
- 2.1 and 2.2 sometimes do not start again after updating themselves. Open Loopscape once by hand;
  2.2.1 fixes it for the updates that follow.

### From source

Building locally avoids the quarantine flag entirely:

```sh
git clone https://github.com/akklimoff/loopscape.git
cd loopscape
./build.sh
```

Requires Apple Silicon, macOS 13 or newer, and the Xcode command line tools
(`xcode-select --install`). `make-dmg.sh` produces the disk image in `.build/`.

Loopscape ships with no videos. The first launch creates the wallpapers folder and the panel
says it is empty until you put something in it — see below.

## Adding wallpapers

Drag a video onto the menu bar icon or into the panel that opens under it, or use **Add a
video…** at the end of the wallpapers grid. It is copied into
`~/Library/Application Support/Loopscape/Wallpapers/` and shown at once.

Files put into that folder by hand as `<slug>.<ext>` work the same, in any container
AVFoundation can play (`.mp4`, `.mov`, `.m4v`, `.ts`, ...; WebM is not one of them). Titles
come from the file names; `packs.json` one directory up can give better ones:

```json
[
  { "slug": "winter-ruins", "ru": "Зимние руины", "en": "Winter Ruins" }
]
```

HEVC is strongly preferred over VP9 or H.264 — Apple Silicon decodes it in hardware, so a
4K loop costs a few percent of one core instead of pinning it. To convert:

```sh
ffmpeg -i input.webm -an \
  -c:v hevc_videotoolbox -profile:v main10 -tag:v hvc1 -pix_fmt p010le \
  -b:v 30M -colorspace bt709 -color_primaries bt709 -color_trc bt709 \
  "$HOME/Library/Application Support/Loopscape/Wallpapers/winter-ruins.mp4"

ffmpeg -i input.webm -frames:v 1 -q:v 2 \
  "$HOME/Library/Application Support/Loopscape/Wallpapers/winter-ruins.jpg"
```

The still is not decoration. The menu bar blurs the *desktop picture* rather than the
window stack, so a video alone leaves the old wallpaper showing through the top strip.
Loopscape paints the system wallpaper with the clip's still on every switch, and the seam
disappears.

## Panel

A click on the menu bar icon opens a panel with a live preview of the desktop, transitions
included, tinted by what is on it. A right click brings a short menu: pause, next wallpaper, quit.

- **Main view**: what is showing and why, previous / pause / next, the rotation interval (5 /
  15 / 30 / 60 minutes, or off) and **Clips on**. During a clip or a scene the transport gives
  way to **Back to the pack**; the clip can then be brought back until the song ends.
- **All wallpapers** (the grid button): every pack with its poster, playing under the pointer.
  Choosing one restarts the countdown; with the interval off, it is kept across restarts.
- **Displays**, with more than one connected: a pack chosen for one display stays there while
  the rest follow the common one. A pack chosen for **All** replaces it.
- **⋯**: show the pack's file, open the clip on YouTube, look for a clip again.
- **Settings** (the gear): the transition, clips and scenes, the system wallpaper, launch at
  login, quit.

Escape goes back to the main view, then closes the panel.

Launch at login is on by default and is backed by `SMAppService`, so it shows up in System
Settings under Login Items. Unchecking it there and in the panel are the same switch.

The UI is Russian when the system's primary language is Russian, English otherwise.

## Music clips

With **Music clips** switched on in the panel, the track playing in the Spotify desktop app or in
Apple's Music app brings its music video onto every display, from where the track is. It is
off by default. With both open, the one that started playing last counts, and when it pauses
or stops the other takes over if it is still playing.

- **Finding the video.** Loopscape searches YouTube for the official video and checks the
  candidates against the track: artist (in Latin or Cyrillic spelling), title, length, the
  channel, and words like *live*, *lyrics* or *cover* that rule a video out. A track without
  a good match gets the music scene described below — or, with **Similar video when there is no
  clip** switched on, a fan video, a live take or a lyric video of the same song first. Album
  covers uploaded as videos are skipped.
- **Streaming.** The video is streamed over HLS (VP9 up to 1440p where the Mac decodes it in
  hardware, H.264 otherwise) through one player shared by every display; it is never saved.
  For staying in sync its soundtrack is fetched once and only a compact trace of it is kept.
- **Following the player.** Pause pauses the video; after 10 seconds of pause the packs come
  back until playback resumes. Skips, seeks and stops are followed; a track without a video
  brings the music scene, or the packs when scenes are off. With no packs installed, your own wallpaper shows instead, and
  Loopscape never changes it.
- **Staying in sync.** A music video rarely matches the album recording: an intro, a scene
  without music, a cut. Loopscape reads the player's exact position, holds the video on its
  frame until the song gets there, and keeps it level by nudging its speed. On macOS 14.2 and
  newer it also listens to what the player plays and finds that moment in the video's own
  soundtrack every few seconds, so offsets and mid-song pauses in the video are measured
  rather than guessed — and remembered for the next play.

### Music scene

A track without a clip shows silk ribbons instead of the pack: bass, voice and highs move
different ribbons, a bass hit lights them up, and the colours come from the album cover, which
Spotify gives as an address and Music hands over itself. The next track without a clip only changes the
colours. **Music scene when there is no video** in the settings switches it off. A failed search
or a lost network still brings the pack, since a clip may yet be found. It needs macOS 14.2
and the System Audio Recording permission; without the permission the ribbons drift by
themselves.

### Requirements and permissions

- Nothing to install. The first time clips are switched on, Loopscape downloads `yt-dlp`
  and the `deno` runtime it needs (~90 MB, once) from their projects' GitHub releases,
  checks them against the published checksums, keeps them in `Tools/` beside the wallpapers
  folder and checks daily for newer ones, sooner after a failed search, since YouTube changes
  break older `yt-dlp` builds. The panel shows the first download's progress. A `yt-dlp`
  installed with Homebrew only fills in until that copy is there; Homebrew's own is never touched.
macOS asks for both of these when Loopscape opens with clips on, or when you switch clips on, and
not again once answered:

- **System Audio Recording** (macOS 14.2+): Loopscape listens to the
  player's output only, keeps the last few seconds in memory and never saves or sends them. Declined,
  clips still play, lined up by the player's position alone.
- **Automation → Spotify** or **Music**: Loopscape reads where the player is in the song. It never
  controls playback. macOS can ask this only while the player runs, so for one that is closed the
  question comes when you open it.

### What is kept on disk

- `clips.json` beside the wallpapers folder: which video belongs to which track, tracks
  without one (retried after 30 days) and the measured offsets. Edit an entry to correct a
  wrong match, taking its `offsets` out too, or delete it to search again. A file that no longer
  parses after an edit is kept as `clips-damaged-….json` and a new one is started.
- `~/Library/Caches/com.aklimoff.loopscape/`: one still per clip for the desktop picture and
  each clip's soundtrack reduced to onset envelopes for alignment. Safe to delete.

**Terms of service:** fetching video from YouTube through `yt-dlp` is against YouTube's
terms of service. The feature ships switched off; turning it on is your call.

**When YouTube refuses:** now and then it takes the searches for a bot's and answers none of
them for minutes to an hour. The packs play meanwhile, the panel says so, and Loopscape tries
again every 5 minutes. A search asked for by hand, **Retry** or **Look for a clip again**, runs at
most once a minute, because a run of them is what brings the refusal on.

**Limitation:** the players announce a track only on play, pause or skip, so a track that was
already playing when Loopscape started shows up at the next such event.

## System wallpaper (macOS 26)

On macOS 26 there is no window over the desktop: macOS loads Loopscape's wallpaper extension and
shows the packs, clips and transitions itself, on every space and on the lock screen. There is
nothing to switch on. macOS 13 to 15 have no such extensions and keep the desktop window.

- Loopscape takes over with the first video in its folder. It replaces the wallpaper and screen
  saver chosen in System Settings, on every space and display, and keeps the previous choice in
  `previous-wallpaper.plist` beside the wallpapers folder.
- Without videos of your own your wallpaper is left alone, and clips play in a window over it.
- **Put mine back** in the settings returns the previous choice, and choosing another wallpaper in
  System Settings wins too. Loopscape then stays off the screen until you press **Show Loopscape**
  or choose its tile in System Settings.
- While Loopscape is not running, the wallpaper stays on the current still.
- If macOS does not load the extension, Loopscape restarts the wallpaper agent once and then
  falls back to the desktop window. After an update of the app this repair takes a few
  seconds, during which the default wallpaper may show.
- Opened straight from the disk image, Loopscape uses the window.
- **Press Put mine back before deleting the app**, or macOS is left with a wallpaper it cannot load.

The extension point (`com.apple.wallpaper`) is private, so a macOS update can break it; the
desktop window does not depend on it. How it works is described in
[docs/system-wallpaper.md](docs/system-wallpaper.md).

## Lock screen

On macOS 26 the system wallpaper covers it. Before that the lock screen belongs to `loginwindow` and
is off-limits to third-party apps, so Loopscape gets there the only sanctioned way: a screen saver. `build.sh` installs
`LoopscapeSaver.saver` into `~/Library/Screen Savers/`; in System Settings → **Wallpaper**
click **Screen Saver…**, pick **Loopscape** and set *Start Screen Saver* to taste in the
same sheet. Once the Mac locks and the idle delay passes, the saver plays the same pack the
desktop is showing (random if it cannot tell).

The saver runs inside the sandboxed `legacyScreenSaver` appex, which is entitled to read
the whole disk, so it plays straight from the wallpapers folder; the app records the current
pack in `current.txt` one directory up.

## Notes

- Videos are yours to supply; none ship with this repo.
- 16:9 clips are cropped top and bottom on ultrawide displays — `resizeAspectFill` never
  letterboxes.
- Playback pauses when the displays sleep and resumes on wake.
- Quitting keeps it closed until the next login; nothing respawns it.

## Development

- `./build.sh` — build, install to `/Applications` and launch
- `./build.sh --test` — run the unit tests (a small swiftc harness in `Tests/`, no Xcode
  project) and build `.build/resolve`
- `.build/resolve [--similar] "Artist" "Track" <seconds>` — resolve one track to its video from the
  command line, the way the app does
- `./make-dmg.sh` — the release disk image
- `Loopscape --play-scene` — show the music scene without waiting for a track
- `Loopscape --show-panel [now|library|settings]` — open the panel at launch
- `Loopscape --update-feed file:///path/feed.json` — rehearse an update from a local copy of
  GitHub's reply; `browser_download_url` may be a file URL too
- `Loopscape --system-wallpaper off` — put the previous wallpaper back and draw in windows, as before
  macOS 26, for this run; `on` chooses Loopscape again even if another wallpaper is chosen

A release must be tagged `v<version>` and carry `Loopscape-<version>.dmg` as `make-dmg.sh` names
it, or installed copies will not see it. `VERSION` is set in both `build.sh` and `make-dmg.sh`.
Releases are signed with the `Loopscape` identity from the maintainer's keychain; the key is never
part of this repository. `make-dmg.sh` says so when it had to sign ad hoc instead. Installed copies
refuse an update signed with anything else, so a lost key means one download by hand for everyone.

How music clips work inside is described in [docs/clips.md](docs/clips.md);
changes per version are in [CHANGELOG.md](CHANGELOG.md).

## License

MIT

Parts of `Extension/` are adapted from [Phosphene](https://github.com/kageroumado/phosphene)
(MIT), see `Extension/LICENSE-Phosphene.txt`.
