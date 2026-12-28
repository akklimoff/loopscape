# Music clips — how it works

The path from "Spotify or Music started a track" to "its video plays in step on every display", and
where each step lives.

## Layout

`Clips/` holds everything that does not need AppKit or AVFoundation: matching, the
resolver, storage, alignment maths. It is compiled into the app, into the unit tests and
into the `resolve` command-line tool. `App/` holds the parts that talk to the system.

| File | Role |
|---|---|
| `App/Player.swift` | What differs between Spotify and Music: bundle ID, notification, song IDs |
| `App/NowPlaying.swift`, `App/Track.swift` | The players' notifications → `Track` |
| `App/ActivePlayer.swift` | Which player's track counts when both are open |
| `App/ClipMode.swift` | The state machine: which track, which clip, paused or not; returns effects, does no I/O |
| `Clips/ClipMatching.swift` | Scores YouTube candidates against a track |
| `Clips/VideoFrames.swift` | Tells an album cover from a video by its preview frames |
| `Clips/YtDlp.swift` | Runs `yt-dlp` for search, stream URLs and the soundtrack URL |
| `Clips/ClipTools.swift`, `App/ClipToolInstaller.swift` | Downloads, verifies and updates `yt-dlp` and `deno` |
| `Clips/ClipResolver.swift`, `Clips/ClipStore.swift` | Track → video, cached in `clips.json` with misses and offsets |
| `App/StreamSession.swift` | One HLS item on the shared `AVQueuePlayer`: start, hold, jump, stall watchdog |
| `App/Curtain*.swift` | The fabric transition: pure timing in `Curtain`, Metal drawing in `CurtainView`, sequencing in `CurtainDirector` |
| `App/PlayerPosition.swift` | The player's exact position over Apple Events, addressed by process |
| `App/ClipSync.swift` | Keep, nudge the rate, or jump, given clip time and song time |
| `App/PlayerAudio.swift` | A Core Audio process tap on the player, the last 20 s in a ring buffer |
| `App/ClipAudio.swift`, `Clips/SoundtrackCache.swift` | The video's soundtrack, decoded and cached as onset envelopes |
| `Clips/AudioAlign.swift`, `Clips/OffsetMap.swift` | Where the heard stretch sits in the soundtrack; the offset per stretch of the song |
| `App/AppDelegate+*.swift` | Wire the above together: `+Clips` runs `ClipMode`'s effects, `+Stream`, `+ClipSync` and `+ClipAlignment` drive playback |

## yt-dlp and deno

Loopscape runs a copy of its own, which it can keep current. A Homebrew `yt-dlp` is used only
until that copy is there, and its download is then not shown. The first
time clips are switched on, Loopscape downloads the one-folder macOS build of `yt-dlp` and
`deno` for Apple silicon from each project's latest GitHub release, checks each archive
against the SHA-256 published beside it, unpacks it into `Tools/<name>/` beside the
wallpapers folder and links it from `Tools/bin/`. `yt-dlp` runs through that link, so
`deno` is on its PATH. The one-folder build matters: the single-file one unpacks itself on
every run, ~16 s each. A fresh copy is run once after unpacking, since macOS assesses its
libraries on first launch (~17 s).

Once a day while clips are on, and 3 hours after the last check when a search fails, the
published checksums are fetched again; a tool whose
archive changed is downloaded beside the copy in use and swapped in on the queue `yt-dlp`
runs on, so never under a running copy.

## A track starts

1. The player posts its notification; `ClipMode` returns `.resolve`.
2. The resolver looks the track up in `clips.json`. Unknown tracks are searched on YouTube
   (`ytsearch10`) and the best of the first five is picked; a track without a fit is recorded as a
   miss for 30 days. The video's HLS URL comes from `yt-dlp` and is kept in memory until
   it expires.
3. The curtain covers the screen while the stream starts behind it. The stream seeks to
   where the song will be once it is ready, plus a lead, and holds there.
4. The first frame arrives, the still is written for the desktop picture, the curtain
   reveals the clip. With no packs installed the desktop picture is left alone, since nothing
   would paint over the still afterwards.

## Sharpness

A clip in 1080p or above is taken as it is. Short of that, up to two other uploads that qualify as
the clip are looked up: the first in 1080p wins, or else the sharpest of all. Those with a large
preview (`maxresdefault.jpg`) go first, since no video short of 720p has one; its absence proves
nothing, as some 1080p videos lack it too. A blurry clip still beats a sharp lyric video. Within a
video, `yt-dlp` puts resolution before codec, since some have 1080p in H.264 only.

A mapping in `clips.json` is final, whatever its resolution; delete the entry to search again.

## Similar video

With the option on, a track `ClipMatching.pick` finds nothing for goes on, before the music
scene is considered, to
`ClipMatching.similar`, over the same search results. The title must still name the song, and the
title or channel one of its artists; covers, remixes, karaoke and the like stay out, while live
takes and lyric videos only rank lower. `VideoFrames` then compares the three preview frames
YouTube keeps of every video (`i.ytimg.com/vi/<id>/1.jpg` to `3.jpg`): no change means an album
cover, which is dropped, little change means text over a photograph, which loses two points. Plain
grey frames mean YouTube has none and decide nothing. A clip `pick` chose that turns out to be a
cover, gone or without a format at 480p gives way the same way.

`clips.json` marks what was found or missed this way with `"similar": true`. Switching the option
on makes older misses count as unknown, so they are searched again; switching it off does the same
to stand-ins.

## Where Music differs from Spotify

- Its `playerInfo` notification carries no position. `ClipMode` carries the song on from what
  it knew, and the first reading over Apple Events — before the clip is released — puts it
  right.
- "Playing" is announced before the sound starts, by seconds while a stream buffers.
- One start arrives as Stopped, Paused and Playing within a tenth of a second, so anything but
  Playing waits 0.3 s to see whether more follows.
- The persistent ID is a signed number in the notification and hexadecimal over Apple Events.
- Several artists are joined with " & " where Spotify uses ", ", so they are split before the
  search.

## Staying in sync

Three layers, each correcting what the one before cannot see:

- **Position.** Spotify reports a position only with play, pause and skip events and Music
  never does, so Loopscape asks for it directly every few seconds. A reading that disagrees with the
  extrapolation by more than 0.3 s means a seek.
- **Hold and release.** Every seek — the start and any jump — pauses the clip on the
  target frame, reads the player, and starts playback at the moment the song reaches the
  frame. A seek that landed too late is retried once.
- **Rate.** Drift above 0.15 s is closed by playing the clip at up to ±20 % speed until it
  is within 0.04 s; drift above 1 s is a jump.

What a clock cannot know is how the video differs from the album recording. That is the
offset: video time minus song time, per stretch of the song.

## Measuring the offset

On macOS 14.2+ a process tap records the player's output, mixed down to mono and decimated to
12 kHz, the last 20 s held in memory. The video's soundtrack is fetched once (the smallest
m4a, downloaded with a Range request, which googlevideo serves at full speed) and reduced
to onset envelopes in eight log-spaced bands, cached on disk per video.

Every 3 s the last 6 s heard are reduced the same way and located in the soundtrack by
normalised cross-correlation averaged over the bands. Bands matter: one envelope places a
rock song almost as well one bar off, the vocal and guitar lines do not repeat bar to bar.
The search runs near the offset in force first and over the whole soundtrack only when
that fails. A match counts when its peak is at least 0.35 and stands 0.15 above the best
placement elsewhere.

A change of more than 0.5 s is a cut in the video or a chorus mistaken for another one;
it is accepted only when the next check agrees. Then the last 18 s heard are scored piece
by piece at the old and the new offset, and the change is placed where the old one stops
fitting — where the video makes the cut, not seconds later where it was noticed. The map
is saved to `clips.json`, and the next play of the song jumps at that point.

## No clip: the music scene

`ClipMode` tells a track that was searched and has no clip (`.clipless`) from one whose search
or stream failed; only the first gets a scene (`.scene`), the others get the pack.

| File | Role |
|---|---|
| `App/SceneMeter.swift` | The last 85 ms heard → four band levels and a bass pulse, scaled to how loud the song is |
| `App/ScenePalette.swift` | Album cover → its strongest hues |
| `App/MusicScene.swift` | The scene's state, shared by every display, and the shader |
| `App/MetalOutput.swift` | A Metal layer on its display's refresh, without a window; the curtain uses it too |

The process tap is the one alignment uses, and is taken down while Loopscape is paused or the
displays sleep. Making it waits for the permission prompt, so it
happens on its own queue; until it is there the scene runs on silence. When the song moves to
the other player, the tap moves with it. Spotify gives the cover as an address, Music as the
image itself (`PlayerPosition.cover`).

## Failure

Every failure path ends at the regular packs: no video, no format at 480p or above, a
stream that stalls, no network, no `yt-dlp`. Failed lookups are retried once after 15 s,
again when the network returns, and back off for 15 minutes after three in a row. A search
by hand (`ClipMode.searchByHand`) goes past the back-off without lifting it, once a minute.

YouTube sometimes takes `yt-dlp` for a bot, or limits its rate, for minutes to an hour. That is
neither a miss nor a failure to retry: `ClipResolver` asks it nothing for 5 minutes, then tries
once more. Known misses and streams still in memory resolve meanwhile. A new network lifts the
pause, since YouTube then sees another address.

Alignment failing only means the clip is lined up by the player's position alone.
